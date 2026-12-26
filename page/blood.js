// The heart, the drops and the vessels of the pages about programs written in Blood, and the scenes they play in.
// The same file is in marrow, galley, bp and pixel forge. It began in the page of shunt. MIT licence.

// marrow's inks, noise and beat: view/ink.blood, view/fx.blood and view/flow.blood there.
const ACCENT = '#dc1f3a', CORAL = '#f54860', ROSE = '#ff9aa8', DEEP = '#a31429', SHINE = '#faf1ec', STAIN = '#3a0b13', FAINT = '#929292'
const clamp = t => Math.max(0, Math.min(1, t)), ease = t => { const k = clamp(t); return k * k * (3 - 2 * k) }
const speck = (a, b) => { const v = (a % 9973) * 7919 + (b % 9973) * 104729 + 31; return (v % 65521) * (v % 251 + 17) % 1009 / 1008 }
const mist = (x, y) => {
  const i = Math.floor(x), j = Math.floor(y), u = ease(x - i), v = ease(y - j)
  return (speck(i, j) * (1 - u) + speck(i + 1, j) * u) * (1 - v) + (speck(i, j + 1) * (1 - u) + speck(i + 1, j + 1) * u) * v
}
const BEAT = 66, JOURNEY = 132, BLOOM = 72
const thump = at => Math.max(Math.exp(-at / 8), at < 14 ? 0 : .6 * Math.exp(-(at - 14) / 9))
const dot = (c, x, y, half, ink) => { c.fillStyle = ink; c.fillRect(x - half, y - half, half * 2, half * 2) }
const dpr = Math.min(2, devicePixelRatio || 1)
const size = (c, w, h) => { c.width = Math.ceil(w * dpr); c.height = Math.ceil(h * dpr); c.style.width = w + 'px'; c.style.height = h + 'px'; const g = c.getContext('2d'); g.setTransform(dpr, 0, 0, dpr, 0, 0); return g }
const kept = new Map(), keep = (key, w, h, paint) => { if (!kept.has(key)) { const c = document.createElement('canvas'); paint(size(c, w, h)); kept.set(key, c) } return kept.get(key) }

const FLESH = [[-.38, -.34, .125, -.34, -.9, .1, -.06, .1, -.1, 1],[-.21, .55, .1, -.21, .8, .095, -.45, .1, -.22, 1],[-.14, -.36, .15, -.1, -.64, .165, .06, .2, .04, 0],[-.1, -.64, .165, .09, -.76, .16, .05, .2, .04, 0],[.09, -.76, .16, .29, -.65, .14, 0, .2, .02, 0],[.29, -.65, .14, .37, -.42, .12, -.16, .2, -.04, 0],[-.05, -.8, .075, -.15, -1.06, .068, .02, .2, 0, 1],[.05, -.86, .055, .04, -1.08, .052, -.06, .2, -.06, 1],[.14, -.84, .068, .19, -1.05, .062, 0, .2, 0, 1],[.2, -.44, .15, .6, -.54, .088, -.02, .18, 0, 1],[.4, -.34, .1, .6, -.37, .068, -.1, .12, -.08, 1],[-.38, -.2, .2, -.46, .03, .185, .08, .1, -.04, 0],[-.3, -.26, .12, -.22, -.24, .08, .24, .1, 0, 0],[.38, -.26, .13, .5, -.13, .09, .2, .1, -.02, 0],[.2, .16, .43, .33, .69, .29, .06, -.09, -.04, 0],[-.05, .18, .52, .27, .64, .33, 0, -.09, -.04, 0],[0, -.12, .23, .2, -.44, .155, .2, .2, .02, 0]]
const VENTRICLES = [14, 15], MUSCLE = [11, 14, 15, 16]
// Arteries: from, to, how thick. Then where wet muscle shines: middle, size, how bright.
const THREADS = [[.27, -.16, .25, .1, .024],[.25, .1, .22, .36, .024],[.22, .36, .26, .62, .02],[.26, .62, .32, .84, .015],[.25, .06, .42, .24, .016],[.42, .24, .5, .5, .014],[.22, .34, .36, .56, .015],[.36, .56, .44, .76, .013],[.25, .02, .02, .06, .016],[.02, .06, -.18, .2, .014],[.23, .24, .06, .42, .015],[.06, .42, 0, .64, .013],[-.42, .04, -.24, .08, .015],[-.24, .08, -.12, .22, .013],[-.44, .08, -.36, .38, .015],[-.36, .38, -.14, .62, .014],[-.14, .62, .06, .8, .013],[-.36, .38, -.2, .42, .012],[-.2, .42, -.1, .52, .012],[.02, .06, 0, .24, .012],[.42, .24, .38, .38, .012],[.27, .72, .14, .82, .012],[.5, .5, .52, .64, .012]]
const SHEEN = [[.38, .1, .1, .16, .42], [-.24, .2, .16, .12, .36], [.4, .44, .07, .16, .2], [-.02, .36, .12, .1, .16]]

