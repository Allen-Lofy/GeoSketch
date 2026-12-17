import AppKit
import Foundation
import Testing
import GeoKernel
@testable import GeoSketch

/// 极坐标（点、方程、网格）、调和点 / 调和线、只有网格的坐标系
@MainActor struct PolarHarmonicTests {
    private func pt(_ e: EditorModel, _ n: String) -> Vec2 { e.geometry[e.id(n)]!.asPoint! }

    // MARK: 极坐标点

    @Test func polarPointFollowsOriginAndSlider() throws {
        let e = try makeEditor("""
            a = slider(30, 0, 360, 1, 0, 0)
            A = (1, 1)
            B = polarPoint(A, "2", "a")
            C = polarPoint("sqrt(2)", "45")
            """)
        #expect(pt(e, "B").distance(to: Vec2(1 + 3.0.squareRoot(), 2)) < 1e-9)
        #expect(pt(e, "C").distance(to: Vec2(1, 1)) < 1e-9)
        // 起点动，终点跟着动
        e.document.sketch[e.id("A")]!.definition = .freePoint(x: 0, y: 0)
        #expect(pt(e, "B").distance(to: Vec2(3.0.squareRoot(), 1)) < 1e-9)
        // 脚本往返
        let text = ConstructionScript.export(e.sketch.objects)
        #expect(text.contains(#"polarPoint(A, "2", "a")"#) && text.contains(#"polarPoint("sqrt(2)", "45")"#))
        #expect(ConstructionScript.export(try ConstructionScript.parse(text)) == text)
        // 属性栏改长度、方向
        e.editPolarPoint(e.id("B"), r: "3", angle: nil)
        e.editPolarPoint(e.id("B"), r: nil, angle: "90")
        #expect(pt(e, "B").distance(to: Vec2(0, 3)) < 1e-9)
        #expect(e.sketch.describe(e.sketch[e.id("B")]!).contains("从 A 出发"))
    }

    @Test func fixedSegmentWithDirection() throws {
        let e = try makeEditor("A = (1, 0)")
        e.commitFixedSegment(start: e.id("A"), length: "2", direction: EditorModel.degreesExpression("pi/3", radians: true))
        let b = try #require(e.sketch.objects.first { if case .polarPoint = $0.definition { return true }; return false })
        #expect(e.geometry[b.id]!.asPoint!.distance(to: Vec2(2, 3.0.squareRoot())) < 1e-9)
        #expect(!e.sketch.objects.contains { $0.hidden })                     // 不再建隐藏的圆
        // 不给方向：照旧是可以转的定长线段
        e.commitFixedSegment(start: e.id("A"), length: "2", direction: "  ")
        #expect(e.sketch.objects.contains { if case .pointOnCircle = $0.definition { return true }; return false })
    }

    @Test func freePointPolarFields() throws {
        let e = try makeEditor("P = (0, 2)")
        let pc = try #require(e.polarCoordinates(of: e.id("P")))
        #expect(abs(pc.r - 2) < 1e-12 && abs(pc.degrees - 90) < 1e-9)
        e.setPolar(e.id("P"), r: 2, degrees: 180)
        #expect(pt(e, "P").distance(to: Vec2(-2, 0)) < 1e-9)
        #expect(e.polarCoordinates(of: e.id("P"))!.degrees == 180)
    }

    // MARK: 极坐标方程

