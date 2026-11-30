#=
Resources, embedded at precompile time

GUI strings (`languages/*.jl`), example shapes (`examples/*.jl`), the font and the logos become
constants and functions of this module. The app therefore reads no files at runtime and needs no
`include`/`eval`, which trimmed executables do not support.
=#

"""GUI strings of one language (see `languages/*.jl`)."""
struct Strings
    inflow_conditions::String
    altitude::String
    velocity::String
    wall_interaction::String
    collisions::String
    specular::String
    diffuse::String
    plotting::String
    menu_options::NTuple{4, String}
    display::String
    averaging::String
    shapes::String
    shape_labels::NTuple{4, String} # row by row, same order as SHAPE_NAMES
    remove_walls::String
    remove_particles::String
    play::String
    pause::String
    footer::String
end

function Strings(s::NamedTuple)
    return Strings(s.inflow_conditions, s.altitude, s.velocity, s.wall_interaction, s.collisions,
        s.specular, s.diffuse, s.plotting, Tuple(s.menu_options), s.display, s.averaging, s.shapes,
        Tuple(vec(permutedims(s.shape_labels))), s.remove_walls, s.remove_particles, s.play, s.pause,
        s.footer)
end

# Each language file contains a single NamedTuple literal. List of `name => strings` pairs.
const LANGUAGES = let
    languages = Pair{String, Strings}[]
    dir = joinpath(PARTICLAS_DIR, "languages")
    for file in sort(readdir(dir))
        endswith(file, ".jl") || continue
        path = joinpath(dir, file)
        include_dependency(path)
        strings = Core.eval(@__MODULE__, Meta.parseall(read(path, String)))::NamedTuple
        push!(languages, first(splitext(file)) => Strings(strings))
    end
    languages
end

"""GUI strings of a language (`"english"`, `"german"`, … = file names in `languages/`)."""
function get_strings(language::AbstractString)
    for (name, strings) in LANGUAGES
        name == language && return strings
    end
    throw(ArgumentError("unknown language \"$language\", available: $(join(first.(LANGUAGES), ", "))"))
end

#=
Example shapes: the code of each file becomes the body of a function `shape_points_<i>()`,
so a shape may also be computed anew on every click (e.g. with random points).
A final assignment (`pts = draw_circle()`) is replaced by its value: otherwise `pts` would be a
local variable of `shape_points_<i>` that the inner function captures (boxed, type unstable).
=#
const SHAPE_NAMES = Tuple(Symbol(first(splitext(f))) for f in vec(permutedims(SHAPE_FILES))) # row by row

for (i, file) in enumerate(vec(permutedims(SHAPE_FILES)))
    path = joinpath(PARTICLAS_DIR, "examples", file)
    include_dependency(path)
    statements = filter(x -> !(x isa LineNumberNode), Meta.parseall(read(path, String)).args)
    last_statement = statements[end]
    if Meta.isexpr(last_statement, :(=)) && last_statement.args[1] isa Symbol
        statements[end] = last_statement.args[2]
    end
    body = Expr(:block, statements...)
    @eval $(Symbol(:shape_points_, i))() = convert(Vector{Point2f}, $body)::Vector{Point2f}
end

"""Points of example shape `i` (index into `SHAPE_NAMES`) in mesh coordinates."""
shape_points(i::Int) = i == 1 ? shape_points_1() : i == 2 ? shape_points_2() : i == 3 ? shape_points_3() : shape_points_4()

"""Points of an example shape by name (`:triangle`, `:circle`, `:diamond`, `:capsule`)."""
function shape_points(name::Symbol)
    i = findfirst(==(name), SHAPE_NAMES)
    isnothing(i) && throw(ArgumentError("unknown shape $name, available: $(join(SHAPE_NAMES, ", "))"))
    return shape_points(i)
end

# Fonts: Inter (https://github.com/rsms/inter, files from TeX Live), SIL Open Font License (fonts/LICENSE-Inter.txt)
function read_font(file::String)
    path = joinpath(PARTICLAS_DIR, "fonts", file)
    include_dependency(path)
    return read(path)
end
const FONT_DATA = read_font("Inter-Regular.otf")
const BOLD_FONT_DATA = read_font("Inter-Bold.otf")

"""Logo image, shown with `height` pixels, centered at `offset` from the top center of the menu."""
struct Logo
    image::Image
    height::Int
    offset::NTuple{2, Int}
end

# Logos are shrunk to about twice their display size (sharp, with mipmapping, and a smaller app)
function Logo(file::String, height::Int, offset::NTuple{2, Int})
    path = joinpath(PARTICLAS_DIR, "logos", file)
    include_dependency(path)
    image = read_png(path)
    return Logo(downscale(image, max(1, image.height ÷ (2 * height))), height, offset)
end

# Logos at the top of the menu
const LOGOS = (
    Logo("irs.png", 70, (-125, 64)),
    Logo("piclas.png", 60, (125, 64)),
    Logo("particlas.png", 100, (0, 64)),
)
