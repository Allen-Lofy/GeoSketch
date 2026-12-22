import Foundation
import Testing
@testable import GeoKernel

@Suite struct PlaneMapTests {
    private func solve(_ script: String) throws -> (Sketch, (String) -> Geometry) {
        var s = Sketch()
        s.objects = try ConstructionScript.parse(script)
        let r = Solver.solve(s)
        return (s, { n in s.objects.first { $0.name == n }.flatMap { r.geometry[$0.id] } ?? .undefined })
    }
    /// 像上的点反演回去应在原来的图形上
    private func samples(_ g: Geometry) -> [Vec2] {
        switch g {
        case .circle(let c, let r): return (0..<12).map { c + Vec2(cos(Double($0)), sin(Double($0))) * r }
        case .line(let l): return [0.1, 0.5, 0.9].map(l.point)
        case .arc(let a): return (0...6).map { a.center + Vec2(cos(a.start + a.sweep * Double($0) / 6), sin(a.start + a.sweep * Double($0) / 6)) * a.radius }
        case .polygon(let p): return p
        case .polyline(let r): return r.flatMap { $0 }
        default: return []
        }
    }

    @Test func inversionOfLinesAndCircles() throws {
        let (_, g) = try solve("""
            O = point(1, 2)
            R = point(4, 2)
            w = circle(O, R)
            A = point(3, 7)
            B = point(8, 5)
            l = line(A, B)
            s = segment(A, B)
            r = ray(A, B)
            t = line(O, A)
            k = circle(B, A)
            P = point(9, 9)
            Q = point(1, 5)
            thru = circle3(O, P, Q)
            l1 = invert(l, w)
            s1 = invert(s, w)
            r1 = invert(r, w)
            t1 = invert(t, w)
            k1 = invert(k, w)
            thru1 = invert(thru, w)
            A1 = invert(A, w)
            back = invert(k1, w)
            O1 = invert(O, w)
            """)
        let i = Inversion(center: Vec2(1, 2), power: 9)
        guard case .point(let a1) = g("A1") else { Issue.record("没有像"); return }
        #expect(abs((a1 - Vec2(1, 2)).length * (Vec2(3, 7) - Vec2(1, 2)).length - 9) < 1e-9)
        #expect(g("O1") == .undefined)
        for (img, src) in [("l1", "l"), ("s1", "s"), ("r1", "r")] {
            guard case .line(let l) = g(src) else { continue }
            let pts = samples(g(img)).compactMap(i.apply)
            #expect(pts.count >= 3)
            for p in pts { #expect(l.distance(to: p) < 1e-6 * max(1, p.length), "\(img) \(p)") }
        }
        guard case .circle = g("l1"), case .arc = g("s1"), case .arc = g("r1") else { Issue.record("类型不对"); return }
        #expect(g("t1") == g("t"))
        guard case .circle(let c, let r) = g("back"), case .circle(let c0, let r0) = g("k") else { Issue.record("两次反演"); return }
        #expect(c.distance(to: c0) < 1e-9 && abs(r - r0) < 1e-9)
        guard case .line(let m) = g("thru1"), case .circle(let tc, let tr) = g("thru") else { Issue.record("过中心的圆应变成直线"); return }
        for p in [m.p, m.q].compactMap(i.apply) { #expect(abs(p.distance(to: tc) - tr) < 1e-9) }
    }

    @Test func inversionOfCurves() throws {
        let (_, g) = try solve("""
            O = point(0, 0)
            w = circleRadius(O, "2")
            f = function("x^2+1")
            e = conic(ellipse, "3", "1", "1", "0")
            h = conic(hyperbola, "1", "1")
            p = conic(parabola, "1")
            q = implicit("x^2+y^2/4=1")
            f1 = invert(f, w)
            e1 = invert(e, w)
            h1 = invert(h, w)
            p1 = invert(p, w)
            q1 = invert(q, w)
            """)
        let i = Inversion(center: .zero, power: 4)
        func check(_ n: String, _ on: (Vec2) -> Double, from: Int = 100) {
            let pts = samples(g(n))
            #expect(pts.count > from, "\(n) \(pts.count)")
            for p in pts.compactMap(i.apply) where p.length < 50 { #expect(abs(on(p)) < 1e-6 * max(1, p.lengthSquared), "\(n) \(p)") }
        }
        check("f1") { $0.y - $0.x * $0.x - 1 }
        check("e1") { ($0.x - 1) * ($0.x - 1) / 9 + $0.y * $0.y - 1 }
        check("h1") { $0.x * $0.x - $0.y * $0.y - 1 }
        check("p1") { $0.y * $0.y - 2 * $0.x }
        guard case .implicit(let q1) = g("q1") else { Issue.record("隐函数的像"); return }
        let runs = q1.samples(in: Vec2(-5, -5), Vec2(5, 5), pixel: 0.01).flatMap { $0 }
        #expect(runs.count > 50)
        for p in runs.compactMap(i.apply) { #expect(abs(p.x * p.x + p.y * p.y / 4 - 1) < 0.05) }
    }

    @Test func matrixImages() throws {
        let (_, g) = try solve("""
            k = slider(1, 0, 3)
            A = point(1, 0)
            B = point(0, 2)
            O = point(0, 0)
            c = circle(O, A)
            e = conic(ellipse, "2", "1", "1", "1")
            h = conic(hyperbola, "1", "2", "1", "0")
            p = conic(parabola, "2")
            a = arc(O, A, B)
            f = function("x^2")
            A1 = matrix(A, "1", "k", "0", "1", "3", "0")
            c1 = matrix(c, "2", "k", "0", "1")
            e1 = matrix(e, "2", "1", "0", "1")
            h1 = matrix(h, "2", "1", "0", "1")
            p1 = matrix(p, "2", "1", "0", "1")
            a1 = matrix(a, "2", "1", "0", "1")
            f1 = matrix(f, "0", "1", "1", "0")
            c2 = matrix(c, "0", "-1", "1", "0")
            z = matrix(c, "1", "1", "1", "1")
            """)
        #expect(g("A1") == .point(Vec2(4, 0)))
        let m = Similarity(m00: 2, m01: 1, m10: 0, m11: 1, t: .zero).inverse
        guard case .conic(let c1) = g("c1"), case .conic(let e1) = g("e1"), case .conic(let h1) = g("h1"), case .conic(let p1) = g("p1") else { Issue.record("应是圆锥曲线"); return }
        for t in [0.3, 1.1, 2.5, 4.0] {
            let q = m.apply(c1.point(at: t)!)
            #expect(abs(q.length - 1) < 1e-9)
            let r = m.apply(e1.point(at: t)!)
            #expect(abs(pow((r.x - 1) / 2, 2) + pow(r.y - 1, 2) - 1) < 1e-9)
            let s = m.apply(h1.point(at: t)!)
            #expect(abs(pow(s.x - 1, 2) - pow(s.y / 2, 2) - 1) < 1e-8)
            let u = m.apply(p1.point(at: t)!)
            #expect(abs(u.y * u.y - 4 * u.x) < 1e-8)
        }
        guard case .function(let a1) = g("a1"), let q = a1.point(at: 0.7).map(m.apply) else { Issue.record("圆弧的像"); return }
        #expect(abs(q.length - 1) < 1e-9)
        guard case .function(let f1) = g("f1") else { return }
        #expect(f1.point(at: 2) == Vec2(4, 2))
        guard case .circle = g("c2") else { Issue.record("旋转矩阵：圆还是圆"); return }
        #expect(g("z") == .undefined)   // 不可逆
    }

    /// 从界面走的 applyTransform：类型按结果定，脚本读回一样
    @Test func applyAndScriptRoundTrip() throws {
        var (s, _) = try solve("""
            O = point(0, 0)
            R = point(2, 0)
            w = circle(O, R)
            A = point(1, 1)
            B = point(3, 1)
            C = point(2, 3)
            T = polygon(A, B, C)
            thru = circle(A, O)
            """)
        func id(_ n: String) -> UUID { s.objects.first { $0.name == n }!.id }
        let made = s.applyTransform([id("T"), id("thru")], .invert(circle: id("w")))
        let g = Solver.solve(s).geometry
        #expect(made.allSatisfy { g[$0] != .undefined })
        #expect(made.compactMap { s[$0]?.kind } == [.point, .point, .point, .polygon, .line])
        _ = s.applyTransform([id("T"), id("w")], .matrix(MatrixSpec("1", "1/2", "0", "1")))
        let text = ConstructionScript.export(s.objects)
        let again = try ConstructionScript.parse(text)
        #expect(ConstructionScript.export(again) == text)
        let data = try JSONEncoder().encode(s)
        #expect(try JSONDecoder().decode(Sketch.self, from: data).objects == s.objects)
    }

    /// 轨迹的像（原来是空的）
    @Test func imageOfLocus() throws {
        let (_, g) = try solve("""
            O = point(0, 0)
            R = point(2, 0)
            w = circle(O, R)
            D = pointOnCircle(w, 0.5)
            F = point(1, 0)
            M = midpoint(D, F)
            t = locus(M, D)
            t1 = translate(t, O, R)
            t2 = invert(t, w)
            """)
        guard case .polyline(let a) = g("t"), case .polyline(let b) = g("t1"), case .polyline = g("t2") else { Issue.record("没有像"); return }
        #expect(b.flatMap { $0 }.count == a.flatMap { $0 }.count)
    }
}
