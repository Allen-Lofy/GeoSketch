import Testing
@testable import GeoKernel

@Suite struct MathFieldLatexTests {
    @Test func definiteIntegralInCurve() throws {
        let cases: [(String, Double)] = [
            (#"\int_0^x t\,dt"#, 2),
            (#"\int_0^x dt"#, 2),
            (#"\int_{0}^{1}\pi\,dt"#, .pi),
            (#"\int_0^1 \theta\,\mathrm{d}\theta"#, 0.5),
            (#"\int^{x}_{0}t\mathrm{d}t+1"#, 3),
            (#"2\int_{1}^{x}t^2\differentialD t"#, 14.0 / 3),
            (#"\int_{\pi}^{0}\sin(t)dt"#, -2),
            (#"\int_0^1 (x+t)dt"#, 2.5),
            (#"\int_0^x x dx + x"#, 4),
            (#"\int_{0}^{1} tdt+\int_{0}^{1} udu"#, 1),
        ]
        let ctx = EvalContext(variables: ["x": 2, "t": 37])
        for (source, expected) in cases {
            let expr = try ExprParser.parse(MathFieldLatex.fromField(source, expression: true))
            #expect(abs(try expr.evaluate(ctx) - expected) < 1e-7, "\(source)")
            #expect(abs(try ExprParser.parse(expr.latex).evaluate(ctx) - expected) < 1e-7)
            #expect(!expr.variableNames.contains("t"))
        }
        let e = try ExprParser.parse(#"\int_{0}^{x}t^2\,dt"#)
        let curve = FunctionGeom(form: .graph(e), tMin: nil, tMax: nil)
        #expect(abs(try #require(curve.point(at: -3)).y + 9) < 1e-7)
        #expect(curve.point(at: 0) == .zero)
        #expect(try ExprParser.parse("dt") == .variable("dt"))
        for source in [#"\int"#, #"\int_0^x"#, #"\int_0^x t"#, #"\int_0^x \int_0^t u du dt"#] {
            #expect(throws: ExprError.self) { try ExprParser.parse(source) }
        }
    }

    /// MathLive 常见的输出都能被表达式解析器读懂
    @Test func parserReadsMathLiveOutput() throws {
        let cases: [(String, Double, Double)] = [
            (#"\sin\left(x\right)+x^{2}"#, 1, 1.8414709848),
            (#"\frac{1}{x}+2"#, 2, 2.5),
            (#"e^{x}"#, 1, 2.718281828),
            (#"\left|x-1\right|"#, -1, 2),
            (#"2\cos\left(\theta\right)"#, 0, 2),
            (#"\frac{\pi}{2}x"#, 1, 1.5707963268),
            (#"x\cdot3"#, 2, 6),
            (#"\ln\left(x\right)"#, 1, 0),
            (#"\log_2\left(x\right)"#, 8, 3),
            (#"\log_{2}\left(x\right)"#, 8, 3),
            (#"\left\lfloor x\right\rfloor"#, 2.5, 2),
            (#"\arcsin\left(x\right)"#, 1, 1.5707963268),
            (#"\sqrt[3]{x}"#, 8, 2),
            (#"\operatorname{sgn}\left(x\right)"#, -3, -1),
            (#"x\times2"#, 3, 6),
            (#"\left\lbrace x\right\rbrace"#, 2.25, 0.25),
            (#"x^{\frac{1}{2}}"#, 4, 2),
        ]
        for (s, x, want) in cases {
            let src = MathFieldLatex.fromField(s, expression: true)
            let e = try ExprParser.parse(src)
            let v = try e.evaluate(EvalContext(variables: ["x": x, "t": x, "theta": x]))
            #expect(abs(v - want) < 1e-6, "\(s) → \(src) = \(v)")
        }
    }

    /// 脚本写法进可视化框先换成 LaTeX；换不了、换了意思会变的原样
    @Test func scriptBecomesLatex() throws {
        let f = { MathFieldLatex.toField($0, expression: true) }
        #expect(f("sqrt(2+a_n)").hasPrefix(#"\sqrt{2+a"#))
        #expect(f("x^(1/2)") == #"\sqrt{x}"#)
        #expect(f("sin(2x)+1").contains(#"\sin"#))
        #expect(f("(x^2-y^2)/2") == "(x^2-y^2)/2", "框里本来就对的不动")
        for s in ["", "sqrt(", "sqrt(0.123456789x)", #"\sqrt{x}"#, "x^2+1"] { #expect(f(s) == s) }
        #expect(MathFieldLatex.fromScript("x^2+y^2=2x").contains("="))
        #expect(MathFieldLatex.toField("sqrt(x)") == "sqrt(x)", "标注里的文字不动")
        for s in ["sqrt(2+x)", "x^(1/3)", "abs(x-1)/2", "exp(-x)", "root(3,x)", "log(2,x)", "floor(x/2)", "x sin(x)^2", "2^(x+1)-ln(x)"] {
            let a = try ExprParser.parse(s), b = try ExprParser.parse(MathFieldLatex.fromField(f(s), expression: true)), c = EvalContext(variables: ["x": 1.7])
            #expect(abs(try a.evaluate(c) - b.evaluate(c)) < 1e-9, "\(s) → \(f(s))")
        }
        let s = Sketch(objects: try ConstructionScript.parse("f = function(\"sqrt(x)\")\na = sequence(recursive=\"sqrt(2+a_n)\", first=\"1\", N=5)"))
        #expect(s.objects.map(s.describeMath).contains(#"函数 $y=\sqrt{x}$"#))
        #expect(s.objects.map(s.describeMath).contains { $0.hasPrefix(#"递推数列 $a_{n+1}=\sqrt{2+a"#) })
    }

    @Test func dynamicRoundTrip() {
        let s = #"AB={{len(A,B):3}},\ \angle A={{angle(B,A,C)}}^\circ"#
        let f = MathFieldLatex.toField(s)
        #expect(f == #"AB=\dyn{len(A,B):3},\ \angle A=\dyn{angle(B,A,C)}^\circ"#)
        #expect(MathFieldLatex.fromField(f) == s)
        #expect(MathFieldLatex.fromField(#"\mleft(x\mright)\exponentialE"#, expression: true) == #"\left(x\right)e"#)
        #expect(MathFieldLatex.fromField(#"\frac{\placeholder{}}{2}"#) == #"\frac{}{2}"#)
    }

    @Test func symbolAliasesRespectCommandBoundaries() {
        let s = #"A^\dag+B^{\ddag}，\dag注记\dagger\dagx\\dag"#
        let normalized = #"A^\dagger+B^{\ddagger}，\dagger注记\dagger\dagx\\dag"#
        #expect(MathFieldLatex.standardSymbols(MathFieldLatex.fromField(s)) == normalized)
        let source = MathFieldLatex.fromField(#"x^{\doubleprime}=\dyn{1+2}"#)
        #expect(DynamicText.substitute(source, context: EvalContext()) == #"x^{\doubleprime}=3"#)
        #expect(MathFieldLatex.standardSymbols(normalized) == normalized)
        let typst = LatexToTypst.convert(#"A^\dagger+B^\ddag"#)
        #expect(typst.typst == "A^†+B^‡" && typst.unknown.isEmpty)
    }

    @Test func templates() {
        #expect(MathFieldLatex.template(#"\frac{#}{}"#) == #"\frac{#0}{#?}"#)
        #expect(MathFieldLatex.template(#"\log_{#}()"#) == #"\log_{#0}(#?)"#)
        #expect(MathFieldLatex.template(#"\frac{a}{b}"#) == #"\frac{#0}{#?}"#)
        #expect(MathFieldLatex.template(#"\sqrt{x}"#) == #"\sqrt{#0}"#)
        #expect(MathFieldLatex.template("{{len(A,B)}}") == #"\dyn{len(A,B)}"#)
        #expect(MathFieldLatex.template(#"\angle "#) == #"\angle "#)
    }
}
