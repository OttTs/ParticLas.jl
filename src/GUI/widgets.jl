#=
Widgets: sections, slider, toggle, buttons, dropdown menu, close button

All widgets are drawn with ImGui's draw list at absolute screen positions; ImGui only handles the
interaction (invisible buttons, combo box). Look: white sections with rounded corners on a light
blue background, thin sliders with white knobs, light buttons with a border, blue accents.

Sizes are design sizes in pixels at a GUI scale of 1; `px` converts them to the current scale
(see `ui_scale`). Positions passed to the widgets are screen positions.
=#

"""Pack a color into ImGui's 32 bit format (IM_COL32: A << 24 | B << 16 | G << 8 | R)."""
function u32(c::Color)
    byte(x) = UInt32(round(clamp(x, 0f0, 1f0) * 255))
    return byte(c[1]) | byte(c[2]) << 8 | byte(c[3]) << 16 | byte(c[4]) << 24
end

const COLOR_BACKGROUND = u32(BACKGROUND_COLOR)
const COLOR_WALL = u32(WALL_COLOR)
const COLOR_WHITE = u32(RGBf(1, 1, 1))
const COLOR_SECTION = u32(SECTION_COLOR)
const COLOR_SECTION_BORDER = u32(SECTION_BORDER_COLOR)
const COLOR_TITLE = u32(TITLE_COLOR)
const COLOR_TEXT = u32(TEXT_COLOR)
const COLOR_FOOTER = u32(FOOTER_COLOR)
const COLOR_ACCENT = u32(ACCENT_COLOR)
const COLOR_ACCENT_HOVER = u32(ACCENT_HOVER_COLOR)
const COLOR_ACCENT_ACTIVE = u32(ACCENT_ACTIVE_COLOR)
const COLOR_TRACK = u32(TRACK_COLOR)
const COLOR_BUTTON = u32(BUTTON_COLOR)
const COLOR_BUTTON_HOVER = u32(BUTTON_HOVER_COLOR)
const COLOR_BUTTON_ACTIVE = u32(BUTTON_ACTIVE_COLOR)
const COLOR_BUTTON_BORDER = u32(BUTTON_BORDER_COLOR)

const WALL_LINE_WIDTH = 2f0
const PARTICLE_SIZE = 4f0          # diameter in pixels (see `particle_size`)
const MIN_PARTICLE_SIZE = 1.5f0
const FULL_SIZE_PARTICLES = 100_000 # more particles are drawn smaller
const SECTION_ROUNDING = 14f0
const BUTTON_HEIGHT = 38f0         # also the dropdown menu
const PLAY_BUTTON_HEIGHT = 44f0
const BUTTON_ROUNDING = 8f0
const BUTTON_GAP = 10f0            # between buttons
const SLIDER_TRACK_HEIGHT = 8f0
const SLIDER_KNOB_RADIUS = 11f0
const TOGGLE_WIDTH = 46f0
const TOGGLE_HEIGHT = 26f0
const CLOSE_BUTTON_SIZE = 26f0

"""Current scale of the GUI (see `ui_scale`), set by `set_ui_scale!`."""
const UI_SCALE = Ref(1f0)

"""Design size → pixels at the current GUI scale."""
px(x) = UI_SCALE[] * Float32(x)

vec2(p) = lib.ImVec2(Float32(p[1]), Float32(p[2]))
vec4(c::Color) = lib.ImVec4(c[1], c[2], c[3], c[4])

function set_color!(style::Ptr{lib.ImGuiStyle}, index, c::Color)
    unsafe_store!(Ptr{lib.ImVec4}(style.Colors) + Int(index) * sizeof(lib.ImVec4), vec4(c))
    return nothing
end

"""The two fonts of the GUI (in ImGui's font atlas). The regular font is ImGui's default font."""
struct Fonts
    regular::Ptr{lib.ImFont}
    bold::Ptr{lib.ImFont}
end

