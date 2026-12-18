import Foundation

// MARK: - 精确值识别
//
// 数值结果（定积分、长度、面积……）常常是“漂亮的数”：1/3、e² − 1、π/4、2√3/3、ln 2。
// 先试分数（连分数，分母 ≤ 1000；分母越大，分数越密，要求的误差也越小），再试 a + b·c：c 取 π、e、√2、ln 2 等常数，a、b 是分母较小的分数。
// 要求误差 < 1e-10（相对），候选范围也有限制，所以随便一个小数被“认错”的概率很低；认不出来返回 nil。

public enum ExactValue {
    private struct Const {
        let value: Double
        let latex: String
        /// 越复杂的常数越不优先
        let cost: Int
    }

    private static let constants: [Const] = [
        Const(value: .pi, latex: "\\pi", cost: 1),
        Const(value: M_E, latex: "e", cost: 1),
        Const(value: 2.0.squareRoot(), latex: "\\sqrt{2}", cost: 1),
        Const(value: 3.0.squareRoot(), latex: "\\sqrt{3}", cost: 1),
        Const(value: log(2), latex: "\\ln 2", cost: 2),
        Const(value: M_E * M_E, latex: "e^{2}", cost: 2),
        Const(value: 1 / M_E, latex: "e^{-1}", cost: 2),
        Const(value: 5.0.squareRoot(), latex: "\\sqrt{5}", cost: 2),
        Const(value: 6.0.squareRoot(), latex: "\\sqrt{6}", cost: 2),
        Const(value: log(3), latex: "\\ln 3", cost: 2),
        Const(value: .pi * .pi, latex: "\\pi^{2}", cost: 3),
        Const(value: M_E * M_E * M_E, latex: "e^{3}", cost: 3),
        Const(value: 1 / (M_E * M_E), latex: "e^{-2}", cost: 3),
        Const(value: 7.0.squareRoot(), latex: "\\sqrt{7}", cost: 3),
        Const(value: log(5), latex: "\\ln 5", cost: 3),
        Const(value: M_E.squareRoot(), latex: "\\sqrt{e}", cost: 3),
        Const(value: 2.0.squareRoot() * .pi, latex: "\\sqrt{2}\\pi", cost: 3),
        Const(value: 3.0.squareRoot() * .pi, latex: "\\sqrt{3}\\pi", cost: 3),
    ]

    /// 角度只认分母不大的分数（360/7、22.5…），再复杂的不如看小数
    private static let angleMaxDen = 60

    /// 结果是角度（度）的式子：只认分数
    public static func latex(_ v: Double, of e: Expr) -> String? { latex(v, rationalOnly: isAngle(e)) }

    static func isAngle(_ e: Expr) -> Bool {
        switch e {
        case .call(let f, _): return f == "angle" || f == "angle3d" || f == "angle3" || f == "angleVec"
        case .negate(let a): return isAngle(a)
        case .binary("+", let a, let b), .binary("-", let a, let b): return isAngle(a) || isAngle(b)
        case .binary("*", let a, let b): return isAngle(a) != isAngle(b)
        case .binary("/", let a, let b): return isAngle(a) && !isAngle(b)
        default: return false
        }
    }

    /// 最佳有理逼近（连分数），分母不超过 maxDen；误差在 tol 内才返回
    static func rational(_ v: Double, maxDen: Int, tol: Double) -> (p: Int, q: Int)? {
        guard v.isFinite, abs(v) < 1e9 else { return nil }
        var h0 = 0.0, h1 = 1.0, k0 = 1.0, k1 = 0.0
        var x = v
        for _ in 0..<40 {
            let a = x.rounded(.down)
            let h2 = a * h1 + h0, k2 = a * k1 + k0
            if k2 > Double(maxDen) { break }
            h0 = h1; h1 = h2; k0 = k1; k1 = k2
            if abs(v - h1 / k1) <= tol, abs(h1) < 2e9 { return (Int(h1), Int(k1)) }
            let frac = x - a
            if frac < 1e-15 { break }
            x = 1 / frac
        }
        return abs(v - h1 / k1) <= tol && k1 > 0 && abs(h1) < 2e9 ? (Int(h1), Int(k1)) : nil
    }

    private static func gcd(_ a: Int, _ b: Int) -> Int { b == 0 ? a : gcd(b, a % b) }

    /// p/q 的 LaTeX（含符号）
    static func fraction(_ p: Int, _ q: Int) -> String {
        if q == 1 { return "\(p)" }
        return (p < 0 ? "-" : "") + "\\frac{\(abs(p))}{\(q)}"
    }

    /// (p/q)·c 的 LaTeX（含符号）：\frac{3\pi}{4}、-\frac{\sqrt{2}}{2}、2e^{2}
    static func scaled(_ p: Int, _ q: Int, _ c: String) -> String {
        let sign = p < 0 ? "-" : ""
        let ap = abs(p)
        let num = ap == 1 ? c : "\(ap)" + c
        return sign + (q == 1 ? num : "\\frac{\(num)}{\(q)}")
    }

    nonisolated(unsafe) private static var cache: [UInt64: String?] = [:]
    private static let lock = NSLock()

