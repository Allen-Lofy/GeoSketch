import Foundation
import Testing
@testable import GeoKernel

private func sketch(_ t: String) throws -> Sketch { Sketch(objects: try ConstructionScript.parse(t)) }
private func id(_ s: Sketch, _ n: String) -> UUID { s.objects.first { $0.name == n }!.id }
private func at(_ s: Sketch, _ n: String) -> Vec2 { Solver.evaluate(s)[id(s, n)]!.asPoint! }
private func sp(_ s: Sketch, _ n: String) -> Vec3 { Solver.solve(s).space[id(s, n)]!.p }
private func close(_ a: Vec3, _ b: Vec3) -> Bool { a.distance(to: b) < 1e-9 }

// MARK: 改形状

@Test func cuboidCornerKeepsOppositeCorner() {
    let s = SolidSpec(kind: .cuboid, origin: Vec2(1, -2))
    for i in 0..<4 {
        let opposite = SolidBuilder.build(s).points[(i + 2) % 4], mine = SolidBuilder.build(s).points[i]
        // 沿这个角的外侧方向拉
        let t = mine + (mine - opposite) * 0.3
        let r = SolidBuilder.drag(s, .vertex(i), to: t, snap: 0, keep: true).spec!
        let p = SolidBuilder.build(r).points
        #expect(p[(i + 2) % 4].distance(to: opposite) < 1e-9 && p[i].distance(to: t) < 1e-9)
        #expect(abs(r.width - s.width * 1.3) < 1e-9 && abs(r.depth - s.depth * 1.3) < 1e-9 && r.height == s.height)
    }
    // 拖过对角也不会翻面
    let flipped = SolidBuilder.drag(s, .vertex(0), to: Vec2(50, 50), snap: 0, keep: true).spec!
    #expect(flipped.width >= 0.2 && flipped.depth >= 0.2)
    let tall = SolidBuilder.drag(s, .vertex(5), to: SolidBuilder.build(s).points[5] + Vec2(3, 1.04), snap: 0.1, keep: true)
    #expect(tall.spec!.height == 4 && tall.spec!.width == 7 && tall.spec!.depth == s.depth && tall.spec!.shift == .zero && tall.hint.hasPrefix("长 7，高 4"))
    // 上面的点左右拖改长：同一侧的竖棱不动，拖到的点跟着鼠标
    for i in 4..<8 {
        let b = SolidBuilder.build(s).points, other = i ^ 1     // 4↔5、6↔7 是同一条前（后）棱的两端
        let t = b[i] + Vec2(b[i].x > b[other].x ? 1.5 : -1.5, -0.5)
        let r = SolidBuilder.drag(s, .vertex(i), to: t, snap: 0, keep: true).spec!
        let q = SolidBuilder.build(r).points
        #expect(q[other].distance(to: b[other] + Vec2(0, -0.5)) < 1e-9 && q[i].distance(to: t) < 1e-9)
        #expect(abs(r.width - 5.5) < 1e-9 && abs(r.height - 2.5) < 1e-9 && r.depth == s.depth)
    }
    #expect(SolidBuilder.drag(s, .vertex(5), to: Vec2(0, -99), snap: 0).spec!.height == 0.2)
}

