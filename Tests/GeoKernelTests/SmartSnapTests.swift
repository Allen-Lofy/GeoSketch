import Foundation
import Testing
@testable import GeoKernel

private func sketch(_ t: String) throws -> Sketch { Sketch(objects: try ConstructionScript.parse(t)) }
private func id(_ s: Sketch, _ n: String) -> UUID { s.objects.first { $0.name == n }!.id }
private func pos(_ s: Sketch, _ i: UUID) -> Vec2 { Solver.evaluate(s)[i]!.asPoint! }
private let r = 0.28   // 14 像素 / 50

@Test func midpointWinsAndIsReused() throws {
    var s = try sketch("A = (0, 0)\nB = (4, 0)\ns = segment(A, B)\nP = (1, 3)")
    let g = Solver.evaluate(s)
    let m = try #require(SmartSnap.relation(s, g, start: id(s, "P"), mouse: Vec2(2.1, 0.1), radius: r))
    #expect(m.point == Vec2(2, 0) && m.hint == "AB 的中点" && m.recipe == .midpoint(id(s, "A"), id(s, "B")))
    let a = SmartSnap.apply(m.recipe, at: m.point, to: &s), b = SmartSnap.apply(m.recipe, at: m.point, to: &s)
    #expect(a == b)                                                   // 已有的中点直接用
    s[id(s, "B")]!.definition = .freePoint(x: 6, y: 2)
    #expect(pos(s, a) == Vec2(3, 1))                                  // 拖动后仍是中点
    #expect(SmartSnap.relation(s, g, start: nil, mouse: Vec2(2, 0.5), radius: r) == nil)
}

@Test func parallelogramFourthVertex() throws {
    var s = try sketch("A = (0, 0)\nB = (4, 0)\nD = (1, 3)\na = segment(A, B)\nb = segment(A, D)")
    // 从 B 出发，AD 的平行且相等：C = B + (D − A)
    let m = try #require(SmartSnap.relation(s, Solver.evaluate(s), start: id(s, "B"), mouse: Vec2(5.1, 2.9), radius: r))
    #expect(m.point == Vec2(5, 3) && m.hint == "与 AD 平行且相等")
    let c = SmartSnap.apply(m.recipe, at: m.point, to: &s)
    s[id(s, "D")]!.definition = .freePoint(x: -2, y: 5)
    s[id(s, "A")]!.definition = .freePoint(x: 1, y: 1)
    #expect(pos(s, c).distance(to: pos(s, id(s, "B")) + pos(s, id(s, "D")) - pos(s, id(s, "A"))) < 1e-12)
}

@Test func parallelStaysParallel() throws {
    var s = try sketch("A = (0, 0)\nB = (4, 1)\na = segment(A, B)\nP = (0, 2)")
    let m = try #require(SmartSnap.relation(s, Solver.evaluate(s), start: id(s, "P"), mouse: Vec2(8, 4.1), radius: r))
    #expect(m.hint == "平行于 AB" && abs((m.point - Vec2(0, 2)).cross(Vec2(4, 1))) < 1e-9)
    let q = SmartSnap.apply(m.recipe, at: m.point, to: &s)
    #expect(pos(s, q).distance(to: m.point) < 1e-9)
    s[id(s, "B")]!.definition = .freePoint(x: 1, y: 5)
    s[id(s, "P")]!.definition = .freePoint(x: 3, y: -2)
    #expect(abs((pos(s, q) - Vec2(3, -2)).cross(Vec2(1, 5))) < 1e-9)
    #expect(s.isWellFormed && s.objects.filter(SmartSnap.isHelper).count == 1)
    // 不和自己所在的线平行
    #expect(SmartSnap.relation(s, Solver.evaluate(s), start: id(s, "A"), mouse: Vec2(0.5, 2.6), radius: 0.05) == nil)
}

