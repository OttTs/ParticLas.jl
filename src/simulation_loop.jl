#=
Simulation loop: connects the solver with the GUI via the SwapChannel

The simulation runs in its own task: step, write the data to plot into its bin of the channel,
swap bins with the GUI, apply the user input (inflow conditions, walls, ...) from the new bin.
=#

"""
    Average()

Time average of the macroscopic values for plotting. While averaging is switched on, the raw
velocity moments of the cells (N, ∑v, ∑v⋅v, see `collide_particles!`) are summed over the time steps.
Density, velocity and temperature are calculated from the summed moments, i.e. from all particles
that were sampled in a cell: less noisy, and for cells with few particles less biased, than the
mean of the values of the single steps. The density is calculated from the summed mass instead of N:
the weighting of the particles changes with the altitude (see `particle_weighting`).
"""
mutable struct Average
    active::Bool  # averaging was switched on in the previous step
    steps::Int    # number of summed time steps
    version::Int  # `Mesh.version` of the cells the sums belong to
    ∑v⁰::Vector{Int}
    ∑v¹::Vector{Vec3{Float64}}
    ∑v²::Vector{Float64}
    ∑m::Vector{Float64}     # mass: ∑ N × weighting × mass
    values::Vector{Float64} # averaged values of the cells, see `averaged_values!`
    Average() = new(false, 0, -1, Int[], Vec3{Float64}[], Float64[], Float64[], Float64[])
end

"""Start a new average for the cells of `mesh`."""
function reset!(average::Average, mesh)
    n = Solver.num_cells(mesh)
    average.steps = 0
    average.version = mesh.version
    fill!(resize!(average.∑v⁰, n), 0)
    fill!(resize!(average.∑v¹, n), zero(Vec3{Float64}))
    fill!(resize!(average.∑v², n), 0)
    fill!(resize!(average.∑m, n), 0)
    resize!(average.values, n)
    return average
end

"""
    update!(average, sim, data)

Add the moments of the current step to the `average` if averaging is switched on in `data`. The
average starts anew when averaging is switched on, and when the walls change (the cells change with
them). Paused steps do not count (they repeat the same state).
"""
function update!(average::Average, sim::Simulation, data)
    (; mesh, species) = sim
    data.averaging && (!average.active || average.version != mesh.version) && reset!(average, mesh)
    average.active = data.averaging
    (data.averaging && !data.pause) || return average
    average.steps += 1
    average.∑v⁰ .+= mesh.∑v⁰
    average.∑v¹ .+= mesh.∑v¹
    average.∑v² .+= mesh.∑v²
    average.∑m .+= species.weighting * species.mass .* mesh.∑v⁰
    return average
end

"""Averaged `variable` (`:ρ`, `:u` or `:T`) of all cells (in `average.values`)."""
function averaged_values!(average::Average, sim::Simulation, variable::Symbol)
    (; steps, values) = average
    mass, volume = sim.species.mass, sim.mesh.volume
    @inbounds for c in eachindex(values)
        N, u, σ² = calculate_moments(average.∑v⁰[c], average.∑v¹[c], average.∑v²[c])
        values[c] = variable == :ρ ? average.∑m[c] / (steps * volume[c]) :
                    variable == :u ? norm(u) : σ² * mass / BOLTZMANN_CONST
    end
    return values
end

"""
    run_simulation(sim, channel)

Simulation loop for the GUI, runs until the channel is closed.
"""
function run_simulation(sim::Simulation, channel)
    average = Average()
    while !isclosed(channel)
        step!(sim, data(channel, 2))
        update!(average, sim, data(channel, 2))

        @timeit sim.timer "send" send!(sim, data(channel, 2), average)
        @timeit sim.timer "swap (wait for GUI)" swap!(channel, 2)
        update!(sim, data(channel, 2))
    end
end

"""
Write the data to plot (and statistics) into the bin `data`: the macroscopic values of the current
step, or their `average` if averaging is switched on (and at least one step was summed).
"""
function send!(sim::Simulation, data, average::Average)
    (; particles, mesh) = sim
    data.num_particles = num_particles(sim)
    data.step_count = sim.step_count

    variable = data.variable_to_plot
    if variable == :particles
        # All particles (≈0.3 ms per million): a subset would change with every step (flicker)
        copyto!(data.particle_positions, 1, particles.position, 1, particles.n)
    elseif average.active && average.steps > 0 && average.version == mesh.version
        send_values!(data, mesh, averaged_values!(average, sim, variable))
    elseif variable == :ρ
        send_values!(data, mesh, mesh.density)
    elseif variable == :u
        send_values!(data, mesh, mesh.velocity)
    else # variable == :T
        send_values!(data, mesh, mesh.temperature)
    end
end

"""
Write the per-cell `values` (for vectors: their norm) into the bin `data`, for the heatmap. It
interpolates between the cell values:
- away from walls, the cells are the grid cells: `grid_values`,
- near walls, between the cells on the same side of the walls: for each pixel,
  `cell_values[pixel_stencils]`. The stencils only change with the walls (`mesh_version`).
"""
function send_values!(data, mesh, values)
    n = Solver.num_cells(mesh)
    cell_values, grid_values = data.cell_values, data.grid_values
    padded = cld(n, CELL_VALUES_WIDTH) * CELL_VALUES_WIDTH
    length(cell_values) == padded || resize!(cell_values, padded)
    @inbounds for c in 1:n
        cell_values[c] = norm(values[c])
    end
    @inbounds for i in eachindex(grid_values, mesh.grid_cell)
        c = mesh.grid_cell[i]
        grid_values[i] = c > 0 ? cell_values[c] : 0f0 # with a wall: not used (stencils)
    end
    if data.mesh_version != mesh.version
        Solver.pixel_stencils!(data.pixel_stencils, mesh)
        data.mesh_version = mesh.version
    end
    return nothing
end

"""Apply the user input from the bin `data` to the simulation."""
function update!(sim::Simulation, data)
    set_conditions!(sim;
        density=data.inflow_density,
        velocity=data.inflow_velocity,
        accommodation_coefficient=data.accommodation_coefficient
    )
    # Delete before adding: both can happen in the same frame (autopilot)
    data.delete_walls && delete_walls!(sim)
    for (a, b) in data.new_walls
        add_walls!(sim, (a, b))
    end
    data.delete_particles && empty!(sim.particles)
    data.fill_particles && seed_particles!(sim)
end
