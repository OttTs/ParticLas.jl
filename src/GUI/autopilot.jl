#=
Autopilot and frame log

The autopilot replays a scenario: a list of `time => action` pairs (time in seconds since the
first frame). Actions use the same code paths as the GUI widgets (`set_altitude!`, `add_shape!`, ...):

    :play, :pause                 play button (only clicked if needed)
    :remove_walls, :remove_particles
    :fill                         fill the domain with the freestream density
    :quit                         close button
    :altitude => km, :velocity => m/s, :accommodation => 0..1     sliders
    :collisions => true/false     toggle
    :plot => :particles/:ρ/:u/:T  menu
    :averaging => true/false      toggle: plot time-averaged density, velocity, temperature
    :shape => :triangle/:circle/:diamond/:capsule                 shape buttons
    :screenshot                   save screenshot_<n>.png (n = 1, 2, …) to `Config.screenshot_dir`
    :mouse_x => x, :mouse_y => y  scripted mouse position (mesh coordinates, e.g. to draw walls)
    :mouse_down, :mouse_up        scripted left mouse button

The scenario is converted to a concrete type (`Action`), so that the replay code is trimmable.

The frame log records per-frame statistics (frame time, sim steps, particles, waiting time, GC time),
written as CSV when the window is closed. `summarize_frame_log` evaluates it against the target
of 60 fps with at least one simulation step per frame.
=#

"""
Scenario for benchmarks of the whole app (≈16 s): dense inflow, capsule, all plot types, sliders.
"""
const BENCHMARK_SCENARIO = [
    0.0 => :altitude => MIN_ALTITUDE, # highest density → most particles
    0.0 => :fill,
    0.0 => :play,
    2.0 => :shape => :capsule,
    5.0 => :plot => :ρ,
    7.0 => :plot => :u,
    9.0 => :plot => :T,
    11.0 => :plot => :particles,
    12.0 => :accommodation => 1.0,
    14.0 => :velocity => MAX_VELOCITY,
    16.0 => :quit,
]

"""A scripted GUI action at `time` (s after the first frame). `value`: slider value, menu index, …"""
struct Action
    time::Float64
    kind::Symbol
    value::Float64
end

"""Convert a scenario (`time => :action` or `time => :action => value`) to `Action`s."""
function parse_scenario(scenario)::Vector{Action}
    actions = Action[]
    for (time, action) in scenario
        if action isa Symbol
            push!(actions, Action(time, action, NaN))
        else
            kind, value = action
            v = kind == :plot ? findfirst(==(value), PLOT_VARIABLES) :
                kind == :shape ? findfirst(==(value), SHAPE_NAMES) :
                value
            isnothing(v) && throw(ArgumentError("unknown value $value for autopilot action $kind"))
            push!(actions, Action(time, kind, Float64(v)))
        end
    end
    return sort!(actions; by=a -> a.time)
end

const BENCHMARK_ACTIONS = parse_scenario(BENCHMARK_SCENARIO)

mutable struct ScenarioPlayer
    actions::Vector{Action}
    next::Int
    start::Float64
    screenshots::Int
end
ScenarioPlayer(actions::Vector{Action}) = ScenarioPlayer(actions, 1, NaN, 0)

is_mouse_action(a::Action) = a.kind in (:mouse_x, :mouse_y, :mouse_down, :mouse_up)

"""
Perform all actions that are due. Mouse actions with different times go to different frames
(e.g. after a slow frame), so that a scripted drag is still seen as press, moves, release.
"""
function advance!(player::ScenarioPlayer, gui::GuiState, channel, screenshot_dir::String)
    isnan(player.start) && (player.start = time())
    t = time() - player.start
    mouse_time = NaN
    while player.next <= length(player.actions) && player.actions[player.next].time <= t
        a = player.actions[player.next]
        if is_mouse_action(a)
            !isnan(mouse_time) && a.time != mouse_time && break # next frame
            mouse_time = a.time
        end
        if a.kind == :screenshot
            player.screenshots += 1
            gui.screenshot = joinpath(screenshot_dir, string("screenshot_", player.screenshots, ".png"))
        else
            perform!(gui, channel, a)
        end
        player.next += 1
    end
    return nothing
end

function perform!(gui::GuiState, channel, a::Action)
    k = a.kind
    if k == :play
        is_paused(channel) && toggle_play!(channel)
    elseif k == :pause
        is_paused(channel) || toggle_play!(channel)
    elseif k == :remove_walls
        remove_walls!(gui, channel)
    elseif k == :remove_particles
        remove_particles!(channel)
    elseif k == :fill
        fill_particles!(channel)
    elseif k == :quit
        gui.quit = true
    elseif k == :altitude
        set_altitude!(gui, channel, a.value)
    elseif k == :velocity
        set_velocity!(gui, channel, a.value)
    elseif k == :accommodation
        set_accommodation!(gui, channel, a.value)
    elseif k == :collisions
        set_collisions!(gui, channel, a.value != 0)
    elseif k == :plot
        set_plot!(gui, channel, round(Int, a.value))
    elseif k == :averaging
        set_averaging!(gui, channel, a.value != 0)
    elseif k == :shape
        add_shape!(gui, channel, round(Int, a.value))
    elseif k == :mouse_x
        gui.mouse_scripted = true
        gui.mouse_position = Point2f(a.value, gui.mouse_position[2])
    elseif k == :mouse_y
        gui.mouse_scripted = true
        gui.mouse_position = Point2f(gui.mouse_position[1], a.value)
    elseif k == :mouse_down
        gui.mouse_scripted = true
        gui.mouse_down = true
    elseif k == :mouse_up
        gui.mouse_down = false
    else
        throw(ArgumentError("unknown autopilot action"))
    end
    return nothing
