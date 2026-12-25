import Foundation

// MARK: - 符号求导与化简
//
// 求导：在表达式树上按规则（和差、积商、链式法则、常见函数表）求导，滑块变量和 π、e 当作常数。
// 化简：有理数用精确分数运算；加法合并同类项，乘法合并同底的幂；常见特殊值（sin 0、ln 1、ln e…）直接算出；
// 结果按次数从高到低排列。目标是“讲义里看起来顺眼”，不追求完美的代数化简。

public enum Symbolic {
    // MARK: 有理数

    /// 精确分数（分母为正，已约分）
    struct Q: Equatable, Hashable {
        var p: Int
        var q: Int

        init?(_ p: Int, _ q: Int) {
            guard q != 0 else { return nil }
            let g = Q.gcd(abs(p), abs(q))
            let s = q < 0 ? -1 : 1
            self.p = s * p / max(g, 1)
            self.q = s * q / max(g, 1)
        }
        static func gcd(_ a: Int, _ b: Int) -> Int { b == 0 ? a : gcd(b, a % b) }
        static let zero = Q(0, 1)!, one = Q(1, 1)!

        var value: Double { Double(p) / Double(q) }
        var isZero: Bool { p == 0 }
        var isOne: Bool { p == 1 && q == 1 }
        var isInteger: Bool { q == 1 }

        static func + (a: Q, b: Q) -> Q? {
            let (x, o1) = a.p.multipliedReportingOverflow(by: b.q)
            let (y, o2) = b.p.multipliedReportingOverflow(by: a.q)
            let (d, o3) = a.q.multipliedReportingOverflow(by: b.q)
            let (n, o4) = x.addingReportingOverflow(y)
            return o1 || o2 || o3 || o4 ? nil : Q(n, d)
        }
        static func * (a: Q, b: Q) -> Q? {
            let (n, o1) = a.p.multipliedReportingOverflow(by: b.p)
            let (d, o2) = a.q.multipliedReportingOverflow(by: b.q)
            return o1 || o2 ? nil : Q(n, d)
        }
        static prefix func - (a: Q) -> Q { Q(-a.p, a.q)! }
        var inverse: Q? { Q(q, p) }
        /// 整数次幂
        func power(_ n: Int) -> Q? {
            var r = Q.one
            for _ in 0..<abs(n) { guard let m = r * self else { return nil }; r = m }
            return n < 0 ? r.inverse : r
        }
    }

    /// 表达式是不是一个精确的有理数常量
    static func rational(_ e: Expr) -> Q? {
        switch e {
        case .number(let v):
            // 整数，或位数不多的有限小数（0.5、1.25）
            for d in [1, 10, 100, 1000, 10000, 100000, 1000000] {
                let n = v * Double(d)
                if abs(n - n.rounded()) < 1e-9, abs(n) < min(1e15, Double(Int.max / 2)) { return Q(Int(n.rounded()), d) }
            }
            return nil
        case .negate(let a):
            return rational(a).map { -$0 }
        case .binary(let op, let l, let r):
            guard let a = rational(l), let b = rational(r) else { return nil }
            switch op {
            case "+": return a + b
            case "-": return a + (-b)
            case "*": return a * b
            case "/": return b.isZero ? nil : b.inverse.flatMap { a * $0 }
            case "^": return b.isInteger && abs(b.p) <= 64 ? a.power(b.p) : nil
            default: return nil
            }
        default:
            return nil
        }
    }

    static func expr(_ q: Q) -> Expr {
        if q.isInteger { return q.p < 0 ? .negate(.number(Double(-q.p))) : .number(Double(q.p)) }
        let f = Expr.binary("/", .number(Double(abs(q.p))), .number(Double(q.q)))
        return q.p < 0 ? .negate(f) : f
    }

    // MARK: 求导

    public struct DerivativeError: LocalizedError, CustomStringConvertible {
        public let description: String
        public init(description: String) { self.description = description }
    }

    /// 对变量 v 求导（结果已化简）
    /// known：滑块的名字。没列出来的、含有自变量的连写（ax）当作乘积
    public static func derivative(_ e: Expr, _ v: String = "x", known: Set<String> = []) throws -> Expr {
        let e = e.splittingNames({ $0 == v || known.contains($0) || !$0.contains(v) }) { _ in true }
        return simplify(try d(e, v))
    }

