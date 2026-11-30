#=
Build the standalone app with `juliac --trim` (JuliaC.jl) and remove what it does not need.

    julia app/build.jl [output_dir]      # default: app/dist/ParticLas

1. juliac compiles `main.jl` (environment `app/`) to `<output_dir>/bin/ParticLas(.exe)` and
   bundles the Julia runtime and all artifacts of the environment.
2. Pruning: juliac bundles every library of the dependency tree, e.g. GLFW_jll's Linux-only
   dependencies (Glib, Cairo, Pango, …) and the networking libraries of Julia. The app reports
   which JLLs it loads (`--list-jlls`); the artifacts of all other JLLs are deleted.
3. Check: the app is started with the Julia depot hidden (as on a computer without Julia) and
   closes itself after a few seconds.
=#
using Pkg, TOML, Artifacts
import Base.BinaryPlatforms: HostPlatform

const APP_ENV = @__DIR__
const JULIAC_ENV = joinpath(APP_ENV, "juliac")
const EXE = Sys.iswindows() ? "ParticLas.exe" : "ParticLas"
# Libraries of the Julia runtime that the app does not use (prefix match)
const UNNEEDED_LIBRARIES = ["libcurl", "libssl", "libcrypto", "libgit2", "libssh2", "libnghttp2"]

output = abspath(get(ARGS, 1, joinpath(APP_ENV, "dist", "ParticLas")))
julia = joinpath(Sys.BINDIR, Base.julia_exename())

dirsize(dir) = sum((filesize(joinpath(r, f)) for (r, _, files) in walkdir(dir) for f in files); init=0)
mb(bytes) = round(bytes / 2^20; digits=1)

# Delete a directory. Windows: a virus scanner or the search indexer may still hold some of the
# freshly written files ("directory not empty"), so try again a few times.
function remove(dir)
    for attempt in 1:10
        try
            return rm(dir; recursive=true, force=true)
        catch e
            (e isa Base.IOError && attempt < 10) || rethrow()
            sleep(1)
        end
    end
end

# With the depot hidden, the app only finds the bundled artifacts (separator ";" on Windows, ":" else)
hidden_depot_env() = ("JULIA_DEPOT_PATH" => mktempdir() * (Sys.iswindows() ? ";" : ":"),)

# --- 1. Compile
println("Instantiating the environments …")
run(`$julia --startup-file=no --project=$JULIAC_ENV -e "using Pkg; Pkg.instantiate()"`)
run(`$julia --startup-file=no --project=$APP_ENV -e "using Pkg; Pkg.instantiate()"`)
rm(output; force=true, recursive=true)
println("Compiling with juliac --trim=safe …")
# Run in a temporary directory: juliac leaves intermediate files (e.g. ParticLas.dll.a) in the working directory
t = @elapsed run(Cmd(`$julia --startup-file=no --project=$JULIAC_ENV -m JuliaC
    --output-exe ParticLas --bundle $output --trim=safe --experimental --jl-option threads=auto
    --project $APP_ENV $(joinpath(APP_ENV, "main.jl"))`; dir=mktempdir()))
bundled = dirsize(output)
println("Compiled in $(round(Int, t)) s, bundle: $(mb(bundled)) MB")

# --- 2. Prune
bin = joinpath(output, "bin")
exe = joinpath(bin, EXE)
for file in readdir(bin)
    any(startswith(file, lib) for lib in UNNEEDED_LIBRARIES) && rm(joinpath(bin, file))
end
# Windows: libstdc++.dll is a copy of libstdc++-6.dll, which is the one that is loaded
Sys.iswindows() && isfile(joinpath(bin, "libstdc++-6.dll")) && rm(joinpath(bin, "libstdc++.dll"); force=true)

loaded = Set(split(readchomp(addenv(`$exe --list-jlls`, hidden_depot_env()...))))
Pkg.activate(APP_ENV; io=devnull)
manifest = TOML.parsefile(joinpath(APP_ENV, "Manifest.toml"))
keep = Set{String}()
for (name, entries) in manifest["deps"]
    name in loaded || continue
    path = Base.locate_package(Base.PkgId(Base.UUID(entries[1]["uuid"]), name))
    toml = joinpath(dirname(dirname(path)), "Artifacts.toml")
    isfile(toml) || continue
    for artifact in keys(TOML.parsefile(toml))
        meta = Artifacts.artifact_meta(artifact, toml; platform=HostPlatform())
        isnothing(meta) || push!(keep, meta["git-tree-sha1"])
    end
end
artifacts = joinpath(output, "share", "julia", "artifacts")
for hash in readdir(artifacts)
    hash in keep || remove(joinpath(artifacts, hash))
end
println("Loaded JLLs: ", join(sort(collect(loaded)), ", "))
println("Pruned: $(mb(bundled)) MB → $(mb(dirsize(output))) MB")

# --- 3. Check
println("Starting the app (windowed, closes after 3 s) …")
run(addenv(`$exe --windowed --stats --quit-after=3`, hidden_depot_env()...))

if Sys.iswindows()
    zip = output * ".zip"
    rm(zip; force=true)
    # Windows' own tar (bsdtar) writes zip files; a GNU tar earlier in the PATH (e.g. Git Bash) cannot
    tar = joinpath(get(ENV, "SystemRoot", raw"C:\Windows"), "System32", "tar.exe")
    run(`$tar -a -c -f $zip -C $(dirname(output)) $(basename(output))`)
    println("Zip: $zip ($(mb(filesize(zip))) MB)")
end
println("App: $exe ($(mb(dirsize(output))) MB)")
