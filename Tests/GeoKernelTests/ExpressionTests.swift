import Foundation
import Testing
@testable import GeoKernel

private func ev(_ s: String, x: Double = 0) throws -> Double {
    try ExprParser.parse(s).evaluate(EvalContext(variables: ["x": x, "t": x]))
}

@Test func arithmeticAndPrecedence() throws {
    #expect(try ev("1+2*3") == 7)
    #expect(try ev("2^3^2") == 512)
    #expect(try ev("-x^2", x: 3) == -9)
    #expect(try ev("2^-1") == 0.5)
    #expect(try ev("(1+2)(3+4)") == 21)
}

@Test func implicitMultiplicationAndFunctions() throws {
    #expect(try ev("2x+1", x: 3) == 7)
    #expect(try ev("x(x+1)", x: 3) == 12)
    #expect(abs(try ev("2sinx", x: .pi / 2) - 2) < 1e-12)
    #expect(abs(try ev("sin x cos x", x: .pi / 4) - 0.5) < 1e-12)
    #expect(try ev("|x-5|", x: 2) == 3)
    #expect(abs(try ev("2pi") - 2 * .pi) < 1e-12)
    #expect(try ev("sqrt(16)") == 4)
    #expect(try ev("(-8)^(1/3)") == -2)
    #expect(abs(try ev("ln(e)") - 1) < 1e-12)
    #expect(try ev("x²".replacingOccurrences(of: "²", with: "^2"), x: 3) == 9)
}

@Test func parseErrors() {
    #expect(throws: ExprError.self) { try ExprParser.parse("2+") }
    #expect(throws: ExprError.self) { try ExprParser.parse("(1+2") }
    #expect(throws: ExprError.self) { try ExprParser.parse("1 $ 2") }
    #expect(throws: ExprError.self) { try ev("foo + 1") }
}

@Test func measurementsAndDynamicText() throws {
    var s = Sketch()
    let a = s.add(.freePoint(x: 0, y: 0), name: "A")
    let b = s.add(.freePoint(x: 3, y: 0), name: "B")
    let c = s.add(.freePoint(x: 0, y: 4), name: "C")
    s.add(.lineThrough(a: b, b: c, kind: .segment), name: "a")
    s.add(.polygon(points: [a, b, c]), name: "poly1")
    let ctx = EvalContext.of(s, geometry: Solver.evaluate(s))
    #expect(DynamicText.substitute("|BC|={{len(B,C)}}", context: ctx) == "|BC|=5")
    #expect(DynamicText.substitute("{{len(a)}}", context: ctx) == "5")
    #expect(DynamicText.substitute("\\angle BAC={{angle(B,A,C)}}^\\circ", context: ctx) == "\\angle BAC=90^\\circ")
    #expect(DynamicText.substitute("S={{area(poly1)}}", context: ctx) == "S=6")
    #expect(DynamicText.substitute("{{angle(A,B,C):1}}", context: ctx) == "53.1")
    #expect(DynamicText.substitute("A({{x(A)}},{{y(C)}})", context: ctx) == "A(0,4)")
    #expect(DynamicText.substitute("{{len(A,Z)}}", context: ctx) == "?")
}

@Test func latexOfExpressions() throws {
    #expect(try ExprParser.parse("x^2-2x+1").latex == "x^{2}-2x+1")
    #expect(try ExprParser.parse("1/(x+1)").latex == "\\frac{1}{x+1}")
    #expect(try ExprParser.parse("sqrt(x)").latex == "\\sqrt{x}")
    #expect(try ExprParser.parse("2sin(x)").latex == "2\\sin x")
}

/// 输入面板：直接打出来或粘贴的数学符号
@Test func unicodeMathSymbols() throws {
    #expect(try ev("x²", x: 3) == 9)
    #expect(try ev("2x³", x: 2) == 16)
    #expect(try ev("√x", x: 9) == 3)
    #expect(try ev("√(x+7)", x: 9) == 4)
    #expect(try ev("x²+3x−1", x: 2) == 9)
    #expect(abs(try ev("2π") - 2 * .pi) < 1e-12)
    #expect(try ev("6÷2×3") == 9)
    #expect(try ev("A_1+1".replacingOccurrences(of: "A_1", with: "x"), x: 1) == 2)
}

/// LaTeX 写法：输入面板里的函数名都用反斜杠
@Test func latexSyntax() throws {
    #expect(try ev(#"\sqrt{x}"#, x: 9) == 3)
    #expect(try ev(#"\sqrt x"#, x: 16) == 4)
    #expect(abs(try ev(#"\sqrt[3]{x}"#, x: -8) + 2) < 1e-12)
    #expect(abs(try ev(#"\sqrt[4]{x}"#, x: 81) - 3) < 1e-12)
    #expect(try ev(#"\frac{x+1}{2}"#, x: 3) == 2)
    #expect(try ev(#"\frac{1}{2}x"#, x: 6) == 3)
    #expect(try ev(#"\dfrac{x}{4}"#, x: 8) == 2)
    #expect(try ev(#"x^{2}+2x"#, x: 3) == 15)
    #expect(abs(try ev(#"e^{x}"#, x: 1) - M_E) < 1e-12)
    #expect(abs(try ev(#"2\sin x\cos x"#, x: 0.3) - sin(0.6)) < 1e-12)
    #expect(abs(try ev(#"\sin(2x)"#, x: 0.3) - sin(0.6)) < 1e-12)
    #expect(abs(try ev(#"\sin^{2}x+\cos^2 x"#, x: 0.5) - 1) < 1e-12)
    #expect(abs(try ev(#"\tan^{2}(x)"#, x: 0.5) - pow(tan(0.5), 2)) < 1e-12)
    #expect(abs(try ev(#"2\pi"#) - 2 * .pi) < 1e-12)
    #expect(try ev(#"3\cdot x"#, x: 2) == 6)
    #expect(try ev(#"6\div 3\times x"#, x: 2) == 4)
    #expect(abs(try ev(#"\log_2 8"#) - 3) < 1e-12)
    #expect(abs(try ev(#"\log_{3}(x)"#, x: 27) - 3) < 1e-12)
    #expect(abs(try ev(#"\ln(e^{2})"#) - 2) < 1e-12)
    #expect(try ev(#"\left|x-3\right|"#, x: 1) == 2)
    #expect(try ev(#"\left(x+1\right)^{2}"#, x: 2) == 9)
}

