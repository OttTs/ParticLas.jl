#=
Menu and GUI state

The widgets and the autopilot call the same action functions (`set_altitude!`, `add_shape!`, ...),
which write into the GUI's channel bin.
=#

const ALTITUDE_RANGE = range(Float64(MIN_ALTITUDE), Float64(MAX_ALTITUDE); step=1.0)
const LOG_MACH_RANGE = range(log(MIN_MACH), log(MAX_MACH); length=1001) # velocity slider: ln(Mach)
const ACCOMMODATION_RANGE = range(0.0, 1.0; step=0.01)

mutable struct GuiState
    strings::Strings
    fonts::Fonts
    domain::NTuple{2, Float32}   # size of the simulation domain in m
    altitude::Float64
    velocity::Float64
    altitude_text::String        # readouts next to the sliders
    mach_text::String
    velocity_text::String        # below the Mach number
    accommodation::Float64
    collisions::Bool
    collisions_knob::Float32     # knob positions of the toggles (0 = off … 1 = on, animated)
    plot::Int                    # index into PLOT_VARIABLES
    averaging::Bool              # plot time-averaged values
    averaging_knob::Float32
    color_range::NTuple{2, Float32}
    walls::Vector{Point2f}       # wall polylines (mesh coordinates), separated by NaN
    wall_buffer::Vector{lib.ImVec2}
    drawing::Bool
    quit::Bool
    show_stats::Bool
    stats_text::String
    screenshot::String           # save a screenshot to this file at the end of the frame ("" = no)
    # Scripted mouse (autopilot): replaces the real mouse once a mouse action was replayed
    mouse_scripted::Bool
    mouse_position::Point2f      # mesh coordinates
    mouse_down::Bool
end

function GuiState(strings::Strings, fonts::Fonts, domain::NTuple{2, Float32}; show_stats::Bool)
    walls = sizehint!(Point2f[], 100_000)
    return GuiState(strings, fonts, domain, DEFAULT_ALTITUDE, DEFAULT_VELOCITY,
        altitude_text(DEFAULT_ALTITUDE), mach_text(DEFAULT_VELOCITY), velocity_text(DEFAULT_VELOCITY),
        DEFAULT_ACCOMMODATION_COEFFICIENT,
        true, 1f0, 1, false, 0f0, (NaN32, NaN32), walls, Vector{lib.ImVec2}(undef, 1024), false, false, show_stats, "", "",
        false, Point2f(0, 0), false)
end

"""Feed the scripted mouse to ImGui (after the GLFW backend, so that it overrides the real mouse)."""
function inject_mouse!(gui::GuiState, l::Layout)
    gui.mouse_scripted || return nothing
    io = ig.GetIO()
    x, y = to_screen(l, gui.mouse_position)
    lib.ImGuiIO_AddMousePosEvent(io, x, y)
    lib.ImGuiIO_AddMouseButtonEvent(io, 0, gui.mouse_down)
    return nothing
end

#=
Actions
=#
function set_altitude!(gui::GuiState, channel, altitude::Float64)
    gui.altitude = altitude
    gui.altitude_text = altitude_text(altitude)
    data(channel, 1).inflow_density = altitude_to_density(altitude)
    update_color_range!(gui, channel)
end

function set_velocity!(gui::GuiState, channel, velocity::Float64)
    gui.velocity = velocity
    gui.mach_text = mach_text(velocity)
    gui.velocity_text = velocity_text(velocity)
    data(channel, 1).inflow_velocity = velocity
    update_color_range!(gui, channel)
end

function set_accommodation!(gui::GuiState, channel, coefficient::Float64)
    gui.accommodation = coefficient
    data(channel, 1).accommodation_coefficient = coefficient
end

function set_collisions!(gui::GuiState, channel, on::Bool)
    gui.collisions = on
    data(channel, 1).do_collisions = on
end

function set_plot!(gui::GuiState, channel, i::Int)
    gui.plot = i
    update_color_range!(gui, channel)
