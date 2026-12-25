// The engine of the app in the browser: Markdown goes in, set pages come out, and a canvas shows them as the app does.

const LEFT = 118.27, WIDE = 360, GAP = 64, ABOVE = 26, SYSTEM = 31, NONE = 0xffffffffn
const TONES = ['#e4e4e4', '#ff9aa8', '#ff4057', '#e4e4e4', '#b0b0b0', '#ff4057', '#d0d0d0', '#929292', '#ff9aa8']
const utf8 = new TextEncoder(), text = new TextDecoder()

export async function open(wasm, files) {
  const { instance } = await WebAssembly.instantiate(wasm, {})
  const e = instance.exports
  e.__wasm_call_ctors?.()

  /** Lends byte strings to a call as pairs of address and length. */
  const lend = (parts, use) => {
    const held = parts.map(p => {
      const b = typeof p == 'string' ? utf8.encode(p) : p, at = e.blood_alloc(b.length || 1, 16)
      new Uint8Array(e.memory.buffer).set(b, at >>> 0)
      return [at, b.length]
    })
    try { return use(...held.flat()) } finally { for (const [at, n] of held) e.blood_free(at, n || 1) }
  }
  const taker = (h, take) => count => {
    const n = Number(count)
    if (!n) return new Uint8Array(0)
    const at = e.blood_alloc(n, 16)
    take(h, at, n)
    const b = new Uint8Array(e.memory.buffer).slice(at >>> 0, (at >>> 0) + n)
    e.blood_free(at, n)
    return b
  }

  const h = e.galley_desk(), out = taker(h, e.galley_desk_take)
  for (const [what, b] of files) if (lend([b], (p, n) => e.galley_desk_load(h, BigInt(what), p, n)) != 1n) throw Error(`font ${what} was refused`)
  if (e.galley_desk_ready(h) != 1n) throw Error('a font is missing')

  const view = b => new DataView(b.buffer, b.byteOffset, b.byteLength)
  return {
    /** Tells the engine the titles of other notes, so that it finds them in a text. */
    know(notes) {
      const x = e.galley_index(), none = new Uint8Array(16)
      notes.forEach(([title, body], i) => lend([title, none, body], (...a) => e.galley_index_add(x, i + 1, ...a)))
      const n = Number(e.galley_index_finish(x)), dead = notes.length + 7 >> 3, all = e.blood_alloc(n + dead, 16)
      e.galley_index_made(x, all, n)
      new Uint8Array(e.memory.buffer).fill(0, (all >>> 0) + n, (all >>> 0) + n + dead)
      const table = new Uint8Array(BigUint64Array.of(0n, BigInt(n), BigInt(n), BigInt(dead)).buffer)
      lend([table], (p, k) => e.galley_index_learn(x, all, n + dead, p, k, 0n))
      e.galley_desk_know(h, e.galley_index_names(x))
      e.blood_free(all, n + dead)
    },
    show: (id, source, caret) => Number(lend([source], (p, n) => e.galley_desk_show(h, id, p, n, caret == null ? NONE : BigInt(caret)))),
    page: i => read(out(e.galley_desk_page(h, BigInt(i)))),
    caret(at) {
      const b = out(e.galley_desk_caret(h, BigInt(at)))
      if (b.length < 16) return null
      const v = view(b)
      return { page: v.getUint32(0, true), x: v.getFloat32(4, true), top: v.getFloat32(8, true), bottom: v.getFloat32(12, true) }
    },
    patches(from, to) {
      const v = view(out(e.galley_desk_patches(h, BigInt(from), BigInt(to)))), all = []
      for (let i = 0; i + 20 <= v.byteLength; i += 20) all.push([v.getUint32(i, true), ...[4, 8, 12, 16].map(k => v.getFloat32(i + k, true))])
      return all
    },
    hit: (page, x, y) => Number(e.galley_desk_hit(h, BigInt(page), x, y)),
    step: (at, down, x) => Number(e.galley_desk_step(h, BigInt(at), down ? 1n : 0n, x)),
    edge: (at, end) => Number(e.galley_desk_edge(h, BigInt(at), end ? 1n : 0n)),
    snap: at => Number(e.galley_desk_snap(h, BigInt(at))),
    facts: () => JSON.parse(text.decode(out(e.galley_desk_facts(h)))),
    latex: () => text.decode(out(e.galley_desk_latex(h))),
    /** What each line that is not empty reads as, and how sure that is in hundredths. */
    guess: s => text.decode(out(lend([s], (p, n) => e.galley_desk_guess(h, p, n)))).split('\n').filter(Boolean).map(l => { const [kind, sure] = l.split(' '); return { kind, sure: +sure } }),
    /** The text with marks, or null when a word would change. */
    shape: (s, plan) => text.decode(out(lend([s, plan], (...a) => e.galley_desk_shape(h, ...a)))) || null,
  }
}

