import Foundation

/// 方程和圆锥曲线互相换。写 x²/9 + y²/4 = 1 就是椭圆，不用先选类型；认不出的（斜着的、三次的）才当隐函数。
/// 各个量都是式子，可以带滑块：x²/a² + y²/b² = 1 得到 a、b。
public enum ConicForm: Equatable, Sendable {
    /// (x−h)² + (y−k)² = r²
    case circle(h: String, k: String, r: String)
    /// 同 Definition.conicEquation：椭圆、双曲线的 a、b；抛物线 a 是 p，(y−k)² = 2p(x−h)
    case conic(kind: ConicKind, a: String, b: String, h: String, k: String, vertical: Bool)
    /// Ax + By = C，两个系数都是数
    case line(a: Double, b: Double, c: Double)

    public var title: String {
        switch self {
        case .circle: return "圆"
        case .conic(let k, _, _, _, _, _): return k.title
        case .line: return "直线"
        }
    }

    // MARK: 读

    public static func read(_ equation: String, isName: (String) -> Bool = { _ in false }) -> ConicForm? {
        let parts = InputLine.sides(equation)
        guard parts.count == 2, let l = try? ExprParser.parse(parts[0]), let r = try? ExprParser.parse(parts[1]) else { return nil }
        let names = l.variableLetters.union(r.variableLetters).filter { $0.count == 1 || ExprParser.greek.contains($0) }.subtracting(["x", "y"])
        return names.isEmpty ? numeric(l, r) : symbolic(l, r, isName)
    }

    /// 没有字母系数：代几个点就能定出六个系数，再用别的点验证真的是二次式
    private static func numeric(_ l: Expr, _ r: Expr) -> ConicForm? {
        func f(_ x: Double, _ y: Double) -> Double {
            let c = EvalContext(variables: ["x": x, "y": y])
            guard let a = try? l.evaluate(c), let b = try? r.evaluate(c) else { return .nan }
            return a - b
        }
        let F = f(0, 0), x1 = f(1, 0), x2 = f(-1, 0), y1 = f(0, 1), y2 = f(0, -1)
        var A = (x1 + x2) / 2 - F, D = (x1 - x2) / 2, C = (y1 + y2) / 2 - F, E = (y1 - y2) / 2
        var B = f(1, 1) - A - C - D - E - F
        let top = [A, B, C, D, E, F].map(abs).max() ?? 0
        guard top.isFinite, top > 0 else { return nil }
        for p in [Vec2(2.3, -1.7), Vec2(-3.1, 4.2), Vec2(0.37, 5.9), Vec2(10, -7), Vec2(-6.5, -8.25)] {
            let want = A * p.x * p.x + B * p.x * p.y + C * p.y * p.y + D * p.x + E * p.y + F
            guard abs(f(p.x, p.y) - want) <= 1e-9 * top * 200 else { return nil }   // NaN 也过不去
        }
        func tidy(_ v: inout Double) { if abs(v) < 1e-12 * top { v = 0 } }
        tidy(&A); tidy(&B); tidy(&C); tidy(&D); tidy(&E)
        guard B == 0 else { return nil }
        if A == 0 && C == 0 { return D == 0 && E == 0 ? nil : .line(a: D, b: E, c: -F) }
        if A != 0 && C != 0 {
            let h = -D / (2 * A), k = -E / (2 * C), R = A * h * h + C * k * k - F
            let u = R / A, v = R / C
            guard abs(R) > 1e-12 * top else { return nil }
            if u > 0 && v > 0 {
                if abs(u - v) <= 1e-12 * max(u, v) { return .circle(h: text(h), k: text(k), r: text(u.squareRoot())) }
                return .conic(kind: .ellipse, a: text(max(u, v).squareRoot()), b: text(min(u, v).squareRoot()), h: text(h), k: text(k), vertical: v > u)
            }
            if u > 0 { return .conic(kind: .hyperbola, a: text(u.squareRoot()), b: text((-v).squareRoot()), h: text(h), k: text(k), vertical: false) }
            if v > 0 { return .conic(kind: .hyperbola, a: text(v.squareRoot()), b: text((-u).squareRoot()), h: text(h), k: text(k), vertical: true) }
            return nil
        }
        if C != 0 {
            guard D != 0 else { return nil }
            let k = -E / (2 * C), h = (C * k * k - F) / D
            return .conic(kind: .parabola, a: text(-D / (2 * C)), b: "0", h: text(h), k: text(k), vertical: false)
        }
        guard E != 0 else { return nil }
        let h = -D / (2 * A), k = (A * h * h - F) / E
        return .conic(kind: .parabola, a: text(-E / (2 * A)), b: "0", h: text(h), k: text(k), vertical: true)
    }