"""Load the fonts (embedded Inter Regular and Bold) and set the style of the dropdown menu. Returns the `Fonts`."""
function setup_style()
    io = ig.GetIO()
    io.IniFilename = C_NULL # do not write imgui.ini

    # The font data stays owned by Julia (global constants, never freed)
    config = lib.ImFontConfig_ImFontConfig()
    config.FontDataOwnedByAtlas = false
    atlas = unsafe_load(io.Fonts)
    regular = GC.@preserve FONT_DATA ig.AddFontFromMemoryTTF(atlas, pointer(FONT_DATA), length(FONT_DATA),
        Float32(CONTENT_FONTSIZE), config)
    bold = GC.@preserve BOLD_FONT_DATA ig.AddFontFromMemoryTTF(atlas, pointer(BOLD_FONT_DATA),
        length(BOLD_FONT_DATA), Float32(CONTENT_FONTSIZE), config)
    lib.ImFontConfig_destroy(config)

    style = ig.GetStyle()
    style.FontSizeBase = Float32(CONTENT_FONTSIZE)
    style.WindowBorderSize = 0f0
    style.FrameBorderSize = 1f0
    style.PopupBorderSize = 1f0
    set_style_sizes!(style)

    set_color!(style, lib.ImGuiCol_WindowBg, MENU_COLOR)
    set_color!(style, lib.ImGuiCol_Text, TEXT_COLOR)
    set_color!(style, lib.ImGuiCol_Border, BUTTON_BORDER_COLOR)
    set_color!(style, lib.ImGuiCol_FrameBg, DROPDOWN_COLOR)
    set_color!(style, lib.ImGuiCol_FrameBgHovered, BUTTON_COLOR)
    set_color!(style, lib.ImGuiCol_FrameBgActive, BUTTON_HOVER_COLOR)
    set_color!(style, lib.ImGuiCol_PopupBg, SECTION_COLOR)
    set_color!(style, lib.ImGuiCol_Header, BUTTON_COLOR)
    set_color!(style, lib.ImGuiCol_HeaderHovered, BUTTON_HOVER_COLOR)
    set_color!(style, lib.ImGuiCol_HeaderActive, BUTTON_ACTIVE_COLOR)
    return Fonts(regular, bold)
end

"""Sizes of ImGui's style at the current GUI scale (fonts are scaled by ImGui itself)."""
function set_style_sizes!(style::Ptr{lib.ImGuiStyle})
    style.FontScaleMain = UI_SCALE[]
    style.WindowRounding = px(SCENE_CORNER_RADIUS)
    # Whole pixels: ImGui truncates the auto-fit height of the dropdown list, a fractional padding
    # made the list a fraction of a pixel too small for its options, which showed a scrollbar
    style.WindowPadding = vec2((round(px(10)), round(px(10))))
    # Dropdown menu: the frame has the height of a button
    style.FrameRounding = px(BUTTON_ROUNDING)
    style.FramePadding = vec2((px(14), px(BUTTON_HEIGHT - CONTENT_FONTSIZE) / 2))
    style.PopupRounding = px(BUTTON_ROUNDING)
    style.ItemSpacing = vec2((px(10), px(8)))
    style.ItemInnerSpacing = vec2((px(10), px(6)))
    return nothing
end

"""Set the GUI scale (before `ig.NewFrame`)."""
function set_ui_scale!(scale::Float32)
    scale == UI_SCALE[] && return nothing
    UI_SCALE[] = scale
    set_style_sizes!(ig.GetStyle())
    return nothing
end

"""Size of `text` in `font` with the design font `size`, in pixels (an `ImVec2`)."""
function text_size(font::Ptr{lib.ImFont}, size, text::String)
    ig.PushFont(font, Float32(size)) # scaled by ImGui (style.FontScaleMain)
    s = ig.CalcTextSize(text)
    ig.PopFont()
    return s
end

"""Text at the screen position `pos` (top left) with the design font `size`."""
draw_text(dl, font::Ptr{lib.ImFont}, size, pos, color::UInt32, text::String) =
    ig.AddText(dl, font, px(size), pos, color, text)

"""Text label, vertically centered on a row at `y` with height `row_height` (pixels)."""
function label(dl, font::Ptr{lib.ImFont}, text::String, x, y, row_height)
    draw_text(dl, font, CONTENT_FONTSIZE, (x, y + (row_height - px(CONTENT_FONTSIZE)) / 2), COLOR_TEXT, text)
end

"""Text centered in a box (pixels), shrunk if it is wider than the box minus a margin."""
function centered_text(dl, font::Ptr{lib.ImFont}, size, text::String, color::UInt32, x, y, w, h; margin=12f0)
    size, m = Float32(size), px(margin)
    width = text_size(font, size, text).x
    for _ in 1:3 # the width is not exactly proportional to the font size
        width > w - 2m || break
        size *= (w - 2m) / width
        width = text_size(font, size, text).x
    end
    draw_text(dl, font, size, (x + (w - width) / 2, y + (h - px(size)) / 2), color, text)
