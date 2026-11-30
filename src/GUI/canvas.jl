#=
Canvas: the simulation display

Drawn with OpenGL before Dear ImGui renders the menu. Particles are round points, the macroscopic
fields an interpolated heatmap with the :afmhot colormap (near walls, only cells on the same side
of the walls are interpolated). Positions stay in mesh coordinates, the
shaders map them to the canvas (no per-particle work on the CPU). Walls, the rounded corners and the
statistics overlay are drawn with ImGui's background draw list, i.e. on top of the canvas.

The canvas shows the domain with the same scale in both directions (a circle stays a circle). The
domain is as high as the canvas and gets its width from the aspect ratio of the canvas (see
`display_aspect_ratio`), so it fills the canvas exactly.
=#

"""Window layout in pixels (ImGui coordinates: origin top left)."""
struct Layout
    width::Int
    height::Int
    ui::Float32                # GUI scale, see `ui_scale`
    canvas::NTuple{4, Float32} # x, y, width, height
    menu::NTuple{4, Float32}
    scale::Float32             # pixels per m, in both directions: the domain is as high as the canvas
end

function Layout(width::Int, height::Int)
    ui = ui_scale(height)
    b, m = ui * BORDER_WIDTH, ui * MENU_WIDTH
    canvas = (b, b, width - 3b - m, height - 2b)
    menu = (width - b - m, b, m, height - 2b)
    scale = canvas[4] / Float32(DOMAIN_HEIGHT)
    return Layout(width, height, ui, canvas, menu, scale)
end

"""
Aspect ratio (width / height) of the canvas, limited to ASPECT_RATIO_RANGE. The simulation domain is
created with this aspect ratio, see `Simulation`.
"""
aspect_ratio(l::Layout) =
    clamp(Float64(max(l.canvas[3], 1f0)) / Float64(max(l.canvas[4], 1f0)), ASPECT_RATIO_RANGE...)

"""Size of the canvas in m (the part of the mesh coordinates it shows)."""
view_size(l::Layout) = (l.canvas[3] / l.scale, l.canvas[4] / l.scale)

"""
Scale of the GUI (menu, fonts, borders) for a window `height`: 1, or smaller (≥ 0.5) if the menu
would not fit otherwise.
"""
ui_scale(height::Integer) = clamp(Float32(height) / (2BORDER_WIDTH + MENU_MIN_HEIGHT), 0.5f0, 1f0)

"""Mesh coordinates → screen position (ImGui coordinates)."""
to_screen(l::Layout, p::Point2f) = (l.canvas[1] + p[1] * l.scale, l.canvas[2] + l.canvas[4] - p[2] * l.scale)

"""Screen position → mesh coordinates."""
to_mesh(l::Layout, x::Float32, y::Float32) =
    Point2f((x - l.canvas[1]) / l.scale, (l.canvas[2] + l.canvas[4] - y) / l.scale)


const PARTICLE_VERTEX_SHADER = """
#version 330 core
layout(location = 0) in vec2 position; // mesh coordinates
uniform vec2 view_size; // size of the canvas in mesh coordinates
uniform float point_size;
void main() {
    // Deleted particles are NaN: move them out of the clip volume
    if (isnan(position.x) || isnan(position.y)) {
        gl_Position = vec4(2.0, 2.0, 2.0, 1.0);
    } else {
        gl_Position = vec4(2.0 * position / view_size - 1.0, 0.0, 1.0);
    }
    gl_PointSize = point_size;
}
"""

const PARTICLE_FRAGMENT_SHADER = """
#version 330 core
uniform float point_size;
uniform vec4 color;
out vec4 frag_color;
void main() {
    // Round, anti-aliased point
    float r = length(gl_PointCoord - 0.5) * point_size; // pixels from the center
    float alpha = clamp(0.5 * point_size - r + 0.5, 0.0, 1.0);
    if (alpha <= 0.0) discard;
    frag_color = vec4(color.rgb, color.a * alpha);
}
"""

