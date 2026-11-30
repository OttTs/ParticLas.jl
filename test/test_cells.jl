# Cells: the grid cells, split along the walls (mesh with square grid cells of size 1/80)
const GRID_CELL_VOLUME = (1 / 80)^2
grid_cell_center(i, j) = S.Point2((i - 0.5) / 80, (j - 0.5) / 80)

"""Number of cells that contain points of both `sides` (`sides[k]` belongs to `points[k]`)."""
function count_mixed_cells(mesh, points, sides)
    side_of_cell = Dict{Int, eltype(sides)}()
    mixed = Set{Int}()
    for (x, side) in zip(points, sides)
        c = S.cell(x, mesh)
        get!(side_of_cell, c, side) == side || push!(mixed, c)
    end
    return length(mixed)
end

@testset "cells: without walls" begin
    mesh = S.Mesh((1.5, 1.0))
    @test S.num_cells(mesh) == prod(mesh.num_grid_cells)
    @test all(≈(GRID_CELL_VOLUME), mesh.volume)
    @test S.cell(grid_cell_center(42, 57), mesh) == S.linear_index(CartesianIndex(42, 57), mesh)
end

@testset "cells: a wall splits grid cells" begin
    mesh = S.Mesh((1.5, 1.0))
    x_wall = 40.5 / 80 # through the middle of the grid cells 41
    S.add!(mesh, S.Wall((x_wall, 0.2), (x_wall, 0.8))) # ends on grid cell borders: rows 17 to 64
    S.update_cells!(mesh)
    @test S.num_cells(mesh) == prod(mesh.num_grid_cells) + 48
    @test sum(mesh.volume) ≈ 1.5

    left(j, dy=0.0) = S.Point2(x_wall - 0.004, (j - 0.5) / 80 + dy)
    right(j, dy=0.0) = S.Point2(x_wall + 0.004, (j - 0.5) / 80 + dy)
    for j in (17, 40, 64)
        @test S.cell(left(j), mesh) != S.cell(right(j), mesh)
        @test S.cell(left(j), mesh) == S.cell(left(j, 0.005), mesh)
        @test S.cell(right(j), mesh) == S.cell(right(j, -0.005), mesh)
        @test mesh.volume[S.cell(left(j), mesh)] ≈ GRID_CELL_VOLUME / 2
        @test mesh.volume[S.cell(right(j), mesh)] ≈ GRID_CELL_VOLUME / 2
        # Close to the wall (in the pixels the wall passes through): the side is exact
        @test S.cell(S.Point2(x_wall - 1E-5, (j - 0.5) / 80), mesh) == S.cell(left(j), mesh)
        @test S.cell(S.Point2(x_wall + 1E-5, (j - 0.5) / 80), mesh) == S.cell(right(j), mesh)
    end
    # Beyond the end of the wall, the grid cell is not split
    @test S.cell(left(16), mesh) == S.cell(right(16), mesh)
    # Cells are numbered in the order of the grid cells
    @test issorted([S.cell(grid_cell_center(i, 30), mesh) for i in 1:120])

    S.delete_walls!(mesh)
    S.update_cells!(mesh)
    @test S.num_cells(mesh) == prod(mesh.num_grid_cells)
    @test S.cell(left(40), mesh) == S.cell(right(40), mesh)
end

@testset "cells: small parts are merged" begin
    mesh = S.Mesh((1.5, 1.0))
    x_wall = (40 + 1 / 8) / 80 # cuts 1/8 off the grid cells 41 (minimum: MIN_CELL_FRACTION)
    S.add!(mesh, S.Wall((x_wall, 0.2), (x_wall, 0.8)))
    S.update_cells!(mesh)
    @test S.num_cells(mesh) == prod(mesh.num_grid_cells) # no additional cells
    sliver = S.Point2(x_wall - 0.0005, 0.50625)
    rest = S.Point2(x_wall + 0.0005, 0.50625)
    @test S.cell(sliver, mesh) == S.cell(grid_cell_center(40, 41), mesh) # merged with the left neighbor
    @test S.cell(rest, mesh) == S.cell(grid_cell_center(42, 41), mesh) - 1 # its own cell
    @test mesh.volume[S.cell(sliver, mesh)] ≈ (1 + 1 / 8) * GRID_CELL_VOLUME
    @test mesh.volume[S.cell(rest, mesh)] ≈ (1 - 1 / 8) * GRID_CELL_VOLUME
    @test sum(mesh.volume) ≈ 1.5
    @test minimum(mesh.volume) >= S.MIN_CELL_FRACTION * GRID_CELL_VOLUME * (1 - 1E-12)
