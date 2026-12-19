import Foundation
import AppKit
import GeoKernel

@MainActor
enum TemplateThumbnail {
    /// 缩略图：先按画布的比例（文字是正常字号）摆好整张图，再把整个画面连同文字等比缩进缩略图，
    /// 文字和图形的比例接近画布上的样子，不会出现“图缩小了、字还是原来那么大”而挤成一团、被截断。
    static func layout(_ sketch: Sketch, size: CGSize) -> (sketch: Sketch, geometry: [UUID: Geometry], viewport: Viewport, scale: CGFloat) {
        let geo = Solver.evaluate(sketch)
        let pad: CGFloat = 16
        var s = sketch
        let fit = SketchRenderer.fittingView(for: sketch, geometry: geo, size: size, padding: 34)
        let center = fit?.center ?? .zero

        // 内容范围只算有限的对象 + 所有文字和标注（无限长的直线、坐标轴、函数图像会延伸到画布边缘，不算）
        var finite = s
        finite.objects = s.objects.filter { obj in
            switch geo[obj.id] {
            case .axes?, .function?, .implicit?: return false
            case .line(let l)?: return l.kind.isFinite
            default: return true
            }
        }
        /// 按画布比例摆好时，内容（含文字）的范围和缩进缩略图需要的倍数
        func fitted(_ sk: Sketch) -> (Viewport, CGFloat)? {
            let big = Viewport(ViewState(center: center, scale: 50), size: CGSize(width: size.width * 8, height: size.height * 8))
            var fin = sk
            fin.objects = sk.objects.filter { o in finite.objects.contains { $0.id == o.id } }
            guard let b = SketchRenderer(sketch: fin, geometry: geo, viewport: big).contentBounds(),
                  b.width > 1, b.height > 1, !b.isInfinite else { return nil }
            // 最多放大到 1.25 倍，小图里的字不会被放得太大
            let k = min((size.width - 2 * pad) / b.width, (size.height - 2 * pad) / b.height, 1.25)
            let mid = big.toWorld(CGPoint(x: b.midX, y: b.midY))
            return (Viewport(ViewState(center: mid, scale: 50), size: CGSize(width: size.width / k, height: size.height / k)), k)
        }
        /// 点、线等对象的名字（A、B、C 这种短标签）放大 f 倍，离点的距离也一起放大
        func enlargeNames(_ f: Double) -> Sketch {
            var t = sketch
            for i in t.objects.indices where t.objects[i].kind != .text {
                t.objects[i].label.fontSize *= f
                t.objects[i].label.offset = t.objects[i].label.offset * f
            }
            return t
        }

        var vp: Viewport
        var k: CGFloat = 1
        // 整张图（含长段文字）按画布比例等比缩进缩略图；
        // 缩得太狠时，点和线的名字按不低于 0.8 倍显示，免得小到看不清（迭代几次，把放大后的标签也算进范围）
        if var l = fitted(s) {
            var f = 1.0                                   // 短标签的放大倍数
            for _ in 0..<3 where Double(l.1) * f < 0.79 {
                f = 0.8 / Double(l.1)                     // 让 f × 缩小倍数 ≈ 0.8
                s = enlargeNames(f)
                guard let l2 = fitted(s) else { break }
                l = l2
            }
            vp = l.0; k = l.1
        } else {
            // 只有坐标轴之类：按原来的方式适配
            s.view = fit ?? ViewState(center: .zero, scale: 30)
            vp = Viewport(s.view, size: size)
        }
        s.view = ViewState(center: vp.center, scale: vp.scale)
        return (s, geo, vp, k)
    }
}
