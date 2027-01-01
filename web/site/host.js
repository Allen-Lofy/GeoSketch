import { withResolution } from './pixels.js'

// 载入内核：WASI 垫片、文字测量、公式排版、把画图指令回放到 Canvas
const td = new TextDecoder(), te = new TextEncoder()
export let X, mem
const u8 = (p, n) => new Uint8Array(mem.buffer, p, n)
const str = (p, n) => td.decode(u8(p, n))
export const isMac = /Mac|iPhone|iPad/.test(navigator.platform)

// ---------- 公式：MathJax → 路径 ----------
const formulas = [], formulaIndex = new Map()
let lastText = new Uint8Array()
const identity = [1, 0, 0, 1, 0, 0]
const mul = (m, n) => [m[0] * n[0] + m[2] * n[1], m[1] * n[0] + m[3] * n[1], m[0] * n[2] + m[2] * n[3], m[1] * n[2] + m[3] * n[3], m[0] * n[4] + m[2] * n[5] + m[4], m[1] * n[4] + m[3] * n[5] + m[5]]
function parseTransform(s) {
  let m = identity
  for (const [, f, a] of (s || '').matchAll(/(\w+)\(([^)]*)\)/g)) {
    const v = a.split(/[\s,]+/).map(Number)
    if (f === 'translate') m = mul(m, [1, 0, 0, 1, v[0], v[1] || 0])
    else if (f === 'scale') m = mul(m, [v[0], 0, 0, v[1] ?? v[0], 0, 0])
    else if (f === 'matrix') m = mul(m, v)
    else if (f === 'rotate') { const t = v[0] * Math.PI / 180; m = mul(m, [Math.cos(t), Math.sin(t), -Math.sin(t), Math.cos(t), 0, 0]) }
  }
  return m
}
const num = (e, k, d = 0) => { const v = parseFloat(e.getAttribute(k)); return isFinite(v) ? v : d }
// \color、\colorbox 的颜色往下继承；currentColor 用标注的颜色
const own = (c, k, d) => { const v = c.getAttribute(k); return v && v !== 'currentColor' && v !== 'none' ? v : d }
function flatten(e, m, out, clip, fill = null, stroke = null) {
  for (const c of e.children) {
    let t = mul(m, parseTransform(c.getAttribute('transform')))
    const f = own(c, 'fill', fill), s = own(c, 'stroke', stroke)
    switch (c.tagName.toLowerCase()) {
      case 'g': case 'a': flatten(c, t, out, clip, f, s); break
      case 'svg': {
        const vb = (c.getAttribute('viewBox') || '').split(/[\s,]+/).map(Number)
        t = mul(t, [1, 0, 0, 1, num(c, 'x'), num(c, 'y')])
        if (vb.length === 4) {
          const w = num(c, 'width', vb[2]), h = num(c, 'height', vb[3])
          t = mul(mul(t, [vb[2] ? w / vb[2] : 1, 0, 0, vb[3] ? h / vb[3] : 1, 0, 0]), [1, 0, 0, 1, -vb[0], -vb[1]])
          flatten(c, t, out, { m: t, box: vb }, f, s)
        } else flatten(c, t, out, clip, f, s)
        break
      }
      case 'path': if (c.getAttribute('d')) { const k = c.getAttribute('fill') === 'none' ? num(c, 'stroke-width', 70) : 0; out.push({ m: t, path: new Path2D(c.getAttribute('d')), d: c.getAttribute('d'), clip, stroke: k, color: k ? s : f }) } break
      case 'rect': { const x = num(c, 'x'), y = num(c, 'y'), w = num(c, 'width'), h = num(c, 'height'), p = new Path2D(); p.rect(x, y, w, h); const k = c.getAttribute('fill') === 'none' ? num(c, 'stroke-width', 70) : 0; out.push({ m: t, path: p, d: `M${x} ${y}H${x + w}V${y + h}H${x}Z`, clip, stroke: k, color: k ? s : f }); break }
      case 'line': { const p = new Path2D(); p.moveTo(num(c, 'x1'), num(c, 'y1')); p.lineTo(num(c, 'x2'), num(c, 'y2')); out.push({ m: t, path: p, d: `M${num(c, 'x1')} ${num(c, 'y1')}L${num(c, 'x2')} ${num(c, 'y2')}`, clip, stroke: num(c, 'stroke-width', 70), color: s }); break }
      case 'text': out.push({ m: t, text: c.textContent, size: parseFloat(c.getAttribute('font-size')) || 884, color: f }); break
    }
  }
}
function formula(tex, display) {
  const key = (display ? 'D' : 'T') + tex
  if (formulaIndex.has(key)) return formulaIndex.get(key)
  let r
  try {
    const svg = MathJax.tex2svg(tex, { display, em: 16, ex: 8, containerWidth: 1e7 }).querySelector('svg')
    const err = svg.querySelector('[data-mml-node="merror"]')
    if (err) r = { error: err.getAttribute('data-mjx-error') || '公式有错误' }
    else {
      const [x, y, w, h] = svg.getAttribute('viewBox').split(/[\s,]+/).map(Number), parts = []
      flatten(svg, [1, 0, 0, 1, -x, 0], parts, null)
      r = { id: formulas.length, w: w / 1000, above: -y / 1000, below: (h + y) / 1000 }
      formulas.push(parts)
    }
  } catch (e) { r = { error: String(e.message || e) } }
  if (formulaIndex.size > 4000) formulaIndex.clear()
  formulaIndex.set(key, r)
  return r
}

