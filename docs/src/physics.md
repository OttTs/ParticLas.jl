# Physics

ParticLas simulates a rarefied gas flow, such as the atmosphere at 80–110 km altitude streaming
around a re-entry vehicle at up to Mach 25. In this range, the flow changes from a nearly continuous gas
with a thin shock (low altitudes) to free molecular flow, where molecules hardly collide (high
altitudes). Such flows cannot be described by the usual (Navier-Stokes) equations of fluid dynamics.
Instead, the Boltzmann equation is solved with simulation particles.

## Model

ParticLas solves the single-species BGK-Boltzmann equation
```math
    \frac{\partial f}{\partial t} + v\cdot\frac{\partial f}{\partial x} = \nu\,(f_M - f)
```
for the distribution function $f(x, v, t)$: the density of molecules at position $x$ with velocity
$v$ at time $t$. The right-hand side is the *BGK* collision operator: collisions relax $f$ towards
the local Maxwellian $f_M$, defined by the number density $n$, the bulk velocity $u$ and the
temperature $T$. The collision frequency $\nu = 1/\tau$ is the inverse of the *relaxation time*.

The distribution function is approximated by simulation particles with positions $x_p$ and velocities $v_p$:
```math
    f(x,v,t)\approx\sum_p{w\,\delta(x-x_p)\,\delta(v-v_p)}
```
The *weighting factor* $w$ is the number of real molecules represented by one simulation particle
($w = 2.5\cdot 10^{15}$ at the default altitude of 85 km; it changes with the altitude, see below).
The number of simulation particles is proportional to $1/w$.

The equation is solved with operator splitting: in each time step, the particles first move
(left-hand side), then collide (right-hand side).

## Movement step

### Inflow
New particles enter the domain at the left, top and bottom boundaries. Their number follows the flux
of a Maxwellian with the freestream density $\rho$, velocity $u_\infty$ (in $x$ direction) and
temperature $T_\infty$ through the boundary:
```math
    \dot n = \frac{n\, c_{mp}}{2\sqrt{\pi}}\left(e^{-s^2} + \sqrt{\pi}\, s\left(1 + \mathrm{erf}(s)\right)\right),
    \qquad s = \frac{u_n}{c_{mp}},\quad c_{mp} = \sqrt{\frac{2 k_B T_\infty}{m}},\quad n = \frac{\rho}{m\, w}
```
simulation particles per unit length and time. $u_n$ is the velocity component into the domain:
$u_\infty$ at the left boundary, $0$ at the top and bottom. Without the inflow at the top and bottom,
the gas there would thin out: particles leave the domain with their thermal motion, but none would
enter. The velocities are sampled from the corresponding flux distribution (Garcia & Wagner, 2006).
New particles start a random fraction of a time step behind the boundary, so that they do not enter
as a single line.

### Altitude: rarefaction
The altitude slider ($80$–$110\,\mathrm{km}$) sets the freestream density $\rho$ from the
U.S. Standard Atmosphere 1976, interpolated exponentially between the tabulated altitudes
($70$, $75$, $80$, $86$, $90$, $100$, $110$, $120\,\mathrm{km}$). The density drops by a factor
of ≈190 from 80 to 110 km.

The collision frequency is proportional to the density (see below), so the altitude decides how often
the molecules collide compared to how fast they pass an object. At 80 km, a thin shock forms close
to the object. Higher up, the shock gets thicker and moves away from the object. At 110 km, the
molecules hardly collide (almost free molecular flow): there is no shock, the molecules just bounce off
the walls. With diffuse walls, they form a cloud in front of the object. With specular walls, flat
walls reflect them as a beam, like a mirror reflects light: it can look like a shock, but it is only
as dense as the incoming flow and passes through it without interaction.

The slider covers the altitudes where the flow still changes visibly. Below 80 km, the shock would
be thinner than a cell: it looks the same as at 80 km (limitation 2). Above 110 km, there is only
a faint cloud of reflected molecules in front of objects.

With the mean molecular mass and the viscosity of air (see the species parameters in
[Collision step](@ref)), the collision frequency
$p/\mu$ in the freestream matches that of real air at the same altitude within 3% at 80–100 km.
At 110 km, it is 10% lower because the freestream is at 200 K (real atmosphere: 240 K).

