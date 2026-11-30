# Entry point of the standalone app, compiled with juliac (see build.jl)
using ParticLas

function (@main)(args::Vector{String})::Cint
    return ParticLas.main(args)
end
