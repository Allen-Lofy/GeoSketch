import AppKit
import AVFoundation
import GeoKernel

/// 把动画录成 MP4（H.264）。不录屏：按固定的帧率一帧一帧地走动画、用画板自己的绘制代码画，所以清楚、不掉帧。
/// App 的“导出动画”和 MCP 的 export_animation 共用
@MainActor
enum AnimationRecorder {
    struct Options {
        var fps = 30
        /// nil：播放一遍（每个动画都按“只播放一次”走，最慢的那个停下为止，最多 60 秒）
        var seconds: Double?
        /// 像素 = 画面大小 × scale
        var scale: CGFloat = 2
        /// 让哪些对象动；nil 为运动控制台里的全部（控制台是空的就是所有能动的）
        var objects: Set<UUID>?
        /// 留痕迹的点
        var traced: Set<UUID> = []
        /// 整体速度倍数（控制台的 ×0.25…×4）
        var rate: Double = 1
    }

    struct Failure: Error, CustomStringConvertible { let description: String }

    /// 最长录多久
    static let maxSeconds = 120.0

    /// 默认让哪些对象动
    static func defaultObjects(_ s: Sketch) -> Set<UUID> {
        let members = s.objects.filter { $0.animation != nil }
        let list = members.isEmpty ? s.objects : members
        return Set(list.filter { canAnimate($0) }.map(\.id))
    }

    static func canAnimate(_ o: GeoObject) -> Bool {
        switch o.definition {
        case .slider, .pointOnLine, .pointOnCircle, .pointOnCurve, .solidEdgePoint, .solidSurfacePoint: return true
        default: return false
        }
    }

    /// 一个只在内存里、不连画布的编辑器：用它走动画
    private static func player(_ s: Sketch, size: CGSize, ids: Set<UUID>, options: Options) -> EditorModel {
        let e = EditorModel(document: SketchDocument(sketch: s))
        e.viewSize = size
        e.animationClock = { _ in }      // 不要定时器：帧由这里推进
        e.animationRate = options.rate
        for id in options.traced where e.sketch.contains(id) { e.toggleTrace(id) }
        e.startAnimations(ids)
        return e
    }

    /// 播放一遍要多久（秒）
    static func naturalDuration(_ s: Sketch, size: CGSize, options: Options) -> Double {
        let ids = options.objects ?? defaultObjects(s)
        guard !ids.isEmpty else { return 0 }
        var once = s
        for id in ids { var a = once[id]?.animation ?? AnimationSpec(); a.once = true; once[id]?.animation = a }
        let e = player(once, size: size, ids: ids, options: options)
        let dt = 1.0 / Double(max(1, options.fps))
        var t = 0.0
        while !e.animating.isEmpty, t < maxSeconds {
            e.recordingStep(dt: dt)
            t += dt
        }
        e.stopAllAnimations()
        return min(maxSeconds, max(t, dt))
    }