// ---------- 文字 ----------
const families = ['"PingFang SC","Microsoft YaHei","Noto Sans CJK SC","Noto Sans SC",sans-serif', 'system-ui,-apple-system,"Segoe UI","Microsoft YaHei",sans-serif']
const font = (size, style) => `${style === 2 ? '500 ' : ''}${size}px ${families[style ? 1 : 0]}`
const measurer = document.createElement('canvas').getContext('2d')

// ---------- 图片 ----------
const images = []
export const hooks = { redraw() {}, store() {}, download() {}, file: () => '{"error":"网页里不能读写文件"}' }
const only = te.encode('{"error":"只有 Windows 版有这个功能"}')

// ---------- 回放 ----------
const rgba = (o, i) => `rgba(${Math.round(o[i] * 255)},${Math.round(o[i + 1] * 255)},${Math.round(o[i + 2] * 255)},${o[i + 3]})`
export function paint(ctx0, ops, strings, dpr) {
  let c = ctx0
  const layers = []
  const caps = ['butt', 'round', 'square'], joins = ['miter', 'round', 'bevel']
  for (let i = 0; i < ops.length;) switch (ops[i++]) {
    case 0: c.save(); break
    case 1: c.restore(); break
    case 2: c.moveTo(ops[i], ops[i + 1]); i += 2; break
    case 3: c.lineTo(ops[i], ops[i + 1]); i += 2; break
    case 4: c.closePath(); break
    case 5: c.arc(ops[i], ops[i + 1], Math.max(0, ops[i + 2]), ops[i + 3], ops[i + 4], ops[i + 5] === 1); i += 6; break
    case 6: c.rect(ops[i], ops[i + 1], ops[i + 2], ops[i + 3]); i += 4; break
    case 7: { const a = Math.abs(ops[i + 2]) / 2, b = Math.abs(ops[i + 3]) / 2, x = ops[i] + a, y = ops[i + 1] + b; c.moveTo(x + a, y); c.ellipse(x, y, a, b, 0, 0, 2 * Math.PI); c.closePath(); i += 4; break }
    case 8: c.beginPath(); break
    case 9: { const r = ops[i++]; c.fill(r === 1 ? 'evenodd' : 'nonzero'); if (r !== 2) c.beginPath(); break }
    case 10: c.stroke(); c.beginPath(); break
    case 11: c.clip(ops[i++] === 1 ? 'evenodd' : 'nonzero'); c.beginPath(); break
    case 12: c.fillStyle = rgba(ops, i); i += 4; break
    case 13: c.strokeStyle = rgba(ops, i); i += 4; break
    case 14: c.lineWidth = ops[i++] || 1e-6; break
    case 15: { const ph = ops[i++], n = ops[i++]; c.setLineDash(Array.from(ops.slice(i, i + n))); c.lineDashOffset = ph; i += n; break }
    case 16: c.lineCap = caps[ops[i++]]; break
    case 17: c.lineJoin = joins[ops[i++]]; break
    case 18: c.globalAlpha = ops[i++]; break
    case 19: c.translate(ops[i], ops[i + 1]); i += 2; break
    case 20: c.scale(ops[i], ops[i + 1]); i += 2; break
    case 21: {
      const parts = formulas[ops[i]], k = ops[i + 3] / 1000
      c.save(); c.translate(ops[i + 1], ops[i + 2]); c.scale(k, -k)
      c.fillStyle = c.strokeStyle = rgba(ops, i + 4); c.setLineDash([]); c.lineJoin = 'round'
      const bold = ops[i + 8]
      for (const p of parts || []) {
        c.save()
        if (p.clip) { const q = new Path2D(), r = new Path2D(); r.rect(...p.clip.box); q.addPath(r, new DOMMatrix(p.clip.m)); c.clip(q) }
        c.transform(...p.m)
        if (p.color) c.fillStyle = c.strokeStyle = p.color
        if (p.text !== undefined) { c.font = `${p.size}px ${families[0]}`; c.scale(1, 1); c.fillText(p.text, 0, 0); if (bold) { c.lineWidth = bold; c.strokeText(p.text, 0, 0) } }
        else if (p.stroke) { c.lineWidth = p.stroke + bold; c.stroke(p.path) } else { c.fill(p.path); if (bold) { c.lineWidth = bold; c.stroke(p.path) } }
        c.restore()
      }
      c.restore(); i += 9; break
    }
    case 22: {
      c.save(); c.translate(ops[i + 1], ops[i + 2]); c.scale(1, -1)
      c.font = font(ops[i + 3], ops[i + 4]); c.fillStyle = rgba(ops, i + 5); c.fillText(strings[ops[i]], 0, 0)
      if (ops[i + 9]) { c.strokeStyle = c.fillStyle; c.lineJoin = 'round'; c.setLineDash([]); c.lineWidth = ops[i + 9] * ops[i + 3] / 1000; c.strokeText(strings[ops[i]], 0, 0) }
      c.restore(); i += 10; break
    }
    case 23: {
      const im = images[ops[i]]
      if (im && (im.complete && im.naturalWidth || im.getContext)) { c.save(); c.translate(ops[i + 1], ops[i + 2] + ops[i + 4]); c.scale(1, -1); c.imageSmoothingQuality = 'high'; c.drawImage(im, 0, 0, ops[i + 3], ops[i + 4]); c.restore() }
      i += 5; break
    }
    case 24: {
      const cv = document.createElement('canvas'); cv.width = c.canvas.width; cv.height = c.canvas.height
      const n = cv.getContext('2d'); n.setTransform(c.getTransform())
      for (const k of ['fillStyle', 'strokeStyle', 'lineWidth', 'lineCap', 'lineJoin', 'lineDashOffset']) n[k] = c[k]
      n.setLineDash(c.getLineDash()); layers.push(c); c = n; break
    }
    case 25: { const p = layers.pop(); p.save(); p.setTransform(1, 0, 0, 1, 0, 0); p.drawImage(c.canvas, 0, 0); p.restore(); c = p; break }
    case 26: { c.save(); c.transform(ops[i], ops[i + 1], ops[i + 2], ops[i + 3], ops[i + 4], ops[i + 5]); c.arc(ops[i + 6], ops[i + 7], ops[i + 8], ops[i + 9], ops[i + 10], ops[i + 11] === 1); c.restore(); i += 12; break }
    case 27: c.roundRect(ops[i], ops[i + 1], ops[i + 2], ops[i + 3], ops[i + 4]); i += 5; break
    case 28: c.transform(ops[i], ops[i + 1], ops[i + 2], ops[i + 3], ops[i + 4], ops[i + 5]); i += 6; break
    case 29: c.quadraticCurveTo(ops[i], ops[i + 1], ops[i + 2], ops[i + 3]); i += 4; break
    default: return
  }
}
export const readOps = n => new Float64Array(mem.buffer, X.opsPtr(), n).slice()

