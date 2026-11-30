#=
Shared helpers for the benchmark scripts.
Run the scripts with the benchmark environment, e.g. `julia --project=benchmark benchmark/kernels.jl`.
=#
using ParticLas
using Chairmarks
using Statistics
using Printf
using Random
using Dates

const S = ParticLas.Solver # internals
const G = ParticLas.GUI
const RESULTS_DIR = joinpath(@__DIR__, "results")

"""
    make_sim(n; walls=:none, seed=1)

Simulation with `n` uniformly seeded particles and up-to-date cell values (sums, relaxation
parameters). `walls` is `:none` or the name of an example shape (e.g. `:capsule`).
The particle buffer has 20% free slots so that inserting particles is possible.
"""
function make_sim(n; walls=:none, seed=1)
    Random.seed!(seed)
    sim = Simulation(Config(max_particles=max(1000, round(Int, 1.2n))))
    walls == :none || add_walls!(sim, G.shape_points(walls))
    seed_particles!(sim, n)
    step!(sim, (pause=true, do_collisions=false)) # only computes the cell values
    return sim
end

"""Copy of the particle state (incl. the cell ranges of the sorted particles), see `restore!`."""
snapshot(sim) = (copy(sim.particles.position), copy(sim.particles.velocity), sim.particles.n, copy(sim.mesh.cell_start))

"""Reset the particles to a snapshot (benchmarked functions modify them)."""
function restore!(sim, snap)
    copyto!(sim.particles.position, snap[1])
    copyto!(sim.particles.velocity, snap[2])
    sim.particles.n = snap[3]
    copyto!(sim.mesh.cell_start, snap[4])
    return sim
end

"""One-line description of the machine and Julia setup."""
machine_info(; threads=true) = string(
    strip(Sys.cpu_info()[1].model), ", ", Sys.CPU_THREADS, " logical cores, Julia ", VERSION,
    threads ? string(", ", Threads.nthreads(:default), " thread(s)") : ""
)

"""Write `rows` (vector of NamedTuples) as CSV with a comment header."""
function write_csv(path, rows; comment="")
    mkpath(dirname(path))
    open(path, "w") do io
        isempty(comment) || println(io, "# ", comment)
        println(io, join(keys(first(rows)), ","))
        for r in rows
            println(io, join(values(r), ","))
        end
    end
    println("Results written to ", path)
end

"""Result file name: `<RESULTS_DIR>/<name>_<label or timestamp>.csv`."""
result_path(name, label=nothing) = joinpath(RESULTS_DIR,
    string(name, "_", something(label, Dates.format(now(), "yyyymmdd_HHMMSS")), ".csv"))