end

"""Section: white box with rounded corners and a thin border."""
function section(dl, x, y, w, h)
    r = px(SECTION_ROUNDING)
    ig.AddRectFilled(dl, (x, y), (x + w, y + h), COLOR_SECTION, r)
    ig.AddRect(dl, (x + 0.5f0, y + 0.5f0), (x + w - 0.5f0, y + h - 0.5f0), COLOR_SECTION_BORDER, r, 1f0)
end

"""Invisible button at an absolute position. Returns (clicked, hovered, active); hand cursor when hovered."""
function invisible_button(id::String, x, y, w, h)
    ig.SetCursorScreenPos((x, y))
    clicked = ig.InvisibleButton(id, (w, h))
    hovered, active = ig.IsItemHovered(), ig.IsItemActive()
    (hovered || active) && ig.SetMouseCursor(lib.ImGuiMouseCursor_Hand)
    return clicked, hovered, active
end

"""
    slider(id, value, range, x, y, width, row_height) -> value

Slider: thin rounded track, highlighted left of the value, white round knob.
The value snaps to `range`.
"""
function slider(id::String, value::Float64, range::StepRangeLen{Float64}, x, y, width, row_height)
    r = px(SLIDER_KNOB_RADIUS)
    _, hovered, active = invisible_button(id, x, y, width, row_height)
    if active
        f = clamp((ig.GetMousePos().x - x - r) / (width - 2r), 0f0, 1f0)
        value = range[1 + round(Int, f * (length(range) - 1))]
    end
    f = Float32((value - first(range)) / (last(range) - first(range)))
    knob = x + r + f * (width - 2r)
    cy = y + row_height / 2
    t = px(SLIDER_TRACK_HEIGHT) / 2
    dl = ig.GetWindowDrawList()
    ig.AddRectFilled(dl, (x, cy - t), (x + width, cy + t), COLOR_TRACK, t)
    ig.AddRectFilled(dl, (x, cy - t), (knob, cy + t), active ? COLOR_ACCENT_ACTIVE : COLOR_ACCENT, t)
    rk = (active || hovered) ? 1.1f0 * r : r
    ig.AddCircleFilled(dl, (knob, cy), rk, COLOR_WHITE)
    ig.AddCircle(dl, (knob, cy), rk, active ? COLOR_ACCENT_ACTIVE : COLOR_ACCENT, 0, px(2))
    return value
end

"""
    toggle(id, on, position, x, y, row_height) -> (on, position)

Toggle switch: blue when on, white knob. `position` (0 = off … 1 = on) animates the knob.
"""
function toggle(id::String, on::Bool, position::Float32, x, y, row_height)
    w, h = px(TOGGLE_WIDTH), px(TOGGLE_HEIGHT)
    y += (row_height - h) / 2
    clicked, hovered, _ = invisible_button(id, x, y, w, h)
    clicked && (on = !on)
    # Animate the knob (0.15 s from one side to the other)
    step = unsafe_load(ig.GetIO().DeltaTime) / 0.15f0
    position = on ? min(1f0, position + step) : max(0f0, position - step)
    dl = ig.GetWindowDrawList()
    color = on ? (hovered ? COLOR_ACCENT_HOVER : COLOR_ACCENT) : (hovered ? COLOR_BUTTON_BORDER : COLOR_TRACK)
    ig.AddRectFilled(dl, (x, y), (x + w, y + h), color, h / 2)
    ig.AddCircleFilled(dl, (x + h / 2 + position * (w - h), y + h / 2), h / 2 - px(3), COLOR_WHITE)
    return on, position
end

"""Button with a light fill, a thin border and a centered bold label; returns `true` when clicked."""
function button(label::String, font::Ptr{lib.ImFont}, x, y, w, h=px(BUTTON_HEIGHT))
    clicked, hovered, active = invisible_button(label, x, y, w, h)
    dl = ig.GetWindowDrawList()
    fill = active ? COLOR_BUTTON_ACTIVE : (hovered ? COLOR_BUTTON_HOVER : COLOR_BUTTON)
    r = px(BUTTON_ROUNDING)
    ig.AddRectFilled(dl, (x, y), (x + w, y + h), fill, r)
    ig.AddRect(dl, (x + 0.5f0, y + 0.5f0), (x + w - 0.5f0, y + h - 0.5f0), COLOR_BUTTON_BORDER, r, 1f0)
    centered_text(dl, font, BUTTON_FONTSIZE, label, COLOR_TITLE, x, y, w, h)
    return clicked
