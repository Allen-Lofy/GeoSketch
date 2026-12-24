import Foundation
import Testing
@testable import GeoKernel

/// 式子里用点的坐标、长度等：y = 5x + y(A) − x(A)
@Suite struct ObjectRefsTests {
    private func sketch(_ text: String) throws -> Sketch { Sketch(objects: try ConstructionScript.parse(text)) }
    private func id(_ s: Sketch, _ n: String) -> UUID { s.objects.first { $0.name == n }!.id }
    private func value(_ s: Sketch, _ n: String, _ x: Double) -> Vec2? {
        guard case .function(let f)? = Solver.solve(s).geometry[id(s, n)] else { return nil }
        return f.point(at: x)
    }
    private func near(_ p: Vec2?, _ x: Double, _ y: Double) -> Bool { p.map { abs($0.x - x) < 1e-9 && abs($0.y - y) < 1e-9 } ?? false }
    private func move(_ s: inout Sketch, _ n: String, _ x: Double, _ y: Double) { s[id(s, n)]?.definition = .freePoint(x: x, y: y) }

    @Test func functionFollowsPoint() throws {
        var s = try sketch("A = point(1, 3)\nf = function(\"y=5x+y(A)-x(A)\")\ng = function(\"5x+y_A-x_{A}\")")
        #expect(near(value(s, "f", 2), 2, 12) && near(value(s, "g", 2), 2, 12))
        move(&s, "A", 4, 1)
        #expect(near(value(s, "f", 2), 2, 7) && near(value(s, "g", 2), 2, 7))
    }

    @Test func everyKindOfCurve() throws {
        var s = try sketch("""
        A = point(1, 2)
        B = point(4, 6)
        k = slider(2, 0, 5)
        p = parametric("x(A)+cos(t)", "y(A)+k*sin(t)", 0, 6.28)
        q = polar("dist(A,B)*cos(theta)", 0, 3.14)
        w = piecewise("x+y(A)", "x(A)", "x(B)", "[]")
        c = implicit("(x-x(A))^2+(y-y(A))^2=dist(A,B)^2")
        """)
        #expect(near(value(s, "p", 0), 2, 2) && near(value(s, "q", 0), 5, 0) && near(value(s, "w", 3), 3, 5))
        #expect(value(s, "w", 0.5) == nil)
        guard case .implicit(let g)? = Solver.solve(s).geometry[id(s, "c")] else { Issue.record("隐函数没有作出"); return }
        let pts = g.samples(in: Vec2(-10, -10), Vec2(10, 10), pixel: 0.1).flatMap { $0 }
        #expect(pts.count > 20 && pts.allSatisfy { abs($0.distance(to: Vec2(1, 2)) - 5) < 0.05 })
        move(&s, "A", 1, 6)
        #expect(near(value(s, "q", 0), 3, 0) && near(value(s, "w", 3), 3, 9))
    }

    /// 曲线写在点前面，也要先算点；曲线上的点、交点再跟着曲线
    @Test func orderDoesNotMatter() throws {
        var s = try sketch("A = point(0, 1)\nf = function(\"x+y(A)\")\nP = pointOnCurve(f, 2)")
        let i = s.objects.firstIndex { $0.name == "A" }!
        s.objects.append(s.objects.remove(at: i))
        let r = Solver.solve(s)
        #expect(near(r.geometry[id(s, "P")]?.asPoint, 2, 3))
        #expect(s.descendants(of: [id(s, "A")]) == [id(s, "f"), id(s, "P")])
        #expect(s.ancestors(of: [id(s, "P")]) == [id(s, "A"), id(s, "f")])
    }

    @Test func angleAndSliderNames() throws {
        let s = try sketch("A = point(1, 0)\nO = point(0, 0)\nB = point(0, 1)\nm = angleMark(A, O, B)\nx1 = slider(2, 0, 5)\nf = function(\"x*m\")\nk = slider(3, 0, 5)\ng = function(\"x(k)\")")
        #expect(near(value(s, "f", 1), 1, 90))
        #expect(near(value(s, "g", 2), 2, 6))   // k 是滑块：x 乘 k
    }

    @Test func rename() throws {
        var s = try sketch("A = point(1, 3)\nB = point(2, 2)\nf = function(\"5x+y(A)-x(A)+dist(A, B)\")\nc = circleRadius(B, \"x(A)\")")
        let before = value(s, "f", 1)
        _ = s.rename(id(s, "A"), to: "P_1")
        guard case .function(let e, _, _) = s[id(s, "f")]!.definition else { return }
        #expect(e == "5x+y(P_1)-x(P_1)+dist(P_1, B)")
        #expect(value(s, "f", 1) == before)
        // 换成已有的名字：两个点互换
        _ = s.rename(id(s, "B"), to: "P_1")
        #expect(value(s, "f", 1) == before)
        #expect(Solver.solve(s).geometry[id(s, "c")] == .circle(center: Vec2(2, 2), radius: 1))
    }

