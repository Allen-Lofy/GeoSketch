import Foundation
import Testing
@testable import GeoKernel

@Test func cubeHasThreeHiddenEdges() {
    var spec = SolidSpec(kind: .cuboid)
    spec.width = 2; spec.depth = 2; spec.height = 2
    let g = SolidBuilder.build(spec)
    #expect(g.points.count == 8)
    #expect(g.segments.count == 12)
    #expect(g.segments.filter { !$0.visible }.count == 3)
    // 被挡住的三条棱都经过左后下方的顶点 D（index 3）
    let d = g.points[3]
    #expect(g.segments.filter { !$0.visible }.allSatisfy { $0.a == d || $0.b == d })
}

@Test func squarePyramidHiddenEdges() {
    let g = SolidBuilder.build(SolidSpec(kind: .pyramid))
    #expect(g.points.count == 5)
    #expect(g.segments.count == 8)
    // 斜二测下：后面两条底边和 PD 被挡住
    #expect(g.segments.filter { !$0.visible }.count == 3)
}

@Test func coneHasTwoTangentGeneratrices() {
    let spec = SolidSpec(kind: .cone)
    let g = SolidBuilder.build(spec)
    #expect(g.segments.count == 2)
    #expect(g.arcs.count == 2)
    let front = g.arcs.first { $0.visible }!, back = g.arcs.first { !$0.visible }!
    // 前半弧在下方（屏幕上更低），后半弧在上方
    #expect(front.point((front.t0 + front.t1) / 2).y < back.point((back.t0 + back.t1) / 2).y)
    // 母线与底面椭圆相切：切点处椭圆切向与母线方向平行
    let apex = g.points[0]
    for seg in g.segments {
        let t = atan2((seg.a - front.center).y / front.v.y, (seg.a - front.center).x / front.u.x)
        let tangent = front.u * -sin(t) + front.v * cos(t)
        #expect(abs(tangent.normalized.cross((apex - seg.a).normalized)) < 1e-6)
    }
}

@Test func solidVerticesFollowSpecAndSync() {
    var s = Sketch()
    let id = s.addSolid(SolidSpec(kind: .prism))
    #expect(s.objects.count == 1 + 6)
    #expect(s.objects.map(\.name).contains("A_1"))
    s[id]?.definition = { var sp = SolidSpec(kind: .prism); sp.sides = 5; return .solid(sp) }()
    s.syncSolidVertices(id)
    #expect(s.objects.count == 1 + 10)   // 原有 6 个顶点保留，补上 4 个
    let vertexCount = s.objects.filter { if case .solidVertex = $0.definition { return true }; return false }.count
    #expect(vertexCount == 10)
    #expect(s.isWellFormed)
    #expect(Solver.evaluate(s).values.allSatisfy { $0.isDefined })
}

@Test func functionGraphAndPointOnCurve() {
    var s = Sketch()
    let f = s.add(.function(expr: "x^2", xMin: nil, xMax: nil))
    let p = s.add(.pointOnCurve(curve: f, t: 3))
    let g = Solver.evaluate(s)
    #expect(g[p] == .point(Vec2(3, 9)))
    let bad = s.add(.function(expr: "x^", xMin: nil, xMax: nil))
    #expect(Solver.evaluate(s)[bad] == .undefined)
}

@Test func angleMarkDetectsRightAngle() {
    var s = Sketch()
    let a = s.add(.freePoint(x: 1, y: 0)), o = s.add(.freePoint(x: 0, y: 0)), b = s.add(.freePoint(x: 0, y: 2))
    let m = s.add(.angleMark(a: a, vertex: o, c: b, radius: 20))
    guard case .angle(let ag)? = Solver.evaluate(s)[m] else { Issue.record("not angle"); return }
    #expect(ag.isRight)
    #expect(abs(ag.sweep - .pi / 2) < 1e-12)
}
