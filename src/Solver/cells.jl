#=
Cells: splitting the grid cells along the walls

Particles on different sides of a wall must not be in the same cell: they would exchange momentum
and energy through the wall (collisions), and the macroscopic values would be mixed. Therefore each
grid cell is divided into CELL_SUBDIVISION² pixels, and walls are treated as barriers between pixels:

1. `mark_pixels!` (when a wall is added): which pixels the wall passes through, and between which
   neighboring pixel centers it passes.
2. `update_cells!` (before the next sort, if walls were added):
   - a grid cell without walls is one part; a grid cell with walls is divided into parts of
     connected pixels (flood fill, walls are barriers),
   - parts smaller than MIN_CELL_PIXELS are merged with the largest part they are connected to (in a
     neighboring grid cell, on the same side of the walls). A small part gets too few particles for
     the statistics, but is no problem otherwise (no stability limit as in finite volume methods):
     parts without such a neighbor (pockets enclosed by walls) simply stay small,
   - the merged parts are the cells, numbered in the order of the grid cells.
3. `cell` (for each particle and step): a table lookup; only in pixels a wall passes through, the
   side of the wall is determined exactly (`cell_at_wall`).

Only step 3 is time critical. Step 2 handles all grid cells again (≈ 0.1 ms): merging depends on the
neighbors, so a local update would not be simpler or safer.

The shape of a cell is only known in pixels: its volume has an error of up to half a pixel per pixel
a wall passes through (the particles there are assigned exactly, though). Walls need not be closed.
Gaps between walls smaller than a pixel may be closed.
=#

const PIXEL_RIGHT = 0x01 # a wall passes between the centers of the pixel and its right neighbor
const PIXEL_TOP = 0x02   # ... its top neighbor
const PIXEL_WALL = 0x04  # a wall passes through (or touches) the pixel
const PIXEL_CENTER = 0x08 # a wall passes through the center of the pixel
"""Walls this close (in pixel sizes) to a pixel or pixel center count for both sides (rounding)."""
const PIXEL_TOLERANCE = 1E-6
"""Parts of a grid cell with fewer pixels are merged with a neighbor."""
const MIN_CELL_PIXELS = round(Int, MIN_CELL_FRACTION * CELL_SUBDIVISION^2)

"""Work arrays of `update_cells!`. The parts are the nodes of a union-find forest."""
struct CellWork
    count::Vector{Int32}  # pixels of a part; for a root: of all parts merged with it
    parent::Vector{Int32}
    best::Vector{Int32}   # for small roots: the root to merge with
    cell::Vector{Int32}   # for roots: the cell
    adjacent::Vector{NTuple{2, Int32}} # connected parts of different grid cells (if one is small)
    stack::Vector{NTuple{2, Int}}      # flood fill
    # `block_stencils!`: region of the pixels of 2 × 2 grid cells; per region and grid cell: majority vote
    region::Matrix{Int32}
    candidate::Matrix{Int32}
    votes::Matrix{Int32}
    function CellWork()
        n = 2 * CELL_SUBDIVISION
        return new(Int32[], Int32[], Int32[], Int32[], NTuple{2, Int32}[], NTuple{2, Int}[],
            zeros(Int32, n, n), zeros(Int32, n^2, 4), zeros(Int32, n^2, 4))
    end
end

"""Pixels (index ranges) of grid cell `I`."""
function pixels(I::CartesianIndex{2})
    S = CELL_SUBDIVISION
    return ((I[1] - 1) * S + 1):(I[1] * S), ((I[2] - 1) * S + 1):(I[2] * S)
end

"""Grid cell of pixel (i, j)."""
grid_index(i, j) = CartesianIndex((i - 1) ÷ CELL_SUBDIVISION + 1, (j - 1) ÷ CELL_SUBDIVISION + 1)

pixel_center(m, i, j) = Point2{Float64}((i - 0.5) / m.inv_pixelsize[1], (j - 0.5) / m.inv_pixelsize[2])


#=
1. Walls → pixels
Coordinates in pixel sizes: pixel i covers (i-1, i], its center is at i - 0.5.
=#

