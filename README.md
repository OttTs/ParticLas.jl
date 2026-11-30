<p align="center">
  <img src="logos/particlas.png" alt="ParticLas" width="200">
</p>

# ParticLas

An interactive, real-time particle simulation of a rarefied gas flow: the atmosphere at 80–110 km
altitude streams at up to Mach 25 (7.7 km/s) around objects that you draw with the mouse. Watch a
shock form in front of a re-entry vehicle, see it dissolve high up where molecules hardly collide,
narrow at higher Mach numbers, and see how density, velocity and temperature change around it.

![ParticLas demo: a shock forming around a drawn object](docs/src/assets/demo.gif)

## Installation

ParticLas is not registered. Install it from GitHub in the Julia package manager:
```julia
pkg> add https://github.com/OttTs/ParticLas.jl
```

## Usage

Start Julia with several threads (the simulation uses all default threads):
```sh
julia -t auto
```
```julia
using ParticLas
run_particlas()           # or run_particlas("german")
```
The window opens in fullscreen; close it with the ✕ in the top right corner (`run_particlas`
returns when the window is closed).
Press F1 to show the frame rate, simulation steps per second and number of particles.

More particles (smaller weighting factor, i.e. fewer real molecules per simulation particle):
```julia
run_particlas(; weighting=1E15, max_particles=2_000_000)
```

All options and the physics are described in the
[documentation](https://OttTs.github.io/ParticLas.jl/).

## Standalone app

A small standalone app (about 45 MB zipped) is built with `juliac` (Julia ≥ 1.12):
```sh
julia app/build.jl        # → app/dist/ParticLas/bin/ParticLas(.exe)
```

## Development

```sh
julia --project -t 4 -e "using Pkg; Pkg.test()"    # tests
julia --project=docs -e "using Pkg; Pkg.instantiate()" # once
julia --project=docs docs/make.jl                   # documentation (docs/build)
```
Benchmarks (simulation, whole app with an autopilot) are in [`benchmark/`](benchmark/README.md).

The GUI is built with [Dear ImGui](https://github.com/ocornut/imgui) ([CImGui.jl](https://github.com/JuliaImGui/CImGui.jl))
and OpenGL. The font is [Inter](https://github.com/rsms/inter) ([SIL Open Font License](fonts/LICENSE-Inter.txt)).
