import Foundation

/// 精确值：函数的零点、极值点和定积分，自己推导，不靠外部的计算机代数系统。
/// 算法在 ExactForm（精确代数）、ExactSolve（解方程）、ExactIntegral（求原函数）。
/// 推出来的结果都要和画板算的数值对得上才给出；推不出来、太长时返回 nil，界面照旧显示小数
public enum ExactCalculus {
    /// 一次计算的步数上限（约 0.1 秒）
    private static let budget = 60_000

    private static func parse(_ s: String, _ variables: [String: Double]) -> Expr? {
        (try? ExprParser.parse(s))?.bindingMeasures(variables).splittingNames { $0 == "x" || variables[$0] != nil }
    }

    /// y = f(x) 在 x0 附近的零点或极值点。x 有精确值而 y 太复杂时，y 为 nil
    public static func functionPoint(expr: String, variables: [String: Double], extremum: Bool, near x0: Double) -> (x: String, y: String?)? {
        guard x0.isFinite, let e = parse(expr, variables) else { return nil }
        return Work.run(budget) {
            let f = try Form.from(e, variables)
            let g = extremum ? try f.derivative() : f
            // 画板给的 x0 有误差，先用牛顿法校准
            var x = x0
            if let d = try? g.derivative() {
                for _ in 0..<4 {
                    let s = g.value(x) / d.value(x)
                    guard s.isFinite, abs(x - s - x0) <= 1e-6 * max(1, abs(x0)) else { break }
                    x -= s
                }
            }
            let r = try ExactSolve.root(g, near: x)
            guard abs(r.value() - x0) <= 1e-6 * max(1, abs(x0)) else { throw ExactFail() }
            let x1 = try r.latex(), v = f.value(r.value())
            guard let y = try? f.substituting(r), abs(y.value() - v) <= 1e-8 * max(1, abs(v)) else { return (x1, nil) }
            return (x1, try? (y.vanishes ? .zero : y).latex())
        }
    }

    /// ∫ₐᵇ (upper − lower) dx；value 是数值积分的结果
    public static func integral(upper: String, lower: String?, a: String, b: String, variables: [String: Double], value: Double) -> String? {
        guard value.isFinite, let u = parse(upper, variables), let ea = parse(a, variables), let eb = parse(b, variables) else { return nil }
        let l: Expr?
        if let lower { guard let e = parse(lower, variables) else { return nil }; l = e } else { l = nil }
        return Work.run(budget) {
            var f = try Form.from(u, variables)
            if let l { f = try f - Form.from(l, variables) }
            let r = try ExactIntegral.definite(f, Form.from(ea, variables), Form.from(eb, variables), value: value)
            guard abs(r.value() - value) <= 1e-6 * max(1, abs(value)) else { throw ExactFail() }
            return try (r.vanishes ? .zero : r).latex()
        }
    }
}

// MARK: - 写成 LaTeX

extension Form {
    /// 只用于不含 x 的式子。太长的不如看小数，抛错
    func latex() throws -> String {
        let s = try tidy().text()
        guard s.count <= 76, !hasX else { throw ExactFail() }
        return s
    }

    /// 每项都带同一个双重根号：(3√2 + √66)·√(15+√33) 合成一个根号
    private func tidy() throws -> Form {
        guard t.count > 1, let r = t[0].m.f.first(where: { if case .sum = $0.a.kind { return $0.e == .half }; return false }),
              t.allSatisfy({ t in t.m.f.allSatisfy { $0 == r || { if case .prime = $0.a.kind { return $0.e == .half }; return false }($0) } && t.m.f.contains(r) }),
              let s = try? (self * self).pow(.half), s.t.count < t.count else { return self }
        return value() < 0 ? -s : s
    }

