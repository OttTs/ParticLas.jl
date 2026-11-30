#=
Geometry: line segments and their intersection
=#

"""Line segment from `point` to `point + vector`."""
struct Line
    point::Point2{Float64}
    vector::Vec2{Float64}
    Line(p1::Point2, p2::Point2) = new(p1, Vec(p2 - p1))
    Line(p::Point2, v::Vec2) = new(p, v)
end

startpoint(l::Line) = l.point
endpoint(l::Line) = l.point + l.vector

"""
    intersect(a, b)

Intersection of the segments `a` and `b`: the fraction of `a` (0…1) at which `b` is crossed,
or `nothing` if they do not intersect (or are parallel). Touching counts, also within
INTERSECTION_TOLERANCE beyond the segment ends (rounding errors): for a particle trajectory `a`,
a missed hit would let the particle through a wall, an additional hit at the very end does no harm.
"""
function intersect(a::Line, b::Line)::Union{Nothing, Float64}
    d = a.vector × b.vector
    d == 0 && return nothing
    # Difference of the points first: exact for a point on a vertical or horizontal segment, e.g. a
    # trajectory that ends exactly on a wall gives exactly u = 1
    ab = b.point - a.point
    t = (ab × a.vector) / d # fraction of b
    u = (ab × b.vector) / d # fraction of a
    ε = INTERSECTION_TOLERANCE
    (-ε <= t <= 1 + ε && -ε <= u <= 1 + ε) || return nothing
    return clamp(u, 0.0, 1.0)
end
