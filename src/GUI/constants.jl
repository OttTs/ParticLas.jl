#=
GUI constants (sizes in pixels)

The sizes of the widgets and the menu layout are in widgets.jl and menu.jl.
=#

"""RGBA color with `Float32` components."""
const Color = NTuple{4, Float32}
RGBf(r, g, b)::Color = (Float32(r), Float32(g), Float32(b), 1f0)
"""Color from a hex code, e.g. `rgb(0x0B69D8)`."""
rgb(hex::Integer)::Color = RGBf(((hex >> 16) & 0xff) / 255, ((hex >> 8) & 0xff) / 255, (hex & 0xff) / 255)

"""Frames per second. Each frame shows one simulation step, so this also sets the simulation speed."""
const FRAMERATE = 60

# Font sizes
const SECTION_FONTSIZE = 22 # section titles (bold)
const CONTENT_FONTSIZE = 18 # labels, dropdown menu, statistics overlay
const BUTTON_FONTSIZE = 17  # button labels (bold), shrunk if a label does not fit
const PLAY_FONTSIZE = 20
const FOOTER_FONTSIZE = 10  # shrunk to fit the menu width

# Dimensions
const SCENE_CORNER_RADIUS = 20 # display and menu
const MENU_WIDTH = 400
const BORDER_WIDTH = 20        # around the display and the menu
const MENU_PADDING = 14        # between the edge of the menu and its sections
const MIN_WALL_LENGTH = 5      # a drawn wall is split into segments of at least this length
# Limits of the aspect ratio (width / height) of the simulation domain, which follows the display
const ASPECT_RATIO_RANGE = (0.25, 4.0)

# Slider ranges, where the flow still changes visibly:
# - below 80 km, the shock is as thin as a cell (it looks the same as at 80 km); above 110 km, the flow
#   is almost free molecular (only a faint cloud in front of objects)
# - Mach number on a logarithmic scale: the shape of the shock changes most at low Mach numbers, up to
#   Mach ≈10; above, only the temperature rises. Mach 25 includes the re-entry from orbit (7.5 km/s)
const MIN_ALTITUDE = 80     # km
const MAX_ALTITUDE = 110
const MIN_MACH = 2
const MAX_MACH = 25
const SPEED_OF_SOUND = speed_of_sound(INFLOW_TEMPERATURE) # m/s
const MAX_VELOCITY = MAX_MACH * SPEED_OF_SOUND

# Colors
const BACKGROUND_COLOR = RGBf(0, 0, 0)         # around the display and the menu
const DISPLAY_BACKGROUND_COLOR = RGBf(1, 1, 1)
const WALL_COLOR = rgb(0x13335E)
# Menu: white sections with rounded corners on a light blue background, blue accents
const MENU_COLOR = rgb(0xF4F8FE)
const SECTION_COLOR = rgb(0xFFFFFF)
const SECTION_BORDER_COLOR = rgb(0xCFE0F5)
const TITLE_COLOR = rgb(0x0F1B2D)        # section titles, button labels
const TEXT_COLOR = rgb(0x2A3342)         # labels
const FOOTER_COLOR = rgb(0x6B7A90)
const ACCENT_COLOR = rgb(0x0B69D8)       # sliders, toggle, play button
const ACCENT_HOVER_COLOR = rgb(0x095ABC)
const ACCENT_ACTIVE_COLOR = rgb(0x074A9E)
const TRACK_COLOR = rgb(0xBCD5F0)        # slider track, toggle when off
const BUTTON_COLOR = rgb(0xDFEAF8)
const BUTTON_HOVER_COLOR = rgb(0xD0E0F5)
const BUTTON_ACTIVE_COLOR = rgb(0xBCD5F0)
const BUTTON_BORDER_COLOR = rgb(0xA9C6EA)
const DROPDOWN_COLOR = rgb(0xEEF4FC)

# Variables that can be plotted (entries of the "Display" menu)
const PLOT_VARIABLES = (:particles, :ρ, :u, :T)

# Example shapes in `examples/` (layout of the buttons in the menu)
const SHAPE_FILES = ["triangle.jl" "circle.jl"; "diamond.jl" "capsule.jl"]
