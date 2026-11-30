#=
Mesh: a grid of equal cells (NUM_CELLS_Y over the height, almost square), split along the walls.

Grid cells without walls are cells of the mesh. Grid cells with walls are split so that particles on
different sides of a wall are never in the same cell (see cells.jl); the number of cells therefore
changes when walls are added. The mesh stores
- per grid cell: the walls (and whether there are walls nearby, for the fast path in
  `move_particles!`) and how to find the cell of a position,
- per cell: its volume, the range of the (sorted) particles in it (see `sort_particles!`), the
  macroscopic values and collision parameters (see `collide_particles!`).
Grid cells are addressed by a CartesianIndex (i, j) or the corresponding linear index. Cells are
numbered in the order of the grid cells; without walls, cell and (linear) grid cell index are equal.
=#

"""Grid, walls, cells and per-cell values, see the file header."""
mutable struct Mesh # mutable: passed by reference (copying it for each particle is slow)
    const length::NTuple{2,Float64}
    const num_grid_cells::NTuple{2,Int} # (x, y), see `num_grid_cells`
    const num_pixels::NTuple{2,Int}     # num_grid_cells .* CELL_SUBDIVISION, see cells.jl
    const inv_cellsize::NTuple{2,Float64} # multiplying is faster than dividing
    const inv_pixelsize::NTuple{2,Float64}

    const inflow_bc::Base.RefValue{InflowBC} # concrete type (Ref{T} is abstract → type instability)
    const wall_bc::Base.RefValue{WallBC}

    # Walls per grid cell (linear index). `near_wall[c]`: a grid cell within WALL_SEARCH_RADIUS grid
    # cells of c (including c) has walls, used for the fast path in `move_particles!`
    const walls::Vector{Vector{Wall}}
    const near_wall::Matrix{Bool}

    # Position → cell, see cells.jl
    const grid_cell::Matrix{Int32}  # cell of a grid cell, or 0 if a wall passes through it: then ↓
    const pixel_cell::Matrix{Int32} # cell of a pixel (center); negative if a wall passes through the pixel
    const pixel_walls::Matrix{UInt8} # per pixel: which walls there are, see the PIXEL_ flags
    const has_wall::Matrix{Bool}    # per grid cell: a wall passes through it
    outdated::Bool # walls have changed since the last `update_cells!`
    version::Int   # number of `update_cells!` that changed the cells
    const work::CellWork

    const volume::Vector{Float64} # per cell

    # Particles of cell c are cell_start[c]:cell_start[c+1]-1, see `sort_particles!`
    const cell_start::Vector{Int}
    const cell_counts::Vector{Vector{Int}} # work arrays for sorting: [part of the particles][cell]

    # Raw moments of the particle velocities per cell: N, ∑v, ∑v⋅v
    const ∑v⁰::Vector{Int64}
    const ∑v¹::Vector{Vec3{Float64}}
    const ∑v²::Vector{Float64}

    # Macroscopic values and collision parameters per cell, see `collide_particles!`
    const density::Vector{Float64}
    const velocity::Vector{Vec3{Float64}}
    const temperature::Vector{Float64}
    const scale_parameter::Vector{Float64} # √variance of the velocity components
    const relaxation_probability::Vector{Float64}

    function Mesh(length)
        n = num_grid_cells(length[1] / length[2])
        npixels = n .* CELL_SUBDIVISION
        m = new(
            length,
            n,
            npixels,
            n ./ length,
            npixels ./ length,
            Ref{InflowBC}(),
            Ref{WallBC}(),
            [Wall[] for _ in 1:prod(n)],
            zeros(Bool, n),
            zeros(Int32, n),
            zeros(Int32, npixels),
            zeros(UInt8, npixels),
            zeros(Bool, n),
            true,
            0,
            CellWork(),
            Float64[],
            Int[],
            [Int[] for _ in 1:Threads.nthreads(:default)],
            Int64[],
            Vec3{Float64}[],
            Float64[],
            Float64[],
            Vec3{Float64}[],
            Float64[],
            Float64[],
            Float64[],
        )
        update_cells!(m)
        return m
    end
end

"""
Number of grid cells (x, y) of a domain with `aspect_ratio` = width / height: NUM_CELLS_Y over the
height and the number over the width that makes the grid cells as square as possible.
"""
num_grid_cells(aspect_ratio::Real) = (max(1, round(Int, NUM_CELLS_Y * aspect_ratio)), NUM_CELLS_Y)

cellsize(m::Mesh) = m.length ./ m.num_grid_cells
"""Number of cells (the grid cells, split along the walls)."""
num_cells(m::Mesh) = length(m.volume)
inbounds(x::Point2, m::Mesh) = all(0 .< x .< m.length)
index(x, m::Mesh) = CartesianIndex(ceil.(Int, x .* m.inv_cellsize)...)
"""Grid cell index of `x`, clamped to the mesh (points outside map to the nearest boundary cell)."""
index_clamped(x, m::Mesh) = CartesianIndex(clamp.(ceil.(Int, Tuple(x) .* m.inv_cellsize), 1, m.num_grid_cells))
linear_index(I::CartesianIndex{2}, m::Mesh) = I[1] + (I[2] - 1) * m.num_grid_cells[1]

