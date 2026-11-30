import Foundation
import Testing
@testable import GeoKernel

private func near(_ a: Double, _ b: Double, _ eps: Double = 1e-6) -> Bool { abs(a - b) < eps }

// MARK: - 圆锥曲线

@Test func ellipseFromFociSatisfiesDefinition() throws {
    var s = Sketch()
    let f1 = s.add(.freePoint(x: -3, y: 0)), f2 = s.add(.freePoint(x: 3, y: 0)), p = s.add(.freePoint(x: 0, y: 4))
    let e = s.add(.ellipse(f1: f1, f2: f2, through: p))
    guard case .conic(let k)? = Solver.evaluate(s)[e] else { Issue.record("not conic"); return }
    #expect(near(k.a, 5) && near(k.b, 4) && near(k.c, 3))
    #expect(near(k.eccentricity, 0.6))
    for t in stride(from: 0.0, to: 6.28, by: 0.37) {
        let q = k.point(at: t)!
        #expect(near(q.distance(to: Vec2(-3, 0)) + q.distance(to: Vec2(3, 0)), 10))
        #expect(near(k.implicit(q), 0, 1e-9))
        #expect(near(k.parameter(of: q).truncatingRemainder(dividingBy: 2 * .pi), t.truncatingRemainder(dividingBy: 2 * .pi)) ||
                near(abs(k.parameter(of: q) - t), 2 * .pi))
    }
}

@Test func hyperbolaAndParabolaDefinitions() throws {
    var s = Sketch()
    let f1 = s.add(.freePoint(x: -5, y: 0)), f2 = s.add(.freePoint(x: 5, y: 0)), p = s.add(.freePoint(x: 4, y: 0))
    let h = s.add(.hyperbola(f1: f1, f2: f2, through: p))
    let o = s.add(.freePoint(x: 0, y: 0)), u = s.add(.freePoint(x: 0, y: 1))
    let focus = s.add(.freePoint(x: 2, y: 0))
    let dir = s.add(.lineThrough(a: o, b: u, kind: .line))   // y 轴作准线
    let pb = s.add(.parabola(focus: focus, directrix: dir))
    let g = Solver.evaluate(s)
    guard case .conic(let hk)? = g[h], case .conic(let pk)? = g[pb] else { Issue.record("not conic"); return }
    #expect(near(hk.a, 4) && near(hk.b, 3))
    for t in [-1.2, -0.5, 0.3, 1.0, 2.0, 3.5, 4.3] {
        guard let q = hk.point(at: t) else { continue }
        #expect(near(abs(q.distance(to: Vec2(-5, 0)) - q.distance(to: Vec2(5, 0))), 8))
    }
    // 抛物线：到焦点距离 = 到准线距离
    for t in [-4.0, -1.0, 0.0, 2.5, 6.0] {
        let q = pk.point(at: t)!
        #expect(near(q.distance(to: Vec2(2, 0)), abs(q.x)))
    }
    #expect(near(pk.center.x, 1) && near(pk.a, 1))
}

@Test func standardEquationConicsUseSliders() throws {
    var s = Sketch()
    s.add(.slider(value: 3, min: 1, max: 5, step: 0.1, x: 0, y: 0), name: "a")
    let e = s.add(.conicEquation(kind: .ellipse, a: "a", b: "2", h: "0", k: "0", vertical: false))
    let v = s.add(.conicEquation(kind: .ellipse, a: "2", b: "3", h: "1", k: "1", vertical: false))   // b > a：长轴竖直
    let p = s.add(.conicEquation(kind: .parabola, a: "-4", b: "0", h: "0", k: "0", vertical: false))  // y² = −8x
    let g = Solver.evaluate(s)
    guard case .conic(let k)? = g[e], case .conic(let kv)? = g[v], case .conic(let kp)? = g[p] else { Issue.record("conic"); return }
    #expect(near(k.a, 3) && near(k.b, 2))
    #expect(near(kv.a, 3) && near(abs(kv.axis.y), 1))
    #expect(near(kp.foci[0].x, -2) && near(kp.foci[0].y, 0))
    // 改滑块值，椭圆跟着变
    s[s.objects[0].id]?.definition = .slider(value: 4, min: 1, max: 5, step: 0.1, x: 0, y: 0)
    guard case .conic(let k2)? = Solver.evaluate(s)[e] else { return }
    #expect(near(k2.a, 4))
}