end

"""Plot the time average of the macroscopic values, starting now (see `ParticLas.Average`)."""
function set_averaging!(gui::GuiState, channel, on::Bool)
    gui.averaging = on
    data(channel, 1).averaging = on
end

function update_color_range!(gui::GuiState, channel)
    d = data(channel, 1)
    gui.color_range = color_range(PLOT_VARIABLES[gui.plot], d.inflow_density, d.inflow_velocity)
end

"""
Color range of the heatmap: from 0 to 5× the inflow density or to the inflow velocity (linear), or
from half the inflow temperature (the expansion behind objects is colder) to the stagnation temperature
of the fastest inflow (logarithmic, see `log_color_scale`). The temperature range is fixed: the gas in
front of an object heats up ∝ velocity² (stagnation temperature T∞ + m u²/(5 k_B) for a monatomic gas),
from 470 K at Mach 2 to 42 000 K at Mach 25. Rarefied regions out of equilibrium can be hotter.
"""
function color_range(variable::Symbol, density::Float64, velocity::Float64)
    variable == :ρ && return (0f0, Float32(5 * density))
    variable == :u && return (0f0, Float32(velocity))
    variable == :T && return (Float32(INFLOW_TEMPERATURE / 2),
        Float32(INFLOW_TEMPERATURE + MASS * MAX_VELOCITY^2 / (5BOLTZMANN_CONST)))
    return (NaN32, NaN32)
end

"""Logarithmic heatmap colors for the temperature: it spans almost three orders of magnitude."""
log_color_scale(variable::Symbol) = variable == :T

# Readouts next to the sliders: the altitude, the Mach number (velocity / speed of sound) and below it
# the velocity
altitude_text(altitude) = string(round(Int, altitude), " km")
function mach_text(velocity)
    mach = velocity / SPEED_OF_SOUND
    return mach < 9.95 ? string("Mach ", round(mach; digits=1)) : string("Mach ", round(Int, mach))
end
velocity_text(velocity) =
    velocity < 995 ? string(round(Int, velocity), " m/s") : string(round(velocity / 1000; digits=1), " km/s")
# Reserve space for the widest readouts
const WIDEST_READOUTS = (altitude_text(MAX_ALTITUDE), mach_text(9.9 * SPEED_OF_SOUND), mach_text(MAX_VELOCITY))

function add_shape!(gui::GuiState, channel, i::Int)
    points = shape_points(i) # a new vector on every click: shifted in place below
    offset = shape_offset(gui.domain)
    for k in eachindex(points)
        points[k] += offset
    end
    append!(gui.walls, points)
    push!(gui.walls, Point2f(NaN))
    new_walls = data(channel, 1).new_walls
    for k in 2:length(points)
        push!(new_walls, (points[k-1], points[k]))
    end
end

"""
Shift of the example shapes in a `domain` (its size in m). The shapes are defined for the default
domain; in a wider or narrower one, they keep their distance to the center of the domain.
"""
shape_offset(domain::NTuple{2, Float32}) =
    Point2f((domain[1] - Float32(DEFAULT_ASPECT_RATIO * DOMAIN_HEIGHT)) / 2, 0)

function remove_walls!(gui::GuiState, channel)
    data(channel, 1).delete_walls = true
    empty!(gui.walls)
    gui.drawing = false
end

remove_particles!(channel) = (data(channel, 1).delete_particles = true; nothing)
fill_particles!(channel) = (data(channel, 1).fill_particles = true; nothing)
toggle_play!(channel) = (d = data(channel, 1); d.pause = !d.pause; nothing)
is_paused(channel) = data(channel, 1).pause


