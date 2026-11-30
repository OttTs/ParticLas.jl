#=
Whole-app benchmark with the autopilot: GUI + simulation + plotting, no user input needed.
Opens a fullscreen window and replays `BENCHMARK_SCENARIO` (~16 s per run).

    julia --project=benchmark -t 2 benchmark/app.jl [label]          # one run, default weighting
    julia --project=benchmark -t 2 benchmark/app.jl --sweep [label]  # more particles until the target is missed

Use at least 2 threads, otherwise GUI and simulation share one thread.
The particle count is set by the physics: N ≈ density / weighting. The sweep therefore lowers the
weighting factor step by step. Target: 60 fps with ≥1 simulation step per frame (see `summarize_frame_log`).
Results: benchmark/results/app_<label>*.csv (per-frame logs) and app_sweep_<label>.csv
=#
include("common.jl")

const SWEEP_FACTORS = [1, 2, 3, 4, 6, 8, 12, 16, 24, 32] # particles relative to the default weighting

"""
Estimated freestream particle count at the lowest altitude (densest inflow) for a weighting, in the
default domain (1920×1080 screen). The domain follows the aspect ratio of the screen: the particle
count, and with it the results, differ on screens with another aspect ratio.
"""
function freestream_particles(weighting)
    ρ = S.altitude_to_density(G.MIN_ALTITUDE)
    return ρ / (S.MASS * S.particle_weighting(ρ, weighting)) * S.DEFAULT_ASPECT_RATIO * S.DOMAIN_HEIGHT^2
end

function run_app(label; factor=1.0)
    weighting = S.WEIGHTING / factor
    file = result_path("app", label)
    # Buffer: room for the compression in front of the shape
    max_particles = round(Int, 2.5 * freestream_particles(weighting))
    @printf("weighting %.3g (×%g particles), buffer %d → %s\n", weighting, factor, max_particles, file)
    run_particlas(; scenario=BENCHMARK_SCENARIO, log=file, seed=1,
        weighting, max_particles, show_stats=true)
    return (; factor, weighting, max_particles, summarize_frame_log(file)...)
end

function sweep(label)
    rows = []
    for factor in SWEEP_FACTORS
        r = run_app("$(label)_x$(factor)"; factor)
        push!(rows, r)
        r.target_met || break
    end
    println("\n", machine_info())
    @printf("%8s %10s %8s %8s %10s %10s %8s %12s %8s\n",
        "factor", "particles", "fps", "p50 ms", "p99 ms", "slow %", "GC ms", "steps/frame", "target")
    for r in rows
        @printf("%8g %10d %8.1f %8.2f %10.2f %10.1f %8.0f %12.2f %8s\n", r.factor, r.particles, r.fps,
            r.frame_p50, r.frame_p99, 100r.slow_fraction, r.gc_ms, r.steps_per_frame, r.target_met ? "✓" : "✗")
    end
    best = findlast(r -> r.target_met, rows)
    println(isnothing(best) ? "Target missed already at the default weighting." :
        "Max particles meeting the target: ≈ $(rows[best].particles) (×$(rows[best].factor))")
    write_csv(result_path("app_sweep", label), rows; comment=machine_info())
end

Threads.nthreads(:default) < 2 && @warn "Run with at least 2 threads (julia -t 2), otherwise GUI and simulation share a thread"
if get(ARGS, 1, "") == "--sweep"
    sweep(get(ARGS, 2, Dates.format(now(), "yyyymmdd_HHMMSS")))
else
    run_app(get(ARGS, 1, Dates.format(now(), "yyyymmdd_HHMMSS")))
end
