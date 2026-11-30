#=
Benchmark of the individual simulation functions ("kernels").

    julia --project=benchmark [-t N] benchmark/kernels.jl [label]

For each particle count and wall setup, every kernel is timed (median over samples) and its
allocations are reported. The particles are reset before each sample since the kernels modify them.
Results: printed table + benchmark/results/kernels_<label>.csv
=#
include("common.jl")

const PARTICLE_COUNTS = [10^5, 3 * 10^5, 6 * 10^5]
const WALL_SETUPS = [:none, :capsule]
const SECONDS_PER_KERNEL = 0.5

# Data buffers for `send!` (as used by the GUI)
send_data(variable) = (d = ParticLas.SharedData(); d.variable_to_plot = variable; d)
const SEND_PARTICLES = send_data(:particles)
const SEND_DENSITY = send_data(:ρ)
const NO_AVERAGE = ParticLas.Average()

const KERNELS = [
    "insert"                => sim -> S.insert_particles!(sim.particles, sim.mesh, sim.time_step),
    "move"                  => sim -> S.move_particles!(sim.particles, sim.mesh, sim.time_step, sim.rngs),
    "sort"                  => sim -> S.sort_particles!(sim.particles, sim.mesh),
    "collisions"            => sim -> S.collide_particles!(sim),
    "macroscopic values"    => sim -> S.collide_particles!(sim; relax=false),
    "send (particles)"      => sim -> ParticLas.send!(sim, SEND_PARTICLES, NO_AVERAGE),
    "send (density)"        => sim -> ParticLas.send!(sim, SEND_DENSITY, NO_AVERAGE),
    "step! (total)"         => sim -> step!(sim),
]

function benchmark_kernels()
    rows = []
    println(machine_info(), "\n")
    @printf("%-22s %8s %8s %10s %10s %8s %10s\n", "kernel", "N", "walls", "median ms", "ns/part.", "allocs", "bytes")
    for walls in WALL_SETUPS, n in PARTICLE_COUNTS
        sim = make_sim(n; walls)
        snap = snapshot(sim)
        for (name, kernel) in KERNELS
            b = @be restore!(sim, snap) kernel evals=1 seconds=SECONDS_PER_KERNEL
            t = median(b).time
            s = median(b)
            @printf("%-22s %8d %8s %10.3f %10.2f %8d %10d%s\n", name, n, walls, 1e3t, 1e9t / n,
                s.allocs, s.bytes, s.allocs > 0 ? "  ⚠ allocates" : "")
            push!(rows, (; kernel=name, n, walls, median_ms=1e3t, min_ms=1e3minimum(b).time,
                ns_per_particle=1e9t / n, allocs=s.allocs, bytes=s.bytes, samples=length(b.samples)))
        end
        println()
    end
    return rows
end

rows = benchmark_kernels()
write_csv(result_path("kernels", get(ARGS, 1, nothing)), rows; comment=machine_info())
