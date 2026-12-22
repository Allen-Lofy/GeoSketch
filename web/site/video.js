// 把动画录成 MP4：内核一帧一帧地给出绘制指令，画到离屏画布上，用浏览器的 WebCodecs 编成 H.264，
// 再自己封装成 MP4（只有一条视频轨，没有 B 帧，够用）。Windows 版（WebView2）和 Chrome、Edge 都能用
import { call, paint, readOps, X } from './host.js'
import { GIFEncoder } from './gif.js'

/// 浏览器能不能编码 H.264
export function canRecord() { return typeof VideoEncoder === 'function' && typeof VideoFrame === 'function' }

/// 录制。onProgress(0…1) 返回 false 时取消。返回 { bytes, gif }：MP4 或 GIF（按对话框里选的）
export async function record(onProgress) {
  const info = call('videoBegin')
  if (!info) throw new Error('没有会动的对象：先把线上、圆上、曲线上的点或滑块加进运动控制台')
  if (!info.gif) { call('videoEnd'); return { bytes: await recordVideo(onProgress), gif: false } }
  const { frames, w, h } = info
  try {
    const gif = new GIFEncoder(w, h, info.gif), c = new OffscreenCanvas(w, h).getContext('2d', { alpha: false, willReadFrequently: true })
    for (let i = 0; i < frames; i++) {
      drawFrame(c, info, i)
      gif.add(c.getImageData(0, 0, w, h).data)
      if (i % 3 === 0) {
        if (onProgress && onProgress(i / frames) === false) throw new Error('已取消')
        await new Promise(r => setTimeout(r, 0))
      }
    }
    onProgress?.(1)
    return { bytes: gif.finish(), gif: true }
  } finally { call('videoEnd') }
}

/// 把第 i 帧画到离屏画布上。内核按“画面大小（点）”画，这里按像素大小缩放，y 轴朝上
function drawFrame(c, { w, h, pw, ph }, i) {
  const strings = call('videoFrame', { x: i }), sx = w / pw, sy = h / ph
  if (!Array.isArray(strings)) throw new Error('第 ' + (i + 1) + ' 帧没有画出来')
  c.setTransform(1, 0, 0, 1, 0, 0)
  c.fillStyle = '#fff'; c.fillRect(0, 0, w, h)
  c.setTransform(sx, 0, 0, -sy, 0, h)
  paint(c, readOps(X.opsCount()), strings, Math.max(sx, sy))
}

/// 录 MP4，返回字节
export async function recordVideo(onProgress) {
  if (!canRecord()) throw new Error('这个浏览器不支持视频编码（WebCodecs），请用新版的 Chrome、Edge，或 Windows 版 GeoSketch')
  const info = call('videoBegin')
  if (!info) throw new Error('没有会动的对象：先把线上、圆上、曲线上的点或滑块加进运动控制台')
  const { frames, fps, w, h } = info
  try {
    const config = await pickConfig(w, h, fps)
    const chunks = []
    let description = null, failure = null
    const enc = new VideoEncoder({
      output: (chunk, meta) => {
        if (meta?.decoderConfig?.description && !description) description = new Uint8Array(meta.decoderConfig.description.slice ? meta.decoderConfig.description.slice(0) : meta.decoderConfig.description)
        const b = new Uint8Array(chunk.byteLength); chunk.copyTo(b)
        chunks.push({ data: b, key: chunk.type === 'key' })
      },
      error: e => { failure = e },
    })
    enc.configure(config)
    const cv = new OffscreenCanvas(w, h), c = cv.getContext('2d', { alpha: false })
    for (let i = 0; i < frames; i++) {
      if (failure) throw failure
      drawFrame(c, info, i)
      const frame = new VideoFrame(cv, { timestamp: Math.round(i * 1e6 / fps), duration: Math.round(1e6 / fps) })
      enc.encode(frame, { keyFrame: i % (fps * 2) === 0 })
      frame.close()
      // 编码器积压太多时等一等，顺便让界面刷新
      while (enc.encodeQueueSize > 4) await new Promise(r => setTimeout(r, 1))
      if (i % 5 === 0) {
        if (onProgress && onProgress(i / frames) === false) { enc.close(); throw new Error('已取消') }
        await new Promise(r => setTimeout(r, 0))
      }
    }
    await enc.flush()
    enc.close()
    if (failure) throw failure
    if (!description) throw new Error('编码器没有给出 H.264 的参数')
    onProgress?.(1)
    return mux(chunks, description, w, h, fps)
  } finally {
    call('videoEnd')
  }
}