end

@testset "cells: no cell on both sides of a wall" begin
    Random.seed!(1)
    # Walls through the whole domain at several angles, as one piece and in pieces shorter than a pixel
    for (a, b) in (((0.31, -0.1), (0.94, 1.1)), ((-0.1, 0.83), (1.6, 0.12)), ((0.7, -0.1), (0.7, 1.1)),
                   ((-0.1, 0.5), (1.6, 0.5)), ((0.25, -0.25), (1.65, 1.15))), pieces in (1, 3000)
        mesh = S.Mesh((1.5, 1.0))
        for k in 1:pieces
            S.add!(mesh, S.Wall(a .+ (k - 1) ./ pieces .* (b .- a), a .+ k ./ pieces .* (b .- a)))
        end
        S.update_cells!(mesh)
        points = [S.Point2(1.5 * (1 - rand()), 1 - rand()) for _ in 1:200_000]
        # Also points very close to the wall (up to 1E-4 beside it)
        normal = (a[2] - b[2], b[1] - a[1]) ./ hypot((b .- a)...)
        for _ in 1:20_000
            x = S.Point2((a .+ rand() .* (b .- a) .+ 1E-4 * (2 * rand() - 1) .* normal)...)
            S.inbounds(x, mesh) && push!(points, x)
        end
        sides = [(b[1] - a[1]) * (x[2] - a[2]) - (b[2] - a[2]) * (x[1] - a[1]) > 0 for x in points]
        @test count_mixed_cells(mesh, points, sides) == 0
        @test sum(mesh.volume) ≈ 1.5
        @test minimum(mesh.volume) >= S.MIN_CELL_FRACTION * GRID_CELL_VOLUME * (1 - 1E-12)
    end
end

@testset "cells: example shapes" begin
    Random.seed!(1)
    inside(x, r) = (x[1] - 0.6)^2 + (x[2] - 0.5)^2 < r^2
    for shape in G.SHAPE_NAMES
        # No cell smaller than the minimum, also if walls pass through pixel centers
        sim = Simulation()
        add_walls!(sim, G.shape_points(shape))
        S.update_cells!(sim.mesh)
        volume = prod(S.cellsize(sim.mesh))
        @test minimum(sim.mesh.volume) >= S.MIN_CELL_FRACTION * volume * (1 - 1E-12)
        @test sum(sim.mesh.volume) ≈ prod(sim.mesh.length)
    end
    # Circle (as a polygon): inside and outside are never in the same cell
    sim = Simulation()
    r, n = 0.2, 150
    add_walls!(sim, [S.Point2(0.6 + r * cos(φ), 0.5 + r * sin(φ)) for φ in range(0, 2π, n + 1)])
    S.update_cells!(sim.mesh)
    points = [S.Point2(0.35 + 0.5 * rand(), 0.25 + 0.5 * rand()) for _ in 1:300_000]
    filter!(x -> inside(x, r * cos(π / n)) || !inside(x, r), points) # not between polygon and circle
    @test count_mixed_cells(sim.mesh, points, [inside(x, r) for x in points]) == 0
end

