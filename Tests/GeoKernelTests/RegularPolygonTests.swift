import Foundation
import Testing
@testable import GeoKernel

private func near(_ a: Double, _ b: Double, _ eps: Double = 1e-9) -> Bool { abs(a - b) < eps }

@Test func regularPolygonsHaveEqualSidesAndAngles() {
    for n in [3, 4, 5, 6, 8, 12] {
        var s = Sketch()
        let a = s.add(.freePoint(x: 1, y: -2)), b = s.add(.freePoint(x: 3.5, y: -1))
        var ids = [a, b]
        for k in 2..<n { ids.append(s.add(.regularVertex(a: a, b: b, n: n, index: k))) }
        let g = Solver.evaluate(s)
        let pts = ids.compactMap { g[$0]?.asPoint }
        #expect(pts.count == n)
        let side = pts[0].distance(to: pts[1])
        for i in 0..<n {
            #expect(near(pts[i].distance(to: pts[(i + 1) % n]), side), "n=\(n) 边 \(i)")
            // 逆时针：每个顶点处转向都是左转
            let u = pts[(i + 1) % n] - pts[i], v = pts[(i + 2) % n] - pts[(i + 1) % n]
            #expect(u.cross(v) > 0)
        }
        // 外接圆：所有顶点到中心距离相等
        let center = pts.reduce(Vec2.zero, +) / Double(n)
        let r = center.distance(to: pts[0])
        #expect(pts.allSatisfy { near($0.distance(to: center), r, 1e-9) })
    }
}

@Test func squareAndEquilateralTriangleExactCoordinates() {
    var s = Sketch()
    let a = s.add(.freePoint(x: 0, y: 0)), b = s.add(.freePoint(x: 2, y: 0))
    let c = s.add(.regularVertex(a: a, b: b, n: 4, index: 2)), d = s.add(.regularVertex(a: a, b: b, n: 4, index: 3))
    let t = s.add(.regularVertex(a: a, b: b, n: 3, index: 2))
    let g = Solver.evaluate(s)
    #expect(g[c]!.asPoint!.distance(to: Vec2(2, 2)) < 1e-12)
    #expect(g[d]!.asPoint!.distance(to: Vec2(0, 2)) < 1e-12)
    #expect(g[t]!.asPoint!.distance(to: Vec2(1, 3.0.squareRoot())) < 1e-12)
}

@Test func circleRadiusFollowsSliderAndFixedSegmentKeepsLength() throws {
    var s = Sketch()
    let k = s.add(.slider(value: 1.5, min: 0, max: 5, step: 0.5, x: 0, y: 0), name: "k")
    let o = s.add(.freePoint(x: 1, y: 1))
    let c = s.add(.circleRadius(center: o, radius: "2k"))
    guard case .circle(_, let r)? = Solver.evaluate(s)[c] else { Issue.record("circle"); return }
    #expect(near(r, 3))
    // 定长线段：终点在隐藏圆上，拖动（改角度）长度不变
    let h = s.add(.circleRadius(center: o, radius: "sqrt(2)"), hidden: true)
    let e = s.add(.pointOnCircle(circle: h, angle: 0))
    let seg = s.add(.lineThrough(a: o, b: e, kind: .segment))
    for angle in [0.0, 1.0, 2.5, -2] {
        if let i = s.objects.firstIndex(where: { $0.id == e }) { s.objects[i].definition = .pointOnCircle(circle: h, angle: angle) }
        guard let l = Solver.evaluate(s)[seg]?.asLine else { Issue.record("segment"); return }
        #expect(near(l.p.distance(to: l.q), 2.0.squareRoot()))
    }
    // 非正半径作不出来
    if let i = s.objects.firstIndex(where: { $0.id == k }) { s.objects[i].definition = .slider(value: 0, min: 0, max: 5, step: 0.5, x: 0, y: 0) }
    #expect(Solver.evaluate(s)[c] == .undefined)
    // 脚本往返
    let back = try ConstructionScript.parse(ConstructionScript.export(s.objects))
    #expect(ConstructionScript.export(back) == ConstructionScript.export(s.objects))
}

@Test func regularPolygonScriptAndErrors() throws {
    let objs = try ConstructionScript.parse("""
    A = point(0, 0)
    B = point(3, 0)
    C = regularVertex(A, B, 3, 2)
    t = polygon(A, B, C)
    """)
    #expect(ConstructionScript.problems(objs).isEmpty)
    #expect(throws: ScriptError.self) { try ConstructionScript.parse("A = point(0,0)\nB = point(1,0)\nC = regularVertex(A, B, 2, 1)") }
    #expect(throws: ScriptError.self) { try ConstructionScript.parse("A = point(0,0)\nB = point(1,0)\nC = regularVertex(A, B, 4, 4)") }
}
