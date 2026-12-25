import Foundation
import Testing
@testable import GeoKernel

/// 连写的 ax^2 是 a·x^2，不是 (ax)^2
struct ProductPowerTests {
    private let vars = ["a": -0.7, "b": 2.0, "k": 3.0]
    private func at(_ s: String, _ x: Double) throws -> (Double, Double?) {
        let e = try ExprParser.parse(s)
        var v = vars; v["x"] = x
        return (try e.evaluate(EvalContext(variables: v)), CompiledExpr(e, variable: "x", vars: vars).map { $0(x) })
    }

    @Test func powerBindsToTheLastLetter() throws {
        let x = 1.3, a = -0.7, b = 2.0
        for (s, want) in [("ax^2", a * x * x), ("ax^{2}", a * x * x), ("ax²", a * x * x), ("ax^2+bx+1", a * x * x + b * x + 1), ("2abx^3", 2 * a * b * x * x * x),
                          ("-ax^2", -a * x * x), ("1/bx^2", 1 / (b * x * x)), ("sin ax^2", sin(a * x * x)), ("sinax", sin(a * x)), ("xe^x", x * exp(x)), ("(ax)^2", a * a * x * x),
                          ("a(x-1)^2", a * 0.3 * 0.3), ("2^{bx}", pow(2, b * x)), ("ax^bx", a * pow(x, b * x)), ("|ax^2|", abs(a * x * x))] {
            let (v, c) = try at(s, x)
            #expect(abs(v - want) < 1e-12, "\(s) = \(v)，应是 \(want)")
            #expect(c.map { abs($0 - want) < 1e-12 } == true, "\(s) 编译后 \(String(describing: c))")
        }
        #expect(try ExprParser.parse(ExprParser.parse("(ax)^2").latex) == ExprParser.parse("(ax)^2"))
        // 真有叫 ab 的滑块：整个名字的幂
        #expect(try ExprParser.parse("ab^2").evaluate(EvalContext(variables: ["ab": 3, "a": 1, "b": 1])) == 9)
    }

    @Test func derivativeAndFeatures() throws {
        let d = try Symbolic.derivative(ExprParser.parse("ax^2+bx"), known: ["a", "b"])
        for x in [-1.0, 0.4, 2] {
            #expect(abs(try d.evaluate(EvalContext(variables: ["a": -0.7, "b": 2, "x": x])) - (-1.4 * x + 2)) < 1e-12, "\(d.latex)")
            // 写成 LaTeX 再读回来不变
            #expect(abs(try ExprParser.parse(d.latex).evaluate(EvalContext(variables: ["a": -0.7, "b": 2, "x": x])) - (-1.4 * x + 2)) < 1e-12, "\(d.latex)")
        }
        let f = FunctionGeom(form: .graph(try ExprParser.parse("ax^2+bx")), tMin: -5, tMax: 5, variables: ["a": -0.5, "b": 2])
        #expect(FunctionFeatures.extrema(f).contains { $0.distance(to: Vec2(2, 2)) < 1e-9 })
        #expect(ExactCalculus.functionPoint(expr: "ax^2-1", variables: ["a": 3], extremum: false, near: 1 / 3.0.squareRoot())?.x == "\\frac{\\sqrt{3}}{3}")
        #expect(ExactCalculus.integral(upper: "ax^2", lower: nil, a: "0", b: "1", variables: ["a": -1], value: -1.0 / 3) != nil)
    }

    /// 改滑块的名字：连写的也跟着改，图像不变
    @Test func renamingKeepsTheCurve() throws {
        for src in ["ax^2+1", "1/ax^2", "sinax", "ax^{ax}", "bax²", "abx"] {
            var s = Sketch(objects: try ConstructionScript.parse("a = slider(-0.7, -5, 5)\nb = slider(2, 0, 5)\nf = function(\"\(src)\")"))
            func value() throws -> Double? {
                guard case .function(let f)? = Solver.evaluate(s)[s.objects.first { $0.name == "f" }!.id] else { return nil }
                return f.point(at: 1.3)?.y
            }
            let y = try value()
            s.rename(s.objects.first { $0.name == "a" }!.id, to: "k_1")
            let z = try value()
            #expect(y == nil && z == nil || abs((y ?? 0) - (z ?? 9)) < 1e-12, "\(src) → \(s.objects.last!.definition)：\(String(describing: y)) → \(String(describing: z))")
            #expect(!s.objects.last!.definition.expressions.contains { $0.contains("ax") })
        }
        // 另有叫 ab 的滑块：改 a 时不能把它拆开
        var s = Sketch(objects: try ConstructionScript.parse("a = slider(2, 0, 5)\nab = slider(3, 0, 5)\nf = function(\"ab+a\")"))
        s.rename(s.objects[0].id, to: "c")
        #expect(s.objects.last!.definition.expressions.first == "ab+c")
    }
}
