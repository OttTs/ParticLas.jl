@testset "resources" begin
    # Languages: every file in languages/ is embedded and defines all strings
    @test first.(G.LANGUAGES) == ["english", "german"]
    @test G.get_strings("german").play == "Start"
    @test_throws ArgumentError G.get_strings("klingon")
    for (_, strings) in G.LANGUAGES
        @test all(!isempty, (getfield(strings, f) for f in fieldnames(G.Strings) if fieldtype(G.Strings, f) == String))
    end

    # Shapes: points inside the default domain
    @test G.SHAPE_NAMES == (:triangle, :circle, :diamond, :capsule)
    for name in G.SHAPE_NAMES
        pts = G.shape_points(name)
        @test pts isa Vector{G.Point2f} && length(pts) >= 2
        @test all(p -> all(0 .< p .< (S.DEFAULT_ASPECT_RATIO * S.DOMAIN_HEIGHT, S.DOMAIN_HEIGHT)), pts)
    end
    # In a wider or narrower domain, the shapes keep their distance to the center of the domain
    default_width = Float32(S.DEFAULT_ASPECT_RATIO * S.DOMAIN_HEIGHT)
    @test G.shape_offset((default_width, 1f0)) == G.Point2f(0, 0)
    @test G.shape_offset((default_width + 1f0, 1f0)) ≈ G.Point2f(0.5, 0)
    @test G.shape_offset((default_width - 0.5f0, 1f0)) ≈ G.Point2f(-0.25, 0)
    @test_throws ArgumentError G.shape_points(:square)

    # Logos and fonts are embedded
    @test all(l -> length(l.image.pixels) == 4 * l.image.width * l.image.height > 0, G.LOGOS)
    @test !isempty(G.FONT_DATA) && !isempty(G.BOLD_FONT_DATA)
end

@testset "png" begin
    # RGB image, rows from bottom to top (as read from OpenGL) → PNG → RGBA, rows from top to bottom
    width, height = 5, 3
    rgb = rand(UInt8, 3 * width * height)
    file = tempname() * ".png"
    G.write_png(file, width, height, rgb)
    img = G.read_png(file)
    @test (img.width, img.height) == (width, height)
    flipped = reshape(rgb, 3, width, height)[:, :, end:-1:1]
    @test reshape(img.pixels, 4, width, height)[1:3, :, :] == flipped
    @test all(==(0xff), reshape(img.pixels, 4, :)[4, :])
end

@testset "autopilot" begin
    actions = G.parse_scenario([1.0 => :quit, 0.0 => :plot => :T, 0.5 => :shape => :capsule, 0.0 => :altitude => 95])
    @test [a.time for a in actions] == [0.0, 0.0, 0.5, 1.0]
    @test actions[1] == G.Action(0.0, :plot, 4)
    @test actions[3] == G.Action(0.5, :shape, 4)
    @test actions[4].kind == :quit && isnan(actions[4].value)
    @test G.parse_scenario([0.0 => :averaging => true]) == [G.Action(0.0, :averaging, 1)]
    @test_throws ArgumentError G.parse_scenario([0.0 => :plot => :pressure])
    @test length(G.BENCHMARK_ACTIONS) == length(BENCHMARK_SCENARIO)
end

@testset "layout" begin
    l = G.Layout(1920, 1080)
    @test l.canvas[1] + l.canvas[3] + G.BORDER_WIDTH == l.menu[1]                 # display | menu
    @test l.menu[1] + l.menu[3] + G.BORDER_WIDTH == 1920
    @test all(G.to_screen(l, G.Point2f(0, 0)) .≈ (l.canvas[1], l.canvas[2] + l.canvas[4])) # bottom left
    p = G.Point2f(0.3, 0.7)
    @test G.to_mesh(l, G.to_screen(l, p)...) ≈ p

    # The domain follows the display area: it is shown undistorted and fills the canvas exactly
    @test G.aspect_ratio(l) ≈ S.DEFAULT_ASPECT_RATIO # 1920×1080: the default domain
    for (width, height) in ((1920, 1080), (1600, 900), (1280, 720), (1024, 768), (2560, 1080), (3440, 1440), (5120, 1440))
        lw = G.Layout(width, height)
        aspect = G.aspect_ratio(lw)
        @test aspect ≈ lw.canvas[3] / lw.canvas[4]
        sim = Simulation(Config(max_particles=10); aspect_ratio=aspect)
        domain = G.Point2f(sim.mesh.length)
        # Same number of pixels per m in both directions: a circle stays a circle, and a particle
        # moves as many pixels per step in x as in y direction
        x₀, y₀ = G.to_screen(lw, G.Point2f(0.5, 0.5))
        @test G.to_screen(lw, G.Point2f(0.6, 0.5))[1] - x₀ ≈ y₀ - G.to_screen(lw, G.Point2f(0.5, 0.6))[2]
        # Top right corner of the domain = top right corner of the canvas
        @test all(isapprox.(G.to_screen(lw, domain), (lw.canvas[1] + lw.canvas[3], lw.canvas[2]); atol=1e-2))
        @test all(isapprox.(G.view_size(lw), Tuple(domain); rtol=1e-5))
        # The speed on screen only depends on the height of the window, not on its width
        @test lw.scale ≈ G.Layout(2 * width, height).scale
        # Almost square cells
        Δx, Δy = S.cellsize(sim.mesh)
        @test isapprox(Δx, Δy; rtol=0.01)
    end
    # Degenerate windows still give a valid domain
    @test all(G.ASPECT_RATIO_RANGE[1] <= G.aspect_ratio(G.Layout(w, h)) <= G.ASPECT_RATIO_RANGE[2]
        for (w, h) in ((1, 1), (300, 900), (10_000, 100), (400, 20)))

    # The menu fits at GUI scale 1 on a 1920×1080 screen, lower windows scale the GUI down
    # (the default window of 1600×900 only slightly)
    @test l.ui == 1 && G.MENU_MIN_HEIGHT <= l.menu[4]
    @test 0.95 < G.Layout(1600, 900).ui < 1
    for (width, height) in ((1600, 900), (1280, 768), (1280, 720))
        small = G.Layout(width, height)
        @test 0.5 < small.ui < 1
        @test small.ui * G.MENU_MIN_HEIGHT <= small.menu[4] + 1e-3
        @test small.menu[3] ≈ small.ui * G.MENU_WIDTH
    end

    # Window size of the app (--windowed=<width>x<height>)
    @test ParticLas.parse_resolution("1280x720") == (1280, 720)
    @test all(isnothing, ParticLas.parse_resolution.(["1280", "1280x", "x720", "0x720", "axb", "1x2x3"]))
end
