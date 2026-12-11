import AppKit
import AVFoundation
import GeoKernel

/// 把动画录成 MP4（H.264）。不录屏：按固定的帧率一帧一帧地走动画、用画板自己的绘制代码画，所以清楚、不掉帧。
/// App 的“导出动画”和 MCP 的 export_animation 共用
@MainActor
enum AnimationRecorder {
    typealias Options = AnimationPlayback.Options
    typealias Failure = AnimationPlayback.Failure
    static var maxSeconds: Double { AnimationPlayback.maxSeconds }
    static func defaultObjects(_ s: Sketch) -> Set<UUID> { AnimationPlayback.defaultObjects(s) }
    static func naturalDuration(_ s: Sketch, size: CGSize, options: Options) -> Double { AnimationPlayback.naturalDuration(s, size: size, options: options) }

    /// 开头、1/3、2/3、结尾四帧拼成 2×2 的图（给 AI 看动得对不对）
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

    /// 录制。size：画面大小（点），画面的范围是 sketch.view。progress 返回 false 时中止
    @discardableResult
    static func record(_ s: Sketch, size: CGSize, to url: URL, options: Options,
                       progress: (Double) -> Bool = { _ in true }) async throws -> (frames: Int, seconds: Double, pixels: CGSize) {
        let ids = options.objects ?? defaultObjects(s)
        guard !ids.isEmpty else { throw Failure(description: "没有会动的对象：先把线上、圆上、曲线上的点或滑块加进运动控制台") }
        let fps = min(120, max(1, options.fps))
        let seconds = min(maxSeconds, max(0.1, options.seconds ?? naturalDuration(s, size: size, options: options)))
        let frames = max(1, Int((seconds * Double(fps)).rounded()))
        let (w, h) = AnimationPlayback.pixelSize(size, scale: options.scale)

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

        let e = AnimationPlayback.player(s, size: size, ids: ids, options: options)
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
                AnimationPlayback.draw(e, background: background, size: size, in: ctx)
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
