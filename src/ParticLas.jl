"""
    ParticLas

Interactive particle simulation of a rarefied gas flow (e.g. the atmosphere at 80–110 km altitude)
around objects drawn by the user. Start with [`run_particlas`](@ref).

Structure:
- [`ParticLas.Solver`](@ref): the simulation, independent of the GUI
- [`ParticLas.GUI`](@ref): the window (Dear ImGui, OpenGL): display, menu, autopilot
- this module: configuration, communication between simulation and GUI, entry points
"""
module ParticLas

export run_particlas, Config
# Solver
export Simulation, step!, seed_particles!, set_conditions!, add_walls!, delete_walls!, num_particles
export altitude_to_density, Point2
# GUI
export BENCHMARK_SCENARIO, summarize_frame_log

using GeometryBasics: Point2f, Vec3
using LinearAlgebra: norm
using Random
using TimerOutputs: @timeit
import Polyester # see `main` (trimming)

include("Solver/Solver.jl")
using .Solver
using .Solver: WEIGHTING, DEFAULT_MAX_PARTICLES, DEFAULT_TIME_STEP, DEFAULT_ALTITUDE, DEFAULT_VELOCITY,
    DEFAULT_ACCOMMODATION_COEFFICIENT, DEFAULT_ASPECT_RATIO, CELL_SUBDIVISION, BOLTZMANN_CONST, calculate_moments

include("config.jl")          # Config: runtime settings
include("channel.jl")         # SwapChannel: data exchange between simulation and GUI
include("simulation_loop.jl") # run_simulation: the simulation task

include("GUI/GUI.jl")
using .GUI

include("app.jl")             # entry point of the standalone app (juliac)

"""
    run_particlas(lang="english"; kwargs...)

Start ParticLas: the simulation runs in a background task, the GUI on the calling thread.
Returns the [`Simulation`](@ref) when the window is closed; with `timings=true`, inspect `sim.timer`.
`lang` selects the language (`"english"`, `"german"`, see `languages/`).
Keyword arguments are passed to [`Config`](@ref), e.g. `weighting`, `seed`, `show_stats`, `fullscreen`,
`resolution`, `vsync`.

Start Julia with several threads (e.g. `julia -t auto`): the simulation uses all default threads.

# Examples
```julia-repl
julia> run_particlas()
julia> sim = run_particlas("german"; show_stats=true, timings=true)
julia> run_particlas(; scenario=BENCHMARK_SCENARIO, log="frames.csv", seed=1)
```
"""
function run_particlas(lang::AbstractString="english"; kwargs...)
    config = Config(; kwargs...)
    actions = isnothing(config.scenario) ? GUI.Action[] : GUI.parse_scenario(config.scenario)
    return run_app(config, GUI.get_strings(lang), actions)
end

function run_app(config::Config, strings::GUI.Strings, actions::Vector{GUI.Action})
    # The RNGs of the simulation are derived from the global RNG
    isnothing(config.seed) || Random.seed!(config.seed)
    # The window comes first: the domain gets the aspect ratio of its display area, so that the
    # display shows the domain undistorted, whatever the size of the screen or window
    window = GUI.open_window(config)
    try
        sim = Simulation(config; aspect_ratio=GUI.display_aspect_ratio(window))
        channel = SwapChannel(3, config.max_particles, sim.mesh.num_grid_cells)
        SIMULATION_ERROR[] = nothing
        task = Threads.@spawn :default simulation_task(sim, channel)
        try
            GUI.run_gui(window, sim.mesh.length, channel, config, strings, actions)
        finally
            close(channel) # stops the simulation
            wait(task)
        end
        isnothing(SIMULATION_ERROR[]) || error("Simulation crashed, see ParticLas.last_simulation_error()")
        return sim
    finally
        GUI.close_window(window)
    end
end

"""Run the simulation loop. If it crashes, the error is kept and the channel is closed, which closes the GUI."""
function simulation_task(sim::Simulation, channel::SwapChannel)
    try
        run_simulation(sim, channel)
    catch e
        # Kept for `last_simulation_error()` (showing it here is not trimmable)
        SIMULATION_ERROR[] = (e, catch_backtrace())
        close(channel)
    end
    return nothing
end

const SIMULATION_ERROR = Ref{Any}(nothing)

"""The error of the simulation task of the last run (with its backtrace), or `nothing`."""
last_simulation_error() =
    isnothing(SIMULATION_ERROR[]) ? nothing : CapturedException(SIMULATION_ERROR[]...)

end
