#=
Gas species
=#

"""
    Species(weighting=WEIGHTING)

Properties of the simulated gas. `weighting` is the number of real molecules per simulation
particle: the number of simulation particles is ∝ 1/weighting. It depends on the inflow density
(see `particle_weighting`), so `set_conditions!` replaces the species of a `Simulation`.
"""
struct Species
    weighting::Float64
    mass::Float64
    ref_temperature::Float64
    ref_viscosity::Float64
    ref_exponent::Float64

    function Species(weighting=WEIGHTING)
        μᵣ = reference_viscosity(MASS, REF_TEMP, REF_DIA, REF_EXP)
        return new(weighting, MASS, REF_TEMP, μᵣ, REF_EXP)
    end
end

"""Speed of sound in the gas at temperature `T` (monatomic gas: heat capacity ratio 5/3)."""
speed_of_sound(T) = √(5 / 3 * BOLTZMANN_CONST * T / MASS)

"""Viscosity at the reference temperature from the variable hard sphere (VHS) model."""
function reference_viscosity(mₛ, Tᵣ, dᵣ, ω)
    return 30 * √(mₛ * BOLTZMANN_CONST * Tᵣ / π) / (4 * (5 - 2 * ω) * (7 - 2 * ω) * dᵣ^2)
end