const HEATMAP_VERTEX_SHADER = """
#version 330 core
uniform vec2 extent; // size of the domain relative to the canvas (1: the domain fills the canvas)
out vec2 uv;
void main() {
    // Quad covering the domain, from the vertex id (no vertex buffer)
    vec2 p = vec2(float(gl_VertexID & 1), float((gl_VertexID >> 1) & 1));
    uv = p;
    gl_Position = vec4(2.0 * p * extent - 1.0, 0.0, 1.0);
}
"""

const HEATMAP_FRAGMENT_SHADER = """
#version 330 core
in vec2 uv;
uniform sampler2D grid_values;    // per grid cell
uniform sampler2D pixel_stencils; // per pixel: the 4 cells to interpolate between, or 0
uniform sampler2D cell_values;    // per cell, row by row
uniform vec2 color_range;
uniform bool log_scale; // colors ∝ log(value) between the logarithms of color_range
uniform vec4 nan_color;
out vec4 frag_color;
vec3 afmhot(float t) { return clamp(vec3(2.0 * t, 2.0 * t - 0.5, 2.0 * t - 1.0), 0.0, 1.0); }
float cell_value(float cell) {
    int c = int(cell + 0.5) - 1;
    int width = textureSize(cell_values, 0).x;
    return texelFetch(cell_values, ivec2(c % width, c / width), 0).r;
}
void main() {
    ivec2 size = textureSize(pixel_stencils, 0);
    vec4 cells = texelFetch(pixel_stencils, min(ivec2(uv * vec2(size)), size - 1), 0);
    float v;
    if (cells.x < 0.5) {
        v = texture(grid_values, uv).r; // linear interpolation between the grid cell values
    } else {
        // Near a wall: the same interpolation, between the cells on this side of the wall
        vec2 f = fract(uv * vec2(textureSize(grid_values, 0)) - 0.5);
        v = mix(mix(cell_value(cells.x), cell_value(cells.y), f.x),
                mix(cell_value(cells.z), cell_value(cells.w), f.x), f.y);
    }
    if (isnan(v)) {
        frag_color = nan_color;
    } else {
        vec2 r = log_scale ? log(color_range) : color_range;
        if (log_scale) v = log(max(v, 1e-30)); // empty cells: 0 → black
        float t = clamp((v - r.x) / (r.y - r.x), 0.0, 1.0);
        frag_color = vec4(afmhot(t), 1.0);
    }
}
"""

function compile_shader(source::String, type::GLenum)
    shader = glCreateShader(type)
    GC.@preserve source begin
        glShaderSource(shader, 1, Ref(Ptr{GLchar}(pointer(source))), C_NULL)
    end
    glCompileShader(shader)
    status = Ref{GLint}(0)
    glGetShaderiv(shader, GL_COMPILE_STATUS, status)
    if status[] != GL_TRUE
        log = zeros(GLchar, 4096)
        len = Ref{GLsizei}(0)
        glGetShaderInfoLog(shader, length(log), len, log)
        error("Shader compilation failed: " * String(reinterpret(UInt8, log[1:len[]])))
    end
    return shader
end

function link_program(vertex_source::String, fragment_source::String)
    program = glCreateProgram()
    vs = compile_shader(vertex_source, GL_VERTEX_SHADER)
    fs = compile_shader(fragment_source, GL_FRAGMENT_SHADER)
    glAttachShader(program, vs)
    glAttachShader(program, fs)
    glLinkProgram(program)
    status = Ref{GLint}(0)
    glGetProgramiv(program, GL_LINK_STATUS, status)
    status[] == GL_TRUE || error("Shader program linking failed")
    glDeleteShader(vs)
    glDeleteShader(fs)
    return program
end

gen_vertex_array() = (id = Ref{GLuint}(0); glGenVertexArrays(1, id); id[])
gen_buffer() = (id = Ref{GLuint}(0); glGenBuffers(1, id); id[])
gen_texture() = (id = Ref{GLuint}(0); glGenTextures(1, id); id[])

mutable struct Canvas
    particle_program::GLuint
    particle_vao::GLuint
    particle_vbo::GLuint
    capacity::Int
    heatmap_program::GLuint
    heatmap_vao::GLuint
    grid_values_texture::GLuint
    pixel_stencils_texture::GLuint
    cell_values_texture::GLuint
    num_grid_cells::NTuple{2, Int} # sizes of the textures: the sizes of the mesh
    num_pixels::NTuple{2, Int}
    mesh_version::Int # of the uploaded `pixel_stencils_texture`
    loc_view_size::GLint
    loc_point_size::GLint
    loc_color::GLint
    loc_extent::GLint
    loc_grid_values::GLint
    loc_pixel_stencils::GLint
    loc_cell_values::GLint
    loc_color_range::GLint
    loc_log_scale::GLint
    loc_nan_color::GLint
