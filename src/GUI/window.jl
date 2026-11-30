#=
Window: frame loop and the data exchange with the simulation

Each frame: poll events, replay due autopilot actions, build the menu (ImGui), swap data with the
simulation, draw the canvas (particles or heatmap) and the menu, wait for the next frame.
The frame loop does not allocate (except for the statistics text, twice per second), so the GUI
does not cause garbage collections.
=#

"""Open the window of the app (see `create_window`), to be closed with `close_window`."""
open_window(config::Config) = create_window("ParticLas"; config.fullscreen, config.resolution)

function close_window(window)
    glfwDestroyWindow(window)
    glfwTerminate()
    return nothing
end

"""
Aspect ratio (width / height) of the display area of `window`. The simulation domain must be created
with this aspect ratio: the display then shows the whole domain, undistorted.
"""
display_aspect_ratio(window) = aspect_ratio(Layout(glfwGetFramebufferSize(window)...))

"""
    run_gui(window, domain, channel, config, strings, actions)

Run the GUI in `window` (see `open_window`) until it is closed (✕ button, `:quit` action, or the
channel is closed by the simulation). Runs on the calling thread. `domain`: size of the simulation
domain in m (see `display_aspect_ratio`), `actions`: autopilot, see `parse_scenario`.
"""
function run_gui(window, domain::NTuple{2, Float64}, channel::SwapChannel, config::Config, strings::Strings,
        actions::Vector{Action})
    (; vsync, screenshot_dir) = config
    # Vsync: wait for as many display refreshes as come closest to FRAMERATE.
    # In a window on Windows, the desktop compositor (DWM) shows the frames. OpenGL's vsync releases the
    # frame loop at about the moment DWM composes, so a frame lands randomly in the next composition or
    # the one after: frames are shown twice or skipped (micro stutter). There, the loop waits for DWM
    # instead (DwmFlush, as e.g. the mpv player does), so each composition gets exactly one new frame.
    refreshes = vsync ? max(1, round(Int, glfwGetVideoMode(glfwGetPrimaryMonitor()).refreshRate / FRAMERATE)) : 0
    dwm_vsync = vsync && !config.fullscreen && Sys.iswindows()
    glfwSwapInterval(dwm_vsync ? 0 : refreshes)
    context = ig.CreateContext()
    fonts = setup_style()
    lib.ImGui_ImplGlfw_InitForOpenGL(Ptr{lib.GLFWwindow}(window), true)
    lib.ImGui_ImplOpenGL3_Init("#version 330")

    canvas = Canvas(config.max_particles, size(data(channel, 1).grid_values))
    logo_textures = (logo_texture(LOGOS[1].image), logo_texture(LOGOS[2].image), logo_texture(LOGOS[3].image))
    gui = GuiState(strings, fonts, Float32.(domain); show_stats=config.show_stats)
    player = ScenarioPlayer(actions)
    frame_log = isnothing(config.log) ? nothing : FrameLog()
    gui_log = GuiLog() # CPU time and allocations of the GUI per frame (summary with the frame log)
    stats = FrameStats()

    set_timer_resolution(true)
    try
        frame_period = 1 / FRAMERATE
        next_frame = time()
        last_frame = time_ns()
        last_steps = data(channel, 1).step_count
        last_gc = Base.gc_time_ns()
        while !gui.quit && !glfwWindowShouldClose(window) && !isclosed(channel)
            @gc_safe glfwPollEvents()
            work_start = time_ns()
            allocated_start = Base.gc_bytes()
            advance!(player, gui, channel, screenshot_dir)

            # GUI: menu and input
            width, height = glfwGetFramebufferSize(window)
            layout = Layout(width, height)
            set_ui_scale!(layout.ui)
            lib.ImGui_ImplOpenGL3_NewFrame()
            lib.ImGui_ImplGlfw_NewFrame()
            inject_mouse!(gui, layout)
            ig.NewFrame()
            ig.IsKeyPressed(lib.ImGuiKey_F1, false) && (gui.show_stats = !gui.show_stats)
            draw_menu!(gui, channel, logo_textures, layout)
            handle_wall_drawing!(gui, channel, layout)

            # Hand the user input to the simulation, receive the data to plot
            swap_wait = exchange!(channel, gui)
            d = data(channel, 1)

            # Overlay on the canvas
            dl = ig.GetBackgroundDrawList()
            draw_walls(dl, layout, gui.walls, gui.wall_buffer)
            draw_rounded_corners(dl, layout)
            gui.show_stats && draw_stats(dl, layout, gui.stats_text)
            ig.Render()

            # Render: background, canvas, ImGui on top
            glViewport(0, 0, width, height)
            b = BACKGROUND_COLOR
            glClearColor(b[1], b[2], b[3], b[4])
            glClear(GL_COLOR_BUFFER_BIT)
            begin_canvas(layout)
            if PLOT_VARIABLES[gui.plot] == :particles
                draw_particles(canvas, layout, d.particle_positions, d.num_particles)
            else
                draw_heatmap(canvas, layout, gui.domain, d, gui.color_range, log_color_scale(PLOT_VARIABLES[gui.plot]))
            end
            glViewport(0, 0, width, height)
            lib.ImGui_ImplOpenGL3_RenderDrawData(Ptr{Cint}(ig.GetDrawData()))
            if !isempty(gui.screenshot)
                save_screenshot(gui.screenshot, width, height)
                gui.screenshot = ""
            end
            work_ns = time_ns() - work_start - swap_wait
            isnothing(frame_log) || record!(gui_log, work_ns, Base.gc_bytes() - allocated_start)

            @gc_safe glfwSwapBuffers(window)
            if dwm_vsync
                for _ in 1:refreshes
                    @gc_safe dwm_flush()
                end
            end
            vsync || (next_frame = wait_until(next_frame + frame_period))

            # Statistics
            now = time_ns()
            frame_s = (now - last_frame) / 1e9
            last_frame = now
            steps = d.step_count - last_steps
            last_steps = d.step_count
            gc = Base.gc_time_ns()
            record!(stats, gui, frame_s, steps, d.num_particles, work_ns)
            isnothing(frame_log) || record!(frame_log, frame_s, steps, d.num_particles, swap_wait, gc - last_gc)
            last_gc = gc
        end
    finally
        set_timer_resolution(false)
        lib.ImGui_ImplOpenGL3_Shutdown()
        lib.ImGui_ImplGlfw_Shutdown()
        ig.DestroyContext(context)
    end

    if !isnothing(frame_log)
        comment = string(vsync ? "vsync" : "no vsync", ", weighting ", config.weighting,
            ", max_particles ", config.max_particles, ", threads ", Threads.nthreads(:default))
        write_frame_log(config.log, frame_log; comment)
        # Core.stdout: `stdout` is an untyped global (not trimmable)
        print_summary(Core.stdout, summarize_frame_log(frame_log; fps=FRAMERATE))
        print_summary(Core.stdout, gui_log)
    end
    return nothing
