#=
Entry point of the standalone app, compiled with `juliac --trim` (see app/build.jl)

Everything reachable from `main` must be type stable. Not trimmable and therefore avoided here and
in the GUI: `stdout` (untyped global → `Core.stdout`), `println` with many arguments of different
types, `showerror`/`CapturedException`, `Timer` callbacks, closures over reassigned variables (boxed).
=#

"""
    main(args) -> exit code

Entry point of the compiled app (see `app/main.jl`, `app/build.jl`):

    ParticLas [language] [--windowed[=<width>x<height>]] [--stats] [--vsync] [--benchmark] [--quit-after=<s>]

`--windowed` opens a 1600×900 window instead of fullscreen, `--windowed=1280x720` a window of that size.
`--benchmark` replays `BENCHMARK_SCENARIO` and writes the frame log `particlas_frames.csv`.
"""
function main(args::Vector{String})::Cint
    language = "english"
    fullscreen, show_stats, vsync, benchmark = true, false, false, false
    resolution = Config().resolution
    quit_after = 0.0
    for arg in args
        if arg == "--windowed"
            fullscreen = false
        elseif startswith(arg, "--windowed=")
            fullscreen = false
            r = parse_resolution(arg[length("--windowed=")+1:end])
            if isnothing(r)
                println(Core.stderr, "Invalid window size ", arg, ", expected e.g. --windowed=1280x720")
                return Cint(1)
            end
            resolution = r
        elseif arg == "--stats"
            show_stats = true
        elseif arg == "--vsync"
            vsync = true
        elseif arg == "--benchmark"
            benchmark = true
        elseif startswith(arg, "--quit-after=")
            quit_after = parse(Float64, arg[length("--quit-after=")+1:end])
        elseif arg == "--list-jlls"
            list_jlls()
            return Cint(0)
        elseif startswith(arg, "--")
            println(Core.stderr, "Unknown option ", arg)
            return Cint(1)
        else
            language = arg
        end
    end
    # Trimming: Polyester's worker tasks (ThreadingUtilities) run a callable struct that is only called
    # dynamically. This never executed call keeps its method in the app, otherwise the workers fail
    # and the simulation hangs in its first @batch loop.
    length(args) == typemax(Int) && Polyester.ThreadingUtilities.ThreadTask(Ptr{UInt}(C_NULL))()

    println(Core.stdout, "ParticLas: ", Threads.nthreads(:default), " simulation thread(s)")
    actions = benchmark ? copy(GUI.BENCHMARK_ACTIONS) : GUI.Action[]
    if quit_after > 0
        push!(actions, GUI.Action(quit_after, :quit, NaN))
        # Watchdog for automated runs (build check): never leave a hanging process behind.
        # (Captures a separate variable: capturing the reassigned `quit_after` would box it.)
        let timeout = quit_after + 30.0
            Threads.@spawn begin
                sleep(timeout)
                println(Core.stderr, "ParticLas did not quit in time, exiting")
                ccall(:exit, Cvoid, (Cint,), 3)
            end
        end
    end
    sort!(actions; by=a -> a.time)
    config = Config(; show_stats, fullscreen, resolution, vsync,
        log=benchmark ? "particlas_frames.csv" : nothing, seed=benchmark ? 1 : nothing)
    run_app(config, GUI.get_strings(language), actions)
    return Cint(0)
end

"""Parse a window size `"<width>x<height>"`, e.g. `"1280x720"`; `nothing` if invalid."""
function parse_resolution(s::AbstractString)::Union{Nothing, Tuple{Int, Int}}
    parts = split(s, 'x')
    length(parts) == 2 || return nothing
    width, height = tryparse(Int, parts[1]), tryparse(Int, parts[2])
    (isnothing(width) || isnothing(height) || width < 1 || height < 1) && return nothing
    return (width, height)
end

"""Print the loaded JLL packages (used by app/build.jl to keep only the needed libraries)."""
function list_jlls()
    for m in Base.loaded_modules_array()
        name = String(nameof(m))
        endswith(name, "_jll") && println(Core.stdout, name)
    end
    return nothing
end
