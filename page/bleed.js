// The name at the top of the page bleeds. Stands alone: the pages without scenes use it too.
{
  const clamp = t => Math.max(0, Math.min(1, t)), ease = t => { const k = clamp(t); return k * k * (3 - 2 * k) }
  const mist = (x, y) => { const s = Math.sin(x * 127.1 + y * 311.7) * 43758.5453; return s - Math.floor(s) }
  /** Blood that gathers under the letters of the name, runs, thins out, lets go of a drop and draws back.
      `data-drips` says under which letters (x in em), `data-foot` where the letters end (y in em). */
  function bleed(name) {
    if (!name || matchMedia('(prefers-reduced-motion:reduce)').matches) return
    const c = document.createElement('canvas'), at = name.dataset.drips.split(' ').map(Number), foot = +name.dataset.foot, ROUND = 7.5, LET = 3.1
    c.setAttribute('aria-hidden', 'true'); c.style.cssText = `position:absolute;left:0;top:${foot - .03}em;pointer-events:none`
    name.append(c)
    let g, em, on = false
    const lay = () => { const now = parseFloat(getComputedStyle(name).fontSize); if (now == em) return; em = now; const dpr = Math.min(3, devicePixelRatio || 1), w = Math.ceil(name.offsetWidth), h = Math.ceil(em * .5); c.width = w * dpr; c.height = h * dpr; c.style.width = w + 'px'; c.style.height = h + 'px'; g = c.getContext('2d'); g.scale(dpr, dpr); g.fillStyle = getComputedStyle(name).getPropertyValue('--red') }
    /** A run of blood: a wide root on the letter, a thin neck and a round end. All in em. */
    const run = (x, long, root, neck, end) => {
      const mid = Math.max(0, long - end), left = [], right = []
      for (let i = 0; i <= 48; i++) {
        const y = long * i / 48, up = root * Math.max(0, 1 - y / (.05 + root * .5)) ** 2, ball = Math.sqrt(Math.max(0, end * end - (y - mid) ** 2)), pear = y < mid ? end * Math.max(0, 1 - (mid - y) / (end * 4.2)) ** 1.6 : 0, w = Math.cbrt(up ** 3 + (y < mid ? neck ** 3 : 0) + Math.max(ball, pear) ** 3)
        right.push([x + w, y]); left.unshift([x - w, y])
      }
      g.beginPath(); g.moveTo((x - root) * em, 0)
      for (const [a, b] of [...right, ...left]) g.lineTo(a * em, (b + .03) * em)
      g.fill()
    }
    const fall = (x, y, r, tail) => {
      const p = v => v * em, X = p(x), Y = p(y + .03), R = p(r), T = p(tail)
      g.beginPath(); g.moveTo(X, Y - T); g.bezierCurveTo(X + R * .15, Y - T * .55, X + R, Y - R * .75, X + R, Y); g.arc(X, Y, R, 0, Math.PI); g.bezierCurveTo(X - R, Y - R * .75, X - R * .15, Y - T * .55, X, Y - T); g.fill()
    }
    const draw = t => {
      g.clearRect(0, 0, c.width, c.height)
      at.forEach((x, i) => {
        const s = t - 1.2 - i * 2.4; if (s < 0) return
        const n = Math.floor(s / ROUND), a = s - n * ROUND, long = .17 + .1 * mist(n * 3.1, i * 5.3), r = .034 + .006 * mist(i * 2.7, n)
        g.globalAlpha = 1
        if (a < LET) {
          const swell = ease(a / 1.4), k = clamp((a - 1.1) / (LET - 1.1)), thin = clamp((a - LET + .35) / .35)
          run(x, .05 * swell + (long - .05) * k ** 2.4, .075 * swell, (.026 - .01 * k) * (1 - .7 * thin) * swell, r * (.55 + .45 * k) * swell)
          return
        }
        const q = a - LET, back = Math.exp(-q * 3.2) * (1 - ease((q - 1.3) / .7))
        if (q < 2) run(x, long * .7 * back, .075 * (1 - ease((q - 1.1) / .9)), .009, .013 * (1 - ease((q - 1.3) / .7)))
        const y = long - r + 3.4 * q * q
        if (y < .42) { g.globalAlpha = 1 - clamp((y - .26) / .16); fall(x, y, r * .95, r * (1.7 + Math.min(1.6, q * 7))) }
      })
    }
    new ResizeObserver(() => { em = 0; lay() }).observe(name)
    new IntersectionObserver(([e]) => { on = e.isIntersecting }).observe(name)
    let t = 0, last = 0
    const frame = ms => { requestAnimationFrame(frame); const d = Math.min(.05, (ms - last) / 1000); last = ms; if (on && g) { t += d; draw(t) } }
    requestAnimationFrame(frame)
}
  bleed(document.querySelector('[data-drips]'))
}
