import AppKit
import GeoKernel

/// 开发用：渲染宣传视频（用 App 自己的渲染器逐帧画，管道送给 ffmpeg 编码）
///
///     GeoSketch --render-video <输出目录> [--scenes 0,1,2] [--fps 60]
///     GeoSketch --render-stills <输出目录> <场景:秒,场景:秒,…>
///
/// 逻辑画布 960×540，按 2 倍输出 1920×1080。
@MainActor
enum VideoTool {
    static let logical = CGSize(width: 960, height: 540)
    static let scale: CGFloat = 2

    static func runIfRequested() {
        let args = CommandLine.arguments
        if let i = args.firstIndex(of: "--render-video"), i + 1 < args.count {
            let out = URL(fileURLWithPath: args[i + 1])
            let only = CompareTool.value(args, "--scenes").map { Set($0.split(separator: ",").compactMap { Int($0) }) }
            let fps = CompareTool.value(args, "--fps").flatMap(Int.init) ?? 60
            do { try renderVideo(out, only: only, fps: fps); exit(0) } catch {
                FileHandle.standardError.write(Data("错误：\(error)\n".utf8)); exit(1)
            }
        }
        if let i = args.firstIndex(of: "--render-stills"), i + 2 < args.count {
            let out = URL(fileURLWithPath: args[i + 1])
            try? FileManager.default.createDirectory(at: out, withIntermediateDirectories: true)
            let scenes = VideoScenes.all()
            for item in args[i + 2].split(separator: ",") {
                let p = item.split(separator: ":")
                guard p.count == 2, let si = Int(p[0]), let t = Double(p[1]), si < scenes.count else { continue }
                let img = render(scenes[si], t: t)
                let rep = NSBitmapImageRep(cgImage: img)
                try? rep.representation(using: .png, properties: [:])?
                    .write(to: out.appendingPathComponent("s\(si)-\(String(format: "%05.2f", t)).png"))
            }
            exit(0)
        }
    }

    // MARK: - 帧

    struct Caption {
        var text: String
        var start: Double
        var end: Double
    }

    struct Frame {
        var sketch: Sketch
        /// 按名字：画出的进度 0…1（线逐渐画出、圆逐渐画满、点弹出）
        var reveal: [String: Double] = [:]
        /// 按名字：不透明度
        var opacity: [String: Double] = [:]
        /// 光标（世界坐标）与是否按下
        var cursor: (Vec2, Bool)?
        /// 在图形之后、字幕之前绘制（逻辑坐标，y 向上）
        var overlay: ((CGContext) -> Void)?
        /// 在图形之前绘制
        var underlay: ((CGContext) -> Void)?
    }

    struct Scene {
        var title: String          // 左上角的小标题，空串不显示
        var duration: Double
        var captions: [Caption]
        /// 字幕放在顶部（画面底部有重要内容时）
        var captionTop = false
        /// 小标题在这个时刻淡出（例如结尾卡片前）
        var titleEnd: Double? = nil
        var frame: (Double) -> Frame
    }

    // MARK: - 渲染

    static func render(_ scene: Scene, t: Double) -> CGImage {
        let w = Int(logical.width * scale), h = Int(logical.height * scale)
        let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4,
                            space: CGColorSpace(name: CGColorSpace.sRGB)!,
                            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        draw(scene, t: t, in: ctx)
        return ctx.makeImage()!
    }