// 栅格化成 PNG（写入分辨率，粘到 Word 里和画布一样大）
const crcTable = Array.from({ length: 256 }, (_, n) => { for (let k = 0; k < 8; k++) n = n & 1 ? 0xEDB88320 ^ (n >>> 1) : n >>> 1; return n >>> 0 })
const crc = b => { let c = ~0; for (const x of b) c = crcTable[(c ^ x) & 255] ^ (c >>> 8); return ~c >>> 0 }
export function rasterize(ops, strings, w, h, scale, dpiScale = scale) {
  const cv = document.createElement('canvas'); cv.width = Math.round(w * scale); cv.height = Math.round(h * scale)
  const c = cv.getContext('2d'); c.setTransform(scale, 0, 0, -scale, 0, cv.height)
  paint(c, ops, strings, scale)
  const b = Uint8Array.from(atob(cv.toDataURL('image/png').split(',')[1]), x => x.charCodeAt(0))
  const ppm = Math.round(72 * dpiScale / 0.0254), chunk = new Uint8Array(21), v = new DataView(chunk.buffer)
  v.setUint32(0, 9); chunk.set(te.encode('pHYs'), 4); v.setUint32(8, ppm); v.setUint32(12, ppm); chunk[16] = 1; v.setUint32(17, crc(chunk.subarray(4, 17)))
  return withResolution(b, chunk)
}

