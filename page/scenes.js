// The moving pictures of the page: how a line is read, how near the words stand to LaTeX, what leaves, and how fast a key is.
import { ACCENT, CORAL, DEEP, TAU, still, clamp, ease, mix, fade, mist, dot, vessel, scene, heart, bead, tube, beat, line, bend, curve, pool, write, stamp } from './blood.js'
import './bleed.js'

const $ = id => document.getElementById(id)
const TEXT = px => `${px}px "galley text"`, BOLD = px => `${px}px "galley bold"`, TORN = px => `${px}px "galley mark"`
const LINE = '#4a4a4a', SOFT = '#a2a2a2', AMBER = '#f2a73b'
const fit = (g, words, font, room) => { g.font = font; if (g.measureText(words).width <= room) return words; while (words && g.measureText(words + '...').width > room) words = words.slice(0, -1); return words.trimEnd() + '...' }

// 1. Every line finds its kind. `rows` holds the words, the kind and how sure galley is, all from the engine.
export function read(rows) {
  const kinds = [...new Set(rows.map(r => r.kind))].map(name => ({ name, rows: rows.filter(r => r.kind == name) }))
  const EACH = .5, TRIP = .8, LOOP = rows.length * EACH + 5
  let only = null, since = -99, x0, step
  for (const k of kinds) {
    const b = k.el = document.createElement('button'); b.type = 'button'
    b.append(k.name, Object.assign(document.createElement('small'), { textContent: `${k.rows.length} ${k.rows.length > 1 ? 'lines' : 'line'}` }))
    b.onclick = () => { only = only == k ? null : k; since = s.t; for (const o of kinds) o.el.setAttribute('aria-pressed', String(o == only)); s.paint() }
    $('kinds').append(b)
  }
  const s = scene('read', W => W < 700 ? 420 : 520, ({ W, H, small, g }) => {
    step = H / rows.length; x0 = small ? W * .5 : W * .47
    const x1 = small ? W * .72 : W * .76
    kinds.forEach((k, i) => { k.x = x1; k.y = H * (i + .5) / kinds.length; k.el.style.cssText = `left:${x1 + (small ? 16 : 34)}px;top:${k.y - 24}px` })
    rows.forEach((r, i) => {
      const k = kinds.find(k => k.name == r.kind)
      r.y = step * (i + .5); r.says = fit(g, r.words, TEXT(small ? 12 : 16), x0 - (small ? 34 : 64))
      const path = bend([x0 + (small ? 2 : 8), r.y], [k.x - (small ? 10 : 18), k.y + (k.rows.indexOf(r) - (k.rows.length - 1) / 2) * 5])
      r.wet = vessel(path, (small ? 1 : 1.2) + (small ? 1.2 : 2.6) * ((r.sure - 50) / 50), false); r.dry = vessel(path, 1, true)
    })
  }, (g, { t, small }) => {
    const a = still ? LOOP - 1 : t % LOOP
    rows.forEach((r, i) => {
      const f = a - i * EACH, on = f > 0, k = clamp(f / TRIP), dim = only && only.name != r.kind
      g.globalAlpha = dim ? .18 : 1
      write(g, r.says, 0, r.y + 5, TEXT(small ? 12 : 16), on ? '#fff' : '#7d7d7d')
      if (on) write(g, `${r.sure}%`, x0 - 2, r.y + 5, TEXT(small ? 11 : 13), r.sure < 80 ? AMBER : SOFT, 'right')
      const again = only?.name == r.kind ? (t - since) % 1.4 / TRIP : 9
      if (on) tube(g, r.wet, 1 - (1 - k) ** 2, k < 1 ? [1 - (1 - k) ** 2] : again < 1 ? [again] : [])
      else tube(g, r.dry, 1, [])
      g.globalAlpha = 1
    })
    for (const k of kinds) {
      const times = k.rows.map(r => a - rows.indexOf(r) * EACH - TRIP), got = times.filter(f => f > 0).length
      g.globalAlpha = only && only != k ? .3 : 1
      bead(g, k.x, k.y, got ? Math.min(12, 8 + got) : 7, got > 0, Math.max(...times.map(f => fade(f, 0, .3))), small ? .8 : 1.35)
      g.globalAlpha = 1
    }
  }, LOOP - 1)
}

