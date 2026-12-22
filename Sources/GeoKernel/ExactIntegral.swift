import Foundation

// MARK: - 定积分的精确值
//
// 先求原函数，再代入上下限。求原函数的办法就是课本上的那些：逐项积分、积化和差、有理式拆成部分分式、
// 换元（凑微分）、分部积分、含 √(二次式) 的待定系数、三角的 tan 换元和万能公式。
// 求不出来抛 ExactFail。原函数在区间里有没有跳跃这里不细究，最后和数值积分对得上才用。

enum ExactIntegral {
    static func definite(_ f: Form, _ a: Form, _ b: Form, value: Double) throws -> Form {
        let x0 = a.value(), x1 = b.value()
        guard x0.isFinite, x1.isFinite else { throw ExactFail() }
        if x0 == x1 { return .zero }
        // 绝对值：在变号的地方分段
        let signs = atoms(f).compactMap { a -> (Atom, Form)? in if case .fn("abs", let u) = a.kind { return (a, u) }; return nil }
        var cuts = [a, b]
        for (_, u) in signs {
            let n = 400
            var last = u.value(x0 + (x1 - x0) * 1e-6)
            for k in 1...n {
                let x = x0 + (x1 - x0) * (k == n ? 1 - 1e-6 : Double(k) / Double(n)), v = u.value(x)
                if v == 0 || (v < 0) != (last < 0), last != 0 {
                    var l = x0 + (x1 - x0) * Double(k - 1) / Double(n), r = x
                    if k == 1 { l = x0 + (x1 - x0) * 1e-6 }
                    for _ in 0..<80 { let m = (l + r) / 2; if (u.value(m) < 0) == (last < 0), u.value(m) != 0 { l = m } else { r = m } }
                    cuts.append(try ExactSolve.root(u, near: (l + r) / 2))
                }
                last = v == 0 ? -last : v
                if cuts.count > 12 { throw ExactFail() }
            }
        }
        cuts.sort { ($0.value() < $1.value()) == (x0 < x1) && $0 != $1 }
        var sum = Form.zero
        for (p, q) in zip(cuts, cuts.dropFirst()) where abs(p.value() - q.value()) > 1e-12 {
            let mid = (p.value() + q.value()) / 2
            let g = try signs.isEmpty ? f : deep(f) { a in signs.first { $0.0 == a }.map { $0.1.value(mid) < 0 ? -$0.1 : $0.1 } }
            let F = try primitive(g, 0)
            let dir = x0 < x1 ? 1.0 : -1.0
            sum = try sum + at(F, q, -dir) - at(F, p, dir)
            if cuts.count == 2, !ExactSolve.close(sum.value(), value) {
                // arctan 的原函数跨过间断点会差 kπ
                for c in F.t where c.m.f.contains(where: { if case .fn("atan", _) = $0.a.kind { return true }; return false }) {
                    let k = Form(Term(c: c.c, m: Mono(c.m.f.filter { !$0.a.hasX })))
                    guard !k.isZero else { continue }
                    let n = (value - sum.value()) / (k.value() * .pi)
                    if abs(n - n.rounded()) < 1e-6, abs(n) < 20 { return try sum + k * Form.pi.scaled(Rat(Int(n.rounded()))) }
                }
            }
        }
        return sum
    }

    /// 式子里（包括里层）所有含 x 的因子
    static func atoms(_ f: Form) -> [Atom] {
        var seen: Set<Atom> = [], out: [Atom] = []
        func go(_ f: Form) {
            for t in f.t { for g in t.m.f where g.a.hasX && !seen.contains(g.a) {
                seen.insert(g.a); out.append(g.a)
                switch g.a.kind {
                case .exp(let u), .ln(let u), .fn(_, let u), .sum(let u): go(u)
                default: break
                }
            } }
        }
        go(f)
        return out
    }
    /// 换掉某些因子，包括里层的
    static func deep(_ f: Form, _ r: @escaping (Atom) throws -> Form?) throws -> Form {
        try f.map { a in
            if let v = try r(a) { return v }
            switch a.kind {
            case .exp(let u): return try Form.exp(deep(u, r))
            case .ln(let u): return try Form.ln(deep(u, r))
            case .fn(let n, let u): return try Form.fn(n, deep(u, r))
            case .sum(let u): return try deep(u, r)
            default: return nil
            }
        }
    }

