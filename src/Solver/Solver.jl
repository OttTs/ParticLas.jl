"""
    ParticLas.Solver

Particle simulation of a rarefied gas flow around objects, independent of the GUI.

The gas is represented by simulation particles (each standing for `weighting` real molecules) in a
2D domain divided into cells (a grid, split along the walls). Each time step:
1. new particles enter at the left, top and bottom boundaries (`insert_particles!`),
2. particles move and reflect at walls (`move_particles!`),
3. particles are sorted by cell, particles that left the domain are removed (`sort_particles!`),
4. collisions are modeled per cell with the BGK operator (`collide_particles!`).

Entry point: [`Simulation`](@ref) and [`step!`](@ref).
"""
module Solver

export Simulation, step!, seed_particles!, set_conditions!, add_walls!, delete_walls!, num_particles
export altitude_to_density, Point2

using GeometryBasics: Point2, Vec, Vec2, Vec3
using LinearAlgebra: norm, ⋅, ×
using Random
using SpecialFunctions: erf
using TimerOutputs: TimerOutput, @timeit, disable_timer!
using Polyester: @batch

include("constants.jl")
include("geometry.jl")      # Line and intersections
include("species.jl")       # gas properties
include("random.jl")        # sampling of velocities
include("threading.jl")     # work chunks, random number generators per chunk
include("particles.jl")     # particle storage
include("walls.jl")         # walls and their boundary condition
include("inflow.jl")        # inflow boundary condition, inserting particles
include("cells.jl")         # cells: the grid cells, split along the walls
include("mesh.jl")          # grid, walls per grid cell, sorting particles by cell
include("movement.jl")      # moving particles, wall collisions
include("collisions.jl")    # BGK collision operator
include("simulation.jl")    # Simulation, step!

end