/** A page from the engine's bytes: engine/sheet.blood. */
function read(b) {
  const v = new DataView(b.buffer, b.byteOffset, b.byteLength)
  let at = 0
  const u = () => { at += 4; return v.getUint32(at - 4, true) }, f = () => { at += 4; return v.getFloat32(at - 4, true) }, box = () => [f(), f(), f(), f()]
  const [runs, bars, zones] = [u(), u(), u(), u()], p = { top: f(), bottom: f(), runs: [], bars: [], zones: [] }
  for (let i = 0; i < runs; i++) {
    const head = u(), size = f(), y = f(), n = u()
    p.runs.push({ face: head & 255, tone: head >> 8 & 255, size, y, glyphs: Array.from({ length: n }, u), xs: Array.from({ length: n }, f) })
  }
  for (let i = 0; i < bars; i++) p.bars.push({ box: box(), tone: u() })
  for (let i = 0; i < zones; i++) p.zones.push({ box: box(), link: u() })
  return p
}

/** Marks for a whole text, as app/Form.swift gives them. */
export function format(desk, s) {
  const marked = /^\s*(#{1,6}\s|>|[-*+•]\s|\d{1,4}[.)]\s|\||\$\$|```|~~~|-{3,}|\[\^|\\\[|\\\]|!\[)|^\s{2,}/
  const lines = []
  let at = 0, state = 0
  for (const line of s.split('\n')) {
    const was = state, t = line.trim()
    if (/^(```|~~~)/.test(t)) state = 1 - Math.min(was, 1)
    else if (was == 2) state = /(\$\$|\\\])$/.test(t) ? 0 : 2
    else if (was == 0) state = t.startsWith('$$') && (t.length < 4 || !t.slice(2).includes('$$')) || t.startsWith('\\[') && !t.includes('\\]') ? 2 : 0
    if (t) lines.push({ from: at, to: at + line.length, free: !was && !state && !marked.test(line) })
    at += line.length + 1
  }
  const kinds = desk.guess(s).map(g => g.kind)
  if (kinds.length != lines.length) return s
  for (let end = lines.length; end > 0; end--) {
    if (!lines[end - 1].free) continue
    let i = end - 1
    while (i > 0 && lines[i - 1].free) i--
    const from = lines[i].from, to = lines[end - 1].to, plan = kinds.slice(i, end)
    let before = ''
    if (i > 0 && lines[i - 1].to + 1 == from) {
      const up = kinds[i - 1], k = plan[0], n = parseInt(s.slice(lines[i - 1].from))
      if (k == 'number' && up == 'number' && n) plan[0] = `number ${n + 1}`
      if (k != up && k != 'more' || k == 'paragraph') before = '\n'
    }
    const old = s.slice(from, to), now = desk.shape(old, plan.join('\n'))
    if (now && now != old) {
      const next = end < lines.length && to + 1 == lines[end].from && kinds[end] != kinds[end - 1] && kinds[end] != 'more'
      s = s.slice(0, from) + before + now + (next ? '\n' : '') + s.slice(to)
    }
    end = i + 1
  }
  return s
}

/** Pixels drawn for each one of the page. A browser may say 1 on a sharp screen, and letters drawn for 1 are blurred there. */
const dense = () => Math.max(2, devicePixelRatio)

/** The page typed on: a canvas that stays put in a box that scrolls. */
export class Paper {
  constructor(desk, glyphs, box) {
    Object.assign(this, { desk, glyphs, box, paths: new Map(), pages: [], tops: [], caret: null, patches: [] })
    this.canvas = box.querySelector('canvas')
    this.room = box.querySelector('i')
    box.addEventListener('scroll', () => this.draw(), { passive: true })
    new ResizeObserver(() => this.lay()).observe(box)
  }
  show(n) { this.pages = Array.from({ length: n }, (_, i) => this.desk.page(i)); this.lay() }
  lay() {
    const { clientWidth: w, clientHeight: h } = this.box, dots = dense(), across = Math.round(w * dots), tall = Math.round(h * dots)
    this.scale = Math.min(1.6, (w - 48) / WIDE)
    this.left = Math.round((w - WIDE * this.scale) / 2)
    let y = ABOVE
    this.tops = this.pages.map(p => { p.top = Math.min(p.top, 127.27); const at = y; y += Math.round((p.bottom - p.top) * this.scale) + GAP; return at })
    this.room.style.height = `${Math.max(0, y - GAP + 48 - h)}px`
    if (this.canvas.width != across || this.canvas.height != tall) { this.canvas.width = across; this.canvas.height = tall; this.canvas.style.width = `${w}px`; this.canvas.style.height = `${h}px` }
    this.draw()
  }
  place(page, x, y) { return [this.left + (x - LEFT) * this.scale, this.tops[page] + (y - this.pages[page].top) * this.scale] }
  /** The page a point of the box is on, and where on it. */
  onPage(x, y) {
    y += this.box.scrollTop
    let i = 0
    while (i + 1 < this.pages.length && y >= this.tops[i + 1] - GAP / 2) i++
    return [i, LEFT + (x - this.left) / this.scale, this.pages[i].top + (y - this.tops[i]) / this.scale]
  }
  link(x, y) {
    const [i, px, py] = this.onPage(x, y)
    return this.pages[i]?.zones.find(({ box: [a, b, w, h] }) => px >= a && px <= a + w && py >= b && py <= b + h)?.link
  }
  see(spot) {
    if (!this.pages[spot.page]) return
    const y = this.place(spot.page, 0, spot.top)[1], end = this.place(spot.page, 0, spot.bottom)[1], b = this.box
    if (y < b.scrollTop + 20) b.scrollTop = y - 20
    else if (end > b.scrollTop + b.clientHeight - 40) b.scrollTop = end - b.clientHeight + 40
  }
  path(face, g) {
    const key = face * 65536 + g
    let p = this.paths.get(key)
    if (p === undefined) { const d = this.glyphs[face]?.[g]; p = d ? new Path2D(d) : null; this.paths.set(key, p) }
    return p
  }
  draw() {
    const c = this.canvas.getContext('2d'), dots = dense(), k = this.scale, down = this.box.scrollTop, tall = this.box.clientHeight
    c.setTransform(dots, 0, 0, dots, 0, 0)
    c.clearRect(0, 0, this.box.clientWidth, tall)
    c.fillStyle = '#6b1220'
    for (const [page, x, y, w, h] of this.patches) if (this.pages[page]) { const [a, b] = this.place(page, x, y); c.fillRect(a, b - down, w * k, h * k) }
    this.pages.forEach((p, i) => {
      const ox = this.left - LEFT * k, oy = this.tops[i] - down - p.top * k, on = y => oy + y * k > -60 && oy + y * k < tall + 60
      if (i) {
        const y = this.tops[i] - down - GAP + 26, mid = this.left + WIDE * k / 2
        c.setTransform(dots, 0, 0, dots, 0, 0)
        c.fillStyle = '#2c2c2c'; c.fillRect(this.left, y, WIDE * k / 2 - 40, 1); c.fillRect(mid + 40, y, WIDE * k / 2 - 40, 1)
        c.fillStyle = '#929292'; c.font = '11px "galley text"'; c.textAlign = 'center'; c.fillText(`page ${i + 1}`, mid, y + 4)
      }
      for (const { box: [x, y, w, h], tone } of p.bars) if (on(y)) { c.setTransform(dots * k, 0, 0, dots * k, dots * ox, dots * oy); c.fillStyle = TONES[tone]; c.fillRect(x, y, w, h) }
      for (const r of p.runs) {
        if (!on(r.y)) continue
        c.fillStyle = TONES[r.tone]
        const s = r.size * k / 1000 * dots
        r.glyphs.forEach((g, j) => {
          const x = dots * (ox + r.xs[j] * k), y = dots * (oy + r.y * k)
          if (r.face == SYSTEM) { c.setTransform(dots * k, 0, 0, dots * k, x, y); c.textAlign = 'left'; c.font = `${r.size}px "Times New Roman",serif`; c.fillText(String.fromCodePoint(g), 0, 0); return }
          const path = this.path(r.face, g)
          if (path) { c.setTransform(s, 0, 0, -s, x, y); c.fill(path) }
        })
        // A title found in the text has a thin grey line below.
        if (r.tone == 3) { c.setTransform(dots * k, 0, 0, dots * k, dots * ox, dots * oy); c.fillStyle = TONES[7]; c.fillRect(r.xs[0], r.y + 2, r.xs.at(-1) - r.xs[0] + r.size * .45, .5) }
      }
    })
    c.setTransform(dots, 0, 0, dots, 0, 0)
    if (this.caret && this.pages[this.caret.page]) {
      const { page, x, top, bottom } = this.caret, [a, b] = this.place(page, x, top)
      c.fillStyle = '#ff4057'; c.fillRect(Math.round(a) - 1, Math.round(b - down), 2, Math.round((bottom - top) * k))
    }
  }
}
