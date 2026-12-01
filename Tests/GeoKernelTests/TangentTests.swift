import Foundation
import Testing
@testable import GeoKernel

private func near(_ a: Double, _ b: Double, _ eps: Double = 1e-6) -> Bool { abs(a - b) < eps }
private func slope(_ l: LineGeom) -> Double { l.direction.y / l.direction.x }

@Test func circleTangentAtPointAndFromOutside() {
    var s = Sketch()
    let o = s.add(.freePoint(x: 0, y: 0)), a = s.add(.freePoint(x: 5, y: 0))
    let c = s.add(.circle(center: o, through: a))
    // 圆上一点 (3, 4) 处的切线：3x + 4y = 25
    let p = s.add(.pointOnCircle(circle: c, angle: atan2(4, 3)))
    let t = s.add(.tangent(curve: c, point: p, branch: 0))
    // 圆外一点 (0, 10)：两条切线，切点 y = 2.5
    let q = s.add(.freePoint(x: 0, y: 10))
    let t0 = s.add(.tangent(curve: c, point: q, branch: 0))
    let t1 = s.add(.tangent(curve: c, point: q, branch: 1))
    let t2 = s.add(.tangent(curve: c, point: q, branch: 2))
    let k0 = s.add(.tangentPoint(tangent: t0))
    let g = Solver.evaluate(s)
    guard let l = g[t]?.asLine else { Issue.record("tangent"); return }
    #expect(l.distance(to: Vec2(3, 4)) < 1e-9)
    #expect(near(slope(l), -3.0 / 4, 1e-7))
    for id in [t0, t1] {
        guard let m = g[id]?.asLine else { Issue.record("external"); continue }
        #expect(m.distance(to: Vec2(0, 10)) < 1e-7)
        #expect(near(m.p.y, 2.5, 1e-7))
        #expect(near(m.p.length, 5, 1e-7))
    }
    #expect(g[t2] == .undefined)
    #expect(g[k0]?.asPoint.map { near($0.length, 5, 1e-7) && near($0.y, 2.5, 1e-7) } == true)
}

@Test func ellipseTangentsFromExternalPoint() {
    // x²/4 + y² = 1，过 (0, 2)：切点弦 y = 1/2，切点 (±√3, 1/2)
    let k = ConicGeom(kind: .ellipse, center: .zero, axis: Vec2(1, 0), a: 2, b: 1)
    let sols = GeoMath.tangents(of: .conic(k), through: Vec2(0, 2))
    #expect(sols.count == 2)
    let xs = sols.map(\.point.x).sorted()
    #expect(near(xs[0], -3.0.squareRoot(), 1e-7) && near(xs[1], 3.0.squareRoot(), 1e-7))
    #expect(sols.allSatisfy { near($0.point.y, 0.5, 1e-7) && $0.line.distance(to: Vec2(0, 2)) < 1e-7 })
    // 椭圆内部的点作不出切线
    #expect(GeoMath.tangents(of: .conic(k), through: Vec2(0.5, 0.2)).isEmpty)
}