With a constant weighting factor, the number of simulation particles would also change by a factor
of ≈190: the screen would be almost empty high up, and the simulation too slow low down. Therefore,
the weighting factor depends on the density, such that the number of simulation particles is only
$\propto \rho^{1/2}$ (factor ≈14: 145 000 particles at 80 km, 10 000 at 110 km in the freestream),
so the gas still looks thinner high up:
```math
    w = w_{ref} \left(\frac{\rho}{\rho_{ref}}\right)^{1/2}
```
with $w_{ref}$ and $\rho_{ref}$ at the default altitude of 85 km. The gas density
$\rho = w\, m\, N / V$ in a cell, and with it the collision frequency, still follows the real
density: at low altitudes, each simulation particle stands for more molecules.

### Velocity: Mach number
The velocity slider sets the *Mach number* $\mathrm{Ma} = u_\infty / a$: the inflow velocity
$u_\infty$ relative to the speed of sound $a = \sqrt{\gamma k_B T_\infty / m}$. The freestream has
$T_\infty = 200\,\mathrm{K}$ like the atmosphere at 80–100 km. The simulated molecules have no
internal energy ($\gamma = 5/3$ instead of 1.4 for real air), so $a = 309\,\mathrm{m/s}$
(real air: 283 m/s). The slider spans Mach 2–25 ($0.62$–$7.7\,\mathrm{km/s}$, shown below the
Mach number) on a logarithmic scale. The default is Mach 24 ($7.5\,\mathrm{km/s}$), the speed of a
re-entry from orbit.

The Mach number determines the shape of the shock: the higher it is, the narrower the shock angle at
a wedge and the closer a bow shock to a blunt object. Below a minimum Mach number, the shock detaches
from a wedge and becomes a bow shock. At a 15° wedge (85 km), the shock angle changes from 43° at
Mach 2 to 34° at Mach 3, 26° at Mach 5 and 21° at Mach 10. At the triangle example (27° wedge),
the shock is detached at Mach 2 and attaches at about Mach 3.
Above Mach ≈10, the shape hardly changes anymore (*hypersonic Mach number independence*): the shock
of a re-entry vehicle looks the same at Mach 10 and at Mach 25.

What still changes is the heating: the gas in front of an object heats up to the stagnation
temperature $T_0 = T_\infty + m u_\infty^2 / (5 k_B)$, from 470 K at Mach 2 to 42 000 K at
Mach 25 (real air would dissociate and ionize long before). The temperature display has a logarithmic
color scale (from $T_\infty/2$ to $T_0$ at Mach 25), so that both are visible.

### Time step
The GUI shows one time step per frame. With a fixed time step, the particles would move 12.5× faster
on the screen at Mach 25 than at Mach 2. Instead, the time step shrinks with the inflow velocity:
```math
    \Delta t = \Delta t_{ref} \left(\frac{u_{ref}}{u_\infty}\right)^{0.4}
```
with $\Delta t_{ref} = 2\,\mu\mathrm{s}$ at $u_{ref} = 7.5\,\mathrm{km/s}$, i.e. from
$5.4\,\mu\mathrm{s}$ at Mach 2 to $2.0\,\mu\mathrm{s}$ at Mach 25. The particles move
$u_\infty \Delta t \propto u_\infty^{0.6}$ per frame: from Mach 2 to 25 4.5× faster (3.4 to
15 mm per frame, i.e. up to 1.2 cells). Slow flows are slowed down less than fast ones. The steady flow does not depend on the time step (apart from
the time step error, see limitation 1): its shape only depends on the Mach number and on how often
the molecules collide.

### Particle movement
The particles move in a straight line:
```math
    x_p^{new} = x_p + \Delta t\, v_p
```
If a particle hits a wall on its way, it is reflected and moves on for the rest of the time step.
Particles leaving the domain (on any side) are deleted.

### Wall interaction
Particles hitting a wall are reflected either
- *specularly*: like a mirror, the velocity component normal to the wall changes its sign, or
- *diffusely*: with a new velocity sampled from the flux of a Maxwellian at the wall temperature
  $T_w = 300\,\mathrm{K}$ (the wall is at rest).

The *accommodation coefficient* $\alpha$ (slider from "specular" to "diffuse") is the probability of a
diffuse reflection: with $\alpha = 0.3$, a particle is reflected diffusely with 30% and
specularly with 70% probability.