"""Mark the pixels `wall` passes through and the neighboring pixel centers it separates."""
function mark_pixels!(m, wall::Wall)
    a = Tuple(startpoint(wall.line)) .* m.inv_pixelsize
    b = Tuple(endpoint(wall.line)) .* m.inv_pixelsize
    nx, ny = m.num_pixels

    # Pixels the wall passes through: column by column, the rows between the ends of the wall there
    xmin, xmax = minmax(a[1], b[1])
    for i in pixel_range(xmin, xmax, nx)
        x0, x1 = clamp(i - 1.0, xmin, xmax), clamp(Float64(i), xmin, xmax)
        y0, y1 = a[1] == b[1] ? (a[2], b[2]) : (y_at(a, b, x0), y_at(a, b, x1))
        for j in pixel_range(min(y0, y1), max(y0, y1), ny)
            m.pixel_walls[i, j] |= PIXEL_WALL
            m.has_wall[grid_index(i, j)] = true
        end
    end

    mark_crossings!(m, a, b, 2, PIXEL_RIGHT) # the wall crosses the rows of pixel centers
    mark_crossings!(m, a, b, 1, PIXEL_TOP)   # ... the columns
    return m
end

y_at(a, b, x) = a[2] + (x - a[1]) / (b[1] - a[1]) * (b[2] - a[2])

"""Pixels (of 1:n) containing coordinates from `lo` to `hi`, including pixels that are only touched."""
function pixel_range(lo, hi, n)
    index(x) = floor(Int, clamp(x, -1.0, n + 1.0)) + 1
    return max(1, index(lo - PIXEL_TOLERANCE)):min(n, index(hi + PIXEL_TOLERANCE))
end

"""
Where the wall from `a` to `b` crosses a line of pixel centers along dimension `3 - d` (a row for
d = 2), set `flag` for the pixel before the crossing: the wall separates its center from the next one
of the line. Two centers are separated if they are on different sides of the wall.

A wall through a pixel center (not rare for walls with round coordinates) must not connect both
sides via this center: such a center counts as left of the wall, in its row and in its column. It
is marked (PIXEL_CENTER), since it is not a reliable reference for the side of a position.
"""
function mark_crossings!(m, a, b, d, flag)
    a[d] == b[d] && return # parallel to the lines; the lines of the other dimension see the wall
    o = 3 - d
    n = m.num_pixels
    ε = PIXEL_TOLERANCE
    lo, hi = minmax(a[d], b[d])
    # Line k is at k - 0.5
    first_line = max(1, ceil(Int, clamp(lo + 0.5 - ε, 0.0, n[d] + 1.0)))
    last_line = min(n[d], floor(Int, clamp(hi + 0.5 + ε, 0.0, n[d] + 1.0)))
    for k in first_line:last_line
        t = clamp((k - 0.5 - a[d]) / (b[d] - a[d]), 0.0, 1.0)
        u = clamp(a[o] + t * (b[o] - a[o]) + 0.5, 0.0, n[o] + 1.0) # crossing; the center of pixel l is at u = l
        # The crossing is between the centers floor(u) and floor(u) + 1, or (rounding) next to them
        for l in (floor(Int, u) - 1):(floor(Int, u) + 2)
            1 <= l <= n[o] || continue
            i, j = d == 2 ? (l, k) : (k, l)
            distance = wall_distance(a, b, i, j)
            abs(distance) < ε && (m.pixel_walls[i, j] |= PIXEL_CENTER)
            l < n[o] || continue
            next = d == 2 ? wall_distance(a, b, l + 1, k) : wall_distance(a, b, k, l + 1)
            (distance >= -ε) != (next >= -ε) && (m.pixel_walls[i, j] |= flag)
        end
    end
    return
end

"""
Distance (in pixel sizes) of the center of pixel (i, j) from the line through `a` and `b` (pixel
coordinates), positive on the left.
"""
function wall_distance(a, b, i, j)
    v = b .- a
    return (v[1] * (j - 0.5 - a[2]) - v[2] * (i - 0.5 - a[1])) / hypot(v...)
end


#=
2. Pixels → cells
=#