const along = (x, y, a, b, c, d) => ((x - a) * (c - a) + (y - b) * (d - b)) / ((c - a) ** 2 + (d - b) ** 2)

// How much light falls on it at a place, or nothing beside it. `thin` is the least an artery can be and still show.
function flesh(x, y, knock, thin) {
  let top = -9, on = -1, n, tint, mouth
  FLESH.forEach(([a, b, r0, c, d, r1, z, pump, light, open], q) => {
    const t = clamp(along(x, y, a, b, c, d)), r = (r0 + (r1 - r0) * t) * (1 + pump * knock)
    const ex = x - a - t * (c - a), ey = y - b - t * (d - b), up = Math.sqrt(r * r - ex * ex - ey * ey)
    if (!(up > 0)) return
    const long = Math.hypot(c - a, d - b), past = ((x - c) * (c - a) + (y - d) * (d - b)) / long, side = ((y - d) * (c - a) - (x - c) * (d - b)) / long
    const hole = open ? ((past / .42) ** 2 + side ** 2) / (r * r) : 9
    if (open && hole >= 1 && past > 0 || z + up * .8 <= top) return
    top = z + up * .8; on = q; n = [ex / r, ey / r, up / r]; tint = light; mouth = hole
  })
  if (on < 0) return
  if (mouth < 1) return mouth < .5 ? .02 : .74
  const lam = Math.max(0, .72 * n[2] - .42 * n[0] - .55 * n[1]), gloss = lam ** 16, strand = Math.sin((y + x * .45 + .5 * x * x) * 62)
  let tone = .08 + .62 * lam + tint + .08 * knock + .34 * gloss - (n[2] < .36 ? .24 : 0)
  if (MUSCLE.includes(on)) tone += strand * (.03 + .13 * gloss)
  if (!VENTRICLES.includes(on)) return tone
  for (const [a, b, w, h, s] of SHEEN) tone += s * Math.exp(-(((x - a) / w) ** 2) - ((y - b) / h) ** 2) * (.55 + .75 * strand)
  const near = Math.min(...THREADS.map(([a, b, c, d, r]) => { const t = clamp(along(x, y, a, b, c, d)); return Math.hypot(x - a - t * (c - a), y - b - t * (d - b)) - Math.max(r, thin) }))
  return near < 0 ? Math.max(tone, .46) + .26 : near < .03 ? tone - .2 : tone
}

