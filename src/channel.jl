#=
Communication between the GUI and the simulation task

Both sides own one of (at least) three `SharedData` bins and exchange them with `swap!`.
The GUI writes the user input into its bin, the simulation writes the data to plot into its bin.
=#

"""Number of grid cells (x, y) of a simulation with the default domain (see `Simulation`)."""
const DEFAULT_NUM_GRID_CELLS = Solver.num_grid_cells(DEFAULT_ASPECT_RATIO)

"""
The cell values are sent as rows of this length (the GUI stores them in a texture of this width).
"""
const CELL_VALUES_WIDTH = 1024

mutable struct SharedData
    pause::Bool
    delete_walls::Bool
    delete_particles::Bool
    fill_particles::Bool # fill the domain with the freestream density (see `seed_particles!`)
    do_collisions::Bool
    averaging::Bool      # plot the time average of the macroscopic values (see `Average`)
    variable_to_plot::Symbol
    inflow_density::Float64
    inflow_velocity::Float64
    accommodation_coefficient::Float64
    new_walls::Vector{NTuple{2, Point2f}}
    particle_positions::Vector{Point2f}
    # Macroscopic values, see `send_values!`
    grid_values::Matrix{Float32}       # per grid cell
    cell_values::Vector{Float32}       # per cell, padded to full rows of CELL_VALUES_WIDTH
    pixel_stencils::Array{Float32, 3}  # per pixel: the 4 cells to interpolate between (or 0: grid cells)
    mesh_version::Int                  # of `pixel_stencils`: changes with the walls
    # Statistics (written by the simulation)
    num_particles::Int
    step_count::Int

    function SharedData(max_particles=DEFAULT_MAX_PARTICLES, num_grid_cells=DEFAULT_NUM_GRID_CELLS)
        new_walls = NTuple{2, Point2f}[]
        sizehint!(new_walls, 1000)
        particle_positions = zeros(Point2f, max_particles)
        # Sizes of the mesh (`Mesh.num_grid_cells`, `Mesh.num_pixels`)
        grid_values = zeros(Float32, num_grid_cells)
        cell_values = zeros(Float32, CELL_VALUES_WIDTH)
        pixel_stencils = zeros(Float32, 4, (num_grid_cells .* CELL_SUBDIVISION)...)
        return new(
            true, false, false, false, true, false,
            :particles,
            altitude_to_density(DEFAULT_ALTITUDE), DEFAULT_VELOCITY, DEFAULT_ACCOMMODATION_COEFFICIENT,
            new_walls,
            particle_positions, grid_values, cell_values, pixel_stencils, 0,
            0, 0
        )
    end
end


mutable struct SwapChannel
    _condition::Base.GenericCondition{ReentrantLock}
    _current ::Vector{Int8}
    _data::Vector{SharedData}
    _closed::Threads.Atomic{Bool}
    SwapChannel(nbins, max_particles=DEFAULT_MAX_PARTICLES, num_grid_cells=DEFAULT_NUM_GRID_CELLS) = new(
        Threads.Condition(), [1, 2], [SharedData(max_particles, num_grid_cells) for _ in 1:nbins],
        Threads.Atomic{Bool}(false)
    )
end

"""
    swap!(channel, id)

Hand over the current bin of side `id` (1 = GUI, 2 = simulation) and take the next one.
Waits if the next bin is still used by the other side. Returns immediately if the channel is closed.
"""
function swap!(c::SwapChannel, id)
    lock(c._condition) do
        next_id = c._current[id] % length(c._data) + 1
        # The next bin is in use: wait until it is free. Check again after waking up, the other side
        # may have swapped again before this task got the lock back.
        while next_id == c._current[3 - id] && !isclosed(c)
            wait(c._condition)
        end
        isclosed(c) && return
        c._current[id] = next_id
        notify(c._condition) # every swap, the other side may wait for this bin
    end
end

data(c::SwapChannel, id) = c._data[c._current[id]]

"""Close the channel: the simulation loop stops and no side waits in `swap!` anymore."""
function Base.close(c::SwapChannel)
    lock(c._condition) do
        c._closed[] = true
        notify(c._condition)
    end
end

isclosed(c::SwapChannel) = c._closed[]