    /// 表达式里是否出现变量 v
    static func depends(_ e: Expr, _ v: String) -> Bool {
        switch e {
        case .integral: return e.variableNames.contains(v)
        case .number: return false
        case .variable(let n): return n == v
        case .negate(let a): return depends(a, v)
        case .binary(_, let l, let r): return depends(l, v) || depends(r, v)
        case .call(let f, let args):
            return (!ExprParser.isBuiltinFunction(f) && f == v) || args.contains { depends($0, v) }
        }
    }

    private static func n(_ v: Double) -> Expr { .number(v) }
    private static func mul(_ a: Expr, _ b: Expr) -> Expr { .binary("*", a, b) }
    private static func div(_ a: Expr, _ b: Expr) -> Expr { .binary("/", a, b) }
    private static func add(_ a: Expr, _ b: Expr) -> Expr { .binary("+", a, b) }
    private static func sub(_ a: Expr, _ b: Expr) -> Expr { .binary("-", a, b) }
    private static func pow(_ a: Expr, _ b: Expr) -> Expr { .binary("^", a, b) }
    private static func call(_ f: String, _ a: Expr...) -> Expr { .call(f, a) }

    private static func d(_ e: Expr, _ v: String) throws -> Expr {
        if !depends(e, v) { return n(0) }
        switch e {
        case .integral: throw DerivativeError(description: "暂不支持对定积分求符号导数")
        case .number: return n(0)
        case .variable(let name): return n(name == v ? 1 : 0)
        case .negate(let a): return .negate(try d(a, v))
        case .binary(let op, let l, let r):
            let dl = try d(l, v), dr = try d(r, v)
            switch op {
            case "+": return add(dl, dr)
            case "-": return sub(dl, dr)
            case "*": return add(mul(dl, r), mul(l, dr))
            case "/":
                if !depends(r, v) { return div(dl, r) }
                return div(sub(mul(dl, r), mul(l, dr)), pow(r, n(2)))
            case "%":
                // a mod b = a − b·⌊a/b⌋（几乎处处）
                return sub(dl, mul(dr, call("floor", div(l, r))))
            case "^":
                if case .call(let f, let args) = l, args.count == 1, !ExprParser.isBuiltinFunction(f) {
                    return try d(mul(.variable(f), pow(args[0], r)), v)
                }
                if !depends(r, v) {
                    // (u^n)' = n·u^(n−1)·u'
                    return mul(mul(r, pow(l, sub(r, n(1)))), dl)
                }
                if !depends(l, v) {
                    // (a^g)' = a^g·ln a·g'；底数是 e 时 ln e = 1
                    if case .variable("e") = l { return mul(e, dr) }
                    return mul(mul(e, call("ln", l)), dr)
                }
                // 一般情形：(f^g)' = f^g·(g'·ln f + g·f'/f)
                return mul(e, add(mul(dr, call("ln", l)), div(mul(r, dl), l)))
            default:
                throw DerivativeError(description: "无法求导：运算“\(op)”")
            }
        case .call(let f, let args):
            guard let u = args.first else { throw DerivativeError(description: "无法求导：\(f)()") }
            let du = try d(u, v)
            func one() throws {
                if args.count != 1 { throw DerivativeError(description: "无法求导：\(f) 的参数个数") }
            }
            switch f {
            case "sin": try one(); return mul(call("cos", u), du)
            case "cos": try one(); return .negate(mul(call("sin", u), du))
            case "tan": try one(); return div(du, pow(call("cos", u), n(2)))
            case "cot": try one(); return .negate(div(du, pow(call("sin", u), n(2))))
            case "sec": try one(); return mul(mul(call("sec", u), call("tan", u)), du)
            case "csc": try one(); return .negate(mul(mul(call("csc", u), call("cot", u)), du))
            case "asin", "arcsin": try one(); return div(du, call("sqrt", sub(n(1), pow(u, n(2)))))
            case "acos", "arccos": try one(); return .negate(div(du, call("sqrt", sub(n(1), pow(u, n(2))))))
            case "atan", "arctan": try one(); return div(du, add(n(1), pow(u, n(2))))
            case "sinh": try one(); return mul(call("cosh", u), du)
            case "cosh": try one(); return mul(call("sinh", u), du)
            case "tanh": try one(); return div(du, pow(call("cosh", u), n(2)))
            case "sqrt": try one(); return div(du, mul(n(2), call("sqrt", u)))
            case "cbrt": try one(); return div(du, mul(n(3), pow(call("cbrt", u), n(2))))
            case "abs": try one(); return mul(call("sign", u), du)
            case "ln": try one(); return div(du, u)
            case "lg": try one(); return div(du, mul(u, call("ln", n(10))))
            case "log":
                if args.count == 1 { return div(du, mul(u, call("ln", n(10)))) }
                // log_b x = ln x / ln b
                return try d(div(call("ln", args[1]), call("ln", args[0])), v)
            case "exp": try one(); return mul(e, du)
            case "root":
                guard args.count == 2 else { break }
                // n 次方根 = x^(1/n)
                return try d(pow(args[1], div(n(1), args[0])), v)
            case "floor", "ceil", "round", "sign", "sgn":
                return n(0)                           // 几乎处处为 0
            case "frac":
                try one(); return du
            default:
                if args.count == 1, !ExprParser.isBuiltinFunction(f) {
                    return try d(mul(.variable(f), u), v)
                }
                break
            }
            throw DerivativeError(description: "无法求导：\(f)")
        }
    }