    private func text() throws -> String {
        if isZero { return "0" }
        var parts: [(c: Rat, num: String, den: String, rank: Int)] = []
        for (c, m, logs) in try grouped() {
            var (num, den) = try Form.mono(m)
            if let logs { num += (num.isEmpty ? "" : " ") + logs }
            let rank = num.isEmpty && den.isEmpty ? 0 : num.hasPrefix("\\sqrt") && den.isEmpty ? 1 : 2
            parts.append((c, num, den, rank))
        }
        // 正的在前；同号的按 有理数、根式、其他
        parts.sort { ($0.c.n < 0 ? 1 : 0, $0.rank, $0.num) < ($1.c.n < 0 ? 1 : 0, $1.rank, $1.num) }
        /// 系数和分子写在一起：2\sqrt{3}、\pi、5
        func top(_ n: Int, _ num: String) -> String { num.isEmpty ? "\(n)" : n == 1 ? num : "\(n)" + num }
        func fraction(_ c: Rat, _ num: String, _ den: String) -> String {
            if c.d == 1, den.isEmpty { return top(abs(c.n), num) }
            return "\\frac{\(top(abs(c.n), num))}{\(c.d == 1 ? den : top(c.d, den))}"
        }
        func join(_ ps: [(Bool, String)]) -> String { ps.enumerated().reduce("") { $0 + ($1.element.0 ? "-" : $1.offset > 0 ? "+" : "") + $1.element.1 } }
        // 分母都一样：(1+√5)/2
        if parts.count > 1, parts[0].c.d > 1, parts.allSatisfy({ $0.c.d == parts[0].c.d && $0.den == parts[0].den }) {
            return "\\frac{" + join(parts.map { ($0.c.n < 0, top(abs($0.c.n), $0.num)) }) + "}{" + top(parts[0].c.d, parts[0].den) + "}"
        }
        return join(parts.map { ($0.c.n < 0, fraction($0.c, $0.num, $0.den)) })
    }

    /// 把 ln 2 + ln 5 合成 ln 10，π/2 − arcsin t 合成 arccos t
    private func grouped() throws -> [(Rat, Mono, String?)] {
        var rest = t
        var out: [(Rat, Mono, String?)] = []
        // arccos
        for k in rest.indices.reversed() {
            let t = rest[k]
            guard let g = t.m.f.first(where: { if case .fn("asin", _) = $0.a.kind { return $0.e == .one }; return false }), case .fn(_, let u) = g.a.kind else { continue }
            let half = try Form(Term(c: try t.c * .half, m: t.m.without(g.a))) * .pi
            guard half.t.count == 1, let j = rest.firstIndex(where: { $0.m == half.t[0].m && $0.c.abs_ == half.t[0].c.abs_ }) else { continue }
            let same = rest[j].c == half.t[0].c   // π/2 + arcsin u = arccos(−u)
            out.append((rest[j].c.n < 0 ? -t.c.abs_ : t.c.abs_, t.m.without(g.a), "\\arccos" + (try Form.argument(same ? -u : u))))
            for i in [k, j].sorted(by: >) { rest.remove(at: i) }
            return try out + Form.collect(rest).grouped()
        }
        // 整数的对数
        var logs: [(Mono, [(Int, Rat)])] = []
        for t in rest {
            let ls = t.m.f.filter { if case .ln(let u) = $0.a.kind { return $0.e == .one && u.rational != nil }; return false }
            guard ls.count == 1, case .ln(let u) = ls[0].a.kind, let p = u.rational?.n else { out.append((t.c, t.m, nil)); continue }
            let m = t.m.without(ls[0].a)
            if let i = logs.firstIndex(where: { $0.0 == m }) { logs[i].1.append((p, t.c)) } else { logs.append((m, [(p, t.c)])) }
        }
        for (m, ps) in logs {
            // ln(3+√5) − ln 2 = ln((3+√5)/2)
            if ps.allSatisfy({ $0.1.abs_ == ps[0].1.abs_ }), let k = out.firstIndex(where: { o in
                o.2 == nil && o.0.abs_ == ps[0].1.abs_ && o.1.f.contains { if case .ln(let u) = $0.a.kind { return $0.e == .one && u.t.count > 1 && o.1.without($0.a) == m }; return false }
            }), let g = out[k].1.f.first(where: { if case .ln(let u) = $0.a.kind { return u.t.count > 1 }; return false }), case .ln(let u) = g.a.kind {
                let s = out[k].0
                let f = try ps.reduce(Rat.one) { try $0 * Rat($1.0).power($1.1 == s ? 1 : -1) }
                out[k] = (s, m, "\\ln" + (try Form.argument(try u.scaled(f))))
                continue
            }
            // 公因数提出来：2ln 2 + 2ln 3 = 2ln 6
            let d = try ps.reduce(1) { try Rat($0 / Rat.gcd($0, $1.1.d) * $1.1.d).n }
            let g = ps.map { abs($0.1.n) * (d / $0.1.d) }.reduce(0, Rat.gcd)
            let c = try Rat(g, d)
            var num = 1.0, den = 1.0
            for (p, e) in ps { let k = try e / c; if k.n > 0 { num *= Foundation.pow(Double(p), k.value) } else { den *= Foundation.pow(Double(p), -k.value) } }
            if num <= 2000, den <= 2000 {
                let flip = num < den
                let (a, b) = flip ? (den, num) : (num, den)
                out.append((flip ? -c : c, m, b == 1 ? "\\ln \(Int(a))" : "\\ln\\frac{\(Int(a))}{\(Int(b))}"))
            } else { for (p, e) in ps { out.append((e, m, "\\ln \(p)")) } }
        }
        return out
    }

