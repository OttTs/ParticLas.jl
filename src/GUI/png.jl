#=
Minimal PNG support using zlib (no image library needed)

- `read_png`: 8-bit RGB/RGBA, not interlaced (the logos). Used at precompile time.
- `write_png`: 8-bit RGB (screenshots).
=#
const PNG_SIGNATURE = UInt8[0x89, 0x50, 0x4e, 0x47, 0x0d, 0x0a, 0x1a, 0x0a]

"""RGBA image, rows from top to bottom."""
struct Image
    width::Int
    height::Int
    pixels::Vector{UInt8}
end

read_be32(b, i) = (UInt32(b[i]) << 24) | (UInt32(b[i+1]) << 16) | (UInt32(b[i+2]) << 8) | UInt32(b[i+3])

function read_png(path::AbstractString)
    bytes = read(path)
    bytes[1:8] == PNG_SIGNATURE || error("$path is not a PNG file")
    width = height = channels = 0
    idat = UInt8[]
    pos = 9
    while pos + 7 <= length(bytes)
        len = Int(read_be32(bytes, pos))
        type = String(bytes[pos+4:pos+7])
        chunk = view(bytes, pos+8:pos+7+len)
        if type == "IHDR"
            width, height = Int(read_be32(chunk, 1)), Int(read_be32(chunk, 5))
            chunk[9] == 8 || error("$path: only 8-bit PNG files are supported")
            chunk[10] in (2, 6) || error("$path: only RGB and RGBA PNG files are supported")
            chunk[13] == 0 || error("$path: interlaced PNG files are not supported")
            channels = chunk[10] == 6 ? 4 : 3
        elseif type == "IDAT"
            append!(idat, chunk)
        elseif type == "IEND"
            break
        end
        pos += 12 + len
    end
    stride = width * channels
    raw = zlib_uncompress(idat, height * (stride + 1))
    unfilter!(raw, height, stride, channels)

    pixels = Vector{UInt8}(undef, 4 * width * height)
    for y in 0:height-1, x in 0:width-1
        src = y * (stride + 1) + 1 + x * channels
        dst = 4 * (y * width + x)
        pixels[dst+1] = raw[src+1]
        pixels[dst+2] = raw[src+2]
        pixels[dst+3] = raw[src+3]
        pixels[dst+4] = channels == 4 ? raw[src+4] : 0xff
    end
    return Image(width, height, pixels)
end

function zlib_uncompress(src::Vector{UInt8}, n::Int)
    dst = Vector{UInt8}(undef, n)
    len = Ref{Culong}(n)
    ret = ccall((:uncompress, libz), Cint, (Ptr{UInt8}, Ref{Culong}, Ptr{UInt8}, Culong), dst, len, src, length(src))
    (ret == 0 && len[] == n) || error("PNG: zlib error $ret")
    return dst
end

function paeth(a::UInt8, b::UInt8, c::UInt8)
    p = Int(a) + Int(b) - Int(c)
    pa, pb, pc = abs(p - Int(a)), abs(p - Int(b)), abs(p - Int(c))
    return (pa <= pb && pa <= pc) ? a : (pb <= pc ? b : c)
end

# Undo the PNG row filters in place. Each row starts with its filter type byte.
function unfilter!(raw::Vector{UInt8}, height, stride, bpp)
    for r in 1:height
        row = (r - 1) * (stride + 1) + 1 # index of the filter byte
        prev = row - (stride + 1)
        filter = raw[row]
        for i in 1:stride
            a = i > bpp ? raw[row+i-bpp] : 0x00
            b = r > 1 ? raw[prev+i] : 0x00
            c = (r > 1 && i > bpp) ? raw[prev+i-bpp] : 0x00
            x = raw[row+i]
            raw[row+i] = filter == 0 ? x :
                         filter == 1 ? x + a :
                         filter == 2 ? x + b :
                         filter == 3 ? x + UInt8((Int(a) + Int(b)) >> 1) :
                         x + paeth(a, b, c)
        end
    end
    return raw
end

"""Shrink an image by an integer `factor` (box filter, alpha-weighted colors)."""
function downscale(img::Image, factor::Int)
    factor <= 1 && return img
    w, h = img.width ÷ factor, img.height ÷ factor
    out = Vector{UInt8}(undef, 4 * w * h)
    for y in 0:h-1, x in 0:w-1
        r = g = b = a = 0.0
        for dy in 0:factor-1, dx in 0:factor-1
            i = 4 * ((y * factor + dy) * img.width + x * factor + dx)
            α = img.pixels[i+4] / 255
            r += α * img.pixels[i+1]
            g += α * img.pixels[i+2]
            b += α * img.pixels[i+3]
            a += α
        end
        o = 4 * (y * w + x)
        out[o+1] = a > 0 ? round(UInt8, r / a) : 0x00
        out[o+2] = a > 0 ? round(UInt8, g / a) : 0x00
        out[o+3] = a > 0 ? round(UInt8, b / a) : 0x00
        out[o+4] = round(UInt8, 255 * a / factor^2)
    end
    return Image(w, h, out)
end

"""
    write_png(path, width, height, rgb)

Write an 8-bit RGB image. `rgb` holds the rows from bottom to top (as read from OpenGL).
"""
function write_png(path::String, width::Int, height::Int, rgb::Vector{UInt8})
    stride = 3 * width
    raw = Vector{UInt8}(undef, height * (stride + 1))
    for r in 1:height
        dst = (r - 1) * (stride + 1)
        raw[dst+1] = 0x00 # filter: none
        copyto!(raw, dst + 2, rgb, (height - r) * stride + 1, stride)
    end
    bound = ccall((:compressBound, libz), Culong, (Culong,), length(raw))
    compressed = Vector{UInt8}(undef, bound)
    len = Ref{Culong}(bound)
    ret = ccall((:compress2, libz), Cint, (Ptr{UInt8}, Ref{Culong}, Ptr{UInt8}, Culong, Cint),
        compressed, len, raw, length(raw), 6)
    ret == 0 || error("PNG: zlib error $ret")
    resize!(compressed, Int(len[]))

    header = UInt8[]
    append_be32!(header, width)
    append_be32!(header, height)
    append!(header, (0x08, 0x02, 0x00, 0x00, 0x00)) # 8 bit, RGB, deflate, no filter, no interlace
    open(path, "w") do io
        write(io, PNG_SIGNATURE)
        write_chunk(io, UInt8['I', 'H', 'D', 'R'], header)
        write_chunk(io, UInt8['I', 'D', 'A', 'T'], compressed)
        write_chunk(io, UInt8['I', 'E', 'N', 'D'], UInt8[])
    end
    return nothing
end

append_be32!(v::Vector{UInt8}, x) = append!(v, reinterpret(UInt8, [hton(UInt32(x))]))

function write_chunk(io::IO, type::Vector{UInt8}, data::Vector{UInt8})
    write(io, hton(UInt32(length(data))))
    write(io, type)
    write(io, data)
    crc = ccall((:crc32, libz), Culong, (Culong, Ptr{UInt8}, Cuint), 0, type, length(type))
    crc = ccall((:crc32, libz), Culong, (Culong, Ptr{UInt8}, Cuint), crc, data, length(data))
    write(io, hton(UInt32(crc)))
    return nothing
end
