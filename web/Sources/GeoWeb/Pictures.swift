// Windows 版 MCP 的识图和录动画：打开图片、认字、写视频由桌面程序做（windows/Kernel.cs），算法和 Mac 版共用
import AppKit
import GeoKernel
import GeoMCP

/// 打开图片，请求是 JSON。返回字节数：前 8 个是宽、高，后面是 RGBA；负数是出错，内容是 {"error"}
@_extern(wasm, module: "geo", name: "decode") func hostDecode(_ p: UnsafePointer<UInt8>?, _ n: Int32) -> Int32
/// 认字，返回 JSON：{"words": [{"t", "x", "y"}], "error"}，位置是字的中心，像素，从左上角算
@_extern(wasm, module: "geo", name: "words") func hostWords(_ p: UnsafePointer<UInt8>?, _ w: Int32, _ h: Int32) -> Int32
/// 写视频。0 开始（文字是 JSON）1 一帧 2 写完 3 不要了。返回出错文字的字节数
@_extern(wasm, module: "geo", name: "movie") func hostMovie(_ op: Int32, _ ops: UnsafePointer<Double>?, _ n: Int32, _ s: UnsafePointer<UInt8>?, _ sn: Int32) -> Int32

extension FigureBatch {
    static func context(_ w: Int, _ h: Int) -> CGContext {
        let c = CGContext(width: max(1, w), height: max(1, h))
        c.setFillColor(.white)
        c.fill(CGRect(x: 0, y: 0, width: Double(c.width), height: Double(c.height)))
        return c
    }
    static func encode(_ i: CGImage) -> Data? {
        let c = CGContext(), size = CGSize(width: i.width, height: i.height)
        c.draw(i, in: CGRect(origin: .zero, size: size))
        return Exporter.rasterize(c, size, scale: 1)
    }
    static func text(_ s: String, at p: CGPoint, size: CGFloat, color: CGColor, centered: Bool = false, in c: CGContext) {
        c.text(s, size: size, style: 1, color: color, at: CGPoint(x: p.x - (centered ? WebText.measure(s, size, 1).width / 2 : 0), y: p.y))
    }
    static func picture(_ px: [UInt8], _ w: Int, _ h: Int) -> CGImage? { CGImage(pixels: px, width: w, height: h) }

    static func open(path: String, page: Int?) throws -> (CGImage, Data?) {
        let name = path.split(whereSeparator: { $0 == "/" || $0 == "\\" }).last.map(String.init) ?? path
        let q = try JSONSerialization.data(withJSONObject: ["path": path, "page": page ?? 1, "long": 2600] as [String: Any])
        let n = withBytes(String(decoding: q, as: UTF8.self), hostDecode), b = takeBytes(abs(n))
        guard n > 8 else {
            let why = (try? JSONSerialization.jsonObject(with: Data(b)) as? [String: Any])?["error"] as? String
            throw Failure(message: why.map { $0.replacingOccurrences(of: "{name}", with: name) } ?? "\(name) 不是图片")
        }
        func u32(_ i: Int) -> Int { Int(b[i]) | Int(b[i + 1]) << 8 | Int(b[i + 2]) << 16 | Int(b[i + 3]) << 24 }
        let image = CGImage(pixels: Array(b[8...]), width: u32(0), height: u32(4))
        // GeoSketch 导出的 PNG 里带着图形数据
        return (whitened(image), name.lowercased().hasSuffix(".png") ? try? mcpRead(path) : nil)
    }

    // MARK: 缩放、去阴影

