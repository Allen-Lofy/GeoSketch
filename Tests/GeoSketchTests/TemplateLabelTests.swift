import AppKit
import Testing
import GeoKernel
@testable import GeoSketch

/// 立体模板的标签：各种大小、各种视角下，都不压线、不互相压
@MainActor
@Suite struct TemplateLabels {
    /// 标签压到的线、别的标签
    static func collisions(_ s: Sketch, size: CGSize) -> [String] {
        let g = Solver.solve(s).geometry, vp = Viewport(s.view, size: size)
        let ctx = EvalContext.of(s, geometry: g)
        let layout = SketchRenderer.autoLayout(sketch: s, geometry: g, viewport: vp, context: ctx)
        var segs: [(CGPoint, CGPoint)] = []
        for geo in g.values {
            guard case .solid(let sg) = geo else { if case .line(let l) = geo { segs.append((vp.toScreen(l.p), vp.toScreen(l.q))) }; continue }
            segs += sg.segments.map { (vp.toScreen($0.a), vp.toScreen($0.b)) }
            for a in sg.arcs { for i in 0..<48 {
                let t = { (k: Int) -> Double in a.t0 + (a.t1 - a.t0) * Double(k) / 48 }
                segs.append((vp.toScreen(a.point(t(i))), vp.toScreen(a.point(t(i + 1)))))
            } }
        }
        var out: [String] = [], boxes: [(String, CGRect)] = []
        for o in s.objects where o.label.visible && !o.hidden {
            guard let r = SketchRenderer.labelRect(o, geometry: g, viewport: vp, context: ctx, layout: layout) else { continue }
            let b = LabelLayout.Box(x: Double(r.minX) + 1.5, y: Double(r.minY) + 1.5, w: Double(r.width) - 3, h: Double(r.height) - 3)
            if segs.contains(where: { b.length(of: Vec2(Double($0.0.x), Double($0.0.y)), Vec2(Double($0.1.x), Double($0.1.y))) > 0.5 }) { out.append("\(o.name) 压线") }
            for (n, q) in boxes where q.insetBy(dx: 1, dy: 1).intersects(r.insetBy(dx: 1, dy: 1)) { out.append("\(o.name) 压 \(n)") }
            boxes.append((o.name, r))
        }
        return out
    }

    @Test func solidTemplates() {
        for t in BuiltinTemplates.all where t.objects.contains(where: { $0.kind == .solid }) {
            for scale in [30.0, 40, 50, 70, 100] {
                var s = t.asSketch
                s.view = ViewState(center: Vec2(0, 1.5), scale: scale)
                #expect(Self.collisions(s, size: CGSize(width: 1400, height: 1200)) == [], "\(t.name) \(scale)")
            }
        }
    }

    @Test func pyramidWithExtraLines() throws {
        // 三棱锥里再连几条线
        for text in ["S = solid(pyramid, sides=3)\nM = midpoint(B, C)\nd = segment(A, M)\ne = segment(P, M)",
                     "S = solid(pyramid, sides=3)\nG = triangleCenter(A, B, C, centroid)\nh = segment(P, G)",
                     "S = solid(pyramid, sides=4)\na = segment(A, C)\nb = segment(B, D)\nO = intersection(a, b)\nh = segment(P, O)",
                     "S = solid(cuboid, width=3, depth=3, height=3)\na = segment(A, C_1)\nb = segment(B, D_1)\nc = segment(A_1, C)"] {
            for scale in [40.0, 50, 80] {
                var s = Sketch(objects: try ConstructionScript.parse(text))
                for i in s.objects.indices where s.objects[i].kind == .point { s.objects[i].label.auto = true }
                s.view = ViewState(center: Vec2(0, 1.5), scale: scale)
                #expect(Self.collisions(s, size: CGSize(width: 1400, height: 1200)) == [], "\(text) \(scale)")
            }
        }
    }

    @Test func manuallyPlacedVertexLabelStays() throws {
        var s = Sketch(objects: try ConstructionScript.parse("S = solid(pyramid, sides=3)"))
        let i = s.objects.firstIndex { $0.name == "C" }!
        s.objects[i].label.auto = false
        s.objects[i].label.offset = Vec2(33, -7)
        let g = Solver.evaluate(s), vp = Viewport(s.view, size: CGSize(width: 800, height: 600)), ctx = EvalContext.of(s, geometry: g)
        let layout = SketchRenderer.autoLayout(sketch: s, geometry: g, viewport: vp, context: ctx)
        let r = SketchRenderer.labelRect(s.objects[i], geometry: g, viewport: vp, context: ctx, layout: layout)!
        let p = vp.toScreen(g[s.objects[i].id]!.asPoint!)
        #expect(abs(r.minX - p.x - 33) < 1e-9 && abs(r.minY - p.y + 7) < 1e-9)
    }
}