    static func draw(_ scene: Scene, t: Double, in ctx: CGContext) {
        let previous = NSGraphicsContext.current
        NSGraphicsContext.current = NSGraphicsContext(cgContext: ctx, flipped: false)
        defer { NSGraphicsContext.current = previous }
        ctx.saveGState()
        ctx.scaleBy(x: scale, y: scale)
        ctx.setFillColor(CGColor(gray: 1, alpha: 1))
        ctx.fill(CGRect(origin: .zero, size: logical))

        let f = scene.frame(t)
        f.underlay?(ctx)
        var sketch = f.sketch
        let ids = Dictionary(sketch.objects.map { ($0.name, $0.id) }, uniquingKeysWith: { a, _ in a })
        // 点弹出：改点的大小
        for (name, r) in f.reveal {
            guard let id = ids[name], let o = sketch[id], o.kind == .point else { continue }
            sketch[id]?.style.pointSize = o.style.pointSize * easeOutBack(r)
        }
        var geometry = Solver.solve(sketch).geometry
        let vp = Viewport(sketch.view, size: logical)
        var opacity: [UUID: Double] = [:]
        for (name, a) in f.opacity { if let id = ids[name] { opacity[id] = a } }
        for (name, r) in f.reveal {
            guard let id = ids[name], let g = geometry[id] else { continue }
            if r <= 0 { opacity[id] = 0; continue }
            if sketch[id]?.kind == .point {
                opacity[id] = min(1, (opacity[id] ?? 1) * min(1, r * 3))
            } else {
                geometry[id] = trim(g, r, vp)
                if sketch[id]?.kind == .text || sketch[id]?.kind == .polygon || sketch[id]?.kind == .solid {
                    opacity[id] = (opacity[id] ?? 1) * r
                }
            }
        }
        var r = SketchRenderer(sketch: sketch, geometry: geometry, viewport: vp)
        r.opacity = opacity
        r.draw(in: ctx)
        f.overlay?(ctx)
        if let (p, pressed) = f.cursor { drawCursor(at: vp.toScreen(p), pressed: pressed, in: ctx) }
        drawChrome(scene, t: t, in: ctx)
        ctx.restoreGState()
    }

    /// 画出一部分
    static func trim(_ g: Geometry, _ r: Double, _ vp: Viewport) -> Geometry {
        let r = min(1, max(0, r))
        if r >= 1 { return g }
        switch g {
        case .line(let l):
            if l.kind.isFinite { return .line(LineGeom(p: l.p, q: l.p + (l.q - l.p) * r, kind: l.kind)) }
            guard let (a, b) = l.clipped(to: vp.worldMin, vp.worldMax) else { return g }
            return .line(LineGeom(p: a, q: a + (b - a) * r, kind: .segment))
        case .circle(let c, let rad):
            return .arc(ArcGeom(center: c, radius: rad, start: .pi / 2, sweep: max(1e-6, 2 * .pi * r), sector: false))
        case .arc(var a):
            a.sweep = max(1e-6, a.sweep * r)
            return .arc(a)
        case .angle(var a):
            a.sweep *= r
            return .angle(a)
        case .function(var f) where f.isGraph:
            let lo = max(vp.worldMin.x, f.tMin ?? -.infinity), hi = min(vp.worldMax.x, f.tMax ?? .infinity)
            f.tMin = lo
            f.tMax = lo + (hi - lo) * r
            return .function(f)
        case .conic(let k):
            return .polyline(truncate(k.samples(in: vp.worldMin, vp.worldMax, count: 600), r))
        case .polyline(let runs):
            return .polyline(truncate(runs, r))
        default:
            return g
        }
    }

    static func truncate(_ runs: [[Vec2]], _ r: Double) -> [[Vec2]] {
        let total = runs.reduce(0) { $0 + $1.count }
        var left = Int(Double(total) * r)
        var out: [[Vec2]] = []
        for run in runs where left > 1 {
            out.append(Array(run.prefix(left)))
            left -= run.count
        }
        return out
    }

    // MARK: - 字幕、小标题、光标

    nonisolated(unsafe) static let accent = CGColor(srgbRed: 0.18, green: 0.45, blue: 0.95, alpha: 1)
    nonisolated(unsafe) static let ink = CGColor(srgbRed: 0.13, green: 0.15, blue: 0.2, alpha: 1)

    nonisolated static func font(_ size: CGFloat, _ weight: NSFont.Weight = .regular) -> NSFont {
        let name: String
        switch weight {
        case .semibold, .bold, .heavy: name = "PingFangSC-Semibold"
        case .medium: name = "PingFangSC-Medium"
        default: name = "PingFangSC-Regular"
        }
        return NSFont(name: name, size: size) ?? NSFont.systemFont(ofSize: size, weight: weight)
    }

