import Foundation
import Testing
@testable import GeoKernel

/// 相切的交点：不变号，以前的变号法找不到
struct TangencyIntersectionTests {
    @Test func lineTouchingAParabolaGraph() {
        // y = x² 和 y = 2x − 1 相切于 (1, 1)
        var s = Sketch()
        let f = s.add(.function(expr: "x^2", xMin: nil, xMax: nil))
        let a = s.add(.freePoint(x: 0, y: -1)), b = s.add(.freePoint(x: 2, y: 3))
        let l = s.add(.lineThrough(a: a, b: b, kind: .line))
        let t = s.add(.intersection(a: f, b: l, branch: 0))
        let p = Solver.evaluate(s)[t]?.asPoint
        #expect(p.map { $0.distance(to: Vec2(1, 1)) < 1e-6 } == true)
    }

    @Test func twoEllipsesTouching() {
        // x²/4 + y² = 1 和 (x − 3)² + y² = 1 相切于 (2, 0)
        var s = Sketch()
        let e = s.add(.conicEquation(kind: .ellipse, a: "2", b: "1", h: "0", k: "0", vertical: false))
        let o = s.add(.freePoint(x: 3, y: 0))
        let c = s.add(.circleRadius(center: o, radius: "1"))
        let e2 = s.add(.conicEquation(kind: .ellipse, a: "1.5", b: "1", h: "3.5", k: "0", vertical: false))
        let t1 = s.add(.intersection(a: e, b: c, branch: 0))
        let t2 = s.add(.intersection(a: e, b: e2, branch: 0))
        let g = Solver.evaluate(s)
        #expect(g[t1]?.asPoint.map { $0.distance(to: Vec2(2, 0)) < 1e-6 } == true)
        #expect(g[t2]?.asPoint.map { $0.distance(to: Vec2(2, 0)) < 1e-6 } == true)
    }

    @Test func nearMissIsNotATouch() {
        // y = x² + 0.01 和 y = 0 不相交
        var s = Sketch()
        let f = s.add(.function(expr: "x^2+0.01", xMin: nil, xMax: nil))
        let a = s.add(.freePoint(x: -1, y: 0)), b = s.add(.freePoint(x: 1, y: 0))
        let l = s.add(.lineThrough(a: a, b: b, kind: .line))
        let t = s.add(.intersection(a: f, b: l, branch: 0))
        #expect(Solver.evaluate(s)[t]?.asPoint == nil)
    }
}