    /// 原函数在端点的值；端点上没有定义时取极限：x·ln x → 0，arctan(∞) → π/2
    private static func at(_ f: Form, _ p: Form, _ side: Double) throws -> Form {
        let x = p.value()
        return try f.t.reduce(Form.zero) { s, t in
            do {
                return try s + deep(Form(t)) { a in
                    if a == .x { return p }
                    guard case .fn("atan", let u) = a.kind, (try? u.substituting(p)) == nil else { return nil }
                    let v = u.value(x + side * 1e-8)
                    guard abs(v) > 1e3 else { throw ExactFail() }
                    return Form.pi.scaledHalf(v > 0)
                }
            } catch {
                let near = abs(Form(t).value(x + side * 1e-9)), nearer = abs(Form(t).value(x + side * 1e-13))
                guard near < 1e-3, nearer < near * 0.2 else { throw ExactFail() }
                return s
            }
        }
    }

    // MARK: 原函数

    static func primitive(_ f: Form, _ depth: Int) throws -> Form {
        try Work.step()
        guard depth < 9 else { throw ExactFail() }
        if !f.hasX { return try f * .x }
        if let r = try? rational(f) { return r }
        var out = Form.zero, left: [Term] = []
        for t in f.t {
            if let p = try? elementary(t) ?? radical(t) { out = try out + p }
            else if f.t.count > 1, let p = try? primitive(Form(t), depth + 1) { out = try out + p }
            else { left.append(t) }
        }
        if left.isEmpty { return out }
        // 余下的合在一起再试（拆开以后反而积不出来的：x·ln x 的导数之类）
        let g = try Form.collect(left)
        if let r = try? substitution(g, depth) { return try out + r }
        if let r = try? trigonometric(g, depth) { return try out + r }
        if let r = try? parts(g, depth) { return try out + r }
        throw ExactFail()
    }

    /// k·x + c
    private static func linear(_ u: Form) throws -> Form? {
        guard let p = try? Poly(u), p.degree <= 1 else { return nil }
        return p.degree == 1 ? p.c[1] : .zero
    }

    /// xⁿ·e^(ax+b)·若干个 sin、cos（角都是一次式）：积化和差以后有现成公式
    private static func elementary(_ t: Term) throws -> Form? {
        var n = 0, S = Form.zero, waves: [(sin: Bool, Form)] = [], k: [Factor] = []
        for f in t.m.f {
            guard f.a.hasX else { k.append(f); continue }
            switch f.a.kind {
            case .x:
                if t.m.f.filter({ $0.a.hasX }).count == 1, f.e != -.one {
                    let e = try f.e + .one
                    return try Form(Term(c: t.c, m: t.m.without(.x))) * Form.x.pow(e) * Form(try Rat(e.d, e.n))
                }
                guard f.e.isInt, f.e.n > 0, f.e.n <= 12 else { return nil }
                n = f.e.n
            case .exp(let u) where try linear(u) != nil: S = try S + u.scaled(f.e)
            case .fn(let name, let u) where (name == "sin" || name == "cos") && f.e.isInt && f.e.n > 0 && f.e.n <= 8:
                guard try linear(u) != nil else { return nil }
                for _ in 0..<f.e.n { waves.append((name == "sin", u)) }
            default: return nil
            }
        }
        let coef = try Form.product(t.c, k)
        // 积化和差
        var sums: [(c: Form, sin: Bool, u: Form)] = [(coef, false, .zero)]
        for w in waves {
            var next: [(c: Form, sin: Bool, u: Form)] = []
            for s in sums {
                let h = try s.c.scaled(.half), p = try s.u + w.1, m = try s.u - w.1
                switch (s.sin, w.sin) {
                case (false, false): next += [(h, false, m), (h, false, p)]
                case (true, true): next += [(h, false, m), (-h, false, p)]
                case (true, false): next += [(h, true, p), (h, true, m)]
                case (false, true): next += [(h, true, p), (-h, true, m)]
                }
            }
            sums = next
            guard sums.count <= 256 else { return nil }
        }
        let a = try linear(S)!, E = try Form.exp(S)
        // 同一个角的先合并
        var merged: [String: (u: Form, p: Form, q: Form)] = [:]
        for s in sums {
            var u = s.u, c = s.c
            if u.isNegativeLead { u = -u; if s.sin { c = -c } }
            var o = merged[u.key] ?? (u, .zero, .zero)
            if s.sin { o.p = try o.p + c } else { o.q = try o.q + c }
            merged[u.key] = o
        }
        var out = Form.zero
        for (_, m) in merged.sorted(by: { $0.key < $1.key }) {
            let b = try linear(m.u)!, sinU = try Form.fn("sin", m.u), cosU = try Form.fn("cos", m.u)
            if b.isZero, a.isZero {
                out = try out + (m.p * sinU + m.q * cosU) * Form.x.pow(Rat(n + 1)).scaled(try Rat(1, n + 1))
                continue
            }
            let D = try (a * a + b * b).pow(-.one)
            var p = m.p, q = m.q, sign = Rat.one
            for j in stride(from: n, through: 0, by: -1) {
                // ∫e^S(p·sin + q·cos) = e^S(p'·sin + q'·cos)，xʲ 分部
                (p, q) = (try (p * a + q * b) * D, try (q * a - p * b) * D)
                out = try out + (p * sinU + q * cosU) * E * (j == 0 ? .one : Form.x.pow(Rat(j))).scaled(sign)
                sign = try -sign * Rat(max(j, 1))
            }
        }
        return out
    }