end

"""Canvas for up to `capacity` particles and a heatmap of a mesh with `num_grid_cells` (x, y)."""
function Canvas(capacity::Int, num_grid_cells::NTuple{2, Int})
    particle_program = link_program(PARTICLE_VERTEX_SHADER, PARTICLE_FRAGMENT_SHADER)
    heatmap_program = link_program(HEATMAP_VERTEX_SHADER, HEATMAP_FRAGMENT_SHADER)

    particle_vao = gen_vertex_array()
    glBindVertexArray(particle_vao)
    particle_vbo = gen_buffer()
    glBindBuffer(GL_ARRAY_BUFFER, particle_vbo)
    glBufferData(GL_ARRAY_BUFFER, capacity * sizeof(Point2f), C_NULL, GL_STREAM_DRAW)
    glVertexAttribPointer(0, 2, GL_FLOAT, GL_FALSE, 0, C_NULL)
    glEnableVertexAttribArray(0)

    heatmap_vao = gen_vertex_array() # no attributes, but core profile needs a bound VAO
    num_pixels = num_grid_cells .* CELL_SUBDIVISION
    grid_values_texture = float_texture(GL_R32F, GL_RED, 1, num_grid_cells..., GL_LINEAR)
    pixel_stencils_texture = float_texture(GL_RGBA32F, GL_RGBA, 4, num_pixels..., GL_NEAREST)
    # At most one cell per pixel
    cell_values_texture = float_texture(GL_R32F, GL_RED, 1, CELL_VALUES_WIDTH,
        cld(prod(num_pixels), CELL_VALUES_WIDTH), GL_NEAREST)
    glBindVertexArray(0)

    return Canvas(particle_program, particle_vao, particle_vbo, capacity, heatmap_program, heatmap_vao,
        grid_values_texture, pixel_stencils_texture, cell_values_texture, num_grid_cells, num_pixels, -1,
        glGetUniformLocation(particle_program, "view_size"),
        glGetUniformLocation(particle_program, "point_size"),
        glGetUniformLocation(particle_program, "color"),
        glGetUniformLocation(heatmap_program, "extent"),
        glGetUniformLocation(heatmap_program, "grid_values"),
        glGetUniformLocation(heatmap_program, "pixel_stencils"),
        glGetUniformLocation(heatmap_program, "cell_values"),
        glGetUniformLocation(heatmap_program, "color_range"),
        glGetUniformLocation(heatmap_program, "log_scale"),
        glGetUniformLocation(heatmap_program, "nan_color"))
end

"""Texture of Float32 values (all zero) with `channels` values per texel."""
function float_texture(internal_format, format, channels, width, height, filter)
    texture = gen_texture()
    glBindTexture(GL_TEXTURE_2D, texture)
    glPixelStorei(GL_UNPACK_ALIGNMENT, 4)
    glPixelStorei(GL_UNPACK_ROW_LENGTH, 0)
    glTexImage2D(GL_TEXTURE_2D, 0, internal_format, width, height, 0, format, GL_FLOAT,
        zeros(Float32, channels * width * height))
    glTexParameteri(GL_TEXTURE_2D, GL_TEXTURE_MIN_FILTER, filter)
    glTexParameteri(GL_TEXTURE_2D, GL_TEXTURE_MAG_FILTER, filter)
    glTexParameteri(GL_TEXTURE_2D, GL_TEXTURE_WRAP_S, GL_CLAMP_TO_EDGE)
    glTexParameteri(GL_TEXTURE_2D, GL_TEXTURE_WRAP_T, GL_CLAMP_TO_EDGE)
    return texture
end

