import Foundation

// MARK: - 解方程 f(x) = 0，取 x0 附近的那个根
//
// 高中解方程的办法：提公因式、去分母、求根公式、换元（把 e^x、ln x、sin x、√… 整体看成 t）、
// 两边取对数、平方去根号、三角的诱导公式和万能公式。知道根大约在哪里（x0），所以每一步只跟一个根，不用讨论增根。

enum ExactSolve {
    static func close(_ a: Double, _ b: Double) -> Bool { abs(a - b) <= 1e-7 * max(1, abs(b)) }

    static func pick(_ cs: [Form], near x0: Double) throws -> Form {
        guard let r = cs.map({ ($0, abs($0.value() - x0)) }).filter({ $0.1.isFinite }).min(by: { $0.1 < $1.1 }), close(r.0.value(), x0) else { throw ExactFail() }
        return r.0
    }

    static func root(_ f0: Form, near x0: Double, depth: Int = 0) throws -> Form {
        try Work.step()
        guard depth < 12, f0.hasX, x0.isFinite else { throw ExactFail() }
        // 先看是不是现成的数：分数、π 的分数倍，代进去正好是 0
        if let (p, q) = ExactValue.rational(x0, maxDen: 1000, tol: 1e-10 * max(1, abs(x0))), let r = (try? Rat(p, q)).map({ Form($0) }), (try? f0.substituting(r))?.vanishes == true { return r }
        if let (p, q) = ExactValue.rational(x0 / .pi, maxDen: 24, tol: 1e-10), p != 0, let r = try? Form.pi.scaled(try Rat(p, q)), (try? f0.substituting(r))?.vanishes == true { return r }

        var f = f0
        // 去分母
        for _ in 0..<8 {
            guard let a = f.t.lazy.flatMap({ $0.m.f }).first(where: { f in
                if case .exp = f.a.kind { return false }
                return f.a.hasX && f.e.n < 0
            })?.a else { break }
            let e = f.t.map { $0.m.exponent(a) }.min { $0.value < $1.value }!
            f = try f * Form(a, -e)
        }
        // 提公因式：哪个因子在 x0 处是 0，就解哪个
        let (_, m, s) = try f.primitive(integer: true)
        for g in m.f where g.a.hasX && abs(g.a.value(x0)) < 1e-7 { return try zero(of: g.a, near: x0, depth) }
        f = s
        guard f.hasX else { throw ExactFail() }
        if let p = try? Poly(f) { return try polynomial(p, near: x0) }

        let atoms = Set(f.t.flatMap { $0.m.f.filter { $0.a.hasX }.map(\.a) }).sorted { $0.key < $1.key }
        // 绝对值：按 x0 处的正负号去掉
        if let a = atoms.first(where: { if case .fn("abs", _) = $0.kind { return true }; return false }), case .fn(_, let u) = a.kind {
            let v = u.value(x0) < 0 ? -u : u
            return try root(try f.map { $0 == a ? v : nil }, near: x0, depth: depth + 1)
        }
        // 只有一种因子：整体看成 t
        if atoms.count == 1 {
            let a = atoms[0]
            let n = try lcm(f.t.map { $0.m.exponent(a).d })
            let p = try Poly(try rename(f, a, n))
            let t = try polynomial(p, near: Form.real(a.value(x0), try Rat(1, n)))
            let v = try t.pow(Rat(n))
            if a == .x { return v }
            return try invert(a, v, near: x0, depth)
        }
        func all(_ names: [String]) -> Bool { atoms.allSatisfy { if case .fn(let n, _) = $0.kind { return names.contains(n) }; return false } }
        if all(["sin", "cos"]) { return try trig(f, near: x0, depth) }
        let exps = atoms.compactMap { a -> Form? in if case .exp(let u) = a.kind { return u }; return nil }
        if exps.count == atoms.count { return try exponential(f, exps, near: x0, depth) }
        // ln a + ln b = c：两边取指数
        let lns = atoms.filter { if case .ln = $0.kind { return true }; return false }
        if lns.count == atoms.count {
            var l = Form.one, r = Form.one
            var k = 1
            for t in f.t where t.m.hasX { guard t.m.f.count == 1, t.m.f[0].e == .one else { throw ExactFail() }; k = try lcm([k, t.c.d]) }
            for t in f.t {
                let c = try t.c * Rat(k)
                guard t.m.hasX, case .ln(let u) = t.m.f[0].a.kind else { r = try r * Form.exp(-(try Form(t).scaled(Rat(k)))); continue }
                if c.n > 0 { l = try l * u.pow(c) } else { r = try r * u.pow(-c) }
            }
            return try root(try l - r, near: x0, depth: depth + 1)
        }
        // arctan u ± arctan v = c：两边取正切
        if all(["atan"]), f.t.filter({ $0.m.hasX }).count == 2, let a = f.t.first(where: { $0.m.hasX }), let b = f.t.last(where: { $0.m.hasX }),
           a.m.f.count == 1, b.m.f.count == 1, a.c.abs_ == b.c.abs_, case .fn(_, let u) = a.m.f[0].a.kind, case .fn(_, let v0) = b.m.f[0].a.kind {
            let v = a.c == b.c ? v0 : -v0
            let c = try f.split().const.scaled(try Rat(-a.c.d, a.c.n))
            let uv = try Form.one - u * v
            let g = abs(cos(c.value())) < 1e-9 ? uv : try u + v - uv * Form.fn("tan", c)
            return try root(g, near: x0, depth: depth + 1)
        }
        // 根号：移项、乘方
        for a in atoms {
            let es = f.t.map { $0.m.exponent(a) }.filter { !$0.isZero }
            guard let e = es.first, !e.isInt, es.allSatisfy({ $0 == e }), e.d <= 3 else { continue }
            let with = try f.t.filter { $0.m.exponent(a) == e }.reduce(Form.zero) { try $0 + Form(Term(c: $1.c, m: $1.m.without(a))) }
            let rest = try f.t.filter { $0.m.exponent(a).isZero }.reduce(Form.zero) { try $0 + Form($1) }
            let n = Rat(e.d), base = try Form(atom: a).pow(Rat(e.n))
            let p = try rest.pow(n), q = try with.pow(n) * base
            return try root(e.d % 2 == 0 ? p - q : p + q, near: x0, depth: depth + 1)
        }
        throw ExactFail()
    }

