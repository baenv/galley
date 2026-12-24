# The Fourier Series

A periodic function can be written as a sum of sines and cosines. This looks like a trick at first, but it is a change of basis: the functions $e^{inx}$ are orthogonal, so each coefficient comes from an *inner product*, exactly as in $\mathbb{R}^n$.

## Definition

Let $f : \mathbb{R} \to \mathbb{C}$ be integrable on $[-\pi, \pi]$ with period $2\pi$. Its **Fourier coefficients** are

$$\hat{f}(n) = \frac{1}{2\pi} \int_{-\pi}^{\pi} f(x)\, e^{-inx}\, dx, \qquad n \in \mathbb{Z},$$

and its Fourier series is the formal sum $\sum_{n=-\infty}^{\infty} \hat{f}(n) e^{inx}$. Whether this sum converges, and to what, is the whole subject.[^1]

[^1]: Dirichlet gave the first proof for piecewise monotone functions in 1829.

### Three facts to remember

1. The coefficients are linear in $f$.
2. If $f$ is $k$ times differentiable, then $\hat{f}(n) = O(n^{-k})$. Smooth functions have coefficients that die quickly, and rough functions have coefficients that linger.
3. Parseval's identity holds:

   $$\frac{1}{2\pi}\int_{-\pi}^{\pi} |f(x)|^2 dx = \sum_{n} |\hat{f}(n)|^2.$$

## Worked example

Take the square wave, equal to $1$ on $(0, \pi)$ and $-1$ on $(-\pi, 0)$. The function is odd, so only sines survive:

$$f(x) \sim \frac{4}{\pi} \left( \sin x + \frac{\sin 3x}{3} + \frac{\sin 5x}{5} + \cdots \right).$$

- Near the jump the partial sums overshoot by about 9%.
- The overshoot does not shrink as more terms are added; it only moves closer to the jump.
- This is the *Gibbs phenomenon*.

> The series knows about the jump, and it never forgives it.

| Terms | Largest error | Overshoot |
|------:|:-------------:|:----------|
| 5     | 0.41          | 17.9%     |
| 50    | 0.19          | 17.9%     |

```python
def partial(x, terms):
    return 4 / pi * sum(sin(k * x) / k for k in range(1, 2 * terms, 2))
```

---

See also [the lecture notes](https://example.org/fourier) and the "office" hours -- they are on Tuesday, 10--12.
