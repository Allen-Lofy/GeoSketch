import AppKit
import Foundation
import Testing
import GeoKernel
@testable import GeoSketch

/// 修剪：按交点切开，点哪段删哪段（像 AutoCAD 的 TRIM）
@MainActor struct TrimToolTests {
    private func click(_ e: EditorModel, _ x: Double, _ y: Double) {
        e.tool = .trim
        e.undoManager?.beginUndoGrouping()
        e.mouseDown(at: e.point(x, y), clickCount: 1, shift: false, panning: false)
        e.mouseUp(at: e.point(x, y))
        e.undoManager?.endUndoGrouping()
    }
    /// 看得见的线段 / 射线 / 圆弧的端点
    private func visible(_ e: EditorModel, kind: ObjectKind) -> [Geometry] {
        e.sketch.objects.filter { !$0.hidden && $0.kind == kind }.compactMap { e.geometry[$0.id] }
    }
    private func segments(_ e: EditorModel) -> [(Vec2, Vec2, LineKind)] {
        visible(e, kind: .line).compactMap { if case .line(let l) = $0 { return (l.p, l.q, l.kind) }; return nil }
    }
    private func near(_ a: Vec2, _ x: Double, _ y: Double) -> Bool { a.distance(to: Vec2(x, y)) < 1e-9 }

    private let cross = """
        A = (0, 0)
        B = (4, 0)
        C = (2, -1)
        D = (2, 1)
        s = segment(A, B)
        t = segment(C, D)
        """

    @Test func removesTheOverhang() throws {
        let e = try makeEditor(cross)
        let u = UndoManager(); u.groupsByEvent = false
        e.undoManager = u
        let before = e.sketch
        e.mouseMoved(to: e.point(3, 0))
        e.tool = .trim
        e.mouseMoved(to: e.point(3, 0))
        #expect(e.trimPreview.map { near($0[0], 2, 0) && near($0[1], 4, 0) } == true)   // 预览：要删的是 (2,0)~(4,0)
        click(e, 3, 0)
        #expect(e.sketch[e.id("s")]!.hidden)                                            // 原来的线段隐藏
        let segs = segments(e).filter { abs($0.0.y) < 1e-9 && abs($0.1.y) < 1e-9 }
        #expect(segs.count == 1 && near(segs[0].0, 0, 0) && near(segs[0].1, 2, 0))
        #expect(e.sketch[e.id("B")]!.hidden && !e.sketch[e.id("A")]!.hidden)    // B 不再用到，隐藏；A 还是端点
        // 拖动刀口：留下的那段跟着变
        e.document.sketch[e.id("C")]!.definition = .freePoint(x: 3, y: -1)
        e.document.sketch[e.id("D")]!.definition = .freePoint(x: 3, y: 1)
        let moved = segments(e).filter { abs($0.0.y) < 1e-9 && abs($0.1.y) < 1e-9 }
        #expect(moved.count == 1 && near(moved[0].1, 3, 0))
        // 一步撤销
        u.undo()
        #expect(e.sketch == before)
    }

    @Test func middlePieceSplitsInTwoAndCrossingIsReused() throws {
        let e = try makeEditor("""
            A = (0, 0)
            B = (4, 0)
            C = (1, -1)
            D = (1, 1)
            E = (3, -1)
            F = (3, 1)
            s = segment(A, B)
            t = segment(C, D)
            u = segment(E, F)
            """)
        click(e, 2, 0)
        let segs = segments(e).filter { abs($0.0.y) < 1e-9 && abs($0.1.y) < 1e-9 }.sorted { $0.0.x < $1.0.x }
        #expect(segs.count == 2 && near(segs[0].0, 0, 0) && near(segs[0].1, 1, 0) && near(segs[1].0, 3, 0) && near(segs[1].1, 4, 0))
        // 接着修剪竖线 t 在 x 轴上面的部分：刀口是刚剪出来的线段，交点沿用同一个点
        let points = e.sketch.objects.filter { $0.kind == .point }.count
        click(e, 1, 0.5)
        let ts = segments(e).filter { abs($0.0.x - 1) < 1e-9 && abs($0.1.x - 1) < 1e-9 }
        #expect(ts.count == 1 && near(ts[0].0, 1, -1) && near(ts[0].1, 1, 0))
        #expect(e.sketch.objects.filter { $0.kind == .point }.count == points)
    }