    /// 函数的参数：单个数直接写，别的加括号
    private static func argument(_ u: Form) throws -> String {
        let s = try u.text()
        if u.t.count == 1, u.t[0].c.n > 0, !s.contains("sin"), !s.contains("cos") { return s.hasPrefix("\\") ? s : " " + s }
        return "\\left(" + s + "\\right)"
    }

    private static func mono(_ m: Mono) throws -> (String, String) {
        func side(_ fs: [(Atom, Rat)]) throws -> String {
            // 根号里的数合在一起：√2·√3 → √6
            var roots: [Int: Int] = [:], s = "", tail = ""
            for (a, e) in fs {
                let n = e.n, power = n == 1 && e.d == 1 ? "" : "^{\(n)}"
                switch a.kind {
                case .prime(let p):
                    let v = try Rat(p).power(n) * Rat(roots[e.d] ?? 1)
                    roots[e.d] = v.n
                case .pi: s += e.d == 1 ? "\\pi" + power : "\\sqrt\(e.d == 2 ? "" : "[\(e.d)]"){\\pi\(power)}"
                case .exp(let u):
                    if let r = u.rational, r.d == 2 { s += "\\sqrt{e\(r.n == 1 ? "" : "^{\(r.n)}")}" } else { s += try u == .one ? "e" : "e^{\(u.text())}" }
                case .sum(let u):
                    let b = try u.text()
                    let alone = try u.grouped().count == 1
                    s += e.d == 1 ? (power.isEmpty && alone && !b.hasPrefix("-") ? b : "\\left(\(b)\\right)\(power)") : "\\sqrt\(e.d == 2 ? "" : "[\(e.d)]"){\(n == 1 ? b : "\\left(\(b)\\right)^{\(n)}")}"
                case .ln(let u):
                    guard e.d == 1 else { throw ExactFail() }
                    tail += try "\\ln" + power + argument(u)
                case .fn(let n, let u):
                    guard e.d == 1 else { throw ExactFail() }
                    let name = n == "asin" ? "\\arcsin" : n == "atan" ? "\\arctan" : "\\" + n
                    tail += try name + power + argument(u)
                case .x: throw ExactFail()
                }
            }
            let r = roots.sorted { $0.key < $1.key }.map { "\\sqrt\($0.key == 2 ? "" : "[\($0.key)]"){\($0.value)}" }.joined()
            // \\pi 后面紧跟字母时要隔开
            return r + s.replacingOccurrences(of: "\\pie", with: "\\pi e") + tail
        }
        var num: [(Atom, Rat)] = [], den: [(Atom, Rat)] = []
        for f in m.f {
            // e^(−2) 写在分母里
            if case .exp(let u) = f.a.kind, let r = u.rational, r.n < 0 { den.append((Atom(.exp(Form(-r))), .one)) }
            else if f.e.n < 0 { den.append((f.a, -f.e)) } else { num.append((f.a, f.e)) }
        }
        // sin/cos → tan
        var tans = ""
        for (n, d, up) in [(num, den, true), (den, num, false)] {
            for (a, e) in n {
                guard case .fn("sin", let u) = a.kind, e.isInt, let k = d.firstIndex(where: { $0.1 == e && $0.0 == Atom(.fn("cos", u)) }), tans.isEmpty else { continue }
                let c = d[k].0
                num.removeAll { $0.0 == a || $0.0 == c }; den.removeAll { $0.0 == a || $0.0 == c }
                tans = try (up ? "\\tan" : "\\cot") + (e.n == 1 ? "" : "^{\(e.n)}") + argument(u)
            }
        }
        return (try side(num) + tans, try side(den))
    }
}
