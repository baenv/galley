# The Heat Equation

Heat flows from warm places to cold ones, and the faster the steeper the difference is. For a thin rod with temperature $u(x, t)$ this says

$$\frac{\partial u}{\partial t} = k\, \frac{\partial^2 u}{\partial x^2},$$

where $k > 0$ measures how well the material conducts.

## Separating the variables

Try $u(x, t) = X(x)\,T(t)$. Dividing by $k X T$ leaves a function of $t$ alone on the left and of $x$ alone on the right, so both are equal to a constant $-\lambda$:

$$\frac{T'(t)}{k\,T(t)} = \frac{X''(x)}{X(x)} = -\lambda.$$

With both ends of a rod of length $\pi$ held at zero, only $\lambda = n^2$ is possible, and each $n$ gives one solution, $\sin(nx)\, e^{-n^2 k t}$.

## Putting them together

Any starting temperature $f$ can be written as a sum of these sines. That is the content of The Fourier Series, and it gives

$$u(x, t) = \sum_{n=1}^{\infty} b_n \sin(nx)\, e^{-n^2 k t}, \qquad b_n = \frac{2}{\pi} \int_0^{\pi} f(x) \sin(nx)\, dx.$$

The factor $e^{-n^2 k t}$ kills the quick wiggles first, which is why heat smooths everything out.

| $n$ | shape | time to halve, for $k = 1$ |
|:-:|:--|--:|
| 1 | one arch | 0.693 |
| 2 | two arches | 0.173 |
| 3 | three arches | 0.077 |