    /// 多项式 × (二次式)^(半整数)：∫P/√Q = S·√Q + λ∫1/√Q，S、λ 用待定系数
    private static func radical(_ t: Term) throws -> Form? {
        var n = 0, base: (Form, Rat)?, k: [Factor] = []
        for f in t.m.f {
            guard f.a.hasX else { k.append(f); continue }
            switch f.a.kind {
            case .x where f.e.isInt && f.e.n > 0 && f.e.n <= 8: n = f.e.n
            case .sum(let q) where base == nil && f.e.d == 2 && abs(f.e.n) <= 7: base = (q, f.e)
            default: return nil
            }
        }
        guard let (q0, h) = base, let Q = try? Poly(q0), Q.degree == 2 else { return nil }
        var P = Poly([Form](repeating: .zero, count: n) + [.one])
        var m = 0
        if h.n > 0 { for _ in 0..<((h.n + 1) / 2) { P = try P * Q } } else { m = (-h.n - 1) / 2 }
        let degree = m == 0 ? max(P.degree - 1, 0) : max(P.degree - 1, 2 * m - 1)
        let dQ = try Q.derivative, e = try Rat.half - Rat(m)
        var columns: [Poly] = []
        for j in 0...degree {
            let xj = Poly([Form](repeating: .zero, count: j) + [.one])
            columns.append(try xj.derivative * Q + (xj * dQ).scaled(Form(e)))
        }
        var last = Poly([.one])
        for _ in 0..<m { last = try last * Q }
        columns.append(last)
        let s = try solve(columns, P)
        var out = try Poly(Array(s.dropLast())).form * q0.pow(e)
        if let l = s.last, !l.isZero {
            let a = Q.c[2], b = Q.c[1]
            let top = try Form.x * a.scaled(Rat(2)) + b
            if a.value() > 0 {
                let r = try a.pow(.half)
                out = try out + l * Form.ln(Form.fn("abs", r * q0.pow(.half).scaled(Rat(2)) + top)) / r
            } else {
                let disc = try b * b - (a * Q.c[0]).scaled(Rat(4))
                out = try out + l * Form.fn("asin", -top / disc.pow(.half)) / (-a).pow(.half)
            }
        }
        return try out * Form.product(t.c, k)
    }

    /// 求 cᵢ 使 Σ cᵢ·columnᵢ = target（逐次系数相等）
    private static func solve(_ columns: [Poly], _ target: Poly) throws -> [Form] {
        let n = columns.count, rows = max(columns.map(\.c.count).max()!, target.c.count)
        var m = (0..<rows).map { r in columns.map { r < $0.c.count ? $0.c[r] : .zero } + [r < target.c.count ? target.c[r] : Form.zero] }
        var r = 0
        for c in 0..<n {
            guard let k = (r..<rows).first(where: { !m[$0][c].vanishes }) else { throw ExactFail() }
            m.swapAt(r, k)
            let inv = try m[r][c].pow(-.one)
            m[r] = try m[r].map { try $0 * inv }
            for i in 0..<rows where i != r && !m[i][c].isZero {
                let f = m[i][c]
                for j in c...n where !m[r][j].isZero { m[i][j] = try m[i][j] - f * m[r][j] }
            }
            r += 1
            if r == rows, c < n - 1 { throw ExactFail() }
        }
        guard (r..<max(rows, r)).allSatisfy({ m[$0][n].vanishes }) else { throw ExactFail() }
        return (0..<n).map { m[$0][n] }
    }

