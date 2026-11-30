using ParticLas
using Test
using Statistics: mean, var
using Random
using LinearAlgebra: norm

# Internals of the submodules
const S = ParticLas.Solver
const G = ParticLas.GUI

@testset "ParticLas.jl" begin
    include("test_particles.jl")
    include("test_geometry.jl")
    include("test_statistics.jl")
    include("test_mesh.jl")
    include("test_cells.jl")
    include("test_inflow.jl")
    include("test_movement.jl")
    include("test_collision.jl")
    include("test_simulation.jl")
    include("test_resources.jl")
end
