import Foundation
import GeoKernel

/// 用 Giac 求精确值：函数的零点、极值点，定积分。算不出、结果不是精确值、或者 Giac 没加载时为 nil。
/// 数值仍由我们自己算；Giac 只负责给出 √3/3、(1+√5)/2 这类写法，并且要和数值对得上才用
@MainActor
enum CASExact {
    private static var cache: [String: String?] = [:]

    private static func eval(_ cmd: String) -> String? {
        if let hit = cache[cmd] { return hit }
        if cache.count > 2000 { cache.removeAll() }
        let r = GiacCAS.shared.eval(cmd)
        if GiacCAS.shared.ready { cache[cmd] = r }
        return r
    }

    /// Giac 的 LaTeX 输出；带小数（近似值）、没算出来的都不要
    private static func latex(_ cmd: String) -> String? {
        guard var s = eval("latex(\(cmd))") else { return nil }
        while let c = s.first, c == "\"" || c == " " { s.removeFirst() }
        while let c = s.last, c == "\"" || c == " " { s.removeLast() }
        let bad = ["undef", "?", "integrate", "solve", "rootof", "\\{", "list", "\\infty", "error", "Error"]
        guard !s.isEmpty, !s.contains("."), !bad.contains(where: { s.contains($0) }), !hasImaginaryUnit(s) else { return nil }
        return dropCdot(s)
    }

    /// 单独的 i（虚数单位），不是 \sin、\pi 这类命令里的字母
    private static func hasImaginaryUnit(_ s: String) -> Bool {
        let c = Array(s)
        for k in c.indices where c[k] == "i" {
            let before = k > 0 ? c[k - 1] : " ", after = k + 1 < c.count ? c[k + 1] : " "
            if !(before.isLetter || before == "\\"), !after.isLetter { return true }
        }
        return false
    }

    /// \frac{1}{3} \cdot \sqrt{3} → \frac{1}{3}\sqrt{3}；数字和数字之间的乘号保留
    private static func dropCdot(_ s: String) -> String {
        let mark = " \\cdot "
        var out = "", rest = Substring(s)
        while let r = rest.range(of: mark) {
            out += rest[..<r.lowerBound]
            let next = rest[r.upperBound...].first
            if let n = next, n == "\\" || n.isLetter || n == "(" { } else { out += mark }
            rest = rest[r.upperBound...]
        }
        return out + rest
    }

    private static func number(_ cmd: String) -> Double? {
        guard let s = eval("evalf(\(cmd))") else { return nil }
        let tail = s.split(separator: "=").last.map(String.init) ?? s
        return Double(tail.trimmingCharacters(in: .whitespaces))
    }

    private static func giac(_ src: String, _ vars: [String: Double]) -> String? {
        (try? ExprParser.parse(src)).flatMap { GiacSyntax.string($0, variables: vars) }
    }

    /// 函数 y = f(x) 的零点 / 极值点：Giac 解出全部，取离数值最近的那个
    static func functionPoint(expr: String, variables: [String: Double], kind: FunctionPointKind, near x0: Double) -> (x: String, y: String)? {
        guard x0.isFinite, let f = giac(expr, variables) else { return nil }
        let eq = kind == .zero ? "\(f)=0" : "diff(\(f),x)=0"
        let root = "sort(solve(\(eq),x),(a,b)->abs(evalf(a)-(\(x0)))<abs(evalf(b)-(\(x0))))[0]"
        guard let v = number(root), abs(v - x0) <= 1e-6 * max(1, abs(x0)),
              let lx = latex("simplify(\(root))"), let ly = latex("simplify(subst(\(f),x=\(root)))") else { return nil }
        return (lx, ly)
    }

    /// ∫ₐᵇ (upper − lower) dx
    static func integral(upper: String, lower: String?, a: String, b: String, variables: [String: Double], value: Double) -> String? {
        guard let u = giac(upper, variables), let lo = giac(a, variables), let hi = giac(b, variables) else { return nil }
        var integrand = u
        if let lower { guard let l = giac(lower, variables) else { return nil }; integrand = "(\(u))-(\(l))" }
        let cmd = "simplify(integrate(\(integrand),x,\(lo),\(hi)))"
        guard let v = number(cmd), abs(v - value) <= 1e-6 * max(1, abs(value)) else { return nil }
        return latex(cmd)
    }
}