@Test func lineConicIntersectionsExact() {
    let k = ConicGeom(kind: .ellipse, center: .zero, axis: Vec2(1, 0), a: 2, b: 1)
    let l = LineGeom(p: Vec2(-5, 0), q: Vec2(5, 0), kind: .line)
    let r = GeoMath.intersections(.line(l), .conic(k))
    #expect(r.count == 2)
    #expect(near(r[0]!.x, -2) && near(r[1]!.x, 2))
    // 与双曲线渐近线平行的直线只有一个交点
    let h = ConicGeom(kind: .hyperbola, center: .zero, axis: Vec2(1, 0), a: 1, b: 1)
    let par = LineGeom(p: Vec2(0, 1), q: Vec2(1, 2), kind: .line)
    let r2 = GeoMath.intersections(.line(par), .conic(h)).compactMap { $0 }
    #expect(r2.count == 1)
    #expect(near(h.implicit(r2[0]), 0, 1e-9))
}

@Test func circleEllipseHasFourIntersections() {
    let k = ConicGeom(kind: .ellipse, center: .zero, axis: Vec2(1, 0), a: 3, b: 1)
    let pts = GeoMath.intersections(.circle(center: .zero, radius: 2), .conic(k)).compactMap { $0 }
    #expect(pts.count == 4)
    for p in pts {
        #expect(near(p.length, 2, 1e-7))
        #expect(near(k.implicit(p), 0, 1e-6))
    }
}

@Test func functionIntersectsAxisAndLine() {
    var s = Sketch()
    s.insert(BuiltinTemplates.all[0].objects)
    let xAxis = s.objects.first { if case .axisLine(_, 0) = $0.definition { return true }; return false }!.id
    let f = s.add(.function(expr: "x^2-2x-3", xMin: nil, xMax: nil))
    let r0 = s.add(.intersection(a: f, b: xAxis, branch: 0))
    let r1 = s.add(.intersection(a: f, b: xAxis, branch: 1))
    let g = Solver.evaluate(s)
    let roots = [g[r0]?.asPoint?.x, g[r1]?.asPoint?.x].compactMap { $0 }.sorted()
    #expect(roots.count == 2)
    #expect(near(roots[0], -1, 1e-6) && near(roots[1], 3, 1e-6))
}

// MARK: - 圆弧

@Test func arcSweepAndIntersectionFilter() {
    var s = Sketch()
    let o = s.add(.freePoint(x: 0, y: 0)), a = s.add(.freePoint(x: 2, y: 0)), b = s.add(.freePoint(x: 0, y: 5))
    let arc = s.add(.arc(center: o, start: a, end: b, sector: true))
    let g = Solver.evaluate(s)
    guard case .arc(let ag)? = g[arc] else { Issue.record("arc"); return }
    #expect(near(ag.radius, 2) && near(ag.sweep, .pi / 2))
    #expect(near(ag.sectorArea, .pi))
    // 水平直线 y = 1 与四分之一圆弧只有一个交点（x > 0 一侧）
    let l = LineGeom(p: Vec2(-5, 1), q: Vec2(5, 1), kind: .line)
    let pts = GeoMath.intersections(.line(l), .arc(ag)).compactMap { $0 }
    #expect(pts.count == 1)
    #expect(pts[0].x > 0)
}

// MARK: - 变换