#=
Layout of the menu: logos at the top, then one section (white box) per group of widgets, the
footer at the bottom. All rows have fixed heights, so the size of each section is known before
its widgets are drawn. Spare height goes into the gaps between the sections (up to MAX_SECTION_GAP).
Sizes are design sizes (GUI scale 1), converted with `px`.
=#
const LOGO_HEIGHT = 118f0    # logo area at the top of the menu (see LOGOS)
const FOOTER_HEIGHT = 26f0   # footer area at the bottom
const MIN_SECTION_GAP = 10f0
const MAX_SECTION_GAP = 24f0
const SECTION_PADDING = 16f0
const TITLE_GAP = 12f0       # below a section title
const ROW_GAP = 14f0         # between the rows of a section
const SLIDER_ROW = 24f0      # row heights
const CAPTION_ROW = 14f0     # velocity below the Mach number
const CAPTION_FONTSIZE = 13
const TOGGLE_ROW = 28f0
const LABEL_GAP = 20f0       # between a label and its widget

section_height(content) = SECTION_PADDING + content + SECTION_PADDING
titled_section_height(content) = section_height(SECTION_FONTSIZE + TITLE_GAP + content)

const INFLOW_HEIGHT = titled_section_height(2SLIDER_ROW + CAPTION_ROW + TOGGLE_ROW + 2ROW_GAP)
const WALL_HEIGHT = titled_section_height(SLIDER_ROW)
const PLOTTING_HEIGHT = titled_section_height(BUTTON_HEIGHT + ROW_GAP + TOGGLE_ROW)
const SHAPES_HEIGHT = titled_section_height(2BUTTON_HEIGHT + BUTTON_GAP)
const ACTIONS_HEIGHT = section_height(BUTTON_HEIGHT + BUTTON_GAP + PLAY_BUTTON_HEIGHT)
const SECTIONS_HEIGHT = INFLOW_HEIGHT + WALL_HEIGHT + PLOTTING_HEIGHT + SHAPES_HEIGHT + ACTIONS_HEIGHT
"""Height the menu needs at GUI scale 1 (with the smallest gaps). Smaller windows scale the GUI down."""
const MENU_MIN_HEIGHT = LOGO_HEIGHT + SECTIONS_HEIGHT + 5MIN_SECTION_GAP + FOOTER_HEIGHT

const MENU_FLAGS = lib.ImGuiWindowFlags_NoDecoration | lib.ImGuiWindowFlags_NoMove |
    lib.ImGuiWindowFlags_NoSavedSettings | lib.ImGuiWindowFlags_NoBringToFrontOnFocus |
    lib.ImGuiWindowFlags_NoScrollWithMouse | lib.ImGuiWindowFlags_NoNav

"""Draw a section box with a bold title (screen position and size). Returns the y position of its first row."""
function titled_section(dl, fonts::Fonts, title::String, x, y, w, h)
    section(dl, x, y, w, h)
    draw_text(dl, fonts.bold, SECTION_FONTSIZE, (x + px(SECTION_PADDING), y + px(SECTION_PADDING)), COLOR_TITLE, title)
    return y + px(SECTION_PADDING + SECTION_FONTSIZE + TITLE_GAP)
end