    /// 文字（逻辑坐标，基线左端或中心）
    @discardableResult
    static func text(_ s: String, at p: CGPoint, size: CGFloat, weight: NSFont.Weight = .regular, color: CGColor = ink,
                     alpha: Double = 1, center: Bool = false, mono: Bool = false) -> CGSize {
        let f = mono ? (NSFont(name: "Menlo", size: size) ?? .monospacedSystemFont(ofSize: size, weight: .regular)) : font(size, weight)
        let c = NSColor(cgColor: color)!.withAlphaComponent(CGFloat(alpha) * (NSColor(cgColor: color)!.alphaComponent))
        let a = NSAttributedString(string: s, attributes: [.font: f, .foregroundColor: c])
        let sz = a.size()
        a.draw(at: CGPoint(x: center ? p.x - sz.width / 2 : p.x, y: p.y))
        return sz
    }

    static func fade(_ t: Double, _ start: Double, _ end: Double, _ d: Double = 0.35) -> Double {
        min(1, max(0, min((t - start) / d, (end - t) / d)))
    }

    static func drawChrome(_ scene: Scene, t: Double, in ctx: CGContext) {
        // 场景小标题
        if !scene.title.isEmpty {
            let a = fade(t, 0.2, scene.titleEnd ?? (scene.duration - 0.2))
            ctx.setFillColor(accent.copy(alpha: 0.12 * a)!)
            let sz = NSAttributedString(string: scene.title, attributes: [.font: font(13, .semibold)]).size()
            let rect = CGRect(x: 24, y: logical.height - 44, width: sz.width + 22, height: 26)
            ctx.addPath(CGPath(roundedRect: rect, cornerWidth: 13, cornerHeight: 13, transform: nil))
            ctx.fillPath()
            text(scene.title, at: CGPoint(x: rect.minX + 11, y: rect.minY + 5), size: 13, weight: .semibold, color: accent, alpha: a)
        }
        // 字幕：底部居中，半透明白底
        for c in scene.captions where t >= c.start && t <= c.end {
            let a = fade(t, c.start, c.end)
            let attr = NSAttributedString(string: c.text, attributes: [.font: font(19, .medium)])
            let sz = attr.size()
            let y: CGFloat = scene.captionTop ? logical.height - sz.height - 36 : 22
            let rect = CGRect(x: (logical.width - sz.width) / 2 - 16, y: y, width: sz.width + 32, height: sz.height + 14)
            ctx.setFillColor(CGColor(srgbRed: 1, green: 1, blue: 1, alpha: 0.86 * a))
            ctx.addPath(CGPath(roundedRect: rect, cornerWidth: 10, cornerHeight: 10, transform: nil))
            ctx.fillPath()
            text(c.text, at: CGPoint(x: logical.width / 2, y: rect.minY + 7), size: 19, weight: .medium, alpha: a, center: true)
        }
        // 场景首尾淡入淡出（白场）
        let edge = min(1, max(0, min(t / 0.3, (scene.duration - t) / 0.3)))
        if edge < 1 {
            ctx.setFillColor(CGColor(gray: 1, alpha: 1 - edge))
            ctx.fill(CGRect(origin: .zero, size: logical))
        }
    }

    /// macOS 风格箭头光标；按下时外面一圈涟漪
    static func drawCursor(at p: CGPoint, pressed: Bool, in ctx: CGContext) {
        ctx.saveGState()
        if pressed {
            ctx.setFillColor(accent.copy(alpha: 0.22)!)
            ctx.fillEllipse(in: CGRect(x: p.x - 13, y: p.y - 13, width: 26, height: 26))
        }
        let pts: [CGPoint] = [(0, 0), (0, -17), (4, -13), (7, -20), (10, -19), (7, -12), (12, -12)].map { CGPoint(x: p.x + $0.0, y: p.y + $0.1) }
        ctx.addLines(between: pts); ctx.closePath()
        ctx.setFillColor(CGColor(gray: 0, alpha: 1))
        ctx.setStrokeColor(CGColor(gray: 1, alpha: 1))
        ctx.setLineWidth(1.4)
        ctx.setLineJoin(.round)
        ctx.drawPath(using: .fillStroke)
        ctx.restoreGState()
    }