"""
    update_cells!(mesh)

Divide the mesh into cells (see the file header) if the walls have changed. The number of cells
changes: the per-cell values are reset, and the particles must be sorted again.
"""
function update_cells!(m)
    m.outdated || return m
    (; count, parent, best, cell, adjacent) = m.work
    empty!(count)
    empty!(parent)
    empty!(adjacent)

    # Parts of the grid cells. Until the cells are numbered, `grid_cell` and `pixel_cell` store parts
    for I in CartesianIndices(m.num_grid_cells)
        if m.has_wall[I]
            m.grid_cell[I] = 0
            find_parts!(m, I)
        else
            push!(count, CELL_SUBDIVISION^2)
            push!(parent, length(count))
            m.grid_cell[I] = length(count)
        end
    end

    find_adjacent_parts!(m)
    merge_small_parts!(m.work)

    # Number the cells in the order of the grid cells
    resize!(cell, length(count))
    fill!(cell, 0)
    ncells = 0
    for I in CartesianIndices(m.num_grid_cells)
        if m.has_wall[I]
            ri, rj = pixels(I)
            for j in rj, i in ri
                r = root(parent, m.pixel_cell[i, j])
                cell[r] == 0 && (cell[r] = (ncells += 1))
                m.pixel_cell[i, j] = m.pixel_walls[i, j] & PIXEL_WALL == 0 ? cell[r] : -cell[r]
            end
        else
            r = root(parent, m.grid_cell[I])
            cell[r] == 0 && (cell[r] = (ncells += 1))
            m.grid_cell[I] = cell[r]
        end
    end

    resize_cells!(m, ncells)
    pixel_volume = 1 / prod(m.inv_pixelsize)
    for part in eachindex(count)
        parent[part] == part && (m.volume[cell[part]] = count[part] * pixel_volume)
    end
    m.outdated = false
    m.version += 1
    return m
end

"""Divide grid cell `I` into parts of connected pixels: `pixel_cell` of its pixels is set to the part."""
function find_parts!(m, I)
    (; count, parent, stack) = m.work
    part_of, walls = m.pixel_cell, m.pixel_walls
    ri, rj = pixels(I)
    for j in rj, i in ri
        part_of[i, j] = 0
    end
    for j in rj, i in ri
        part_of[i, j] == 0 || continue
        push!(count, 0)
        push!(parent, length(count))
        p = Int32(length(count))
        visit(k, l) = part_of[k, l] == 0 && (part_of[k, l] = p; push!(stack, (k, l)))
        visit(i, j)
        while !isempty(stack)
            k, l = pop!(stack)
            count[p] += 1
            k < last(ri) && walls[k, l] & PIXEL_RIGHT == 0 && visit(k + 1, l)
            k > first(ri) && walls[k - 1, l] & PIXEL_RIGHT == 0 && visit(k - 1, l)
            l < last(rj) && walls[k, l] & PIXEL_TOP == 0 && visit(k, l + 1)
            l > first(rj) && walls[k, l - 1] & PIXEL_TOP == 0 && visit(k, l - 1)
        end
    end
    return
end

"""Part of pixel (i, j) (while `update_cells!` runs)."""
function part(m, i, j)
    p = m.grid_cell[grid_index(i, j)]
    return p != 0 ? p : m.pixel_cell[i, j]
end

"""
Collect the parts connected across the border of a grid cell, i.e. without a wall between the
neighboring pixel centers. Only small parts are merged: other pairs are not needed.
"""
function find_adjacent_parts!(m)
    (; count, adjacent) = m.work
    walls = m.pixel_walls
    nx, ny = m.num_pixels
    function connect(i, j, k, l)
        a, b = part(m, i, j), part(m, k, l)
        (count[a] < MIN_CELL_PIXELS || count[b] < MIN_CELL_PIXELS) && push!(adjacent, (Int32(a), Int32(b)))
        return
    end
    for I in CartesianIndices(m.num_grid_cells)
        m.has_wall[I] || continue # two grid cells without walls: both parts are large
        ri, rj = pixels(I)
        for j in rj
            i = first(ri)
            i > 1 && walls[i - 1, j] & PIXEL_RIGHT == 0 && connect(i, j, i - 1, j)
            i = last(ri)
            i < nx && walls[i, j] & PIXEL_RIGHT == 0 && connect(i, j, i + 1, j)
        end
        for i in ri
            j = first(rj)
            j > 1 && walls[i, j - 1] & PIXEL_TOP == 0 && connect(i, j, i, j - 1)
            j = last(rj)
            j < ny && walls[i, j] & PIXEL_TOP == 0 && connect(i, j, i, j + 1)
        end
    end
    return
end

"""Root of `part` in the union-find forest (with path halving)."""
function root(parent, part)
    while parent[part] != part
        parent[part] = parent[parent[part]]
        part = parent[part]
    end
    return part
end

