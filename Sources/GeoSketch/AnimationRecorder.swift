import AppKit
import AVFoundation
import GeoKernel

/// 把动画录成 MP4（H.264）或 GIF。不录屏：按固定的帧率一帧一帧地走动画、用画板自己的绘制代码画，所以清楚、不掉帧。
/// App 的“导出动画”和 MCP 的 export_animation 共用
@MainActor
enum AnimationRecorder {
    typealias Options = AnimationPlayback.Options
    typealias Failure = AnimationPlayback.Failure
    static var maxSeconds: Double { AnimationPlayback.maxSeconds }
    static func defaultObjects(_ s: Sketch) -> Set<UUID> { AnimationPlayback.defaultObjects(s) }
    static func naturalDuration(_ s: Sketch, size: CGSize, options: Options) -> Double { AnimationPlayback.naturalDuration(s, size: size, options: options) }

    /// 开头、1/3、2/3、结尾四帧拼成 2×2 的图（给 AI 看动得对不对）
    /// 三维场景的四帧
    static func frameSheet(_ clip: SpaceClip, seconds: Double) -> Data? {
        let size = clip.size, k = min(1, 560 / max(size.width, size.height)), pad: CGFloat = 6
        let cell = CGSize(width: (size.width * k).rounded(), height: (size.height * k).rounded())
        guard let ctx = CGContext(data: nil, width: Int(cell.width * 2 + pad), height: Int(cell.height * 2 + pad), bitsPerComponent: 8, bytesPerRow: 0,
                                  space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        for i in 0..<4 {
            ctx.saveGState()
            ctx.translateBy(x: CGFloat(i % 2) * (cell.width + pad), y: CGFloat(1 - i / 2) * (cell.height + pad))
            ctx.clip(to: CGRect(origin: .zero, size: cell))
            ctx.scaleBy(x: k, y: k)
            clip.draw(at: seconds * Double(i) / 3, in: ctx)
            ctx.restoreGState()
        }
        return ctx.makeImage().flatMap { NSBitmapImageRep(cgImage: $0).representation(using: .png, properties: [:]) }
    }

    static func frameSheet(_ s: Sketch, size: CGSize, options: Options, seconds: Double) -> Data? {
        let ids = options.objects ?? defaultObjects(s)
        guard !ids.isEmpty else { return nil }
        let k = min(1, 560 / max(size.width, size.height))
        let cell = CGSize(width: (size.width * k).rounded(), height: (size.height * k).rounded())
        let pad: CGFloat = 6
        let w = Int(cell.width * 2 + pad), h = Int(cell.height * 2 + pad)
        guard let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        ctx.setFillColor(CGColor(gray: 0.6, alpha: 1)); ctx.fill(CGRect(x: 0, y: 0, width: w, height: h))
        let e = AnimationPlayback.player(s, size: size, ids: ids, options: options)
        defer { e.stopAllAnimations() }
        let dt = 1.0 / 30
        var t = 0.0
        for (i, target) in [0, seconds / 3, seconds * 2 / 3, seconds].enumerated() {
            while t + dt <= target + 1e-9 { e.recordingStep(dt: dt); t += dt }
            ctx.saveGState()
            let x = CGFloat(i % 2) * (cell.width + pad), y = CGFloat(1 - i / 2) * (cell.height + pad)
            ctx.translateBy(x: x, y: y)
            ctx.clip(to: CGRect(origin: .zero, size: cell))
            ctx.scaleBy(x: k, y: k)
            AnimationPlayback.draw(e, background: s.background, size: size, in: ctx)
            ctx.restoreGState()
        }
        guard let img = ctx.makeImage() else { return nil }
        return NSBitmapImageRep(cgImage: img).representation(using: .png, properties: [:])
    }

    /// 录二维画板，按 options.gif 存成 GIF 或 MP4。size：画面大小（点），画面的范围是 sketch.view。progress 返回 false 时中止
    @discardableResult
    static func record(_ s: Sketch, size: CGSize, to url: URL, options: Options,
                       progress: (Double) -> Bool = { _ in true }) async throws -> (frames: Int, seconds: Double, pixels: CGSize) {
        let ids = options.objects ?? defaultObjects(s)
        guard !ids.isEmpty else { throw Failure(description: "没有会动的对象：先把线上、圆上、曲线上的点或滑块加进运动控制台") }
        let e = AnimationPlayback.player(s, size: size, ids: ids, options: options)
        defer { e.stopAllAnimations() }
        return try await write(size: size, seconds: options.seconds ?? naturalDuration(s, size: size, options: options), to: url, options: options, progress: progress) { i, dt, ctx in
            if i > 0 { e.recordingStep(dt: dt) }
            AnimationPlayback.draw(e, background: s.background, size: size, in: ctx)
        }
    }

    /// 录三维场景
    @discardableResult
    static func record(_ clip: SpaceClip, to url: URL, options: Options,
                       progress: (Double) -> Bool = { _ in true }) async throws -> (frames: Int, seconds: Double, pixels: CGSize) {
        try await write(size: clip.size, seconds: options.seconds ?? clip.length, to: url, options: options, progress: progress) { i, dt, ctx in
            clip.draw(at: Double(i) * dt, in: ctx)
        }
    }

    /// frame：画第 i 帧（两帧隔 dt 秒），坐标以点为单位、原点在左下
    private static func write(size: CGSize, seconds: Double, to url: URL, options: Options, progress: (Double) -> Bool,
                              frame: (Int, Double, CGContext) -> Void) async throws -> (frames: Int, seconds: Double, pixels: CGSize) {
        let seconds = min(maxSeconds, max(0.1, seconds))
        let (w, h) = AnimationPlayback.pixelSize(size, scale: options.scale)
        return options.gif ? try await writeGIF(size: size, w, h, seconds: seconds, to: url, options: options, progress: progress, frame: frame)
                           : try await writeMP4(size: size, w, h, seconds: seconds, to: url, options: options, progress: progress, frame: frame)
    }

    private static func writeGIF(size: CGSize, _ w: Int, _ h: Int, seconds: Double, to url: URL, options: Options, progress: (Double) -> Bool,
                                 frame: (Int, Double, CGContext) -> Void) async throws -> (frames: Int, seconds: Double, pixels: CGSize) {
        let delay = AnimationPlayback.gifDelay(options.fps), dt = Double(delay) / 100
        let frames = max(1, Int((seconds / dt).rounded()))
        var gif = GIFEncoder(width: w, height: h, delay: delay), pixels = [UInt8](repeating: 0, count: w * h * 4)
        for i in 0..<frames {
            try pixels.withUnsafeMutableBytes { b in
                guard let ctx = CGContext(data: b.baseAddress, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4,
                                          space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
                else { throw Failure(description: "内存不够") }
                ctx.scaleBy(x: CGFloat(w) / size.width, y: CGFloat(h) / size.height)
                frame(i, dt, ctx)
            }
            gif.add(pixels)
            if i % 5 == 0 {
                guard progress(Double(i) / Double(frames)) else { throw Failure(description: "已取消") }
                await Task.yield()
            }
        }
        try Data(gif.finish()).write(to: url, options: .atomic)
        _ = progress(1)
        return (frames, Double(frames) * dt, CGSize(width: w, height: h))
    }

    private static func writeMP4(size: CGSize, _ w: Int, _ h: Int, seconds: Double, to url: URL, options: Options, progress: (Double) -> Bool,
                                 frame: (Int, Double, CGContext) -> Void) async throws -> (frames: Int, seconds: Double, pixels: CGSize) {
        let fps = min(120, max(1, options.fps))
        let frames = max(1, Int((seconds * Double(fps)).rounded()))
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

        let dt = 1.0 / Double(fps)
        for i in 0..<frames {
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
                frame(i, dt, ctx)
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

}