@Test func transformationsOfPointsAndCircles() {
    var s = Sketch()
    let o = s.add(.freePoint(x: 0, y: 0), name: "O")
    let p = s.add(.freePoint(x: 2, y: 1), name: "P")
    let q = s.add(.freePoint(x: 3, y: 1), name: "Q")
    let rot = s.add(.transformed(source: p, transform: .rotate(center: o, angle: "90"), kind: .point))
    let tr = s.add(.transformed(source: p, transform: .translate(from: o, to: q), kind: .point))
    let cs = s.add(.transformed(source: p, transform: .reflectPoint(center: q), kind: .point))
    let dl = s.add(.transformed(source: p, transform: .dilate(center: o, factor: "-2"), kind: .point))
    let c = s.add(.circle(center: p, through: q))
    let cImg = s.add(.transformed(source: c, transform: .dilate(center: o, factor: "3"), kind: .circle))
    // 关于直线 y = x 对称
    let u = s.add(.freePoint(x: 1, y: 1))
    let diag = s.add(.lineThrough(a: o, b: u, kind: .line))
    let refl = s.add(.transformed(source: p, transform: .reflectLine(line: diag), kind: .point))
    let g = Solver.evaluate(s)
    #expect(approxV(g[rot]?.asPoint, Vec2(-1, 2)))
    #expect(approxV(g[tr]?.asPoint, Vec2(5, 2)))
    #expect(approxV(g[cs]?.asPoint, Vec2(4, 1)))
    #expect(approxV(g[dl]?.asPoint, Vec2(-4, -2)))
    #expect(approxV(g[refl]?.asPoint, Vec2(1, 2)))
    #expect(near(g[cImg]?.asCircle?.radius ?? 0, 3))
}

private func approxV(_ a: Vec2?, _ b: Vec2) -> Bool { a.map { $0.distance(to: b) < 1e-9 } ?? false }

@Test func rotateTriangleKeepsStructureAndNames() {
    var s = Sketch()
    let a = s.add(.freePoint(x: 0, y: 0), name: "A")
    let b = s.add(.freePoint(x: 2, y: 0), name: "B")
    let c = s.add(.freePoint(x: 0, y: 1), name: "C")
    s.add(.lineThrough(a: a, b: b, kind: .segment), name: "c")
    s.add(.lineThrough(a: b, b: c, kind: .segment), name: "a")
    s.add(.lineThrough(a: c, b: a, kind: .segment), name: "b")
    let poly = s.add(.polygon(points: [a, b, c]), style: Style(color: .brown, lineWidth: 0, fillOpacity: 0.2))
    let o = s.add(.freePoint(x: -1, y: -1), name: "O")
    let created = s.applyTransform([poly], .rotate(center: o, angle: "180"))
    // 3 个顶点 + 3 条边 + 1 个多边形
    #expect(created.count == 7)
    let names = Set(created.compactMap { s[$0]?.name })
    #expect(names.isSuperset(of: ["A'", "B'", "C'", "a'", "b'", "c'"]))
    // 边是像点之间的线段（保持构造关系）
    let edge = s.objects.first { $0.name == "c'" }!
    if case .lineThrough(let x, let y, .segment) = edge.definition {
        #expect(Set([s[x]!.name, s[y]!.name]) == ["A'", "B'"])
    } else { Issue.record("edge not structural") }
    let g = Solver.evaluate(s)
    let aImg = s.objects.first { $0.name == "A'" }!.id
    #expect(approxV(g[aImg]?.asPoint, Vec2(-2, -2)))
    #expect(s.isWellFormed)
    // 拖动原三角形，像跟着动
    s[a]?.definition = .freePoint(x: 1, y: 0)
    #expect(approxV(Solver.evaluate(s)[aImg]?.asPoint, Vec2(-3, -2)))
}

@Test func reflectedArcKeepsShape() {
    var s = Sketch()
    let o = s.add(.freePoint(x: 0, y: 0)), a = s.add(.freePoint(x: 1, y: 0)), b = s.add(.freePoint(x: 0, y: 1))
    let arc = s.add(.arc(center: o, start: a, end: b, sector: false))
    let p = s.add(.freePoint(x: 0, y: 0)), q = s.add(.freePoint(x: 0, y: 1))
    let axis = s.add(.lineThrough(a: p, b: q, kind: .line))   // y 轴
    let img = s.add(.transformed(source: arc, transform: .reflectLine(line: axis), kind: .arc))
    guard case .arc(let r)? = Solver.evaluate(s)[img] else { Issue.record("arc"); return }
    // 第一象限的四分之一圆弧 → 第二象限
    #expect(near(r.sweep, .pi / 2))
    let mid = r.point(at: r.start + r.sweep / 2)
    #expect(mid.x < 0 && mid.y > 0)
}

// MARK: - 滑块与轨迹