@testset "cells: particles and macroscopic values" begin
    sim = Simulation(Config(max_particles=10_000))
    (; particles, mesh) = sim
    cs = S.cellsize(mesh)
    x_wall = 40.5 * cs[1]
    add_walls!(sim, [S.Point2(x_wall, 0.2), S.Point2(x_wall, 0.8)])
    # Gas only on the left of the wall
    n = 5000
    for i in 1:n
        particles.position[i] = S.Point2(x_wall - rand() * 0.4 * cs[1], 0.4 + 0.2 * rand())
        particles.velocity[i] = 300 * randn(S.Vec3{Float64})
    end
    particles.n = n
    step!(sim, (pause=true, do_collisions=false)) # sorts (and updates the cells), macroscopic values
    @test S.num_cells(mesh) > prod(mesh.num_grid_cells)
    @test all(c -> all(i -> S.cell(particles.position[i], mesh) == c, S.cell_range(mesh, c)), 1:S.num_cells(mesh))
    @test sum(mesh.∑v⁰) == n
    left = S.cell(S.Point2(x_wall - 0.2 * cs[1], 0.5), mesh)
    right = S.cell(S.Point2(x_wall + 0.2 * cs[1], 0.5), mesh)
    @test mesh.density[left] > 0
    @test mesh.density[right] == 0 # same grid cell, behind the wall
    # Density from the volume of the cell (half a grid cell)
    @test mesh.density[left] ≈ sim.species.weighting * sim.species.mass * mesh.∑v⁰[left] / (prod(cs) / 2)

    # For the heatmap: near the wall, each pixel interpolates between cells on its side of the wall
    data = ParticLas.SharedData(10)
    ParticLas.send_values!(data, mesh, mesh.density)
    @test data.mesh_version == mesh.version
    @test length(data.cell_values) % ParticLas.CELL_VALUES_WIDTH == 0
    @test data.cell_values[left] ≈ mesh.density[left]
    pixel(x) = CartesianIndex(ceil.(Int, Tuple(x) .* mesh.inv_pixelsize)...)
    stencil(x) = Int.(data.pixel_stencils[:, pixel(x)])
    cell_at(dx, dy) = S.cell(S.Point2(x_wall + dx * cs[1], 0.5 + dy * cs[2]), mesh)
    # Left of the wall, in the lower left quarter of its grid cell (row 41): the grid cells to the
    # left and below, and the left part of the split cells
    @test stencil(S.Point2(x_wall - 0.2 * cs[1], 0.5 + 0.2 * cs[2])) ==
        [cell_at(-1, -0.5), cell_at(-0.2, -0.5), cell_at(-1, 0.5), cell_at(-0.2, 0.5)]
    # Right of the wall: the right parts and the grid cells to the right
    @test stencil(S.Point2(x_wall + 0.2 * cs[1], 0.5 + 0.2 * cs[2])) ==
        [cell_at(0.2, -0.5), cell_at(1, -0.5), cell_at(0.2, 0.5), cell_at(1, 0.5)]
    # No cell of a stencil is behind the wall (checked beside the wall, away from its ends)
    is_left = Dict{Int, Bool}() # side of the cells, from their pixels
    beside_wall = [(i, j) for i in 1:mesh.num_pixels[1], j in 1:mesh.num_pixels[2] if 0.25 < S.pixel_center(mesh, i, j)[2] < 0.75]
    for (i, j) in beside_wall
        is_left[S.pixel_center_cell(mesh, i, j)] = S.pixel_center(mesh, i, j)[1] < x_wall
    end
    behind_wall = count(beside_wall) do (i, j)
        left = S.pixel_center(mesh, i, j)[1] < x_wall
        any(c -> c != 0 && get(is_left, Int(c), left) != left, view(data.pixel_stencils, :, i, j))
    end
    @test behind_wall == 0
    @test count(!iszero, data.pixel_stencils) > 4 * 64 * 30 # the pixels around the wall have stencils
    # Away from walls: the values of the grid cells
    @test all(iszero, stencil(S.Point2(x_wall + 3 * cs[1], 0.5)))
    I = S.index(S.Point2(x_wall - 3 * cs[1], 0.5), mesh)
    @test data.grid_values[I] ≈ mesh.density[mesh.grid_cell[I]]

    delete_walls!(sim)
    step!(sim, (pause=true, do_collisions=false))
    @test S.num_cells(mesh) == prod(mesh.num_grid_cells)
    ParticLas.send_values!(data, mesh, mesh.density)
    @test all(iszero, data.pixel_stencils)
end
