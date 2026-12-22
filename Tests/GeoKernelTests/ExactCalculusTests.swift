import Testing
import Foundation
@testable import GeoKernel

/// 自己推导的精确值：零点、极值点、定积分
struct ExactCalculusTests {
    static func num(_ s: String, _ x: Double = 0) -> Double { (try? ExprParser.parse(s).evaluate(EvalContext(variables: ["x": x]))) ?? .nan }
    /// 数值积分（双指数变换，端点没有定义也行）
    static func quad(_ s: String, _ a: String, _ b: String) -> Double {
        guard let f = try? ExprParser.parse(s) else { return .nan }
        let p = num(a), q = num(b), n = 12
        return (0..<n).reduce(0) { sum, i in
            let l = p + (q - p) * Double(i) / Double(n), c = (q - p) / Double(2 * n)
            return sum + (-140...140).reduce(0.0) { s, k in
                let t = Double(k) / 32, u = Double.pi / 2 * sinh(t), w = Double.pi / 2 * cosh(t) / pow(cosh(u), 2)
                let v = (try? f.evaluate(EvalContext(variables: ["x": l + c + c * tanh(u)]))) ?? .nan
                return v.isFinite && w > 1e-300 ? s + w * v : s
            } * c / 32
        }
    }

    @Test(arguments: [
        ("x^2+x-3", 1.3027756377, #"\frac{\sqrt{13}-1}{2}"#), ("x^3-2", 1.2599210499, #"\sqrt[3]{2}"#), ("x^4-4x^2+2", 1.8477590650, #"\sqrt{2+\sqrt{2}}"#),
        ("e^x-10", 2.3025850930, #"\ln 10"#), ("2^x-3", 1.5849625007, #"\frac{\ln 3}{\ln 2}"#), ("sin(x)-1/3", 0.3398369095, #"\arcsin\frac{1}{3}"#),
        ("e^(2x)-3e^x+1", 0.9624236501, #"\ln\left(\frac{3+\sqrt{5}}{2}\right)"#), ("ln(x)+ln(x+1)-1", 1.2228701945, #"\frac{\sqrt{1+4e}-1}{2}"#),
        ("sqrt(x)+sqrt(x+1)-3", 1.7777777778, #"\frac{16}{9}"#), ("x^3-3x+1", 0.3472963553, #"2\sin\frac{\pi}{18}"#), ("2sin(x)-cos(x)", 0.4636476090, #"\arctan\frac{1}{2}"#),
        ("sin(x)^2+cos(x)", 2.2370357593, #"\arccos\left(\frac{1-\sqrt{5}}{2}\right)"#), ("3^x-2*5^x", -1.3569154489, #"-\frac{\ln 2}{\ln\frac{5}{3}}"#),
        ("abs(x^2-2)-1", 1.7320508076, #"\sqrt{3}"#), ("x^4-10x^2+1", 0.3178372452, #"\sqrt{3}-\sqrt{2}"#), ("atan(x)+atan(2x)-pi/4", 0.2807764064, #"\frac{\sqrt{17}-3}{4}"#),
        ("cos(3x)-1/2", 1.7453292520, #"\frac{5\pi}{9}"#),
    ] as [(String, Double, String)])
    func zeros(_ f: String, _ x: Double, _ want: String) {
        let r = ExactCalculus.functionPoint(expr: f, variables: [:], extremum: false, near: x)
        #expect(r?.x == want)
        #expect(r?.y == "0")
    }

    @Test(arguments: [
        ("x^3-x", 0.5773502692, #"\frac{\sqrt{3}}{3}"#, #"-\frac{2\sqrt{3}}{9}"#), ("x*e^x", -1, "-1", #"-\frac{1}{e}"#), ("ln(x)/x", M_E, "e", #"\frac{1}{e}"#),
        ("e^x-10x", 2.3025850930, #"\ln 10"#, #"10-10\ln 10"#), ("sin(x)+cos(x)", 0.7853981634, #"\frac{\pi}{4}"#, #"\sqrt{2}"#), ("x^x", 0.3678794412, #"\frac{1}{e}"#, #"e^{-\frac{1}{e}}"#),
        ("x+2cos(x)", 0.5235987756, #"\frac{\pi}{6}"#, #"\sqrt{3}+\frac{\pi}{6}"#), ("x/(x^2+2)", 1.4142135624, #"\sqrt{2}"#, #"\frac{\sqrt{2}}{4}"#),
        ("sin(2x)-sin(x)", 0.5678293729, #"\arccos\left(\frac{1+\sqrt{33}}{8}\right)"#, #"\frac{\sqrt{6}\sqrt{69-11\sqrt{33}}}{16}"#),
    ] as [(String, Double, String, String)])
    func extrema(_ f: String, _ x: Double, _ wx: String, _ wy: String) {
        let r = ExactCalculus.functionPoint(expr: f, variables: [:], extremum: true, near: x)
        #expect(r?.x == wx)
        #expect(r?.y == wy)
    }

    @Test(arguments: [
        ("x^2", "0", "1", #"\frac{1}{3}"#), ("1/x", "1", "10", #"\ln 10"#), ("sqrt(4-x^2)", "0", "1", #"\frac{\sqrt{3}}{2}+\frac{\pi}{3}"#), ("ln(x)", "0", "1", "-1"),
        ("sin(x)", "0", "1", #"1-\cos 1"#), ("x*e^(x^2)", "0", "1", #"\frac{e-1}{2}"#), ("1/(x^2+x+1)", "0", "1", #"\frac{\sqrt{3}\pi}{9}"#), ("x/(x^2+3x+2)", "0", "1", #"\ln\frac{9}{8}"#),
        ("cos(x)^4", "0", "pi/4", #"\frac{1}{4}+\frac{3\pi}{32}"#), ("e^x*sin(x)", "0", "pi", #"\frac{1+e^{\pi}}{2}"#), ("e^x*x*sin(x)", "0", "pi/2", #"\frac{\pi e^{\frac{\pi}{2}}}{4}-\frac{1}{2}"#),
        ("1/(2+cos(x))", "0", "pi", #"\frac{\sqrt{3}\pi}{3}"#), ("1/(5+4cos(x))", "0", "2pi", #"\frac{2\pi}{3}"#), ("abs(x^2-1)", "0", "2", "2"), ("abs(sin(x))", "0", "2pi", "4"),
        ("sqrt(x^2+1)", "0", "1", #"\frac{\sqrt{2}+\ln\left(1+\sqrt{2}\right)}{2}"#), ("1/(1+sqrt(x))", "0", "4", #"4-2\ln 3"#), ("2^x", "0", "3", #"\frac{7}{\ln 2}"#),
        ("x^3*sqrt(x^2+1)", "0", "1", #"\frac{2+2\sqrt{2}}{15}"#), ("1/(1+x^2)^2", "0", "1", #"\frac{1}{4}+\frac{\pi}{8}"#), ("asin(x)", "0", "1/2", #"\frac{\sqrt{3}}{2}+\frac{\pi}{12}-1"#),
        ("ln(x+sqrt(x^2+1))", "0", "1", #"1+\ln\left(1+\sqrt{2}\right)-\sqrt{2}"#), ("1/(1+tan(x))", "0", "pi/4", #"\frac{\ln 2}{4}+\frac{\pi}{8}"#),
    ] as [(String, String, String, String)])
    func integrals(_ f: String, _ a: String, _ b: String, _ want: String) {
        let v = Self.quad(f, a, b)
        #expect(ExactCalculus.integral(upper: f, lower: nil, a: a, b: b, variables: [:], value: v) == want)
        // 上下限对调，值变号
        #expect(ExactCalculus.integral(upper: f, lower: nil, a: b, b: a, variables: [:], value: -v) != nil)
    }

    @Test func slidersAndTwoCurves() {
        #expect(ExactCalculus.functionPoint(expr: "a*x^2-2", variables: ["a": 0.5], extremum: false, near: 2)?.x == "2")
        // 滑块停在没有精确值的小数上
        #expect(ExactCalculus.functionPoint(expr: "a*x^2-2", variables: ["a": 0.123456789], extremum: false, near: 4.0249223) == nil)
        #expect(ExactCalculus.integral(upper: "x", lower: "x^2", a: "0", b: "1", variables: [:], value: 1.0 / 6) == #"\frac{1}{6}"#)
    }

    /// 对不上、没有精确值、高中用不到的特殊函数：不给
    @Test func givesUpCleanly() {
        #expect(ExactCalculus.integral(upper: "x^2", lower: nil, a: "0", b: "1", variables: [:], value: 0.5) == nil)
        for (f, x) in [("floor(x)-1", 1.0), ("x-2sin(x)", 1.895494267), ("x^4-x-1", 1.2207440846), ("e^x-3x-1", 1.9038136944), ("x^3-4x+2", 0.5391888729)] {
            #expect(ExactCalculus.functionPoint(expr: f, variables: [:], extremum: false, near: x) == nil)
        }
        for f in ["e^(-x^2)", "sin(x)/x", "e^x/x", "sqrt(1+x^3)"] {
            #expect(ExactCalculus.integral(upper: f, lower: nil, a: "1", b: "2", variables: [:], value: Self.quad(f, "1", "2")) == nil)
        }
    }

    /// 很难的式子也要马上放弃，不能卡住界面
    @Test func staysFast() {
        let t = Date()
        for f in ["(x+1)^9*sin(x)^5*e^(3x)/(x^2+1)", "1/((x^3+x+1)*(x^4+2))", "sqrt(sqrt(x+1)+sqrt(x+2))*ln(x+3)*atan(x)", "sin(x)^8*cos(x)^8*x^12", "(sin(5x)+cos(6x))/(2+sin(3x)+cos(4x))"] {
            _ = ExactCalculus.integral(upper: f, lower: nil, a: "0", b: "1", variables: [:], value: Self.quad(f, "0", "1"))
            _ = ExactCalculus.functionPoint(expr: f, variables: [:], extremum: true, near: 0.5)
        }
        #expect(Date().timeIntervalSince(t) < 5)
    }
}