function draw_menu!(gui::GuiState, channel, logo_textures::NTuple{3, GLuint}, l::Layout)
    s, fonts = gui.strings, gui.fonts
    mx, my, mw, mh = l.menu
    ig.SetNextWindowPos((mx, my))
    ig.SetNextWindowSize((mw, mh))
    ig.Begin("##menu", C_NULL, MENU_FLAGS)
    dl = ig.GetWindowDrawList()

    # Logos, close button
    for i in 1:3
        logo = LOGOS[i]
        h = px(logo.height)
        w = h * logo.image.width / logo.image.height
        cx, cy = mx + mw / 2 + px(logo.offset[1]), my + px(logo.offset[2])
        ig.AddImage(dl, lib.ImTextureRef(UInt64(logo_textures[i])), (cx - w / 2, cy - h / 2), (cx + w / 2, cy + h / 2))
    end
    size = px(CLOSE_BUTTON_SIZE)
    close_button((mx + mw - px(8) - size / 2, my + px(8) + size / 2), size) && (gui.quit = true)

    # Sections: box (x, w) and content (cx, cw) in pixels; gap in design units
    gap = clamp((mh / UI_SCALE[] - LOGO_HEIGHT - FOOTER_HEIGHT - SECTIONS_HEIGHT) / 5, MIN_SECTION_GAP, MAX_SECTION_GAP)
    x, w = mx + px(MENU_PADDING), mw - px(2MENU_PADDING)
    cx, cw = x + px(SECTION_PADDING), w - px(2SECTION_PADDING)
    slider_row, toggle_row, row_gap = px(SLIDER_ROW), px(TOGGLE_ROW), px(ROW_GAP)
    button_height, button_gap = px(BUTTON_HEIGHT), px(BUTTON_GAP)
    top = round(my + px(LOGO_HEIGHT + gap))
    regular_width(text) = ig.CalcTextSize(text).x
    # Widgets of the inflow conditions and of the plotting section start at the same x
    label_width = max(regular_width(s.altitude), regular_width(s.velocity), regular_width(s.collisions),
        regular_width(s.display), regular_width(s.averaging)) + px(LABEL_GAP)
    # Readouts right of the sliders, right-aligned (no closure over cx: it is boxed, see the logos)
    slider_width = cw - label_width - maximum(regular_width, WIDEST_READOUTS) - px(LABEL_GAP)

    # Inflow conditions
    y = titled_section(dl, fonts, s.inflow_conditions, x, top, w, px(INFLOW_HEIGHT))
    label(dl, fonts.regular, s.altitude, cx, y, slider_row)
    altitude = slider("##altitude", gui.altitude, ALTITUDE_RANGE, cx + label_width, y, slider_width, slider_row)
    altitude != gui.altitude && set_altitude!(gui, channel, altitude)
    label(dl, fonts.regular, gui.altitude_text, cx + cw - regular_width(gui.altitude_text), y, slider_row)
    y += slider_row + row_gap
    label(dl, fonts.regular, s.velocity, cx, y, slider_row)
    log_mach = log(gui.velocity / SPEED_OF_SOUND)
    new_log_mach = slider("##velocity", log_mach, LOG_MACH_RANGE, cx + label_width, y, slider_width, slider_row)
    new_log_mach != log_mach && set_velocity!(gui, channel, SPEED_OF_SOUND * exp(new_log_mach))
    label(dl, fonts.regular, gui.mach_text, cx + cw - regular_width(gui.mach_text), y, slider_row)
    caption_width = text_size(fonts.regular, CAPTION_FONTSIZE, gui.velocity_text).x
    draw_text(dl, fonts.regular, CAPTION_FONTSIZE, (cx + cw - caption_width, y + slider_row - px(2)), COLOR_FOOTER,
        gui.velocity_text)
    y += slider_row + px(CAPTION_ROW) + row_gap
    label(dl, fonts.regular, s.collisions, cx, y, toggle_row)
    collisions, gui.collisions_knob = toggle("##collisions", gui.collisions, gui.collisions_knob, cx + label_width, y, toggle_row)
    collisions != gui.collisions && set_collisions!(gui, channel, collisions)
    top = round(top + px(INFLOW_HEIGHT + gap))

    # Wall interaction: specular [slider] diffuse
    y = titled_section(dl, fonts, s.wall_interaction, x, top, w, px(WALL_HEIGHT))
    left, right = regular_width(s.specular) + px(LABEL_GAP), regular_width(s.diffuse) + px(LABEL_GAP)
    label(dl, fonts.regular, s.specular, cx, y, slider_row)
    accommodation = slider("##accommodation", gui.accommodation, ACCOMMODATION_RANGE, cx + left, y, cw - left - right, slider_row)
    accommodation != gui.accommodation && set_accommodation!(gui, channel, accommodation)
    label(dl, fonts.regular, s.diffuse, cx + cw - right + px(LABEL_GAP), y, slider_row)
    top = round(top + px(WALL_HEIGHT + gap))

    # Plotting
    y = titled_section(dl, fonts, s.plotting, x, top, w, px(PLOTTING_HEIGHT))
    label(dl, fonts.regular, s.display, cx, y, button_height)
    plot = dropdown("##plot", s.menu_options, gui.plot, fonts.regular, cx + label_width, y, cw - label_width)
    plot != gui.plot && set_plot!(gui, channel, plot)
    y += button_height + row_gap
    label(dl, fonts.regular, s.averaging, cx, y, toggle_row)
    averaging, gui.averaging_knob = toggle("##averaging", gui.averaging, gui.averaging_knob, cx + label_width, y, toggle_row)
    averaging != gui.averaging && set_averaging!(gui, channel, averaging)
    top = round(top + px(PLOTTING_HEIGHT + gap))

    # Shapes: 2×2 buttons
    y = titled_section(dl, fonts, s.shapes, x, top, w, px(SHAPES_HEIGHT))
    bw = (cw - button_gap) / 2
    for i in 1:4
        row, col = divrem(i - 1, 2)
        button(s.shape_labels[i], fonts.bold, cx + col * (bw + button_gap), y + row * (button_height + button_gap), bw) &&
            add_shape!(gui, channel, i)
    end
    top = round(top + px(SHAPES_HEIGHT + gap))

    # Remove walls / particles, play
    section(dl, x, top, w, px(ACTIONS_HEIGHT))
    y = top + px(SECTION_PADDING)
    button(s.remove_walls, fonts.bold, cx, y, bw) && remove_walls!(gui, channel)
    button(s.remove_particles, fonts.bold, cx + bw + button_gap, y, bw) && remove_particles!(channel)
    y += button_height + button_gap
    paused = is_paused(channel)
    play_button(paused, paused ? s.play : s.pause, fonts.bold, cx, y, cw) && toggle_play!(channel)

    # Footer at the bottom
    centered_text(dl, fonts.regular, FOOTER_FONTSIZE, s.footer, COLOR_FOOTER, mx, my + mh - px(FOOTER_HEIGHT), mw, px(FOOTER_HEIGHT))

    ig.End()
    return nothing
