#=
Walls (line segments drawn by the user or from example shapes) and the wall boundary condition
=#

"""Wall segment from `a` to `b` with its unit normal."""
struct Wall
    normal::Vec2{Float64}
    line::Line
    function Wall(a, b)
        v = Vec(b .- a)
        normal = Vec(-v[2], v[1]) / norm(v)
        return new(normal, Line(Point2{Float64}(a), v))
    end
end

"""
Wall boundary condition: with probability `accommodation_coefficient`, particles are reflected
diffusely (new velocity from the wall temperature), otherwise specularly.
"""
struct WallBC
    most_probable_velocity::Float64
    accommodation_coefficient::Float64

    WallBC(T, α, species) = new(√(2 * BOLTZMANN_CONST * T / species.mass), α)
end
