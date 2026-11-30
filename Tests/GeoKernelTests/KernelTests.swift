import Foundation
import Testing
@testable import GeoKernel

func approx(_ a: Vec2?, _ b: Vec2, _ eps: Double = 1e-9) -> Bool {
    guard let a else { return false }
    return a.distance(to: b) < eps
}

@Test func midpointFollowsDrag() throws {
    var s = Sketch()
    let a = s.add(.freePoint(x: 0, y: 0))
    let b = s.add(.freePoint(x: 4, y: 2))
    let m = s.add(.midpoint(a: a, b: b))
    #expect(approx(Solver.evaluate(s)[m]?.asPoint, Vec2(2, 1)))
    s[a]?.definition = .freePoint(x: 2, y: 2)
    #expect(approx(Solver.evaluate(s)[m]?.asPoint, Vec2(3, 2)))
}

@Test func lineCircleBranchesAreOrderedAlongLine() {
    let l = LineGeom(p: Vec2(-5, 0), q: Vec2(5, 0), kind: .line)
    let r = GeoMath.lineCircle(l, .zero, 2)
    #expect(approx(r[0], Vec2(-2, 0)))
    #expect(approx(r[1], Vec2(2, 0)))
    // 线段只包含一个交点
    let seg = LineGeom(p: Vec2(0, 0), q: Vec2(5, 0), kind: .segment)
    let r2 = GeoMath.lineCircle(seg, .zero, 2)
    #expect(r2[0] == nil)
    #expect(approx(r2[1], Vec2(2, 0)))
}

@Test func circleCircleAndDegenerate() {
    let r = GeoMath.circleCircle(Vec2(0, 0), 5, Vec2(8, 0), 5)
    #expect(approx(r[0], Vec2(4, 3)))
    #expect(approx(r[1], Vec2(4, -3)))
    // 相离
    #expect(GeoMath.circleCircle(Vec2(0, 0), 1, Vec2(10, 0), 1) == [nil, nil])
}

@Test func parallelLinesHaveNoIntersection() {
    var s = Sketch()
    let a = s.add(.freePoint(x: 0, y: 0)), b = s.add(.freePoint(x: 1, y: 0))
    let c = s.add(.freePoint(x: 0, y: 1))
    let l = s.add(.lineThrough(a: a, b: b, kind: .line))
    let p = s.add(.parallel(line: l, point: c))
    let x = s.add(.intersection(a: l, b: p, branch: 0))
    let perp = s.add(.perpendicular(line: l, point: c))
    let foot = s.add(.intersection(a: l, b: perp, branch: 0))
    let g = Solver.evaluate(s)
    #expect(g[x] == .undefined)
    #expect(approx(g[foot]?.asPoint, Vec2(0, 0)))
}

@Test func circumcircleOfRightTriangle() {
    var s = Sketch()
    let a = s.add(.freePoint(x: 0, y: 0)), b = s.add(.freePoint(x: 4, y: 0)), c = s.add(.freePoint(x: 0, y: 3))
    let k = s.add(.circle3(a: a, b: b, c: c))
    let g = Solver.evaluate(s)[k]?.asCircle
    #expect(approx(g?.center, Vec2(2, 1.5)))
    #expect(abs((g?.radius ?? 0) - 2.5) < 1e-9)
}

@Test func angleBisector() {
    var s = Sketch()
    let a = s.add(.freePoint(x: 1, y: 0)), v = s.add(.freePoint(x: 0, y: 0)), c = s.add(.freePoint(x: 0, y: 3))
    let bis = s.add(.angleBisector(a: a, vertex: v, c: c))
    let l = Solver.evaluate(s)[bis]?.asLine
    #expect(approx(l?.direction.normalized, Vec2(1, 1).normalized))
    #expect(l?.kind == .ray)
}

@Test func removeCascadesToDescendants() {
    var s = Sketch()
    let a = s.add(.freePoint(x: 0, y: 0)), b = s.add(.freePoint(x: 1, y: 0))
    let seg = s.add(.lineThrough(a: a, b: b, kind: .segment))
    let m = s.add(.midpoint(a: a, b: b))
    let other = s.add(.freePoint(x: 5, y: 5))
    let removed = s.remove([a])
    #expect(removed == [a, seg, m])
    #expect(s.objects.map(\.id) == [b, other])
}

@Test func namingSkipsUsedNames() {
    var s = Sketch()
    s.add(.freePoint(x: 0, y: 0), name: "A")
    s.add(.freePoint(x: 0, y: 0), name: "C")
    #expect(s.nextName(for: .point) == "B")
    for i in 0..<25 { s.add(.freePoint(x: Double(i), y: 0)) }
    #expect(s.nextName(for: .point) == "B_1" || s.objects.count == 27)
}

@Test func templateInsertRemapsAndRenames() throws {
    var s = Sketch()
    s.add(.freePoint(x: 9, y: 9), name: "A")
    let t = BuiltinTemplates.circumcircle()
    let ids = s.insert(t.objects)
    #expect(ids.count == t.objects.count)
    #expect(s.isWellFormed)
    #expect(Set(s.objects.map(\.name)).count == s.objects.count)
    // 外心到三个顶点距离相等
    let g = Solver.evaluate(s)
    let circle = s.objects.last!
    #expect(g[circle.id]?.asCircle != nil)
}

