#=
Random sampling. All functions take the random number generator as first argument, so that
threads can use their own generator (see `NUM_CHUNKS`).
=#

"""
    sample_inflow_velocity([rng,] most_probable_velocity, velocity=0)

Velocity of a particle crossing a boundary, from a Maxwellian with drift `velocity` in x direction.
"""
function sample_inflow_velocity(rng::AbstractRNG, most_probable_velocity, velocity=zero(Float64))
    zs = samplezs(rng, velocity / most_probable_velocity)
    return Vec3(
        velocity - zs * most_probable_velocity,
        √0.5 * most_probable_velocity * randn(rng),
        √0.5 * most_probable_velocity * randn(rng)
    )
end
sample_inflow_velocity(most_probable_velocity, velocity=zero(Float64)) =
    sample_inflow_velocity(Random.default_rng(), most_probable_velocity, velocity)

"""Round randomly such that the expected value is `x`."""
stochastic_round(x) = (rand() > x - floor(x)) ? floor(Int64, x) : ceil(Int64, x)

"""
Sample the random variable zs for a given speed ratio a.
See "Garcia and Wagner - 2006 - Generation of the Maxwellian inflow distribution".
"""
function samplezs(rng::AbstractRNG, a::Number)
    if a < -0.4
        z = 0.5*(a - √(a^2+2))
        β = a - (1 - a) * (a - z)
        while true
            if exp(-β^2) / (exp(-β^2) + 2 * (a - z) * (a - β) * exp(-z^2)) > rand(rng)
                zs = -√(β^2 - log(rand(rng)))
                (zs - a) / zs > rand(rng) && return zs
            else
                zs = β + (a - β) * rand(rng)
                (a - zs) / (a - z) * exp(z^2 - zs^2) > rand(rng) && return zs
            end
        end
    elseif a < 0
        while true
            zs = -√(a^2 - log(rand(rng)))
            (zs - a) / zs > rand(rng) && return zs
        end
    elseif a == 0
        return -√(-log(rand(rng)))
    elseif a < 1.3
        while true
            u = rand(rng)
            a * √π / (a * √π + 1 + a^2) > u && return -1/√2 * abs(randn(rng))
            (a * √π + 1) / (a * √π + 1 + a^2) > u && return -√(-log(rand(rng)))
            zs = (1 - √rand(rng)) * a
            exp(-zs^2) > rand(rng) && return zs
        end
    else # a > 1.3
        while true
            if 1 / (2 * a * √π + 1) > rand(rng)
                zs = -√(-log(rand(rng)))
            else
                zs = 1 / √2 * randn(rng)
            end
            (a - zs) / a > rand(rng) && return zs
        end
    end
end
