import Foundation
import Testing
@testable import GeoKernel

private func geo(_ text: String, _ name: String) throws -> Geometry {
    let s = Sketch(objects: try ConstructionScript.parse(text))
    return Solver.evaluate(s)[s.objects.first { $0.name == name }!.id]!
}
private func inBox(_ g: Geometry, _ lo: (Double, Double), _ hi: (Double, Double)) -> Bool {
    Marquee.encloses(g, lo: Vec2(lo.0, lo.1), hi: Vec2(hi.0, hi.1), viewLo: Vec2(-10, -8), viewHi: Vec2(10, 8))
}

@Test func marqueeParametricCurve() throws {
    let g = try geo("k = parametric(\"2*cos(t)\", \"sin(t)\", 0, 6.2832)", "k")
    #expect(inBox(g, (-2.1, -1.1), (2.1, 1.1)))
    #expect(!inBox(g, (-2.1, -1.1), (1.9, 1.1)))     // 右边露出来一点
    #expect(!inBox(g, (-0.5, -0.5), (0.5, 0.5)))     // 在曲线内部，没碰到
    #expect(!inBox(g, (4, 4), (6, 6)))
}

@Test func marqueeFunctionGraph() throws {
    let whole = try geo("f = function(\"x^2\")", "f")
    #expect(inBox(whole, (-9, -7), (9, 7.5)))        // 几乎整个画面
    #expect(!inBox(whole, (-0.5, -0.5), (0.5, 0.5))) // 只框住顶点附近
    let part = try geo("f = function(\"x^2\", xMin=0, xMax=2)", "f")
    #expect(inBox(part, (-0.1, -0.1), (2.1, 4.1)))
    #expect(!inBox(part, (-0.1, -0.1), (2.1, 3)))
    let outside = try geo("f = function(\"x^2+100\")", "f")
    #expect(!inBox(outside, (-10, -8), (10, 8)))     // 画面里看不见
}

@Test func marqueeFiniteShapes() throws {
    let circle = try geo("A = (0, 0)\nc = circleRadius(A, \"1\")", "c")
    #expect(inBox(circle, (-1.1, -1.1), (1.1, 1.1)))
    #expect(!inBox(circle, (-1.1, -1.1), (0.9, 1.1)))
    let seg = try geo("A = (0, 0)\nB = (1, 1)\ns = segment(A, B)", "s")
    #expect(inBox(seg, (-0.1, -0.1), (1.1, 1.1)))
    let line = try geo("A = (0, 0)\nB = (1, 1)\nl = line(A, B)", "l")
    #expect(!inBox(line, (-9, -7), (9, 7)))          // 无限长的直线只看父对象
}
