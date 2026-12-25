import { open, format, Paper } from './desk.js'

const $ = id => document.getElementById(id)
const pack = JSON.parse($('pack').textContent)
const inflate = async s => new Uint8Array(await new Response(new Blob([Uint8Array.from(atob(s), c => c.charCodeAt(0))]).stream().pipeThrough(new DecompressionStream('gzip'))).arrayBuffer())
const utf8 = new TextEncoder(), text = new TextDecoder()

const KEPT = 'formatted. every word is as it was typed.'
const PLACES = [
  { name: 'rough lecture', id: 4, note: 'lecture', says: 'typed in a hurry, without a mark but one formula.', do: 'drag the red line. press format. or click the page and type.', format: true },
  { name: 'formulas', id: 2, note: 'heat', says: 'a formula stands between dollar signs, and is set when the caret leaves it.', do: 'click into one to see its source.' },
  { name: 'lists, tables, code', id: 3, note: 'fourier', says: 'plain Markdown. a page ends where paper ends.', do: 'click a red or underlined title to go there.' },
  { name: 'your own', id: 5, note: '', says: 'an empty page.', do: 'type a few plain lines, then press format.' },
]

try { await start() } catch (e) { $('verdict').textContent = `this browser could not run the engine: ${e.message}`; throw e }