    /// 录制。size：画面大小（点），画面的范围是 sketch.view。progress 返回 false 时中止
    @discardableResult
    static func record(_ s: Sketch, size: CGSize, to url: URL, options: Options,
                       progress: (Double) -> Bool = { _ in true }) async throws -> (frames: Int, seconds: Double, pixels: CGSize) {
        let ids = options.objects ?? defaultObjects(s)
        guard !ids.isEmpty else { throw Failure(description: "没有会动的对象：先把线上、圆上、曲线上的点或滑块加进运动控制台") }
        let fps = min(120, max(1, options.fps))
        let seconds = min(maxSeconds, max(0.1, options.seconds ?? naturalDuration(s, size: size, options: options)))
        let frames = max(1, Int((seconds * Double(fps)).rounded()))
        // H.264 要偶数的宽高
        func even(_ v: CGFloat) -> Int { max(2, Int((v / 2).rounded()) * 2) }
        var scale = max(0.5, options.scale)
        if max(size.width, size.height) * scale > 3840 { scale = 3840 / max(size.width, size.height) }
        let w = even(size.width * scale), h = even(size.height * scale)

        if FileManager.default.fileExists(atPath: url.path) { try FileManager.default.removeItem(at: url) }
        let writer = try AVAssetWriter(outputURL: url, fileType: .mp4)
        let input = AVAssetWriterInput(mediaType: .video, outputSettings: [
            AVVideoCodecKey: AVVideoCodecType.h264,
            AVVideoWidthKey: w, AVVideoHeightKey: h,
            AVVideoCompressionPropertiesKey: [
                // 线条图：码率给足，边缘不糊
                AVVideoAverageBitRateKey: max(4_000_000, Int(Double(w * h * fps) * 0.25)),
                AVVideoProfileLevelKey: AVVideoProfileLevelH264HighAutoLevel,
                AVVideoMaxKeyFrameIntervalKey: fps * 2,
            ] as [String: Any],
        ])
        input.expectsMediaDataInRealTime = false
        let adaptor = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: input, sourcePixelBufferAttributes: [
            kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
            kCVPixelBufferWidthKey as String: w, kCVPixelBufferHeightKey as String: h,
        ])
        guard writer.canAdd(input) else { throw Failure(description: "无法写入 MP4") }
        writer.add(input)
        guard writer.startWriting() else { throw Failure(description: writer.error?.localizedDescription ?? "无法写入 MP4") }
        writer.startSession(atSourceTime: .zero)

        let e = player(s, size: size, ids: ids, options: options)
        defer { e.stopAllAnimations() }
        let dt = 1.0 / Double(fps)
        let background = s.background
        for i in 0..<frames {
            if i > 0 { e.recordingStep(dt: dt) }
            while !input.isReadyForMoreMediaData { try await Task.sleep(nanoseconds: 2_000_000) }
            guard let pool = adaptor.pixelBufferPool else { throw Failure(description: writer.error?.localizedDescription ?? "无法写入 MP4") }
            var buffer: CVPixelBuffer?
            CVPixelBufferPoolCreatePixelBuffer(nil, pool, &buffer)
            guard let buffer else { throw Failure(description: "内存不够") }
            CVPixelBufferLockBaseAddress(buffer, [])
            if let ctx = CGContext(data: CVPixelBufferGetBaseAddress(buffer), width: w, height: h, bitsPerComponent: 8,
                                   bytesPerRow: CVPixelBufferGetBytesPerRow(buffer), space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                   bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue) {
                ctx.scaleBy(x: CGFloat(w) / size.width, y: CGFloat(h) / size.height)
                draw(e, background: background, size: size, in: ctx)
            }
            CVPixelBufferUnlockBaseAddress(buffer, [])
            guard adaptor.append(buffer, withPresentationTime: CMTime(value: CMTimeValue(i), timescale: CMTimeScale(fps))) else {
                throw Failure(description: writer.error?.localizedDescription ?? "写入第 \(i + 1) 帧失败")
            }
            if i % 10 == 0 {
                guard progress(Double(i) / Double(frames)) else {
                    writer.cancelWriting()
                    try? FileManager.default.removeItem(at: url)
                    throw Failure(description: "已取消")
                }
                await Task.yield()
            }
        }
        input.markAsFinished()
        await writer.finishWriting()
        guard writer.status == .completed else { throw Failure(description: writer.error?.localizedDescription ?? "MP4 没有写完") }
        _ = progress(1)
        return (frames, Double(frames) / Double(fps), CGSize(width: w, height: h))
    }

    /// 一帧：和画布一样（底色、图形、标注、痕迹），没有选中和悬停的高亮
    static func draw(_ e: EditorModel, background: RGBA, size: CGSize, in ctx: CGContext) {
        // 白色以外的底色照画；白色也画成白色（视频没有透明）
        ctx.setFillColor(background.a < 0.01 ? CGColor.white : background.cgColor)
        ctx.fill(CGRect(origin: .zero, size: size))
        let r = SketchRenderer(sketch: e.sketch, geometry: e.geometry, viewport: e.viewport, layout: e.labelLayout)
        r.draw(in: ctx)
        e.drawOverlay(in: ctx)
    }
}
