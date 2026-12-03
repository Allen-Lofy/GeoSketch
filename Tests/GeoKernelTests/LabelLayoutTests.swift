import Foundation
import Testing
@testable import GeoKernel

private let view = LabelLayout.Box(x: 0, y: 0, w: 800, h: 600)
private func req(_ p: Vec2, _ w: Double = 14, _ h: Double = 16) -> LabelLayout.Request {
    .init(id: UUID(), anchor: p, size: Vec2(w, h), gap: 5)
}
private func box(_ r: LabelLayout.Request, _ o: Vec2) -> LabelLayout.Box { .init(x: o.x, y: o.y, w: r.size.x, h: r.size.y) }
private func circle(_ c: Vec2, _ r: Double) -> [LabelLayout.Segment] {
    (0..<72).map { i in
        let f = { (k: Int) in c + Vec2(cos(Double(k) * .pi / 36), sin(Double(k) * .pi / 36)) * r }
        return .init(f(i), f(i + 1))
    }
}

@Test func labelsAvoidTriangleAndCircumcircle() {
    var ob = LabelLayout.Obstacles(view: view)
    let c = Vec2(400, 300), r = 150.0
    for a0 in stride(from: 0.0, to: 2 * .pi, by: 0.37) {          // 转一圈，各种朝向都不压线
        let pts = [0.0, 2.2, 4.0].map { c + Vec2(cos(a0 + $0), sin(a0 + $0)) * r }
        ob.segments = circle(c, r) + (0..<3).map { .init(pts[$0], pts[($0 + 1) % 3]) }
        ob.dots = (pts + [c]).map { ($0, 4) }
        let rs = (pts + [c]).map { req($0) }
        let out = LabelLayout.place(rs, around: ob)
        for q in rs {
            let b = box(q, out[q.id]!)
            for s in ob.segments { #expect(b.length(of: s.a, s.b) < 0.5) }
            for d in ob.dots { #expect(b.distance(to: d.center) >= 4) }
            #expect(b.distance(to: q.anchor) < 22)                  // 仍然挨着自己的点
        }
        for p in rs.dropLast() {                                    // 圆上的点：标签在圆外
            #expect(box(p, out[p.id]!).center.distance(to: c) > r)
        }
    }
}

@Test func crowdedLabelsDoNotOverlap() {
    var ob = LabelLayout.Obstacles(view: view)
    let pts = (0..<9).map { Vec2(300 + Double($0 % 3) * 26, 300 + Double($0 / 3) * 26) }
    ob.dots = pts.map { ($0, 4) }
    let rs = pts.map { req($0, 12, 12) }
    let out = LabelLayout.place(rs, around: ob)
    for i in rs.indices { for j in rs.indices where j > i { #expect(box(rs[i], out[rs[i].id]!).overlap(box(rs[j], out[rs[j].id]!)) < 1) } }
}

/// 正下方的标签和斜着放的一样，离点留出空隙
@Test func labelBelowPointKeepsClearance() {
    var ob = LabelLayout.Obstacles(view: .init(x: 0, y: 0, w: 400, h: 400))
    let p = Vec2(200, 200)
    // 上方三条线，空隙在正下方
    for q in [Vec2(100, 200), Vec2(300, 200), Vec2(200, 300)] { ob.segments.append(.init(p, q)) }
    var r = req(p)
    r.clearance = 3
    let b = box(r, LabelLayout.place([r], around: ob)[r.id]!)
    #expect(p.y - (b.y + b.h) >= r.gap + 2.9, "\(b)")
    #expect(LabelLayout.straightness(LabelLayout.defaultDirection) < 1e-9)
}

@Test func pointOnLineKeepsItsSide() {
    var ob = LabelLayout.Obstacles(view: view)
    let p = Vec2(400, 300)
    var sides = Set<Bool>()
    for k in -20...20 {                                             // 直线轻微转动，标签不左右跳
        let d = Vec2(cos(0.3 + Double(k) * 0.002), sin(0.3 + Double(k) * 0.002))
        ob.segments = [.init(p - d * 500, p + d * 500)]
        let q = req(p), o = LabelLayout.place([q], around: ob)[q.id]!
        sides.insert(d.cross(box(q, o).center - p) > 0)
        #expect(box(q, o).length(of: ob.segments[0].a, ob.segments[0].b) < 0.5)
    }
    #expect(sides.count == 1)
}

@Test func movesSmoothlyWithoutObstacles() {
    var ob = LabelLayout.Obstacles(view: view)
    var last: Vec2?
    for k in 0..<200 {
        let a = Vec2(300, 300), b = a + Vec2(cos(Double(k) * 0.02), sin(Double(k) * 0.02)) * 120
        ob.segments = [.init(a, b)]
        let q = req(b), o = LabelLayout.place([q], around: ob)[q.id]! - b
        if let l = last { #expect(o.distance(to: l) < 1.5) }
        last = o
    }
}

@Test func staysInViewAndHandlesDegenerateInput() {
    var ob = LabelLayout.Obstacles(view: view)
    let corner = req(Vec2(797, 597))
    let o = LabelLayout.place([corner], around: ob)[corner.id]!
    #expect(o.x + corner.size.x <= 800.5 && o.y + corner.size.y <= 600.5)
    ob.segments = [.init(Vec2(5, 5), Vec2(5, 5))]                   // 零长线段
    let q = req(Vec2(5, 5), 0, 0)
    #expect(LabelLayout.place([q], around: ob)[q.id]!.x.isFinite)
    #expect(LabelLayout.place([], around: ob).isEmpty)
}

@Test func freeLabelMatchesOldPosition() {
    let q = req(Vec2(400, 300)), o = LabelLayout.place([q], around: .init(view: view))[q.id]!
    #expect(o.x > 400 && o.y > 300)                                 // 没有别的东西时在右上
}

@Test func axesSpecAndBackgroundCompat() throws {
    let old = #"{"formatVersion":1,"objects":[],"view":{"center":{"x":0,"y":0},"scale":50}}"#
    let s = try JSONDecoder().decode(Sketch.self, from: Data(old.utf8))
    #expect(s.background == .white)
    var t = s
    t.background = RGBA(0.9, 0.95, 1)
    #expect(try JSONDecoder().decode(Sketch.self, from: JSONEncoder().encode(t)) == t)
    t.background = RGBA(1, 1, 1, 0)                                 // 曾经存过透明底的画板当白色
    #expect(try JSONDecoder().decode(Sketch.self, from: JSONEncoder().encode(t)).background == .white)
    let a = try JSONDecoder().decode(AxesSpec.self, from: Data(#"{"showGrid":false}"#.utf8))
    #expect(!a.xFinite && !a.yFinite)
}

@Test func axesRangeScriptRoundTrip() throws {
    let objs = try ConstructionScript.parse("ax = axes(xMin=-2, xMax=3.5)")
    guard case .axes(let s) = objs[0].definition else { Issue.record(); return }
    #expect(s.xFinite && s.xMin == -2 && s.xMax == 3.5 && !s.yFinite)
    let again = try ConstructionScript.parse(ConstructionScript.export(objs))
    #expect(again[0].definition == objs[0].definition)
    #expect(throws: (any Error).self) { _ = try ConstructionScript.parse("ax = axes(xMin=3, xMax=1)") }
}
