#=
Constants of the simulation (SI units unless stated otherwise)
=#

# Domain: 1 m high. Its width follows from the aspect ratio (width / height), which the GUI sets to
# that of its display area, so that the display shows the domain undistorted (see `Simulation`).
# Default: the display area on a 1920×1080 screen, (1920 - menu - 3 borders) × (1080 - 2 borders) pixels
const DOMAIN_HEIGHT = 1.0
const DEFAULT_ASPECT_RATIO = 1460 / 1040
const NUM_CELLS_Y = 80 # grid cells over the height; the width gets as many (almost) square ones as fit
# Walls split the grid cells they pass through, see cells.jl: each grid cell consists of
# CELL_SUBDIVISION² pixels, the pixels on the same side of the walls form a cell. Cells smaller than
# MIN_CELL_FRACTION of a grid cell are merged with a neighbor (too few particles otherwise).
const CELL_SUBDIVISION = 8
const MIN_CELL_FRACTION = 0.25

# Defaults (see `Config` for the runtime settings)
const DEFAULT_MAX_PARTICLES = 6 * 10^5
const DEFAULT_TIME_STEP = 2E-6 # at the default velocity (15 mm per step at 7.5 km/s), see `scaled_time_step`
# Fast path of `move_particles!`: a particle that moves less than this many cells per time step,
# with no walls within this many cells, cannot hit a wall. 2: at Mach 25, the freestream moves 1.2 cells.
const WALL_SEARCH_RADIUS = 2

# Precision of the stored particle positions and velocities. Float32 halves the memory traffic of
# all particle loops (the limiting factor); all calculations and per-cell sums use Float64.
const PARTICLE_FLOAT = Float32
# After a wall hit, particles are placed this far off the wall on their side. Otherwise rounding
# (≈1e-7 m for Float32 positions) could put them behind the wall → they would pass it.
const WALL_OFFSET = 1E-6
# Segments also intersect this far (relative to their length) beyond their ends, see `intersect`
const INTERSECTION_TOLERANCE = 1E-9

# Default flow conditions
const DEFAULT_ALTITUDE = 85                  # km
const DEFAULT_VELOCITY = 7500                # m/s: Mach 24, re-entry from orbit
const DEFAULT_ACCOMMODATION_COEFFICIENT = 0.0 # 0: specular, 1: diffuse wall reflection
# Freestream temperature: the atmosphere has 187–199 K at 80–100 km → speed of sound 309 m/s
const INFLOW_TEMPERATURE = 200               # K
# A cold wall: the gas stagnating in front of it has 470 K at Mach 2, 39 000 K at 7.5 km/s
const WALL_TEMPERATURE = 300                 # K

# The time step shrinks with the inflow velocity, such that the particles move ∝ velocity^SCREEN_SPEED_EXPONENT
# per time step (on the screen) instead of ∝ velocity: from Mach 2 to 25 4.5× instead of 12.5× faster
# (see `scaled_time_step`).
const SCREEN_SPEED_EXPONENT = 0.6

# Real molecules per simulation particle at the default altitude. At other altitudes, the weighting
# changes such that the number of particles is ∝ density^PARTICLE_NUMBER_EXPONENT (see `particle_weighting`):
# ≈145 000 at 80 km, 97 000 at 85 km, 10 000 at 110 km (freestream).
const WEIGHTING = 2.5E15
const PARTICLE_NUMBER_EXPONENT = 0.5

# Gas: air, variable hard sphere (VHS) model (Bird 1994: viscosity of air, 1.72e-5 Pa s at 273 K).
# With the mean molecular mass of air, the number density and the collision frequency follow the
# atmosphere. The molecules have no internal energy (monatomic gas, heat capacity ratio 5/3).
const MASS = 4.81E-26    # kg (28.96 g/mol)
const REF_TEMP = 273     # K
const REF_EXP = 0.77     # viscosity exponent ω: μ ∝ T^ω
const REF_DIA = 4.19E-10 # m

const BOLTZMANN_CONST = 1.380649E-23