    static func lcm(_ ds: [Int]) throws -> Int {
        let l = ds.reduce(1) { $0 / Rat.gcd($0, $1) * $1 }
        guard l <= 12 else { throw ExactFail() }
        return l
    }
    /// 因子 a 的 e 次幂写成 x^(e·n)，别的因子都不能含 x
    private static func rename(_ f: Form, _ a: Atom, _ n: Int) throws -> Form {
        try f.t.reduce(Form.zero) { s, t in
            let rest = t.m.without(a), e = try t.m.exponent(a) * Rat(n)
            guard !rest.hasX else { throw ExactFail() }
            return try s + Form(Term(c: t.c, m: rest)) * Form.x.pow(e)
        }
    }

    private static func zero(of a: Atom, near x0: Double, _ depth: Int) throws -> Form {
        switch a.kind {
        case .x: return .zero
        case .sum(let u), .fn("abs", let u), .fn("atan", let u), .fn("asin", let u): return try root(u, near: x0, depth: depth + 1)
        default: return try invert(a, .zero, near: x0, depth)
        }
    }

    /// 已知因子 a 的值是 v，求 x
    private static func invert(_ a: Atom, _ v: Form, near x0: Double, _ depth: Int) throws -> Form {
        let u: Form, w: Form
        switch a.kind {
        case .exp(let f): u = f; w = try Form.ln(v)
        case .ln(let f): u = f; w = try Form.exp(v)
        case .sum(let f): u = f; w = v
        case .fn("sin", let f): u = f; w = try angles(try Form.fn("asin", v), mirror: .pi, near: f.value(x0))
        case .fn("cos", let f): u = f; w = try angles(try Form.pi.scaled(.half) - Form.fn("asin", v), mirror: .zero, near: f.value(x0))
        case .fn("asin", let f): u = f; w = try Form.fn("sin", v)
        case .fn("atan", let f): u = f; w = try Form.fn("tan", v)
        default: throw ExactFail()
        }
        return try root(try u - w, near: x0, depth: depth + 1)
    }
    /// α + 2kπ 或 mirror − α + 2kπ
    private static func angles(_ a: Form, mirror: Form, near u0: Double) throws -> Form {
        var cs: [Form] = []
        for b in [a, try mirror - a] {
            let k = ((u0 - b.value()) / (2 * .pi)).rounded()
            guard abs(k) < 1e6 else { throw ExactFail() }
            cs.append(try b + Form.pi.scaled(Rat(2 * Int(k))))
        }
        return try pick(cs, near: u0)
    }