// The heart in dots of ink, `s` big, at one of 14 steps from rest to a knock.
const UP = 1.16, DOWN = 1, WIDE = .7
const organ = (s, knock) => { const flush = Math.floor(knock * 14); return keep('heart' + s + ' ' + flush, s * WIDE * 2, s * (UP + DOWN), c => {
  for (let row = 0; row < s * (UP + DOWN) / 2; row++) for (let i = 0, shift = row % 2 ? .75 : .25; i < s * WIDE; i++) {
    let tone = flesh((i + shift) * 2 / s - WIDE, (row + .5) * 2 / s - UP, flush / 14, 0)
    if (tone == null) continue
    tone += .1 * (mist(i * .28 + 20, row * .28 + 20) - .5)
    const x = (i + shift) * 2, y = row * 2 + 1
    dot(c, x, y, 1, STAIN)
    dot(c, x, y, .96 * Math.sqrt(Math.max(.12, Math.min(1, tone + .15))), tone > 1.02 ? SHINE : tone > .9 ? ROSE : tone > .68 ? CORAL : tone < .4 ? DEEP : ACCENT)
  }
}) }

// A drop, `dots` dots in radius. `hit` runs from 1 to 0 after a pulse gets there and throws off a ring.
const PITCH = 2.1, DROP = 27 * PITCH
const normal = (x, y) => {
  if (y > -.1) { const a = x / .72, b = (y - .26) / .72, d = a * a + b * b; return d < .97 && [a, b, Math.sqrt(1 - d)] }
  const t = (y + 1) / .9, a = x / (.6 * t * (.82 + .18 * t))
  return t > 0 && a * a < 1 && [a * .84, -.54, Math.sqrt(1 - a * a) * .84]
}
const drop = (dots, lit, hit) => { const step = Math.round(hit * 10); return keep('drop' + dots + lit + step, DROP, DROP, c => {
  hit = step / 10
  for (let row = 0; row < 27; row++) for (let col = 0; col < 27; col++) {
    const gx = (col - 13 + (row % 2 ? .5 : 0)), gy = row - 13, m = normal(gx / dots, gy / dots)
    let mark = 0, glint = 0
    if (m) {
      const l = clamp((-.56 * m[0] - .58 * m[1] + .59 * m[2] + .12) / 1.12), h = clamp(-.314 * m[0] - .325 * m[1] + .892 * m[2])
      glint = h ** 28; mark = lit ? clamp(.1 + .82 * l * (.3 + .7 * l) + glint * .45) : .3
    }
    const far = Math.hypot(gx, gy) - dots - 4 * (1 - hit), wave = hit > .02 ? hit * clamp(1 - far * far / 1.1) * .6 : 0
    const amount = Math.max(mark, wave), tone = mark + ((row * 37 + col * 17) % 13 / 13 - .5) * .09
    if (amount < .04) continue
    dot(c, DROP / 2 + gx * PITCH, DROP / 2 + gy * PITCH, PITCH * .47 * Math.sqrt(amount), wave > mark ? hit > .6 ? ROSE : ACCENT : !lit ? FAINT : glint > .62 ? SHINE : glint > .3 ? ROSE : tone > .66 ? CORAL : tone < .24 ? DEEP : ACCENT)
  }
}) }

// A vessel along `at(t)`: the dots of one screen that lie in it, each with how far along it is and how far off its middle.
const SCREEN = 2
const vessel = (at, thick, dry) => {
  const cells = new Map(), wide = dry ? 0 : thick * 1.6 + 1.4, ends = [at(0), at(1)]
  let far = 0, [px, py] = ends[0], next = 0
  for (let i = 0, steps = Math.ceil(Math.hypot(ends[1][0] - px, ends[1][1] - py) * 1.5) + 40; i <= steps; i++) {
    const [x, y] = at(i / steps); far += Math.hypot(x - px, y - py); px = x; py = y
    if (dry) { if (far >= next) { cells.set(i, { x, y, far, off: 0, tone: 0 }); next = far + SCREEN * 3 } continue }
    for (let row = Math.ceil((y - wide) / SCREEN); row * SCREEN <= y + wide; row++) {
      const shift = row & 1 ? SCREEN / 2 : 0
      for (let col = Math.ceil((x - wide - shift) / SCREEN); col * SCREEN + shift <= x + wide; col++) {
        const gx = col * SCREEN + shift, ex = gx - x, ey = row * SCREEN - y, off = Math.hypot(ex, ey), key = row * 8192 + col, was = cells.get(key)
        if (off > wide || was && was.off <= off) continue
        const d = off / thick
        cells.set(key, { x: gx, y: row * SCREEN, far, off, lean: (ey + ex * .5) / thick, tone: clamp(.16 + .74 * (1 - d * d) - .42 * (ey + ex * .5) / thick + .14 * (mist(gx / 17 + 3, ends[0][1] + 9) - .5)) })
      }
    }
  }
  return { cells: [...cells.values()], long: far, thick }
}


