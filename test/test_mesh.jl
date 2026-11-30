@testset "mesh" begin
    # Square cells of size 1/80: 80 cells over the height, 120 over the width
    mesh = S.Mesh((1.5, 1.0))
    @test mesh.num_grid_cells == (120, 80)
    @test all(S.cellsize(mesh) .≈ 1/80)
    @test S.index((41.2/80, 56.99/80), mesh) == CartesianIndex(42, 57)

    # A wall is stored in all cells of its bounding box
    wall = S.Wall((41.2/80, 56.99/80), (76.4/80, 29.1/80))
    S.add!(mesh, wall)
    hasWall(I) = !isempty(S.walls(mesh, I))
    @test all(CartesianIndices(mesh.num_grid_cells)) do I
        hasWall(I) == (42 <= I[1] <= 77 && 30 <= I[2] <= 57)
    end

    S.delete_walls!(mesh)
    @test !any(hasWall, CartesianIndices(mesh.num_grid_cells))
end

@testset "mesh: aspect ratio of the domain" begin
    # The number of cells over the width follows the aspect ratio, the cells stay (almost) square
    for aspect in (0.25, 0.85, S.DEFAULT_ASPECT_RATIO, 16/9, 3.33)
        mesh = S.Mesh((aspect * 1.0, 1.0))
        nx, ny = mesh.num_grid_cells
        @test ny == S.NUM_CELLS_Y && nx == round(Int, S.NUM_CELLS_Y * aspect)
        Δx, Δy = S.cellsize(mesh)
        @test Δy == 1 / S.NUM_CELLS_Y
        @test isapprox(Δx, Δy; rtol=0.5 / nx)
        @test size(mesh.near_wall) == size(mesh.grid_cell) == (nx, ny)
        @test mesh.num_pixels == (nx, ny) .* S.CELL_SUBDIVISION == size(mesh.pixel_walls)
        @test S.num_cells(mesh) == length(mesh.density) == nx * ny # without walls: one cell per grid cell
        @test length(mesh.walls) == nx * ny && length(mesh.cell_start) == nx * ny + 1
        # Cell indices cover exactly the domain
        @test S.cell(S.Point2(aspect - 1E-6, 1 - 1E-6), mesh) == nx * ny
        @test S.cell(S.Point2(aspect + 1E-6, 0.5), mesh) == 0
        @test S.cell(S.Point2(1E-6, 1E-6), mesh) == 1
        # Walls split the grid cells in the whole domain (here the last column)
        x_wall = (nx - 0.5) * Δx
        S.add!(mesh, S.Wall((x_wall, 0.2), (x_wall, 0.8)))
        S.update_cells!(mesh)
        @test S.num_cells(mesh) > nx * ny
        @test S.cell(S.Point2(x_wall - Δx / 4, 0.5), mesh) != S.cell(S.Point2(x_wall + Δx / 4, 0.5), mesh)
        @test sum(mesh.volume) ≈ aspect
    end
end

@testset "mesh: walls outside the domain" begin
    # Regression: drawing a wall beyond the display edge raised a BoundsError
    mesh = S.Mesh((1.5, 1.0))
    S.add!(mesh, S.Wall((0.105, 0.905), (0.115, 1.05))) # leaves at the top
    S.add!(mesh, S.Wall((-0.2, -0.2), (-0.1, -0.1))) # completely outside
    hasWall(I) = !isempty(S.walls(mesh, I))
    @test hasWall(CartesianIndex(10, 80))
    @test count(hasWall, CartesianIndices(mesh.num_grid_cells)) == 2 * 8 # cells 9:10 × 73:80
end

@testset "mesh: near_wall flags" begin
    mesh = S.Mesh((1.5, 1.0))
    S.add!(mesh, S.Wall((0.505, 0.505), (0.51, 0.51))) # inside cell (41, 41)
    @test S.walls(mesh, CartesianIndex(41, 41)) |> length == 1
    R = S.WALL_SEARCH_RADIUS
    @test count(mesh.near_wall) == (2R + 1)^2 # all cells within R cells
    @test all(mesh.near_wall[41-R:41+R, 41-R:41+R])
    S.delete_walls!(mesh)
    @test !any(mesh.near_wall)
end