    // MARK: 有理式

    /// P(x)/Q(x)：拆成部分分式
    static func rational(_ f: Form) throws -> Form {
        // 分母：x 和各个和式的最高次幂
        var dens: [Atom: Int] = [:]
        for t in f.t { for g in t.m.f where g.a.hasX {
            switch g.a.kind {
            case .x, .sum: break
            default: throw ExactFail()
            }
            guard g.e.isInt else { throw ExactFail() }
            if g.e.n < 0 { dens[g.a] = max(dens[g.a] ?? 0, -g.e.n) }
        } }
        guard dens.values.reduce(0, +) <= 8 else { throw ExactFail() }
        var factors: [(Poly, Int)] = [], lead = Form.one, N = f
        func add(_ p: Poly, _ k: Int) throws {
            let c = p.c[p.degree], q = try p.monic
            lead = try lead * c.pow(Rat(k))
            let key = try q.form.key
            if let i = try factors.firstIndex(where: { try $0.0.form.key == key }) { factors[i].1 += k } else { factors.append((q, k)) }
        }
        for (a, k) in dens.sorted(by: { $0.key.key < $1.key.key }) {
            N = try N * Form(a, Rat(k))
            guard case .sum(let s) = a.kind else { try add(Poly([.zero, .one]), k); continue }
            let p = try Poly(s)
            if p.isRational, p.degree >= 2 {
                lead = try lead * p.c[p.degree].pow(Rat(k))
                for (q, m) in try ExactSolve.factor(p) {
                    if q.degree == 4, q.c[1].isZero, q.c[3].isZero, q.c[0].value() > 0 {
                        // x⁴ + px² + r = (x² + s)² − (2s − p)x²，s = √r
                        let s = try q.c[0].pow(.half), a = try (s.scaled(Rat(2)) - q.c[2]).pow(.half)
                        try add(Poly([s, a, .one]), m * k)
                        try add(Poly([s, -a, .one]), m * k)
                    } else { try add(q, m * k) }
                }
            } else { try add(p, k) }
        }
        guard factors.allSatisfy({ $0.0.degree <= 2 }) else { throw ExactFail() }
        var P = try Poly(N).scaled(try lead.pow(-.one)), D = Poly([.one])
        for (q, k) in factors { for _ in 0..<k { D = try D * q } }
        guard D.degree <= 12 else { throw ExactFail() }
        var out = Form.zero
        let (quo, rem) = try P.divided(by: D)
        for (k, c) in quo.c.enumerated() { out = try out + c * Form.x.pow(Rat(k + 1)).scaled(try Rat(1, k + 1)) }
        P = rem
        if P.isZero { return out }
        // 待定系数
        var columns: [Poly] = [], pieces: [(Poly, Int, Int)] = []
        for (i, (q, k)) in factors.enumerated() {
            for j in 1...k {
                var rest = Poly([.one])
                for (l, (p, n)) in factors.enumerated() { for _ in 0..<(l == i ? k - j : n) { rest = try rest * p } }
                for e in 0..<q.degree { columns.append(try rest * Poly([Form](repeating: .zero, count: e) + [.one])); pieces.append((q, j, e)) }
            }
        }
        let s = try solve(columns, P)
        var i = 0
        while i < pieces.count {
            let (q, k, _) = pieces[i]
            if q.degree == 1 {
                let u = try q.form, c = s[i]
                if !c.isZero { out = try out + (k == 1 ? c * Form.ln(Form.fn("abs", u)) : c * u.pow(Rat(1 - k)) * Form(try Rat(1, 1 - k))) }
                i += 1
            } else {
                // (Bx + C)/qᵏ，q = x² + px + r
                let B = s[i + 1], C = s[i], p = q.c[1], u = try q.form
                if !B.isZero { out = try out + (k == 1 ? B.scaled(.half) * Form.ln(Form.fn("abs", u)) : B.scaled(.half) * u.pow(Rat(1 - k)) * Form(try Rat(1, 1 - k))) }
                let c = try C - (B * p).scaled(.half)
                if !c.vanishes { out = try out + c * inverse(q, k) }
                i += 2
            }
        }
        return out
    }
    /// ∫dx/(x² + px + r)ᵏ
    private static func inverse(_ q: Poly, _ k: Int) throws -> Form {
        let top = try Form.x.scaled(Rat(2)) + q.c[1], u = try q.form
        let d = try q.c[0].scaled(Rat(4)) - q.c[1] * q.c[1]
        if k > 1 {
            let i = try (d.scaled(Rat(k - 1))).pow(-.one)
            return try top * i * u.pow(Rat(1 - k)) + i.scaled(Rat(2 * (2 * k - 3))) * inverse(q, k - 1)
        }
        if d.value() > 0 {
            let r = try d.pow(.half)
            return try Form.fn("atan", top / r).scaled(Rat(2)) / r
        }
        let r = try (-d).pow(.half)
        return try (Form.ln(Form.fn("abs", top - r)) - Form.ln(Form.fn("abs", top + r))) / r
    }

