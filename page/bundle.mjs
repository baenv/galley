// Puts the page, its type, the engine and the notes in one html file, so it opens from disk and moves as one piece.
// usage: node page/bundle.mjs <galley.wasm> <glyphs.json> <out folder>
import { readFileSync, writeFileSync } from 'node:fs'
import { gzipSync } from 'node:zlib'
import path from 'node:path'

const [wasm, glyphs, out] = process.argv.slice(2), root = path.join(import.meta.dirname, '..')
const read = f => readFileSync(path.join(root, f)), pack = b => gzipSync(b, { level: 9 }).toString('base64')
const data = (type, body) => `data:${type};base64,${Buffer.from(body).toString('base64')}`

// The numbers are those of Desk.load: a face, then formulas, patterns and exceptions.
const faces = ['lmroman10-regular', 'lmroman10-italic', 'lmroman10-bold', 'lmroman10-bolditalic', 'lmmono10-regular', 'lmroman12-bold', 'lmroman17-regular', 'lmroman12-regular', 'lmroman9-regular', 'lmroman8-regular', 'latinmodern-math']
const files = [...faces.map((f, i) => [i, f + '.gm']), [100, 'latinmodern-math.otf'], [101, 'hyph-en-us.pat.txt'], [102, 'hyph-en-us.hyp.txt']]
const note = f => read(f).toString()
const all = {
  wasm: pack(readFileSync(wasm)), glyphs: pack(readFileSync(glyphs)), files: files.map(([n, f]) => [n, pack(read('fonts/' + f))]),
  notes: { lecture: note('samples/lecture.md').trimEnd(), welcome: note('app/first/Welcome to Galley.md'), heat: note('app/first/The Heat Equation.md').trimEnd(), fourier: note('app/first/The Fourier Series.md').trimEnd() },
}
const bare = s => s.replace(/(from |import )'\.\/([\w-]+)\.js'/g, "$1'$2'")
const modules = Object.fromEntries(['desk', 'blood', 'bleed', 'scenes', 'page'].map(f => [f, bare(note(`page/${f}.js`))]))
const map = JSON.stringify({ imports: Object.fromEntries(Object.entries(modules).map(([k, v]) => [k, data('text/javascript', v)])) })
writeFileSync(path.join(out, 'index.html'), bare(note('page/index.html'))
  .replace(/url\(fonts\/([\w-]+\.ttf)\)/g, (_, f) => `url(${data('font/ttf', read('fonts/' + f))})`)
  .replace(/src="(docs\/[\w-]+\.webp)"/g, (_, f) => `src="${data('image/webp', read(f))}"`)
  .replace('LOGO_URL', data('image/svg+xml', read('docs/logo.svg')))
  .replace('<script type="module">', () => `<script type="application/json" id="pack">${JSON.stringify(all).replaceAll('<', '\\u003c')}</script>\n<script type="importmap">${map}</script>\n<script type="module">`))
