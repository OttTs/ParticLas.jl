@testset "atmosphere" begin
    @test S.altitude_to_density(70) ≈ 8.2829E-5
    @test S.altitude_to_density(120) ≈ 2.222E-8
    # Exponential between the tabulated altitudes: geometric mean in the middle
    @test S.altitude_to_density(95) ≈ √(3.416E-6 * 5.604E-7)
    @test issorted(S.altitude_to_density.(60:0.5:130); rev=true) # also extrapolated
    @test S.DEFAULT_DENSITY == S.altitude_to_density(S.DEFAULT_ALTITUDE)

    # Weighting: the reference at the default altitude; particles per volume ∝ density^exponent
    w(ρ) = S.particle_weighting(ρ, 1E15)
    @test w(S.DEFAULT_DENSITY) ≈ 1E15
    n(ρ) = ρ / w(ρ)
    @test n(16 * S.DEFAULT_DENSITY) / n(S.DEFAULT_DENSITY) ≈ 16^S.PARTICLE_NUMBER_EXPONENT

    # Speed of sound of the freestream (air molecules without internal energy, 200 K):
    # re-entry at 7.5 km/s is Mach ≈24
    @test S.speed_of_sound(S.INFLOW_TEMPERATURE) ≈ 309.3 atol=0.5
end

@testset "inflow" begin
    species = S.Species()
    bc = S.InflowBC(1.225, 100, 273, species)
    @test bc.velocity == 100
    @test bc.most_probable_velocity ≈ 395.88169813584324 # √(2 k T / m), air
    @test bc.number_flux ≈ 206.69066954369123 / (species.mass * species.weighting)
    # No drift across the top and bottom boundaries: n uₘₚ / (2√π)
    @test bc.side_number_flux ≈ 1.225 / (species.mass * species.weighting) * bc.most_probable_velocity / (2√π)

    mesh = S.Mesh((1.5, 1.0))
    mesh.inflow_bc[] = bc
    particles = S.Particles()
    Δt = 1E-7
    S.insert_particles!(particles, mesh, Δt)

    expected = (bc.number_flux * mesh.length[2] + 2 * bc.side_number_flux * mesh.length[1]) * Δt
    @test isapprox(length(particles), expected; atol=3)
    # Each particle starts behind the boundary it enters through (left, bottom or top), moving inwards
    entering(x, v) = (x[1] <= 0 && v[1] > 0) || (x[2] <= 0 && v[2] > 0) || (x[2] >= mesh.length[2] && v[2] < 0)
    @test all(entering(particles.position[i], particles.velocity[i]) for i in 1:length(particles))
    # About as many through the bottom as through the top, moving along with the flow
    bottom = [i for i in 1:length(particles) if particles.position[i][2] <= 0]
    top = [i for i in 1:length(particles) if particles.position[i][2] >= mesh.length[2]]
    @test isapprox(length(bottom), bc.side_number_flux * mesh.length[1] * Δt; rtol=0.05)
    @test isapprox(length(top), length(bottom); rtol=0.1)
    @test isapprox(mean(particles.velocity[i][1] for i in bottom), bc.velocity; atol=5)

    # Never more than the buffer size
    small = S.Particles(10)
    S.insert_particles!(small, mesh, Δt)
    @test length(small) == 10
end
