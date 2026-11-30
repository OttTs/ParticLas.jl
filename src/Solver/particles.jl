#=
Particles are stored as a struct of arrays. The particles 1:n are alive.

- Positions and velocities are stored with `PARTICLE_FLOAT` precision (calculations use Float64).
- The cell of a particle is not stored but computed from its position (`cell`, `index`): this
  saves memory bandwidth, which limits all particle loops.
- New particles are appended (n increases).
- Particles leaving the domain are simply left outside; `sort_particles!` (once per step) removes
  them and sorts the others by cell. Afterwards, the particles of cell c are `cell_range(mesh, c)`
  → per-cell operations work on contiguous memory and need no scattered writes.
=#
const ParticlePosition = Point2{PARTICLE_FLOAT}
const ParticleVelocity = Vec3{PARTICLE_FLOAT}

mutable struct Particles
    position::Vector{ParticlePosition}
    velocity::Vector{ParticleVelocity}
    n::Int
    # Second set of buffers for sorting (swapped with the ones above)
    position_buffer::Vector{ParticlePosition}
    velocity_buffer::Vector{ParticleVelocity}

    Particles(max_particles=DEFAULT_MAX_PARTICLES) = new(
        zeros(ParticlePosition, max_particles),
        zeros(ParticleVelocity, max_particles),
        0,
        zeros(ParticlePosition, max_particles),
        zeros(ParticleVelocity, max_particles),
    )
end

Base.length(p::Particles) = p.n
max_particles(p::Particles) = length(p.position)
Base.empty!(p::Particles) = (p.n = 0; p)
