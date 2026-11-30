@testset "movement" begin
    species = S.Species()
    mesh = S.Mesh((1.5, 1.0))
    mesh.wall_bc[] = S.WallBC(300, 0.0, species) # specular reflection
    S.add!(mesh, S.Wall((0.5, 0.2), (0.5, 0.8)))

    particles = S.Particles()
    particles.n = 1
    x₀ = S.Point2(0.405, 0.505) # away from cell boundaries
    x₁ = S.Point2(0.395, 0.505)
    particles.position[1] = x₀
    particles.velocity[1] = S.Vec3(1000.0, 0.0, 0.0)

    # Travels 0.2 in x: hits the wall at x = 0.5 after 0.095 and is reflected back by 0.105
    S.move_particles!(particles, mesh, 2E-4)
    @test particles.position[1] ≈ x₁ atol=1E-5 # Float32 storage, WALL_OFFSET
    @test particles.velocity[1] ≈ S.Vec3(-1000.0, 0.0, 0.0)

    # A particle leaving the domain is deleted by the next sort
    particles.velocity[1] = S.Vec3(-1000.0, 0.0, 0.0)
    S.move_particles!(particles, mesh, 1E-3)
    @test !S.inbounds(particles.position[1], mesh)
    S.sort_particles!(particles, mesh)
    @test length(particles) == 0
end

@testset "fast path: walls within the search radius" begin
    # Cells of 12.5 mm. The wall lies inside cell 40 (x ∈ (0.4875, 0.5]), the particle starts in cell 38,
    # two cells away, and moves 22 mm: less than WALL_SEARCH_RADIUS cells, but it reaches the wall
    @test S.WALL_SEARCH_RADIUS == 2
    species = S.Species()
    mesh = S.Mesh((1.5, 1.0))
    mesh.wall_bc[] = S.WallBC(300, 0.0, species) # specular reflection
    S.add!(mesh, S.Wall((0.49, 0.2), (0.49, 0.8)))
    particles = S.Particles()
    particles.n = 1
    particles.position[1] = S.Point2(0.474, 0.505)
    particles.velocity[1] = S.Vec3(1000.0, 0.0, 0.0)
    S.move_particles!(particles, mesh, 22E-6)
    @test particles.position[1][1] ≈ 0.484 atol=1E-5 # reflected: 0.49 - (0.496 - 0.49)
    @test particles.velocity[1][1] < 0
end

@testset "no tunneling through walls" begin
    # Closed circle (center (0.7, 0.5), r = 0.1): no particle may enter or leave it
    Random.seed!(3)
    sim = Simulation(Config(max_particles=200_000))
    set_conditions!(sim; accommodation_coefficient=0.5) # specular and diffuse reflections
    pts = G.shape_points(:circle)
    add_walls!(sim, pts)
    seed_particles!(sim, 100_000)
    # Exact point-in-polygon test (ray casting) close to the wall, radius elsewhere
    function in_polygon(x)
        crossings = false
        for i in 2:length(pts)
            a, b = pts[i-1], pts[i]
            if (a[2] > x[2]) != (b[2] > x[2]) && x[1] < a[1] + (x[2] - a[2]) * (b[1] - a[1]) / (b[2] - a[2])
                crossings = !crossings
            end
        end
        return crossings
    end
    radius(x) = hypot(x[1] - 0.7, x[2] - 0.5)
    isinside(x) = (r = radius(x); r < 0.099 ? true : r > 0.101 ? false : in_polygon(Float64.(x)))
    inside() = count(i -> isinside(sim.particles.position[i]), 1:num_particles(sim))
    n_inside = inside()
    for _ in 1:200
        step!(sim)
    end
    @test n_inside > 1000
    @test inside() == n_inside
end

@testset "trajectory ending exactly on a wall" begin
    # Back wall of the capsule (vertical, on Float32 coordinates). Particle moves recorded in a simulation
    # with diffuse walls: the end position, rounded to Float32, lies exactly on the wall (x = 0.75).
    # This must count as a hit, otherwise the particle crosses the wall in the next step.
    species = S.Species()
    mesh = S.Mesh((1.5, 1.0))
    S.add!(mesh, S.Wall((0.75, Float64(0.53f0)), (0.75, Float64(0.47f0))))
    Δt = 1E-6
    moves = [
        (S.Point2(0.7490103f0, 0.50611615f0), S.Vec3(989.6477f0, 155.707f0, -132.76562f0)),
        (S.Point2(0.74980235f0, 0.47770452f0), S.Vec3(197.62752f0, -680.141f0, 490.14383f0)),
    ]
    for (x₀, v₀) in moves, accommodation in (0.0, 1.0) # specular, diffuse
        @test Float32(x₀[1] + Δt * v₀[1]) == 0.75f0 # rounded onto the wall
        mesh.wall_bc[] = S.WallBC(300, accommodation, species)
        x, v = S.move_with_walls(S.Point2{Float64}(x₀), S.Vec3{Float64}(v₀), Δt, mesh, Random.Xoshiro(1))
        @test Float32(x[1]) < 0.75f0 && v[1] < 0 # reflected, stays on its side
    end

    # A particle lying exactly on a wall is kept on the side it comes from (opposite to its velocity)
    mesh.wall_bc[] = S.WallBC(300, 1.0, species)
    for direction in (-1, 1)
        x, v = S.move_with_walls(S.Point2(0.75, 0.5), S.Vec3(direction * 500.0, 0.0, 0.0), Δt, mesh, Random.Xoshiro(1))
        @test sign(x[1] - 0.75) == -direction && sign(v[1]) == -direction
    end
end