    // MARK: 换元

    /// 用 t 重写式子：t 是某个因子，或者是里层的式子 u
    private struct Change {
        let u: Form
        let atom: Atom?

        /// u = a·xᵐ + b
        private var power: (a: Form, m: Rat, b: Form)? {
            let s = u.split()
            guard s.rest.t.count == 1, let g = s.rest.t[0].m.f.first(where: { $0.a == .x }), s.rest.t[0].m.f.filter({ $0.a.hasX }).count == 1 else { return nil }
            return (Form(Term(c: s.rest.t[0].c, m: s.rest.t[0].m.without(.x))), g.e, s.const)
        }

        func rewrite(_ f: Form) throws -> Form {
            if !f.hasX { return f }
            if let l = u.split().rest.t.first, let k = f.t.first(where: { $0.m == l.m }) {
                let r = try k.c / l.c, d = try f - u.scaled(r)
                if !d.hasX { return try Form.x.scaled(r) + d }
            }
            var out = Form.zero
            for t in f.t {
                var r = Form(t.c)
                for g in t.m.f { r = try r * (g.a.hasX ? factor(g) : Form.product(.one, [g])) }
                out = try out + r
            }
            return out
        }
        private func factor(_ g: Factor) throws -> Form {
            if g.a == atom { return try Form.x.pow(g.e) }
            if let atom {
                switch (atom.kind, g.a.kind) {
                case (.fn("sin", let a), .fn("cos", let b)), (.fn("cos", let a), .fn("sin", let b)):
                    if a == b, g.e.isInt, g.e.n % 2 == 0 { return try (Form.one - Form.x * Form.x).pow(try g.e * .half) }
                case (.exp(let a), .exp(let b)):
                    if let p = try ExactSolve.proportion(b, a) { return try Form.x.pow(try p.r * g.e) * Form.exp(p.c.scaled(g.e)) }
                case (.ln(let a), .x): if a == .x { return try Form.exp(Form.x.scaled(g.e)) }
                default: break
                }
            }
            switch g.a.kind {
            case .x:
                guard atom == nil, let p = power else { throw ExactFail() }
                let e = try g.e / p.m
                guard e.isInt || p.b.isZero else { throw ExactFail() }
                return try ((Form.x - p.b) / p.a).pow(e)
            case .exp(let v): return try Form.exp(rewrite(v).scaled(g.e))
            case .ln(let v): return try Form.ln(rewrite(v)).pow(g.e)
            case .fn(let n, let v): return try Form.fn(n, rewrite(v)).pow(g.e)
            case .sum(let v): return try rewrite(v).pow(g.e)
            default: throw ExactFail()
            }
        }
    }