async function start() {
  await Promise.allSettled(['text', 'bold', 'cond', 'mark', 'drop'].map(f => document.fonts.load(`16px "galley ${f}"`)))
  const [wasm, glyphs, ...files] = await Promise.all([pack.wasm, pack.glyphs, ...pack.files.map(f => f[1])].map(inflate))
  const desk = await open(wasm, pack.files.map(([what], i) => [what, files[i]]))
  const { notes } = pack
  // In the order of their ids, from 1.
  const titles = ['Welcome to Galley', 'The Heat Equation', 'The Fourier Series']
  desk.know([[titles[0], notes.welcome], [titles[1], notes.heat], [titles[2], notes.fourier]])

  const keys = $('keys'), line = $('time'), paper = new Paper(desk, JSON.parse(text.decode(glyphs)), $('paper'))
  const calm = matchMedia('(prefers-reduced-motion:reduce)').matches
  let place, whole = '', back = [], playing = 0, spent = [], source = '', awake = false

  const byte = i => utf8.encode(source.slice(0, i)).length
  const unit = b => text.decode(utf8.encode(source).subarray(0, b)).length

  /** Sets the note and shows it. A caret shows the marks of the block it is in. */
  function set(now, caret) {
    source = now
    const at = caret == null ? null : byte(caret), t = performance.now(), n = desk.show(place.id, now, at)
    spent.push(performance.now() - t)
    if (spent.length > 40) spent.shift()
    paper.caret = at == null ? null : desk.caret(at)
    paper.patches = []
    if (awake && keys.selectionStart != keys.selectionEnd) paper.patches = desk.patches(byte(keys.selectionStart), byte(keys.selectionEnd))
    paper.show(n)
    if (paper.caret) paper.see(paper.caret)
    tell()
  }
  function tell() {
    const f = desk.facts(), ms = spent.toSorted((a, b) => a - b)[spent.length >> 1]
    $('when').textContent = `${f.words} words, ${f.pages} ${f.pages == 1 ? 'page' : 'pages'}, set in ${ms < .95 ? 'under 1' : ms.toFixed(1)} ms`
    if (!$('tex').hidden) $('tex').textContent = desk.latex()
  }
  const say = s => { $('verdict').textContent = s }

  // The red line types the note. Its last step gives it the marks.
  function to(k) {
    line.value = k
    const done = k >= 1000, cut = Math.round(whole.length * Math.min(1, k / 960))
    let s = [...whole.slice(0, cut)].join('')
    back = []
    if (done && place.format) { back = [whole]; s = format(desk, whole) }
    keys.value = s
    set(s, done ? null : s.length)
    if (done && !place.format) $('paper').scrollTop = 0
    if (done && place.format) { $('paper').scrollTop = 0; say(KEPT) } else say(done ? 'done.' : '')
    $('undo').disabled = !back.length
  }
  function stop() { cancelAnimationFrame(playing); playing = 0 }
  function play() {
    stop()
    if (!whole) return
    if (calm) { to(1000); return }
    let from
    const run = Math.min(9000, 2500 + whole.length * 5), step = now => {
      from ??= now
      const k = (now - from) / run * 960
      if (k < 960) { to(k); playing = requestAnimationFrame(step) }
      // A pause, as in the app, and then the marks come.
      else if (now - from < run + 900) { if (line.value < 960) to(960); playing = requestAnimationFrame(step) }
      else { playing = 0; to(1000) }
    }
    playing = requestAnimationFrame(step)
  }

  function go(p, still) {
    stop()
    place = p
    whole = notes[p.note] ?? ''
    for (const b of $('places').children) b.setAttribute('aria-selected', b.textContent == p.name)
    $('prompt').innerHTML = `${p.says} <span class="do">${p.do}</span>`
    line.disabled = $('again').disabled = !whole
    awake = false; spent = []
    keys.blur()
    $('paper').scrollTop = 0
    if (!whole) { back = []; keys.value = ''; set('', 0); say('nothing you type here is sent or kept.'); $('undo').disabled = true } else if (still) to(1000); else play()
  }
  $('places').append(...PLACES.map(p => { const b = document.createElement('button'); b.role = 'tab'; b.textContent = p.name; b.onclick = () => go(p, p.note != 'lecture'); return b }))

  line.oninput = () => { stop(); awake = false; to(+line.value) }
  $('again').onclick = () => { awake = false; play() }
  $('format').onclick = () => {
    stop()
    const now = format(desk, source)
    if (now == source) { say('nothing to add: every line has its marks.'); return }
    back.push(source); keys.value = now; awake = false; set(now, null)
    $('undo').disabled = false
    say(KEPT)
  }
  $('undo').onclick = () => { if (!back.length) return; stop(); keys.value = back.pop(); awake = false; set(keys.value, null); $('undo').disabled = !back.length; say('back as it was.') }
  $('show').onclick = () => {
    const on = $('tex').hidden
    $('tex').hidden = !on; $('paper').hidden = on
    $('show').textContent = on ? 'show the page' : 'show the .tex'
    $('show').setAttribute('aria-pressed', on)
    if (on) $('tex').textContent = desk.latex(); else paper.lay()
  }

  // Typing on the page.
  const caret = () => keys.selectionDirection == 'backward' ? keys.selectionStart : keys.selectionEnd
  const wake = () => { stop(); awake = true }
  keys.oninput = () => { if (keys.value != source) { back.push(source); if (back.length > 200) back.shift(); $('undo').disabled = false; say('') } wake(); set(keys.value, caret()) }
  keys.onfocus = () => { if (playing) stop(); awake = true; set(source, caret()) }
  keys.onblur = () => { if (awake) { awake = false; set(source, null) } }
  let wish = null
  keys.onkeydown = e => {
    if ((e.metaKey || e.ctrlKey) && e.key.toLowerCase() == 'z') { e.preventDefault(); if (back.length) { const s = back.pop(); keys.value = s; set(s, s.length); keys.setSelectionRange(s.length, s.length); $('undo').disabled = !back.length } return }
    if (e.isComposing || e.altKey || e.ctrlKey || e.metaKey || !['ArrowUp', 'ArrowDown', 'Home', 'End'].includes(e.key)) { if (!['Shift'].includes(e.key)) wish = null; return }
    e.preventDefault()
    const at = byte(caret()), spot = desk.caret(at)
    let next = at
    if (e.key == 'Home' || e.key == 'End') { next = desk.edge(at, e.key == 'End'); wish = null } else if (spot) { wish ??= spot.x; next = desk.step(at, e.key == 'ArrowDown', wish) }
    choose(e.shiftKey ? anchor() : unit(next), unit(next))
  }
  const anchor = () => keys.selectionDirection == 'backward' ? keys.selectionEnd : keys.selectionStart
  function choose(a, b) { keys.setSelectionRange(Math.min(a, b), Math.max(a, b), b < a ? 'backward' : 'forward'); wake(); set(source, b) }
  document.addEventListener('selectionchange', () => { if (awake && document.activeElement == keys && keys.value == source) set(source, caret()) })

  const box = $('paper')
  const under = e => { const r = box.getBoundingClientRect(); return [e.clientX - r.left - 1, e.clientY - r.top - 1] }
  const place_of = e => { const [i, x, y] = paper.onPage(...under(e)); return unit(desk.hit(i, x, y)) }
  const leads = e => { const n = paper.link(...under(e)), l = n && desk.facts().links[n - 1]; return l && PLACES.find(p => p.id == l.id) }
  let from = null
  box.addEventListener('pointerdown', e => {
    if (e.button || e.offsetX > box.clientWidth) return
    const p = !awake && leads(e)
    if (p) { e.preventDefault(); go(p, true); return }
    if (e.pointerType == 'mouse') { e.preventDefault(); from = place_of(e); keys.focus({ preventScroll: true }); choose(from, from) }
  })
  // A finger may want to scroll, so it types only when it did not.
  box.addEventListener('click', e => { if (from == null && !leads(e)) { const at = place_of(e); keys.focus({ preventScroll: true }); choose(at, at) } from = null })
  box.addEventListener('pointermove', e => { if (from != null && e.buttons) choose(from, place_of(e)); else if (e.pointerType == 'mouse') box.style.cursor = !awake && leads(e) ? 'pointer' : 'text' })
  addEventListener('pointerup', () => setTimeout(() => { from = null }))

  // How it reads the first lines of the lecture.
  const names = { title: 'title', heading: 'heading', subheading: 'heading', bullet: 'list item', number: 'numbered', code: 'code', paragraph: 'text', more: 'goes on', quote: 'quote' }
  const lines = notes.lecture.split('\n').filter(l => l.trim()), read = desk.guess(notes.lecture)
  $('rows').append(...[0, 1, 2, 3, 4, 5, 6, 13, 18, 19, 20].map(i => {
    const p = document.createElement('p')
    p.className = 'row'
    for (const [c, t] of [['', lines[i]], ['kind', names[read[i].kind] ?? read[i].kind], ['track', ''], ['n', `${read[i].sure}%`]]) { const s = document.createElement('span'); s.className = c; s.textContent = t; if (c == 'track') s.style.setProperty('--w', `${read[i].sure}%`); p.append(s) }
    return p
  }))

  go(PLACES[0])
}
