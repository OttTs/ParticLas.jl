#=
Headless simulation benchmark: full `step!` throughput.

    julia --project=benchmark -t N benchmark/sim.jl [label]       # current thread count
    julia --project=benchmark benchmark/sim.jl --threads [label]  # runs 1, 2, 4, 8, ... threads

Repeats bursts of steps from the same seeded state (particles slowly leave the domain, so the
state is reset after each burst). Reports step time (median, p90), steps/s, ns per particle and
step!s per 60 Hz frame, i.e. whether the 60 fps target with ≥1 step per frame is met.
Results: benchmark/results/sim_<label>.csv (one row per thread count, particle count, walls)
=#
include("common.jl")

const PARTICLE_COUNTS = [10^5, 2 * 10^5, 4 * 10^5, 6 * 10^5]
const WALL_SETUPS = [:none, :capsule]
const BURSTS = 10
const STEPS_PER_BURST = 10

function benchmark_sim()
    rows = []
    nthreads = Threads.nthreads(:default)
    @printf("%8s %8s %8s %10s %10s %10s %10s %12s\n",
        "threads", "N", "walls", "median ms", "p90 ms", "steps/s", "ns/part.", "steps/frame")
    for walls in WALL_SETUPS, n in PARTICLE_COUNTS
        sim = make_sim(n; walls)
        snap = snapshot(sim)
        for _ in 1:3; step!(sim); end # warm-up
        times = Float64[]
        particles = Int[]
        for _ in 1:BURSTS
            restore!(sim, snap)
            for _ in 1:STEPS_PER_BURST
                push!(times, @elapsed step!(sim))
                push!(particles, num_particles(sim))
            end
        end
        t, t90 = quantile(times, (0.5, 0.9))
        n_mean = round(Int, mean(particles))
        steps_per_frame = (1 / 60) / t
        @printf("%8d %8d %8s %10.2f %10.2f %10.1f %10.2f %12.2f%s\n", nthreads, n_mean, walls,
            1e3t, 1e3t90, 1 / t, 1e9t / n_mean, steps_per_frame, steps_per_frame < 1 ? "  ✗" : "  ✓")
        push!(rows, (; threads=nthreads, n=n_mean, walls, median_ms=1e3t, p90_ms=1e3t90,
            steps_per_s=1 / t, ns_per_particle=1e9t / n_mean, steps_per_frame))
    end
    return rows
end

# Run this script in subprocesses with 1, 2, 4, ... threads and merge the results
function benchmark_threads(label)
    thread_counts = filter(<=(Sys.CPU_THREADS), [1, 2, 4, 8, 16, 32])
    files = String[]
    for t in thread_counts
        file = result_path("sim", "$(label)_t$t")
        run(`$(Base.julia_cmd()) --project=$(@__DIR__) -t $t $(@__FILE__) $(label)_t$t`)
        push!(files, file)
    end
    # Merge into one file
    lines = [readlines(f) for f in files]
    open(result_path("sim", label), "w") do io
        println(io, "# ", machine_info(threads=false))
        println(io, lines[1][2]) # header
        foreach(l -> foreach(r -> println(io, r), l[3:end]), lines)
    end
    foreach(rm, files)
    println("Merged results written to ", result_path("sim", label))
end

if get(ARGS, 1, "") == "--threads"
    benchmark_threads(get(ARGS, 2, Dates.format(now(), "yyyymmdd_HHMMSS")))
else
    println(machine_info())
    rows = benchmark_sim()
    write_csv(result_path("sim", get(ARGS, 1, nothing)), rows; comment=machine_info())
end
