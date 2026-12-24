Lecture 7 Diffusion
heat in a thin rod

today we ask how the temperature along a rod changes with time. we write u(x,t) for the temperature at the point x at time t, and we hold both ends at zero the whole time.

what we assume
the rod is thin
nothing leaks out of the sides
the material is the same everywhere

the equation
the change in time is proportional to the curvature in space. where the graph bends up the rod warms, and where it bends down the rod cools.

$$u_t = k u_{xx}$$

here k is a number that says how well the material conducts, copper has a large one and wood a small one.

how to solve it
1. guess that u is a product of a function of x and a function of t
2. put it into the equation and move everything with x to one side
3. both sides are the same constant, call it minus lambda
4. the ends are zero, so only some values of lambda are allowed

check this in python
import numpy as np
x = np.linspace(0, np.pi, 200)
u = np.sin(x) * np.exp(-0.5)

what to remember
sharp corners go first
the slowest wave stays longest
after a long time everything is flat

exam question from last year
a rod starts at one degree everywhere and its ends are put in ice. how long does it take until the middle is at half a degree? use only the first term of the series, and say why that is good enough.

see also The Fourier Series