@Test func parabolaTangentsFromDirectrixArePerpendicular() {
    // y² = 4x 的准线 x = −1 上任一点作两条切线，互相垂直
    var s = Sketch()
    let par = s.add(.conicEquation(kind: .parabola, a: "2", b: "0", h: "0", k: "0", vertical: false))
    let p = s.add(.freePoint(x: -1, y: 0.7))
    let t0 = s.add(.tangent(curve: par, point: p, branch: 0))
    let t1 = s.add(.tangent(curve: par, point: p, branch: 1))
    let g = Solver.evaluate(s)
    guard let a = g[t0]?.asLine, let b = g[t1]?.asLine else { Issue.record("parabola tangents"); return }
    #expect(near(a.direction.normalized.dot(b.direction.normalized), 0, 1e-7))
    // 切点在抛物线上
    for l in [a, b] { #expect(near(l.p.y * l.p.y, 4 * l.p.x, 1e-6)) }
}

@Test func hyperbolaTangentsOnBothBranches() {
    // x² − y² = 1 过 (0, 1)：斜率 ±√2，切点分别在左右两支
    let k = ConicGeom(kind: .hyperbola, center: .zero, axis: Vec2(1, 0), a: 1, b: 1)
    let sols = GeoMath.tangents(of: .conic(k), through: Vec2(0, 1))
    #expect(sols.count == 2)
    let slopes = sols.map { slope($0.line) }.sorted()
    #expect(near(slopes[0], -2.0.squareRoot(), 1e-6) && near(slopes[1], 2.0.squareRoot(), 1e-6))
    #expect(Set(sols.map { $0.point.x > 0 }) == [true, false])
}

@Test func functionGraphTangents() throws {
    var s = Sketch()
    let f = s.add(.function(expr: "x^2", xMin: nil, xMax: nil))
    // 曲线上 x = 1 处：y = 2x − 1
    let p = s.add(.pointOnCurve(curve: f, t: 1))
    let t = s.add(.tangent(curve: f, point: p, branch: 0))
    // 曲线外 (0, −1)：切点 (±1, 1)
    let q = s.add(.freePoint(x: 0, y: -1))
    let a = s.add(.tangent(curve: f, point: q, branch: 0)), b = s.add(.tangent(curve: f, point: q, branch: 1))
    let g = Solver.evaluate(s)
    guard let l = g[t]?.asLine else { Issue.record("on-curve tangent"); return }
    #expect(near(slope(l), 2, 1e-6))
    #expect(l.distance(to: Vec2(0, -1)) < 1e-6)
    let pts = [a, b].compactMap { g[$0]?.asLine?.p }.sorted { $0.x < $1.x }
    #expect(pts.count == 2)
    #expect(near(pts[0].x, -1, 1e-6) && near(pts[1].x, 1, 1e-6) && pts.allSatisfy { near($0.y, 1, 1e-6) })
    // 切线斜率可以用 slope() 测量
    let ctx = EvalContext.of(s, geometry: g, space: [:])
    let name = s.object(t)!.name
    #expect(near(try ExprParser.parse("slope(\(name))").evaluate(ctx), 2, 1e-6))
}

@Test func parametricCurveTangent() {
    var s = Sketch()
    // x = t, y = t³：t = 1 处斜率 3
    let c = s.add(.parametric(x: "t", y: "t^3", tMin: -2, tMax: 2))
    let p = s.add(.pointOnCurve(curve: c, t: 1))
    let t = s.add(.tangent(curve: c, point: p, branch: 0))
    guard let l = Solver.evaluate(s)[t]?.asLine else { Issue.record("parametric"); return }
    #expect(near(slope(l), 3, 1e-6))
    #expect(l.distance(to: Vec2(1, 1)) < 1e-9)
}

@Test func freePointLyingOnCurveUsesTangentAtPoint() {
    let circle = Geometry.circle(center: .zero, radius: 1)
    let sols = GeoMath.tangents(of: circle, through: Vec2(0.6, 0.8))
    #expect(sols.count == 1)
    #expect(near(sols[0].direction.dot(Vec2(0.6, 0.8)), 0, 1e-7))
}

@Test func tangentFollowsDraggedPointAndRoundTrips() throws {
    var s = Sketch()
    let o = s.add(.freePoint(x: 0, y: 0)), a = s.add(.freePoint(x: 1, y: 0))
    let c = s.add(.circle(center: o, through: a))
    let q = s.add(.freePoint(x: 3, y: 0), name: "P")
    let t = s.add(.tangent(curve: c, point: q, branch: 0))
    let k = s.add(.tangentPoint(tangent: t))
    // 拖动 P 到圆内：切线消失
    if let i = s.objects.firstIndex(where: { $0.id == q }) { s.objects[i].definition = .freePoint(x: 0.3, y: 0) }
    #expect(Solver.evaluate(s)[t] == .undefined)
    #expect(Solver.evaluate(s)[k] == .undefined)
    let back = try JSONDecoder().decode(Sketch.self, from: JSONEncoder().encode(s))
    #expect(back.object(t)?.definition == .tangent(curve: c, point: q, branch: 0))
    #expect(back.object(k)?.definition.dependencies == [t])
    #expect(s.describe(s.object(t)!).contains("切线"))
}

/// 极点极线：曲线外一点绕曲线转一圈，两条切线的编号不能对调（以前按切点参数排序，切点越过参数起点时 A、B 互换）
@Test func externalTangentsKeepTheirOrderWhilePointMoves() throws {
    let s = Sketch(objects: try ConstructionScript.parse("""
    F1 = (-2, 0)
    F2 = (2, 0)
    P0 = (0, 1.8)
    e = ellipse(F1, F2, P0)
    O = (0, 0)
    R = (2, 0)
    k = circle(O, R)
    """))
    let geo = Solver.solve(s).geometry
    for name in ["e", "k"] {
        let curve = geo[s.objects.first { $0.name == name }!.id]!
        var prev: [Vec2]?
        for i in 0...720 {
            let a = 2 * Double.pi * Double(i) / 720
            let P = Vec2(5 * cos(a), 4 * sin(a))
            let pts = GeoMath.tangents(of: curve, through: P).map(\.point)
            #expect(pts.count == 2)
            if let prev, pts.count == 2 {
                for j in 0..<2 { #expect(pts[j].distance(to: prev[j]) < 0.3, "\(name) 第 \(i) 步切点 \(j) 跳了") }
            }
            prev = pts
        }
    }
}

/// 在属性栏里输入曲线上的点的 x / y：找到曲线上对应的、离当前位置最近的点
@Test func curveParameterForCoordinate() throws {
    let s = Sketch(objects: try ConstructionScript.parse("""
    f = function("x^2")
    F1 = (-2, 0)
    F2 = (2, 0)
    P0 = (0, 1.8)
    e = ellipse(F1, F2, P0)
    """))
    let g = Solver.evaluate(s)
    let f = g[s.objects.first { $0.name == "f" }!.id]!
    let e = g[s.objects.first { $0.name == "e" }!.id]!
    // y = x² 上 y = 4 的点：离 x = −1 近的是 x = −2，离 x = 1.5 近的是 x = 2
    #expect(abs(GeoMath.curveParameter(f, axis: 1, value: 4, near: -1)! + 2) < 1e-9)
    #expect(abs(GeoMath.curveParameter(f, axis: 1, value: 4, near: 1.5)! - 2) < 1e-9)
    #expect(GeoMath.curveParameter(f, axis: 1, value: -1, near: 0) == nil)          // 抛物线上没有 y = −1 的点
    // 椭圆上 x = 1 的点有上下两个，取离当前参数近的
    let tTop = GeoMath.curveParameter(e, axis: 0, value: 1, near: 1.2)!
    guard case .conic(let k) = e, let found = k.point(at: tTop), let start = k.point(at: 1.2) else { Issue.record("不是圆锥曲线"); return }
    #expect(abs(found.x - 1) < 1e-9)
    #expect((found.y > 0) == (start.y > 0))       // 和原来的位置在同一侧（上半或下半）
}
