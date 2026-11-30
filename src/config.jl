#=
Runtime configuration of a ParticLas run (simulation and GUI)

Everything that should be adjustable without recompiling (e.g. for benchmarks) lives here.
The defaults of the simulation are defined in Solver/constants.jl.
=#

"""
    Config(; kwargs...)

Runtime settings of a ParticLas run.

# Keywords
- `max_particles`: size of the particle buffer, i.e. the maximum number of simulation particles
- `weighting`: physical particles per simulation particle at the default altitude (it changes with
  the altitude, see `particle_weighting`). The number of simulation particles is ∝ 1/weighting,
  so this is the knob for "more particles"
- `time_step`: simulation time step in seconds
- `vsync`: synchronize the frames with the display instead of timing them (60 fps: every refresh of a
  60 Hz display, every second of a 120 Hz display, …; displays with other rates deviate from 60 fps)
- `fullscreen`: fullscreen on the primary monitor, otherwise a window of size `resolution`
- `resolution`: window size `(width, height)` in pixels if not `fullscreen`. If the height is less than
  ≈ 915 pixels, the menu and fonts are scaled down to fit. The simulation domain gets the aspect ratio
  of the display area of the window or screen (see [`Simulation`](@ref)): a wider display shows a
  longer domain
- `seed`: seed for the random number generator (`nothing` = random)
- `show_stats`: show the statistics overlay (fps, sim steps/s, particles) at startup; toggle with F1
- `timings`: measure the time spent in each simulation section (see `Simulation.timer`)
- `scenario`: scripted GUI actions to replay (see [`BENCHMARK_SCENARIO`](@ref)); `nothing` = manual use
- `log`: CSV file for per-frame statistics, written when the window is closed (`nothing` = no log)
- `screenshot_dir`: folder for the screenshots of the scenario action `:screenshot`
"""
Base.@kwdef struct Config
    max_particles::Int = DEFAULT_MAX_PARTICLES
    weighting::Float64 = WEIGHTING
    time_step::Float64 = DEFAULT_TIME_STEP
    vsync::Bool = false
    fullscreen::Bool = true
    resolution::Tuple{Int, Int} = (1600, 900)
    seed::Union{Nothing, Int} = nothing
    show_stats::Bool = false
    timings::Bool = false
    scenario::Union{Nothing, Vector} = nothing
    log::Union{Nothing, String} = nothing
    screenshot_dir::String = "."
end

"""Simulation with the settings of a `Config` and a domain with `aspect_ratio` (see `Simulation`)."""
Solver.Simulation(config::Config; aspect_ratio=DEFAULT_ASPECT_RATIO) = Simulation(;
    config.max_particles, config.weighting, config.time_step, config.timings, aspect_ratio)
