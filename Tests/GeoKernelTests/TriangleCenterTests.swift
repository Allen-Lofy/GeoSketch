import Foundation
import Testing
@testable import GeoKernel

private func near(_ a: Vec2?, _ b: Vec2, _ eps: Double = 1e-12) -> Bool { a.map { $0.distance(to: b) < eps } ?? false }

@Test func rightTriangleCenters() {
    let a = Vec2(0, 0), b = Vec2(4, 0), c = Vec2(0, 3)
    #expect(near(GeoMath.triangleCenter(a, b, c, .circumcenter), Vec2(2, 1.5)))
    #expect(near(GeoMath.triangleCenter(a, b, c, .centroid), Vec2(4.0 / 3, 1)))
    #expect(near(GeoMath.triangleCenter(a, b, c, .orthocenter), a))
    #expect(near(GeoMath.triangleCenter(a, b, c, .incenter), Vec2(1, 1)))
    let (i, r) = GeoMath.incircle(a, b, c)!
    #expect(near(i, Vec2(1, 1)) && abs(r - 1) < 1e-12)
    // 共线：都作不出来
    #expect(GeoMath.triangleCenter(a, b, Vec2(8, 0), .incenter) == nil)
}

@Test func eulerLineAndIncircleTangency() {
    let a = Vec2(-1.3, 0.2), b = Vec2(4.1, -0.7), c = Vec2(1.2, 3.9)
    let o = GeoMath.triangleCenter(a, b, c, .circumcenter)!, g = GeoMath.triangleCenter(a, b, c, .centroid)!
    let h = GeoMath.triangleCenter(a, b, c, .orthocenter)!
    #expect(abs((g - o).cross(h - o)) < 1e-9)            // O、G、H 共线
    #expect((h - o).distance(to: (g - o) * 3) < 1e-9)    // OH = 3 OG
    // 垂心：AH ⊥ BC
    #expect(abs((h - a).dot(c - b)) < 1e-9)
    // 内切圆与三边都相切
    let (i, r) = GeoMath.incircle(a, b, c)!
    for (p, q) in [(a, b), (b, c), (c, a)] {
        #expect(abs(LineGeom(p: p, q: q, kind: .line).distance(to: i) - r) < 1e-9)
    }
}

@Test func compassAndCentersInSketchFollowPoints() throws {
    var objs = try ConstructionScript.parse("""
    A = (0, 0)
    B = (4, 0)
    C = (0, 3)
    I = triangleCenter(A, B, C, incenter)
    k = incircle(A, B, C)
    P = (10, 10)
    c = compass(P, B, C)
    """)
    var g = Solver.evaluate(Sketch(objects: objs))
    let id = { (n: String) in objs.first { $0.name == n }!.id }
    #expect(near(g[id("I")]?.asPoint, Vec2(1, 1)))
    if case .circle(let center, let r)? = g[id("c")] {
        #expect(near(center, Vec2(10, 10)) && abs(r - 5) < 1e-12)
    } else { Issue.record("compass") }
    // 拖动 C：圆规半径随 |BC| 变
    objs[2].definition = .freePoint(x: 0, y: 4)
    g = Solver.evaluate(Sketch(objects: objs))
    if case .circle(_, let r)? = g[id("c")] { #expect(abs(r - 32.0.squareRoot()) < 1e-12) } else { Issue.record("compass 2") }
    #expect(ConstructionScript.export(try ConstructionScript.parse(ConstructionScript.export(objs))) == ConstructionScript.export(objs))
}

@Test func dotlessPointsAndArrowSizeRoundTrip() throws {
    let objs = try ConstructionScript.parse("""
    A = (0, 0)
    B = (3, 1) [dot=false]
    v = vector(A, B) [arrow=1.8, width=2]
    """)
    #expect(objs[1].style.showDot == false)
    #expect(objs[2].style.arrowSize == 1.8)
    let script = ConstructionScript.export(objs)
    #expect(script.contains("dot=false") && script.contains("arrow=1.8"))
    // 旧文件没有这两个字段：默认画圆点、箭头 1 倍
    let old = #"{"color":{"r":0,"g":0,"b":0,"a":1},"lineWidth":1.5,"dash":"solid","pointSize":4,"fillOpacity":0,"marks":0}"#
    let st = try JSONDecoder().decode(Style.self, from: Data(old.utf8))
    #expect(st.showDot && st.arrowSize == 1)
}