// ---- Scenes ----------------------------------------------------------------------------------------------------

const TAU = Math.PI * 2
const still = matchMedia('(prefers-reduced-motion:reduce)').matches
const mix = (a, b, k) => a + (b - a) * k
/** 1 at `at`, then dying away, and nothing before it. */
const fade = (t, at, d) => t >= at ? Math.exp((at - t) / d) : 0

// One canvas, as wide as its place. It rests off the screen, and its clock with it. Without motion it shows the moment `end`.
const all = []
function scene(id, high, lay, draw, end = 0) {
  const c = document.getElementById(id), s = { t: 0, on: false, W: 0, H: 0, paint() { if (s.g) { s.g.clearRect(0, 0, s.W, s.H); draw(s.g, s) } } }
  new ResizeObserver(() => {
    const W = c.parentElement.clientWidth; if (!W || W === s.W) return
    s.W = W; s.H = high(W); s.small = W < 700; s.g = size(c, W, s.H); lay(s)
    if (still) s.t = Math.max(s.t, end)
    s.paint()
  }).observe(c.parentElement)
  new IntersectionObserver(([at]) => { s.on = at.isIntersecting }, { rootMargin: '0px 0px -8% 0px' }).observe(c)
  all.push(s)
  return s
}
if (!still) {
  let last = 0
  const frame = ms => {
    requestAnimationFrame(frame)
    const d = Math.min(.05, (ms - last) / 1000); if (d < .015) return
    last = ms
    for (const s of all) if (s.on) { s.t += d; s.paint() }
  }
  requestAnimationFrame(frame)
}