async function pickConfig(w, h, fps) {
  const bitrate = Math.max(4e6, Math.round(w * h * fps * 0.25))
  // High → Main → Baseline；级别按大小选
  const level = w * h > 2097152 ? '33' : w * h > 921600 ? '28' : '1f'
  for (const profile of ['6400', '4d00', '4200']) {
    const config = { codec: 'avc1.' + profile + level, width: w, height: h, bitrate, framerate: fps, avc: { format: 'avc' }, latencyMode: 'quality' }
    try { if ((await VideoEncoder.isConfigSupported(config)).supported) return config } catch {}
  }
  throw new Error('这台电脑上的浏览器不能编码 H.264 视频')
}

// ---------- MP4 封装 ----------

export function mux(chunks, avcC, w, h, fps) {
  function u32(n) { return [(n >>> 24) & 255, (n >>> 16) & 255, (n >>> 8) & 255, n & 255] }
  function u16(n) { return [(n >>> 8) & 255, n & 255] }
  function str(s) { return [...s].map(c => c.charCodeAt(0)) }
  function box(type, ...parts) {
    const body = parts.flatMap(p => p instanceof Uint8Array ? Array.from(p) : p)
    return [...u32(body.length + 8), ...str(type), ...body]
  }
  const full = (v, f) => [v, ...u32(f).slice(1)]
  const matrix = [...u32(0x10000), ...u32(0), ...u32(0), ...u32(0), ...u32(0x10000), ...u32(0), ...u32(0), ...u32(0), ...u32(0x40000000)]
  const n = chunks.length, ms = Math.round(n * 1000 / fps)
  const sizes = chunks.map(c => c.data.length)
  const sync = chunks.map((c, i) => c.key ? i + 1 : 0).filter(i => i)
  const ftyp = box('ftyp', str('isom'), u32(512), str('isom'), str('iso2'), str('avc1'), str('mp41'))
  const moov = offset => box('moov',
    box('mvhd', full(0, 0), u32(0), u32(0), u32(1000), u32(ms), u32(0x10000), u16(0x100), new Array(10).fill(0), matrix, new Array(24).fill(0), u32(2)),
    box('trak',
      box('tkhd', full(0, 3), u32(0), u32(0), u32(1), u32(0), u32(ms), new Array(8).fill(0), u16(0), u16(0), u16(0), u16(0), matrix, u32(w << 16), u32(h << 16)),
      box('mdia',
        box('mdhd', full(0, 0), u32(0), u32(0), u32(fps), u32(n), u16(0x55c4), u16(0)),
        box('hdlr', full(0, 0), u32(0), str('vide'), new Array(12).fill(0), str('VideoHandler'), [0]),
        box('minf',
          box('vmhd', full(0, 1), u16(0), u16(0), u16(0), u16(0)),
          box('dinf', box('dref', full(0, 0), u32(1), box('url ', full(0, 1)))),
          box('stbl',
            box('stsd', full(0, 0), u32(1),
              box('avc1', new Array(6).fill(0), u16(1), u16(0), u16(0), new Array(12).fill(0), u16(w), u16(h),
                u32(0x480000), u32(0x480000), u32(0), u16(1), new Array(32).fill(0), u16(0x18), u16(0xffff),
                box('avcC', avcC))),
            box('stts', full(0, 0), u32(1), u32(n), u32(1)),
            box('stss', full(0, 0), u32(sync.length), sync.flatMap(u32)),
            box('stsc', full(0, 0), u32(1), u32(1), u32(n), u32(1)),
            box('stsz', full(0, 0), u32(0), u32(n), sizes.flatMap(u32)),
            box('stco', full(0, 0), u32(1), u32(offset)))))))
  const dataLen = sizes.reduce((a, b) => a + b, 0)
  const head = moov(0).length   // moov 的长度和偏移量的数值无关
  const offset = ftyp.length + head + 8
  const out = new Uint8Array(offset + dataLen)
  out.set(ftyp, 0)
  out.set(moov(offset), ftyp.length)
  out.set([...u32(dataLen + 8), ...str('mdat')], ftyp.length + head)
  let p = offset
  for (const c of chunks) { out.set(c.data, p); p += c.data.length }
  return out
}
