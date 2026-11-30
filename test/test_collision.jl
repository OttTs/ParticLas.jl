@testset "collisions" begin
    sim = Simulation(Config(max_particles=20_000, weighting=1E12)) # dense → high relaxation probability
    (; particles, mesh) = sim
    I = CartesianIndex(1, 1)
    c = S.linear_index(I, mesh)
    N = 10_000

    # Random particles in a single cell
    for i in 1:N
        particles.position[i] = S.Point2(0.005, 0.005) # in cell (1, 1)
        particles.velocity[i] = S.Vec3(100 + 1000randn(), 200 + 1000randn(), 300 + 1000randn())
    end
    particles.n = N
    S.sort_particles!(particles, mesh)
    moments() = S.calculate_moments(S.sum_velocities(particles.velocity, 1:N)...)
    _, u₀, σ₀² = moments()
    v₀ = particles.velocity[1:N]

    # Without relaxation: only the macroscopic values are calculated
    S.collide_particles!(sim; relax=false)
    @test particles.velocity[1:N] == v₀
    @test mesh.∑v⁰[I] == N
    @test mesh.velocity[I] ≈ u₀ rtol=1E-6
    @test mesh.scale_parameter[I]^2 ≈ σ₀² rtol=1E-6
    @test mesh.temperature[I] ≈ σ₀² * S.MASS / S.BOLTZMANN_CONST
    @test 0 < mesh.relaxation_probability[I] <= 1
    @test all(iszero, mesh.density[2:end]) # all other cells are empty

    # With relaxation: velocities change, but momentum and energy are conserved exactly
    S.collide_particles!(sim; relax=true)
    changed = count(particles.velocity[1:N] .!= v₀)
    @test changed > 0.5 * mesh.relaxation_probability[I] * N
    n, u, σ² = moments()
    @test n == N
    @test u ≈ u₀ rtol=1E-5 # exact up to the rounding of the stored velocities
    @test σ² ≈ σ₀² rtol=1E-5
end