    // MARK: 化简

    public static func simplify(_ e: Expr) -> Expr {
        var cur = e
        for _ in 0..<4 {
            let next = simp(cur)
            if next == cur { break }
            cur = next
        }
        return cur
    }

    private static func simp(_ e: Expr) -> Expr {
        if let q = rational(e) { return expr(q) }
        switch e {
        case .number, .variable, .integral:
            return e
        case .negate:
            return sum(e)
        case .binary(let op, let l, let r):
            switch op {
            case "+", "-": return sum(e)
            case "*", "/": return product(e)
            case "^": return power(simp(l), simp(r))
            default: return .binary(op, simp(l), simp(r))
            }
        case .call(let f, let args):
            if args.count == 1, !ExprParser.isBuiltinFunction(f) {
                return product(mul(.variable(f), args[0]))
            }
            return special(f, args.map(simp))
        }
    }

    /// 常见函数的特殊值
    private static func special(_ f: String, _ args: [Expr]) -> Expr {
        let a = args.first
        let q = a.flatMap(rational)
        // 注意：case 里写多个模式时 where 只作用于最后一个，所以这里用 if
        if q?.isZero == true, ["sin", "tan", "asin", "arcsin", "atan", "arctan", "sinh", "tanh"].contains(f) { return n(0) }
        if q?.isZero == true, ["cos", "cosh", "exp"].contains(f) { return n(1) }
        if q?.isOne == true, f == "ln" { return n(0) }
        switch f {
        case "ln":
            if case .variable("e")? = a { return n(1) }
            // ln(e^k) = k
            if case .binary("^", .variable("e"), let k)? = a { return k }
        case "exp":
            if case .call("ln", let inner)? = a, inner.count == 1 { return inner[0] }
        case "sqrt":
            if let q, q.p >= 0, let r = exactRoot(q, 2) { return expr(r) }
        case "cbrt":
            if let q, let r = exactRoot(q, 3) { return expr(r) }
        case "abs":
            if let q { return expr(q.p < 0 ? -q : q) }
        case "sign", "sgn":
            if let q { return n(q.p > 0 ? 1 : (q.p < 0 ? -1 : 0)) }
        default:
            break
        }
        return .call(f, args)
    }

    private static func exactRoot(_ q: Q, _ k: Int) -> Q? {
        func root(_ x: Int) -> Int? {
            let neg = x < 0
            let r = Int((Foundation.pow(Double(abs(x)), 1 / Double(k))).rounded())
            var p = 1
            for _ in 0..<k { let (m, o) = p.multipliedReportingOverflow(by: r); if o { return nil }; p = m }
            return p == abs(x) ? (neg ? -r : r) : nil
        }
        guard let a = root(q.p), let b = root(q.q) else { return nil }
        return Q(a, b)
    }

