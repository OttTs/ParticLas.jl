@testset "simulation" begin
    # Headless stepping with a filled domain
    sim = Simulation(Config(max_particles=10^5))
    seed_particles!(sim, 50_000)
    step!(sim)
    @test sim.step_count == 1
    @test 0 < num_particles(sim) <= 10^5
    @test_throws ArgumentError seed_particles!(sim, 10^5 + 1)

    # Paused: particles are not moved
    x = sim.particles.position[1:num_particles(sim)]
    step!(sim, (pause=true, do_collisions=true))
    @test sim.particles.position[1:num_particles(sim)] == x

    # Same seed → same result
    function run(seed)
        Random.seed!(seed)
        sim = Simulation(Config(max_particles=10^4))
        seed_particles!(sim, 5_000)
        for _ in 1:10
            step!(sim)
        end
        return sim.particles.position
    end
    @test run(1) == run(1)
    @test run(1) != run(2)

    # Chunk order of `move_particles!`: with 2…8 threads, each thread's (contiguous) range of
    # iterations gets some of any 16 neighboring chunks, e.g. the particles around a body
    @test sort(S.CHUNK_ORDER) == 1:S.NUM_CHUNKS
    @test S.CHUNK_ORDER[1:4] == [1, 33, 17, 49]
    @test all(Iterators.product(2:8, 1:(S.NUM_CHUNKS - 15))) do (nthreads, first)
        all(t -> any(in(first:(first + 15)), S.CHUNK_ORDER[S.chunk(S.NUM_CHUNKS, t, nthreads)]), 1:nthreads)
    end

    # Timings are only recorded if enabled
    sim = Simulation(Config(max_particles=10^3, timings=true))
    step!(sim)
    @test haskey(sim.timer.inner_timers, "move")
    sim = Simulation(Config(max_particles=10^3))
    step!(sim)
    @test isempty(sim.timer.inner_timers)
end

@testset "weighting and fill" begin
    # Freestream fill: N = ρ / (m ω) · area, ∝ 1/weighting
    n(w) = (sim = Simulation(Config(weighting=w, max_particles=10^6)); seed_particles!(sim); num_particles(sim))
    ρ = S.altitude_to_density(S.DEFAULT_ALTITUDE)
    @test n(5E15) ≈ ρ / (S.MASS * 5E15) * S.DEFAULT_ASPECT_RATIO * S.DOMAIN_HEIGHT^2 atol=1
    @test n(2.5E15) ≈ 2 * n(5E15) atol=2
    # At another altitude, the weighting changes: the number of particles ∝ density^exponent
    sim = Simulation(Config(weighting=5E15, max_particles=10^6))
    set_conditions!(sim; density=ρ / 81)
    @test sim.species.weighting ≈ S.particle_weighting(ρ / 81, 5E15)
    seed_particles!(sim)
    @test num_particles(sim) ≈ n(5E15) / 81^S.PARTICLE_NUMBER_EXPONENT atol=1
    # The time step follows the velocity: the distance per step ∝ velocity^exponent
    sim = Simulation(Config(time_step=2E-6, max_particles=10))
    @test sim.time_step == 2E-6 # default velocity
    distance(u) = (set_conditions!(sim; velocity=u); u * sim.time_step)
    @test distance(S.DEFAULT_VELOCITY / 40) ≈ distance(S.DEFAULT_VELOCITY) / 40^S.SCREEN_SPEED_EXPONENT
    @test sim.reference_time_step == 2E-6
    # Capped at the buffer size
    sim = Simulation(Config(weighting=1E12, max_particles=1000))
    seed_particles!(sim)
    @test num_particles(sim) == 1000
end

