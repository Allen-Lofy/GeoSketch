import Foundation
import Testing
@testable import GeoKernel

/// 填充工具：曲线围成的区域（点哪块填哪块，拖动后跟着变）
struct RegionTests {
    private func arrangement(_ script: String) throws -> (RegionArrangement, Sketch, [UUID: Geometry]) {
        let s = Sketch(objects: try ConstructionScript.parse(script))
        let g = Solver.solve(s).geometry
        let curves = s.objects.filter { !$0.hidden && $0.kind != .point }.compactMap { o in g[o.id].map { (o.id, $0) } }
        return (RegionArrangement(curves: curves, lo: Vec2(-20, -20), hi: Vec2(20, 20)), s, g)
    }
    private func id(_ s: Sketch, _ n: String) -> UUID { s.objects.first { $0.name == n }!.id }
    /// 720 边形和圆的面积差
    private let tol = 2e-3

    @Test func lensOfTwoCircles() throws {
        let (a, s, _) = try arrangement("""
            A = (0, 0)
            B = (1, 0)
            c = circleRadius(A, "1")
            d = circleRadius(B, "1")
            """)
        #expect(a.faces.count == 3)   // 中间的透镜和两边的月牙
        let lens = try #require(a.face(at: Vec2(0.5, 0)))
        #expect(abs(lens.area - (2 * acos(0.5) - 0.5 * 3.0.squareRoot())) < tol)
        #expect(lens.curves == [id(s, "c"), id(s, "d")])
        let moon = try #require(a.face(at: Vec2(-0.5, 0)))
        #expect(abs(moon.area - (.pi - lens.area)) < tol)
        #expect(a.face(at: Vec2(5, 5)) == nil)   // 外面
    }

    @Test func squareWithCircleHole() throws {
        let (a, _, _) = try arrangement("""
            A = (-2, -2)
            B = (2, -2)
            C = (2, 2)
            D = (-2, 2)
            a = segment(A, B)
            b = segment(B, C)
            c = segment(C, D)
            d = segment(D, A)
            O = (0, 0)
            k = circleRadius(O, "1")
            """)
        let ring = try #require(a.face(at: Vec2(1.5, 1.5)))
        #expect(ring.loops.count == 2)   // 外边界加一个洞
        #expect(abs(ring.area - (16 - .pi)) < tol)
        let inner = try #require(a.face(at: Vec2(0, 0)))
        #expect(abs(inner.area - .pi) < tol)
        // 奇偶规则：洞里不算
        let fill = FillGeom(op: .region, loops: ring.loops)
        #expect(!fill.contains(Vec2(0, 0)) && fill.contains(Vec2(1.5, 1.5)))
        #expect(abs(fill.area - ring.area) < 1e-9)
    }

    @Test func circularSegmentCutByChord() throws {
        let (a, _, _) = try arrangement("""
            O = (0, 0)
            k = circleRadius(O, "2")
            P = pointOnCircle(k, 0.5)
            Q = pointOnCircle(k, 2.5)
            s = segment(P, Q)
            """)
        // 弓形（小的一边）：r²/2 (θ − sin θ)，θ = 2
        let bow = try #require(a.face(at: Vec2(0, 1.9)))
        #expect(abs(bow.area - 2 * (2 - sin(2.0))) < tol)
        let rest = try #require(a.face(at: Vec2(0, -1)))
        #expect(abs(rest.area + bow.area - 4 * .pi) < tol)
    }

    @Test func triangleOfThreeLines() throws {
        let (a, _, _) = try arrangement("""
            A = (0, 0)
            B = (4, 0)
            C = (0, 3)
            l = line(A, B)
            m = line(B, C)
            n = line(C, A)
            """)
        let t = try #require(a.face(at: Vec2(1, 1)))
        #expect(abs(t.area - 6) < 1e-9)
        #expect(a.face(at: Vec2(5, 5)) == nil)   // 直线之间伸到无穷远的部分不算
    }

    @Test func betweenParabolaAndLine() throws {
        let (a, _, _) = try arrangement("""
            f = function("x^2")
            P = (0, 1)
            Q = (1, 1)
            l = line(P, Q)
            """)
        let r = try #require(a.face(at: Vec2(0, 0.5)))
        #expect(abs(r.area - 4.0 / 3) < 1e-3)
    }

