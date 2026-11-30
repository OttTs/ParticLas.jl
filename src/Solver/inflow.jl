#=
Inflow: the freestream enters the domain through the left, top and bottom boundaries

The altitude sets the density of the freestream (and the weighting of the particles), the velocity
points in x direction.
=#

# U.S. Standard Atmosphere 1976: altitude (km) and density (kg/m³)
const ATMOSPHERE_ALTITUDES = [70.0, 75.0, 80.0, 86.0, 90.0, 100.0, 110.0, 120.0]
const ATMOSPHERE_DENSITIES = [8.2829E-5, 3.9921E-5, 1.8458E-5, 6.958E-6, 3.416E-6, 5.604E-7, 9.708E-8, 2.222E-8]

"""
    altitude_to_density(h)

Density of the atmosphere in kg/m³ at altitude `h` in km: U.S. Standard Atmosphere 1976,
interpolated exponentially between the tabulated altitudes (70–120 km, extrapolated outside).
"""
function altitude_to_density(h)
    hs, ρs = ATMOSPHERE_ALTITUDES, ATMOSPHERE_DENSITIES
    i = clamp(searchsortedlast(hs, h), 1, length(hs) - 1)
    t = (h - hs[i]) / (hs[i + 1] - hs[i])
    return ρs[i] * (ρs[i + 1] / ρs[i])^t
end

const DEFAULT_DENSITY = altitude_to_density(DEFAULT_ALTITUDE)

"""
    particle_weighting(density, reference_weighting)

Weighting factor for the freestream `density`, `reference_weighting` at the default altitude.

With a constant weighting, the number of simulation particles would be ∝ density, which changes by a
factor of ≈190 between 80 and 110 km: the screen would be empty high up and the simulation too
slow low down. Instead, the number of particles is ∝ density^PARTICLE_NUMBER_EXPONENT (factor ≈14):
the gas still looks thinner high up. The gas density, and with it the collision rate, follows
`density`: at low altitudes, each simulation particle stands for more molecules.
"""
particle_weighting(density, reference_weighting) =
    reference_weighting * (density / DEFAULT_DENSITY)^(1 - PARTICLE_NUMBER_EXPONENT)

"""
Inflow boundary condition from the freestream density `ρ`, velocity `u` (in x direction) and
temperature `T`: number of particles entering per time and boundary length, and their velocity
distribution.
"""
struct InflowBC
    density::Float64
    number_flux::Float64      # through the left boundary
    side_number_flux::Float64 # through the top and the bottom boundary (each)
    velocity::Float64
    most_probable_velocity::Float64

    function InflowBC(ρ, u, T, species)
        m, w = species.mass, species.weighting
        uₘₚ = √(2 * BOLTZMANN_CONST * T / m)
        n = ρ / (m * w) # simulation particles per volume
        return new(ρ, boundary_flux(n, uₘₚ, u / uₘₚ), boundary_flux(n, uₘₚ, 0.0), u, uₘₚ)
    end
end

"""
Number of particles per time and length crossing a boundary from a Maxwellian with number density
`n`, most probable velocity `uₘₚ` and speed ratio `s` (drift velocity into the domain / `uₘₚ`).
"""
boundary_flux(n, uₘₚ, s) = n * uₘₚ / (2√π) * (exp(-s^2) + √π * s * (1 + erf(s)))

"""
Insert new particles at the left, top and bottom boundaries (appended after the existing ones).
The numbers follow the inflow number fluxes; particles beyond the buffer size are dropped.
At the top and bottom boundaries, the gas moves along the boundary: without the inflow there, the
gas near them would thin out (particles leave with their thermal motion, but none enter).
"""
function insert_particles!(particles, mesh, time_step)
    bc = mesh.inflow_bc[]
    uₘₚ, u = bc.most_probable_velocity, bc.velocity
    Lx, Ly = mesh.length

    # Left: velocities from the flux distribution with drift u (x component > 0)
    insert_at_boundary!(particles, bc.number_flux * Ly * time_step, time_step) do
        return Point2{Float64}(0, rand() * Ly), sample_inflow_velocity(uₘₚ, u)
    end
    # Bottom and top: no drift across the boundary, u along it
    for (y, direction) in ((0.0, 1.0), (Ly, -1.0))
        insert_at_boundary!(particles, bc.side_number_flux * Lx * time_step, time_step) do
            vₙ, vₜ, v₃ = sample_inflow_velocity(uₘₚ) # vₙ > 0: into the domain
            return Point2{Float64}(rand() * Lx, y), Vec3(u + vₜ, direction * vₙ, v₃)
        end
    end
end

"""
Append about `expected_number` particles with (boundary position, velocity) from `sample()`.
Each starts moved back from the boundary by a random fraction of a time step (avoids that all new
particles enter the domain as a "wall").
"""
function insert_at_boundary!(sample, particles, expected_number, time_step)
    xₚ, vₚ = particles.position, particles.velocity
    num_new = min(stochastic_round(expected_number), max_particles(particles) - particles.n)
    @inbounds for i in (particles.n + 1):(particles.n + num_new)
        x, v = sample()
        vₚ[i] = v
        xₚ[i] = x - rand() * time_step * Vec2{Float64}(v)
    end
    particles.n += num_new
end