end

"""GUI CPU time (without waiting for the simulation) and allocations per frame."""
struct GuiLog
    work_ms::Vector{Float64}
    allocated::Vector{Int} # bytes allocated by the whole process during the GUI work of a frame
    GuiLog() = new(sizehint!(Float64[], 100_000), sizehint!(Int[], 100_000))
end

function record!(log::GuiLog, work_ns::UInt64, allocated::Int)
    push!(log.work_ms, 1e-6 * work_ns)
    push!(log.allocated, allocated)
    return nothing
end

function print_summary(io::IO, log::GuiLog; skip_frames=120)
    n = length(log.work_ms)
    n > skip_frames || return nothing
    work = log.work_ms[skip_frames+1:end]
    allocated = log.allocated[skip_frames+1:end]
    @printf(io, "GUI work per frame: p50 %.2f ms, p99 %.2f ms | allocated during GUI work: mean %.0f B/frame, %.1f%% of frames > 0 B\n",
        quantile(work, 0.5), quantile(work, 0.99), sum(allocated) / length(allocated),
        100 * count(>(0), allocated) / length(allocated))
end

"""
Swap data with the simulation: the user input of this frame goes to the simulation, the data to
plot comes back. Returns the waiting time in ns.
"""
function exchange!(channel::SwapChannel, gui::GuiState)
    d = data(channel, 1)
    pause, collisions, averaging = d.pause, d.do_collisions, d.averaging
    density, velocity, accommodation = d.inflow_density, d.inflow_velocity, d.accommodation_coefficient

    start = time_ns()
    swap!(channel, 1)
    wait = time_ns() - start

    d = data(channel, 1)
    d.pause, d.do_collisions, d.averaging = pause, collisions, averaging
    d.inflow_density, d.inflow_velocity, d.accommodation_coefficient = density, velocity, accommodation
    d.delete_particles = false
    d.delete_walls = false
    d.fill_particles = false
    d.variable_to_plot = PLOT_VARIABLES[gui.plot]
    empty!(d.new_walls)
    return wait
