import Foundation
import Testing
@testable import GeoKernel

private func near(_ a: Double, _ b: Double, _ eps: Double = 1e-6) -> Bool { abs(a - b) < eps }

/// 截面的空间面积和周长
private func measure(_ pts: [Vec3]) -> (area: Double, perimeter: Double) {
    var cr = Vec3(0, 0, 0), per = 0.0
    for i in pts.indices {
        let a = pts[i], b = pts[(i + 1) % pts.count]
        cr = cr + a.cross(b)
        per += a.distance(to: b)
    }
    return (cr.length / 2, per)
}

private func spec(_ kind: SolidKind, r: Double = 2, h: Double = 4, top: Double = 1) -> SolidSpec {
    var s = SolidSpec(kind: kind)
    s.radius = r; s.height = h; s.topRadius = top
    return s
}

// MARK: - 表面上的点

@Test func surfacePointCoordinates() {
    let cyl = spec(.cylinder, r: 2, h: 4)
    #expect(SolidBuilder.surfacePoint(cyl, angle: .pi / 2, t: 0.5).distance(to: Vec3(0, 2, 2)) < 1e-12)
    let cone = spec(.cone, r: 2, h: 4)
    #expect(SolidBuilder.surfacePoint(cone, angle: 0, t: 1).distance(to: Vec3(0, 0, 4)) < 1e-12)   // 顶点
    #expect(SolidBuilder.surfacePoint(cone, angle: 0, t: 0.5).distance(to: Vec3(1, 0, 2)) < 1e-12)
    let fr = spec(.frustum, r: 3, h: 2, top: 1)
    #expect(SolidBuilder.surfacePoint(fr, angle: .pi, t: 0.5).distance(to: Vec3(-2, 0, 1)) < 1e-12)
}

@Test func surfacePointInSketchHasSpaceAndProjection() {
    var s = Sketch()
    let sp = spec(.cylinder, r: 2, h: 4)
    let solid = s.addSolid(sp)
    let p = s.add(.solidSurfacePoint(solid: solid, angle: .pi / 2, t: 0.25), name: "Q")
    let r = Solver.solve(s)
    #expect(r.space[p]?.p.distance(to: Vec3(0, 2, 1)) ?? 1 < 1e-12)
    let expected = SolidBuilder.projector(sp)(Vec3(0, 2, 1))
    #expect(r.geometry[p]?.asPoint.map { $0.distance(to: expected) < 1e-12 } == true)
    // 换成长方体后，表面上的点没有意义
    if let i = s.objects.firstIndex(where: { $0.id == solid }) {
        s.objects[i].definition = .solid(SolidSpec(kind: .cuboid))
    }
    #expect(Solver.evaluate(s)[p] == .undefined)
}

@Test func silhouetteGeneratorsMatchDrawnOutline() {
    let sp = spec(.cone, r: 2, h: 4)
    let g = SolidBuilder.build(sp)
    let project = SolidBuilder.projector(sp)
    let angles = SolidBuilder.silhouetteAngles(sp)
    #expect(angles.count == 2)
    // 画出来的两条轮廓母线从底面上 angle 处的点出发
    for a in angles {
        let foot = project(SolidBuilder.surfacePoint(sp, angle: a, t: 0))
        #expect(g.segments.contains { $0.a.distance(to: foot) < 1e-9 })
    }
}

// MARK: - 圆柱截面