"""
Cell containing `x`, or 0 if `x` is outside the mesh. Only valid after `update_cells!`
(`sort_particles!` calls it).
"""
@inline cell(x::Point2, m::Mesh) = cell(x, m, m.length, m.inv_cellsize, m.num_grid_cells, m.grid_cell)

# With the fields of the mesh that are needed for every particle: in the particle loops of
# `sort_particles!`, they are loaded once instead of for each particle
@inline function cell(x::Point2, m::Mesh, length, inv_cellsize, num_grid_cells, grid_cell)
    all(0 .< x .< length) || return 0
    i, j = min.(ceil.(Int, x .* inv_cellsize), num_grid_cells) # min: guard against rounding at the upper boundary
    c = @inbounds grid_cell[i, j]
    c > 0 && return Int(c)
    return cell_at_wall(Point2{Float64}(x), m, i, j) # a wall passes through the grid cell
end

"""Range of the (sorted) particles in cell `c` (linear index), see `sort_particles!`."""
cell_range(m::Mesh, c::Int) = m.cell_start[c]:(m.cell_start[c + 1] - 1)

"""
    sort_particles!(particles, mesh)

Parallel counting sort of the particles by cell. Particles outside the mesh are dropped (this is how
particles are deleted). If the walls have changed, the cells are updated first. Afterwards, the particles of cell c are `cell_range(mesh, c)` and
`particles.n` is updated. The sort is stable: the order within a cell is kept, independent of the
number of threads. Since particles move less than a cell per step, the input is almost sorted
→ mostly sequential memory access.
"""
function sort_particles!(p::Particles, m::Mesh)
    update_cells!(m)
    start, cell_counts = m.cell_start, m.cell_counts
    xₚ, vₚ, n = p.position, p.velocity, p.n
    nparts = length(cell_counts) # one part of the particles per thread
    mesh_length, inv_cellsize, num_grid_cells, grid_cell = m.length, m.inv_cellsize, m.num_grid_cells, m.grid_cell # see `cell`

    # 1. Count the particles per cell, for each part
    @batch for t in 1:nparts
        counts = cell_counts[t]
        fill!(counts, 0)
        @inbounds for i in chunk(n, t, nparts)
            c = cell(xₚ[i], m, mesh_length, inv_cellsize, num_grid_cells, grid_cell)
            c == 0 && continue # outside → deleted
            counts[c] += 1
        end
    end

    # 2. Prefix sum → first particle of each cell, and where each part writes its particles of the cell
    offset = 1
    @inbounds for c in 1:num_cells(m)
        start[c] = offset
        for t in 1:nparts
            k = cell_counts[t][c]
            cell_counts[t][c] = offset
            offset += k
        end
    end
    start[end] = offset

    # 3. Move the particles into the second buffer, then swap buffers
    x_new, v_new = p.position_buffer, p.velocity_buffer
    @batch for t in 1:nparts
        counts = cell_counts[t]
        @inbounds for i in chunk(n, t, nparts)
            c = cell(xₚ[i], m, mesh_length, inv_cellsize, num_grid_cells, grid_cell)
            c == 0 && continue
            j = counts[c]
            counts[c] = j + 1
            x_new[j], v_new[j] = xₚ[i], vₚ[i]
        end
    end
    p.position, p.position_buffer = x_new, xₚ
    p.velocity, p.velocity_buffer = v_new, vₚ
    p.n = offset - 1
    return p
end

"""
    add!(mesh, wall)

Store `wall` in all grid cells of its bounding box. Parts of the wall outside the mesh are ignored.
The cells are split along the wall by the next `update_cells!` (called by `sort_particles!`).
"""
function add!(m::Mesh, w::Wall)
    # Bounding box of the wall in cell indices, clamped to the mesh
    I_start, I_stop = index(startpoint(w.line), m), index(endpoint(w.line), m)
    I_min = CartesianIndex(max.(1, min.(I_start.I, I_stop.I)))
    I_max = CartesianIndex(min.(m.num_grid_cells, max.(I_start.I, I_stop.I)))
    for I in I_min:I_max
        push!(m.walls[linear_index(I, m)], w)
        # Mark all grid cells within WALL_SEARCH_RADIUS
        R = WALL_SEARCH_RADIUS * oneunit(I)
        for J in max(I - R, oneunit(I)):min(I + R, CartesianIndex(m.num_grid_cells))
            m.near_wall[J] = true
        end
    end
    mark_pixels!(m, w)
    m.outdated = true
    return m
end

function delete_walls!(m::Mesh)
    foreach(empty!, m.walls)
    fill!(m.near_wall, false)
    fill!(m.pixel_walls, 0)
    fill!(m.has_wall, false)
    m.outdated = true
    return m
end

"""Walls stored in grid cell `I`."""
walls(m::Mesh, I::CartesianIndex{2}) = m.walls[linear_index(I, m)]
