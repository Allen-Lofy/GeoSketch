import AppKit
import GeoKernel

/// 一帧一帧地走动画（录视频用）：Mac 的 AnimationRecorder（AVFoundation）和网页版、Windows 版（WebCodecs）共用
@MainActor
enum AnimationPlayback {
    struct Options {
        var fps = 30
        /// 存成动图（GIF）：帧率只能是 100 的约数
        var gif = false
        /// 从时间轴的开头录
        var fromStart = true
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

    struct Failure: LocalizedError, CustomStringConvertible { let description: String }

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
    static func player(_ s: Sketch, size: CGSize, ids: Set<UUID>, options: Options) -> EditorModel {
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

    /// 动图的帧率：每帧的时长是 1/100 秒的整数倍
    static let gifRates = [10, 20, 25]
    static func gifDelay(_ fps: Int) -> Int { max(2, Int((100 / Double(max(1, fps))).rounded())) }

    /// 视频的像素大小：宽高取偶数（H.264 的要求），最长边不超过 3840
    static func pixelSize(_ size: CGSize, scale: CGFloat) -> (w: Int, h: Int) {
        var k = max(0.5, scale)
        if max(size.width, size.height) * k > 3840 { k = 3840 / max(size.width, size.height) }
        func even(_ v: CGFloat) -> Int { max(2, Int((v / 2).rounded()) * 2) }
        return (even(size.width * k), even(size.height * k))
    }

    /// 一帧：和画布一样（底色、图形、标注、痕迹），没有选中和悬停的高亮
    static func draw(_ e: EditorModel, background: RGBA, size: CGSize, in ctx: CGContext) {
        // 白色以外的底色照画；白色也画成白色（视频没有透明）
        ctx.setFillColor(background.a < 0.01 ? CGColor.white : background.cgColor)
        ctx.fill(CGRect(origin: .zero, size: size))
        let r = SketchRenderer(sketch: e.sketch, geometry: e.geometry, viewport: e.viewport,
                               showInk: e.showInk, showButtons: e.settings.value.exportButtons, layout: e.labelLayout)
        r.draw(in: ctx)
        e.drawOverlay(in: ctx)
    }
}