"""Set the OpenGL viewport to the canvas and clear it with the display background."""
function begin_canvas(l::Layout)
    x, y, w, h = l.canvas
    glViewport(round(Int, x), round(Int, l.height - y - h), round(Int, w), round(Int, h))
    glEnable(GL_SCISSOR_TEST)
    glScissor(round(Int, x), round(Int, l.height - y - h), round(Int, w), round(Int, h))
    c = DISPLAY_BACKGROUND_COLOR
    glClearColor(c[1], c[2], c[3], c[4])
    glClear(GL_COLOR_BUFFER_BIT)
    glDisable(GL_SCISSOR_TEST)
    glDisable(GL_DEPTH_TEST)
    glEnable(GL_BLEND)
    glBlendFunc(GL_SRC_ALPHA, GL_ONE_MINUS_SRC_ALPHA)
    return nothing
end

"""
Point diameter in pixels for `n` particles: PARTICLE_SIZE up to FULL_SIZE_PARTICLES particles, smaller
above (point area ∝ 1/n, at least MIN_PARTICLE_SIZE), so that the display does not turn black.
"""
particle_size(n::Int) = max(MIN_PARTICLE_SIZE, PARTICLE_SIZE * sqrt(min(1f0, Float32(FULL_SIZE_PARTICLES) / max(n, 1))))

"""Draw the first `n` particle `positions` (all particles: a subset that changes every step would flicker)."""
function draw_particles(c::Canvas, l::Layout, positions::Vector{Point2f}, n::Int)
    n = min(n, length(positions), c.capacity)
    n > 0 || return nothing
    glUseProgram(c.particle_program)
    view = view_size(l)
    glUniform2f(c.loc_view_size, view[1], view[2])
    glUniform1f(c.loc_point_size, particle_size(n))
    glUniform4f(c.loc_color, 0f0, 0f0, 0f0, 1f0)
    glEnable(GL_PROGRAM_POINT_SIZE)
    glBindVertexArray(c.particle_vao)
    glBindBuffer(GL_ARRAY_BUFFER, c.particle_vbo)
    # New buffer storage each frame: the driver need not wait until the previous frame has been drawn
    glBufferData(GL_ARRAY_BUFFER, n * sizeof(Point2f), positions, GL_STREAM_DRAW)
    glDrawArrays(GL_POINTS, 0, n)
    glBindVertexArray(0)
    return nothing
end

"""
Draw the macroscopic values sent by the simulation (see `send_values!`) as heatmap over the
`domain` (its size in m), with colors linear or logarithmic (`log_scale`) in the values.
"""
function draw_heatmap(c::Canvas, l::Layout, domain::NTuple{2, Float32}, d::SharedData,
        color_range::NTuple{2, Float32}, log_scale::Bool)
    glPixelStorei(GL_UNPACK_ALIGNMENT, 4)
    glPixelStorei(GL_UNPACK_ROW_LENGTH, 0)
    glActiveTexture(GL_TEXTURE0)
    glBindTexture(GL_TEXTURE_2D, c.grid_values_texture)
    glTexSubImage2D(GL_TEXTURE_2D, 0, 0, 0, c.num_grid_cells..., GL_RED, GL_FLOAT, d.grid_values)
    glActiveTexture(GL_TEXTURE1)
    glBindTexture(GL_TEXTURE_2D, c.pixel_stencils_texture)
    if c.mesh_version != d.mesh_version # the walls have changed
        glTexSubImage2D(GL_TEXTURE_2D, 0, 0, 0, c.num_pixels..., GL_RGBA, GL_FLOAT, d.pixel_stencils)
        c.mesh_version = d.mesh_version
    end
    glActiveTexture(GL_TEXTURE2)
    glBindTexture(GL_TEXTURE_2D, c.cell_values_texture)
    rows = length(d.cell_values) ÷ CELL_VALUES_WIDTH
    glTexSubImage2D(GL_TEXTURE_2D, 0, 0, 0, CELL_VALUES_WIDTH, rows, GL_RED, GL_FLOAT, d.cell_values)
    glActiveTexture(GL_TEXTURE0)
    glUseProgram(c.heatmap_program)
    view = view_size(l)
    glUniform2f(c.loc_extent, domain[1] / view[1], domain[2] / view[2])
    glUniform1i(c.loc_grid_values, 0)
    glUniform1i(c.loc_pixel_stencils, 1)
    glUniform1i(c.loc_cell_values, 2)
    glUniform2f(c.loc_color_range, color_range[1], color_range[2])
    glUniform1i(c.loc_log_scale, GLint(log_scale))
    b = DISPLAY_BACKGROUND_COLOR
    glUniform4f(c.loc_nan_color, b[1], b[2], b[3], b[4])
    glBindVertexArray(c.heatmap_vao)
    glDrawArrays(GL_TRIANGLE_STRIP, 0, 4)
    glBindVertexArray(0)
    return nothing
