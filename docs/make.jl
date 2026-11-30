# Build the documentation: julia --project=docs docs/make.jl
using Documenter
using ParticLas

# Logo in the sidebar (copied, so that it is not stored twice in the repository)
mkpath(joinpath(@__DIR__, "src", "assets"))
cp(joinpath(pkgdir(ParticLas), "logos", "particlas_no_text.png"),
    joinpath(@__DIR__, "src", "assets", "logo.png"); force=true)

makedocs(
    sitename = "ParticLas",
    modules = [ParticLas],
    format = Documenter.HTML(prettyurls = get(ENV, "CI", nothing) == "true"),
    pages = [
        "Home" => "index.md",
        "Physics" => "physics.md",
    ],
    checkdocs = :none, # no API page: the docstrings are not part of the documentation
)

deploydocs(
    repo = "github.com/OttTs/ParticLas.jl.git",
    devbranch = "main",
    # Releases only (no dev version); the site root opens the newest release, /stable/ is an alias for it
    versions = ["v#.#.#", "stable" => "v^"],
)
