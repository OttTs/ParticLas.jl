@testset "geometry" begin
    a = S.Line(S.Point2(1.0, 5.0), S.Point2(-4.0, -10.0))
    b = S.Line(S.Point2(0.0, -1.0), S.Vec2(-3.5, -7.0))
    c = S.Line(S.Point2(0.0, -1.0), S.Vec2(-2.5, -5.0))

    @test S.startpoint(a) == S.Point2(1, 5)
    @test S.endpoint(a) == S.Point2(-4, -10)
    @test S.intersect(a, b) ≈ 0.8
    @test isnothing(S.intersect(a, c))

    # Touching counts: a segment ending exactly on (or starting exactly at) a vertical or horizontal one
    wall = S.Line(S.Point2(0.75, 0.4), S.Point2(0.75, 0.6))
    @test S.intersect(S.Line(S.Point2(0.7490103244781494, 0.5061161518096924), S.Point2(0.75, 0.50627)), wall) == 1
    @test S.intersect(S.Line(S.Point2(0.75, 0.5), S.Point2(0.76, 0.51)), wall) == 0
    @test isnothing(S.intersect(S.Line(S.Point2(0.7, 0.5), S.Point2(0.7499, 0.5)), wall))
end
