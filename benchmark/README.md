# Benchmarks

**Target:** as many particles as possible at **60 fps** with **≥1 simulation step per frame**.

All scripts use this environment (ParticLas is taken from the repository via `[sources]`):

```sh
julia --project=benchmark -e "using Pkg; Pkg.instantiate()"   # once
```

| Script | Measures | Run |
|---|---|---|
| `kernels.jl` | Time and allocations of each simulation function, vs. particle count, with/without walls | `julia --project=benchmark benchmark/kernels.jl [label]` |
| `sim.jl` | Full `step!` without GUI: ms/step, steps/s, ns/particle | `julia --project=benchmark -t 4 benchmark/sim.jl [label]` |
| | … for 1, 2, 4, 8 threads | `julia --project=benchmark benchmark/sim.jl --threads [label]` |
| `app.jl` | Whole app with the autopilot (`BENCHMARK_SCENARIO`, ~16 s, fullscreen) | `julia --project=benchmark -t 2 benchmark/app.jl [label]` |
| | … lowering the weighting factor until the target is missed | `julia --project=benchmark -t 2 benchmark/app.jl --sweep [label]` |

Results are printed and written to `results/<script>_<label>.csv` (`label` defaults to a timestamp; `results/` is not
tracked by git). To measure a change, run the benchmark with the label `baseline` before it, then compare with

```sh
julia benchmark/compare.jl sim baseline <label>       # or: kernels baseline <label>
```

## Notes

- **Particle count** is set by the physics: N ≈ density / weighting (the weighting changes with the altitude,
  see `particle_weighting`). In the app, `max_particles` is only the buffer size. `app.jl --sweep` therefore
  varies `weighting` (`Config(weighting=...)`, the weighting at the default altitude).
- **Simulation without GUI**:
  ```julia
  using ParticLas
  sim = Simulation(Config(max_particles=10^6, timings=true))
  seed_particles!(sim, 500_000)       # or seed_particles!(sim) for the freestream density
  for _ in 1:100; step!(sim); end
  sim.timer                           # time per section
  ```
- **Autopilot / frame log** in the GUI:
  ```julia
  run_particlas(; scenario=BENCHMARK_SCENARIO, log="frames.csv", seed=1, show_stats=true)
  summarize_frame_log("frames.csv")
  ```
  Scenario actions are listed in `src/GUI/autopilot.jl`. Press F1 in the app for the fps / steps/s / particles overlay.
  With a frame log, the GUI also prints its own CPU time and allocations per frame (without waiting for the simulation).
- The GUI and the simulation exchange data every frame (`swap!`), so the frame rate can never be higher than the
  simulation steps per second. `swap_wait_ms` in the frame log shows how long the GUI waited for the simulation.

## Profiling tools

- **Flame graph** of the simulation (add `PProf` to this environment):
  ```julia
  using Profile, PProf
  @profile for _ in 1:200; step!(sim); end
  pprof()
  ```
- **Allocations**: `@allocated step!(sim)`, or `Profile.Allocs.@profile` + `PProf.Allocs.pprof()`.
- **Thread timeline / GC pauses**: [Tracy.jl](https://github.com/topolarity/Tracy.jl) (`@tracepoint "name" expr`),
  viewed with the Tracy profiler app.
- **Stable thread-scaling numbers**: [ThreadPinning.jl](https://github.com/carstenbauer/ThreadPinning.jl)
  (`pinthreads(:cores)`); pinning is only supported on Linux.