@Test func horizontalAndVerticalWithoutAxes() throws {
    var s = try sketch("P = (1, 1)")
    let g = Solver.evaluate(s)
    let h = try #require(SmartSnap.axisOrPerpendicular(s, g, start: id(s, "P"), mouse: Vec2(6, 1.1), radius: r))
    #expect(h.hint == "水平" && h.point == Vec2(6, 1))
    let v = try #require(SmartSnap.axisOrPerpendicular(s, g, start: id(s, "P"), mouse: Vec2(1.1, -4), radius: r))
    #expect(v.hint == "竖直" && v.point == Vec2(1, -4))
    #expect(SmartSnap.axisOrPerpendicular(s, g, start: id(s, "P"), mouse: Vec2(4, 4), radius: r) == nil)
    let a = SmartSnap.apply(h.recipe, at: h.point, to: &s), b = SmartSnap.apply(v.recipe, at: v.point, to: &s)
    s[id(s, "P")]!.definition = .freePoint(x: -3, y: 5)
    #expect(abs(pos(s, a).y - 5) < 1e-12 && abs(pos(s, b).x + 3) < 1e-12)
    let n = s.objects.count
    _ = SmartSnap.apply(h.recipe, at: h.point, to: &s)                // 再来一次不重复造辅助线
    #expect(s.objects.count == n + 1)
}

@Test func horizontalUsesExistingAxes() throws {
    var s = try sketch("ax = axes()\nP = (1, 1)")
    let h = try #require(SmartSnap.axisOrPerpendicular(s, Solver.evaluate(s), start: id(s, "P"), mouse: Vec2(6, 1), radius: r))
    let q = SmartSnap.apply(h.recipe, at: h.point, to: &s)
    #expect(pos(s, q) == Vec2(6, 1) && s.objects.filter(SmartSnap.isHelper).count == 1)
}

@Test func perpendicularAndFoot() throws {
    var s = try sketch("A = (0, 0)\nB = (6, 3)\na = segment(A, B)\nP = (1, 4)")
    let g = Solver.evaluate(s)
    let foot = LineGeom(p: Vec2(0, 0), q: Vec2(6, 3), kind: .line).closestPoint(to: Vec2(1, 4))
    let f = try #require(SmartSnap.axisOrPerpendicular(s, g, start: id(s, "P"), mouse: foot + Vec2(0.1, 0.1), radius: r))
    #expect(f.hint == "到 AB 的垂足" && f.point.distance(to: foot) < 1e-12)
    let away = Vec2(1, 4) + Vec2(-1, 2).normalized * 3
    let d = try #require(SmartSnap.axisOrPerpendicular(s, g, start: id(s, "P"), mouse: away + Vec2(0.05, 0), radius: r))
    #expect(d.hint == "垂直于 AB")
    let q = SmartSnap.apply(f.recipe, at: f.point, to: &s), t = SmartSnap.apply(d.recipe, at: d.point, to: &s)
    s[id(s, "B")]!.definition = .freePoint(x: 5, y: 1)
    let dir = Vec2(5, 1)
    #expect(abs((pos(s, q) - Vec2(1, 4)).dot(dir)) < 1e-9 && abs((pos(s, t) - Vec2(1, 4)).dot(dir)) < 1e-9)
    // 起点就在线上：往垂直方向画
    var u = try sketch("A = (0, 0)\nB = (6, 3)\na = segment(A, B)")
    let e = try #require(SmartSnap.axisOrPerpendicular(u, Solver.evaluate(u), start: id(u, "A"), mouse: Vec2(-1.5, 3.02), radius: r))
    #expect(e.hint == "垂直于 AB")
    _ = SmartSnap.apply(e.recipe, at: e.point, to: &u)
    #expect(u.isWellFormed)
}

@Test func horizontalBeatsNearlyHorizontalPerpendicular() throws {
    let s = try sketch("A = (0, -3)\nB = (0.02, 3)\na = segment(A, B)\nP = (1, 1)")
    let h = try #require(SmartSnap.axisOrPerpendicular(s, Solver.evaluate(s), start: id(s, "P"), mouse: Vec2(6, 1), radius: r))
    #expect(h.hint == "水平")
}

