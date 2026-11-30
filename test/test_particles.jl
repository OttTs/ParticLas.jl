@testset "particles" begin
    particles = S.Particles()
    @test S.max_particles(particles) == S.DEFAULT_MAX_PARTICLES
    @test S.max_particles(S.Particles(10)) == 10
    @test length(particles) == 0

    particles.n = 5
    empty!(particles)
    @test length(particles) == 0
end

@testset "sort particles" begin
    mesh = S.Mesh((1.5, 1.0)) # cells of size 1/80
    p = S.Particles(100)
    center(i, j) = S.Point2((i - 0.5) / 80, (j - 0.5) / 80)
    positions = [center(3, 2), center(1, 1), S.Point2(-0.1, 0.5), center(3, 2),
                 S.Point2(0.5, 1.2), center(120, 80)] # 3rd and 5th: outside
    for (i, x) in enumerate(positions)
        p.position[i] = x
        p.velocity[i] = S.Vec3(i, 0.0, 0.0) # to identify the particles
    end
    p.n = length(positions)
    S.sort_particles!(p, mesh)

    # Particles outside are dropped, the rest is sorted by (linear) cell index, stable within a cell
    @test p.n == 4
    @test [v[1] for v in p.velocity[1:4]] == [2, 1, 4, 6]
    c(i, j) = S.linear_index(CartesianIndex(i, j), mesh)
    @test S.cell(center(3, 2), mesh) == c(3, 2)
    @test S.cell(S.Point2(-0.1, 0.5), mesh) == 0
    @test S.cell_range(mesh, c(1, 1)) == 1:1
    @test S.cell_range(mesh, c(3, 2)) == 2:3
    @test S.cell_range(mesh, c(120, 80)) == 4:4
    @test isempty(S.cell_range(mesh, c(2, 2)))
end