    // MARK: 指数

    /// u = r·v + c：c 不含 x，r 是有理数
    static func proportion(_ u: Form, _ v: Form) throws -> (r: Rat, c: Form)? {
        let a = u.split(), b = v.split()
        guard let l = b.rest.t.first, let k = a.rest.t.first(where: { $0.m == l.m }) else { return nil }
        let r = try k.c / l.c
        return try b.rest.scaled(r) == a.rest ? (r, try a.const - b.const.scaled(r)) : nil
    }

    private static func exponential(_ f: Form, _ us: [Form], near x0: Double, _ depth: Int) throws -> Form {
        let v = us[0].split().rest
        if let ps = try? us.map({ u -> (r: Rat, c: Form) in guard let p = try proportion(u, v) else { throw ExactFail() }; return p }) {
            // 都是 e^v 的幂：t = e^(v/n)
            let n = try lcm(ps.map(\.r.d))
            let low = ps.map { $0.r.n * (n / $0.r.d) }.min()!
            let shift = min(0, low)
            let g = try f.map { a in
                guard case .exp(let u) = a.kind, let p = try proportion(u, v) else { throw ExactFail() }
                return try Form.exp(p.c) * Form.x.pow(try p.r * Rat(n))
            } * Form.x.pow(Rat(-shift))
            let t = try polynomial(try Poly(g), near: exp(v.value(x0) / Double(n)))
            return try root(try v.scaled(try Rat(1, n)) - Form.ln(t), near: x0, depth: depth + 1)
        }
        // A·e^u = B·e^v：取对数
        guard f.t.count == 2, f.t.allSatisfy({ $0.m.f.filter { $0.a.hasX }.count == 1 }) else { throw ExactFail() }
        func parts(_ t: Term) throws -> (Form, Form) {
            let g = t.m.f.first { $0.a.hasX }!
            guard case .exp(let u) = g.a.kind else { throw ExactFail() }
            return (Form(Term(c: t.c, m: t.m.without(g.a))), try u.scaled(g.e))
        }
        let (a, u) = try parts(f.t[0]), (b, w) = try parts(f.t[1])
        return try root(try u - w - Form.ln(-(try b / a)), near: x0, depth: depth + 1)
    }

    // MARK: 三角

    static let sine = Atom(.fn("sin", .x)), cosine = Atom(.fn("cos", .x))

    /// 各个角都是同一个角 u 的整数倍：展开成 sin u、cos u 的式子（结果里用 sin x、cos x 代表）
    static func expandAngles(_ f: Form) throws -> (Form, u: Form) {
        var args: [Form] = []
        func scan(_ f: Form) throws {
            for t in f.t { for g in t.m.f where g.a.hasX {
                switch g.a.kind {
                case .fn("sin", let u), .fn("cos", let u): args.append(u)
                case .sum(let s): try scan(s)
                default: throw ExactFail()
                }
            } }
        }
        try scan(f)
        guard let first = args.first else { throw ExactFail() }
        var v = first.split().rest
        let rs = try args.map { u -> Rat in guard let p = try proportion(u, v) else { throw ExactFail() }; return p.r }
        let l = try lcm(rs.map(\.d)), g = rs.map { abs($0.n) * (l / $0.d) }.reduce(0, Rat.gcd)
        v = try v.scaled(try Rat(g, l))
        let s = Form(atom: sine), c = Form(atom: cosine)
        func multiple(_ k: Int) throws -> (Form, Form) {
            guard k <= 6 else { throw ExactFail() }
            var a = Form.zero, b = Form.one
            for _ in 0..<k { (a, b) = (try a * c + b * s, try b * c - a * s) }
            return (a, b)
        }
        func go(_ f: Form) throws -> Form {
            try f.map { a in
                switch a.kind {
                case .fn(let n, let u):
                    guard let p = try proportion(u, v), p.r.isInt else { throw ExactFail() }
                    var (a, b) = try multiple(abs(p.r.n))
                    if p.r.n < 0 { a = -a }
                    let sc = try Form.fn("sin", p.c), cc = try Form.fn("cos", p.c)
                    return n == "sin" ? try a * cc + b * sc : try b * cc - a * sc
                case .sum(let s): return try go(s)
                default: throw ExactFail()
                }
            }
        }
        return (try go(f), v)
    }