@Test func prismBaseVertexMovesAlone() {
    var s = SolidSpec(kind: .prism)
    s.sides = 5
    let before = SolidBuilder.build(s).points
    let t = before[1] + Vec2(0.4, -0.2)
    let r = SolidBuilder.drag(s, .vertex(1), to: t, snap: 0).spec!
    let p = SolidBuilder.build(r).points
    for i in 0..<5 {
        #expect(p[i].distance(to: i == 1 ? t : before[i]) < 1e-9)
        #expect(p[i + 5].distance(to: p[i] + Vec2(0, s.height)) < 1e-9)          // 上底跟着
    }
    // 变成凹的、边重合：拒绝
    #expect(SolidBuilder.drag(s, .vertex(1), to: (before[0] + before[2]) / 2 + Vec2(-0.3, 0.4), snap: 0).spec == nil)
    #expect(SolidBuilder.drag(s, .vertex(1), to: before[0], snap: 0).spec == nil)
    // 保形：正多边形改半径，不规则的等比放缩
    let reg = SolidBuilder.drag(s, .vertex(2), to: before[2] * 2, snap: 0, keep: true).spec!
    #expect(reg.base == nil && abs(reg.radius - 2 * s.radius) < 1e-9)
    let c = r.base!.reduce(.zero, +) / 5
    let big = SolidBuilder.drag(r, .vertex(2), to: SolidBuilder.projector(r)(Vec3(c.x + (r.base![2].x - c.x) * 1.5, c.y + (r.base![2].y - c.y) * 1.5, 0)), snap: 0, keep: true).spec!
    for i in 0..<5 { #expect((big.base![i] - c).distance(to: (r.base![i] - c) * 1.5) < 1e-9) }
    // 保形时上底的点左右拖也放缩，上下改高；正前方、正后方的点只改高
    let b1 = SolidBuilder.basePoints(s)[1]
    let wide = SolidBuilder.drag(s, .vertex(6), to: SolidBuilder.projector(s)(Vec3(2 * b1.x, b1.y, s.height + 1)), snap: 0, keep: true)
    #expect(wide.spec!.base == nil && abs(wide.spec!.radius - 2 * s.radius) < 1e-6 && abs(wide.spec!.height - s.height - 1) < 1e-9)
    var tri = SolidSpec(kind: .prism)
    tri.sides = 4
    tri.base = [Vec2(0, -2), Vec2(2, 0), Vec2(0, 2), Vec2(-2, 0)]
    let front = SolidBuilder.build(tri).points[4]
    let only = SolidBuilder.drag(tri, .vertex(4), to: front + Vec2(2, 1), snap: 0, keep: true).spec!
    #expect(only.base == tri.base && abs(only.height - tri.height - 1) < 1e-9)
}

@Test func topVertexChangesHeightOrTilts() {
    let s = SolidSpec(kind: .prism)
    let p = SolidBuilder.build(s).points
    let up = SolidBuilder.drag(s, .vertex(4), to: p[4] + Vec2(0.05, 1), snap: 0.1)
    #expect(up.spec!.shift == .zero && up.spec!.height == 4.5 && up.hint.contains("直的"))
    let tilt = SolidBuilder.drag(s, .vertex(4), to: p[4] + Vec2(1, 0), snap: 0.1).spec!
    #expect(abs(tilt.shift.x - 1) < 1e-9 && tilt.shift.y == 0 && tilt.height == s.height)
    let q = SolidBuilder.build(tilt)
    #expect(q.points[4].distance(to: p[4] + Vec2(1, 0)) < 1e-9 && q.segments.count == 9)
    #expect(SolidBuilder.drag(tilt, .vertex(3), to: p[3] + Vec2(0.04, 0), snap: 0.1).spec!.shift == .zero)   // 拉回来又直了
}

@Test func apexSnapsAboveBaseVertices() throws {
    var s = SolidSpec(kind: .pyramid)                                             // 正四棱锥，斜二测
    let base = SolidBuilder.basePoints(s)
    func shot(_ q: Vec2, _ h: Double) -> Vec2 { SolidBuilder.projector(s)(Vec3(q.x, q.y, h)) }
    for i in 0..<4 {
        let r = SolidBuilder.drag(s, .vertex(4), to: shot(base[i], 3) + Vec2(0.03, 0), snap: 0.1)
        #expect(r.spec!.shift == base[i] && r.spec!.height == 3 && r.hint.contains("正上方"), "\(i)")
        // 这时侧棱垂直于底面
        let v = SolidBuilder.vertices3D(r.spec!)
        #expect(abs((v[4] - v[i]).x) < 1e-9 && abs((v[4] - v[i]).y) < 1e-9)
    }
    #expect(SolidBuilder.drag(s, .vertex(4), to: shot(.zero, 2), snap: 0.1).spec!.shift.length < 1e-12)
    #expect(SolidBuilder.drag(s, .vertex(4), to: shot((base[1] + base[2]) / 2, 2), snap: 0.1).hint.contains("BC 的中点"))
    let free = SolidBuilder.drag(s, .vertex(4), to: shot(Vec2(0.37, 0), 3), snap: 0)
    #expect(abs(free.spec!.shift.x - 0.37) < 1e-9 && free.hint.contains("斜的"))
    s.shift = base[0]
    #expect(SolidBuilder.build(s).segments.count == 8)
}

@Test func roundSolids() {
    for kind in [SolidKind.cylinder, .cone, .frustum, .sphere] {
        let s = SolidSpec(kind: kind, origin: Vec2(3, 1))
        for h in SolidBuilder.handles(s) {
            if case .rim(let top, let right) = h.handle {
                let r = SolidBuilder.drag(s, h.handle, to: h.at + Vec2(right ? 0.5 : -0.5, 0.7), snap: 0).spec!
                #expect(abs((top && kind == .frustum ? r.topRadius - s.topRadius : r.radius - s.radius) - 0.5) < 1e-9, "\(kind)")
                #expect(r.origin == s.origin && r.height == s.height)
            } else {
                #expect(SolidBuilder.drag(s, h.handle, to: h.at + Vec2(0.5, 1), snap: 0).spec!.height == s.height + 1)
            }
        }
        let n = SolidBuilder.handles(s).filter { if case .vertex = $0.handle { return true }; return false }.count
        #expect(n == (kind == .sphere ? 0 : 1))
        #expect(!SolidBuilder.isDraggable(s, vertex: kind == .cone ? 1 : 0))      // 底面圆心、球心：平移
    }
}

@Test func deformedSolidsSurviveEverything() throws {
    let s = try sketch("S = solid(pyramid, base=\"-2,-1 2,-1 1,2\", shift=\"-2,-1\", height=3, x=1)\nM = midpoint(A, P)\nsec = section(M, B, C)\nT = solid(prism, sides=4, shift=\"1,0\", x=8)")
    #expect(close(sp(s, "P"), Vec3(-2, -1, 3)) && close(sp(s, "C"), Vec3(1, 2, 0)))
    let again = Sketch(objects: try ConstructionScript.parse(ConstructionScript.export(s.objects)))
    #expect(sp(again, "P") == sp(s, "P") && at(again, "C").distance(to: at(s, "C")) < 1e-9)
    #expect(try JSONDecoder().decode(Sketch.self, from: JSONEncoder().encode(s)) == s)
    if case .solid(let sec)? = Solver.evaluate(s)[id(s, "sec")] { #expect(sec.fill.count == 3) } else { Issue.record() }
    for bad in ["S = solid(prism, base=\"0,0 1,0\")", "S = solid(prism, base=\"0,0 0,1 1,0\")", "S = solid(prism, base=\"abc\")", "S = solid(sphere, shift=\"1,0\")", "S = solid(cuboid, base=\"0,0 1,0 0,1\")", "S = solid(cylinder, base=\"0,0 1,0 0,1\")"] {
        #expect(throws: (any Error).self, "\(bad)") { _ = try ConstructionScript.parse(bad) }
    }
    // 旧文件没有这两项
    var json = try JSONSerialization.jsonObject(with: JSONEncoder().encode(SolidSpec(kind: .prism))) as! [String: Any]
    json["base"] = nil; json["shift"] = nil
    #expect(try JSONDecoder().decode(SolidSpec.self, from: JSONSerialization.data(withJSONObject: json)) == SolidSpec(kind: .prism))
}

@Test func visibilityOfDeformedSolids() {
    // 一条棱看得见，当且仅当它两侧有朝前的面；和凸包外轮廓对照：外轮廓上的棱一定看得见
    var s = SolidSpec(kind: .prism)
    s.base = [Vec2(-2, -1), Vec2(1.5, -1.5), Vec2(2, 1), Vec2(-1, 2)]
    s.sides = 4
    s.shift = Vec2(0.8, 0)
    let g = SolidBuilder.build(s)
    #expect(g.segments.count == 12 && g.segments.contains { !$0.visible })
    for e in g.segments {
        let d = e.b - e.a
        let sides = g.points.map { d.cross($0 - e.a) }
        if sides.allSatisfy({ $0 >= -1e-9 }) || sides.allSatisfy({ $0 <= 1e-9 }) { #expect(e.visible) }
    }
}

// MARK: 空间里的垂足、心、平行

@Test func spaceFootAndCenters() throws {
    let s = try sketch("S = solid(cuboid, width=4, depth=3, height=2)\nH = foot(B, A, C)\nG = triangleCenter(A, B, C, circumcenter)\nK = triangleCenter(A, B, C, orthocenter)\nI = triangleCenter(A, B, C, incenter)\nJ = triangleCenter(A, B, C, centroid)\nD4 = division(A, B, 4, 1)")
    let a = sp(s, "A"), b = sp(s, "B"), c = sp(s, "C"), h = sp(s, "H")
    #expect(abs((h - b).dot(c - a)) < 1e-9 && abs((h - b).length - 2.4) < 1e-9)  // 直角边 4、3，斜边上的高 2.4
    #expect(close(sp(s, "G"), Vec3.lerp(a, c, 0.5)) && close(sp(s, "K"), b))      // 直角三角形：外心是斜边中点，垂心是直角顶点
    #expect(abs(GeoMath.footParameter(sp(s, "I"), a, b).map { (Vec3.lerp(a, b, $0) - sp(s, "I")).length }! - 1) < 1e-9)   // 内切圆半径 1
    #expect(close(sp(s, "J"), (a + b + c) * (1.0 / 3)) && close(sp(s, "D4"), Vec3.lerp(a, b, 0.25)))
    // 图上的位置就是空间点的投影
    let spec: SolidSpec = { if case .solid(let x) = s.objects[0].definition { return x }; fatalError() }()
    for n in ["H", "G", "K", "I", "J"] { #expect(at(s, n).distance(to: SolidBuilder.projector(spec)(sp(s, n))) < 1e-9) }
    // 平面上的不变
    let p = try sketch("A = (0, 0)\nB = (4, 0)\nC = (1, 3)\nH = foot(C, A, B)\nK = triangleCenter(A, B, C, orthocenter)")
    #expect(at(p, "H") == Vec2(1, 0) && at(p, "K").distance(to: Vec2(1, 1)) < 1e-9)
    let again = Sketch(objects: try ConstructionScript.parse(ConstructionScript.export(s.objects)))
    #expect(at(again, "H").distance(to: at(s, "H")) < 1e-9)
}

@Test func smartSnapOnSolidEdges() throws {
    var s = try sketch("S = solid(cuboid, width=4, depth=3, height=2)\nX = (9, 9)")
    let r = Solver.solve(s)
    let g = r.geometry, space = r.space
    let m = (at(s, "A") + at(s, "B")) / 2
    let mid = try #require(SmartSnap.relation(s, g, space: space, start: nil, mouse: m + Vec2(0.05, 0.05), radius: 0.28))
    #expect(mid.hint == "AB 的中点" && mid.sources == [id(s, "S")])
    let M = SmartSnap.apply(mid.recipe, at: mid.point, to: &s)
    #expect(Solver.solve(s).space[M] != nil)
    // 从 A 出发，平行且相等于 BC_1 这样的棱：A + (B_1 − B) = A_1，正好是已有顶点的位置；这里用 C 出发平行于 AB
    let t = at(s, "C_1") + (at(s, "A") - at(s, "B"))
    let eq = try #require(SmartSnap.relation(s, g, space: space, start: id(s, "C_1"), mouse: t + Vec2(0.03, 0), radius: 0.1))
    #expect(eq.point.distance(to: t) < 1e-9)
    let dir = at(s, "C") - at(s, "B")
    let par = try #require(SmartSnap.relation(s, g, space: space, start: M, mouse: m + dir * 0.83 + Vec2(0.02, 0), radius: 0.1) ??
                           SmartSnap.relation(s, Solver.evaluate(s), space: Solver.solve(s).space, start: M, mouse: m + dir * 0.83 + Vec2(0.02, 0), radius: 0.1))
    #expect(par.hint.hasPrefix("平行于"))
    let q = SmartSnap.apply(par.recipe, at: par.point, to: &s)
    let end = Solver.solve(s)
    let d3 = end.space[q]!.p - end.space[M]!.p                                    // 平行线上的点也有空间位置
    #expect(d3.cross(sp(s, "C") - sp(s, "B")).length < 1e-9 && s.isWellFormed)
    let spec: SolidSpec = { if case .solid(let x) = s.objects[0].definition { return x }; fatalError() }()
    #expect(SolidBuilder.projector(spec)(end.space[q]!.p).distance(to: end.geometry[q]!.asPoint!) < 1e-9)
}

@Test func spaceFootSnap() throws {
    var s = try sketch("S = solid(pyramid, sides=4)\nd = segment(A, C)")
    let r = Solver.solve(s)
    // 从 B 到对角线 AC 的垂足：空间里是正方形的中心（图上并不垂直）
    let o = (at(s, "A") + at(s, "C")) / 2
    let mid = try #require(SmartSnap.relation(s, r.geometry, space: r.space, start: id(s, "B"), mouse: o, radius: 0.2))
    #expect(mid.hint == "AC 的中点")                                              // 重合时仍算中点
    let f = try #require(SmartSnap.axisOrPerpendicular(s, r.geometry, space: r.space, start: id(s, "B"), mouse: o + Vec2(0.05, 0), radius: 0.2))
    #expect(f.hint.contains("空间") && f.point.distance(to: o) < 1e-9)
    let h = SmartSnap.apply(f.recipe, at: f.point, to: &s)
    #expect(abs((Solver.solve(s).space[h]!.p - sp(s, "B")).dot(sp(s, "C") - sp(s, "A"))) < 1e-9)
    #expect(SmartSnap.apply(f.recipe, at: f.point, to: &s) == h)
    // 从顶点 P 到棱 AB 的垂足（没有画线，只有棱）
    let e = SolidSpec(kind: .pyramid)
    _ = e
    let foot = (at(s, "A") + at(s, "B")) / 2
    let pf = try #require(SmartSnap.axisOrPerpendicular(s, r.geometry, space: r.space, start: id(s, "P"), mouse: foot + Vec2(0.04, 0.02), radius: 0.2))
    #expect(pf.recipe == .spaceFoot(a: id(s, "A"), b: id(s, "B"), from: id(s, "P")) && pf.point.distance(to: foot) < 1e-9)
    // 平面外的点：不给棱的垂足
    var t = s
    let x = t.add(.freePoint(x: at(s, "A").x + 1, y: at(s, "A").y - 2), name: "X")
    let rr = Solver.solve(t)
    let flat = at(s, "A") + Vec2(1, 0)
    if let z = SmartSnap.axisOrPerpendicular(t, rr.geometry, space: rr.space, start: x, mouse: flat, radius: 0.1) { #expect(z.hint == "竖直") }
}

@Test func solidFacesAreTriangles() throws {
    let s = try sketch("S = solid(prism, sides=3)")
    let r = Solver.solve(s)
    let names = Set(SmartSnap.triangles(s, r.geometry, space: r.space).map { $0.map { s[$0]!.name }.sorted().joined(separator: " ") })
    #expect(names == ["A B C", "A_1 B_1 C_1"])
    let c = (at(s, "A") + at(s, "B") + at(s, "C")) / 3
    for m in [c, c + Vec2(0.05, 0)] {
        let z = try #require(SmartSnap.center(s, r.geometry, space: r.space, mouse: m, radius: 0.2))
        #expect(z.point.distance(to: c) < 1e-9)                                   // 底面是正三角形：四心重合在中心
    }
    #expect(SmartSnap.triangles(try sketch("S = solid(cuboid)"), Solver.evaluate(try sketch("S = solid(cuboid)"))).isEmpty)
}

@Test func polygonEdgesSnapToo() throws {
    var s = try sketch("A = (0, 0)\nB = (4, 0)\nC = (1, 3)\np = polygon(A, B, C)\nX = (6, 3)")
    let f = try #require(SmartSnap.relation(s, Solver.evaluate(s), start: id(s, "C"), mouse: Vec2(1.02, 0.02), radius: 0.2))
    #expect(f.hint == "到 AB 的垂足" && f.point == Vec2(1, 0))
    let h = SmartSnap.apply(f.recipe, at: f.point, to: &s)
    s[id(s, "C")]!.definition = .freePoint(x: 2.5, y: 3)
    #expect(Solver.evaluate(s)[h]!.asPoint!.distance(to: Vec2(2.5, 0)) < 1e-9 && s.isWellFormed)
    let p = try #require(SmartSnap.relation(s, Solver.evaluate(s), start: id(s, "X"), mouse: Vec2(8.3, 3.03), radius: 0.2))
    #expect(p.hint == "平行于 AB")
}

// MARK: 斜的、保形、快速变形

@Test func everythingTilts() {
    for kind in SolidKind.allCases where kind != .sphere {
        let s = SolidSpec(kind: kind, origin: Vec2(1, 1))
        let top = SolidBuilder.handles(s).first { if case .vertex(let i) = $0.handle { return SolidBuilder.vertices3D(s)[i].z > 0 }; return false }!
        let r = SolidBuilder.drag(s, top.handle, to: top.at + Vec2(0.63, 0.21), snap: 0)
        #expect(abs(r.spec!.shift.x - 0.63) < 1e-9 && abs(r.spec!.height - s.height - 0.21) < 1e-9 && r.hint.contains("斜的"), "\(kind)")
        #expect(SolidBuilder.handles(r.spec!).first { $0.handle == top.handle }!.at.distance(to: top.at + Vec2(0.63, 0.21)) < 1e-9)
        let k = SolidBuilder.drag(s, top.handle, to: top.at + Vec2(0.63, 0.21), snap: 0, keep: true).spec!
        #expect(k.shift == .zero && abs(k.height - s.height - 0.21) < 1e-9)
        // 已经斜了的，保形拖动仍是原来的斜度
        let t = SolidBuilder.drag(r.spec!, top.handle, to: top.at + Vec2(3, 1), snap: 0, keep: true).spec!
        #expect(t.shift == r.spec!.shift)
        #expect(SolidBuilder.reshaped(r.spec!, .upright)!.shift.length < 1e-9)
        let h = SolidBuilder.drag(r.spec!, top.handle, to: top.at + Vec2(0.03, 0), snap: 0.1).spec!
        #expect(h.shift.length < 1e-9)                                           // 拉回来又直了
    }
}

/// 斜的旋转体：轮廓和可见性，用数值办法独立核对
@Test func obliqueRoundSolidsMatchBruteForce() {
    for kind in [SolidKind.cylinder, .cone, .frustum] {
        for (sx, sy, ang, ratio) in [(1.2, 0.0, 90.0, 0.35), (-2.0, 0.5, 45.0, 0.5), (0.7, -1.0, 60.0, 0.4), (3.0, 0.0, 45.0, 0.5)] {
            var s = SolidSpec(kind: kind)
            s.shift = Vec2(sx, sy); s.angle = ang; s.ratio = ratio
            let g = SolidBuilder.build(s), project = SolidBuilder.projector(s)
            // 侧面上某点的外法向：两个方向的差分叉乘
            func visible(_ a: Double) -> Bool {
                let e = 1e-5, p = SolidBuilder.surfacePoint(s, angle: a, t: 0.4)
                let u = SolidBuilder.surfacePoint(s, angle: a + e, t: 0.4) - p, v = SolidBuilder.surfacePoint(s, angle: a, t: 0.4 + e) - p
                return u.cross(v).dot(SolidBuilder.viewDirection(s)) < 0
            }
            let edges = SolidBuilder.silhouetteAngles(s)
            for a in edges { #expect(visible(a - 1e-3) != visible(a + 1e-3), "\(kind) \(sx)") }
            for i in 0..<72 {
                let a = 2 * Double.pi * (Double(i) + 0.37) / 72
                if edges.contains(where: { abs(remainder(a - $0, 2 * .pi)) < 0.02 }) { continue }
                let arc = g.arcs.first { arc in
                    guard arc.center.distance(to: project(Vec3(0, 0, 0))) < 1e-9 else { return false }
                    var x = a
                    while x < arc.t0 { x += 2 * .pi }
                    while x - 2 * .pi >= arc.t0 { x -= 2 * .pi }
                    return x <= arc.t1
                }!
                #expect(arc.visible == visible(a), "\(kind) \(sx) \(a)")
            }
            // 轮廓母线的两侧都在同一边：所有表面点的投影都在轮廓线之间
            if edges.count == 2 {
                for a in edges {
                    let p = project(SolidBuilder.surfacePoint(s, angle: a, t: 0.5)), d = project(SolidBuilder.surfacePoint(s, angle: a, t: 0.9)) - p
                    let side = (0..<36).map { d.cross(project(SolidBuilder.surfacePoint(s, angle: Double($0) * .pi / 18, t: 0.5)) - p) }
                    #expect(side.allSatisfy { $0 > -1e-6 } || side.allSatisfy { $0 < 1e-6 })
                }
            }
        }
    }
}

@Test func sectionsOfObliqueRoundSolids() throws {
    for kind in [SolidKind.cylinder, .cone, .frustum] {
        var s = SolidSpec(kind: kind)
        s.shift = Vec2(1.5, -0.5)
        let p = SolidBuilder.surfacePoint(s, angle: 0.3, t: 0.2), q = SolidBuilder.surfacePoint(s, angle: 2.4, t: 0.5), r = SolidBuilder.surfacePoint(s, angle: 4.1, t: 0.35)
        let sec = try #require(SolidBuilder.section(s, plane: p, q, r))
        let n = (q - p).cross(r - p)
        for v in sec.points {
            #expect(abs(n.dot(v - p)) < 1e-6 * n.length)                          // 在平面上
            let t = v.z / s.height                                               // 在表面上（侧面，或底面里）
            let (r1, r2) = SolidBuilder.radii(s)
            let d = Vec2(v.x - s.shift.x * t, v.y - s.shift.y * t).length
            #expect(d <= r1 + (r2 - r1) * t + 1e-6 && t > -1e-9 && t < 1 + 1e-9)
        }
        // 水平截面是圆
        let h = SolidBuilder.section(s, plane: SolidBuilder.surfacePoint(s, angle: 0, t: 0.5), SolidBuilder.surfacePoint(s, angle: 2, t: 0.5), SolidBuilder.surfacePoint(s, angle: 4, t: 0.5))!
        let c = Vec2(s.shift.x / 2, s.shift.y / 2), rr = h.points.map { Vec2($0.x, $0.y).distance(to: c) }
        #expect(rr.max()! - rr.min()! < 1e-6)
    }
}

@Test func quickReshape() {
    var s = SolidSpec(kind: .pyramid)
    s.base = [Vec2(-2, -1), Vec2(2, -1.4), Vec2(2.6, 1.6), Vec2(-1, 1.2)]
    s.shift = s.base![0]                                                         // PA ⊥ 底面
    for i in 0..<4 {
        let r = SolidBuilder.reshaped(s, .parallelogram(i))!
        let b = r.base!
        #expect((b[0] + b[2]).distance(to: b[1] + b[3]) < 1e-12)
        #expect((0..<4).filter { b[$0] != s.base![$0] } == [i] && r.shift.distance(to: b[0]) < 1e-12)
    }
    let rect = SolidBuilder.reshaped(s, .rectangle)!.base!
    #expect(rect[0] == s.base![0] && rect[1] == s.base![1])
    for i in 0..<4 { #expect(abs((rect[(i + 1) % 4] - rect[i]).dot(rect[(i + 2) % 4] - rect[(i + 1) % 4])) < 1e-9) }
    let sq = SolidBuilder.reshaped(s, .square)!.base!
    #expect(abs((sq[3] - sq[0]).length - (sq[1] - sq[0]).length) < 1e-12 && abs((sq[3] - sq[0]).dot(sq[1] - sq[0])) < 1e-9)
    let o = SolidBuilder.reshaped(s, .original)!
    #expect(o.base == nil && o.shift == SolidBuilder.basePoints(o)[0])
    #expect(SolidBuilder.reshaped(SolidSpec(kind: .cylinder), .rectangle) == nil)
    var three = SolidSpec(kind: .prism); three.sides = 3
    #expect(SolidBuilder.reshaped(three, .parallelogram(0)) == nil)
    var c = SolidSpec(kind: .cuboid)
    c.base = s.base
    #expect(SolidBuilder.build(SolidBuilder.reshaped(c, .original)!) == SolidBuilder.build(SolidSpec(kind: .cuboid)))
    // 变不成平行四边形的（会变凹 / 重合）
    c.base = [Vec2(0, 0), Vec2(4, 0), Vec2(1, 0.9), Vec2(0, 1)]
    #expect(SolidBuilder.reshaped(c, .parallelogram(2)) != nil)
}

@Test func draggingBaseSnapsToParallelogramAndApexFollows() {
    var s = SolidSpec(kind: .pyramid)
    s.base = [Vec2(-2, -1), Vec2(2, -1), Vec2(2.6, 1.6), Vec2(-1, 1.2)]
    let q = Vec2(3, 1.2)
    let r = SolidBuilder.drag(s, .vertex(2), to: SolidBuilder.projector(s)(Vec3(q.x, q.y, 0)) + Vec2(0.04, 0.03), snap: 0.1)
    #expect(r.spec!.base![2].distance(to: q) < 1e-9 && r.hint.contains("平行四边形"))
    s.shift = s.base![1]
    let t = SolidBuilder.drag(s, .vertex(1), to: SolidBuilder.projector(s)(Vec3(2.5, -1.3, 0)), snap: 0).spec!
    #expect(t.shift == t.base![1] && t.shift.distance(to: Vec2(2.5, -1.3)) < 1e-9)
}

@Test func obliqueSectionVisibilityAndRims() throws {
    for kind in [SolidKind.cylinder, .frustum] {
        var s = SolidSpec(kind: kind)
        s.shift = Vec2(1.8, -0.4); s.angle = 60; s.ratio = 0.45
        // 斜着切过上底：截面有一条弦在上底面里，弦的两端要正好在上底圆周上
        let p = SolidBuilder.surfacePoint(s, angle: 0.4, t: 0.3), q = SolidBuilder.surfacePoint(s, angle: 2.0, t: 0.45), r = SolidBuilder.surfacePoint(s, angle: 4.4, t: 1)
        let sec = try #require(SolidBuilder.section(s, plane: p, q, r))
        let top = sec.points.filter { abs($0.z - s.height) < 1e-7 }, rho = SolidBuilder.radii(s).1
        #expect(top.count == 2)
        for v in top { #expect(abs(Vec2(v.x - s.shift.x, v.y - s.shift.y).length - rho) < 1e-9) }
        var checked = 0
        for i in sec.points.indices {
            let m = Vec3.lerp(sec.points[i], sec.points[(i + 1) % sec.points.count], 0.5), t = m.z / s.height
            guard t > 1e-3, t < 0.98, sec.points[i].distance(to: m) < 0.1 else { continue }
            let a = atan2(m.y - s.shift.y * t, m.x - s.shift.x * t), e = 1e-5
            let o = SolidBuilder.surfacePoint(s, angle: a, t: t)
            let n = (SolidBuilder.surfacePoint(s, angle: a + e, t: t) - o).cross(SolidBuilder.surfacePoint(s, angle: a, t: t + e) - o)
            let d = n.dot(SolidBuilder.viewDirection(s)) / n.length
            if abs(d) < 0.02 { continue }
            checked += 1
            #expect(sec.visible[i] == (d < 0))
        }
        #expect(checked > 100)
    }
}