@Test func sliderDrivesFunctionAndDynamicText() {
    var s = Sketch()
    s.add(.slider(value: 2, min: -3, max: 3, step: 0.5, x: 0, y: 0), name: "k")
    let f = s.add(.function(expr: "k x^2", xMin: nil, xMax: nil))
    let p = s.add(.pointOnCurve(curve: f, t: 3))
    let r = Solver.solve(s)
    #expect(r.variables["k"] == 2)
    #expect(approxV(r.geometry[p]?.asPoint, Vec2(3, 18)))
    let ctx = EvalContext.of(s, result: r)
    #expect(DynamicText.substitute("k={{k}}", context: ctx) == "k=2")
    // 超出范围的值被夹到 [min, max]
    s.objects[0].definition = .slider(value: 10, min: -3, max: 3, step: 0.5, x: 0, y: 0)
    #expect(Solver.solve(s).variables["k"] == 3)
}

@Test func locusOfMidpointIsCircle() {
    // P 在以 O 为圆心、半径 4 的圆上运动，A(4,0) 固定，AP 中点的轨迹是以 (2,0) 为圆心、半径 2 的圆
    var s = Sketch()
    let o = s.add(.freePoint(x: 0, y: 0)), r = s.add(.freePoint(x: 4, y: 0))
    let c = s.add(.circle(center: o, through: r))
    let p = s.add(.pointOnCircle(circle: c, angle: 1))
    let a = s.add(.freePoint(x: 4, y: 0))
    let m = s.add(.midpoint(a: a, b: p))
    let loc = s.add(.locus(tracer: m, driver: p, samples: 120))
    guard case .polyline(let runs)? = Solver.evaluate(s)[loc] else { Issue.record("no locus"); return }
    let pts = runs.flatMap { $0 }
    #expect(pts.count >= 100)
    #expect(pts.allSatisfy { near($0.distance(to: Vec2(2, 0)), 2, 1e-9) })
}

@Test func locusDrivenBySlider() {
    var s = Sketch()
    s.add(.slider(value: 0, min: 0, max: 1, step: 0.01, x: 0, y: 0), name: "t_1")
    let f = s.add(.parametric(x: "t", y: "t", tMin: 0, tMax: 1))
    let sl = s.objects[0].id
    let p = s.add(.conicEquation(kind: .ellipse, a: "1+t_1", b: "1", h: "0", k: "0", vertical: false))
    let v = s.add(.pointOnCurve(curve: p, t: 0))   // 椭圆右顶点 (1+t, 0)
    let loc = s.add(.locus(tracer: v, driver: sl, samples: 50))
    _ = f
    guard case .polyline(let runs)? = Solver.evaluate(s)[loc] else { Issue.record("no locus"); return }
    let xs = runs.flatMap { $0 }.map(\.x)
    #expect(near(xs.min()!, 1) && near(xs.max()!, 2))
}

// MARK: - 立体几何进阶

@Test func cubeSpaceDiagonalAndRightAngles() throws {
    var s = Sketch()
    var spec = SolidSpec(kind: .cuboid)
    spec.width = 2; spec.depth = 2; spec.height = 2
    let solid = s.addSolid(spec)
    let byName = { (n: String) in s.objects.first { $0.name == n }!.id }
    let ctx = EvalContext.of(s, result: Solver.solve(s))
    // 体对角线 AC₁ = 2√3；∠ABC = 90°
    #expect(DynamicText.substitute("{{len3d(A,C_1):4}}", context: ctx) == "3.4641")
    #expect(DynamicText.substitute("{{angle3d(A,B,C)}}", context: ctx) == "90")
    // 斜二测图上 ∠ABC 不是 90°，但角标记按空间角度识别为直角
    let mark = s.add(.angleMark(a: byName("A"), vertex: byName("B"), c: byName("C"), radius: 20))
    guard case .angle(let ag)? = Solver.evaluate(s)[mark] else { Issue.record("angle"); return }
    #expect(ag.isRight)
    #expect(!near(abs(ag.sweep), .pi / 2, 1e-3))
    _ = solid
}

