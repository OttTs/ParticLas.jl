"""
    ParticLas.GUI

Fullscreen window with [Dear ImGui](https://github.com/ocornut/imgui) (CImGui.jl) and OpenGL
(ModernGL.jl): the display (particles or a heatmap of density, velocity, temperature; walls can be
drawn with the mouse) and the menu (inflow conditions, wall interaction, plot type, example shapes).
The GUI exchanges data with the simulation task once per frame via the SwapChannel.

Also contains the autopilot (scripted GUI actions) and the frame log for benchmarks.

Everything the GUI needs at runtime (font, logos, languages, example shapes) is embedded at
precompile time, and the GUI code is type stable, so that the app can be compiled with
`juliac --trim` (see `app/build.jl`).
"""
module GUI

export BENCHMARK_SCENARIO, summarize_frame_log

import CImGui as ig
const lib = ig.lib
using ModernGL
using GLFW_jll: libglfw
using Zlib_jll: libz
using GeometryBasics: Point2f
using Printf: @printf
using Statistics: quantile

using ..Solver: DOMAIN_HEIGHT, DEFAULT_ASPECT_RATIO, CELL_SUBDIVISION, MASS, BOLTZMANN_CONST, INFLOW_TEMPERATURE,
    DEFAULT_ALTITUDE, DEFAULT_VELOCITY, DEFAULT_ACCOMMODATION_COEFFICIENT, altitude_to_density, speed_of_sound
using ..ParticLas: Config, SwapChannel, SharedData, CELL_VALUES_WIDTH, data, swap!, isclosed

"""Root of the repository: languages, examples, logos and the font are embedded from here."""
const PARTICLAS_DIR = normpath(joinpath(@__DIR__, "..", ".."))

include("constants.jl")
include("glfw.jl")       # minimal GLFW bindings (window, events)
include("png.jl")        # reading the logos, writing screenshots
include("resources.jl")  # languages, example shapes, font, logos (embedded)
include("canvas.jl")     # OpenGL: particles, heatmap; walls and overlays on the canvas
include("widgets.jl")    # Makie-style slider, toggle, buttons; style
include("menu.jl")       # GUI state, menu layout, actions, drawing walls
include("autopilot.jl")  # scripted actions, frame log
include("window.jl")     # run_gui: window, frame loop, data exchange with the simulation

end