end


#=
Drawing walls with the mouse: segments of at least MIN_WALL_LENGTH pixels go to the simulation
=#
function handle_wall_drawing!(gui::GuiState, channel, l::Layout)
    mouse = ig.GetMousePos()
    x, y, w, h = l.canvas
    inside = x < mouse.x < x + w && y < mouse.y < y + h
    pressed = ig.IsMouseDown(0)
    p = to_mesh(l, mouse.x, mouse.y)
    walls = gui.walls

    if pressed && inside && !gui.drawing
        unsafe_load(ig.GetIO().WantCaptureMouse) && return nothing # the mouse belongs to the menu
        gui.drawing = true
        push!(walls, p, p)
    elseif pressed && inside && gui.drawing
        walls[end] = p
        dx = (walls[end][1] - walls[end-1][1]) * l.scale
        dy = (walls[end][2] - walls[end-1][2]) * l.scale
        if dx^2 + dy^2 > MIN_WALL_LENGTH^2
            add_wall!(walls, channel)
            push!(walls, p)
        end
    elseif gui.drawing # released, or left the canvas
        walls[end] = Point2f(clamp(p[1], 0, gui.domain[1]), clamp(p[2], 0, gui.domain[2]))
        add_wall!(walls, channel)
        push!(walls, Point2f(NaN))
        gui.drawing = false
    end
    return nothing
end

# Send the last segment of the wall that is being drawn to the simulation (no zero-length walls)
function add_wall!(walls::Vector{Point2f}, channel)
    a, b = walls[end-1], walls[end]
    a == b || push!(data(channel, 1).new_walls, (a, b))
    return nothing
end