    @Test func halfOfATriangleCutByMedian() throws {
        let (a, _, _) = try arrangement("""
            A = (0, 0)
            B = (4, 0)
            C = (1, 3)
            t = polygon(A, B, C)
            a = segment(A, B)
            b = segment(B, C)
            c = segment(C, A)
            M = midpoint(A, B)
            m = segment(C, M)
            """)
        // 多边形的边和线段重合也没关系
        let left = try #require(a.face(at: Vec2(1, 0.5)))
        #expect(abs(left.area - 3) < 1e-9)
    }

    @Test func danglingLinesDoNotBreakTheFace() throws {
        let (a, _, _) = try arrangement("""
            A = (0, 0)
            B = (2, 0)
            C = (2, 2)
            D = (0, 2)
            t = polygon(A, B, C, D)
            E = (1, 1)
            s = segment(A, E)
            """)
        let f = try #require(a.face(at: Vec2(1.5, 0.5)))
        #expect(abs(f.area - 4) < 1e-9)
    }

    // MARK: 填充对象

    private func region(_ s: inout Sketch, curves: [String], at p: Vec2) -> UUID {
        let ids = curves.map { id(s, $0) }
        let g = Solver.solve(s).geometry
        let arr = RegionArrangement(curves: ids.map { ($0, g[$0]!) }, lo: Vec2(-20, -20), hi: Vec2(20, 20))
        let f = arr.face(at: p)!
        return s.add(.fillRegion(curves: ids, seeds: [p], sides: [arr.sides(of: f.inner, ids)]))
    }

    @Test func fillFollowsWhenDragged() throws {
        var s = Sketch(objects: try ConstructionScript.parse("""
            A = (0, 0)
            B = (1, 0)
            c = circleRadius(A, "1")
            d = circleRadius(B, "1")
            """))
        let lens = region(&s, curves: ["c", "d"], at: Vec2(0.5, 0))
        let moon = region(&s, curves: ["c", "d"], at: Vec2(-0.5, 0))
        // 把 B 拖远：点过的位置已经不在原来那一块里了，仍然认得出透镜和左边的月牙
        s.objects[s.objects.firstIndex { $0.name == "B" }!].definition = .freePoint(x: 1.6, y: 0.3)
        let g = Solver.solve(s).geometry
        guard case .fill(let l)? = g[lens], case .fill(let m)? = g[moon] else { Issue.record("没有填充"); return }
        let d = 1.6 * 1.6 + 0.3 * 0.3, dist = d.squareRoot()
        let expected = 2 * acos(dist / 2) - dist / 2 * (4 - d).squareRoot()
        #expect(abs(l.area - expected) < tol)
        #expect(l.contains(Vec2(0.8, 0.15)))
        #expect(abs(m.area - (.pi - expected)) < tol)
        #expect(m.contains(Vec2(-0.5, 0)))
        // 两圆分开：透镜不存在了
        s.objects[s.objects.firstIndex { $0.name == "B" }!].definition = .freePoint(x: 3, y: 0)
        #expect(Solver.solve(s).geometry[lens] == .undefined)
    }

    @Test func severalPiecesInOneFill() throws {
        var s = Sketch(objects: try ConstructionScript.parse("""
            A = (0, 0)
            B = (1, 0)
            c = circleRadius(A, "1")
            d = circleRadius(B, "1")
            """))
        let ids = [id(s, "c"), id(s, "d")]
        let g = Solver.solve(s).geometry
        let arr = RegionArrangement(curves: ids.map { ($0, g[$0]!) }, lo: Vec2(-20, -20), hi: Vec2(20, 20))
        let seeds = [Vec2(-0.5, 0), Vec2(1.5, 0)]
        let f = s.add(.fillRegion(curves: ids, seeds: seeds, sides: seeds.map { arr.sides(of: arr.face(at: $0)!.inner, ids) }))
        guard case .fill(let fill)? = Solver.solve(s).geometry[f] else { Issue.record(); return }
        let lens = 2 * acos(0.5) - 0.5 * 3.0.squareRoot()
        #expect(abs(fill.area - 2 * (.pi - lens)) < 2 * tol)   // 两个月牙
        #expect(!fill.contains(Vec2(0.5, 0)))
    }

