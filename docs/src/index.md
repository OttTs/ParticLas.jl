# ParticLas

ParticLas is an interactive, real-time particle simulation of a rarefied gas flow: the atmosphere at
80–110 km altitude streaming at up to Mach 25 (7.7 km/s) around objects that you draw with the
mouse. It shows how a shock forms in front of a re-entry vehicle, how it changes with the altitude
and the Mach number, and how density, velocity and temperature change around it.

## Installation

ParticLas is not registered. Install it from GitHub in the Julia package manager:
```julia
pkg> add https://github.com/OttTs/ParticLas.jl
```

## Start

Start Julia with several threads: the simulation uses all default threads, the GUI runs on the
thread that calls `run_particlas`.
```sh
julia -t auto
```
```julia
using ParticLas
run_particlas()           # English
run_particlas("german")   # German
```
The window opens in fullscreen. Close it with the ✕ in the top right corner; `run_particlas`
returns when the window is closed.

## Options

Keyword arguments of `run_particlas`:

```julia
run_particlas(; weighting=1E15, show_stats=true)
```

| Keyword | Default | Description |
| :-- | :-- | :-- |
| `weighting` | `2.5e15` | Real molecules per simulation particle at the default altitude (85 km). Smaller → more particles (slower, less noise) |
| `max_particles` | `600_000` | Size of the particle buffer (upper limit of the number of particles) |
| `vsync` | `false` | Synchronize the frames with the display (60 Hz, 120 Hz, … displays; otherwise the frame rate deviates from 60 fps) |
| `fullscreen` | `true` | Fullscreen on the primary monitor, otherwise a window of size `resolution` |
| `resolution` | `(1600, 900)` | Window size if not `fullscreen`. Below ≈ 915 pixels height, the menu is scaled down to fit |
| `show_stats` | `false` | Show the statistics overlay at startup (toggle with F1) |
| `seed` | `nothing` | Seed for reproducible runs |
| `timings` | `false` | Measure the time per simulation section (`sim.timer`) |

The domain is 1 m high and as wide as the aspect ratio of the display area: the display shows it
undistorted, whatever the size of the screen or window (a wider display shows a longer domain).
The number of particles is about $\rho / (m\,w)$ times the domain area. The weighting factor $w$
changes with the altitude, such that the number of particles changes much less than the density (see
[Physics](@ref)). At the default weighting, the domain contains about 10 000 (110 km) to 145 000
(80 km) particles in the freestream on a 1920×1080 screen, plus the compressed gas in front of
objects. On a 6-core desktop CPU, ParticLas keeps 60 fps with about 800 000 particles (80 km with
`weighting=4.5E14`, `max_particles=2_000_000`).

## Standalone app

ParticLas can be compiled into a small standalone app (about 45 MB zipped, Julia ≥ 1.12 needed to build):
```sh
julia app/build.jl          # → app/dist/ParticLas/bin/ParticLas(.exe) and, on Windows, app/dist/ParticLas.zip
```
```sh
ParticLas [english|german] [--windowed[=<width>x<height>]] [--stats] [--vsync] [--benchmark] [--quit-after=<s>]
```
The number of simulation threads is set when building (all logical cores of the build machine).