"""
Merge each small part with the largest part it is connected to, until no small part with a
connection is left. A part that has become large enough is not merged further: long chains of small
parts (e.g. a narrow channel between two walls) are merged in groups, not into a single cell.
"""
function merge_small_parts!(work::CellWork)
    (; count, parent, best, adjacent) = work
    isempty(adjacent) && return
    resize!(best, length(count))
    merged = true
    while merged
        merged = false
        fill!(best, 0)
        # Largest neighbor of each small root (ties: the first part, for a reproducible result)
        for (a, b) in adjacent
            ra, rb = root(parent, a), root(parent, b)
            ra == rb && continue
            for (r, other) in ((ra, rb), (rb, ra))
                count[r] < MIN_CELL_PIXELS || continue
                o = best[r]
                if o == 0 || count[other] > count[o] || (count[other] == count[o] && other < o)
                    best[r] = other
                end
            end
        end
        for (a, b) in adjacent, p in (a, b)
            r = root(parent, p)
            (best[r] != 0 && count[r] < MIN_CELL_PIXELS) || continue
            target = root(parent, best[r])
            best[r] = 0
            target == r && continue
            parent[r] = target
            count[target] += count[r]
            merged = true
        end
    end
    return
end

"""Set the number of cells to `n` and reset all per-cell values."""
function resize_cells!(m, n)
    reset!(values) = fill!(resize!(values, n), zero(eltype(values)))
    reset!(m.volume)
    reset!(m.∑v⁰)
    reset!(m.∑v¹)
    reset!(m.∑v²)
    reset!(m.density)
    reset!(m.velocity)
    reset!(m.temperature)
    reset!(m.scale_parameter)
    reset!(m.relaxation_probability)
    foreach(counts -> resize!(counts, n), m.cell_counts)
    resize!(m.cell_start, n + 1)
    fill!(m.cell_start, 1) # no particles in any cell until they are sorted again
    return m
end


#=
3. Position → cell
=#

# Neighbors of a pixel, the closest first
const PIXEL_NEIGHBORS = ((-1, 0), (1, 0), (0, -1), (0, 1), (-1, -1), (1, -1), (-1, 1), (1, 1))

"""
Cell of the position `x` in grid cell (i, j), which a wall passes through: the cell of its pixel.
If a wall passes through the pixel, the pixel belongs to several cells (its center to one of them):
`x` is in the cell of a pixel center it is connected to by a straight line without a wall. Centers
on a wall are skipped: their side is a convention (see `mark_crossings!`).
"""
@noinline function cell_at_wall(x::Point2{Float64}, m, i, j)
    S = CELL_SUBDIVISION
    # Clamped to the grid cell: rounding may give a pixel of the neighboring grid cell
    k = clamp(ceil(Int, x[1] * m.inv_pixelsize[1]), (i - 1) * S + 1, i * S)
    l = clamp(ceil(Int, x[2] * m.inv_pixelsize[2]), (j - 1) * S + 1, j * S)
    c = @inbounds m.pixel_cell[k, l]
    c > 0 && return Int(c)
    connected(m, x, k, l) && return -Int(c)
    for (dk, dl) in PIXEL_NEIGHBORS
        (1 <= k + dk <= m.num_pixels[1] && 1 <= l + dl <= m.num_pixels[2]) || continue
        connected(m, x, k + dk, l + dl) && return pixel_center_cell(m, k + dk, l + dl)
    end
    return -Int(c) # enclosed by walls within the pixel (or exactly on a wall)
end

"""Whether `x` is in the same cell as the center of pixel (i, j) for sure."""
connected(m, x, i, j) = m.pixel_walls[i, j] & PIXEL_CENTER == 0 && !wall_between(m, x, pixel_center(m, i, j))

"""Cell of the center of pixel (i, j)."""
function pixel_center_cell(m, i, j)
    c = m.grid_cell[grid_index(i, j)]
    return c > 0 ? Int(c) : abs(Int(m.pixel_cell[i, j]))
end

"""Whether a wall crosses (or touches) the line from `a` to `b`."""
function wall_between(m, a, b)
    line = Line(a, b)
    I_a, I_b = index_clamped(a, m), index_clamped(b, m)
    for I in min(I_a, I_b):max(I_a, I_b)
        for wall in walls(m, I)
            isnothing(intersect(line, wall.line)) || return true
        end
    end
    return false
end


#=
For the visualization: interpolation between the cells

