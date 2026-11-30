@testset "statistics" begin
    σ = rand()
    samples = [S.sample_inflow_velocity(√2 * σ) for i in 1:10^5]
    @test isapprox(mean(samples), S.Vec(σ * √(π / 2), 0, 0); atol=5E-2)
    @test isapprox(var(samples), S.Vec((4 - π) / 2 * σ^2, σ^2, σ^2); atol=5E-2)

    x = rand()
    @test isapprox(mean([S.stochastic_round(x) for i in 1:10^5]), x; atol=5E-2)
end