#=
Particle movement and wall collisions

Most particles are far from walls and just move straight (fast path). Particles near walls follow
their trajectory from wall hit to wall hit, using the walls stored per cell.
=#

"""
Move all particles by one time step, reflecting them at walls.
Particles leaving the domain are removed by the next `sort_particles!`.
"""
function move_particles!(particles, mesh, time_step, rngs=chunk_rngs())
    xₚ, vₚ, n = particles.position, particles.velocity, particles.n
    reach = WALL_SEARCH_RADIUS .* cellsize(mesh)

    # The chunks in CHUNK_ORDER: spreads the particles near walls over the threads
    @batch for j in 1:NUM_CHUNKS
        k = CHUNK_ORDER[j]
        rng = rngs[k] # for diffuse wall reflections
        @inbounds for i in chunk(n, k, NUM_CHUNKS)
            Δx = time_step * Vec2{Float64}(vₚ[i])
            # Fast path: no walls within WALL_SEARCH_RADIUS cells, and the particle moves less than
            # that → it cannot hit a wall
            if !mesh.near_wall[index_clamped(xₚ[i], mesh)] && abs(Δx[1]) < reach[1] && abs(Δx[2]) < reach[2]
                xₚ[i] = Point2{Float64}(xₚ[i]) + Δx
            else
                xₚ[i], vₚ[i] = move_with_walls(Point2{Float64}(xₚ[i]), Vec3{Float64}(vₚ[i]), time_step, mesh, rng)
            end
        end
    end
end

"""Move one particle, colliding with walls on its way. Returns the new position and velocity."""
function move_with_walls(x, v, time_step, mesh, rng)
    wall_bc = mesh.wall_bc[]
    wall = nothing
    Δt = time_step
    for _ in 1:1000 # After 1000 wall hits, just tunnel through it
        # The trajectory ends at the position as it will be stored (rounded to PARTICLE_FLOAT):
        # otherwise, rounding could put a particle that ends close to a wall behind it
        stop = Point2{Float64}(ParticlePosition(x + Δt * Vec2{Float64}(v)))
        trajectory = Line(x, stop) # from point x to point stop
        wall_hit = find_wall_hit(trajectory, mesh; last_wall = wall)
        if isnothing(wall_hit)
            return endpoint(trajectory), v
        end
        wall, α = wall_hit
        # The side the particle comes from (±1 along the wall normal): opposite to its movement across
        # the wall. (Not from its position: a particle can lie exactly on a wall, see `find_wall_hit`.)
        side = trajectory.vector ⋅ wall.normal > 0 ? -1.0 : 1.0
        # Hit point, moved slightly off the wall on that side (see WALL_OFFSET)
        x += trajectory.vector * α + WALL_OFFSET * side * wall.normal
        v = collide(v, wall, side, wall_bc, rng)
        Δt *= (1 - α)
    end
    return x, v
end

"""First wall (and the fraction of the trajectory until it is hit) or `nothing`."""
function find_wall_hit(trajectory::Line, mesh; last_wall)
    next_wall = nothing
    fraction = one(Float64)

    I_start = index_clamped(startpoint(trajectory), mesh)
    I_stop = index_clamped(endpoint(trajectory), mesh)
    for I in min(I_start, I_stop):max(I_start, I_stop)
        for wall in walls(mesh, I)
            wall == last_wall && continue
            r = intersect(trajectory, wall.line)
            isnothing(r) && continue
            # ≤: a hit at the very end of the trajectory counts. The end position is rounded to
            # PARTICLE_FLOAT and can lie exactly on a wall (vertical and horizontal walls lie on
            # PARTICLE_FLOAT coordinates); such a particle would cross the wall in the next step.
            if r <= fraction
                fraction = r
                next_wall = wall
            end
        end
    end

    isnothing(next_wall) && return nothing
    return next_wall, fraction
end

"""
New velocity of a particle hitting `wall` from `side` (±1 along the wall normal): specular or (with
the accommodation probability) diffuse. The particle always leaves the wall towards `side`.
"""
function collide(velocity, wall, side, wall_bc, rng)
    vₙ = sum(Vec2(velocity) .* wall.normal)

    if rand(rng) > wall_bc.accommodation_coefficient
        # Specular: the normal component is reversed (= -2vₙ for a particle moving towards the wall;
        # 0 for one that already moves away, e.g. a hit caused by rounding)
        Δvₙ = side * abs(vₙ) - vₙ
        return typeof(velocity)(
            velocity[1] + Δvₙ * wall.normal[1],
            velocity[2] + Δvₙ * wall.normal[2],
            velocity[3]
        )
    else
        # Sample v in wall local coordinates (v[1] > 0: away from the wall) and transform back
        v = sample_inflow_velocity(rng, wall_bc.most_probable_velocity)
        return typeof(velocity)(
            side * (wall.normal[1] * v[1] - wall.normal[2] * v[2]),
            side * (wall.normal[2] * v[1] + wall.normal[1] * v[2]),
            v[3]
        )
    end
end