// 2. Four notes, a dot for every word. The ones that stand beside LaTeX's place are put last, so that they can be counted.
{
  const NOTES = [['rough lecture', 273, 273], ['welcome', 206, 210], ['fourier series', 239, 254], ['heat equation', 145, 158]], LOOP = 11
  let sheets
  // The sheets grow with the page, and so does the room for them and the two lines of text below.
  const plan = W => { const small = W < 700, across = small ? 2 : 4, gap = small ? 22 : 48, w = (W - gap * (across - 1)) / across, pitch = w / 19.5; return { small, across, gap, w, pitch, row: 20 * pitch + (small ? 84 : 78) } }
  scene('match', W => { const { across, row } = plan(W); return Math.ceil(row * 4 / across) }, ({ W }) => {
    const { across, gap, w, pitch, row } = plan(W)
    sheets = NOTES.map(([name, hit, n], q) => {
      const x = q % across * (w + gap), y = Math.floor(q / across) * row, dots = []
      for (let r = 0, i = 0; i < n; r++) {
        const last = 13 + Math.floor(5 * mist(r * 2.3, q * 7 + 2))
        for (let c = 0; c < last && i < n; c++, i++) dots.push([x + pitch * (c + 1.2), y + 14 + (r + 1) * pitch * .92, i < hit, r * .11 + mist(i * 3.7, q) * .9])
      }
      return { name, hit, n, x, y, w, h: 20 * pitch, r: pitch * .3, dots }
    })
  }, (g, { t, small }) => {
    const at = t % LOOP, out = still ? 1 : 1 - ease((at - LOOP + .6) / .6)
    for (const [q, p] of sheets.entries()) {
      const a = at - q * .35
      let landed = 0
      g.globalAlpha = 1; g.strokeStyle = '#2c2c2c'; g.strokeRect(p.x + .5, p.y + 8.5, p.w - 1, p.h)
      for (const [x, y, ok, when] of p.dots) {
        const f = (a - when) / .5, k = clamp(f)
        g.globalAlpha = 1; dot(g, x, y, p.r * .45, '#4a4a4a')
        if (f <= 0) continue
        if (k == 1 && ok) landed++
        const fall = (1 - k * k) * -70, bump = f > 1 ? Math.exp((1 - f) * 3) : 0
        g.globalAlpha = out * clamp(f * 3)
        dot(g, x + (ok ? 0 : p.r * 1.5 * k), y + fall + (ok ? 0 : p.r * k), p.r * (1 + .5 * bump), ok ? bump > .5 ? CORAL : (x * 7 + y * 3) % 5 < 1 ? DEEP : ACCENT : AMBER)
      }
      g.globalAlpha = 1
      write(g, p.name, p.x, p.y + p.h + (small ? 34 : 42), TEXT(small ? 13 : 15), '#fff')
      write(g, `${landed} of ${p.n}`, p.x, p.y + p.h + (small ? 54 : 66), TEXT(small ? 13 : 15), SOFT)
    }
  }, LOOP - 3)
}