@Test func triangleCentersFromPolygonOrSegments() throws {
    for text in ["poly = polygon(A, B, C)", "a = segment(B, C)\nb = segment(A, C)\nc = segment(A, B)"] {
        var s = try sketch("A = (0, 0)\nB = (6, 0)\nC = (1, 5)\n" + text)
        let g = Solver.evaluate(s)
        let p = ["A", "B", "C"].map { pos(s, id(s, $0)) }
        for kind in [TriangleCenterKind.circumcenter, .incenter, .centroid, .orthocenter] {
            let c = GeoMath.triangleCenter(p[0], p[1], p[2], kind)!
            let m = try #require(SmartSnap.center(s, g, mouse: c + Vec2(0.1, -0.1), radius: r))
            #expect(m.point.distance(to: c) < 1e-9 && m.hint == "△ABC 的" + kind.title)
            let i = SmartSnap.apply(m.recipe, at: m.point, to: &s)
            #expect(pos(s, i).distance(to: c) < 1e-9)
        }
        #expect(SmartSnap.center(s, g, mouse: Vec2(1, 0.3), radius: r) != nil)      // 在三角形里
        #expect(SmartSnap.center(s, g, mouse: Vec2(-5, -5), radius: r) == nil)
    }
    let open = try sketch("A = (0, 0)\nB = (6, 0)\nC = (1, 5)\na = segment(B, C)\nb = segment(A, C)")
    #expect(SmartSnap.center(open, Solver.evaluate(open), mouse: Vec2(2, 1), radius: r) == nil)   // 没围成三角形
}

@Test func degenerateInputsAreSafe() throws {
    let s = try sketch("A = (0, 0)\nB = (0, 0)\na = segment(A, B)\nC = (1, 1)\nD = (2, 2)\nE = (3, 3)\npoly = polygon(C, D, E)")
    let g = Solver.evaluate(s)
    for m in [Vec2(0, 0), Vec2(1, 1), Vec2(2, 2)] {
        _ = SmartSnap.relation(s, g, start: id(s, "A"), mouse: m, radius: r)
        _ = SmartSnap.axisOrPerpendicular(s, g, start: id(s, "A"), mouse: m, radius: r)
        _ = SmartSnap.center(s, g, mouse: m, radius: r)
    }
    #expect(SmartSnap.axisOrPerpendicular(s, g, start: UUID(), mouse: .zero, radius: r) == nil)
}

/// 用户的图：D 在 AC 上，BD 把 △ABC 分成两个小三角形
private let split = "A = (-3.6, 1.2)\nB = (3.8, 1.7)\nC = (0.5, -1.8)\na = segment(B, C)\nb = segment(A, C)\nc = segment(A, B)\npoly = polygon(A, B, C)\nD = midpoint(A, C)\nd = segment(B, D)"