end


"""Per-frame statistics of a GUI run."""
struct FrameLog
    time::Vector{Float64}         # s since the first frame
    frame_ms::Vector{Float64}     # time since the previous frame
    steps::Vector{Int}            # simulation steps finished during this frame
    particles::Vector{Int}
    swap_wait_ms::Vector{Float64} # time the GUI waited for the simulation
    gc_ms::Vector{Float64}        # garbage collection time during this frame
    FrameLog() = new((sizehint!(T[], 100_000) for T in (Float64, Float64, Int, Int, Float64, Float64))...)
end

function record!(log::FrameLog, frame_s, steps, particles, swap_wait_ns, gc_ns)
    t = isempty(log.time) ? 0.0 : log.time[end] + frame_s
    push!(log.time, t)
    push!(log.frame_ms, 1e3 * frame_s)
    push!(log.steps, steps)
    push!(log.particles, particles)
    push!(log.swap_wait_ms, 1e-6 * swap_wait_ns)
    push!(log.gc_ms, 1e-6 * gc_ns)
    return nothing
end

# Written value by value: a `println` with many arguments of different types is not trimmable
function write_frame_log(path::AbstractString, log::FrameLog; comment::AbstractString="")
    mkpath(dirname(abspath(path)))
    open(path, "w") do io
        if !isempty(comment)
            print(io, "# ")
            println(io, comment)
        end
        println(io, "time,frame_ms,steps,particles,swap_wait_ms,gc_ms")
        for i in eachindex(log.time)
            print(io, log.time[i]); print(io, ',')
            print(io, log.frame_ms[i]); print(io, ',')
            print(io, log.steps[i]); print(io, ',')
            print(io, log.particles[i]); print(io, ',')
            print(io, log.swap_wait_ms[i]); print(io, ',')
            println(io, log.gc_ms[i])
        end
    end
    return nothing
end

function read_frame_log(path)
    log = FrameLog()
    for line in eachline(path)
        (startswith(line, "#") || startswith(line, "time")) && continue
        t, f, s, p, w, g = split(line, ",")
        push!(log.time, parse(Float64, t)); push!(log.frame_ms, parse(Float64, f))
        push!(log.steps, parse(Int, s)); push!(log.particles, parse(Int, p))
        push!(log.swap_wait_ms, parse(Float64, w)); push!(log.gc_ms, parse(Float64, g))
    end
    return log
end

"""
    summarize_frame_log(log_or_path; skip=2.0, fps=60)

Statistics of a frame log, ignoring the first `skip` seconds (warm-up).
`target_met`: median frame time ≤ 1/fps (+5%), at most 5% of frames slower than 1.25/fps and
on average at least one simulation step per frame.
"""
summarize_frame_log(path::AbstractString; kwargs...) = summarize_frame_log(read_frame_log(path); kwargs...)
function summarize_frame_log(log::FrameLog; skip=2.0, fps=60)
    idx = findall(>=(skip), log.time)
    isempty(idx) && return nothing
    frame = log.frame_ms[idx]
    budget = 1000 / fps
    frame_p50, frame_p99 = quantile(frame, 0.5), quantile(frame, 0.99)
    slow_fraction = count(>(1.25 * budget), frame) / length(frame)
    steps_per_frame = sum(log.steps[idx]) / length(idx)
    return (;
        frames = length(idx),
        particles = round(Int, sum(log.particles[idx]) / length(idx)),
        fps = 1000 / (sum(frame) / length(frame)),
        frame_p50, frame_p99, slow_fraction, steps_per_frame,
        swap_wait_ms = sum(log.swap_wait_ms[idx]) / length(idx),
        gc_ms = sum(log.gc_ms[idx]),
        target_met = frame_p50 <= 1.05 * budget && slow_fraction <= 0.05 && steps_per_frame >= 1,
    )
end

function print_summary(io::IO, s)
    isnothing(s) && return println(io, "Frame log too short for a summary")
    @printf(io, "particles %d | fps %.1f | frame p50 %.2f ms, p99 %.2f ms | slow frames %.1f%% | steps/frame %.2f | GUI waits %.2f ms/frame | GC %.0f ms | target %s\n",
        s.particles, s.fps, s.frame_p50, s.frame_p99, 100 * s.slow_fraction, s.steps_per_frame,
        s.swap_wait_ms, s.gc_ms, s.target_met ? "met ✓" : "missed ✗")
end
