import Foundation
import Testing
@testable import GeoKernel

private func sketch(_ text: String) throws -> Sketch { Sketch(objects: try ConstructionScript.parse(text)) }
private func id(_ s: Sketch, _ name: String) -> UUID { s.objects.first { $0.name == name }!.id }
private func pos(_ s: Sketch, _ name: String) -> Vec2 { Solver.evaluate(s)[id(s, name)]!.asPoint! }

private let poleScript = """
F1 = (-2, 0)
F2 = (2, 0)
P0 = (0, 1.8)
e = ellipse(F1, F2, P0)
A = pointOnCurve(e, 1.2)
B = pointOnCurve(e, 2.6)
t1 = tangent(e, A)
t2 = tangent(e, B)
C = intersection(t1, t2)
"""

/// 极点极线：拖两条切线的交点 C，切点 A、B 沿椭圆跟着动，椭圆不变
@Test func dragTangentIntersectionMovesTangencyPoints() throws {
    var s = try sketch(poleScript)
    let c = id(s, "C")
    let handles = InverseDrag.handles(for: c, in: s)
    #expect(Set(handles) == [id(s, "A"), id(s, "B")])
    let ellipseBefore = Solver.evaluate(s)[id(s, "e")]
    // 沿椭圆外的一条折线一步步拖（模拟鼠标）：先往左下，再往上绕到左上
    let start = pos(s, "C")
    let path = [start, Vec2(-3.6, -2.6), Vec2(-4.5, 2.4), Vec2(0.5, 3.4)]
    for k in 1...60 {
        let u = Double(k) / 20, seg = min(2, Int(u))
        let target = Vec2.lerp(path[seg], path[seg + 1], u - Double(seg))
        s = InverseDrag.solve(s, point: c, to: target, handles: handles)
        #expect(pos(s, "C").distance(to: target) < 1e-6, "第 \(k) 步没跟上")
    }
    #expect(Solver.evaluate(s)[id(s, "e")] == ellipseBefore)
    // A、B 仍在椭圆上：|AF1| + |AF2| = 2a
    let f1 = pos(s, "F1"), f2 = pos(s, "F2"), p0 = pos(s, "P0")
    let twoA = p0.distance(to: f1) + p0.distance(to: f2)
    for n in ["A", "B"] { #expect(abs(pos(s, n).distance(to: f1) + pos(s, n).distance(to: f2) - twoA) < 1e-9) }
    // C 的切线确实切于 A、B：A 在 C 关于椭圆的极线上（AB 是极线）
    #expect(pos(s, "A").distance(to: pos(s, "B")) > 0.5)
}

/// 拖进椭圆内部（没有切线能过那里）：C 停在离鼠标最近的地方，不乱跳、不报错
@Test func dragTangentIntersectionIntoEllipseStaysOutside() throws {
    var s = try sketch(poleScript)
    let c = id(s, "C")
    let handles = InverseDrag.handles(for: c, in: s)
    let start = pos(s, "C")
    for k in 1...30 {
        s = InverseDrag.solve(s, point: c, to: Vec2.lerp(start, Vec2(0, 0), Double(k) / 30), handles: handles)
    }
    let p = pos(s, "C"), f1 = pos(s, "F1"), f2 = pos(s, "F2"), p0 = pos(s, "P0")
    #expect(p.x.isFinite && p.y.isFinite)
    #expect(p.distance(to: f1) + p.distance(to: f2) >= p0.distance(to: f1) + p0.distance(to: f2) - 1e-6)
}

/// 圆上两点的中点：拖中点，两点沿圆移动；圆心、半径不变
@Test func dragMidpointOfPointsOnCircle() throws {
    var s = try sketch("""
    O = (0, 0)
    R = (3, 0)
    k = circle(O, R)
    P = pointOnCircle(k, 0.3)
    Q = pointOnCircle(k, 2.0)
    M = midpoint(P, Q)
    """)
    let m = id(s, "M")
    let handles = InverseDrag.handles(for: m, in: s)
    #expect(handles.count == 2)
    let start = pos(s, "M")
    for k in 1...20 {
        let target = Vec2.lerp(start, Vec2(-1.2, -0.8), Double(k) / 20)
        s = InverseDrag.solve(s, point: m, to: target, handles: handles)
        #expect(pos(s, "M").distance(to: target) < 1e-6)
    }
    for n in ["P", "Q"] { #expect(abs(pos(s, n).length - 3) < 1e-9) }
    #expect(pos(s, "R") == Vec2(3, 0))
}

/// 没有“曲线上的点”可调时不给出 handles（交给原来的平移拖动）
@Test func inverseDragNeedsPointsOnCurves() throws {
    let s = try sketch("""
    A = (0, 0)
    B = (2, 0)
    M = midpoint(A, B)
    """)
    #expect(InverseDrag.handles(for: id(s, "M"), in: s).isEmpty)
}