    private static func trig(_ f: Form, near x0: Double, _ depth: Int) throws -> Form {
        let (g, u) = try expandAngles(f)
        let u0 = u.value(x0), s0 = sin(u0), c0 = cos(u0)
        func finish(_ w: Form) throws -> Form { try root(try u - w, near: x0, depth: depth + 1) }
        func exponents(_ a: Atom) -> [Rat] { g.t.map { $0.m.exponent(a) } }
        guard g.t.allSatisfy({ $0.m.f.allSatisfy { !$0.a.hasX || ($0.e.isInt && $0.e.n > 0 && ($0.a == sine || $0.a == cosine)) } }) else { throw ExactFail() }
        // 能全化成正弦或余弦：cos² = 1 − sin²
        for (a, b, v0) in [(sine, cosine, s0), (cosine, sine, c0)] where exponents(b).allSatisfy({ $0.n % 2 == 0 }) {
            let h = try g.t.reduce(Form.zero) { r, t in
                try r + Form(Term(c: t.c, m: t.m.without(a).without(b))) * Form.x.pow(t.m.exponent(a)) * (Form.one - Form.x * Form.x).pow(try t.m.exponent(b) * .half)
            }
            if !h.hasX { throw ExactFail() }
            if let t = try? polynomial(try Poly(h), near: v0) {
                let w = try Form.fn("asin", t)
                return try finish(a == sine ? angles(w, mirror: .pi, near: u0) : angles(Form.pi.scaled(.half) - w, mirror: .zero, near: u0))
            }
        }
        // 齐次：除以 cosⁿ，化成正切；否则用万能公式
        let ds = g.t.map { $0.m.exponent(sine).n + $0.m.exponent(cosine).n }, top = ds.max()!
        if ds.allSatisfy({ (top - $0) % 2 == 0 }), abs(c0) > 1e-6 {
            let h = try zip(g.t, ds).reduce(Form.zero) { r, p in
                try r + Form(Term(c: p.0.c, m: p.0.m.without(sine).without(cosine))) * Form.x.pow(p.0.m.exponent(sine)) * (Form.one + Form.x * Form.x).pow(Rat((top - p.1) / 2))
            }
            if let t = try? polynomial(try Poly(h), near: s0 / c0) {
                let w = try Form.fn("atan", t), k = ((u0 - w.value()) / .pi).rounded()
                return try finish(try w + Form.pi.scaled(Rat(Int(k))))
            }
        }
        guard abs(1 + c0) > 1e-6 else { throw ExactFail() }
        let d = try Form.one + Form.x * Form.x
        let h = try g.t.reduce(Form.zero) { r, t in
            let i = t.m.exponent(sine).n, j = t.m.exponent(cosine).n
            return try r + Form(Term(c: t.c, m: t.m.without(sine).without(cosine))) * Form.x.scaled(Rat(2)).pow(Rat(i)) * (Form.one - Form.x * Form.x).pow(Rat(j)) * d.pow(Rat(top - i - j))
        }
        let t = try polynomial(try Poly(h), near: tan(u0 / 2))
        let w = try Form.fn("atan", t).scaled(Rat(2)), k = ((u0 - w.value()) / (2 * .pi)).rounded()
        return try finish(try w + Form.pi.scaled(Rat(2 * Int(k))))
    }

    // MARK: 多项式