    @Test func lineBecomesRays() throws {
        let e = try makeEditor("""
            O = (0, 0)
            R = (1, 0)
            c = circle(O, R)
            P = (-3, 0)
            Q = (3, 0)
            l = line(P, Q)
            """)
        click(e, 0.3, 0)                                                     // 删掉圆里面的弦
        let rays = segments(e).filter { $0.2 == .ray }
        #expect(rays.count == 2)
        #expect(rays.contains { near($0.0, 1, 0) && $0.1.x > 1 } && rays.contains { near($0.0, -1, 0) && $0.1.x < -1 })
        // 方向点跟着交点平移：拖动 Q（直线变斜）后射线仍然朝外
        e.document.sketch[e.id("Q")]!.definition = .freePoint(x: 3, y: 0.6)
        let r2 = segments(e).filter { $0.2 == .ray }
        #expect(r2.allSatisfy { ($0.1 - $0.0).dot($0.0) > 0 })
    }

    @Test func lineOutsideBecomesOneRay() throws {
        let e = try makeEditor("O = (0, 0)\nR = (1, 0)\nc = circle(O, R)\nP = (-3, 0)\nQ = (3, 0)\nl = line(P, Q)")
        click(e, 2.5, 0)
        let rays = segments(e).filter { $0.2 == .ray }
        #expect(rays.count == 1 && near(rays[0].0, 1, 0) && rays[0].1.x < 1)
    }

    @Test func circleBecomesArc() throws {
        let e = try makeEditor("""
            O = (0, 0)
            R = (2, 0)
            c = circle(O, R)
            P = (-3, 0)
            Q = (3, 0)
            l = line(P, Q)
            """)
        click(e, 0, 2)                                                       // 删掉上半圆
        let arcs = visible(e, kind: .arc).compactMap { if case .arc(let a) = $0 { return a }; return nil }
        #expect(arcs.count == 1)
        let a = try #require(arcs.first)
        #expect(abs(a.radius - 2) < 1e-9 && abs(a.sweep - .pi) < 1e-9 && a.contains(angle: -.pi / 2) && !a.contains(angle: .pi / 2))
        #expect(e.sketch[e.id("c")]!.hidden)
        // 再修剪这段弧：右边一刀（x = 1 的竖线）
        let f = try makeEditor("""
            O = (0, 0)
            R = (2, 0)
            c = circle(O, R)
            P = (-3, 0)
            Q = (3, 0)
            l = line(P, Q)
            M = (1, -3)
            N = (1, 3)
            v = line(M, N)
            """)
        click(f, 0, 2)
        let arcs1 = visible(f, kind: .arc)
        #expect(arcs1.count == 1)                                            // 上面被 l、v 切成两段，删了左上那段
        click(f, 1.9, -0.3)                                                  // 再删弧右下的一小段
        let left = visible(f, kind: .arc).compactMap { if case .arc(let a) = $0 { return a }; return nil }
        #expect(left.count == 2)
    }

    @Test func noCutDeletesTheWholeObject() throws {
        // 和 AutoCAD 一样：没有交点的线，修剪时整条删掉
        let e = try makeEditor("A = (0, 0)\nB = (4, 0)\ns = segment(A, B)")
        let u = UndoManager(); u.groupsByEvent = false
        e.undoManager = u
        let before = e.sketch
        e.tool = .trim
        e.mouseMoved(to: e.point(2, 0))
        #expect(e.trimPreview.map { near($0[0], 0, 0) && near($0[1], 4, 0) } == true)   // 预览整条
        click(e, 2, 0)
        #expect(!e.sketch.objects.contains { $0.name == "s" })                        // 没人依赖它：真的删掉
        #expect(e.sketch[e.id("A")]!.hidden && e.sketch[e.id("B")]!.hidden)           // 端点不再用到，隐藏
        #expect(e.status.message?.contains("整条删掉") == true)
        u.undo()
        #expect(e.sketch == before)
        // 圆只有一个交点（相切）：剪不开，整个删掉；有点在圆上时只隐藏，圆上的点照常
        let c = try makeEditor("O = (0, 0)\nR = (1, 0)\nk = circle(O, R)\nP = (1, -2)\nQ = (1, 2)\nl = line(P, Q)\nX = pointOnCircle(k, 2)")
        click(c, -1, 0)
        #expect(c.sketch[c.id("k")]?.hidden == true && c.geometry[c.id("X")]?.asPoint != nil)
    }

    @Test func polylineEndSegmentTouchingOnlyAtAVertex() throws {
        // 用户截图：折线最左边那段只在顶点处和下一段相接，不算相交，也要能删
        let e = try makeEditor("""
            A = (-6, -3)
            V = (-2, -1)
            W = (3, 0)
            a = segment(A, V)
            b = segment(V, W)
            """)
        click(e, -4, -2)
        #expect(!e.sketch.objects.contains { $0.name == "a" } && !e.sketch[e.id("b")]!.hidden)
        #expect(e.sketch[e.id("A")]!.hidden && !e.sketch[e.id("V")]!.hidden)          // V 还是 b 的端点，留着
    }

