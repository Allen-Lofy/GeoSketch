import Foundation
import GeoKernel
import Testing
@testable import GeoSketch

/// 曲线的式子里用点的坐标：拖点曲线跟着变，绕成一圈时不改
@MainActor
struct FormulaPointTests {
    private func editor(_ script: String) throws -> EditorModel {
        let e = try makeEditor(script)
        e.viewSize = CGSize(width: 800, height: 600)
        return e
    }
    private func id(_ e: EditorModel, _ n: String) throws -> UUID { try #require(e.sketch.objects.first { $0.name == n }).id }
    private func y(_ e: EditorModel, _ n: String, _ x: Double) throws -> Double? {
        guard case .function(let f)? = e.geometry[try id(e, n)] else { return nil }
        return f.point(at: x)?.y
    }
    private func drag(_ e: EditorModel, _ from: Vec2, _ to: Vec2) {
        let a = e.viewport.toScreen(from), b = e.viewport.toScreen(to)
        e.mouseDown(at: a, clickCount: 1, shift: false, panning: false)
        for i in 1...4 { e.mouseDragged(to: CGPoint(x: a.x + (b.x - a.x) * Double(i) / 4, y: a.y + (b.y - a.y) * Double(i) / 4)) }
        e.mouseUp(at: b)
    }

    @Test func draggingThePointMovesTheCurve() throws {
        let e = try editor("A = point(1, 3)\nf = function(\"y=5x+y(A)-x(A)\")")
        #expect(try y(e, "f", 0) == 2)
        drag(e, Vec2(1, 3), Vec2(3, -1))
        let p = try #require(e.geometry[try id(e, "A")]?.asPoint)
        #expect(p.distance(to: Vec2(3, -1)) < 0.3)
        #expect(abs(try #require(try y(e, "f", 0)) - (p.y - p.x)) < 1e-9)
    }

    /// 点不会吸附到由它决定的曲线上
    @Test func doesNotAttachToItsOwnCurve() throws {
        let e = try editor("A = point(1, 3)\nf = function(\"x+y(A)-3\")\ng = function(\"-2\", -3, 3)")
        #expect(e.attachTarget(for: Vec2(0, 0), excluding: e.sketch.descendants(of: [try id(e, "A")])) == nil)
        #expect(e.attachTarget(for: Vec2(1, -2), excluding: e.sketch.descendants(of: [try id(e, "A")])) != nil)
    }

    @Test func loopsAreRefused() throws {
        let e = try editor("f = function(\"x\")\nP = pointOnCurve(f, 1)\nO = point(0, 0)\nc = circleRadius(O, 2)\nQ = pointOnCircle(c, 0)")
        let f = try id(e, "f"), c = try id(e, "c"), o = try id(e, "O")
        e.edit([f], action: "修改") { $0.definition = .function(expr: "x+y(P)", xMin: nil, xMax: nil) }
        #expect(try y(e, "f", 1) == 1 && e.status.message?.contains("P") == true)
        e.perform("半径") { $0[c]?.definition = .circleRadius(center: o, radius: "x(Q)") }
        #expect(e.geometry[c] == .circle(center: Vec2(0, 0), radius: 2))
        e.edit([f], action: "修改") { $0.definition = .function(expr: "x+y(Q)+1", xMin: nil, xMax: nil) }
        #expect(try y(e, "f", 1) == 2)
    }

    @Test func derivativeAndExactValues() throws {
        let e = try editor("A = point(1, 2)\nf = function(\"x^2-y(A)\")\nZ = functionPoint(f, zero, 1)")
        e.createDerivative(of: try id(e, "f"))
        let d = try #require(e.sketch.objects.last)
        guard case .function(let g)? = e.geometry[d.id] else { Issue.record("没有导函数"); return }
        #expect(abs((g.point(at: 3)?.y ?? 0) - 6) < 1e-9)
        #expect(e.measurements(for: try #require(e.sketch.objects.first { $0.name == "Z" })).contains { $0.exact?.contains("sqrt{2}") == true })
    }

    @Test func missingPointIsExplained() throws {
        let objs = try ConstructionScript.parse("f = function(\"x+y(Q)\")")
        #expect(ConstructionScript.problems(objs).first?.contains("没有叫 Q 的点") == true)
    }
}
