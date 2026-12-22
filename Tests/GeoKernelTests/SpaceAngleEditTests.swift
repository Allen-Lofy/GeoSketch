import Foundation
import Testing
@testable import GeoKernel

private func parse(_ script: String) throws -> SpaceScene { try ConstructionScript.parseSpace(script).scenes[0] }
private func id(_ s: SpaceScene, _ n: String) -> UUID { s.objects.first { $0.name == n }!.id }
private func value(_ s: SpaceScene, _ n: String = "k") -> Double? {
    if case .angle(let k)? = SpaceSolver.solve(s)[id(s, n)] { return k.value }
    return nil
}
private func point(_ s: SpaceScene, _ n: String) -> Vec3 {
    if case .point(let p)? = SpaceSolver.solve(s)[id(s, n)] { return p }
    return Vec3(.nan, .nan, .nan)
}

@Test func setLinePlaneAngle() throws {
    // 斜线绕斜足转，长度、斜足、平面都不变
    var s = try parse("p = planePatch(3, 4)\nA = onPlane3(p, 0.5, -1.2)\nP = point3(-0.2, 0.9, 2)\nO = foot3(P, p)\na = segment3(P, A)\nk = angleMark3(a, p)")
    let length = point(s, "P").distance(to: point(s, "A")), foot = point(s, "A")
    for v in [30.0, 60, 45, 90, 20] {
        try SpaceAngleEdit.set(&s, id(s, "k"), to: v)
        #expect(abs(value(s)! - v) < 1e-9, "\(v)")
        #expect(abs(point(s, "P").distance(to: point(s, "A")) - length) < 1e-9 && point(s, "A").distance(to: foot) < 1e-12)
        #expect(point(s, "P").z > 0)
    }
    // 平面写在前面也一样
    var t = try parse("p = planePatch(3, 4)\nA = onPlane3(p, 0.5, -1.2)\nP = point3(-0.2, 0.9, 2)\na = segment3(P, A)\nk = angleMark3(p, a)")
    try SpaceAngleEdit.set(&t, id(t, "k"), to: 30)
    #expect(abs(value(t)! - 30) < 1e-9)
}

@Test func setDihedralAngle() throws {
    let script = """
        A = point3(1.3, 0, 0)
        B = point3(-1.3, 0, 0)
        C = point3(-1.3, 2.6, 0)
        D = point3(1.3, 2.6, 0)
        E = point3(-1.3, 0.8, 2.2)
        F = point3(1.3, 0.8, 2.2)
        g = polygon3(A, B, C, D)
        h = polygon3(A, B, E, F)

        """
    for order in ["h, g", "g, h"] {
        var s = try parse(script + "k = angleMark3(\(order))")
        for v in [60.0, 120, 90, 30, 150] {
            try SpaceAngleEdit.set(&s, id(s, "k"), to: v)
            #expect(abs(value(s)! - v) < 1e-9, "\(order) \(v)")
        }
        // 水平的底面不动，翻的是另一个面
        #expect(point(s, "C") == Vec3(-1.3, 2.6, 0) && point(s, "D") == Vec3(1.3, 2.6, 0))
        #expect(abs(point(s, "E").distance(to: point(s, "F")) - 2.6) < 1e-9)
        #expect(throws: SpaceAngleEdit.Failure.self) { try SpaceAngleEdit.set(&s, id(s, "k"), to: 180) }
    }
}