    static func polynomial(_ p0: Poly, near x0: Double) throws -> Form {
        var p = p0
        while let f = p.c.first, f.vanishes, p.degree > 0 {
            if abs(x0) < 1e-9 { return .zero }
            p = Poly(Array(p.c.dropFirst()))
        }
        guard p.degree >= 1 else { throw ExactFail() }
        // 除以首项系数，常常就成了有理系数
        if !p.isRational { p = try p.monic }
        // x 只以 g 的倍数次出现：先解 x^g
        let g = p.c.enumerated().filter { !$0.element.isZero }.map(\.offset).reduce(0, Rat.gcd)
        if g > 1 {
            let q = Poly(stride(from: 0, through: p.degree, by: g).map { p.c[$0] })
            if let t = try? polynomial(q, near: pow(x0, Double(g))), let r = try? t.pow(try Rat(1, g)) { return try pick([r, -r], near: x0) }
        }
        if p.degree > 2, p.isRational {
            for (f, _) in try factor(p) where abs(value(f, x0)) < 1e-6 * f.values.map(abs).max()! * Double(f.c.count) * max(1, pow(abs(x0), Double(f.degree))) { p = f; break }
        }
        switch p.degree {
        case 1: return try pick([-(try p.c[0] / p.c[1])], near: x0)
        case 2: return try pick(try quadratic(p), near: x0)
        case 3 where p.isRational: return try cubic(p, near: x0)
        case 4 where p.isRational: return try quartic(p, near: x0)
        default: throw ExactFail()
        }
    }
    static func value(_ p: Poly, _ x: Double) -> Double { p.values.reversed().reduce(0) { $0 * x + $1 } }

    static func quadratic(_ p: Poly) throws -> [Form] {
        let a = p.c[2], b = p.c[1], c = p.c[0]
        let d = try b * b - (a * c).scaled(Rat(4))
        let i = try a.scaled(Rat(2)).pow(-.one)
        if d.vanishes { return [try -b * i] }
        let s = try d.pow(.half)
        return [try (s - b) * i, try (-s - b) * i]
    }

    /// 没有有理根的三次方程：一个实根时用求根公式，三个实根时只认特殊角
    private static func cubic(_ p: Poly, near x0: Double) throws -> Form {
        let r = try p.c.map { $0.rational! }, a = r[3]
        let b = try r[2] / a, c = try r[1] / a, d = try r[0] / a
        let third = try Rat(1, 3), shift = try b * third
        let P = try c - b * shift, Q = try Rat(2) * shift.power(3) - shift * c + d
        let D = try (Q * .half).power(2) + (P * third).power(3)
        if D.n > 0 {
            let s = try Form(D).pow(.half), h = Form(-(try Q * .half))
            let u = try (h + s).pow(third), v = try (h - s).pow(third)
            return try pick([try u + v - Form(shift)], near: x0)
        }
        let m = try Form(-(try P * third)).pow(.half)
        // x = 2m·cos(φ/3 + 2kπ/3)，cos φ = −Q/(2m³)
        let cosPhi = try Form(-(try Q * .half)) / m.pow(Rat(3))
        let phi = try Form.pi.scaled(.half) - Form.fn("asin", cosPhi)
        guard phi.t.count == 1 else { throw ExactFail() }
        return try pick(try (0..<3).map { k in try m.scaled(Rat(2)) * Form.fn("cos", (phi + Form.pi.scaled(Rat(2 * k))).scaled(third)) - Form(shift) }, near: x0)
    }

    /// 能拆成两个二次式（系数带一个平方根）的四次方程
    private static func quartic(_ p: Poly, near x0: Double) throws -> Form {
        let a = p.c[4].rational!, total = -(try p.c[3].rational! / a), prod = try p.c[0].rational! / a
        let rs = roots(p.values)
        guard let me = rs.min(by: { $0.distance(x0) < $1.distance(x0) }) else { throw ExactFail() }
        for r in rs where r != me && abs(r.im) < 1e-9 {
            let s = x0 + r.re, q = x0 * r.re
            // s 和另外两根之和的和、积都是有理数
            guard let ss = ratio(s * (total.value - s)), let pp = ratio(q + prod.value / q) else { continue }
            let S = try pick(try quadratic(Poly([Form(ss), Form(-total), .one])), near: s)
            let T = try pick(try quadratic(Poly([Form(prod), Form(-pp), .one])), near: q)
            if let x = try? pick(try quadratic(Poly([T, -S, .one])), near: x0) { return x }
        }
        throw ExactFail()
    }
    static func ratio(_ v: Double) -> Rat? {
        ExactValue.rational(v, maxDen: 2000, tol: 1e-9 * max(1, abs(v))).flatMap { try? Rat($0.p, $0.q) }
    }