@Test func cylinderHorizontalSectionIsCircle() {
    let sp = spec(.cylinder, r: 2, h: 4)
    let p = SolidBuilder.surfacePoint(sp, angle: 0, t: 0.5)
    let q = SolidBuilder.surfacePoint(sp, angle: 2, t: 0.5)
    let r = SolidBuilder.surfacePoint(sp, angle: 4, t: 0.5)
    let sec = SolidBuilder.section(sp, plane: p, q, r)!
    let m = measure(sec.points)
    #expect(near(m.area, .pi * 4, 1e-3))
    #expect(near(m.perimeter, 2 * .pi * 2, 1e-3))
    #expect(sec.points.allSatisfy { near($0.z, 2, 1e-9) && near(($0.x * $0.x + $0.y * $0.y).squareRoot(), 2, 1e-9) })
    #expect(SolidBuilder.sectionShape(sp, plane: p, q, r) == "圆")
    // 前半圈（y < 0，靠近观察者）可见，后半圈画虚线
    for i in sec.points.indices {
        let mid = Vec3.lerp(sec.points[i], sec.points[(i + 1) % sec.points.count], 0.5)
        if mid.y < -0.2 { #expect(sec.visible[i]) }
        if mid.y > 0.2 { #expect(!sec.visible[i]) }
    }
}

@Test func cylinderObliqueSectionIsEllipse() {
    let sp = spec(.cylinder, r: 2, h: 3.5)
    // 平面 z = 1.75 − 0.35x，完全在圆柱侧面之间
    let p = Vec3(2, 0, 1.05), q = Vec3(-2, 0, 2.45), r = Vec3(0, 2, 1.75)
    let sec = SolidBuilder.section(sp, plane: p, q, r)!
    let m = measure(sec.points)
    let k = (1 + 0.35 * 0.35).squareRoot()
    #expect(near(m.area, .pi * 4 * k, 1e-3))
    // 椭圆周长（Ramanujan 近似）
    let a = 2 * k, b = 2.0
    let hh = pow(a - b, 2) / pow(a + b, 2)
    let ramanujan = Double.pi * (a + b) * (1 + 3 * hh / (10 + (4 - 3 * hh).squareRoot()))
    #expect(near(m.perimeter, ramanujan, 1e-3))
    #expect(SolidBuilder.sectionShape(sp, plane: p, q, r) == "椭圆")
    #expect(sec.visible.contains(true) && sec.visible.contains(false))
}

@Test func cylinderSteepSectionIsCutByBases() {
    let sp = spec(.cylinder, r: 2, h: 2)
    // 平面 z = 1 + x，与上下底面都相交
    let sec = SolidBuilder.section(sp, plane: Vec3(0, 0, 1), Vec3(1, 0, 2), Vec3(0, 1, 1))!
    #expect(sec.points.contains { near($0.z, 0, 1e-9) })
    #expect(sec.points.contains { near($0.z, 2, 1e-9) })
    #expect(sec.points.allSatisfy { $0.z > -1e-9 && $0.z < 2 + 1e-9 })
    // 投影到底面：|x| ≤ 1 的圆的部分，面积 = (2π/3 + √3)·... 用数值积分核对
    var xy = 0.0
    let n = 20000
    for i in 0..<n {
        let x = -1 + 2 * (Double(i) + 0.5) / Double(n)
        xy += 2 * (4 - x * x).squareRoot() * (2.0 / Double(n))
    }
    #expect(near(measure(sec.points).area, xy * 2.0.squareRoot(), 2e-3))
    #expect(SolidBuilder.sectionShape(sp, plane: Vec3(0, 0, 1), Vec3(1, 0, 2), Vec3(0, 1, 1)) == "椭圆的一部分（被底面截去）")
}

@Test func cylinderAxialSectionIsRectangle() {
    var s = Sketch()
    let sp = spec(.cylinder, r: 2, h: 3)
    let solid = s.addSolid(sp)
    let o = s.objects.first { $0.name == "O" }!.id, o1 = s.objects.first { $0.name == "O_1" }!.id
    let a = s.add(.solidSurfacePoint(solid: solid, angle: 0.3, t: 0))
    let secId = s.add(.section(a: o, b: o1, c: a))
    let r = Solver.solve(s)
    guard case .solid(let g)? = r.geometry[secId] else { Issue.record("no section"); return }
    #expect(!g.fill.isEmpty)
    let sec = SolidBuilder.section(sp, plane: r.space[o]!.p, r.space[o1]!.p, r.space[a]!.p)!
    #expect(near(measure(sec.points).area, 4 * 3, 1e-6))
    #expect(near(measure(sec.points).perimeter, 2 * (4 + 3), 1e-6))
    #expect(SolidBuilder.sectionShape(sp, plane: r.space[o]!.p, r.space[o1]!.p, r.space[a]!.p) == "矩形")
}

// MARK: - 圆锥、圆台截面

@Test func coneAxialSectionIsTriangle() {
    let sp = spec(.cone, r: 2, h: 4)
    let apex = Vec3(0, 0, 4), o = Vec3(0, 0, 0), a = SolidBuilder.surfacePoint(sp, angle: 1, t: 0)
    let sec = SolidBuilder.section(sp, plane: apex, o, a)!
    #expect(near(measure(sec.points).area, 2 * 4, 1e-6))
    #expect(SolidBuilder.sectionShape(sp, plane: apex, o, a) == "等腰三角形（轴截面）")
}

@Test func coneSectionsGiveAllThreeConics() {
    let sp = spec(.cone, r: 2, h: 4)
    // 平行于底面：圆
    let c1 = SolidBuilder.sectionShape(sp, plane: Vec3(0, 0, 1), Vec3(1, 0, 1), Vec3(0, 1, 1))
    #expect(c1 == "圆")
    // 微微倾斜：椭圆，完全在侧面上
    let e = SolidBuilder.section(sp, plane: Vec3(0, 0, 2), Vec3(1, 0, 2.2), Vec3(0, 1, 2))!
    #expect(e.points.allSatisfy { $0.z > 0.5 })
    #expect(SolidBuilder.sectionShape(sp, plane: Vec3(0, 0, 2), Vec3(1, 0, 2.2), Vec3(0, 1, 2)) == "椭圆")
    // 平行于一条母线（平面 2x + z = 2）：抛物线，面积 2√3·√5
    let pp = Vec3(1, 0, 0), pq = Vec3(1, 1, 0), pr = Vec3(0, 0, 2)
    let par = SolidBuilder.section(sp, plane: pp, pq, pr)!
    #expect(near(measure(par.points).area, 2 * 3.0.squareRoot() * 5.0.squareRoot(), 2e-3))
    #expect(SolidBuilder.sectionShape(sp, plane: pp, pq, pr) == "抛物线与底面的弦围成")
    // 竖直平面 x = 1：双曲线的一支
    let hq = Vec3(1, 0, 0), hr = Vec3(1, 1, 0), hs = Vec3(1, 0, 1)
    let hyp = SolidBuilder.section(sp, plane: hq, hr, hs)!
    // 截口 y² = (2 − z/2)² − 1 ⇒ 顶点 z = 2，与底面交于 y = ±√3
    #expect(near(hyp.points.map(\.z).max()!, 2, 1e-3))
    #expect(near(hyp.points.map(\.y).max()!, 3.0.squareRoot(), 1e-9))
    #expect(SolidBuilder.sectionShape(sp, plane: hq, hr, hs) == "双曲线的一支与底面的弦围成")
}

@Test func frustumAxialSectionIsTrapezoid() {
    let sp = spec(.frustum, r: 3, h: 2, top: 1)
    let o = Vec3(0, 0, 0), o1 = Vec3(0, 0, 2), a = SolidBuilder.surfacePoint(sp, angle: 2.5, t: 0.4)
    let sec = SolidBuilder.section(sp, plane: o, o1, a)!
    #expect(near(measure(sec.points).area, (6 + 2) / 2 * 2, 1e-6))
    #expect(SolidBuilder.sectionShape(sp, plane: o, o1, a) == "等腰梯形（轴截面）")
}

@Test func planeMissingSolidHasNoSection() {
    let sp = spec(.cylinder, r: 2, h: 4)
    #expect(SolidBuilder.section(sp, plane: Vec3(0, 0, 5), Vec3(1, 0, 5), Vec3(0, 1, 5)) == nil)
    #expect(SolidBuilder.section(sp, plane: Vec3(3, 0, 0), Vec3(3, 1, 0), Vec3(3, 0, 1)) == nil)
    // 三点共线
    #expect(SolidBuilder.section(sp, plane: Vec3(0, 0, 0), Vec3(0, 0, 1), Vec3(0, 0, 2)) == nil)
    // 球暂不支持
    #expect(SolidBuilder.section(SolidSpec(kind: .sphere), plane: Vec3(0, 0, 0), Vec3(1, 0, 0), Vec3(0, 1, 0)) == nil)
}

// MARK: - 驱动、编码

@Test func surfacePointAsLocusDriver() {
    let rim = Definition.solidSurfacePoint(solid: UUID(), angle: 0.5, t: 0)
    if case .solidSurfacePoint(_, let a, let t) = Solver.withParameter(rim, 2) {
        #expect(a == 2 && t == 0)       // 圆周上的点：参数是方位角
    } else { Issue.record("rim") }
    let gen = Definition.solidSurfacePoint(solid: UUID(), angle: 0.5, t: 0.3)
    if case .solidSurfacePoint(_, let a, let t) = Solver.withParameter(gen, 0.8) {
        #expect(a == 0.5 && t == 0.8)   // 母线上的点：参数是高度比例
    } else { Issue.record("generator") }
}

@Test func surfacePointRoundTripsAndRemaps() throws {
    var s = Sketch()
    let solid = s.addSolid(spec(.cone))
    let p = s.add(.solidSurfacePoint(solid: solid, angle: 1.25, t: 0.5))
    let data = try JSONEncoder().encode(s)
    let back = try JSONDecoder().decode(Sketch.self, from: data)
    #expect(back.object(p)?.definition == .solidSurfacePoint(solid: solid, angle: 1.25, t: 0.5))
    #expect(back.object(p)?.definition.dependencies == [solid])
    let other = UUID()
    let mapped = Definition.solidSurfacePoint(solid: solid, angle: 1, t: 0).remapped([solid: other])
    #expect(mapped == .solidSurfacePoint(solid: other, angle: 1, t: 0))
}

/// 动点沿棱移动时，多面体截面每一帧都应完整闭合（以前拼接靠格式化坐标比对，偶尔因舍入断开 → 视频里截面闪烁）
@Test func cubeSectionStaysClosedWhilePointMoves() {
    var spec = SolidSpec(kind: .cuboid)
    spec.width = 3.2; spec.depth = 3.2; spec.height = 3.2
    let v = SolidBuilder.vertices3D(spec)
    let q = Vec3.lerp(v[1], v[5], 0.5), r = Vec3.lerp(v[6], v[7], 0.5)
    for k in 0...2000 {
        let t = 0.15 + 0.35 * Double(k) / 2000
        let p = Vec3.lerp(v[0], v[1], t)
        let sec = SolidBuilder.section(spec, plane: p, q, r)
        #expect(sec != nil)
        guard let sec else { continue }
        #expect(sec.points.count >= 5, "t = \(t) 只有 \(sec.points.count) 个顶点")
        #expect(sec.visible.count == sec.points.count, "t = \(t) 截面没有闭合")
    }
}