@Test func setLineAndPointAngles() throws {
    // 异面直线
    var s = try parse("A = point3(0, 0, 0)\nB = point3(2, 0, 0)\nC = point3(0, 1, 2)\nD = point3(1, 2, 2.5)\na = segment3(A, B)\nb = segment3(C, D)\nk = angleMark3(a, b)")
    for v in [60.0, 35, 90] { try SpaceAngleEdit.set(&s, id(s, "k"), to: v); #expect(abs(value(s)! - v) < 1e-9) }
    // ∠AVC
    var t = try parse("A = point3(2, 0, 0)\nV = point3(0, 0, 0)\nC = point3(0, 1, 2)\nk = angleMark3(A, V, C)")
    for v in [60.0, 135] { try SpaceAngleEdit.set(&t, id(t, "k"), to: v); #expect(abs(value(t)! - v) < 1e-9) }
    #expect(point(t, "C") == Vec3(0, 1, 2) || point(t, "A") == Vec3(2, 0, 0))
}

@Test func setAngleByHeight() throws {
    // PA ⊥ 底面：P 只能沿垂线动，PC 和底面成 45° 时 PA = AC
    var s = try parse("A = point3(0, 0, 0)\nB = point3(2, 0, 0)\nC = point3(0, 3, 0)\nP = point3(\"x(A)\", \"y(A)\", 2)\ng = polygon3(A, B, C)\nl = segment3(P, C)\nk = angleMark3(l, g)")
    try SpaceAngleEdit.set(&s, id(s, "k"), to: 45)
    #expect(abs(value(s)! - 45) < 1e-6 && abs(point(s, "P").z - 3) < 1e-6 && point(s, "A") == .zero)
    // 正四棱锥：侧棱和底面的角靠改高
    var q = try parse("s = pyramid3(none, 4, 2, 3)\nA = vertex3(s, 0)\nB = vertex3(s, 1)\nC = vertex3(s, 2)\nP = vertex3(s, 4)\nl = segment3(P, A)\ng = polygon3(A, B, C)\nk = angleMark3(l, g)")
    #expect(SpaceAngleEdit.canEdit(q, id(q, "k")))
    try SpaceAngleEdit.set(&q, id(q, "k"), to: 60)
    #expect(abs(value(q)! - 60) < 1e-6)
}

@Test func fixedAnglesStay() throws {
    // 正方体里的角、垂线的直角改不了，图形不变
    var c = try parse("s = cube(none, 2)\nA = vertex3(s, 0)\nB = vertex3(s, 1)\nG = vertex3(s, 6)\na = segment3(A, B)\nb = segment3(A, G)\nk = angleMark3(a, b)")
    #expect(!SpaceAngleEdit.canEdit(c, id(c, "k")))
    let old = c
    #expect(throws: SpaceAngleEdit.Failure.self) { try SpaceAngleEdit.set(&c, id(c, "k"), to: 30) }
    #expect(c == old)
    var n = try parse("p = planePatch(3, 4)\nO = onPlane3(p, 0, 0)\nn = perp3(O, p)\nP = onLine3(n, 2)\nl = segment3(P, O)\nA = onPlane3(p, 1, -0.6)\na = segment3(O, A)\nk = angleMark3(l, a)")
    let before = n
    #expect(throws: SpaceAngleEdit.Failure.self) { try SpaceAngleEdit.set(&n, id(n, "k"), to: 60) }
    #expect(n == before)
}

@Test func anglesKeepFeetInsideThePlane() throws {
    // 斜线上端在过垂足的垂线上：垂足移动、高度变，斜线长度不变
    var s = try parse("p = planePatch(3, 4)\nA = onPlane3(p, 0.5, -1.2)\nO = onPlane3(p, -0.2, 0.9)\nn = perp3(O, p)\nP = onLine3(n, 2)\na = segment3(P, A)\nk = angleMark3(a, p)")
    let length = point(s, "P").distance(to: point(s, "A"))
    for v in [60.0, 30, 80, 45] {
        try SpaceAngleEdit.set(&s, id(s, "k"), to: v)
        #expect(abs(value(s)! - v) < 1e-7 && abs(point(s, "P").distance(to: point(s, "A")) - length) < 1e-7, "\(v)")
        #expect(abs(point(s, "O").z) < 1e-9 && abs(point(s, "O").y) <= 2 && point(s, "A").distance(to: Vec3(0.5, -1.2, 0)) < 1e-12)
    }
    // 自由的 P：转下去垂足会出平面时，改成降低高度
    var t = try parse("p = planePatch(3, 2.6)\nA = onPlane3(p, 0, -0.5)\nP = point3(0, 0.8, 2.5)\nO = foot3(P, p)\na = segment3(P, A)\nk = angleMark3(a, p)")
    try SpaceAngleEdit.set(&t, id(t, "k"), to: 20)
    #expect(abs(value(t)! - 20) < 1e-6 && abs(point(t, "O").y - 0.8) < 1e-9)
}