## Collision step

The domain is divided into square grid cells, 80 over its height ($112\times 80$ on a 1920×1080
screen). Grid cells that a wall passes through are split, so that particles on different sides of a
wall are never in the same cell. In each cell, the macroscopic values are estimated from the $N$
particles in the cell:
```math
    u = \frac{1}{N}\sum_p v_p,\qquad
    \sigma^2 = \frac{1}{3(N-1)}\sum_p \lvert v_p - u\rvert^2,\qquad
    T = \frac{m\,\sigma^2}{k_B},\qquad
    \rho = \frac{w\, m\, N}{V}
```
with the cell volume $V$ (cell area × 1 m depth). The collision frequency is
$\nu = p / \mu(T)$ with the pressure $p = \rho k_B T / m$ and the viscosity of the variable hard
sphere (VHS) model, $\mu(T) = \mu_{ref}\,(T/T_{ref})^{\omega}$. The species parameters are listed
in the table below.

| Parameter | Symbol | Value |
| :-- | :-- | :-- |
| Molecular mass (mean of air) | $m$ | $4.81\cdot 10^{-26}\,\mathrm{kg}$ ($28.96\,\mathrm{g/mol}$) |
| Reference temperature | $T_{ref}$ | $273\,\mathrm{K}$ |
| Viscosity exponent | $\omega$ | $0.77$ |
| Reference diameter | $d_{ref}$ | $4.19\cdot 10^{-10}\,\mathrm{m}$ |
| Reference viscosity | $\mu_{ref} = \frac{15\sqrt{\pi m k_B T_{ref}}}{2\pi d_{ref}^2\,(5-2\omega)(7-2\omega)}$ | $1.72\cdot 10^{-5}\,\mathrm{Pa\,s}$ |
| Heat capacity ratio (no internal energy) | $\gamma$ | $5/3$ |

The VHS parameters of air are taken from Bird (1994).

Each particle relaxes with the probability
```math
    P = 1 - e^{-\nu\,\Delta t}
```
and then gets a new velocity sampled from the local Maxwellian (mean $u$, variance $\sigma^2$ per component).

Analytically, momentum and energy are conserved by the collision operator. With a finite number of
particles, sampling new velocities changes them slightly. Therefore, the velocities in each cell are
afterwards shifted and scaled so that $u$ and $\sigma^2$ are exactly the values before the collision step:
```math
    v_p \leftarrow u + \frac{\sigma}{\sigma'}\,(v_p - u')
```
where $u'$ and $\sigma'$ are the values after the relaxation.

## Limitations & simplifications

To run at 60 frames per second, ParticLas makes several simplifications:

1. **Time step**: the time step only depends on the inflow velocity (see above). In the dense shock
   region, a smaller time step would be needed to resolve the shock, especially at low altitudes and
   low Mach numbers (large time step). The large time step may increase the distance between the
   shock and the wall.
2. **Cell size and particle number**: the relatively large cells cannot capture all gradients,
   especially where the density is high. The large weighting factor leads to few simulation
   particles per cell, which adds statistical noise.
3. **2D**: the domain is a flat 2D plane. In reality, this corresponds to a body that is infinitely
   long in the third dimension.
4. **Collision operator**: the BGK operator has a fixed Prandtl number of 1 (a real monatomic gas
   has 2/3), so heat conduction is not modeled accurately.
5. **Cells at walls**: cells are split along the walls with a resolution of 1/8 of a cell. The
   volume of a split cell is therefore approximate, and small cells contain few particles, which
   adds statistical noise near walls. Gaps between walls smaller than 1/8 of a cell may count as closed.
6. **Single species**: air is simulated as a single gas with the mean molecular mass and the
   viscosity of air. The molecules have no internal energy (no rotation, vibration, dissociation or
   ionization): the heat capacity ratio is 5/3 instead of 1.4, which changes the speed of sound, the
   shock angles and the temperatures behind the shock.
7. **Time scale**: the time step depends on the velocity, so that slow and fast flows move at a
   similar speed on the screen. The speed on the screen is not proportional to the real velocity.
8. **Weighting factor**: it depends on the altitude, so that the number of particles changes less
   than the density. When the altitude changes, it changes for all particles at once, also for
   those already in the domain.