@testset "averaging" begin
    Random.seed!(1)
    sim = Simulation(Config(max_particles=10^5))
    seed_particles!(sim, 50_000)
    average = ParticLas.Average()
    data = ParticLas.SharedData(10^5, sim.mesh.num_grid_cells)
    data.pause = false
    advance!() = (step!(sim, data); ParticLas.update!(average, sim, data))
    values(variable) = (data.variable_to_plot = variable; ParticLas.send!(sim, data, average); data.cell_values[1:S.num_cells(sim.mesh)])

    # Off: the values of the current step
    advance!()
    @test average.steps == 0
    @test values(:ρ) == Float32.(sim.mesh.density)

    # On: averaged over the steps since it was switched on
    data.averaging = true
    N = zeros(Int, S.num_cells(sim.mesh))
    for _ in 1:20
        advance!()
        N .+= sim.mesh.∑v⁰
    end
    @test average.steps == 20
    ρ₁ = sim.species.weighting * sim.species.mass / prod(S.cellsize(sim.mesh)) # one particle per cell
    @test values(:ρ) ≈ ρ₁ .* N ./ 20
    @test var(values(:ρ)) < 0.2 * var(sim.mesh.density) # less noise than a single step
    # Freestream everywhere: the averages are close to the inflow condition in every cell,
    # whereas single steps have empty cells (u = 0) and cells with one particle (T = 0)
    @test all(u -> isapprox(u, S.DEFAULT_VELOCITY; rtol=0.05), values(:u))
    @test mean(values(:T)) ≈ S.INFLOW_TEMPERATURE rtol=0.05
    @test any(iszero, sim.mesh.temperature) && all(>(0), values(:T))

    # Paused steps do not count
    data.pause = true
    advance!()
    @test average.steps == 20
    data.pause = false

    # Off and on again: the average starts anew
    data.averaging = false
    advance!()
    @test values(:T) == Float32.(sim.mesh.temperature)
    data.averaging = true
    advance!()
    @test average.steps == 1 && average.∑v⁰ == sim.mesh.∑v⁰
    @test values(:u) ≈ norm.(sim.mesh.velocity)

    # New walls change the cells: the average starts anew
    advance!()
    x_wall = 40.5 * S.cellsize(sim.mesh)[1] # through the middle of grid cells: splits them in halves
    add_walls!(sim, [S.Point2(x_wall, 0.3), S.Point2(x_wall, 0.7)])
    advance!()
    @test S.num_cells(sim.mesh) > prod(sim.mesh.num_grid_cells)
    @test average.steps == 1 && average.∑v⁰ == sim.mesh.∑v⁰
    @test values(:ρ) ≈ sim.mesh.density # from the volumes of the split cells

    # A new altitude changes the weighting of the particles: the average sums their mass
    mass() = sim.species.weighting * sim.species.mass .* sim.mesh.∑v⁰
    m = mass()
    set_conditions!(sim; density=S.DEFAULT_DENSITY / 81)
    advance!()
    @test average.steps == 2
    @test values(:ρ) ≈ (m .+ mass()) ./ 2 ./ sim.mesh.volume

    # Particles are never averaged
    data.variable_to_plot = :particles
    ParticLas.send!(sim, data, average)
    @test data.particle_positions[1:num_particles(sim)] == sim.particles.position[1:num_particles(sim)]

    # No allocations
    allocations() = @allocated (ParticLas.update!(average, sim, data); ParticLas.send!(sim, data, average))
    data.variable_to_plot = :T
    allocations()
    @test allocations() == 0
end

