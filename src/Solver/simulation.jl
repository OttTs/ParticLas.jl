#=
Simulation: the complete state and the time step
=#

"""
    Simulation(; max_particles, weighting, time_step, timings=false, aspect_ratio)

Complete simulation state. Can be stepped without the GUI using [`step!`](@ref).

- `max_particles`: size of the particle buffer
- `weighting`: real molecules per simulation particle at the default altitude (number of particles
  ∝ 1/weighting); at other inflow densities, see `particle_weighting`
- `time_step`: time step in s at the default velocity; at other velocities, see `scaled_time_step`
- `timings`: record the time per section in `sim.timer` (TimerOutputs)
- `aspect_ratio`: width / height of the domain. The domain is 1 m high, so this is its width in m
  (`sim.mesh.length`); the number of grid cells follows from it (`sim.mesh.num_grid_cells`). The GUI passes
  the aspect ratio of its display area. Default: the display area on a 1920×1080 screen (≈ 1.40)

The random number generators are seeded from the global one: call `Random.seed!` before for
reproducible results (independent of the number of threads).

# Example
```julia
sim = Simulation(max_particles=10^6)
add_walls!(sim, [Point2(0.5, 0.4), Point2(0.6, 0.5), Point2(0.5, 0.6)])
seed_particles!(sim)                # freestream density
for _ in 1:100
    step!(sim)
end
num_particles(sim)
```
"""
mutable struct Simulation
    particles::Particles
    mesh::Mesh
    species::Species             # with the weighting for the inflow density, see `set_conditions!`
    reference_weighting::Float64 # weighting at the default altitude
    time_step::Float64           # for the inflow velocity, see `set_conditions!`
    reference_time_step::Float64 # time step at the default velocity
    timer::TimerOutput
    step_count::Int
    rngs::Vector{Xoshiro}    # one per work chunk, see threading.jl
    cell_chunks::Vector{Int} # cell chunks with balanced particle counts, see `balance_cell_chunks!`

    function Simulation(; max_particles=DEFAULT_MAX_PARTICLES, weighting=WEIGHTING,
            time_step=DEFAULT_TIME_STEP, timings=false, aspect_ratio=DEFAULT_ASPECT_RATIO)
        aspect_ratio > 0 || throw(ArgumentError("aspect_ratio must be positive"))
        timer = TimerOutput()
        timings || disable_timer!(timer)
        domain = (aspect_ratio * DOMAIN_HEIGHT, DOMAIN_HEIGHT)
        sim = new(Particles(max_particles), Mesh(domain), Species(weighting), weighting,
            time_step, time_step, timer, 0, chunk_rngs(), zeros(Int, NUM_CHUNKS + 1))
        set_conditions!(sim)
        return sim
    end
end

"""
    set_conditions!(sim; density, velocity, accommodation_coefficient)

Set the inflow (freestream density in kg/m³, velocity in m/s) and the wall boundary condition
(accommodation coefficient: 0 specular … 1 diffuse reflection).
The weighting of all particles follows the density (see `particle_weighting`), the time step the
velocity (see `scaled_time_step`).
"""
function set_conditions!(sim::Simulation;
        density=DEFAULT_DENSITY,
        velocity=DEFAULT_VELOCITY,
        accommodation_coefficient=DEFAULT_ACCOMMODATION_COEFFICIENT)
    sim.species = Species(particle_weighting(density, sim.reference_weighting))
    sim.time_step = scaled_time_step(velocity, sim.reference_time_step)
    sim.mesh.inflow_bc[] = InflowBC(density, velocity, INFLOW_TEMPERATURE, sim.species)
    sim.mesh.wall_bc[] = WallBC(WALL_TEMPERATURE, accommodation_coefficient, sim.species)
end

"""
    scaled_time_step(velocity, reference_time_step)

Time step for the inflow `velocity`: `reference_time_step` at the default velocity, smaller for faster
inflows, such that the particles move ∝ velocity^SCREEN_SPEED_EXPONENT per time step instead of
∝ velocity. The GUI shows one time step per frame: a flow at Mach 25 is slowed down more than one at
Mach 2, so that the slow flow does not crawl and the fast one does not rush over the screen.
"""
scaled_time_step(velocity, reference_time_step) =
    reference_time_step * (DEFAULT_VELOCITY / velocity)^(1 - SCREEN_SPEED_EXPONENT)

"""
    add_walls!(sim, points)

Add walls along the polyline `points` (in m, domain: (0, 0) … `sim.mesh.length`).
"""
function add_walls!(sim::Simulation, points)
    for i in 2:length(points)
        add!(sim.mesh, Wall(points[i-1], points[i]))
    end
end

"""Remove all walls."""
delete_walls!(sim::Simulation) = delete_walls!(sim.mesh)

"""
    step!(sim, params=(pause=false, do_collisions=true))

Advance the simulation by one time step.
`params` needs the fields `pause` and `do_collisions` (e.g. a `SharedData` or a `NamedTuple`).
If paused, particles are neither inserted, moved nor relaxed, but the macroscopic values
(density, velocity, temperature) are still calculated for the visualization.
"""
function step!(sim::Simulation, params=(pause=false, do_collisions=true))
    (; particles, mesh, time_step, timer, rngs) = sim

    if !params.pause
        @timeit timer "insert" insert_particles!(particles, mesh, time_step)
        @timeit timer "move" move_particles!(particles, mesh, time_step, rngs)
    end

    # Also when paused: particles may have been deleted (the cell ranges must be valid)
    @timeit timer "sort" sort_particles!(particles, mesh)
    @timeit timer "collisions" collide_particles!(sim; relax=!params.pause && params.do_collisions)

    sim.step_count += 1
    return sim
end

"""
    seed_particles!(sim, n)

Fill the domain with `n` particles (replacing all others): uniformly distributed positions and
velocities from the current inflow condition. Used to start benchmarks in a filled state.
"""
function seed_particles!(sim::Simulation, n)
    (; particles, mesh) = sim
    n <= max_particles(particles) || throw(ArgumentError("n=$n exceeds max_particles=$(max_particles(particles))"))
    inflow_bc = mesh.inflow_bc[]
    σ = inflow_bc.most_probable_velocity / √2 # thermal standard deviation per component

    for i in 1:n
        x = Point2{Float64}((1 - rand()) * mesh.length[1], (1 - rand()) * mesh.length[2]) # in (0, L]
        particles.position[i] = x
        particles.velocity[i] = Vec3(inflow_bc.velocity, 0.0, 0.0) + σ * randn(Vec3{Float64})
    end
    particles.n = n
    sort_particles!(particles, mesh)
    return sim
end

"""
    seed_particles!(sim)

Fill the domain with the freestream number density of the current inflow condition
(capped at the particle buffer size).
"""
function seed_particles!(sim::Simulation)
    (; mesh, species) = sim
    n = mesh.inflow_bc[].density / (species.mass * species.weighting) * prod(mesh.length)
    return seed_particles!(sim, min(round(Int, n), max_particles(sim.particles)))
end

"""Number of particles (inside the domain after the last `sort_particles!`)."""
num_particles(sim::Simulation) = sim.particles.n