// 3. The notes stay. Copies of the ticked ones go to Claude, when you ask, and an answer comes back.
{
  const OPEN = .5, OUT = 1.9, BACK = 3.4, SHUT = 4.6
  const notes = ['Lecture 6', 'Heat', 'Passwords', 'Diary', 'Fourier'].map((name, i) => ({ name, on: i < 2, sent: false }))
  let gate, far, way, dry, box, asked = -99, wait = 1.5
  for (const n of notes) {
    const b = n.el = document.createElement('button'); b.type = 'button'
    b.append(n.name); b.onclick = () => { n.on = !n.on; wait = s.t + 12; show(); s.paint() }
    $('ticks').append(b)
  }
  const show = () => { for (const n of notes) n.el.setAttribute('aria-pressed', String(n.on)); $('send').disabled = !notes.some(n => n.on) }
  const s = scene('leave', W => W < 700 ? 470 : 380, ({ W, small }) => {
    box = small ? { w: W - 1, h: 300 } : { w: W * .58, h: 350 }
    gate = small ? [W / 2, 324] : [box.w, 199]; far = small ? [W / 2, 420] : [W * .88, 199]
    notes.forEach((n, i) => {
      n.x = small ? 44 : 60; n.y = small ? 78 + i * 50 : 90 + i * 59
      n.el.style.cssText = `left:${n.x + (small ? 24 : 36)}px;top:${n.y - 22}px`
      const from = [small ? 206 : 230, n.y]
      const path = small ? curve([from, [W * .92, n.y], [gate[0], gate[1] - 130], [gate[0], gate[1] - 6]]) : bend(from, [gate[0] - 6, gate[1]])
      n.v = vessel(path, small ? 1.8 : 2.6, false); n.d = vessel(path, 1, true)
    })
    way = vessel(line(gate, far), small ? 3 : 4.4, false); dry = vessel(line(gate, far), 1, true)
  }, (g, { t, small }) => {
    if (!still && t - asked > 7 && t > wait && notes.some(n => n.on)) go()
    const a = t - asked, open = ease(a / OPEN) * (1 - ease((a - SHUT) / .4)), first = clamp((a - OPEN) / .7), then = clamp((a - OPEN - .7) / (OUT - OPEN - .7)), home = clamp((a - BACK) / (SHUT - BACK))
    g.strokeStyle = LINE; g.setLineDash([4, 5]); g.strokeRect(.5, 24.5, box.w, box.h); g.setLineDash([])
    write(g, 'your Mac', 14, 52, TEXT(15), SOFT)
    for (const n of notes) {
      const busy = n.sent && a < SHUT
      if (busy && first > 0 && a < BACK) tube(g, n.v, first, first < 1 ? [first] : [t * .9 % 1]); else if (n.on) tube(g, n.d, 1, [])
      bead(g, n.x, n.y, 10, n.on, busy ? fade(a, OPEN, .3) : 0, small ? 1 : 1.35)
    }
    tube(g, dry, 1, [])
    if (a < SHUT && then > 0) tube(g, way, home ? 1 - home : then, home ? [1 - home] : then < 1 ? [then] : [t * .9 % 1], home > 0)
    const [x, y] = gate, gap = 4 + 16 * open; g.fillStyle = open > .5 ? '#fff' : '#b9b9b9'
    for (const q of [-1, 1]) small ? g.fillRect(q < 0 ? x - gap - 34 : x + gap, y - 3, 34, 7) : g.fillRect(x - 3, q < 0 ? y - gap - 46 : y + gap, 7, 46)
    if (gap < 6) g.fillRect(x - 6, y - 6, 12, 12)
    const there = a > OUT && a < SHUT
    bead(g, ...far, 10, there, there ? fade((a - OUT) % .9, 0, .25) : 0, small ? 1.1 : 1.6)
    write(g, 'Claude', far[0] + (small ? 30 : 0), far[1] + (small ? 5 : 62), TEXT(15), there ? '#fff' : '#7d7d7d', small ? 'left' : 'center')
  }, 2.6)
  function go() { asked = s.t; for (const n of notes) n.sent = n.on }
  $('send').onclick = () => { wait = 0; go(); if (still) { asked = s.t - 2.6; s.paint() } }
  if (still) { go(); asked = 0 }
  show()
}

// 4. One frame of a 60 Hz screen, slowed down 250 times. Each bar fills until the page is set.
{
  const RUNS = [['31 pages', 1.1], ['134 pages', 4.4], ['434 pages', 15]], FRAME = 16, SLOW = 4
  const s = scene('key', W => W < 700 ? 300 : 300, () => {}, (g, { W, t, small }) => {
    if (!still && t > SLOW + 4) s.t = t = 0
    const ms = Math.min(FRAME, t / SLOW * FRAME), left = small ? 0 : 130, w = W - left
    RUNS.forEach(([name, takes], i) => {
      const y = 16 + i * 88, h = small ? 40 : 56, k = Math.min(ms, takes) / FRAME, done = ms >= takes
      write(g, name, 0, small ? y - 2 : y + h / 2 + 5, TEXT(small ? 13 : 16), done ? '#fff' : SOFT)
      const top = small ? y + 6 : y
      g.strokeStyle = '#2c2c2c'; g.strokeRect(left + .5, top + .5, w - 1, h - 1)
      if (k > 0) pool(g, left + 3, top + 3, w - 6, h - 6, k, t)
      if (done) { const x = left + w * k, words = `${takes} ms`; k > .8 ? stamp(g, words, x - 14, top + h / 2 + 6, BOLD(small ? 14 : 18), 'right') : stamp(g, words, x + 14, top + h / 2 + 6, BOLD(small ? 14 : 18)) }
    })
    const x = left + w * ms / FRAME
    g.fillStyle = '#fff'; g.fillRect(Math.min(W - 2, x - 1), 8, 2, 250)
    write(g, ms < FRAME ? `${ms.toFixed(1)} ms` : 'one frame: 16 ms', Math.min(W, Math.max(left + 50, x)), 284, TEXT(small ? 13 : 15), '#fff', ms < FRAME && x < W - 40 ? 'center' : 'right')
  }, SLOW + 1)
  $('hit').onclick = () => { if (!still) s.t = 0 }
}
