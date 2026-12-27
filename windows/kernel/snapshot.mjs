// 启动好 MathJax，存下这时的内存：node snapshot.mjs js.wasm 输出.bin
import fs from 'node:fs'
import { fileURLToPath } from 'node:url'
const here = fileURLToPath(new URL('.', import.meta.url)), root = here + '../../', [wasm, out] = process.argv.slice(2)
let mem
const wasi = new Proxy({
  clock_time_get: (i, p, o) => (new DataView(mem.buffer).setBigUint64(o, 0n, true), 0),
  // 固定的数：每次打包结果一样
  random_get: (p, n) => (new Uint8Array(mem.buffer, p, n).fill(7), 0),
  fd_fdstat_get: () => 8,
  fd_write: (fd, p, n, o) => { const v = new DataView(mem.buffer); let t = 0; for (let i = 0; i < n; i++) { const a = v.getUint32(p + 8 * i, true), l = v.getUint32(p + 8 * i + 4, true); process.stderr.write(Buffer.from(mem.buffer, a, l)); t += l } v.setUint32(o, t, true); return 0 },
  proc_exit: c => { throw new Error('退出 ' + c) },
}, { get: (t, k) => t[k] ?? (() => 52) })
const { instance: { exports: X } } = await WebAssembly.instantiate(fs.readFileSync(wasm), { wasi_snapshot_preview1: wasi })
mem = X.memory; X._initialize()
export const run = s => { const b = Buffer.from(s), p = X.alloc(b.length + 1); new Uint8Array(mem.buffer).set(b, p); const r = X.run(p, b.length); return Buffer.from(mem.buffer, r, X.size()).toString() }
const must = s => { const r = run(s); if (r.startsWith('!')) throw new Error(r); return r }
const dir = root + 'Resources/MathJax/', files = Object.fromEntries(['core.js', 'input/tex-full.js', 'output/svg.js', 'output/svg/fonts/tex.js', 'adaptors/liteDOM.js'].map(f => [f, fs.readFileSync(dir + f, 'utf8')]))
const html = fs.readFileSync(root + 'web/site/index.html', 'utf8')
const config = html.match(/<script>MathJax=(\{.*\})<\/script>/)[1], arrows = html.match(/tex2svg\(String\.raw`([^`]*)`\)/)[1]
must('var geoFiles = ' + JSON.stringify(files))
must(fs.readFileSync(here + 'mathjax.js', 'utf8').replace('= CONFIG', () => '= ' + config))
must('(0, eval)(' + JSON.stringify(fs.readFileSync(dir + 'startup.js', 'utf8')) + '); 1')
for (let i = 0; i < 500 && must('String(!!(MathJax.startup && MathJax.startup.adaptor && MathJax.tex2svg))') !== 'true'; i++);
if (!must(`geoTex(${JSON.stringify(arrows)}, false)`).startsWith('<svg')) throw new Error('公式引擎没有启动')
// 先排几个常见的：第一次用到时才做的准备也存进去
for (const t of ['\\frac{\\sqrt{x^2+1}}{2}', '\\begin{cases}a&b\\\\c&d\\end{cases}', '\\vec{AB}\\cdot\\overline{z}\\text{中文}', '\\sum_{i=1}^n\\int_0^1 \\left(\\alpha\\right)']) must(`geoTex(${JSON.stringify(t)}, true)`)
must('geoFiles = undefined; 1'); X.tidy()
if (out) { fs.writeFileSync(out, new Uint8Array(mem.buffer)); console.log('公式引擎的内存 ' + (mem.buffer.byteLength / 1e6).toFixed(1) + ' MB') }