end

"""Play/pause button: blue, white bold label with a play (▶) or pause (❚❚) icon; returns `true` when clicked."""
function play_button(paused::Bool, label::String, font::Ptr{lib.ImFont}, x, y, w, h=px(PLAY_BUTTON_HEIGHT))
    clicked, hovered, active = invisible_button("##play", x, y, w, h)
    dl = ig.GetWindowDrawList()
    fill = active ? COLOR_ACCENT_ACTIVE : (hovered ? COLOR_ACCENT_HOVER : COLOR_ACCENT)
    ig.AddRectFilled(dl, (x, y), (x + w, y + h), fill, px(BUTTON_ROUNDING))
    # Icon and label, centered together
    size = px(PLAY_FONTSIZE)
    icon = 0.8f0 * size
    gap = 0.5f0 * size
    left = x + (w - icon - gap - text_size(font, PLAY_FONTSIZE, label).x) / 2
    cy = y + h / 2
    if paused
        ig.AddTriangleFilled(dl, (left, cy - icon / 2), (left, cy + icon / 2), (left + 0.9f0 * icon, cy), COLOR_WHITE)
    else
        bar = 0.3f0 * icon
        ig.AddRectFilled(dl, (left + 0.05f0 * icon, cy - icon / 2), (left + 0.05f0 * icon + bar, cy + icon / 2), COLOR_WHITE, 1f0)
        ig.AddRectFilled(dl, (left + 0.95f0 * icon - bar, cy - icon / 2), (left + 0.95f0 * icon, cy + icon / 2), COLOR_WHITE, 1f0)
    end
    draw_text(dl, font, PLAY_FONTSIZE, (left + icon + gap, cy - size / 2), COLOR_WHITE, label)
    return clicked
end

"""Round close button with a cross, at the screen position `center` with `size` pixels; returns `true` when clicked."""
function close_button(center::NTuple{2, Float32}, size::Float32)
    r = size / 2
    clicked, hovered, active = invisible_button("##close", center[1] - r, center[2] - r, size, size)
    dl = ig.GetWindowDrawList()
    ig.AddCircleFilled(dl, center, r, active ? COLOR_BUTTON_ACTIVE : (hovered ? COLOR_BUTTON_HOVER : COLOR_BUTTON))
    ig.AddCircle(dl, center, r - 0.5f0, COLOR_BUTTON_BORDER, 0, px(1.5))
    d = 0.22f0 * size
    ig.AddLine(dl, (center[1] - d, center[2] - d), (center[1] + d, center[2] + d), COLOR_WALL, px(2.5))
    ig.AddLine(dl, (center[1] - d, center[2] + d), (center[1] + d, center[2] - d), COLOR_WALL, px(2.5))
    return clicked
end

"""
    dropdown(id, options, selected, font, x, y, width) -> selected

Dropdown menu (ImGui combo box): light frame with a border, the selected option and a blue arrow.
"""
function dropdown(id::String, options::NTuple{4, String}, selected::Int, font::Ptr{lib.ImFont}, x, y, width)
    dl = ig.GetWindowDrawList() # of the menu (the open list is a separate popup window)
    ig.SetCursorScreenPos((x, y))
    ig.SetNextItemWidth(width)
    if ig.BeginCombo(id, "", lib.ImGuiComboFlags_NoArrowButton | lib.ImGuiComboFlags_HeightLargest)
        for i in eachindex(options)
            ig.Selectable(options[i], i == selected) && (selected = i)
        end
        ig.EndCombo()
    end
    ig.IsItemHovered() && ig.SetMouseCursor(lib.ImGuiMouseCursor_Hand)
    h = px(BUTTON_HEIGHT)
    draw_text(dl, font, CONTENT_FONTSIZE, (x + px(14), y + (h - px(CONTENT_FONTSIZE)) / 2), COLOR_TITLE, options[selected])
    ax, ay, a = x + width - px(22), y + h / 2, px(6)
    ig.AddTriangleFilled(dl, (ax - a, ay - a / 2), (ax + a, ay - a / 2), (ax, ay + a / 2 + 1), COLOR_ACCENT)
    return selected
end