    /// 能写成 3/2、√5 的写成精确值
    static func text(_ v: Double) -> String { ExactValue.latex(v) ?? AxesLayoutFormat.format(v, decimals: 10) }

    // MARK: 带字母系数的，按标准方程的写法认

    private struct Term {
        var sign = 1.0
        var axis: Character          // 平方的是 x 还是 y
        var shift: Expr
        var over: [Expr]             // 乘在上面的系数
        var under: [Expr]            // 除在下面的
        var squared: Bool
    }

    private static func symbolic(_ l: Expr, _ r: Expr, _ isName: (String) -> Bool) -> ConicForm? {
        func split(_ e: Expr) -> Expr { e.splittingNames { $0.count == 1 || isName($0) } }
        func terms(_ e: Expr, _ sign: Double) -> [(Double, Expr)] {
            switch e {
            case .binary("+", let a, let b): return terms(a, sign) + terms(b, sign)
            case .binary("-", let a, let b): return terms(a, sign) + terms(b, -sign)
            case .negate(let a): return terms(a, -sign)
            default: return [(sign, e)]
            }
        }
        func factors(_ e: Expr, _ up: inout [Expr], _ down: inout [Expr], _ sign: inout Double) {
            switch e {
            case .binary("*", let a, let b): factors(a, &up, &down, &sign); factors(b, &up, &down, &sign)
            case .binary("/", let a, let b): factors(a, &up, &down, &sign); factors(b, &down, &up, &sign)
            case .negate(let a): sign = -sign; factors(a, &up, &down, &sign)
            default: up.append(e)
            }
        }
        func hasXY(_ e: Expr) -> Bool { !e.variableLetters.isDisjoint(with: ["x", "y"]) }
        /// x、x−h、x+h
        func shifted(_ e: Expr) -> (Character, Expr)? {
            switch e {
            case .variable("x"): return ("x", .number(0))
            case .variable("y"): return ("y", .number(0))
            case .binary("-", let a, let b): return shifted(a).flatMap { $0.1 == .number(0) && !hasXY(b) ? ($0.0, b) : nil }
            case .binary("+", let a, let b): return shifted(a).flatMap { $0.1 == .number(0) && !hasXY(b) ? ($0.0, b.negated) : nil }
            default: return nil
            }
        }
        func term(_ t: (Double, Expr)) -> Term? {
            var up: [Expr] = [], down: [Expr] = [], sign = t.0
            factors(t.1, &up, &down, &sign)
            guard !down.contains(where: hasXY), up.filter(hasXY).count == 1, let i = up.firstIndex(where: hasXY) else { return nil }
            var core = up.remove(at: i), squared = false
            if case .binary("^", let b, .number(2)) = core { core = b; squared = true }
            guard let (axis, shift) = shifted(core) else { return nil }
            return Term(sign: sign, axis: axis, shift: shift, over: up, under: down, squared: squared)
        }
        let left = terms(split(l), 1), right = terms(split(r), 1)

        // 两个平方项在一边，另一边没有 x、y
        if left.count == 2, right.count == 1, !hasXY(right[0].1), right[0].0 > 0,
           var p = term(left[0]), var q = term(left[1]), p.squared, q.squared, p.axis != q.axis {
            let h = p.axis == "x" ? p.shift : q.shift, k = p.axis == "x" ? q.shift : p.shift
            let plain = p.over.isEmpty && q.over.isEmpty && p.sign > 0 && q.sign > 0
            if plain, p.under == q.under {
                let r2 = p.under.reduce(right[0].1) { $1 == .number(1) ? $0 : $0 == .number(1) ? $1 : .binary("*", $0, $1) }
                return .circle(h: h.latex, k: k.latex, r: root(r2))
            }
            guard right[0].1 == .number(1), p.sign > 0 || q.sign > 0 else { return nil }
            if p.sign < 0 { swap(&p, &q) }
            let kind: ConicKind = q.sign > 0 ? .ellipse : .hyperbola
            return .conic(kind: kind, a: root(denominator(p)), b: root(denominator(q)), h: h.latex, k: k.latex, vertical: p.axis == "y")
        }
        // y² = 2px：一边只有平方项，另一边只有一次项
        for (one, two) in [(left, right), (right, left)] {
            guard one.count == 1, two.count == 1, let s = term(one[0]), var t = term(two[0]),
                  s.squared, !t.squared, s.axis != t.axis, s.over.isEmpty, s.under.isEmpty, s.sign > 0 else { continue }
            // p 是系数的一半
            var half = false
            for i in t.over.indices { if case .number(let n) = t.over[i] { t.over[i] = .number(n / 2); half = true; break } }
            if !half { t.under.append(.number(2)) }
            t.over.removeAll { $0 == .number(1) }
            var c = t.over.isEmpty ? Expr.number(1) : product(t.over)
            if !t.under.isEmpty { c = .binary("/", c, product(t.under)) }
            if t.sign < 0 { c = c.negated }
            let (h, k) = s.axis == "y" ? (t.shift, s.shift) : (s.shift, t.shift)
            return .conic(kind: .parabola, a: c.latex, b: "0", h: h.latex, k: k.latex, vertical: s.axis == "x")
        }
        return nil
    }