Away from walls, the heatmap interpolates linearly between the values at the centers of the four
grid cells around a point. Near walls, the same is done with cells on the side of the point only:
for each of the four grid cells, the value of its part that the point is connected to (without
crossing a wall); if there is none, the value of the cell of the point itself.
=#

"""
    pixel_stencils!(stencils, mesh)

For each pixel (i, j), write the four cells to interpolate between to `stencils[:, i, j]` (bottom
left, bottom right, top left, top right), or zeros if none of the four grid cells around the pixel
has a wall: there, the values of the grid cells are interpolated.
"""
function pixel_stencils!(stencils::AbstractArray{<:Real, 3}, m)
    fill!(stencils, 0)
    # The pixels between the centers of the grid cells a, a + 1 and b, b + 1 have the same four grid
    # cells around them (clamped at the border of the mesh)
    for b in 0:m.num_grid_cells[2], a in 0:m.num_grid_cells[1]
        i = (max(a, 1), min(a + 1, m.num_grid_cells[1]))
        j = (max(b, 1), min(b + 1, m.num_grid_cells[2]))
        if m.has_wall[i[1], j[1]] || m.has_wall[i[2], j[1]] || m.has_wall[i[1], j[2]] || m.has_wall[i[2], j[2]]
            block_stencils!(stencils, m, a, b, i, j)
        end
    end
    return stencils
end

"""Stencils of the pixels between the centers of the grid cells `i` × `j`, see `pixel_stencils!`."""
function block_stencils!(stencils, m, a, b, i, j)
    (; region, candidate, votes, stack) = m.work
    S = CELL_SUBDIVISION
    walls = m.pixel_walls
    # Pixels of the four grid cells
    ri = ((i[1] - 1) * S + 1):(i[2] * S)
    rj = ((j[1] - 1) * S + 1):(j[2] * S)
    oi, oj = first(ri) - 1, first(rj) - 1 # offset of `region`

    # Regions of connected pixels (as in `find_parts!`, but across the borders of the grid cells)
    for l in rj, k in ri
        region[k - oi, l - oj] = 0
    end
    nregions = 0
    for l in rj, k in ri
        region[k - oi, l - oj] == 0 || continue
        nregions += 1
        r = nregions
        visit(k, l) = region[k - oi, l - oj] == 0 && (region[k - oi, l - oj] = r; push!(stack, (k, l)))
        visit(k, l)
        while !isempty(stack)
            p, q = pop!(stack)
            p < last(ri) && walls[p, q] & PIXEL_RIGHT == 0 && visit(p + 1, q)
            p > first(ri) && walls[p - 1, q] & PIXEL_RIGHT == 0 && visit(p - 1, q)
            q < last(rj) && walls[p, q] & PIXEL_TOP == 0 && visit(p, q + 1)
            q > first(rj) && walls[p, q - 1] & PIXEL_TOP == 0 && visit(p, q - 1)
        end
    end

    # For each region and grid cell: the cell of most pixels of the region in the grid cell
    # (majority vote; mostly, they all are in the same cell)
    for corner in 1:4, r in 1:nregions
        candidate[r, corner] = 0
        votes[r, corner] = 0
    end
    for l in rj, k in ri
        r = region[k - oi, l - oj]
        corner = (k <= i[1] * S ? 1 : 2) + (l <= j[1] * S ? 0 : 2)
        c = pixel_center_cell(m, k, l)
        if candidate[r, corner] == c
            votes[r, corner] += 1
        elseif votes[r, corner] == 0
            candidate[r, corner] = c
            votes[r, corner] = 1
        else
            votes[r, corner] -= 1
        end
    end

    # The pixels between the centers of the grid cells
    for l in max(b * S - S ÷ 2 + 1, 1):min(b * S + S ÷ 2, m.num_pixels[2])
        for k in max(a * S - S ÷ 2 + 1, 1):min(a * S + S ÷ 2, m.num_pixels[1])
            r = region[k - oi, l - oj]
            own = pixel_center_cell(m, k, l)
            for corner in 1:4
                # At the border of the mesh, both grid cells of a direction are the same
                cx = i[1] == i[2] ? 1 : (corner - 1) % 2 + 1
                cy = j[1] == j[2] ? 1 : (corner - 1) ÷ 2 + 1
                c = candidate[r, cx + 2 * (cy - 1)]
                stencils[corner, k, l] = c == 0 ? own : c # 0: not connected to that grid cell
            end
        end
    end
    return
end