@Test func midpointAndEdgePointsHaveSpaceCoordinates() {
    var s = Sketch()
    var spec = SolidSpec(kind: .cuboid)
    spec.width = 4; spec.depth = 4; spec.height = 4
    let solid = s.addSolid(spec)
    let id = { (n: String) in s.objects.first { $0.name == n }!.id }
    let m = s.add(.midpoint(a: id("A"), b: id("C_1")), name: "M")
    let e = s.add(.solidEdgePoint(solid: solid, i: 0, j: 1, t: 0.25), name: "E")
    let seg = s.add(.lineThrough(a: id("B"), b: id("D_1"), kind: .segment))
    let f = s.add(.pointOnLine(line: seg, t: 0.5), name: "F")
    let r = Solver.solve(s)
    #expect(r.space[m]?.p == Vec3(0, 0, 2))      // 体心
    #expect(r.space[e]?.p == Vec3(-1, -2, 0))
    #expect(r.space[f]?.p == Vec3(0, 0, 2))
    // 线性投影：空间中点的投影 = 投影的中点
    let project = SolidBuilder.projector(spec)
    #expect(approxV(r.geometry[m]?.asPoint, project(Vec3(0, 0, 2))))
}

@Test func cubeSectionThroughEdgeMidpointsIsHexagon() {
    var s = Sketch()
    var spec = SolidSpec(kind: .cuboid)
    spec.width = 2; spec.depth = 2; spec.height = 2
    let solid = s.addSolid(spec)
    // 正方体 ABCD-A₁B₁C₁D₁：AB、BB₁… 的中点组成的正六边形截面
    let p = s.add(.solidEdgePoint(solid: solid, i: 0, j: 1, t: 0.5))   // AB 中点
    let q = s.add(.solidEdgePoint(solid: solid, i: 1, j: 5, t: 0.5))   // BB₁ 中点
    let r = s.add(.solidEdgePoint(solid: solid, i: 6, j: 7, t: 0.5))   // C₁D₁ 中点
    let sec = s.add(.section(a: p, b: q, c: r))
    guard case .solid(let g)? = Solver.evaluate(s)[sec] else { Issue.record("no section"); return }
    #expect(g.fill.count == 6)
    #expect(g.segments.count == 6)
    // 截面三维顶点都在该平面上，且是正六边形（边长相等）
    let sec3 = SolidBuilder.section(spec, plane: Vec3(0, -1, 0), Vec3(1, -1, 1), Vec3(0, 1, 2))!
    let sides = sec3.points.indices.map { sec3.points[$0].distance(to: sec3.points[($0 + 1) % sec3.points.count]) }
    #expect(sides.allSatisfy { near($0, sides[0], 1e-9) })
    // 有的边在看不见的面上，应画虚线
    #expect(g.segments.contains { !$0.visible })
    #expect(g.segments.contains { $0.visible })
}

@Test func triangularSectionOfCube() {
    var spec = SolidSpec(kind: .cuboid)
    spec.width = 2; spec.depth = 2; spec.height = 2
    let v = SolidBuilder.vertices3D(spec)
    // 截面 A₁BD 是正三角形
    let sec = SolidBuilder.section(spec, plane: v[4], v[1], v[3])!
    #expect(sec.points.count == 3)
    let d = sec.points.indices.map { sec.points[$0].distance(to: sec.points[($0 + 1) % 3]) }
    #expect(d.allSatisfy { near($0, 2 * 2.0.squareRoot()) })
}

@Test func newDefinitionsRoundTripAndRemap() throws {
    var s = Sketch()
    let a = s.add(.freePoint(x: 0, y: 0)), b = s.add(.freePoint(x: 1, y: 0)), c = s.add(.freePoint(x: 0, y: 2))
    s.add(.ellipse(f1: a, f2: b, through: c))
    s.add(.arc(center: a, start: b, end: c, sector: true))
    s.add(.transformed(source: c, transform: .rotate(center: a, angle: "30+k"), kind: .point))
    s.add(.slider(value: 1, min: 0, max: 2, step: 0.1, x: 3, y: 3), name: "k")
    s.add(.conicEquation(kind: .hyperbola, a: "2", b: "1", h: "0", k: "0", vertical: true))
    let data = try JSONEncoder().encode(s)
    let back = try JSONDecoder().decode(Sketch.self, from: data)
    #expect(back == s)
    // 作为模板插入：引用被正确重映射
    var t = Sketch()
    t.insert(s.objects)
    #expect(t.isWellFormed)
    #expect(Solver.evaluate(t).values.filter { $0 == .undefined }.isEmpty)
}