@Test func subTrianglesAreRecognised() throws {
    let s = try sketch(split), g = Solver.evaluate(s)
    let names = Set(SmartSnap.triangles(s, g).map { $0.map { i in s[i]!.name }.sorted().joined() })
    #expect(names == ["ABC", "ABD", "BCD"])
    for (n, p) in [("ABD", ["A", "B", "D"]), ("BCD", ["B", "C", "D"])] {
        let v = p.map { pos(s, id(s, $0)) }
        let mid = (v[0] + v[1] + v[2]) / 3 + Vec2(0.03, 0.02)
        let m = try #require(SmartSnap.center(s, g, mouse: mid, radius: r))
        #expect(m.hint.hasPrefix("△\(n) 的"))                          // 指着小三角形就是小三角形
        for k in TriangleCenterKind.allCases {
            let c = GeoMath.triangleCenter(v[0], v[1], v[2], k)!
            let hit = try #require(SmartSnap.center(s, g, mouse: c, radius: r))
            if GeoMath.polygonContains(v, c) { #expect(hit.hint == "△\(n) 的\(k.title)") }
        }
        #expect(m.markers.filter { !$0.label.isEmpty }.count == 4)
        #expect(m.markers.contains { $0.label.isEmpty })                // 外面大三角形的心也有小点
    }
}

@Test func bigTriangleStillReachable() throws {
    let s = try sketch(split), g = Solver.evaluate(s)
    let v = ["A", "B", "C"].map { pos(s, id(s, $0)) }
    let c = GeoMath.triangleCenter(v[0], v[1], v[2], .incenter)!
    #expect(SmartSnap.center(s, g, mouse: c, radius: 0.05)!.hint == "△ABC 的内心")
}

@Test func pointsOnLinesAndPerpendicularsMakeTriangles() throws {
    // 高：垂线 + 垂足，没有单独画线段
    let s = try sketch("A = (0, 0)\nB = (6, 0)\nC = (2, 4)\na = segment(B, C)\nb = segment(A, C)\nc = segment(A, B)\nh = perpendicular(c, C)\nH = intersection(h, c)\nP = pointOnLine(a, 0.4)")
    let names = Set(SmartSnap.triangles(s, Solver.evaluate(s)).map { $0.map { i in s[i]!.name }.sorted().joined() })
    #expect(names == ["ABC", "ACH", "BCH"])                             // P 没和别的点连线，不产生三角形
    var t = s
    t.add(.lineThrough(a: id(s, "A"), b: id(s, "P"), kind: .segment), name: "q")
    let more = Set(SmartSnap.triangles(t, Solver.evaluate(t)).map { $0.map { i in t[i]!.name }.sorted().joined() })
    #expect(more == ["ABC", "ACH", "BCH", "ABP", "ACP"])
    t[id(s, "P")]!.hidden = true                                        // 隐藏的端点：线还在，三角形还在
    #expect(SmartSnap.triangles(t, Solver.evaluate(t)).count == 5)
}

@Test func coincidentCentersShareOneMarker() throws {
    let s = try sketch("A = (0, 0)\nB = (2, 0)\nC = (1, 1.7320508075688772)\npoly = polygon(A, B, C)")
    let m = SmartSnap.center(s, Solver.evaluate(s), mouse: Vec2(1, 0.6), radius: r)!
    #expect(m.markers.count == 1 && m.markers[0].label == "外内重垂" && m.hint == "△ABC 的外心")
}

@Test func footWithControlAndMidpointTie() throws {
    let s = try sketch("A = (0, 0)\nB = (6, 0)\nc = segment(A, B)\nP = (2, 3)\nQ = (3, 3)")
    let g = Solver.evaluate(s)
    let f = try #require(SmartSnap.relation(s, g, start: id(s, "P"), mouse: Vec2(2.1, 0.1), radius: r))
    #expect(f.hint == "到 AB 的垂足" && f.point == Vec2(2, 0))
    #expect(SmartSnap.relation(s, g, start: id(s, "P"), mouse: Vec2(2.9, 0.1), radius: r)!.hint == "AB 的中点")
    #expect(SmartSnap.relation(s, g, start: id(s, "Q"), mouse: Vec2(3, 0.1), radius: r)!.hint == "AB 的中点")   // 重合时算中点
    #expect(SmartSnap.relation(s, g, start: nil, mouse: Vec2(2.1, 0.1), radius: r) == nil)
    var t = s
    let h = SmartSnap.apply(f.recipe, at: f.point, to: &t)
    t[id(s, "B")]!.definition = .freePoint(x: 5, y: 2)
    #expect(abs((pos(t, h) - Vec2(2, 3)).dot(Vec2(5, 2))) < 1e-9)
    t[id(s, "P")]!.definition = .freePoint(x: -4, y: 1)                 // 垂足到了延长线上，仍然存在
    #expect(abs((pos(t, h) - Vec2(-4, 1)).dot(Vec2(5, 2))) < 1e-9)
}

@Test func crowdedTrianglesAreFast() throws {
    var text = ""
    for i in 0..<60 { text += "P\(i) = (\(cos(Double(i)) * 5), \(sin(Double(i) * 1.7) * 4))\n" }
    for i in 0..<100 { text += "s\(i) = segment(P\(i % 60), P\((i * 7 + 13) % 60))\n" }
    let s = try sketch(text), g = Solver.evaluate(s)
    let t = Date()
    for k in 0..<10 { _ = SmartSnap.center(s, g, mouse: Vec2(Double(k) / 3, 0), radius: r) }
    #expect(Date().timeIntervalSince(t) / 10 < 0.15)
}

/// 线段围成的三角形，从顶点 A 出发按住方向键：靠近重心、垂心时吸到心（作中线、高），离心远时仍是水平、竖直、垂直
@Test func fromVertexSnapsToTriangleCenters() throws {
    let s = try sketch("A = (1, 4)\nB = (0, 0)\nC = (5, 0)\nab = segment(A, B)\nbc = segment(B, C)\nca = segment(C, A)")
    let g = Solver.evaluate(s)
    let a = id(s, "A"), p = [Vec2(1, 4), Vec2(0, 0), Vec2(5, 0)]
    for kind in [TriangleCenterKind.centroid, .orthocenter, .incenter] {
        let c = try #require(GeoMath.triangleCenter(p[0], p[1], p[2], kind))
        let m = try #require(SmartSnap.axisOrPerpendicular(s, g, start: a, mouse: c + Vec2(0.08, 0.05), radius: r))
        guard case .center(let k, _, _, _) = m.recipe else { Issue.record("\(kind)：吸到了 \(m.hint)"); continue }
        #expect(k == kind && m.point.distance(to: c) < 1e-9, "\(kind)")
    }
    // 离各个心都远：照旧是竖直
    let v = try #require(SmartSnap.axisOrPerpendicular(s, g, start: a, mouse: Vec2(1.05, 2.6), radius: r))
    #expect(v.hint == "竖直")
    // 起点自己就在心附近时不吸（比如鼠标还没离开 A）
    #expect(SmartSnap.axisOrPerpendicular(s, g, start: a, mouse: Vec2(1.02, 3.95), radius: r).map { if case .center = $0.recipe { return true }; return false } != true)
}

/// 画竖直半径：终点靠近圆时要落在圆上，不只是对齐竖直方向
@Test func directionMeetsCurve() throws {
    var s = try sketch("A = (0, 0)\nB = (4, 0)\nc = circle(A, B)\ns = segment(A, B)")
    let g = Solver.evaluate(s), a = id(s, "A"), c = id(s, "c")
    let m = try #require(SmartSnap.axisOrPerpendicular(s, g, start: a, mouse: Vec2(0.1, 4.15), radius: r))
    #expect(m.recipe == .vertical(through: a) && m.point == Vec2(0, 4.15))
    let q = SmartSnap.meeting(m, [c], s, g, radius: r)
    #expect(q.point.distance(to: Vec2(0, 4)) < 1e-12 && q.curve == c && q.hint == "竖直，在 c 上")
    let p = SmartSnap.apply(q.recipe, at: q.point, curve: q.curve, to: &s)
    #expect(pos(s, p).distance(to: Vec2(0, 4)) < 1e-12)
    // 圆变大、圆心挪走：仍竖直，仍在圆上
    s[id(s, "B")]!.definition = .freePoint(x: 7, y: 1)
    s[a]!.definition = .freePoint(x: 1, y: 1)
    #expect(pos(s, p).distance(to: Vec2(1, 7)) < 1e-9)
    // 离圆远的时候只对齐方向
    let far = try #require(SmartSnap.axisOrPerpendicular(s, Solver.evaluate(s), start: a, mouse: Vec2(1.1, 4), radius: r))
    #expect(SmartSnap.meeting(far, [c], s, Solver.evaluate(s), radius: r) == far)
}

/// 方向和曲线的交点上已经有点：直接用那个点，不再叠一个
@Test func directionMeetsExistingPoint() throws {
    var s = try sketch("A = (0, 0)\nB = (4, 0)\nc = circle(A, B)")
    let g = Solver.evaluate(s)
    let m = try #require(SmartSnap.axisOrPerpendicular(s, g, start: id(s, "A"), mouse: Vec2(4.2, 0.1), radius: r))
    let q = SmartSnap.meeting(m, [id(s, "c")], s, g, radius: r)
    #expect(SmartSnap.apply(q.recipe, at: q.point, curve: q.curve, to: &s) == id(s, "B"))
}