    @Test func scriptRoundTrip() throws {
        var s = Sketch(objects: try ConstructionScript.parse("""
            O = (0, 0)
            k = circleRadius(O, "2")
            P = pointOnCircle(k, 0.5)
            Q = pointOnCircle(k, 2.5)
            s = segment(P, Q)
            """))
        _ = region(&s, curves: ["k", "s"], at: Vec2(0, 1.9))
        let text = ConstructionScript.export(s.objects)
        #expect(text.contains("fillRegion(k, s, 0, 1.9, sides="))
        let again = Sketch(objects: try ConstructionScript.parse(text))
        let a = Solver.solve(s).geometry, b = Solver.solve(again).geometry
        guard case .fill(let x)? = a[s.objects.last!.id], case .fill(let y)? = b[again.objects.last!.id] else { Issue.record(); return }
        #expect(abs(x.area - y.area) < 1e-9)
        // 手写的脚本可以不写 sides
        let hand = Sketch(objects: try ConstructionScript.parse("""
            O = (0, 0)
            k = circleRadius(O, "2")
            P = pointOnCircle(k, 0.5)
            Q = pointOnCircle(k, 2.5)
            s = segment(P, Q)
            S = fillRegion(k, s, 0, 1.9)
            """))
        guard case .fill(let z)? = Solver.solve(hand).geometry[hand.objects.last!.id] else { Issue.record(); return }
        #expect(abs(z.area - x.area) < 1e-9)
    }
}

/// 精确面积：边界只有直线和圆
struct RegionExactAreaTests {
    private func fill(_ script: String, _ name: String = "S") throws -> FillGeom {
        let objs = try ConstructionScript.parse(script)
        let g = Solver.evaluate(Sketch(objects: objs))
        guard let id = objs.first(where: { $0.name == name })?.id, case .fill(let f)? = g[id] else { throw CancellationError() }
        return f
    }

    @Test func lensIsExact() throws {
        let f = try fill("""
            A = (0, 0)
            B = (1, 0)
            c = circleRadius(A, "1")
            d = circleRadius(B, "1")
            S = fillRegion(c, d, 0.5, 0)
            """)
        let lens = 2 * Double.pi / 3 - 3.0.squareRoot() / 2
        #expect(try #require(f.exactArea).magnitude - lens < 1e-12)
        #expect(abs(f.area - lens) < 1e-12)
        #expect(ExactValue.latexPiRoot(f.area) == "\\frac{2\\pi}{3}-\\frac{\\sqrt{3}}{2}")
    }

    @Test func bowAndSquareWithHole() throws {
        // 单位圆被弦 x = 0.5 切下的弓形：π/3 − √3/4
        let bow = try fill("""
            O = (0, 0)
            c = circleRadius(O, "1")
            P = (0.5, -2)
            Q = (0.5, 2)
            l = line(P, Q)
            S = fillRegion(c, l, 0.8, 0)
            """)
        #expect(abs(bow.area - (Double.pi / 3 - 3.0.squareRoot() / 4)) < 1e-12)
        #expect(ExactValue.latexPiRoot(bow.area) == "\\frac{\\pi}{3}-\\frac{\\sqrt{3}}{4}")
        // 正方形挖掉圆：16 − 1.44π
        let ring = try fill("""
            A = (-2, -2)
            B = (2, -2)
            C = (2, 2)
            D = (-2, 2)
            p = polygon(A, B, C, D)
            O = (0, 0)
            c = circleRadius(O, "1.5")
            S = fillRegion(p, c, 1.8, 1.8)
            """)
        #expect(abs(ring.area - (16 - 2.25 * .pi)) < 1e-12)
        #expect(ExactValue.latexPiRoot(ring.area) == "16-\\frac{9\\pi}{4}")
    }

    @Test func curvesFallBackToApproximation() throws {
        let f = try fill("""
            f = function("x^2")
            P = (-2, 1)
            Q = (2, 1)
            l = line(P, Q)
            S = fillRegion(f, l, 0, 0.5)
            """)
        #expect(f.exactArea == nil)
        #expect(abs(f.area - 4.0 / 3) < 2e-3)
    }

    @Test func piRootRecognizer() {
        #expect(ExactValue.latexPiRoot(.pi / 4 - 0.5) == ExactValue.latex(.pi / 4 - 0.5))
        #expect(ExactValue.latexPiRoot(.pi - 2 * 2.0.squareRoot() + 1) == "\\pi-2\\sqrt{2}+1")
        #expect(ExactValue.latexPiRoot(1.2345678912345) == nil)
    }
}