/// 取整一类
@Test func roundingFunctions() throws {
    #expect(try ev(#"\lfloor x\rfloor"#, x: -1.5) == -2)
    #expect(try ev(#"\left\lfloor x \right\rfloor"#, x: 2.7) == 2)
    #expect(try ev(#"\lceil x\rceil"#, x: 2.1) == 3)
    #expect(try ev("⌊x⌋+⌈x⌉", x: 2.5) == 5)
    #expect(abs(try ev(#"\{x\}"#, x: -1.25) - 0.75) < 1e-12)
    #expect(abs(try ev("frac(x)", x: 3.4) - 0.4) < 1e-12)
    #expect(try ev(#"\operatorname{round}(x)"#, x: 2.5) == 3)
    #expect(try ev(#"\operatorname{sgn}(x)"#, x: -4) == -1)
    #expect(try ev("sgn x", x: 0) == 0)
    #expect(try ev(#"x \bmod 3"#, x: -1) == 2)
    #expect(try ev("mod(x, 3)", x: 7) == 1)
    #expect(try ev(#"2\lfloor x\rfloor x"#, x: 1.5) == 3)
    #expect(try ev(#"\max(x, 2)"#, x: 1) == 2)
}

/// 输出的 LaTeX 能原样解析回来，数值一致（标注和编辑往返）
@Test func latexRoundTrip() throws {
    for src in [#"\lfloor x\rfloor"#, #"\lceil x/2\rceil"#, #"\{x\}"#, #"\operatorname{sgn}(x)"#, #"\sqrt[3]{x}"#,
                #"\log_{2}(x)"#, #"x\bmod 3"#, "round(x)", "sqrt(x+1)", "2sin(x)+cos(x)^2", "abs(x-1)", "exp(x)"] {
        let e = try ExprParser.parse(src)
        let back = try ExprParser.parse(e.latex)
        for x in [0.7, 1.3, 2.9, 5.5] {
            let ctx = EvalContext(variables: ["x": x])
            #expect(abs(try e.evaluate(ctx) - back.evaluate(ctx)) < 1e-9, "\(src) → \(e.latex)")
        }
    }
}

/// 打错的 LaTeX 给出看得懂的错误
@Test func latexErrors() throws {
    #expect(throws: ExprError.self) { try ExprParser.parse(#"\foo x"#) }
    #expect(throws: ExprError.self) { try ExprParser.parse(#"\lfloor x"#) }
    #expect(throws: ExprError.self) { try ExprParser.parse(#"\frac{1}"#) }
}

/// 编译后的求值和逐层求值完全一样（包括没有意义的地方）
@Test func compiledMatchesEvaluate() throws {
    let vars = ["a": 1.7, "k": -0.6, "b_1": 2.5]
    let list = ["x^2-2x", "sin x + cos(2x)", "x^3/6-x", "\\frac{3}{x^{2}+1}", "\\sqrt[3]{x}", "\\log_{2}(x)", "\\lfloor x\\rfloor", "\\{x\\}", "x \\bmod 3", "a x^2 + k x",
                "e^x", "2pi x", "x(x+1)", "|x|-1", "tan x", "1/x", "x^(1/3)", "x^(2/3)", "x^x", "ln x", "log(x)", "sqrt(4-x^2)", "sgn(x)", "arctan(x)/a", "a^x", "-x^2", "ax", "cot x", "root(3, x)", "cbrt(x)", "round(x)"]
    var n = 0
    for s in list {
        guard let e = try? ExprParser.parse(s) else { Issue.record("解析不了 \(s)"); continue }
        guard let c = CompiledExpr(e, variable: "x", vars: vars) else { Issue.record("编译不了 \(s)"); continue }
        for i in -60...60 {
            let x = Double(i) * 0.173
            var v = vars; v["x"] = x
            let p = try e.evaluate(EvalContext(variables: v)), q = c(x)
            #expect(p == q || p.isNaN && q.isNaN, "\(s) 在 \(x)：\(p)、\(q)")
            n += 1
        }
    }
    #expect(n > 3000)
    // 用到对象、未知变量的编译不了，按原来的方式算
    #expect(CompiledExpr(try ExprParser.parse("len(A,B)+x"), variable: "x", vars: [:]) == nil)
    #expect(CompiledExpr(try ExprParser.parse("q+x"), variable: "x", vars: [:]) == nil)
    // 改了参数重新编译
    var f = FunctionGeom(form: .graph(try ExprParser.parse("a x")), tMin: nil, tMax: nil, variables: ["a": 2])
    #expect(f.point(at: 3) == Vec2(3, 6))
    f.variables = ["a": 5]
    #expect(f.point(at: 3) == Vec2(3, 15))
}