    private static func substitution(_ g: Form, _ depth: Int) throws -> Form {
        var tries: [Change] = []
        let all = atoms(g)
        for a in all {
            switch a.kind {
            case .ln, .exp, .fn: tries.append(Change(u: Form(atom: a), atom: a))
            default: break
            }
            switch a.kind {
            case .ln(let u), .exp(let u), .fn(_, let u):
                if u != .x { tries.append(Change(u: u, atom: nil)) }
            case .sum(let u): tries.append(Change(u: u, atom: nil))
            default: break
            }
        }
        for c in tries {
            guard let d = try? c.u.derivative(), !d.isZero, let q = try? g / d, let h = try? c.rewrite(q), h != g else { continue }
            if let F = try? primitive(h, depth + 1) { return try F.substituting(c.u) }
        }
        // 只有 x 的分数次幂：x = tⁿ
        let es = g.t.flatMap { $0.m.f }.filter { $0.a == .x }.map(\.e) + all.compactMap { a -> [Rat]? in
            if case .sum(let u) = a.kind { return u.t.map { $0.m.exponent(.x) } }; return nil }.flatMap { $0 }
        let n = try ExactSolve.lcm(es.map(\.d))
        if n > 1, all.allSatisfy({ if case .x = $0.kind { return true }; if case .sum = $0.kind { return true }; return false }) {
            func up(_ f: Form) throws -> Form {
                try f.t.reduce(Form.zero) { s, t in
                    try s + t.m.f.reduce(Form(t.c)) { r, g in
                        switch g.a.kind {
                        case .x: return try r * Form.x.pow(try g.e * Rat(n))
                        case .sum(let u) where g.a.hasX: return try r * up(u).pow(g.e)
                        default: return try r * Form.product(.one, [g])
                        }
                    }
                }
            }
            let h = try up(g) * Form.x.pow(Rat(n - 1)).scaled(Rat(n))
            return try primitive(h, depth + 1).substituting(try Form.x.pow(try Rat(1, n)))
        }
        throw ExactFail()
    }

    /// sin、cos 的有理式：t = tan u；不行再用万能公式 t = tan(u/2)
    private static func trigonometric(_ g: Form, _ depth: Int) throws -> Form {
        let (h, u) = try ExactSolve.expandAngles(g)
        guard let k = try linear(u), !k.isZero else { throw ExactFail() }
        let back = try k.pow(-.one)
        // 倍角展开以后，凑 sin、cos 的微分
        if u != .x || h != g {
            for a in [ExactSolve.sine, ExactSolve.cosine] {
                let c = Change(u: Form(atom: a), atom: a)
                if let q = try? h / c.u.derivative(), let r = try? c.rewrite(q), let F = try? rational(r) { return try F.substituting(c.u).substituting(u) * back }
            }
        }
        let t = Form.x, one = try Form.one + t * t
        func change(_ s: Form, _ c: Form) throws -> Form { try deep(h) { $0 == ExactSolve.sine ? s : $0 == ExactSolve.cosine ? c : nil } }
        let r = try one.pow(-.half)
        if let F = try? rational(try change(t * r, r) / one) { return try F.substituting(try Form.fn("tan", u)) * back }
        let q = try one.pow(-.one)
        let F = try rational(try change(t.scaled(Rat(2)) * q, (Form.one - t * t) * q) * q.scaled(Rat(2)))
        return try F.substituting(try Form.fn("tan", u.scaled(.half))) * back
    }

    // MARK: 分部积分

    private static func parts(_ g: Form, _ depth: Int) throws -> Form {
        guard g.t.count == 1 else { throw ExactFail() }
        let t = g.t[0]
        func split(_ f: Factor) -> (Form, Form) { (Form(Term(c: .one, m: Mono([f]))), Form(Term(c: t.c, m: t.m.without(f.a)))) }
        func by(_ u: Form, _ dv: Form) throws -> Form {
            let v = try primitive(dv, depth + 2)
            return try u * v - primitive(try v * u.derivative(), depth + 2)
        }
        for f in t.m.f where f.a.hasX && f.e.isInt && f.e.n > 0 {
            switch f.a.kind {
            case .ln, .fn("asin", _), .fn("atan", _): let (u, dv) = split(f); return try by(u, dv)
            default: continue
            }
        }
        if let f = t.m.f.first(where: { $0.a == .x }) {
            let (u, rest) = split(f)
            if f.e.n > 0 { return try by(u, rest) }
            if f.e.value < -1 { return try by(rest, u) }
        }
        throw ExactFail()
    }
}

private extension Form {
    func scaledHalf(_ positive: Bool) -> Form { (try? scaled(positive ? .half : -.half)) ?? .zero }
}