end

"""Upload a logo as OpenGL texture (with mipmaps for smooth downscaling)."""
function logo_texture(img::Image)
    texture = gen_texture()
    glBindTexture(GL_TEXTURE_2D, texture)
    glPixelStorei(GL_UNPACK_ALIGNMENT, 1)
    glPixelStorei(GL_UNPACK_ROW_LENGTH, 0)
    glTexImage2D(GL_TEXTURE_2D, 0, GL_RGBA8, img.width, img.height, 0, GL_RGBA, GL_UNSIGNED_BYTE, img.pixels)
    glGenerateMipmap(GL_TEXTURE_2D)
    glTexParameteri(GL_TEXTURE_2D, GL_TEXTURE_MIN_FILTER, GL_LINEAR_MIPMAP_LINEAR)
    glTexParameteri(GL_TEXTURE_2D, GL_TEXTURE_MAG_FILTER, GL_LINEAR)
    glTexParameteri(GL_TEXTURE_2D, GL_TEXTURE_WRAP_S, GL_CLAMP_TO_EDGE)
    glTexParameteri(GL_TEXTURE_2D, GL_TEXTURE_WRAP_T, GL_CLAMP_TO_EDGE)
    return texture
end


#=
Overlay, drawn with ImGui's background draw list (after the canvas, before the menu)
=#
"""Walls (polylines separated by NaN points), clipped to the canvas."""
function draw_walls(dl::Ptr{lib.ImDrawList}, l::Layout, walls::Vector{Point2f}, buffer::Vector{lib.ImVec2})
    x, y, w, h = l.canvas
    lib.ImDrawList_PushClipRect(dl, lib.ImVec2(x, y), lib.ImVec2(x + w, y + h), true)
    n = 0
    for i in eachindex(walls)
        p = walls[i]
        if isnan(p[1])
            n >= 2 && add_polyline(dl, buffer, n)
            n = 0
        else
            n += 1
            n > length(buffer) && resize!(buffer, 2 * length(buffer))
            sx, sy = to_screen(l, p)
            buffer[n] = lib.ImVec2(sx, sy)
        end
    end
    n >= 2 && add_polyline(dl, buffer, n)
    lib.ImDrawList_PopClipRect(dl)
    return nothing
end

function add_polyline(dl, buffer::Vector{lib.ImVec2}, n::Int)
    GC.@preserve buffer begin
        ig.AddPolyline(dl, pointer(buffer), n, COLOR_WALL, WALL_LINE_WIDTH, 0)
    end
end

"""
Rounded canvas corners: each corner outside the quarter circle is filled with the background color
(the polygon reaches 1 px beyond the canvas, so no anti-aliasing seam remains at the border).
"""
function draw_rounded_corners(dl::Ptr{lib.ImDrawList}, l::Layout)
    x, y, w, h = l.canvas
    r = l.ui * SCENE_CORNER_RADIUS
    # corner, center of the arc, start angle (ImGui: y points down, angles clockwise from +x)
    for (cx, cy, mx, my, a) in ((x, y, x + r, y + r, 1.0f0π), (x + w, y, x + w - r, y + r, 1.5f0π),
                                (x + w, y + h, x + w - r, y + h - r, 0f0), (x, y + h, x + r, y + h - r, 0.5f0π))
        # ImGui's concave fill needs a clockwise polygon (on screen): corner, then the arc backwards
        lib.ImDrawList_PathLineTo(dl, vec2((cx + sign(cx - mx), cy + sign(cy - my))))
        lib.ImDrawList_PathArcTo(dl, vec2((mx, my)), r, a + 0.5f0π, a, 0)
        lib.ImDrawList_PathFillConcave(dl, COLOR_BACKGROUND)
    end
    return nothing
end
