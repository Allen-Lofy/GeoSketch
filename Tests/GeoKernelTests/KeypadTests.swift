import Testing
import Foundation
@testable import GeoKernel

/// 网页版公式小键盘（web/site/keypad.js）曲线页里的键：MathLive 交回来的写法都要能算
struct KeypadTests {
    private static func cases() -> [(String, Double)] {
        var c: [(String, Double)] = []
        c.append((#"\left|-2\right|"#, 2.0))
        c.append(("2^2", 4))
        c.append(("2^{x}", pow(2, 0.5)))
        c.append((#"\sqrt{4}"#, 2))
        c.append((#"\sqrt[3]{8}"#, 2))
        c.append((#"\frac22"#, 1))
        c.append((#"2\times3"#, 6))
        c.append((#"\sin\left(2\right)"#, sin(2)))
        c.append((#"\cos\left(2\right)"#, cos(2)))
        c.append((#"\tan\left(2\right)"#, tan(2)))
        c.append(("e^{2}", exp(2)))
        c.append(("e^2", exp(2)))
        c.append((#"\ln\left(2\right)"#, log(2)))
        c.append((#"\lg\left(2\right)"#, log10(2)))
        c.append((#"\log_{2}\left(8\right)"#, 3))
        c.append((#"\log_28"#, 3))
        c.append((#"\lfloor2.5\rfloor"#, 2))
        c.append((#"\lceil2.5\rceil"#, 3))
        c.append((#"\arcsin\left(x\right)"#, asin(0.5)))
        c.append((#"\arccos\left(x\right)"#, acos(0.5)))
        c.append((#"\arctan\left(2\right)"#, atan(2)))
        c.append((#"\cot\left(2\right)"#, 1 / tan(2)))
        c.append((#"\sec\left(2\right)"#, 1 / cos(2)))
        c.append((#"\csc\left(2\right)"#, 1 / sin(2)))
        c.append((#"\sin^2\left(2\right)"#, pow(sin(2), 2)))
        c.append((#"\cos^{2}\left(2\right)"#, pow(cos(2), 2)))
        c.append((#"\sinh\left(2\right)"#, sinh(2)))
        c.append((#"\cosh\left(2\right)"#, cosh(2)))
        c.append((#"\tanh\left(2\right)"#, tanh(2)))
        c.append((#"\int_{1}^{3}t\,\mathrm{d}t"#, 4))
        c.append((#"\int_1^3t\,\mathrm{d}t"#, 4))
        c.append(("2^3", 8))
        c.append(("2^{-1}", 0.5))
        c.append((#"7\bmod3"#, 1))
        c.append((#"\{2.5\}"#, 0.5))
        c.append((#"\lbrace2.5\rbrace"#, 0.5))
        c.append((#"\operatorname{\mathrm{sgn}}\left(-2\right)"#, -1))
        c.append((#"\operatorname{sgn}\left(-2\right)"#, -1))
        c.append((#"\max\left(2,x\right)"#, 2))
        c.append((#"\min\left(2,x\right)"#, 0.5))
        c.append((#"\alpha+\beta+\gamma+\delta+\lambda+\mu+\varphi+\omega+\rho+\sigma+\tau"#, 11))
        c.append((#"\pi"#, Double.pi))
        c.append(("e", M_E))
        // 省了花括号的紧凑写法
        c.append((#"\frac123"#, 1.5))
        c.append((#"\frac{3}2x"#, 0.75))
        c.append((#"\frac\pi2"#, Double.pi / 2))
        c.append((#"\frac{1}{\sqrt25}"#, 1 / (2.0.squareRoot() * 5)))
        c.append(("3^23", 27))
        c.append(("3^{2^23}", pow(3, 12)))
        c.append((#"\sqrt[3]85"#, 10))
        return c
    }

    @Test(arguments: cases())
    func curveKeysAreUnderstood(_ key: String, _ expected: Double) throws {
        var vars: [String: Double] = ["x": 0.5]
        for g in ["alpha", "beta", "gamma", "delta", "lambda", "mu", "varphi", "omega", "rho", "sigma", "tau"] { vars[g] = 1 }
        let text = MathFieldLatex.fromField(key, expression: true)
        let expr = try ExprParser.parse(text)
        vars["x"] = 0.5
        let value = try expr.evaluate(EvalContext(variables: vars))
        #expect(abs(value - expected) < 1e-6, "\(key) → \(text)")
    }
}