// ---------- 载入 ----------
const geo = {
  measure(p, n, size, style, o) {
    // 界面字体小字号时字距更宽（Mac 的系统字体），要按实际字号量
    const px = style ? size : 100
    measurer.font = font(px, style); const m = measurer.measureText(str(p, n)), k = size / px
    new Float64Array(mem.buffer, o, 3).set([m.width * k, (m.fontBoundingBoxAscent ?? px) * k * 0.92, (m.fontBoundingBoxDescent ?? px / 4) * k * 0.92])
  },
  math(p, n, d, o) {
    const r = formula(str(p, n), !!d), f = new Float64Array(mem.buffer, o, 4)
    if (r.error !== undefined) { lastText = te.encode(r.error); f[3] = lastText.length; return -1 }
    f[0] = r.w; f[1] = r.above; f[2] = r.below; return r.id
  },
  take(p) { u8(p, lastText.length).set(lastText) },
  // 导出 SVG：公式拆好的路径（d、变换、颜色、裁剪），以 1/1000 em 为单位、y 向下
  mathParts(id) {
    const parts = (formulas[id] || []).map(p => p.text !== undefined ? { t: p.text, size: p.size, m: p.m, c: p.color } : { d: p.d, m: p.m, s: p.stroke, c: p.color, k: p.clip })
    lastText = te.encode(JSON.stringify(parts)); return lastText.length
  },
  raster(op, n, sp, sn, w, h, scale) { lastText = rasterize(new Float64Array(mem.buffer, op, n).slice(), JSON.parse(str(sp, sn)), w, h, scale); return lastText.length },
  pixels(op, n, sp, sn, w, h, sx, sy) {
    // 合成图片前等待原图解码，避免把空白位图永久缓存。
    const ops = new Float64Array(mem.buffer, op, n)
    if (ops[0] === 23 && images[ops[1]]?.complete === false) return 0
    const cv = document.createElement('canvas'); cv.width = w; cv.height = h
    const c = cv.getContext('2d', { willReadFrequently: true }); c.setTransform(sx, 0, 0, -sy, 0, h)
    paint(c, new Float64Array(mem.buffer, op, n).slice(), JSON.parse(str(sp, sn)), Math.max(sx, sy))
    lastText = new Uint8Array(c.getImageData(0, 0, w, h).data.buffer); return lastText.length
  },
  bitmap(p, w, h) {
    const cv = document.createElement('canvas'); cv.width = w; cv.height = h
    cv.getContext('2d').putImageData(new ImageData(new Uint8ClampedArray(u8(p, w * h * 4)), w, h), 0, 0)
    images.push(cv); return images.length - 1
  },
  forget(id) { images[id] = null },
  // 这几样只有桌面版的 MCP（windows/Kernel.cs）有：文字的轮廓、打开图片、认字、写视频
  outline: () => 0,
  decode: () => { lastText = only; return -only.length }, words: () => { lastText = only; return only.length }, movie: () => { lastText = only; return only.length },
  image(p, n) { const b = u8(p, n).slice(), im = new Image(); im.onload = () => hooks.redraw(); im.src = URL.createObjectURL(new Blob([b])); images.push(im); return images.length - 1 },
  // MCP 读写文件：请求、结果都是 JSON，同步返回（只有桌面版有）
  file(p, n) { lastText = te.encode(hooks.file(str(p, n))); return lastText.length },
  store(kp, kn, vp, vn) { hooks.store(str(kp, kn), vn < 0 ? null : str(vp, vn)) },
  log(p, n) { console.log(str(p, n)) },
  download(np, nn, tp, tn, dp, dn) { hooks.download(str(np, nn), str(tp, tn), u8(dp, dn).slice()) },
}
const wasi = new Proxy({
  clock_time_get: (i, p, o) => (new DataView(mem.buffer).setBigUint64(o, BigInt(Math.round((i === 0 ? Date.now() : performance.now()) * 1e6)), true), 0),
  clock_res_get: (i, o) => (new DataView(mem.buffer).setBigUint64(o, 1000n, true), 0),
  random_get: (p, n) => { for (let i = 0; i < n; i += 65536) crypto.getRandomValues(u8(p + i, Math.min(65536, n - i))); return 0 },
  args_sizes_get: (a, b) => { const v = new DataView(mem.buffer); v.setUint32(a, 0, true); v.setUint32(b, 0, true); return 0 },
  args_get: () => 0, environ_get: () => 0,
  environ_sizes_get: (a, b) => { const v = new DataView(mem.buffer); v.setUint32(a, 0, true); v.setUint32(b, 0, true); return 0 },
  fd_prestat_get: () => 8, fd_fdstat_get: () => 8,
  fd_write: (fd, p, n, o) => { const v = new DataView(mem.buffer); let t = 0, s = ''; for (let i = 0; i < n; i++) { const a = v.getUint32(p + 8 * i, true), l = v.getUint32(p + 8 * i + 4, true); s += str(a, l); t += l } if (s.trim()) console.warn(s); v.setUint32(o, t, true); return 0 },
  proc_exit: c => { throw new Error('内核退出 ' + c) },
}, { get: (t, k) => t[k] ?? (() => 52) })