    @Test func renamingText() {
        let m = ["A": "Q", "B": "A"]
        #expect(MeasureText.renaming(#"5x+x\left(A\right)-\mathrm{dist}\left(A,B\right)"#, m) == #"5x+x\left(Q\right)-\mathrm{dist}\left(Q,A\right)"#)
        #expect(MeasureText.renaming("x_{A}+y_B+max(A,1)+x^2", m) == "x_{Q}+y_A+max(A,1)+x^2")
        #expect(MeasureText.renaming("x_A", ["A": "P_1"]) == "x_{P_1}")
    }

    @Test func removal() throws {
        let s = try sketch("A = point(1, 3)\nB = point(-2, 0)\nf = function(\"5x+y(A)-x(B)\")\nh = function(\"x\")")
        var gone = s
        _ = gone.remove([id(s, "A")])
        #expect(!gone.objects.contains { $0.name == "f" } && gone.objects.contains { $0.name == "h" })
        var kept = s
        _ = kept.removeKeepingChildren([id(s, "A"), id(s, "B")], geometry: Solver.solve(s).geometry)
        #expect(near(value(kept, "f", 1), 1, 10))
    }

    /// A 在曲线上、曲线又用 A：不会卡住，也看得出是谁
    @Test func cycles() throws {
        var s = try sketch("A = point(1, 3)\nf = function(\"x\")\nP = pointOnCurve(f, 1)\nQ = point(0, 0)")
        #expect(s.nameCycle(id(s, "f"), .function(expr: "x+y(P)", xMin: nil, xMax: nil)) == "P")
        #expect(s.nameCycle(id(s, "f"), .function(expr: "x+y(Q)", xMin: nil, xMax: nil)) == nil)
        #expect(s.nameCycle(id(s, "Q"), .circleRadius(center: id(s, "A"), radius: "x(Q)")) == "Q")
        s[id(s, "f")]?.definition = .function(expr: "x+y(P)", xMin: nil, xMax: nil)
        #expect(value(s, "f", 1) == nil)
        #expect(s.descendants(of: [id(s, "f")]).contains(id(s, "P")))
        #expect(near(Solver.solve(s).geometry[id(s, "Q")]?.asPoint, 0, 0))
    }

    @Test func missingNamesAreUndefined() throws {
        let s = try sketch("A = point(1, 3)\nB = point(2, 2)\nl = line(A, B)")
        let ctx = EvalContext.of(s, geometry: Solver.solve(s).geometry)
        #expect(ctx.referenceProblem(in: ["x+y(A)"]) == nil && ctx.referenceProblem(in: ["x(k)"]) == nil)
        #expect(ctx.referenceProblem(in: ["x+y(Q)"])?.contains("Q") == true)
        #expect(ctx.referenceProblem(in: ["dist(A,Z)=x"])?.contains("Z") == true)
        #expect(ctx.referenceProblem(in: ["x_Q"])?.contains("Q") == true)
        var t = s
        let f = t.add(.function(expr: "x+y(Q)", xMin: nil, xMax: nil))
        #expect(Solver.solve(t).geometry[f] == .undefined)
    }

    @Test func copiesBringTheirPoints() throws {
        var s = try sketch("A = point(1, 3)\nf = function(\"x+y(A)\")")
        let part = s.extract([id(s, "f")])
        let ids = s.insert(part)
        #expect(ids.count == 2)
        let g = s.objects.last { $0.kind == .function }!, p = s.objects.last { $0.kind == .point }!
        #expect(p.name != "A" && g.definition == .function(expr: "x+y(\(p.name))", xMin: nil, xMax: nil))
    }

    @Test func locusThroughFormula() throws {
        let s = try sketch("O = point(0, 0)\nc = circleRadius(O, 2)\nD = pointOnCircle(c, 0)\nf = function(\"x*y(D)\")\nP = pointOnCurve(f, 1)\nL = locus(P, D)")
        guard case .polyline(let pts)? = Solver.solve(s).geometry[id(s, "L")] else { Issue.record("没有轨迹"); return }
        #expect(pts.flatMap { $0 }.map(\.y).max().map { abs($0 - 2) < 0.01 } == true)
    }

    @Test func calculus() throws {
        let d = try Symbolic.derivative(ExprParser.parse("x^2+x*y(A)+dist(A,B)"))
        #expect(try d.evaluate(EvalContext(variables: ["x": 1, "y(A)": 3])) == 5)
        #expect(ExactCalculus.functionPoint(expr: "x^2-y(A)", variables: ["y(A)": 2], extremum: false, near: 2.0.squareRoot())?.x == #"\sqrt{2}"#)
        let tex = try ExprParser.parse("5x+y(A)-x(A)+dist(A,B)").latex
        #expect(tex.contains("y_{A}"))
        #expect(try ExprParser.parse(tex).evaluate(EvalContext(variables: ["x": 1, "y_A": 3, "x_A": 1, "dist(A,B)": 2])) == 9)
    }
}
