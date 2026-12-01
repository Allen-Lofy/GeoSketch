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