const heart = (g, x, y, s, knock) => g.drawImage(organ(s, clamp(knock)), x - s * WIDE, y - s * UP, s * WIDE * 2, s * (UP + DOWN))
const bead = (g, x, y, dots, lit, hit, k = 1) => g.drawImage(drop(dots, lit, clamp(hit)), x - DROP / 2 * k, y - DROP / 2 * k, DROP * k, DROP * k)
const blood = (g, c, thick) => { if (!c.tone) dot(g, c.x, c.y, .6, '#4d3a3c'); else if (c.off < thick) dot(g, c.x, c.y, SCREEN * .47 * Math.sqrt(c.tone), c.tone > .9 ? CORAL : c.tone < .4 ? DEEP : ACCENT) }
/** A vessel from 0 to `to` along it, with pulses at `heads`. A whole one is painted once and kept. `back` turns the tails round. */
function tube(g, v, to, heads, back) {
  if (to >= 1) {
    if (!v.whole) {
      const xs = v.cells.map(c => c.x), ys = v.cells.map(c => c.y), x = Math.min(...xs) - 2, y = Math.min(...ys) - 2, w = Math.max(...xs) - x + 3, h = Math.max(...ys) - y + 3
      const c = document.createElement('canvas'), k = size(c, w, h)
      k.translate(-x, -y); for (const cell of v.cells) blood(k, cell, v.thick)
      v.whole = { c, x, y, w: c.width / dpr, h: c.height / dpr }
    }
    g.drawImage(v.whole.c, v.whole.x, v.whole.y, v.whole.w, v.whole.h)
  } else for (const c of v.cells) if (c.far <= to * v.long) blood(g, c, v.thick)
  for (const h of heads) for (const c of v.cells) {
    if (!c.tone || c.far > to * v.long) continue
    const away = (c.far - v.long * h) / SCREEN * (back ? -1 : 1); if (away > 7 || away < -25) continue
    const f = ease(away > 0 ? 1 - away / 7 : 1 + away / 25), half = v.thick * (1 + .6 * f) + 1.4 * f
    if (f < .04 || c.off >= half) continue
    const d = c.off / half, lean = c.lean * v.thick / half, tone = clamp(.3 + .7 * (1 - d * d) - .3 * lean), heat = f * (.45 + .55 * tone), glint = heat - .48 * (lean + .35) ** 2
    dot(g, c.x, c.y, SCREEN * .48 * Math.sqrt(tone), glint > .86 ? SHINE : heat > .66 ? ROSE : heat > .2 ? CORAL : ACCENT)
  }
}
const beat = t => thump(t * 60 % BEAT)
const line = (a, b) => t => [mix(a[0], b[0], t), mix(a[1], b[1], t)]
const bend = (a, b) => t => [mix(a[0], b[0], t), mix(a[1], b[1], ease(t))]
const curve = p => t => { const q = 1 - t, m = k => q * q * q * p[0][k] + 3 * q * q * t * p[1][k] + 3 * q * t * t * p[2][k] + t * t * t * p[3][k]; return [m(0), m(1)] }
/** Moving blood that fills a box from the left as far as `k`. */
function pool(g, x, y, w, h, k, t, P = 4) {
  const edge = x + w * k
  for (let r = 0; r < h / P; r++) for (let i = 0; i < w / P; i++) {
    const px = x + (i + (r % 2 ? .75 : .25)) * P, py = y + (r + .5) * P, wave = k < 1 ? 5 * Math.sin(py / 7 + t * 12) : 0
    if (px > edge + wave) break
    const v = (r + .5) / (h / P), near = k < 1 ? Math.exp(-(edge + wave - px) / 14) : 0
    const tone = clamp(.1 + .5 * (1 - (2 * v - .8) ** 2) + .3 * (mist(px / 22 - t * .9, py / 15) - .5) + .6 * near)
    dot(g, px, py, P * .47 * Math.sqrt(Math.max(.18, tone)), tone > .95 ? SHINE : tone > .82 ? ROSE : tone > .6 ? CORAL : tone < .35 ? DEEP : ACCENT)
  }
}
/** Words on a canvas. `font` is as in CSS, `side` is left, center or right. */
const write = (g, words, x, y, font, ink, side = 'left') => { g.font = font; g.textAlign = side; g.fillStyle = ink; g.fillText(words, x, y) }
/** The same on a torn red label, as .stamp on the page. Returns how wide it is. */
function stamp(g, words, x, y, font, side = 'left', ink = '#e8324c') {
  g.font = font; words = words.toUpperCase()
  const w = g.measureText(words).width + 14, l = side == 'center' ? x - w / 2 : side == 'right' ? x - w : x, h = parseFloat(font.match(/[\d.]+px/)) * 1.55
  g.fillStyle = ink; g.beginPath()
  for (let i = 0; i <= 12; i++) g.lineTo(l + w * i / 12, y - h * .73 + 3 * mist(i * 1.7, 3))
  for (let i = 12; i >= 0; i--) g.lineTo(l + w * i / 12, y + h * .27 - 3 * mist(i * 1.9, 8))
  g.fill(); write(g, words, l + 7, y, font, '#0a0a0a'); return w
}

// Copies the commands.
for (const b of document.querySelectorAll('[data-copy]')) b.onclick = async () => {
  try { await navigator.clipboard.writeText(document.getElementById(b.dataset.copy).textContent); b.textContent = 'copied' } catch { b.textContent = 'select it' }
  setTimeout(() => b.textContent = 'copy', 1500)
}

export { ACCENT, CORAL, ROSE, DEEP, SHINE, STAIN, FAINT, SCREEN, DROP, UP, DOWN, WIDE, BEAT, TAU, still, clamp, ease, mix, fade, mist, thump, dot, size, organ, drop, vessel, scene, heart, bead, tube, beat, line, bend, curve, pool, write, stamp }
