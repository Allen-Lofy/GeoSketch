import Foundation
import Testing
@testable import GeoKernel

private let functions = [
    "x^3/6-x", "x^2-2x", "3x^2+2x+1", #"\frac{3}{x^{2}+1}"#, #"\sin x"#, #"\sin(2x)"#, #"x\sin x"#, "e^{x}", "e^{2x}",
    "x e^{x}", #"\ln x"#, #"\ln(x^2+1)"#, #"\sqrt{x}"#, #"\sqrt{x^2+1}"#, #"\frac{1}{x}"#, #"\tan x"#, "a x^2+b x",
    "x^x", #"\frac{x+1}{x-1}"#, #"\cos^2 x"#, "2^x", #"\log_2 x"#, "|x-1|", #"\sqrt[3]{x}"#, "(x+1)^3",
    #"\frac{x^3}{3}+\frac{x^2}{2}"#, "x^{-2}", #"\arctan x"#, "e^{-x^2}", #"\arcsin(x/2)"#, #"\frac{\ln x}{x}"#,
]

/// 符号求导的结果和数值差分一致
@Test func symbolicDerivativeMatchesNumeric() throws {
    for src in functions {
        let f = try ExprParser.parse(src)
        let d = try Symbolic.derivative(f)
        for x in [0.37, 0.81, 1.3, 1.77] {
            let ctx = EvalContext(variables: ["x": x, "a": 1.5, "b": -0.7])
            func fx(_ t: Double) throws -> Double { try f.evaluate(EvalContext(variables: ["x": t, "a": 1.5, "b": -0.7])) }
            let h = 1e-5
            let numeric = (try fx(x + h) - fx(x - h)) / (2 * h)
            let exact = try d.evaluate(ctx)
            #expect(abs(numeric - exact) < 1e-5 * max(1, abs(exact)), "\(src) 在 x=\(x)：\(d.latex) = \(exact)，差分 \(numeric)")
        }
    }
}

/// 导函数的 LaTeX 可以原样解析回来（“作导函数图像”就是把它当表达式用）
@Test func derivativeLatexRoundTrips() throws {
    for src in functions {
        let d = try Symbolic.derivative(try ExprParser.parse(src))
        let back = try ExprParser.parse(d.latex)
        for x in [0.43, 1.21, 1.9] {
            let ctx = EvalContext(variables: ["x": x, "a": 1.5, "b": -0.7])
            #expect(abs(try d.evaluate(ctx) - back.evaluate(ctx)) < 1e-9, "\(src) → \(d.latex)")
        }
    }
}

/// 化简后的写法像手写的
@Test func derivativeLooksHandwritten() throws {
    func D(_ s: String) throws -> String { try Symbolic.derivative(try ExprParser.parse(s)).latex }
    #expect(try D("x^3/6-x") == #"\frac{x^{2}}{2}-1"#)
    #expect(try D("3x^2+2x+1") == "6x+2")
    #expect(try D(#"\sin x"#) == #"\cos x"#)
    #expect(try D("e^{2x}") == "2e^{2x}")
    #expect(try D("x e^{x}") == "x e^{x}+e^{x}")
    #expect(try D(#"\ln x"#) == #"\frac{1}{x}"#)
    #expect(try D(#"\sqrt{x}"#) == #"\frac{1}{2\sqrt{x}}"#)
    #expect(try D("a x^2+b x") == "2a x+b")
    #expect(try D(#"\frac{x^3}{3}+\frac{x^2}{2}"#) == "x^{2}+x")
    #expect(try D(#"\tan x"#) == #"\frac{1}{\cos^{2} x}"#)
    #expect(throws: Symbolic.DerivativeError.self) { try Symbolic.derivative(try ExprParser.parse("min(x, 1)")) }
}

/// 精确值识别
@Test func exactValues() {
    #expect(ExactValue.latex(1.0 / 3) == #"\frac{1}{3}"#)
    #expect(ExactValue.latex(-1.5) == #"-\frac{3}{2}"#)
    #expect(ExactValue.latex(M_E * M_E - 1) == "e^{2}-1")
    #expect(ExactValue.latex(.pi / 4) == #"\frac{\pi}{4}"#)
    #expect(ExactValue.latex(1 - .pi / 4) == #"1-\frac{\pi}{4}"#)
    #expect(ExactValue.latex(2 * 3.0.squareRoot() / 3) == #"\frac{2\sqrt{3}}{3}"#)
    #expect(ExactValue.latex(2.0.squareRoot() / 2) == #"\frac{\sqrt{2}}{2}"#)
    #expect(ExactValue.latex(2 * log(2) - 1) == #"2\ln 2-1"#)
    #expect(ExactValue.latex(.pi * .pi / 8) == #"\frac{\pi^{2}}{8}"#)
    #expect(ExactValue.latex(60, rationalOnly: true) == "60")
    #expect(ExactValue.latex(.pi, rationalOnly: true) == nil)
    #expect(ExactValue.latex(0.7390851332151607) == nil)   // cos x = x 的解，不是“漂亮的数”
}

/// 随机小数不会被“认错”成漂亮的数
@Test func exactValueHasNoFalsePositives() {
    var seed: UInt64 = 12345
    func next() -> Double {
        seed = seed &* 6364136223846793005 &+ 1442695040888963407
        return Double(seed >> 11) / Double(1 << 53)
    }
    var hits: [String] = []
    for _ in 0..<150 {
        let v = next() * 20 - 10
        if let l = ExactValue.latex(v) { hits.append("\(v) → \(l)") }
    }
    #expect(hits.isEmpty, "\(hits)")
}