    /// 有理系数多项式分解成不可约因式（只认一次、二次的，剩下的合在一起）
    static func factor(_ p: Poly) throws -> [(Poly, Int)] {
        var out: [(Poly, Int)] = []
        var rest = try p.monic, k = 1
        // 先按重数拆开
        while rest.degree > 0, k < 12 {
            let g = try gcd(rest, rest.derivative)
            let w = try rest.divided(by: g).q            // 每个不同的因式各一个
            let h = g.degree > 0 ? try gcd(w, g) : Poly([.one])
            let once = try w.divided(by: h).q            // 正好 k 重的
            if once.degree > 0 { out += try split(once).map { ($0, k) } }
            rest = g
            k += 1
        }
        return out
    }
    private static func gcd(_ a: Poly, _ b: Poly) throws -> Poly {
        var a = a, b = b
        while !b.isZero { (a, b) = (b, try a.divided(by: b).r) ; if !b.isZero { b = try b.monic } }
        return try a.monic
    }
    private static func split(_ p: Poly) throws -> [Poly] {
        if p.degree < 2 { return [p] }
        var p = p, out: [Poly] = []
        var rs = roots(p.values)
        var i = 0
        func divide(_ d: Poly) -> Bool {
            guard let (q, r) = try? p.divided(by: d), r.isZero else { return false }
            out.append(d); p = q
            return true
        }
        while i < rs.count {
            if abs(rs[i].im) < 1e-8, let r = ratio(rs[i].re), divide(Poly([Form(-r), .one])) { rs.remove(at: i) } else { i += 1 }
        }
        i = 0
        while i < rs.count, p.degree > 2 {
            var found = false
            for j in (i + 1)..<max(rs.count, i + 1) {
                let s = rs[i] + rs[j], q = rs[i] * rs[j]
                guard abs(s.im) < 1e-8, abs(q.im) < 1e-8, let a = ratio(s.re), let b = ratio(q.re), divide(Poly([Form(b), Form(-a), .one])) else { continue }
                rs.remove(at: j); rs.remove(at: i); found = true
                break
            }
            if !found { i += 1 }
        }
        if p.degree > 0 { out.append(p) }
        return out
    }

    struct C: Equatable {
        var re: Double, im: Double
        static func + (a: C, b: C) -> C { C(re: a.re + b.re, im: a.im + b.im) }
        static func - (a: C, b: C) -> C { C(re: a.re - b.re, im: a.im - b.im) }
        static func * (a: C, b: C) -> C { C(re: a.re * b.re - a.im * b.im, im: a.re * b.im + a.im * b.re) }
        static func / (a: C, b: C) -> C { let d = b.re * b.re + b.im * b.im; return C(re: (a.re * b.re + a.im * b.im) / d, im: (a.im * b.re - a.re * b.im) / d) }
        func distance(_ x: Double) -> Double { hypot(re - x, im) }
    }
    /// 全部复根（Durand–Kerner）
    static func roots(_ c: [Double]) -> [C] {
        let n = c.count - 1
        guard n >= 1, let lead = c.last, lead != 0 else { return [] }
        let a = c.map { $0 / lead }
        let radius = 1 + (a.dropLast().map(abs).max() ?? 0)
        var z = (0..<n).map { k in C(re: min(radius, 2) * cos(2 * .pi * Double(k) / Double(n) + 0.4), im: min(radius, 2) * sin(2 * .pi * Double(k) / Double(n) + 0.4)) }
        for _ in 0..<400 {
            var move = 0.0
            for i in 0..<n {
                let v = a.reversed().reduce(C(re: 0, im: 0)) { $0 * z[i] + C(re: $1, im: 0) }
                var d = C(re: 1, im: 0)
                for j in 0..<n where j != i { d = d * (z[i] - z[j]) }
                if d.re == 0, d.im == 0 { d = C(re: 1e-12, im: 0) }
                let s = v / d
                z[i] = z[i] - s
                move = max(move, hypot(s.re, s.im))
            }
            if move < 1e-15 * radius { break }
        }
        return z
    }
}