    private static func power(_ base: Expr, _ ex: Expr) -> Expr {
        let qe = rational(ex)
        if let qe {
            if qe.isZero { return n(1) }
            if qe.isOne { return base }
            if let qb = rational(base), qe.isInteger, abs(qe.p) <= 64, let r = qb.power(qe.p) { return expr(r) }
            // (x^a)^b = x^(ab)（a、b 都是有理数时）
            if case .binary("^", let b2, let e2) = base, let qa = rational(e2), let m = qa * qe {
                return power(b2, expr(m))
            }
            // x^(1/2) 写成 √x
            if qe == Q(1, 2) { return .call("sqrt", [base]) }
        }
        if let qb = rational(base), qb.isOne { return n(1) }
        return .binary("^", base, ex)
    }

    // MARK: 积：系数 × 各个底的幂

    private struct Factor {
        var base: Expr
        var exp: Q?            // 有理指数
        var expExpr: Expr?     // 非有理指数（例如 e^x 的 x）
    }

    private static func key(_ e: Expr) -> String { e.latex }

    /// 把乘除展开成 系数 × [底^指数]
    private static func factors(_ e: Expr, sign: Int, into coef: inout Q, _ fs: inout [Factor]) {
        switch e {
        case .binary("*", let l, let r):
            factors(l, sign: sign, into: &coef, &fs)
            factors(r, sign: sign, into: &coef, &fs)
        case .binary("/", let l, let r):
            factors(l, sign: sign, into: &coef, &fs)
            factors(r, sign: -sign, into: &coef, &fs)
        case .negate(let a):
            coef = -coef
            factors(a, sign: sign, into: &coef, &fs)
        default:
            let s = simp(e)
            if let q = rational(s), !q.isZero || sign > 0 {
                if let m = (sign > 0 ? q : q.inverse).flatMap({ coef * $0 }) { coef = m; return }
            }
            if case .negate(let a) = s {
                coef = -coef
                factors(a, sign: sign, into: &coef, &fs)
                return
            }
            if case .binary("*", _, _) = s { factors(s, sign: sign, into: &coef, &fs); return }
            if case .binary("/", _, _) = s { factors(s, sign: sign, into: &coef, &fs); return }
            var base = s, exp = Q.one, expExpr: Expr?
            if case .binary("^", let b, let x) = s {
                if let q = rational(x) { base = b; exp = q } else { base = b; expExpr = x }
            } else if case .call("sqrt", let a) = s, a.count == 1 {
                base = a[0]; exp = Q(1, 2)!
            }
            if let ee = expExpr {
                fs.append(Factor(base: base, exp: nil, expExpr: sign > 0 ? ee : simp(.negate(ee))))
                return
            }
            let signed = sign > 0 ? exp : -exp
            if let i = fs.firstIndex(where: { $0.exp != nil && key($0.base) == key(base) }), let sum = fs[i].exp! + signed {
                fs[i].exp = sum
            } else {
                fs.append(Factor(base: base, exp: signed, expExpr: nil))
            }
        }
    }

    /// 因子的顺序：常数（滑块变量、π、ln 2…）→ x 的幂 → 其他含 x 的（e^x、sin x…），同类按 LaTeX 排序
    private static func factorOrder(_ a: Factor, _ b: Factor) -> Bool {
        func rank(_ f: Factor) -> Int {
            let dep = depends(f.base, "x") || (f.expExpr.map { depends($0, "x") } ?? false)
            if !dep { if case .variable = f.base { return 0 }; return 1 }
            if case .variable("x") = f.base, f.expExpr == nil { return 2 }
            return 3
        }
        let ra = rank(a), rb = rank(b)
        return ra != rb ? ra < rb : key(a.base) < key(b.base)
    }

    private static func factorExpr(_ f: Factor, positive: Bool) -> Expr {
        if let ee = f.expExpr { return power(f.base, ee) }
        let e = positive ? f.exp! : -f.exp!
        return power(f.base, expr(e))
    }