    // MARK: - 缓动

    static func clamp(_ x: Double) -> Double { min(1, max(0, x)) }
    static func ease(_ x: Double) -> Double { let t = clamp(x); return t < 0.5 ? 4 * t * t * t : 1 - pow(-2 * t + 2, 3) / 2 }
    static func easeOutBack(_ x: Double) -> Double {
        let t = clamp(x), c1 = 1.70158, c3 = c1 + 1
        return 1 + c3 * pow(t - 1, 3) + c1 * pow(t - 1, 2)
    }
    /// t 在 [a, b] 上的缓动进度
    static func seg(_ t: Double, _ a: Double, _ b: Double) -> Double { ease((t - a) / (b - a)) }
    static func lin(_ t: Double, _ a: Double, _ b: Double) -> Double { clamp((t - a) / (b - a)) }

    // MARK: - 编码

    static func renderVideo(_ out: URL, only: Set<Int>?, fps: Int) throws {
        try FileManager.default.createDirectory(at: out, withIntermediateDirectories: true)
        let scenes = VideoScenes.all()
        var list = ""
        var srt: [String] = []
        var offset = 0.0
        var n = 1
        for (i, scene) in scenes.enumerated() {
            let file = out.appendingPathComponent(String(format: "scene%02d.mp4", i))
            if only == nil || only!.contains(i) {
                try encode(scene, to: file, fps: fps)
                print("scene \(i) 完成：\(scene.duration)s")
            }
            list += "file '\(file.lastPathComponent)'\n"
            for c in scene.captions {
                srt.append("\(n)\n\(srtTime(offset + c.start)) --> \(srtTime(offset + c.end))\n\(c.text)\n")
                n += 1
            }
            offset += scene.duration
        }
        try list.write(to: out.appendingPathComponent("list.txt"), atomically: true, encoding: .utf8)
        try srt.joined(separator: "\n").write(to: out.appendingPathComponent("GeoSketch.srt"), atomically: true, encoding: .utf8)
        if only == nil {
            let p = Process()
            p.executableURL = URL(fileURLWithPath: "/opt/homebrew/bin/ffmpeg")
            p.currentDirectoryURL = out
            p.arguments = ["-y", "-loglevel", "error", "-f", "concat", "-safe", "0", "-i", "list.txt", "-c", "copy",
                           "-movflags", "+faststart", "GeoSketch.mp4"]
            try p.run(); p.waitUntilExit()
            print("合成：\(out.appendingPathComponent("GeoSketch.mp4").path)，共 \(offset) 秒")
        }
    }

    static func srtTime(_ t: Double) -> String {
        let ms = Int((t * 1000).rounded())
        return String(format: "%02d:%02d:%02d,%03d", ms / 3_600_000, ms / 60_000 % 60, ms / 1000 % 60, ms % 1000)
    }

    static func encode(_ scene: Scene, to file: URL, fps: Int) throws {
        let w = Int(logical.width * scale), h = Int(logical.height * scale)
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/opt/homebrew/bin/ffmpeg")
        p.arguments = ["-y", "-loglevel", "error", "-f", "rawvideo", "-pix_fmt", "rgba", "-s", "\(w)x\(h)", "-r", "\(fps)",
                       "-i", "-", "-c:v", "libx264", "-preset", "medium", "-crf", "17", "-pix_fmt", "yuv420p",
                       "-movflags", "+faststart", file.path]
        let pipe = Pipe()
        p.standardInput = pipe
        try p.run()
        let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4,
                            space: CGColorSpace(name: CGColorSpace.sRGB)!,
                            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        let frames = Int((scene.duration * Double(fps)).rounded())
        for i in 0..<frames {
            autoreleasepool {
                ctx.clear(CGRect(x: 0, y: 0, width: w, height: h))
                draw(scene, t: Double(i) / Double(fps), in: ctx)
                // 位图内存第一行就是图像顶部，和 rawvideo 的顺序一致
                pipe.fileHandleForWriting.write(Data(bytes: ctx.data!, count: w * h * 4))
            }
        }
        try pipe.fileHandleForWriting.close()
        p.waitUntilExit()
    }
}