    /// 识别 v 的精确形式（LaTeX）。仅有理数时 rationalOnly = true（例如角度）。
    public static func latex(_ v: Double, rationalOnly: Bool = false) -> String? {
        guard v.isFinite else { return nil }
        let cacheKey = v.bitPattern ^ (rationalOnly ? 1 : 0)
        lock.lock()
        if let hit = cache[cacheKey] { lock.unlock(); return hit }
        lock.unlock()
        let r = identify(v, rationalOnly: rationalOnly)
        lock.lock()
        if cache.count > 4000 { cache.removeAll() }
        cache[cacheKey] = r
        lock.unlock()
        return r
    }

    private static func identify(_ v: Double, rationalOnly: Bool) -> String? {
        let scale = max(1, abs(v))
        let tol = 1e-10 * scale
        if abs(v) < 1e-12 { return "0" }
        // 1. 分数
        if let (p, q) = rational(v, maxDen: rationalOnly ? angleMaxDen : 1000, tol: tol),
           abs(v - Double(p) / Double(q)) <= tol * min(1, pow(60 / Double(q), 2)) { return fraction(p, q) }
        if rationalOnly { return nil }
        // 2. a + b·c
        var best: (score: Int, latex: String)?
        for c in constants {
            for qb in 1...12 {
                for pb in -24...24 where pb != 0 && gcd(abs(pb), qb) == 1 {
                    let b = Double(pb) / Double(qb)
                    let rest = v - b * c.value
                    let t = 1e-10 * max(scale, abs(b * c.value))
                    var pa = 0, qa = 1
                    if abs(rest) > t {
                        guard let (p, q) = rational(rest, maxDen: 24, tol: t), abs(p) <= 200 else { continue }
                        pa = p; qa = q
                    }
                    let score = c.cost * 3 + abs(pb) + qb + (pa == 0 ? 0 : 2 + abs(pa) + qa)
                    if best == nil || score < best!.score {
                        let term = scaled(pb, qb, c.latex)
                        let latex: String
                        if pa == 0 {
                            latex = term
                        } else if pb > 0 {
                            latex = term + (pa > 0 ? "+" : "-") + fraction(abs(pa), qa)
                        } else {
                            // 1-\frac{\pi}{4}
                            latex = fraction(pa, qa) + term
                        }
                        best = (score, latex)
                    }
                }
            }
        }
        return best?.latex ?? root(v)
    }

    /// 面积里常见的 bπ + d√k + a（如透镜形 2π/3 − √3/2）：b、d、a 是分母不大的分数。
    /// 候选比 latex(_:) 多，只用于已知算得很准的值（填充工具的精确面积）；先试 latex(_:)
    public static func latexPiRoot(_ v: Double) -> String? {
        if let one = latex(v) { return one }
        guard v.isFinite, abs(v) < 1e6 else { return nil }
        let key = v.bitPattern ^ 2
        lock.lock()
        if let hit = cache[key] { lock.unlock(); return hit }
        lock.unlock()
        let r = identifyPiRoot(v)
        lock.lock()
        cache[key] = r
        lock.unlock()
        return r
    }

    private static func identifyPiRoot(_ v: Double) -> String? {
        let tol = 1e-10 * max(1, abs(v))
        let roots: [(Int, Double)] = [2, 3, 5, 6, 7].map { ($0, Double($0).squareRoot()) }
        for den in [1, 2, 3, 4, 6, 8, 12, 24] {
            let w = v * Double(den), t = tol * Double(den)
            for mb in 1...(8 * den) {
                for b in [mb, -mb] {
                    let r = w - Double(b) * .pi
                    for (k, s) in roots {
                        for me in 1...(4 * den) {
                            for e in [me, -me] {
                                let x = r - Double(e) * s
                                let a = x.rounded()
                                guard abs(x - a) <= t, abs(a) <= Double(200 * den) else { continue }
                                let terms = [scaled(b / gcd(abs(b), den), den / gcd(abs(b), den), "\\pi"),
                                             scaled(e / gcd(abs(e), den), den / gcd(abs(e), den), "\\sqrt{\(k)}")]
                                    + (a == 0 ? [] : [fraction(Int(a) / gcd(abs(Int(a)), den), den / gcd(abs(Int(a)), den))])
                                return terms.dropFirst().reduce(terms[0]) { $0 + ($1.hasPrefix("-") ? "" : "+") + $1 }
                            }
                        }
                    }
                }
            }
        }
        return nil
    }

    /// 一般的平方根 a√b/c：长度、距离里常见（√10、√13/2……）
    private static func root(_ v: Double) -> String? {
        for c in 1...60 {
            let n = v * v * Double(c * c)
            guard n <= 20000 else { return nil }
            let k = n.rounded()
            guard k >= 2, abs(n - k) <= 1e-11 * k else { continue }
            var a = 1, b = Int(k), d = 2
            while d * d <= b { if b % (d * d) == 0 { a *= d; b /= d * d } else { d += 1 } }
            guard b > 1 else { return nil }
            let g = gcd(a, c)
            return scaled((v < 0 ? -1 : 1) * a / g, c / g, "\\sqrt{\(b)}")
        }
        return nil
    }
}