/// 角度：小数不硬认成分数；特殊的仍认得出
@Test func anglesAreNotForcedIntoFractions() throws {
    var seed: UInt64 = 777, hits: [String] = []
    for _ in 0..<4000 {
        seed = seed &* 6364136223846793005 &+ 1442695040888963407
        let v = Double(seed >> 11) / Double(1 << 53) * 180
        if let l = ExactValue.latex(v, rationalOnly: true) { hits.append("\(v) → \(l)") }
    }
    #expect(hits.isEmpty, "\(hits)")
    #expect(ExactValue.latex(124.96377749, rationalOnly: true) == nil)
    #expect(ExactValue.latex(22.5, rationalOnly: true) == #"\frac{45}{2}"#)
    #expect(ExactValue.latex(360.0 / 7, rationalOnly: true) == #"\frac{360}{7}"#)
    #expect(ExactValue.latex(617.0 / 500) == #"\frac{617}{500}"#)
    func angle(_ s: String) throws -> Bool { ExactValue.isAngle(try ExprParser.parse(s)) }
    #expect(try angle("angle(A,B,C)") && angle("180-angle(A,B,C)") && angle("angle(A,B,C)/2") && angle("angle3d(A,B,C)"))
    #expect(try !angle("len(A,B)") && !angle("sin(angle(A,B,C))") && !angle("angle(A,B,C)/angle(C,B,A)"))
    // 切点弦模板里 ∠APB 的实际值
    let s = Sketch(objects: try ConstructionScript.parse("A = (0.3, 1.7)\nB = (0, 0)\nC = (2.9, -0.4)"))
    #expect(SketchEdit.measure(s, expressions: ["angle(A,B,C)"]).contains("frac") == false)
}

/// 高精度定积分 + 精确值
@Test func definiteIntegralsAreExact() {
    func I(_ f: @escaping (Double) -> Double, _ a: Double, _ b: Double) -> String? {
        FunctionFeatures.integrals(upper: { f($0) }, lower: nil, a: a, b: b).flatMap { ExactValue.latex($0.signed) }
    }
    #expect(I({ $0 * $0 }, 0, 1) == #"\frac{1}{3}"#)
    #expect(I({ exp($0) }, 0, 2) == "e^{2}-1")
    #expect(I({ 1 / (1 + $0 * $0) }, 0, 1) == #"\frac{\pi}{4}"#)
    #expect(I({ sin($0) }, 0, .pi) == "2")
    #expect(I({ 1 / $0 }, 1, M_E) == "1")
    #expect(I({ $0 * $0 * $0 / 6 - $0 }, 0, 6.0.squareRoot()) == #"-\frac{3}{2}"#)
    #expect(I({ (max(0, 1 - $0 * $0)).squareRoot() }, -1, 1) == #"\frac{\pi}{2}"#)
    #expect(I({ abs($0) }, -1, 2) == #"\frac{5}{2}"#)
    #expect(I({ floor($0) }, 0, 3.5) == #"\frac{9}{2}"#)
}

/// 动态文本 {{…:exact}}
@Test func dynamicTextExact() {
    let ctx = EvalContext(variables: ["t": 0.5])
    #expect(DynamicText.substitute("v={{1/3:exact}}", context: ctx) == #"v=\frac{1}{3}"#)
    #expect(DynamicText.substitute("w={{sqrt(8):exact}}", context: ctx) == #"w=2\sqrt{2}"#)
    #expect(DynamicText.substitute("u={{t*1.2345678:exact}}", context: ctx) == "u=0.617")
    #expect(DynamicText.substitute("{{1/3}}", context: ctx) == "0.33")
}

/// 积分上下限按输入原样写成 LaTeX
@Test func integralLimitsStaySymbolic() throws {
    #expect(try ExprParser.parse(#"\sqrt{7}"#).latex == #"\sqrt{7}"#)
    #expect(try ExprParser.parse("e").latex == "e")
    #expect(try ExprParser.parse(#"\pi"#).latex == #"\pi"#)
    #expect(try ExprParser.parse(#"\frac{\pi}{2}"#).latex == #"\frac{\pi}{2}"#)
    #expect(try ExprParser.parse("2pi").latex == #"2\pi"#)
    #expect(try ExprParser.parse(#"\sqrt{7}"#).variableNames.isEmpty)
    #expect(try ExprParser.parse(#"\pi+e"#).variableNames.isEmpty)
    #expect(try ExprParser.parse("2u").variableNames == ["u"])
    // ∫₀^√7 x² dx = 7√7/3
    let v = FunctionFeatures.integrals(upper: { $0 * $0 }, lower: nil, a: 0, b: 7.0.squareRoot())!.signed
    #expect(ExactValue.latex(v) == #"\frac{7\sqrt{7}}{3}"#)
    // ∫₁^e ln x dx = 1，∫₀^π sin x dx = 2
    #expect(ExactValue.latex(FunctionFeatures.integrals(upper: { log($0) }, lower: nil, a: 1, b: M_E)!.signed) == "1")
}

/// 属性栏描述里把 LaTeX 换成可读文字
@Test func mathTextPlain() {
    #expect(MathText.plain(#"\sqrt{7}"#) == "√7")
    #expect(MathText.plain(#"\frac{\pi}{2}"#) == "π/2")
    #expect(MathText.plain(#"\frac{x^{2}}{2}-1"#) == "(x^2)/2-1")
    #expect(MathText.plain(#"2\pi"#) == "2π")
    #expect(MathText.plain("e") == "e")
    #expect(MathText.plain(#"\sqrt[3]{x+1}"#) == "3√(x+1)")
    #expect(MathText.plain("x^3/6-x") == "x^3/6-x")
}