    @Test func axesAreCuttingEdges() throws {
        let e = try makeEditor("ax = axes()\nA = (-2, 1)\nB = (2, -1)\ns = segment(A, B)")
        click(e, 1, -0.5)                                                    // 剪掉 y 轴右边的部分
        let segs = segments(e).filter { !(abs($0.0.x) < 1e-9 && abs($0.1.x) < 1e-9) }
        #expect(segs.contains { near($0.0, -2, 1) && near($0.1, 0, 0) })
    }

    private func pieces(_ e: EditorModel) -> [(GeoObject, FunctionGeom)] {
        e.sketch.objects.compactMap { o in
            guard !o.hidden, case .curvePiece = o.definition, case .function(let f)? = e.geometry[o.id] else { return nil }
            return (o, f)
        }
    }

    @Test func functionGraph() throws {
        // y = x² 被 y = 1 切成三段：删掉中间那段
        let e = try makeEditor("""
            f = function("x^2")
            P = (-3, 1)
            Q = (3, 1)
            l = line(P, Q)
            """)
        e.sketch[e.id("f")].map { o in e.document.sketch[o.id]?.label.visible = true }
        click(e, 0, 0)
        let ps = pieces(e).sorted { ($0.1.tMax ?? 99) < ($1.1.tMax ?? 99) }
        #expect(ps.count == 2 && e.sketch[e.id("f")]!.hidden)
        #expect(ps[0].1.tMin == nil && abs(ps[0].1.tMax! + 1) < 1e-9)            // (−∞, −1]
        #expect(abs(ps[1].1.tMin! - 1) < 1e-9 && ps[1].1.tMax == nil)            // [1, +∞)
        #expect(ps.filter { $0.0.label.visible }.count == 1)                     // 标注留给一段
        #expect(ps.first { $0.0.label.visible }?.0.label.text == "f")              // 还是显示 f，不是新名字
        // 直线往上挪：端点跟着交点走
        e.document.sketch[e.id("P")]!.definition = .freePoint(x: -3, y: 4)
        e.document.sketch[e.id("Q")]!.definition = .freePoint(x: 3, y: 4)
        let moved = pieces(e).map(\.1)
        #expect(moved.contains { abs(($0.tMax ?? 0) + 2) < 1e-6 } && moved.contains { abs(($0.tMin ?? 0) - 2) < 1e-6 })
        // 脚本往返
        let text = ConstructionScript.export(e.sketch.objects)
        #expect(text.contains("piece(f, none,") && text.contains(", none, "))
        #expect(ConstructionScript.export(try ConstructionScript.parse(text)) == text)
        // 再剪一段：剪掉右边那段 x > 2 以外的部分（用竖线 x = 2.5）
        let g = try makeEditor("f = function(\"x^2\")\nP = (-3, 1)\nQ = (3, 1)\nl = line(P, Q)\nM = (2, -1)\nN = (2, 9)\nv = line(M, N)")
        click(g, 0, 0)
        click(g, 2.5, 6.25)
        let gp = pieces(g)
        #expect(gp.count == 2 && gp.contains { abs(($0.1.tMin ?? 0) - 1) < 1e-9 && abs(($0.1.tMax ?? 0) - 2) < 1e-9 })
    }

    @Test func parametricCurve() throws {
        // 不封闭的参数曲线：抛物线 (t, t²/2)，t ∈ [−3, 3]，被 x = 1 切开，删右边
        let e = try makeEditor("""
            k = parametric("t", "t^2/2", -3, 3)
            M = (1, -1)
            N = (1, 6)
            v = line(M, N)
            """)
        click(e, 2, 2)
        let ps = pieces(e)
        #expect(ps.count == 1 && abs(ps[0].1.tMin! + 3) < 1e-9 && abs(ps[0].1.tMax! - 1) < 1e-6)
    }

    @Test func polarCurveTracedTwice() throws {
        // ρ = 2cos θ 在 [0, 2π] 上走两圈（周期 π）：被 x 轴方向的直线 y = 0.5 切成两段，删上面的小弓形
        let e = try makeEditor("""
            k = polar("2*cos(theta)")
            P = (-1, 0.5)
            Q = (3, 0.5)
            l = line(P, Q)
            """)
        guard case .function(let f)? = e.geometry[e.id("k")] else { Issue.record(); return }
        #expect(abs((f.closedPeriod() ?? 0) - .pi) < 1e-9)
        click(e, 1, 0.98)                                                     // 圆 (x−1)² + y² = 1 的最上面
        let ps = pieces(e)
        #expect(ps.count == 1)
        let g = try #require(ps.first?.1)
        // 留下的部分没有最上面的点，但有最下面的点
        let pts = (0...400).compactMap { g.point(at: g.tMin! + (g.tMax! - g.tMin!) * Double($0) / 400) }
        #expect(!pts.contains { $0.distance(to: Vec2(1, 1)) < 0.05 })
        #expect(pts.contains { $0.distance(to: Vec2(1, -1)) < 0.05 })
        #expect(pts.allSatisfy { $0.y <= 0.5 + 1e-6 })
    }