    /// 横竖分开缩放，三角形的权重（缩小时取平均，放大时线性插值）
    static func resize(_ g: [Float], _ w: Int, _ h: Int, to W: Int, _ H: Int) -> [Float] {
        func weights(_ n: Int, _ N: Int) -> [(from: Int, w: [Float])] {
            let k = Double(n) / Double(N), reach = max(1, k)
            return (0..<N).map { i in
                let c = (Double(i) + 0.5) * k - 0.5, a = max(0, Int((c - reach).rounded(.up))), b = min(n - 1, Int((c + reach).rounded(.down)))
                guard a <= b else { return (min(n - 1, max(0, Int(c.rounded()))), [1]) }
                let v = (a...b).map { max(0, 1 - abs(Double($0) - c) / reach) }, sum = v.reduce(0, +)
                return sum > 0 ? (a, v.map { Float($0 / sum) }) : (min(n - 1, max(0, Int(c.rounded()))), [1])
            }
        }
        let xs = weights(w, W), ys = weights(h, H)
        var mid = [Float](repeating: 0, count: W * h), out = [Float](repeating: 0, count: W * H)
        g.withUnsafeBufferPointer { g in
            for y in 0..<h { for x in 0..<W { var s: Float = 0; let (a, v) = xs[x]; for (j, k) in v.enumerated() { s += g[y * w + a + j] * k }; mid[y * W + x] = s } }
        }
        for y in 0..<H {
            let (a, v) = ys[y]
            for (j, k) in v.enumerated() { let r = (a + j) * W; for x in 0..<W { out[y * W + x] += mid[r + x] * k } }
        }
        return out
    }
    private static func light(_ i: CGImage) -> [Float] {
        i.pixels.withUnsafeBufferPointer { p in (0..<i.width * i.height).map { 0.299 * Float(p[$0 * 4]) + 0.587 * Float(p[$0 * 4 + 1]) + 0.114 * Float(p[$0 * 4 + 2]) } }
    }
    static func gray(_ img: CGImage, _ width: Int, _ height: Int) -> [UInt8] {
        let g = light(img)
        return (width == img.width && height == img.height ? g : resize(g, img.width, img.height, to: width, height)).map { UInt8(min(255, max(0, $0.rounded()))) }
    }

    /// 拍的照片：除以附近的亮度，去掉阴影，纸变白。和 Mac 版一样，先看要不要处理
    static func whitened(_ img: CGImage) -> CGImage {
        let g = light(img), sorted = resize(g, img.width, img.height, to: 64, 64).sorted()
        guard sorted[2048] < 243, sorted[2048] > 80 else { return img }
        // 纸的亮度变化很慢：在缩小的图上取附近最亮的，再抹匀
        let k = min(1, 260 / Double(max(img.width, img.height))), w = max(1, Int(Double(img.width) * k)), h = max(1, Int(Double(img.height) * k))
        var paper = resize(g, img.width, img.height, to: w, h)
        func spread(_ v: [Float], _ r: Int, _ f: (ArraySlice<Float>) -> Float) -> [Float] {
            var a = v, b = v
            for y in 0..<h { for x in 0..<w { a[y * w + x] = f(v[(y * w + max(0, x - r))...(y * w + min(w - 1, x + r))]) } }
            for x in 0..<w {
                let column = (0..<h).map { a[$0 * w + x] }
                for y in 0..<h { b[y * w + x] = f(column[max(0, y - r)...min(h - 1, y + r)]) }
            }
            return b
        }
        paper = spread(paper, 3) { $0.max() ?? 255 }
        for _ in 0..<2 { paper = spread(paper, 5) { $0.reduce(0, +) / Float($0.count) } }
        paper = resize(paper, w, h, to: img.width, img.height)
        var px = img.pixels
        for i in 0..<img.width * img.height {
            let m = 255 / max(20, paper[i])
            for j in 0..<3 { px[i * 4 + j] = UInt8(min(255, Float(px[i * 4 + j]) * m)) }
        }
        return CGImage(pixels: px, width: img.width, height: img.height)
    }

    // MARK: 认字