    private static func product(_ f: [Expr]) -> Expr { f.dropFirst().reduce(f[0]) { .binary("*", $0, $1) } }
    private static func denominator(_ t: Term) -> Expr {
        let down = t.under.isEmpty ? Expr.number(1) : product(t.under)
        return t.over.isEmpty ? down : .binary("/", down, product(t.over))
    }
    /// a² → a，9 → 3，其余写成根号
    private static func root(_ e: Expr) -> String {
        if case .binary("^", let b, .number(2)) = e { return b.latex }
        if let v = try? e.evaluate(EvalContext()), v >= 0 { return text(v.squareRoot()) }
        return "\\sqrt{" + e.latex + "}"
    }

    // MARK: 写

    /// 标准方程
    public var latex: String {
        func value(_ s: String) -> Double? { (try? ExprParser.parse(s))?.constant }
        func tex(_ s: String) -> String { (try? ExprParser.parse(s))?.latex ?? s }
        /// x−h
        func minus(_ v: String, _ c: String) -> String {
            if let n = value(c) {
                if n == 0 { return v }
                return n < 0 ? "\(v)+\(Self.text(-n))" : "\(v)-\(tex(c))"
            }
            guard let e = try? ExprParser.parse(c) else { return v + "-" + c }
            if case .negate(let a) = e { return v + "+" + a.latex }
            return Expr.binary("-", .variable(v), e).latex
        }
        func square(_ v: String, _ c: String) -> String { value(c) == 0 ? v + "^{2}" : "\\left(" + minus(v, c) + "\\right)^{2}" }
        func squared(_ s: String) -> String {
            if let n = value(s) { return Self.text(n * n) }
            guard let e = try? ExprParser.parse(s) else { return s + "^{2}" }
            if case .call("sqrt", let a) = e, a.count == 1 { return a[0].latex }
            return Expr.binary("^", e, .number(2)).latex
        }
        switch self {
        case .circle(let h, let k, let r):
            return square("x", h) + "+" + square("y", k) + "=" + squared(r)
        case .conic(let kind, let a, let b, let h, let k, let vertical):
            let (u, w, cu, cw) = vertical ? ("y", "x", k, h) : ("x", "y", h, k)
            switch kind {
            case .ellipse, .hyperbola:
                func over(_ s: String, _ d: String) -> String { squared(d) == "1" ? s : "\\frac{" + s + "}{" + squared(d) + "}" }
                let first = over(square(u, cu), a), second = over(square(w, cw), b)
                // 椭圆习惯先写 x
                return kind == .ellipse && vertical ? second + "+" + first + "=1" : first + (kind == .ellipse ? "+" : "-") + second + "=1"
            case .parabola:
                let linear = value(cu) == 0 ? u : "\\left(" + minus(u, cu) + "\\right)"
                let two: String
                if let n = value(a) { two = n == 0.5 ? "" : n == -0.5 ? "-" : Self.text(2 * n) }
                else if case .binary("/", let t, .number(2))? = try? ExprParser.parse(a) { two = t.latex }
                else { two = "2" + tex(a) + " " }
                return square(w, cw) + "=" + two + linear
            }
        case .line(let a, let b, let c):
            if b == 0 { return "x=" + Self.text(c / a) }
            if a == 0 { return "y=" + Self.text(c / b) }
            let m = -a / b, n = c / b
            let slope = m == 1 ? "" : m == -1 ? "-" : Self.text(m)
            return "y=" + slope + "x" + (n == 0 ? "" : n > 0 ? "+" + Self.text(n) : "-" + Self.text(-n))
        }
    }
}

extension Expr {
    /// 不含字母的式子的值
    var constant: Double? { variableNames.isEmpty ? (try? evaluate(EvalContext())).flatMap { $0.isFinite ? $0 : nil } : nil }
    var negated: Expr {
        switch self {
        case .negate(let a): return a
        case .number(let v): return .number(v == 0 ? 0 : -v)
        default: return .negate(self)
        }
    }
}
