# Diamond airfoil (supersonic wing profile), tilted nose up: strong shock below, expansion above
function draw_diamond()
    chord, thickness = 0.3, 0.08
    α = 10 / 180 * π # angle of attack
    center = Point2f(0.65, 0.5)
    corners = Point2f[(-chord / 2, 0), (0, thickness / 2), (chord / 2, 0), (0, -thickness / 2), (-chord / 2, 0)]
    # Rotate clockwise by α: the leading edge (left) goes up
    return [center + Point2f(p[1] * cos(α) + p[2] * sin(α), p[2] * cos(α) - p[1] * sin(α)) for p in corners]
end
pts = draw_diamond()