export async function loadKernel(url, prefs) {
  const imports = { wasi_snapshot_preview1: wasi, geo }
  let r
  if (window.GEO_WASM) r = await WebAssembly.instantiate(await window.GEO_WASM(), imports)   // 单文件版：内核在页面里
  else try { r = await WebAssembly.instantiateStreaming(fetch(url), imports) } catch { r = await WebAssembly.instantiate(await (await fetch(url)).arrayBuffer(), imports) }
  X = r.instance.exports; mem = X.memory
  X._initialize()
  const b = te.encode(JSON.stringify(prefs)), p = X.alloc(b.length)
  u8(p, b.length).set(b)
  X.boot(b.length, isMac ? 1 : 0)
}
export function call(m, args = {}) {
  const b = te.encode(JSON.stringify({ m, ...args })), p = X.alloc(b.length)
  u8(p, b.length).set(b)
  const n = X.call(b.length)
  return JSON.parse(td.decode(u8(X.outPtr(), n)))
}
/** 把一段画图结果画到小画布上：缩略图、公式预览 */
export function callPaint(m, args, canvas, w, h) {
  const strings = call(m, args)
  if (!Array.isArray(strings)) return null
  let ops = readOps(X.opsCount())
  if (m === 'tex') { w = Math.max(1, ops[ops.length - 2]); h = Math.max(1, ops[ops.length - 1]); ops = ops.slice(0, -3) }
  const d = Math.max(2, devicePixelRatio || 1), c = canvas.getContext('2d')
  canvas.width = Math.ceil(w * d); canvas.height = Math.ceil(h * d); canvas.style.width = w + 'px'; canvas.style.height = h + 'px'
  c.setTransform(d, 0, 0, -d, 0, canvas.height)
  paint(c, ops, strings, d)
  return [w, h]
}