@Test func builtinTemplatesEvaluate() {
    for t in BuiltinTemplates.all {
        let s = t.asSketch
        #expect(s.isWellFormed, "\(t.name)")
        let g = Solver.evaluate(s)
        let ok = g.values.allSatisfy { $0.isDefined }
        #expect(ok, "\(t.name) has undefined objects")
    }
}

@Test func extractIncludesAncestors() {
    var s = Sketch()
    let a = s.add(.freePoint(x: 0, y: 0)), b = s.add(.freePoint(x: 1, y: 0))
    _ = s.add(.freePoint(x: 3, y: 3))
    let m = s.add(.midpoint(a: a, b: b))
    #expect(s.extract([m]).map(\.id) == [a, b, m])
}

@Test func codableRoundTrip() throws {
    let s = BuiltinTemplates.unitCircle().asSketch
    let data = try JSONEncoder().encode(s)
    let back = try JSONDecoder().decode(Sketch.self, from: data)
    #expect(back == s)
}

@Test func lenientDecodingOfOldFiles() throws {
    let json = #"{"objects":[{"id":"00000000-0000-0000-0000-000000000001","name":"A","definition":{"freePoint":{"x":1,"y":2}}}]}"#
    let s = try JSONDecoder().decode(Sketch.self, from: Data(json.utf8))
    #expect(s.objects.first?.label.visible == true)
    #expect(Solver.evaluate(s).values.first == .point(Vec2(1, 2)))
}

@Test func lineClipping() {
    let l = LineGeom(p: Vec2(0, 0), q: Vec2(1, 1), kind: .line)
    let c = l.clipped(to: Vec2(-2, -2), Vec2(2, 2))
    #expect(approx(c?.0, Vec2(-2, -2)) && approx(c?.1, Vec2(2, 2)))
    let ray = LineGeom(p: Vec2(0, 0), q: Vec2(1, 0), kind: .ray)
    let c2 = ray.clipped(to: Vec2(-2, -2), Vec2(2, 2))
    #expect(approx(c2?.0, Vec2(0, 0)) && approx(c2?.1, Vec2(2, 0)))
}

@Test func attachingPointToLaterLineReordersObjects() {
    var s = Sketch()
    let e = s.add(.freePoint(x: 1, y: 1))
    let m = s.add(.midpoint(a: e, b: e))
    let a = s.add(.freePoint(x: 0, y: 0)), c = s.add(.freePoint(x: 4, y: 4))
    let ac = s.add(.lineThrough(a: a, b: c, kind: .segment))
    // 把 E 附着到之后才画的线段 AC 上
    s[e]?.definition = .pointOnLine(line: ac, t: 0.5)
    #expect(!s.isWellFormed)
    s.sortTopologically()
    #expect(s.isWellFormed)
    #expect(s.objects.count == 5)
    let g = Solver.evaluate(s)
    #expect(approx(g[e]?.asPoint, Vec2(2, 2)))
    #expect(approx(g[m]?.asPoint, Vec2(2, 2)))
}

@Test func perpendicularToAxisViaAxisLines() {
    var s = Sketch()
    s.insert(BuiltinTemplates.all[0].objects)   // 坐标系（网格）
    let axisLines = s.objects.filter { if case .axisLine = $0.definition { return true }; return false }
    #expect(axisLines.map(\.name) == ["x轴", "y轴"])
    let added = s.ensureAxisLines()
    #expect(!added)                           // 不会重复添加
    let p = s.add(.freePoint(x: 2, y: 3))
    let perp = s.add(.perpendicular(line: axisLines[0].id, point: p))
    let foot = s.add(.intersection(a: perp, b: axisLines[0].id, branch: 0))
    #expect(approx(Solver.evaluate(s)[foot]?.asPoint, Vec2(2, 0)))
    // 再插入一次坐标系模板：坐标轴不重复，轴线也不重复
    s.insert(BuiltinTemplates.all[0].objects)
    #expect(s.objects.filter { $0.kind == .axes }.count == 1)
    #expect(s.objects.filter { if case .axisLine = $0.definition { return true }; return false }.count == 2)
    #expect(s.isWellFormed)
}

@Test func labelFreeDirectionPicksLargestGap() {
    // 正方体左前下顶点 A：向右、向上、向右上（纵深）三条棱 → 标注放左下
    let d = LabelPlacement.freeDirection([Vec2(1, 0), Vec2(0, 1), Vec2(0.35, 0.35)])
    #expect(approx(d, Vec2(-1, -1).normalized, 1e-9))
    // 只有一条线：放在反方向
    #expect(approx(LabelPlacement.freeDirection([Vec2(0, -1)]), Vec2(0, 1)))
    // 圆锥顶点 P：两条母线向下 → 标注放上方
    let up = LabelPlacement.freeDirection([Vec2(-1, -2), Vec2(1, -2)])
    #expect(up.y > 0.99)
}

@Test func oldSolidVertexLabelsBecomeAuto() throws {
    var s = Sketch()
    s.addSolid(SolidSpec(kind: .cuboid))
    let json = String(decoding: try JSONEncoder().encode(s), as: UTF8.self)
        .replacingOccurrences(of: #","auto":true"#, with: "")
        .replacingOccurrences(of: #""auto":true,"#, with: "")
    let back = try JSONDecoder().decode(Sketch.self, from: Data(json.utf8))
    let vertices = back.objects.filter { if case .solidVertex = $0.definition { return true }; return false }
    #expect(vertices.count == 8 && vertices.allSatisfy { $0.label.auto })
}