    /// 把 系数 × 因子 拼回去：分数系数写成 \frac{p·…}{q·…}
    private static func buildProduct(_ coef: Q, _ fs: [Factor]) -> Expr {
        let num = fs.filter { $0.expExpr != nil || ($0.exp.map { $0.p > 0 } ?? false) }
        let den = fs.filter { $0.expExpr == nil && ($0.exp.map { $0.p < 0 } ?? false) }
        func chain(_ xs: [Expr]) -> Expr? { xs.isEmpty ? nil : xs.dropFirst().reduce(xs[0]) { mul($0, $1) } }
        let p = abs(coef.p), q = coef.q
        var numParts = num.map { factorExpr($0, positive: true) }
        if p != 1 || numParts.isEmpty { numParts.insert(n(Double(p)), at: 0) }
        var denParts = den.map { factorExpr($0, positive: false) }
        if q != 1 { denParts.insert(n(Double(q)), at: 0) }
        var out = chain(numParts)!
        if let d = chain(denParts) { out = div(out, d) }
        return coef.p < 0 ? .negate(out) : out
    }

    private static func product(_ e: Expr) -> Expr {
        var coef = Q.one
        var fs: [Factor] = []
        factors(e, sign: 1, into: &coef, &fs)
        if coef.isZero { return n(0) }
        fs.removeAll { $0.exp?.isZero == true }
        fs.sort(by: factorOrder)
        return buildProduct(coef, fs)
    }

    // MARK: 和：合并同类项

    private static func terms(_ e: Expr, sign: Int, into out: inout [(Q, Expr?)]) {
        switch e {
        case .binary("+", let l, let r):
            terms(l, sign: sign, into: &out); terms(r, sign: sign, into: &out)
        case .binary("-", let l, let r):
            terms(l, sign: sign, into: &out); terms(r, sign: -sign, into: &out)
        case .negate(let a):
            terms(a, sign: -sign, into: &out)
        default:
            let s = simp(e)
            if case .binary("+", _, _) = s { terms(s, sign: sign, into: &out); return }
            if case .binary("-", _, _) = s { terms(s, sign: sign, into: &out); return }
            if case .negate(let a) = s { terms(a, sign: -sign, into: &out); return }
            // 系数 × 单项式
            var coef = Q.one
            var fs: [Factor] = []
            factors(s, sign: 1, into: &coef, &fs)
            fs.removeAll { $0.exp?.isZero == true }
            fs.sort(by: factorOrder)
            let mono: Expr? = fs.isEmpty ? nil : buildProduct(.one, fs)
            out.append((sign > 0 ? coef : -coef, mono))
        }
    }

    /// 单项式关于 x 的次数（用于排序）
    private static func degree(_ e: Expr?) -> Double {
        guard let e else { return 0 }
        switch e {
        case .variable("x"): return 1
        case .binary("^", .variable("x"), let k): return rational(k)?.value ?? 0.5
        case .binary("*", let a, let b): return degree(a) + degree(b)
        case .binary("/", let a, let b): return degree(a) - degree(b)
        case .call("sqrt", let a) where a.first == .variable("x"): return 0.5
        default: return depends(e, "x") ? 0.25 : 0
        }
    }

    private static func sum(_ e: Expr) -> Expr {
        var raw: [(Q, Expr?)] = []
        terms(e, sign: 1, into: &raw)
        // 合并同类项
        var merged: [(Q, Expr?)] = []
        for (c, m) in raw {
            if let i = merged.firstIndex(where: { ($0.1.map(key) ?? "") == (m.map(key) ?? "") }), let s = merged[i].0 + c {
                merged[i].0 = s
            } else {
                merged.append((c, m))
            }
        }
        merged.removeAll { $0.0.isZero }
        if merged.isEmpty { return n(0) }
        // 次数从高到低，常数项最后
        let order = merged.enumerated().sorted { a, b in
            let da = degree(a.element.1), db = degree(b.element.1)
            if da != db { return da > db }
            if (a.element.1 == nil) != (b.element.1 == nil) { return a.element.1 != nil }
            return a.offset < b.offset
        }.map(\.element)
        func term(_ c: Q, _ m: Expr?) -> Expr {
            guard let m else { return expr(c) }
            var coef = Q.one
            var fs: [Factor] = []
            factors(m, sign: 1, into: &coef, &fs)
            return buildProduct((c * coef) ?? c, fs)
        }
        var out = term(order[0].0, order[0].1)
        for (c, m) in order.dropFirst() {
            out = c.p < 0 ? sub(out, term(-c, m)) : add(out, term(c, m))
        }
        return out
    }
}
