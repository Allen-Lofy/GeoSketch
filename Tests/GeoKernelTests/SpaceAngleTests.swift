import Foundation
import Testing
@testable import GeoKernel

private func angle(_ script: String) throws -> (SpaceAngle?, Double?) {
    let scene = try ConstructionScript.parseSpace(script).scenes[0]
    let g = SpaceSolver.solve(scene)
    guard let o = scene.objects.last, case .angle(let k) = g[o.id] else { return (nil, nil) }
    let shown = try ExprParser.parse("angle3(\(o.name))").evaluate(EvalContext.of(scene, geometry: g))
    return (k, shown)
}

private let cube = """
c = cube(none, 4, ox=2, oy=2)
A = vertex3(c, 0)
B = vertex3(c, 1)
C = vertex3(c, 2)
D = vertex3(c, 3)
E = vertex3(c, 4)
F = vertex3(c, 5)
G = vertex3(c, 6)
H = vertex3(c, 7)

"""

@Test func angleBetweenLines() throws {
    // 正方体里异面的面对角线 BE 和 AC：60°
    let (k, shown) = try angle(cube + "s = segment3(B, E)\nt = segment3(A, C)\nk = angleMark3(s, t)")
    let a = try #require(k)
    #expect(a.kind == .lines(skew: true) && abs(a.value - 60) < 1e-9 && shown == a.value)
    // 顶点在第一条线的端点上，平移后的线和第二条一样长、平行
    #expect(a.helpers.count == 1)
    let h = a.helpers[0]
    // 在 E 处平移成 EG，落在正方体的面对角线上
    #expect(h.a.distance(to: Vec3(4, 0, 4)) < 1e-9 && h.b.distance(to: Vec3(0, 4, 4)) < 1e-9)
    #expect(h.a == a.vertex && abs((h.b - h.a).length - 4 * 2.0.squareRoot()) < 1e-9)
    // 相交（有公共端点）：取锐角
    let (m, _) = try angle(cube + "s = segment3(A, G)\nt = segment3(A, B)\nk = angleMark3(s, t)")
    let b = try #require(m)
    #expect(b.kind == .lines(skew: false) && abs(cos(b.value * .pi / 180) - 1 / 3.0.squareRoot()) < 1e-12)
    #expect(b.helpers.isEmpty)
    // 平行：没有角
    #expect(try angle(cube + "s = segment3(A, B)\nt = segment3(D, C)\nk = angleMark3(s, t)").0 == nil)
    // 异面垂直
    #expect(try angle(cube + "s = segment3(A, B)\nt = segment3(C, G)\nk = angleMark3(s, t)").0?.value == 90)
}

@Test func angleBetweenLineAndPlane() throws {
    // 体对角线 AG 和底面：sin = √3/3
    let (k, _) = try angle(cube + "s = segment3(A, G)\np = plane(A, B, C)\nk = angleMark3(p, s)")
    let a = try #require(k)
    #expect(a.kind == .linePlane && abs(sin(a.value * .pi / 180) - 1 / 3.0.squareRoot()) < 1e-12)
    // 从 G 向底面作垂线，垂足是 C，射影是 AC
    let r = try #require(a.right)
    #expect(a.vertex.distance(to: Vec3(4, 0, 0)) < 1e-9 && r.corner.distance(to: Vec3(0, 4, 0)) < 1e-9)
    #expect(a.helpers.count == 2)
    // 垂直、平行
    #expect(try angle(cube + "s = segment3(A, E)\np = plane(A, B, C)\nk = angleMark3(s, p)").0?.value == 90)
    #expect(try angle(cube + "s = segment3(E, F)\np = plane(A, B, C)\nk = angleMark3(s, p)").0 == nil)
}

@Test func dihedralAngle() throws {
    // 二面角 A₁-BD-A：tan = √2
    let (k, _) = try angle(cube + "p = plane(E, B, D)\nq = plane(A, B, D)\nk = angleMark3(p, q)")
    let a = try #require(k)
    #expect(a.kind == .planes && abs(tan(a.value * .pi / 180) - 2.0.squareRoot()) < 1e-12)
    // 平面角的两边都垂直于棱，顶点在棱上
    let l = Vec3(4, 4, 0) - Vec3(0, 0, 0)
    #expect(abs(a.u.dot(l)) < 1e-9 && abs(a.v.dot(l)) < 1e-9)
    // 换一侧的半平面：补角（钝角）。angle3(p, q) 仍然给锐角
    let (m, _) = try angle(cube + "p = plane(E, B, D)\nq = plane(C, B, D)\nk = angleMark3(p, q)")
    #expect(abs(try #require(m).value + a.value - 180) < 1e-9)
    // 相邻的两个面
    #expect(try angle(cube + "p = plane(A, B, C)\nq = plane(A, B, F)\nk = angleMark3(p, q)").0?.value == 90)
}

@Test func angleScriptRoundTrip() throws {
    let board = try ConstructionScript.parseSpace(cube + "s = segment3(A, G)\np = plane(A, B, C)\nang1 = angleMark3(s, p) [label=\"{{angle3(ang1)}}°\"]")
    let text = ConstructionScript.export(board)
    #expect(text.contains("ang1 = angleMark3(s, p)"))
    #expect(ConstructionScript.export(try ConstructionScript.parseSpace(text)) == text)
}