    @Test func polarCurve() throws {
        let e = try makeEditor(#"""
            k = polar("2*cos(theta)")
            h = polar("theta", 0, 4*pi)
            q = polar("2\cos\theta ")
            """#)
        guard case .function(let f)? = e.geometry[e.id("k")] else { Issue.record(); return }
        // ρ = 2cos θ 是以 (1, 0) 为圆心、半径 1 的圆
        for t in stride(from: 0.1, to: 3.0, by: 0.37) {
            #expect(abs(try #require(f.point(at: t)).distance(to: Vec2(1, 0)) - 1) < 1e-9)
        }
        guard case .function(let g)? = e.geometry[e.id("h")] else { Issue.record(); return }
        #expect(g.tMax == 4 * .pi && abs(g.point(at: 2 * .pi)!.x - 2 * .pi) < 1e-9)      // 阿基米德螺线
        guard case .function(let q)? = e.geometry[e.id("q")] else { Issue.record(); return }
        #expect(q.point(at: 1)!.distance(to: f.point(at: 1)!) < 1e-12)                // LaTeX 写法也认
        let text = ConstructionScript.export(e.sketch.objects)
        #expect(text.contains(#"k = polar("2*cos(theta)")"#) && text.contains("h = polar(\"theta\", 0, 12.566"))
        #expect(e.sketch.describe(e.sketch[e.id("k")]!).contains("极坐标曲线"))
        // 曲线上的点、和直线的交点照常
        let e2 = try makeEditor("""
            k = polar("2*cos(theta)")
            P = (0, 0)
            Q = (2, 2)
            l = line(P, Q)
            X = intersection(k, l, 0)
            """)
        let x = e2.geometry[e2.id("X")]!.asPoint
        #expect(x.map { $0.distance(to: Vec2(1, 1)) < 1e-6 || $0.length < 1e-6 } == true)
        let e3 = try makeEditor("""
            k = parametric("2*cos(t)*cos(t)", "2*cos(t)*sin(t)", 0, 2*pi)
            P = (0, 0)
            Q = (2, 2)
            l = line(P, Q)
            X = intersection(k, l, 0)
            """)
        #expect(e3.geometry[e3.id("X")]?.asPoint != nil)                          // 普通参数曲线也能求交了
        let both = GeoMath.intersections(e2.geometry[e2.id("k")]!, e2.geometry[e2.id("l")]!).compactMap { $0 }
        #expect(both.contains { $0.distance(to: Vec2(1, 1)) < 1e-6 })
    }

    // MARK: 调和点、调和线

    @Test func harmonicPoint() throws {
        let e = try makeEditor("""
            A = (0, 0)
            B = (3, 0)
            C = (1, 0)
            D = harmonic(A, B, C)
            """)
        // (A, B; C, D) = −1：AC/CB = AD/DB → D = (−3, 0)
        let d = pt(e, "D")
        #expect(d.distance(to: Vec2(-3, 0)) < 1e-9)
        let ac = 1.0, cb = 2.0, ad = d.distance(to: Vec2(0, 0)), db = d.distance(to: Vec2(3, 0))
        #expect(abs(ac / cb - ad / db) < 1e-9)
        // C 是中点：无穷远，不画
        e.document.sketch[e.id("C")]!.definition = .freePoint(x: 1.5, y: 0)
        #expect(e.geometry[e.id("D")] == .undefined)
        #expect(ConstructionScript.export(e.sketch.objects).contains("D = harmonic(A, B, C)"))
    }

    @Test func harmonicLine() throws {
        let e = try makeEditor("""
            O = (1, 1)
            P = (3, 1)
            Q = (1, 3)
            R = (2, 2)
            a = line(O, P)
            b = line(O, Q)
            c = line(O, R)
            d = harmonicLine(a, b, c)
            """)
        // x 轴、y 轴方向、y = x 方向的第四调和线是 y = −x 方向，过 (1, 1)
        guard case .line(let l)? = e.geometry[e.id("d")] else { Issue.record(); return }
        #expect(abs(l.direction.normalized.cross(Vec2(1, -1).normalized)) < 1e-9)
        #expect(abs((l.p - Vec2(1, 1)).cross(l.direction.normalized)) < 1e-9)
        // 三条平行线 y = 0、y = 3、y = 1 → y = −3
        let p = try makeEditor("""
            A = (0, 0)
            B = (1, 0)
            C = (0, 3)
            D = (1, 3)
            E = (0, 1)
            F = (1, 1)
            a = line(A, B)
            b = line(C, D)
            c = line(E, F)
            d = harmonicLine(a, b, c)
            """)
        guard case .line(let m)? = p.geometry[p.id("d")] else { Issue.record(); return }
        #expect(abs(m.p.y + 3) < 1e-9 && abs(m.direction.y) < 1e-12)
    }

    @Test func harmonicTool() throws {
        let e = try makeEditor("A = (0, 0)\nB = (3, 0)\nC = (1, 0)")
        e.tool = .harmonic
        for n in ["A", "B", "C"] {
            let w = pt(e, n)
            e.mouseDown(at: e.point(w.x, w.y), clickCount: 1, shift: false, panning: false)
            e.mouseUp(at: e.point(w.x, w.y))
        }
        let d = try #require(e.sketch.objects.last)
        #expect(d.definition == .harmonicPoint(a: e.id("A"), b: e.id("B"), c: e.id("C")))
        #expect(e.geometry[d.id]!.asPoint!.distance(to: Vec2(-3, 0)) < 1e-9)
        // 三条直线
        let f = try makeEditor("O = (0, 0)\nP = (4, 0)\nQ = (0, 4)\nR = (4, 4)\na = line(O, P)\nb = line(O, Q)\nc = line(O, R)")
        f.tool = .harmonic
        for w in [Vec2(3, 0), Vec2(0, 3), Vec2(3, 3)] {
            f.mouseDown(at: f.point(w.x, w.y), clickCount: 1, shift: false, panning: false)
            f.mouseUp(at: f.point(w.x, w.y))
        }
        guard case .harmonicLine? = f.sketch.objects.last?.definition else { Issue.record("没有作出调和线"); return }
    }

    // MARK: 网格、极坐标系

    @Test func templatesAndPolarGrid() throws {
        let grid = BuiltinTemplates.all.first { $0.name == "网格（无坐标轴）" }
        let polar = BuiltinTemplates.all.first { $0.name == "极坐标系" }
        guard case .axes(let g)? = grid?.objects.first?.definition, case .axes(let p)? = polar?.objects.first?.definition else {
            Issue.record("缺少模板"); return
        }
        #expect(g.showGrid && !g.showXAxis && !g.showYAxis && !g.polar)
        #expect(p.polar && p.showXAxis && !p.showYAxis)
        let e = try makeEditor("")
        let vp = e.viewport
        let gp = try #require(AxesPlan.make(g, style: Style(color: .gray), viewport: vp))
        #expect(gp.axes.isEmpty && !gp.majorGrid.isEmpty && gp.texts.isEmpty)       // 只有网格
        let pp = try #require(AxesPlan.make(p, style: Style(color: .gray), viewport: vp))
        #expect(pp.circles.count == 4 && pp.majorGrid.count == 12 && pp.minorGrid.count == 12)        // 半径 4：4 个圆
        #expect(pp.axes.count == 1 && pp.texts.contains { $0.latex == "\\frac{\\pi}{6}" } && pp.texts.contains { $0.latex == "\\pi" })
        #expect(pp.frame != nil)                                                         // 导出时只裁这张极坐标纸
        // 平移画面：角度标注相对极点的位置不变（原来会跟着画面变）
        var moved = vp
        moved.center = moved.center + Vec2(1.3, -0.7)
        let pm = try #require(AxesPlan.make(p, style: Style(color: .gray), viewport: moved))
        let o1 = vp.toScreen(.zero), o2 = moved.toScreen(.zero)
        let rel1 = pp.texts.map { CGPoint(x: $0.origin.x - o1.x, y: $0.origin.y - o1.y) }
        let rel2 = pm.texts.map { CGPoint(x: $0.origin.x - o2.x, y: $0.origin.y - o2.y) }
        #expect(rel1.count == rel2.count && zip(rel1, rel2).allSatisfy { hypot($0.x - $1.x, $0.y - $1.y) < 1e-6 })
        // y 轴可以打开
        var py = p
        py.showYAxis = true
        let yp = try #require(AxesPlan.make(py, style: Style(color: .gray), viewport: vp))
        #expect(yp.axes.count == 2 && yp.arrows.count == 2 && yp.texts.contains { $0.latex == "y" })
        #expect(pp.axes.first?.a == o1)
        #expect(yp.axes.first?.a == e.point(-4, 0) && yp.axes.last?.a == e.point(0, -4))
        #expect(yp.ticks.count == 16 && yp.texts.filter { $0.latex == "-4" }.count == 2)
        #expect(yp.ticks.allSatisfy { $0.b.x >= $0.a.x && $0.b.y >= $0.a.y })
        // 脚本、TikZ
        let objs = try ConstructionScript.parse("ax = axes(polar=true, yAxis=false)")
        guard case .axes(let s)? = objs.first?.definition else { Issue.record(); return }
        #expect(s.polar && ConstructionScript.export(objs).contains("polar=true"))
        let t = try makeEditor("ax = axes(polar=true, yAxis=false)")
        let r = SketchRenderer(sketch: t.sketch, geometry: t.geometry, viewport: t.viewport)
        let code = TikZExporter(sketch: t.sketch, geometry: t.geometry, viewport: t.viewport, rect: TikZExporter.exportRect(r)!).export().code
        #expect(code.contains("circle[radius=1]") && code.contains("circle[radius=5]") && !code.contains("circle[radius=6]"))
        #expect(AxesPlan.angleLabel(4) == "\\frac{2\\pi}{3}" && AxesPlan.angleLabel(6) == "\\pi")
        // 已有坐标系时插入“极坐标系”：换掉原来的，不叠两个
        let x = try makeEditor("ax = axes()\nA = (1, 1)")
        x.insertTemplate(try #require(polar))
        let all = x.sketch.objects.filter { $0.kind == .axes }
        guard all.count == 1, case .axes(let now) = all[0].definition else { Issue.record("坐标系叠了两个"); return }
        #expect(now.polar && !now.showYAxis)
    }

    @Test func polarMarqueeAndHitTesting() throws {
        let e = try makeEditor("ax = axes(polar=true, tickStep=1)")
        let id = e.id("ax")
        #expect(e.hitTest(e.point(-3, 0)) == id)
        #expect(e.hitTest(e.point(0, 5.6)) == id)
        #expect(e.hitTest(e.point(6.5, 0)) == nil)
        #expect(e.objects(in: CGRect(from: e.point(-3, -3), to: e.point(3, 3))).isEmpty)
        // 框住外圆即可，正向箭头在框外。两个方向都走真实的鼠标拖动流程。
        let a = e.point(-5, 5), b = e.point(5, -5)
        for (start, end) in [(a, b), (b, a)] {
            e.mouseDown(at: start, clickCount: 1, shift: false, panning: false)
            e.mouseDragged(to: end)
            e.mouseUp(at: end)
            #expect(e.selection == [id])
        }
        let g = try makeEditor("ax = axes(polar=true, xAxis=false, yAxis=false)")
        #expect(g.hitTest(g.point(3, 4)) == g.id("ax"))
        #expect(g.objects(in: CGRect(from: a, to: b)) == [g.id("ax")])
        g.viewSize = CGSize(width: 600, height: 400)
        #expect(g.objects(in: CGRect(x: 50, y: 2, width: 500, height: 396)) == [g.id("ax")])
        let ray = try makeEditor("ax = axes(polar=true, yAxis=false)")
        #expect(ray.hitTest(ray.point(-3, 0)) == nil)
        #expect(ray.hitTest(ray.point(3, 0)) == ray.id("ax"))
    }

    @Test func polarGridSnapping() throws {
        let e = try makeEditor("ax = axes(polar=true, yAxis=false, tickStep=1)\nA = (0.3, 2.6)")
        e.settings.value.snapAlign = false
        func drag(to w: Vec2) -> Vec2 {
            let a = e.geometry[e.id("A")]!.asPoint!
            e.mouseDown(at: e.point(a.x, a.y), clickCount: 1, shift: false, panning: false)
            e.mouseDragged(to: e.point(w.x, w.y)); e.mouseUp(at: e.point(w.x, w.y))
            return e.geometry[e.id("A")]!.asPoint!
        }
        // 靠近 ρ = 2、θ = 60° 的格点
        let node = Vec2(cos(Double.pi / 3), sin(Double.pi / 3)) * 2
        #expect(drag(to: node + Vec2(0.04, -0.03)).distance(to: node) < 1e-9)
        // 靠近 ρ = 3 的圆、不在射线上：吸到圆上
        let a = 0.37, near = Vec2(cos(a), sin(a)) * 3.05
        let p = drag(to: near)
        #expect(abs(p.length - 3) < 1e-9 && abs(atan2(p.y, p.x) - a) < 0.01)
        // 原来的方格网格不再吸附
        let q = drag(to: Vec2(1.03, 3.02))
        #expect(q.distance(to: Vec2(1, 3)) > 1e-3)
    }

    @Test func twoParametricCurvesIntersect() throws {
        let e = try makeEditor("""
            k = polar("2*cos(theta)")
            c = polar("2*sin(theta)")
            X = intersection(k, c, 0)
            Y = intersection(k, c, 1)
            """)
        // 两个圆 (x−1)² + y² = 1 与 x² + (y−1)² = 1 交于 (0, 0) 和 (1, 1)
        let pts = [e.geometry[e.id("X")]?.asPoint, e.geometry[e.id("Y")]?.asPoint].compactMap { $0 }
        #expect(pts.contains { $0.distance(to: Vec2(1, 1)) < 1e-7 })
        // 交点工具：在交叉处单击
        let f = try makeEditor("""
            k = polar("2*cos(theta)")
            c = polar("2*sin(theta)")
            """)
        f.tool = .intersection
        f.mouseDown(at: f.point(1, 1), clickCount: 1, shift: false, panning: false)
        f.mouseUp(at: f.point(1, 1))
        let x = try #require(f.sketch.objects.last)
        guard case .intersection = x.definition else { Issue.record("没有作出交点"); return }
        #expect(f.geometry[x.id]!.asPoint!.distance(to: Vec2(1, 1)) < 1e-7)
    }
}
