import AppKit
import GeoKernel

// MCP 录动画：录之前要准备的、给模型看的四帧。Mac 版和 Windows 版（网页内核）共用，写成视频文件各平台自己做

extension HelperTool {
    /// 准备好要录的动画
    @MainActor
    struct Film {
        var path: String, size: CGSize, options: AnimationPlayback.Options, sketch: Sketch, clip: SpaceClip?, objects: [String]

        func reply(seconds: Double, pixels: CGSize) -> [String: Any] {
            var out: [String: Any] = ["seconds": seconds, "fps": options.fps, "size": [Int(pixels.width), Int(pixels.height)], "objects": objects]
            let sheet = clip.map { AnimationPlayback.sheet($0, seconds: seconds) } ?? AnimationPlayback.sheet(sketch, size: size, options: options, seconds: seconds)
            if let sheet { out["sheet"] = sheet.base64EncodedString() }
            return out
        }
    }

    @MainActor
    static func film(_ req: [String: Any]) throws -> Film {
        guard let raw = req["sketch"], JSONSerialization.isValidJSONObject(raw),
              var s = try? JSONDecoder().decode(Sketch.self, from: JSONSerialization.data(withJSONObject: raw)) else { throw Failure(message: "图形数据读不出来") }
        guard let path = req["output"] as? String else { throw Failure(message: "缺少输出路径") }
        let w = min(3840, max(100, number(req["width"]) ?? 800)), h = min(3840, max(100, number(req["height"]) ?? 560))
        let size = CGSize(width: w, height: h)
        var o = AnimationPlayback.Options()
        o.gif = req["gif"] as? Bool ?? false
        o.fps = Int(min(60, max(1, number(req["fps"]) ?? (o.gif ? 20 : 30))))
        o.scale = min(4, max(0.25, number(req["scale"]) ?? (o.gif ? 1 : 2)))
        o.seconds = number(req["seconds"]).map { min(120, max(0.1, $0)) }
        if s.space != nil {
            let e = SpaceEditorModel(document: SketchDocument(sketch: s))
            e.viewSize = size
            if e.tracks.isEmpty { e.addTrack(nil) }
            if req["keepView"] as? Bool != true {
                e.zoomToFit()
                // 转起来占的地方比静止时大
                if e.tracks.contains(where: { $0.target == nil }) { var v = e.scene.view; v.scale *= 0.8; e.setView(v) }
            }
            return Film(path: path, size: size, options: o, sketch: s, clip: SpaceClip(e), objects: e.tracks.map { e.trackName($0) })
        }
        s.ensureAxisLines()
        if req["keepView"] as? Bool != true {
            let g = Solver.evaluate(s)
            if let fit = SketchRenderer.fittingView(for: s, geometry: g, size: size, padding: 50, including: FigureChecks.framing(s, g)) { s.view = fit }
        }
        func ids(_ key: String) -> Set<UUID>? {
            guard let names = req[key] as? [String] else { return nil }
            return Set(names.compactMap { n in s.objects.first { $0.name == n }?.id })
        }
        o.objects = ids("objects")
        o.traced = ids("trace") ?? []
        let objects = o.objects ?? AnimationPlayback.defaultObjects(s)
        return Film(path: path, size: size, options: o, sketch: s, clip: nil, objects: s.objects.filter { objects.contains($0.id) }.map(\.name))
    }
}

extension AnimationPlayback {
    /// 开头、1/3、2/3、结尾四帧拼成 2×2 的图（给 AI 看动得对不对）。step：画第 i 格
    private static func sheet(_ size: CGSize, _ step: (Int, CGContext) -> Void) -> Data? {
        let k = min(1, 560 / max(size.width, size.height)), pad: CGFloat = 6
        let cell = CGSize(width: (size.width * k).rounded(), height: (size.height * k).rounded()), all = CGSize(width: cell.width * 2 + pad, height: cell.height * 2 + pad)
        let ctx = FigureBatch.context(Int(all.width), Int(all.height))
        ctx.setFillColor(CGColor(srgbRed: 0.6, green: 0.6, blue: 0.6, alpha: 1))
        ctx.fill(CGRect(origin: .zero, size: all))
        for i in 0..<4 {
            ctx.saveGState()
            ctx.translateBy(x: CGFloat(i % 2) * (cell.width + pad), y: CGFloat(1 - i / 2) * (cell.height + pad))
            ctx.clip(to: CGRect(origin: .zero, size: cell))
            ctx.scaleBy(x: k, y: k)
            step(i, ctx)
            ctx.restoreGState()
        }
        return ctx.makeImage().flatMap(FigureBatch.encode)
    }

    static func sheet(_ clip: SpaceClip, seconds: Double) -> Data? {
        sheet(clip.size) { i, ctx in clip.draw(at: seconds * Double(i) / 3, in: ctx) }
    }

    static func sheet(_ s: Sketch, size: CGSize, options: Options, seconds: Double) -> Data? {
        let ids = options.objects ?? defaultObjects(s)
        guard !ids.isEmpty else { return nil }
        let e = player(s, size: size, ids: ids, options: options), dt = 1.0 / 30
        defer { e.stopAllAnimations() }
        var t = 0.0
        return sheet(size) { i, ctx in
            while t + dt <= seconds * Double(i) / 3 + 1e-9 { e.recordingStep(dt: dt); t += dt }
            draw(e, background: s.background, size: size, in: ctx)
        }
    }
}