    @Test func cutAtTheEndOfATrimmedCurve() throws {
        // 用户反馈：抛物线两边剪掉、只剩 A、B 之间的一段后，再剪直线 A、B 之间：只应删 AB，不能连着 B 外面一起删
        let e = try makeEditor("""
            f = function("x^2-2x")
            P = (-2, 3.2)
            Q = (5, 3.6)
            l = line(P, Q)
            """)
        guard case .line(let l)? = e.geometry[e.id("l")], case .function(let f)? = e.geometry[e.id("f")] else { Issue.record(); return }
        let xs = GeoMath.intersections(.line(l), .function(f)).compactMap { $0 }.sorted { $0.x < $1.x }
        #expect(xs.count == 2)
        let a = xs[0], b = xs[1]
        // 剪掉抛物线在直线上面的两支
        click(e, a.x - 0.3, (a.x - 0.3) * (a.x - 0.3) - 2 * (a.x - 0.3))
        click(e, b.x + 0.3, (b.x + 0.3) * (b.x + 0.3) - 2 * (b.x + 0.3))
        // 直线在 A、B 之间：要删的就是 A~B
        let m = (a + b) / 2
        e.tool = .trim
        let plan = try #require(e.trimPlan(at: e.point(m.x, m.y)).plan)
        #expect(plan.removed.first.map { $0.distance(to: a) < 1e-6 } == true && plan.removed.last.map { $0.distance(to: b) < 1e-6 } == true)
        click(e, m.x, m.y)
        let rays = segments(e).filter { $0.2 == .ray }
        #expect(rays.count == 2 && rays.contains { $0.0.distance(to: a) < 1e-6 } && rays.contains { $0.0.distance(to: b) < 1e-6 })
    }

    private func conicScript(_ c: String) -> String {
        "\(c)\nP = (-6, 1)\nQ = (6, 1)\nl = line(P, Q)"
    }

    @Test func ellipseBecomesArcLikePiece() throws {
        // x²/9 + y²/4 = 1 被 y = 1 切开，删掉上面的小弓
        let e = try makeEditor(conicScript(#"k = conic(ellipse, "3", "2", "0", "0")"#))
        click(e, 0, 2)
        let ps = pieces(e)
        #expect(ps.count == 1 && e.sketch[e.id("k")]!.hidden)
        let g = try #require(ps.first?.1)
        let pts = (0...300).compactMap { g.point(at: g.tMin! + (g.tMax! - g.tMin!) * Double($0) / 300) }
        #expect(pts.allSatisfy { $0.y <= 1 + 1e-6 } && pts.contains { $0.distance(to: Vec2(0, -2)) < 0.05 })
    }

    @Test func hyperbolaKeepsTheOtherBranch() throws {
        // x²/4 − y² = 1：右支被 y = 1 切开，删掉右支上面那段；左支整支留下
        let e = try makeEditor(conicScript(#"k = conic(hyperbola, "2", "1", "0", "0")"#))
        let y = 2.0, x = 2 * (1 + y * y).squareRoot()
        click(e, x, y)
        let ps = pieces(e).map(\.1)
        #expect(ps.count == 2)
        let all = ps.flatMap { g in (0...300).compactMap { g.point(at: g.tMin! + (g.tMax! - g.tMin!) * Double($0) / 300) } }
        #expect(!all.contains { $0.x > 0 && $0.y > 1 + 1e-6 })                  // 右支上面没了
        #expect(all.contains { $0.x < 0 && $0.y > 2 })                            // 左支还在
        #expect(all.contains { $0.x > 0 && $0.y < -2 })                           // 右支下面还在
    }

    @Test func conicParabola() throws {
        // y² = 4x（顶点在原点、开口向右）被 y = 1 切开：删掉上面一支
        let e = try makeEditor(conicScript(#"k = conic(parabola, "2", "0", "0", "0")"#))   // y² = 4x
        click(e, 4, 4)
        let ps = pieces(e)
        #expect(ps.count == 1)
        let g = try #require(ps.first?.1)
        #expect(abs(g.point(at: g.tMax!)!.y - 1) < 1e-6 || abs(g.point(at: g.tMin!)!.y - 1) < 1e-6)
        let text = ConstructionScript.export(e.sketch.objects)
        #expect(ConstructionScript.export(try ConstructionScript.parse(text)) == text)
    }
}
