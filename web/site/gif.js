// 动图编码：和内核的 GIFEncoder.swift 同一套算法。只存和上一帧不同的那一块，每帧自己选颜色
export class GIFEncoder {
  constructor(width, height, delay) {
    this.width = width; this.height = height; this.delay = Math.max(2, delay)
    this.chunks = []; this.size = 0; this.last = null; this.held = 0; this.delayView = null
    const h = [71, 73, 70, 56, 57, 97, ...w16(width), ...w16(height), 0x70, 0, 0, 0x21, 0xff, 11]
    for (const c of 'NETSCAPE2.0') h.push(c.charCodeAt(0))
    h.push(3, 1, 0, 0, 0)
    this.push(Uint8Array.from(h))
  }
  push(b) { this.chunks.push(b); this.size += b.length }

  /** rgba：ImageData.data */
  add(rgba) {
    const { width, height, last } = this, now = new Uint32Array(rgba.buffer, rgba.byteOffset, width * height)
    let x0 = 0, y0 = 0, x1 = width - 1, y1 = height - 1
    if (last) {
      x0 = width; y0 = height; x1 = -1; y1 = -1
      for (let y = 0, i = 0; y < height; y++) for (let x = 0; x < width; x++, i++) if (now[i] !== last[i]) {
        if (x < x0) x0 = x; if (x > x1) x1 = x; if (y < y0) y0 = y; y1 = y
      }
      if (x1 < 0) { if (this.held + this.delay < 65535) { this.held += this.delay; this.delayView.set(w16(this.held), 4) } return }
    }
    const w = x1 - x0 + 1, h = y1 - y0 + 1
    // 选颜色：按 5-6-5 位分格子，取用得最多的 255 种；255 号留给“和上一帧一样”
    const count = new Uint32Array(65536), r = new Float64Array(65536), g = new Float64Array(65536), b = new Float64Array(65536), used = []
    const cell = p => (p & 0xf8) << 8 | (p >> 5 & 0x7e0) | (p >> 19 & 0x1f)
    for (let y = y0; y <= y1; y++) for (let x = x0; x <= x1; x++) {
      const i = y * width + x, p = now[i]
      if (last && p === last[i]) continue
      const c = cell(p)
      if (!count[c]++) used.push(c)
      r[c] += p & 255; g[c] += p >> 8 & 255; b[c] += p >> 16 & 255
    }
    used.sort((m, n) => count[n] - count[m] || m - n)
    const kept = used.slice(0, 255), table = new Uint8Array(768), index = new Int16Array(65536).fill(-1)
    kept.forEach((c, k) => { table[k * 3] = r[c] / count[c]; table[k * 3 + 1] = g[c] / count[c]; table[k * 3 + 2] = b[c] / count[c]; index[c] = k })
    const pixels = new Uint8Array(w * h).fill(255)
    for (let y = 0; y < h; y++) for (let x = 0; x < w; x++) {
      const i = (y + y0) * width + x + x0, p = now[i]
      if (last && p === last[i]) continue
      const c = cell(p)
      if (index[c] < 0) {
        let best = 1e9
        for (let k = 0; k < kept.length; k++) {
          const dr = (p & 255) - table[k * 3], dg = (p >> 8 & 255) - table[k * 3 + 1], db = (p >> 16 & 255) - table[k * 3 + 2], e = dr * dr + dg * dg + db * db
          if (e < best) { best = e; index[c] = k }
        }
      }
      pixels[y * w + x] = index[c]
    }
    this.held = this.delay
    this.delayView = Uint8Array.from([0x21, 0xf9, 4, 0x05, ...w16(this.delay), 255, 0, 0x2c, ...w16(x0), ...w16(y0), ...w16(w), ...w16(h), 0x87])
    this.push(this.delayView); this.push(table); this.push(lzw(pixels))
    this.last = now.slice()
  }

  finish() {
    this.push(Uint8Array.of(0x3b))
    const out = new Uint8Array(this.size); let p = 0
    for (const c of this.chunks) { out.set(c, p); p += c.length }
    return out
  }
}
const w16 = n => [n & 255, n >> 8 & 255]

/** LZW，最小码长 8 */
function lzw(p) {
  let out = new Uint8Array(1024), len = 0
  const byte = v => { if (len === out.length) { const o = new Uint8Array(len * 2); o.set(out); out = o } out[len++] = v }
  byte(8)
  let start = len, filled = 0, bits = 0, n = 0, size = 9, next = 258
  const emit = v => { if (!filled) { start = len; byte(0) } byte(v); out[start] = ++filled; if (filled === 255) filled = 0 }
  const put = code => { bits |= code << n; n += size; while (n >= 8) { emit(bits & 255); bits >>>= 8; n -= 8 } }
  const keys = new Int32Array(8192).fill(-1), codes = new Uint16Array(8192)
  put(256)
  let prefix = p[0]
  for (let i = 1; i < p.length; i++) {
    const b = p[i], key = prefix << 8 | b
    let slot = (b << 5 ^ prefix * 31) & 8191
    while (keys[slot] !== -1 && keys[slot] !== key) slot = slot + 1 & 8191
    if (keys[slot] === key) { prefix = codes[slot]; continue }
    put(prefix)
    if (next < 4096) { keys[slot] = key; codes[slot] = next++; if (next > 1 << size && size < 12) size++ }
    else { put(256); keys.fill(-1); size = 9; next = 258 }
    prefix = b
  }
  put(prefix); put(257)
  if (n > 0) emit(bits & 255)
  byte(0)
  return out.slice(0, len)
}
