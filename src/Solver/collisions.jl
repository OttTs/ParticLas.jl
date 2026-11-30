#=
BGK collision operator

Works cell by cell on the sorted particles (see `sort_particles!`): the particles of a cell are
contiguous and stay in the L1 cache for all sub-steps. For each cell:
  1. velocity moments → density, velocity, temperature (also needed for the visualization)
  2. relaxation probability from the collision frequency
  3. relax: with this probability, a particle gets a new velocity from the local Maxwellian
  4. conservation: shift and scale the velocities so that momentum and energy are conserved exactly
The cells are processed in parallel in chunks with about the same number of particles.
=#

"""
    collide_particles!(sim; relax=true)

Calculate the macroscopic values of all cells and, if `relax`, apply the collision operator.
"""
function collide_particles!(sim; relax=true)
    (; particles, mesh, species, time_step, rngs, cell_chunks) = sim
    vₚ = particles.velocity
    balance_cell_chunks!(cell_chunks, mesh, particles.n)
    @batch for k in eachindex(rngs)
        rng = rngs[k]
        for c in cell_chunks[k]:(cell_chunks[k + 1] - 1)
            collide_cell!(vₚ, mesh, c, species, time_step, relax, rng)
        end
    end
end

function collide_cell!(vₚ, mesh, c, species, time_step, relax, rng)
    ω, m, Tᵣ, ωᵣ, μᵣ = species.weighting, species.mass, species.ref_temperature, species.ref_exponent, species.ref_viscosity
    V = @inbounds mesh.volume[c]
    r = cell_range(mesh, c)

    # 1. Moments and macroscopic values
    N, ∑v, ∑v² = sum_velocities(vₚ, r)
    N, u, σ² = calculate_moments(N, ∑v, ∑v²)
    σ = √σ²
    ρ = ω * m * N / V
    T = σ² * m / BOLTZMANN_CONST
    @inbounds begin
        mesh.∑v⁰[c], mesh.∑v¹[c], mesh.∑v²[c] = N, ∑v, ∑v²
        mesh.density[c], mesh.velocity[c], mesh.temperature[c], mesh.scale_parameter[c] = ρ, u, T, σ
    end

    # 2. Relaxation probability: 1 - exp(-Δt ν) with the collision frequency ν = p / μ(T)
    P = 0.0
    if T > 0
        μ = μᵣ * (T / Tᵣ)^ωᵣ
        ν = ρ * BOLTZMANN_CONST * T / (μ * m)
        P = 1 - exp(-time_step * ν)
    end
    @inbounds mesh.relaxation_probability[c] = P
    (relax && N >= 2) || return

    # 3. Relax
    @inbounds for i in r
        rand(rng) < P && (vₚ[i] = u + σ * randn(rng, Vec3{Float64}))
    end

    # 4. Conservation: restore the mean velocity u and variance σ² of the cell
    _, ∑vₜ, ∑vₜ² = sum_velocities(vₚ, r)
    _, uₜ, σₜ² = calculate_moments(N, ∑vₜ, ∑vₜ²)
    ratio = iszero(σₜ²) ? zero(σ) : σ / √σₜ²
    @inbounds for i in r
        vₚ[i] = u + ratio * (vₚ[i] - uₜ)
    end
end

"""Number of particles, ∑v and ∑v⋅v of the particles `r`."""
function sum_velocities(vₚ, r)
    ∑v, ∑v² = zero(Vec3{Float64}), zero(Float64) # Float64 sums, also for Float32 particles
    @inbounds for i in r
        v = Vec3{Float64}(vₚ[i])
        ∑v += v
        ∑v² += v ⋅ v
    end
    return length(r), ∑v, ∑v²
end

"""Number of particles N, mean velocity u and variance σ² (per component) from the raw moments."""
function calculate_moments(N, ∑v, ∑v²)
    # Cell is empty
    N < 1 && return 0, zero(∑v), zero(∑v²)

    u = ∑v / N

    # Only 1 particle in cell
    N == 1 && return N, u, zero(∑v²)

    ∑c² = ∑v² - (∑v ⋅ ∑v) / N
    σ² = max(∑c² / (3(N - 1)), zero(∑c²))
    return N, u, σ²
end