end

"""Wait until `target` (in `time()` seconds): sleep, then spin for the last ~1.5 ms."""
function wait_until(target::Float64)
    now = time()
    now >= target && return now # late: continue from now
    remaining = target - now
    remaining > 0.002 && sleep(remaining - 0.0015)
    while time() < target
        GC.safepoint()
    end
    return target
end

"""Statistics overlay (F1): accumulated over half a second, so the text rarely changes."""
mutable struct FrameStats
    elapsed::Float64
    frames::Int
    steps::Int
    work_ns::UInt64
end
FrameStats() = FrameStats(0.0, 0, 0, 0)

function record!(s::FrameStats, gui::GuiState, frame_s::Float64, steps::Int, particles::Int, work_ns::UInt64)
    if !gui.show_stats
        s.elapsed, s.frames, s.steps, s.work_ns = 0.0, 0, 0, 0
        return nothing
    end
    s.elapsed += frame_s
    s.frames += 1
    s.steps += steps
    s.work_ns += work_ns
    if s.elapsed >= 0.5
        gui.stats_text = string("fps: ", round(Int, s.frames / s.elapsed),
            "   sim steps/s: ", round(Int, s.steps / s.elapsed),
            "   particles: ", particles,
            "   GUI: ", round(s.work_ns / s.frames / 1e6; digits=2), " ms/frame")
        s.elapsed, s.frames, s.steps, s.work_ns = 0.0, 0, 0, 0
    end
    return nothing
end

function draw_stats(dl::Ptr{lib.ImDrawList}, l::Layout, text::String)
    isempty(text) && return nothing
    x, y = l.canvas[1] + px(16), l.canvas[2] + px(12)
    size = ig.CalcTextSize(text)
    ig.AddRectFilled(dl, (x - px(6), y - px(4)), (x + size.x + px(6), y + size.y + px(4)), COLOR_STATS_BACKGROUND, px(6))
    ig.AddText(dl, C_NULL, px(CONTENT_FONTSIZE), (x, y), COLOR_TEXT, text)
    return nothing
end

const COLOR_STATS_BACKGROUND = u32((1f0, 1f0, 1f0, 0.8f0))

function save_screenshot(path::String, width::Int, height::Int)
    pixels = Vector{UInt8}(undef, 3 * width * height)
    glPixelStorei(GL_PACK_ALIGNMENT, 1)
    glReadPixels(0, 0, width, height, GL_RGB, GL_UNSIGNED_BYTE, pixels)
    write_png(path, width, height, pixels)
    println(Core.stdout, "Screenshot: ", path)
    return nothing
end
