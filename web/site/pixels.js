// 把图形数据藏进图片的像素里：浏览器写剪贴板时会丢掉 PNG 的附加数据，但不改像素。
// 从最后一行往上，每个颜色分量的最低位存一位：标记 4 字节、长度 4 字节、校验 4 字节、压缩后的文字。
// 图被缩放、转成 JPEG 后就读不出来（校验不过，返回 null），当普通图片处理。
const MARK = 0x47454F31   // GEO1
const pipe = async (bytes, stream) => new Uint8Array(await new Response(new Blob([bytes]).stream().pipeThrough(stream)).arrayBuffer())
const checksum = b => { let h = 2166136261; for (const x of b) h = Math.imul(h ^ x, 16777619); return h >>> 0 }

// 把分辨率放在 IHDR 后面。部分浏览器会自己写 96 dpi，须替换，不能让一张图有两个 pHYs 块。
export function withResolution(png, chunk) {
  const view = new DataView(png.buffer, png.byteOffset, png.byteLength)
  for (let i = 33; i + 12 <= png.length; i += 12 + view.getUint32(i)) {
    const type = view.getUint32(i + 4)
    if (type === 0x49444154) break   // IDAT
    if (type === 0x70485973 && view.getUint32(i) === 9) {   // pHYs
      png.copyWithin(54, 33, i)
      png.set(chunk, 33)
      return png
    }
  }
  const out = new Uint8Array(png.length + 21)
  out.set(png.subarray(0, 33)); out.set(chunk, 33); out.set(png.subarray(33), 54)
  return out
}

async function decode(blob) {
  const im = await createImageBitmap(blob, { colorSpaceConversion: 'none', premultiplyAlpha: 'none' })
  const canvas = document.createElement('canvas'), w = canvas.width = im.width, h = canvas.height = im.height
  const ctx = canvas.getContext('2d', { willReadFrequently: true })
  ctx.drawImage(im, 0, 0)
  im.close()
  return { canvas, ctx, w, h }
}
/** 第 i 位存在哪个字节 */
const place = (i, w, h) => { const p = Math.floor(i / 3); return 4 * ((h - 1 - Math.floor(p / w)) * w + p % w) + i % 3 }

/** 返回藏好数据的 PNG；放不下就原样返回 */
export async function hide(blob, text) {
  const body = await pipe(new TextEncoder().encode(text), new CompressionStream('deflate-raw'))
  const all = new Uint8Array(12 + body.length), v = new DataView(all.buffer)
  v.setUint32(0, MARK); v.setUint32(4, body.length); v.setUint32(8, checksum(body)); all.set(body, 12)
  const { canvas, ctx, w, h: height } = await decode(blob)
  // 高清图只读写末尾用到的几行，避免再复制整张位图。
  const h = Math.ceil(all.length * 8 / (3 * w))
  if (h > height) return blob
  const data = ctx.getImageData(0, height - h, w, h), px = data.data
  // 用到的像素要不透明：透明处的颜色会丢
  for (let i = 0; i < all.length * 8; i += 3) {
    const k = place(i, w, h), a = px[k + 3] / 255
    for (let c = 0; c < 3; c++) px[k + c] = Math.round(px[k + c] * a + 255 * (1 - a))
    px[k + 3] = 255
  }
  for (let i = 0; i < all.length * 8; i++) { const k = place(i, w, h); px[k] = px[k] & 254 | all[i >> 3] >> (7 - i % 8) & 1 }
  ctx.putImageData(data, 0, height - h)
  const flat = await new Promise(f => canvas.toBlob(f, 'image/png'))
  if (!flat) return blob
  // toBlob 重编码丢失分辨率，沿用 rasterize 写入的 pHYs。
  const chunk = new Uint8Array(await blob.slice(33, 54).arrayBuffer())
  if (chunk.length !== 21 || new DataView(chunk.buffer).getUint32(4) !== 0x70485973) return flat
  return new Blob([withResolution(new Uint8Array(await flat.arrayBuffer()), chunk)], { type: 'image/png' })
}

/** 读出藏着的文字；没有就返回 null */
export async function find(blob) {
  try {
    const { w, h, ctx } = await decode(blob)
    const px = ctx.getImageData(0, 0, w, h).data
    const read = (from, n) => Uint8Array.from({ length: n }, (_, j) => { let b = 0; for (let i = 0; i < 8; i++) b = b << 1 | px[place((from + j) * 8 + i, w, h)] & 1; return b })
    const head = new DataView(read(0, 12).buffer), n = head.getUint32(4)
    if (head.getUint32(0) !== MARK || (12 + n) * 8 > w * h * 3) return null
    const body = read(12, n)
    if (checksum(body) !== head.getUint32(8)) return null
    return new TextDecoder().decode(await pipe(body, new DecompressionStream('deflate-raw')))
  } catch { return null }
}