    /// 认不了字的原因（这台电脑没有装文字识别）
    static var wordsTrouble: String?
    static func words(in list: [(image: CGImage, units: CGSize)]) -> [[Word]] {
        struct Reply: Decodable { struct One: Decodable { var t: String, x: Double, y: Double }; var words: [One]?, error: String? }
        return list.map { image, units in
            let n = image.pixels.withUnsafeBufferPointer { hostWords($0.baseAddress, Int32(image.width), Int32(image.height)) }
            guard let r = try? JSONDecoder().decode(Reply.self, from: Data(takeBytes(n))) else { return [] }
            if let e = r.error { wordsTrouble = e }
            return (r.words ?? []).map { ($0.t, CGPoint(x: $0.x / Double(image.width) * units.width, y: (1 - $0.y / Double(image.height)) * units.height)) }
        }
    }
}

// MARK: - 录动画

extension HelperTool {
    static func video(_ req: [String: Any]) throws -> [String: Any] {
        let f = try film(req), o = f.options, (w, h) = AnimationPlayback.pixelSize(f.size, scale: o.scale)
        let ids = f.sketch.space == nil ? o.objects ?? AnimationPlayback.defaultObjects(f.sketch) : []
        if f.clip == nil, ids.isEmpty { throw Failure(message: "没有会动的对象：先把线上、圆上、曲线上的点或滑块加进运动控制台") }
        let player = f.clip == nil ? AnimationPlayback.player(f.sketch, size: f.size, ids: ids, options: o) : nil
        defer { player?.stopAllAnimations() }
        let natural = f.clip?.length ?? AnimationPlayback.naturalDuration(f.sketch, size: f.size, options: o)
        let seconds = min(AnimationPlayback.maxSeconds, max(0.1, o.seconds ?? natural))
        /// 第 i 帧，两帧隔 dt 秒
        func frame(_ i: Int, _ dt: Double) -> CGContext {
            let c = CGContext()
            c.setFillColor(.white); c.fill(CGRect(origin: .zero, size: f.size))
            if let clip = f.clip { clip.draw(at: Double(i) * dt, in: c) }
            else if let e = player { if i > 0 { e.recordingStep(dt: dt) }; AnimationPlayback.draw(e, background: f.sketch.background, size: f.size, in: c) }
            return c
        }
        let sx = Double(w) / f.size.width, sy = Double(h) / f.size.height, dt: Double, frames: Int
        if o.gif {
            let delay = AnimationPlayback.gifDelay(o.fps)
            dt = Double(delay) / 100
            frames = max(1, Int((seconds / dt).rounded()))
            var gif = GIFEncoder(width: w, height: h, delay: delay)
            for i in 0..<frames { gif.add(frame(i, dt).pixels(w, h, sx: sx, sy: sy)) }
            do { try mcpWrite(Data(gif.finish()), to: f.path) } catch let e as MCPHost.Failure { throw Failure(message: e.text) }
        } else {
            let fps = min(120, max(1, o.fps))
            dt = 1 / Double(fps)
            frames = max(1, Int((seconds * Double(fps)).rounded()))
            func check(_ n: Int32) throws { if n > 0 { throw Failure(message: String(decoding: takeBytes(n), as: UTF8.self)) } }
            let head: [String: Any] = ["path": f.path, "w": w, "h": h, "fps": fps, "sx": sx, "sy": sy, "bitrate": max(4_000_000, Int(Double(w * h * fps) * 0.25))]
            try check(withBytes(String(decoding: JSONSerialization.data(withJSONObject: head), as: UTF8.self)) { hostMovie(0, nil, 0, $0, $1) })
            do {
                for i in 0..<frames { try check(handOver(frame(i, dt)) { hostMovie(1, $0, $1, $2, $3) }) }
                try check(hostMovie(2, nil, 0, nil, 0))
            } catch { _ = hostMovie(3, nil, 0, nil, 0); throw error }
        }
        return f.reply(seconds: Double(frames) * dt, pixels: CGSize(width: w, height: h))
    }
}
