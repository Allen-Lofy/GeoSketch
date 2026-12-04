import Foundation
import GeoKernel

/// 取景和程序能查出来的版面问题。Mac 版、Windows 版（网页内核）、MCP 共用
@MainActor
enum FigureChecks {
    /// 全部内容正好放得下的视图。文字的大小不随缩放变，所以来回算几次
    static func fitting(_ e: EditorModel, padding: CGFloat = 50, maxScale: Double = 100, including extra: [Vec2] = []) -> ViewState? {
        func fit(_ more: [Vec2]) -> ViewState? {
            SketchRenderer.fittingView(for: e.sketch, geometry: e.geometry, size: e.viewSize, padding: padding, including: extra + more)
                .map { ViewState(center: $0.center, scale: min($0.scale, maxScale)) }
        }
        guard var v = fit([]) else { return nil }
        for _ in 0..<4 {
            let vp = Viewport(v, size: e.viewSize)
            let corners = e.sketch.objects.filter { $0.kind == .text && !$0.hidden }.flatMap { o -> [Vec2] in
                guard let r = SketchRenderer.labelRect(o, geometry: e.geometry, viewport: vp, context: e.evalContext, layout: [:]) else { return [] }
                return [vp.toWorld(CGPoint(x: r.minX, y: r.minY)), vp.toWorld(CGPoint(x: r.maxX, y: r.maxY))]
            }
            guard !corners.isEmpty, let w = fit(corners) else { break }
            v = w
        }
        return v
    }

    /// 取景时还要看到的位置：函数、参数曲线有限的定义域里的样子；有无限长的坐标轴或函数时，原点周围
    static func framing(_ s: Sketch, _ g: [UUID: Geometry]) -> [Vec2] {
        var out: [Vec2] = [], wide = false
        for o in s.objects where !o.hidden {
            switch g[o.id] {
            case .axes?:
                if case .axes(let a) = o.definition, a.showXAxis && !a.xFinite || a.showYAxis && !a.yFinite { wide = true }
            case .function(let f)?:
                guard let a = f.tMin, let b = f.tMax, b > a else { wide = true; continue }
                let pts = (0...120).compactMap { f.point(at: a + (b - a) * Double($0) / 120) }
                // 有渐近线的不全收进来
                let ys = pts.map(\.y).sorted()
                guard ys.count > 8 else { continue }
                let lo = ys[ys.count / 20], hi = ys[ys.count - 1 - ys.count / 20], m = max(1, hi - lo)
                out += pts.filter { $0.y > lo - m && $0.y < hi + m }
            default: break
            }
        }
        if wide { out += [Vec2(-4, -3), Vec2(4, 3)] }
        return out
    }

    /// 互相压住的标签
    static func labelClashes(_ e: EditorModel) -> [String] {
        var boxes: [(String, CGRect)] = [], out: [String] = []
        for o in e.sketch.objects where !o.hidden && (o.label.visible || o.kind == .text) && o.kind != .axes {
            guard let r = SketchRenderer.labelRect(o, geometry: e.geometry, viewport: e.viewport, context: e.evalContext, layout: e.labelLayout) else { continue }
            let q = r.insetBy(dx: 1, dy: 1)
            for (n, b) in boxes where b.intersects(q) { out.append("\(o.name) 与 \(n)") }
            boxes.append((o.name, q))
        }
        return out
    }

    /// 压在图形上的文本
    static func textOverlaps(_ e: EditorModel) -> [String] {
        var marks: [CGPoint] = []
        let vp = e.viewport
        func add(_ p: Vec2) { marks.append(vp.toScreen(p)) }
        func line(_ a: Vec2, _ b: Vec2) { for i in 0...60 { add(a + (b - a) * (Double(i) / 60)) } }
        for o in e.sketch.objects where !o.hidden {
            switch e.geometry[o.id] {
            case .point(let p)? where o.style.showDot: add(p)
            case .line(let l)? where l.kind.isFinite: line(l.p, l.q)
            case .circle(let c, let r)?: for i in 0..<90 { add(c + Vec2(cos(Double(i) * .pi / 45), sin(Double(i) * .pi / 45)) * r) }
            case .arc(let a)?: for i in 0...40 { add(a.point(at: a.start + a.sweep * Double(i) / 40)) }
            case .solid(let g)?: g.segments.forEach { line($0.a, $0.b) }
            case .function(let f)?:
                if let a = f.tMin, let b = f.tMax, b > a { for i in 0...120 { if let p = f.point(at: a + (b - a) * Double(i) / 120) { add(p) } } }
            case .conic(let k)? where k.kind == .ellipse: k.samples(in: .zero, .zero, count: 90).flatMap { $0 }.forEach(add)
            default: break
            }
        }
        return e.sketch.objects.filter { $0.kind == .text && !$0.hidden }.compactMap { o in
            guard let r = SketchRenderer.labelRect(o, geometry: e.geometry, viewport: vp, context: e.evalContext, layout: e.labelLayout) else { return nil }
            return marks.contains { r.insetBy(dx: 1, dy: 1).contains($0) } ? o.name : nil
        }
    }
}