@testset "aspect ratio of the domain" begin
    # Default: the display area on a 1920×1080 screen
    sim = Simulation(Config(max_particles=10))
    @test sim.mesh.length == (S.DEFAULT_ASPECT_RATIO, 1.0)
    @test sim.mesh.num_grid_cells == ParticLas.DEFAULT_NUM_GRID_CELLS == (112, 80)
    @test_throws ArgumentError Simulation(; aspect_ratio=0.0)

    # The domain is 1 m high and `aspect_ratio` m wide: the freestream has the same number density,
    # so the number of particles is ∝ the width. The inflow through the left boundary (∝ height) does
    # not change, the inflow through the top and bottom boundaries is ∝ the width
    function run(aspect_ratio)
        Random.seed!(1)
        sim = Simulation(Config(max_particles=10^6); aspect_ratio)
        @test sim.mesh.length == (aspect_ratio, 1.0)
        for _ in 1:20
            step!(sim, (pause=false, do_collisions=false)) # particles from the top and bottom stay inside
        end
        inflow = num_particles(sim)
        seed_particles!(sim)
        filled = num_particles(sim)
        x = maximum(p -> p[1], view(sim.particles.position, 1:filled))
        @test 0.99 * aspect_ratio < x <= aspect_ratio
        return filled, inflow, sim
    end
    filled₁, inflow₁, narrow = run(1.0)
    filled₂, inflow₂, wide = run(2.5)
    @test filled₂ ≈ 2.5 * filled₁ atol=2
    bc = wide.mesh.inflow_bc[]
    @test bc == narrow.mesh.inflow_bc[] # the same fluxes per boundary length
    @test inflow₂ - inflow₁ ≈ 20 * 2 * bc.side_number_flux * (2.5 - 1.0) * wide.time_step rtol=0.05
    @test wide.mesh.num_grid_cells == (200, 80) && length(wide.mesh.density) == 200 * 80

    # The bins of the channel hold one value per cell
    data = ParticLas.SharedData(10, wide.mesh.num_grid_cells)
    @test size(data.pixel_stencils) == (4, 1600, 640)
    data.variable_to_plot = :ρ
    ParticLas.send!(wide, data, ParticLas.Average())
    @test vec(data.grid_values) == Float32.(wide.mesh.density) # without walls: cells = grid cells
    @test size(ParticLas.SharedData(10).grid_values) == ParticLas.DEFAULT_NUM_GRID_CELLS
    # The time average too
    average = ParticLas.Average()
    data.averaging = data.pause = true
    ParticLas.update!(average, wide, data)
    data.pause = false
    ParticLas.update!(average, wide, data)
    ParticLas.send!(wide, data, average)
    @test vec(data.grid_values) ≈ Float32.(wide.mesh.density)
end

@testset "channel" begin
    c = ParticLas.SwapChannel(3, 10)
    # Without a simulation, the GUI (bin 1) waits for bin 2 ...
    t = @async ParticLas.swap!(c, 1)
    @test timedwait(() -> istaskdone(t), 0.5) == :timed_out
    # ... until the channel is closed
    close(c)
    @test ParticLas.isclosed(c)
    @test timedwait(() -> istaskdone(t), 2.0) == :ok
    @test (ParticLas.swap!(c, 1); ParticLas.swap!(c, 2); true) # never blocks after closing

    # A woken side must not miss a swap of the other side that happened before it got the lock back
    c = ParticLas.SwapChannel(3, 10)
    ParticLas.swap!(c, 2)                         # simulation: bin 2 → 3
    sim = @async ParticLas.swap!(c, 2)            # next bin (1) is used by the GUI: waits
    yield()
    gui = @async (ParticLas.swap!(c, 1); ParticLas.swap!(c, 1)) # wakes the simulation, then swaps again
    @test timedwait(() -> istaskdone(sim) && istaskdone(gui), 2.0) == :ok
    close(c)
end

@testset "frame log" begin
    log = G.FrameLog()
    for i in 1:300 # 5 s at 60 fps, 1 step per frame
        G.record!(log, 1/60, 1, 1000, 0, 0)
    end
    s = summarize_frame_log(log)
    @test s.target_met
    @test s.fps ≈ 60
    @test s.frames == count(>=(2.0), log.time)
    file = tempname() * ".csv"
    G.write_frame_log(file, log)
    @test summarize_frame_log(file) == s
    # Too slow: 30 fps
    log = G.FrameLog()
    for i in 1:150
        G.record!(log, 1/30, 1, 1000, 0, 0)
    end
    @test !summarize_frame_log(log).target_met
end

@testset "allocations" begin
    # Only a small, constant amount per step (Polyester's thread handling), nothing per particle
    function allocations(n)
        sim = Simulation(Config(max_particles=2n))
        pts = G.shape_points(:capsule)
        add_walls!(sim, pts)
        seed_particles!(sim, n)
        step!(sim)
        return @allocated step!(sim)
    end
    @test allocations(10^3) < 4096
    @test allocations(10^5) <= allocations(10^3)
end
