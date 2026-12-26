import AppKit
import Testing
import GeoKernel
@testable import GeoSketch

/// 动画时圆上的点（包括旋转出来、恰好落在圆上的点）：标签跟着点绕圆转，一直在圆外，不撞圆、不跳边
@MainActor
@Suite struct LabelFollowTests {
    @Test func rotatedPointLabelFollowsCircle() throws {
        // A 离圆心 1.002：和文件里常见的一样，差一点点在圆上
        var s = Sketch(objects: try ConstructionScript.parse("""
            t = slider(0.8, 0, 6.2832, 0, -3, 2.5)
            O = point(0, 0)
            A = point(1.002, 0) [hidden]
            c = circleRadius(O, "1")
            P = rotate(A, O, "t*180/pi") [color=red]
            r = segment(O, P)
            """))
        for i in s.objects.indices where s.objects[i].kind == .point { s.objects[i].label.auto = true }
        s.view = ViewState(center: .zero, scale: 120)
        let size = CGSize(width: 800, height: 600)
        guard let ti = s.objects.firstIndex(where: { $0.name == "t" }), let pid = s.objects.first(where: { $0.name == "P" })?.id,
              let oid = s.objects.first(where: { $0.name == "O" })?.id else { Issue.record(); return }
        var dirs: [UUID: Vec2] = [:], previous: [UUID: Vec2]? = nil
        var lastBox: CGPoint?
        for k in 0...180 {
            let t = 0.8 + Double(k) / 180 * 2 * .pi
            s.objects[ti].definition = .slider(value: t.truncatingRemainder(dividingBy: 2 * .pi), min: 0, max: 6.2832, step: 0, x: -3, y: 2.5)
            let g = Solver.solve(s).geometry, vp = Viewport(s.view, size: size)
            let ctx = EvalContext.of(s, geometry: g)
            let layout = SketchRenderer.autoLayout(sketch: s, geometry: g, viewport: vp, context: ctx, showHidden: false, previous: previous, directions: &dirs)
            previous = dirs
            guard let P = s.objects.first(where: { $0.id == pid }), let rect = SketchRenderer.labelRect(P, geometry: g, viewport: vp, context: ctx, layout: layout),
                  case .point(let o)? = g[oid] else { Issue.record(); return }
            let c = vp.toScreen(o), mid = CGPoint(x: rect.midX, y: rect.midY)
            // 标签中心在圆外（半径 120 像素）
            #expect(hypot(mid.x - c.x, mid.y - c.y) > 124, "第 \(k) 步标签压到圆了")
            // 在圆的正外侧附近：标签中心相对点的方向和法线夹角不大
            if let pg = g[pid]?.asPoint {
                let q = vp.toScreen(pg), n = CGPoint(x: q.x - c.x, y: q.y - c.y), d = CGPoint(x: mid.x - q.x, y: mid.y - q.y)
                let cosA = (n.x * d.x + n.y * d.y) / max(1e-9, hypot(n.x, n.y) * hypot(d.x, d.y))
                if k > 20 { #expect(cosA > 0.7, "第 \(k) 步标签没在圆外正对着的方向") }
            }
            // 相邻两步标签移动的距离不超过点移动的距离太多（不跳边）
            if let l = lastBox { #expect(hypot(mid.x - l.x, mid.y - l.y) < 12, "第 \(k) 步标签跳了") }
            lastBox = mid
        }
    }

    /// AI 画的函数图：标签不压曲线、坐标轴和别的标签；定义域离原点很远、很宽时也在曲线旁边、右上那一段
    @Test func scriptedFunctionLabels() throws {
        for (script, names) in [
            ("ax = axes()\nf = function(\"x^2\", xMin=-2, xMax=2) [label=\"y=x^2\"]\ng = function(\"x+2\", xMin=-3, xMax=3) [label=\"y=x+2\"]\nB = intersection(f, g, 1)", ["f", "g"]),
            ("ax = axes()\nf = function(\"abs(x^2-4)\", xMin=-3.2, xMax=3.2) [label=\"y=|x^2-4|\"]\ng = function(\"2\", xMin=-4, xMax=4) [label=\"y=k\"]", ["f", "g"]),
            ("ax = axes()\nf = function(\"0.5x\", xMin=0, xMax=100) [label=\"y=0.5x\"]", ["f"]),
            ("ax = axes()\nf = function(\"0.1*(x-14)^2+2\", xMin=8, xMax=20) [label=\"y=g(x)\"]", ["f"]),
        ] {
            var s = Sketch(objects: try ConstructionScript.parse(script))
            s.placeLabels(script: script)
            guard case .flat(let e) = FigureBatch.Figure(s, size: CGSize(width: 640, height: 460), style: "plain", settings: SettingsStore.shared) else { Issue.record(); return }
            #expect(FigureChecks.labelClashes(e).isEmpty)
            for n in names {
                guard let o = e.sketch.objects.first(where: { $0.name == n }), case .function(let f)? = e.geometry[o.id], let lo = f.tMin, let hi = f.tMax,
                      let r = SketchRenderer.labelRect(o, geometry: e.geometry, viewport: e.viewport, context: e.evalContext, layout: e.labelLayout) else { Issue.record("\(n)"); continue }
                for m in names {
                    guard let c = e.sketch.objects.first(where: { $0.name == m }), case .function(let h)? = e.geometry[c.id] else { continue }
                    for k in 0...2000 where h.tMin != nil {
                        let q = e.viewport.toScreen(h.point(at: h.tMin! + (h.tMax! - h.tMin!) * Double(k) / 2000)!)
                        if r.insetBy(dx: 1, dy: 1).contains(q) { Issue.record("\(n) 的标签压在 \(m) 上"); break }
                    }
                }
                let far = (0...400).map { k -> Double in
                    let q = e.viewport.toScreen(f.point(at: lo + (hi - lo) * Double(k) / 400)!)
                    return hypot(max(r.minX - q.x, 0, q.x - r.maxX), max(r.minY - q.y, 0, q.y - r.maxY))
                }.min()!
                #expect(far < 30, "\(n) 的标签离曲线太远")
                if hi > 10 { #expect(r.midX > e.viewport.toScreen(Vec2((lo + hi) / 2, 0)).x, "\(n) 的标签应在右半段") }
            }
        }
    }
}
