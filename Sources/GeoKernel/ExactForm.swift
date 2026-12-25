import Foundation

// MARK: - 精确代数式
//
// 一个式子写成若干项的和，每项是“有理数 × 若干因子的有理数次幂”：
//   √12 → 2·2^0·3^(1/2)，x·e^(2x) → x·exp(2x)，1/(x²+1) → sum(x²+1)^(−1)
// 乘开、合并同类项以后写法唯一，所以化简、相消都是自动的。常数和含 x 的式子用同一套。
// 走不通的地方（溢出、负数开平方、项数太多……）一律抛 ExactFail，由最外层返回 nil。
// 结果最后都要和数值核对（见 ExactCalculus），所以这里对定义域只做必要的判断。

struct ExactFail: Error {}

/// 精确分数，溢出时抛错
struct Rat: Hashable {
    let n: Int, d: Int
    static let zero = Rat(raw: 0, 1), one = Rat(raw: 1, 1), half = Rat(raw: 1, 2)

    private init(raw n: Int, _ d: Int) { self.n = n; self.d = d }
    init(_ n: Int) { self.n = n; d = 1 }
    init(_ n: Int, _ d: Int) throws {
        guard d != 0, n != .min, d != .min else { throw ExactFail() }
        let g = max(1, Rat.gcd(abs(n), abs(d)))
        self.n = (d < 0 ? -n : n) / g
        self.d = abs(d) / g
    }

    static func gcd(_ a: Int, _ b: Int) -> Int { b == 0 ? a : gcd(b, a % b) }
    private static func times(_ a: Int, _ b: Int) throws -> Int {
        let (r, o) = a.multipliedReportingOverflow(by: b)
        if o { throw ExactFail() }
        return r
    }
    var value: Double { Double(n) / Double(d) }
    var isInt: Bool { d == 1 }
    var isZero: Bool { n == 0 }
    var abs_: Rat { Rat(raw: abs(n), d) }
    var floor: Int { n >= 0 ? n / d : -((-n + d - 1) / d) }

    static prefix func - (a: Rat) -> Rat { Rat(raw: -a.n, a.d) }
    static func + (a: Rat, b: Rat) throws -> Rat {
        let (s, o) = try times(a.n, b.d).addingReportingOverflow(try times(b.n, a.d))
        if o { throw ExactFail() }
        return try Rat(s, try times(a.d, b.d))
    }
    static func - (a: Rat, b: Rat) throws -> Rat { try a + (-b) }
    static func * (a: Rat, b: Rat) throws -> Rat {
        let g = max(1, gcd(abs(a.n), b.d)), h = max(1, gcd(abs(b.n), a.d))
        return try Rat(try times(a.n / g, b.n / h), try times(a.d / h, b.d / g))
    }
    static func / (a: Rat, b: Rat) throws -> Rat { try a * (try Rat(b.d, b.n)) }
    func power(_ k: Int) throws -> Rat {
        var r = Rat.one
        for _ in 0..<abs(k) { r = try r * self }
        return k < 0 ? try Rat(r.d, r.n) : r
    }
}

/// 不能再拆的因子
struct Atom: Hashable {
    indirect enum Kind {
        case prime(Int), pi, x
        case exp(Form), ln(Form)
        /// sin、cos、asin、atan、abs
        case fn(String, Form)
        /// 几项的和（作分母、或在根号里）
        case sum(Form)
    }
    let kind: Kind
    let key: String
    let hasX: Bool

    init(_ k: Kind) {
        kind = k
        switch k {
        case .prime(let p): key = "0\(p)"; hasX = false
        case .pi: key = "1p"; hasX = false
        case .x: key = "2x"; hasX = true
        case .exp(let f): key = "3e(\(f.key))"; hasX = f.hasX
        case .ln(let f): key = "4l(\(f.key))"; hasX = f.hasX
        case .fn(let n, let f): key = "5\(n)(\(f.key))"; hasX = f.hasX
        case .sum(let f): key = "6s(\(f.key))"; hasX = f.hasX
        }
    }
    static let x = Atom(.x), pi = Atom(.pi)
    static func == (a: Atom, b: Atom) -> Bool { a.key == b.key }
    func hash(into h: inout Hasher) { h.combine(key) }

    func value(_ x: Double) -> Double {
        switch kind {
        case .prime(let p): return Double(p)
        case .pi: return .pi
        case .x: return x
        case .exp(let f): return Foundation.exp(f.value(x))
        case .ln(let f): return log(f.value(x))
        case .sum(let f): return f.value(x)
        case .fn(let n, let f):
            let v = f.value(x)
            switch n {
            case "sin": return sin(v)
            case "cos": return cos(v)
            case "asin": return asin(v)
            case "atan": return atan(v)
            default: return Swift.abs(v)
            }
        }
    }
    /// 一定是正数（开方、取对数时可以放心拆开）
    var isPositive: Bool {
        switch kind {
        case .prime, .pi, .exp: return true
        case .fn("abs", _): return true
        case .sum(let f): return !hasX && f.value(0) > 0
        case .ln(let f): return !hasX && f.value(0) > 1
        case .fn: return !hasX && value(0) > 0
        case .x: return false
        }
    }
}

struct Factor: Hashable {
    var a: Atom, e: Rat
}

/// 若干因子的乘积，按因子排好序
struct Mono: Hashable {
    let f: [Factor]
    let key: String
    static let one = Mono([])
    init(_ f: [Factor]) {
        self.f = f
        key = f.map { "\($0.a.key)^\($0.e.n)/\($0.e.d)" }.joined(separator: "*")
    }
    static func == (a: Mono, b: Mono) -> Bool { a.key == b.key }
    func hash(into h: inout Hasher) { h.combine(key) }
    var hasX: Bool { f.contains { $0.a.hasX } }
    func exponent(_ a: Atom) -> Rat { f.first { $0.a == a }?.e ?? .zero }
    /// 带着还没乘开的和式
    var isRaw: Bool { f.contains { if case .sum = $0.a.kind { return $0.e.n >= $0.e.d }; return false } }
    func without(_ a: Atom) -> Mono { Mono(f.filter { $0.a != a }) }
}

struct Term: Hashable {
    var c: Rat, m: Mono
}

struct Form: Hashable {
    let t: [Term]
    let key: String

    private init(sorted t: [Term]) {
        self.t = t
        key = t.map { "\($0.c.n)/\($0.c.d)·\($0.m.key)" }.joined(separator: "+")
    }
    static func == (a: Form, b: Form) -> Bool { a.key == b.key }
    func hash(into h: inout Hasher) { h.combine(key) }

    static let zero = Form(sorted: []), one = Form(.one), x = Form(atom: .x), pi = Form(atom: .pi)
    init(_ c: Rat) { self.init(sorted: c.isZero ? [] : [Term(c: c, m: .one)]) }
    init(_ n: Int) { self.init(Rat(n)) }
    /// 单个因子的乘方，不乘开（用来约分）
    init(_ a: Atom, _ e: Rat) { self.init(sorted: [Term(c: .one, m: Mono([Factor(a: a, e: e)]))]) }
    init(atom: Atom) { self.init(sorted: [Term(c: .one, m: Mono([Factor(a: atom, e: .one)]))]) }
    init(_ t: Term) { self.init(sorted: t.c.isZero ? [] : [t]) }

    /// 合并同类项
    static func collect(_ ts: [Term]) throws -> Form {
        guard ts.count < 6000 else { throw ExactFail() }
        var d: [String: Term] = [:]
        for t in ts { if let o = d[t.m.key] { d[t.m.key]!.c = try o.c + t.c } else { d[t.m.key] = t } }
        let r = d.values.filter { !$0.c.isZero }.sorted { $0.m.key < $1.m.key }
        guard r.count <= 160 else { throw ExactFail() }
        return Form(sorted: r)
    }

    var isZero: Bool { t.isEmpty }
    private var isRaw: Bool { t.count == 1 && t[0].m.isRaw }
    var hasX: Bool { t.contains { $0.m.hasX } }
    var rational: Rat? { t.isEmpty ? .zero : (t.count == 1 && t[0].m.f.isEmpty ? t[0].c : nil) }
    func value(_ x: Double = 0) -> Double {
        t.reduce(0) { s, t in s + t.m.f.reduce(t.c.value) { $0 * Form.real($1.a.value(x), $1.e) } }
    }
    static func real(_ b: Double, _ e: Rat) -> Double {
        if e.isInt { return Foundation.pow(b, Double(e.n)) }
        if e == .half { return b.squareRoot() }
        if b < 0, e.d % 2 == 1 { return (e.n % 2 == 0 ? 1 : -1) * Foundation.pow(-b, e.value) }
        return Foundation.pow(b, e.value)
    }
    /// 化简没认出来的 0（数值上是 0）也算
    var vanishes: Bool { isZero || (!hasX && Swift.abs(value()) < 1e-12) }

    /// 不含 x 的项、含 x 的项
    func split() -> (const: Form, rest: Form) {
        (Form(sorted: t.filter { !$0.m.hasX }), Form(sorted: t.filter { $0.m.hasX }))
    }

    // MARK: 四则运算

    static prefix func - (a: Form) -> Form { Form(sorted: a.t.map { Term(c: -$0.c, m: $0.m) }) }
    static func + (a: Form, b: Form) throws -> Form { a.isZero ? b : b.isZero ? a : try collect(a.t + b.t) }
    static func - (a: Form, b: Form) throws -> Form { try a + (-b) }
    static func * (a: Form, b: Form) throws -> Form {
        if a.isZero || b.isZero { return .zero }
        if let r = a.rational, !b.isRaw { return try b.scaled(r) }
        if let r = b.rational, !a.isRaw { return try a.scaled(r) }
        // (x+1) · (x+1)^(−1) 先约掉，不乘开
        for (s, o) in [(a, b), (b, a)] where o.t.count == 1 && s.t.count > 1 {
            if let k = o.t[0].m.f.firstIndex(where: { if case .sum(let u) = $0.a.kind { return $0.e.n < 0 && u == s }; return false }) {
                var fs = o.t[0].m.f
                fs[k].e = try fs[k].e + .one
                return try product(o.t[0].c, fs)
            }
        }
        guard a.t.count * b.t.count <= 4000 else { throw ExactFail() }
        var out: [Term] = []
        for p in a.t { for q in b.t { out += try times(p, q).t } }
        return try collect(out)
    }
    static func / (a: Form, b: Form) throws -> Form { try a * (try b.pow(-.one)) }
    func scaled(_ r: Rat) throws -> Form {
        if r.isZero { return .zero }
        return Form(sorted: try t.map { Term(c: try $0.c * r, m: $0.m) })
    }

    private static func times(_ p: Term, _ q: Term) throws -> Form {
        try Work.step()
        let c = try p.c * q.c
        if p.m.f.isEmpty, !q.m.isRaw { return Form(Term(c: c, m: q.m)) }
        if q.m.f.isEmpty, !p.m.isRaw { return Form(Term(c: c, m: p.m)) }
        return try product(c, p.m.f + q.m.f)
    }

    /// 整理一串因子：同底的合并，质数的整数次幂并进系数，e 的幂合并指数，和的正整数次幂乘开
    static func product(_ c0: Rat, _ fs: [Factor]) throws -> Form {
        var c = c0
        var exps: [String: Factor] = [:], power = Form.zero
        for f in fs {
            if case .exp(let s) = f.a.kind { power = try power + s.scaled(f.e); continue }
            if let o = exps[f.a.key] { exps[f.a.key]!.e = try o.e + f.e } else { exps[f.a.key] = f }
        }
        var plain: [Factor] = [], extra: [Form] = []
        for f in exps.values.sorted(by: { $0.a.key < $1.a.key }) where !f.e.isZero {
            switch f.a.kind {
            case .prime(let p):
                let k = f.e.floor
                c = try c * Rat(p).power(k)
                let e = try f.e - Rat(k)
                if !e.isZero { plain.append(Factor(a: f.a, e: e)) }
            case .sum(let s):
                let k = f.e.floor
                if k >= 1 {
                    guard k <= 12 else { throw ExactFail() }
                    let e = try f.e - Rat(k)
                    if !e.isZero { plain.append(Factor(a: f.a, e: e)) }
                    for _ in 0..<k { extra.append(s) }
                } else { plain.append(f) }
            case .fn("abs", let s) where f.e.isInt && f.e.n % 2 == 0:
                extra.append(try s.pow(f.e))
            default: plain.append(f)
            }
        }
        if !power.isZero {
            // e^(2·ln 3 + x) → 9·e^x
            var rest: [Term] = []
            for t in power.t {
                if t.m.f.count == 1, t.m.f[0].e == .one, case .ln(let u) = t.m.f[0].a.kind { extra.append(try u.pow(t.c)) } else { rest.append(t) }
            }
            if !rest.isEmpty {
                plain.append(Factor(a: Atom(.exp(Form(sorted: rest))), e: .one))
                plain.sort { $0.a.key < $1.a.key }
            }
        }
        var r = Form(Term(c: c, m: Mono(plain)))
        for e in extra { r = try r * e }
        return r
    }

    // MARK: 乘方

    func pow(_ e: Rat) throws -> Form {
        try Work.enter()
        defer { Work.leave() }
        if e.isZero { return .one }
        if e == .one { return self }
        if isZero { if e.n > 0 { return .zero }; throw ExactFail() }
        if t.count == 1 { return try Form.power(t[0], e) }
        if e.isInt, e.n > 1 {
            guard e.n <= 16 else { throw ExactFail() }
            var r = self
            for _ in 1..<e.n { r = try r * self }
            return r
        }
        if !hasX {
            let v = value()
            guard Swift.abs(v) > 1e-12 else { throw ExactFail() }
            if v < 0, !e.isInt {
                guard e.d % 2 == 1 else { throw ExactFail() }
                let r = try (-self).pow(e)
                return e.n % 2 == 0 ? r : -r
            }
            if v < 0 { let r = try (-self).pow(e); return e.n % 2 == 0 ? r : -r }
            if e == -.one, let r = try rationalized() { return r }
            if e.d == 2, let r = try denested() { return try r.pow(Rat(e.n)) }
        }
        // 提出公因子：(2x+2)^(−1) = ½(x+1)^(−1)
        let (c, m, s) = try primitive(integer: e.isInt)
        if c != .one || !m.f.isEmpty { return try Form.power(Term(c: c, m: m), e) * (try s.pow(e)) }
        if e.d == 2, hasX, let r = try s.perfectRoot() { return try Form.fn("abs", r).pow(Rat(e.n)) }
        return try Form.product(.one, [Factor(a: Atom(.sum(s)), e: e)])
    }

    private static func power(_ t: Term, _ e: Rat) throws -> Form {
        var fs: [Factor] = [], c = Rat.one, extra: [Form] = []
        var sign = 1, base = t.c
        if e.isInt { c = try base.power(e.n) } else {
            if base.n < 0 {
                // 负号留给奇数次的 x：√(−x)；常数则要奇次根
                if t.m.hasX { return try product(.one, [Factor(a: Atom(.sum(Form(t))), e: e)]) }
                guard e.d % 2 == 1 else { throw ExactFail() }
                if e.n % 2 != 0 { sign = -1 }
                base = -base
            }
            for (n, s) in [(base.n, 1), (base.d, -1)] { for (p, k) in try factorize(n) { fs.append(Factor(a: Atom(.prime(p)), e: try e * Rat(s * k))) } }
        }
        for f in t.m.f {
            let k = try f.e * e
            if !e.isInt, !f.a.isPositive, f.e.isInt, f.e.n % 2 == 0, e.d % 2 == 0 {
                extra.append(try fn("abs", Form(atom: f.a)).pow(k))   // √(x²) = |x|
            } else { fs.append(Factor(a: f.a, e: k)) }
        }
        var r = try product(sign < 0 ? -c : c, fs)
        for f in extra { r = try r * f }
        return r
    }

    static func factorize(_ n: Int) throws -> [(Int, Int)] {
        var n = n, out: [(Int, Int)] = [], p = 2
        guard n > 0 else { throw ExactFail() }
        while p * p <= n {
            var k = 0
            while n % p == 0 { n /= p; k += 1 }
            if k > 0 { out.append((p, k)) }
            p += p == 2 ? 1 : 2
            if p > 100_000 { throw ExactFail() }
        }
        if n > 1 { out.append((n, 1)) }
        return out
    }

    /// 写成 c·m·s：c 是有理数，m 是各项的公因子，s 的系数是互质的整数。integer 为 false（开方）时只提正的
    func primitive(integer: Bool) throws -> (Rat, Mono, Form) {
        var g = 0, l = 1
        for t in self.t { g = Rat.gcd(g, Swift.abs(t.c.n)); l = try Rat(l * (t.c.d / Rat.gcd(l, t.c.d))).n; if l > 1_000_000_000 { throw ExactFail() } }
        var c = try Rat(g, l)
        // 首项（x 的最高次）为正；常数在外面已经化成正的了
        if integer, hasX, let lead = t.max(by: { ($0.m.exponent(.x).value, $1.m.key) < ($1.m.exponent(.x).value, $0.m.key) }), lead.c.n < 0 { c = -c }
        var common: [Factor] = []
        for f in t[0].m.f where integer || (f.a.isPositive && !f.a.hasX) {
            if case .prime = f.a.kind { continue }
            var e = f.e
            var all = true
            for o in t.dropFirst() {
                let k = o.m.exponent(f.a)
                if k.isZero || (k.n < 0) != (e.n < 0) { all = false; break }
                if k.value < e.value { e = k }
            }
            if all { common.append(Factor(a: f.a, e: e)) }
        }
        // 没有出现在首项里、但别的项里是负次幂的，通分
        if integer || !hasX {
            for t in self.t { for f in t.m.f where f.e.n < 0 && f.a.hasX && !common.contains(where: { $0.a == f.a }) {
                if case .exp = f.a.kind { continue }
                let e = self.t.map { $0.m.exponent(f.a) }.min { $0.value < $1.value }!
                common.append(Factor(a: f.a, e: e))
            } }
        }
        common.sort { $0.a.key < $1.a.key }
        let m = Mono(common)
        if c == .one, common.isEmpty { return (c, m, self) }
        let inv = try Rat(c.d, c.n)
        let s = try Form(Term(c: inv, m: Mono(common.map { Factor(a: $0.a, e: -$0.e) }))) * self
        return (c, m, s)
    }

    /// 1/(a + b√p + …)：乘共轭，去掉分母里的平方根
    private func rationalized() throws -> Form? {
        var p: Atom?
        for t in self.t { for f in t.m.f {
            guard case .prime = f.a.kind, f.e == .half else { return nil }
            p = p ?? f.a
        } }
        guard let p else { return nil }
        let conj = Form(sorted: t.map { $0.m.exponent(p).isZero ? $0 : Term(c: -$0.c, m: $0.m) })
        let norm = try self * conj
        return try conj * (try norm.pow(-.one))
    }

    /// √(a ± b√c) 能拆开就拆：√(3+2√2) = 1+√2
    private func denested() throws -> Form? {
        guard t.count == 2 else { return nil }
        let a: Form, b: Form
        if t[0].m.f.isEmpty { a = Form(t[0]); b = Form(t[1]) } else { a = Form(t[1]); b = Form(t[0]) }
        guard let ra = a.rational, ra.n > 0, let bb = try (b * b).rational else { return nil }
        let d2 = try ra * ra - bb
        guard d2.n >= 0, let d = try Form(d2).pow(.half).rational else { return nil }
        let p = try Form((ra + d) * .half).pow(.half), q = try Form((ra - d) * .half).pow(.half)
        return b.value() > 0 ? try p + q : try p - q
    }

    /// 二次以上的多项式正好是完全平方时，开方
    private func perfectRoot() throws -> Form? {
        guard let p = try? Poly(self), p.degree >= 2, p.degree % 2 == 0, p.c.allSatisfy({ $0.rational != nil }) else { return nil }
        let n = p.degree / 2
        guard p.c[p.degree].value() > 0, let lead = try p.c[p.degree].pow(.half).rational else { return nil }
        var r = [Rat](repeating: .zero, count: n + 1)
        r[n] = lead
        for k in stride(from: n - 1, through: 0, by: -1) {
            var s = p.c[n + k].rational!
            for i in (k + 1)..<max(n, k + 1) { let j = n + k - i; if j > k, j < n { s = try s - r[i] * r[j] } }
            r[k] = try s / (lead * Rat(2))
        }
        let root = Poly(r.map { Form($0) })
        return try (root * root).form == self ? try root.form : nil
    }

    // MARK: 函数

    static func exp(_ s: Form) throws -> Form { s.isZero ? .one : try product(.one, [Factor(a: Atom(.exp(s)), e: .one)]) }

    static func ln(_ s: Form) throws -> Form {
        if s.isZero { throw ExactFail() }
        if !s.hasX, s.value() <= 0 { throw ExactFail() }
        if s.t.count == 1 {
            let t = s.t[0]
            var out = Form.zero, left: [Factor] = []
            var c = t.c
            for f in t.m.f {
                if case .exp(let u) = f.a.kind { out = try out + u.scaled(f.e) }
                else if case .prime(let p) = f.a.kind { out = try out + Form(atom: Atom(.ln(Form(p)))).scaled(f.e) }
                else if f.a.isPositive || (t.m.f.filter({ !$0.a.isPositive }).count == 1 && c.n > 0 && !(f.e.isInt && f.e.n % 2 == 0)) { out = try out + Form(atom: Atom(.ln(Form(atom: f.a)))).scaled(f.e) }
                else { left.append(f) }
            }
            if left.count == 1, left[0].e.isInt, left[0].e.n % 2 == 0, c.n > 0 {   // ln x² = 2 ln|x|
                out = try out + (try ln(try fn("abs", Form(atom: left[0].a)))).scaled(left[0].e); left = []
            }
            let neg = c.n < 0
            c = c.abs_
            for (n, sg) in [(c.n, 1), (c.d, -1)] { for (p, k) in try factorize(n) { out = try out + Form(atom: Atom(.ln(Form(p)))).scaled(Rat(sg * k)) } }
            if neg || !left.isEmpty { out = try out + Form(atom: Atom(.ln(Form(Term(c: neg ? -.one : .one, m: Mono(left)))))) }
            return out
        }
        if !s.hasX {
            // ln(√2−1) = −ln(√2+1)
            if s.t.contains(where: { $0.c.n < 0 }), let r = try? s.pow(-.one), r.t.count == s.t.count, r.t.allSatisfy({ $0.c.n > 0 }) { return -(try ln(r)) }
            // ln(2+√2) = ½ln 2 + ln(1+√2)
            func size(_ f: Form) -> Double { f.t.reduce(0) { $0 + $1.c.abs_.value + Double($1.c.d - 1) * 100 } }
            for t in s.t { for f in t.m.f where f.e == .half {
                guard case .prime = f.a.kind, let r = try? s * Form(f.a, -.half), size(r) < size(s) else { continue }
                return try ln(Form(atom: f.a)).scaled(.half) + ln(r)
            } }
            let (c, m, p) = try s.primitive(integer: false)
            if c != .one || !m.f.isEmpty { return try ln(Form(Term(c: c, m: m))) + (try ln(p)) }
        }
        return Form(atom: Atom(.ln(s)))
    }

    /// 把 u 拆成 q·π + 其余
    private func piPart() -> (Rat, Form)? {
        guard let k = t.firstIndex(where: { $0.m.f.count == 1 && $0.m.f[0].a == .pi && $0.m.f[0].e == .one }) else { return nil }
        var r = t
        r.remove(at: k)
        return (t[k].c, Form(sorted: r))
    }
    var isNegativeLead: Bool { (t.first { $0.m.hasX } ?? t.first).map { $0.c.n < 0 } ?? false }

    static func fn(_ name: String, _ u: Form) throws -> Form {
        try Work.enter()
        defer { Work.leave() }
        func atom(_ n: String, _ u: Form) -> Form { Form(atom: Atom(.fn(n, u))) }
        switch name {
        case "sin", "cos":
            let isSin = name == "sin"
            if u.isZero { return isSin ? .zero : .one }
            if let (q, rest) = u.piPart() {
                if rest.isZero { return try angle(q, sin: isSin) }
                // 加上 π/2 的整数倍：诱导公式
                let k = try (q * Rat(2)).floor
                if k != 0, try q * Rat(2) == Rat(k) {
                    let m = ((k % 4) + 4) % 4, flip = m % 2 == 1
                    let r = try fn(flip ? (isSin ? "cos" : "sin") : name, rest)
                    return (isSin ? m >= 2 : (m == 1 || m == 2)) ? -r : r
                }
            }
            if u.isNegativeLead { let r = try fn(name, -u); return isSin ? -r : r }
            // sin(arctan t)、sin(α+β)
            func inverse(_ t: Term) -> Bool { t.m.f.count == 1 && t.m.f[0].e == .one && t.c.isInt && { if case .fn(let n, _) = t.m.f[0].a.kind { return n == "asin" || n == "atan" }; return false }() }
            if let k = u.t.firstIndex(where: inverse), case .fn(let n, let v) = u.t[k].m.f[0].a.kind {
                let one = Form(atom: u.t[k].m.f[0].a), rest = try u - one
                let r = try (n == "asin" ? Form.one - v * v : Form.one + v * v).pow(n == "asin" ? .half : -.half)
                let s = n == "asin" ? v : try v * r
                if rest.isZero { return isSin ? s : r }
                guard u.t[k].c.n > 0, u.t[k].c.n <= 6 else { return atom(name, u) }
                let a = try fn("sin", rest), b = try fn("cos", rest)
                return isSin ? try s * b + r * a : try r * b - s * a
            }
            return atom(name, u)
        case "asin", "atan":
            if u.isZero { return .zero }
            if !u.hasX {
                let v = u.value()
                if name == "asin", Swift.abs(v) > 1 + 1e-12 { throw ExactFail() }
                let a = (name == "asin" ? asin(max(-1, min(1, v))) : atan(v)) / .pi
                for d in [1, 2, 3, 4, 5, 6, 8, 10, 12, 24] where Swift.abs(a * Double(d) - (a * Double(d)).rounded()) < 1e-13 * Double(d) {
                    return try pi.scaled(try Rat(Int((a * Double(d)).rounded()), d))
                }
                // arctan 的参数大于 1 又是分数形式的，不改写
            }
            if u.hasX ? u.isNegativeLead : u.value() < 0 { return -(atom(name, -u)) }
            return atom(name, u)
        case "abs":
            if u.isZero { return .zero }
            if !u.hasX { return u.value() < 0 ? -u : u }
            if u.t.count == 1 {
                var r = Form(u.t[0].c.abs_)
                for f in u.t[0].m.f { r = try r * (f.a.isPositive || (f.e.isInt && f.e.n % 2 == 0) ? product(.one, [f]) : product(.one, [Factor(a: Atom(.fn("abs", Form(atom: f.a))), e: f.e)])) }
                return r
            }
            return atom(name, u.isNegativeLead ? -u : u)
        case "tan": return try fn("sin", u) / (try fn("cos", u))
        default: throw ExactFail()
        }
    }

    /// 特殊角的正弦、余弦（q·π）
    private static func angle(_ q: Rat, sin isSin: Bool) throws -> Form {
        // 化到正弦、[0, 1/2]
        var a = isSin ? q : try .half - q
        a = try a - Rat(2 * (try a * .half).floor)
        var neg = false
        if a.value >= 1 { a = try a - .one; neg = true }
        if a.value > 0.5 { a = try .one - a }
        func root(_ n: Int) throws -> Form { try Form(n).pow(.half) }
        let r: Form
        switch (a.n, a.d) {
        case (0, _): r = .zero
        case (1, 2): r = .one
        case (1, 6): r = Form(.half)
        case (1, 4): r = try root(2).scaled(.half)
        case (1, 3): r = try root(3).scaled(.half)
        case (1, 12): r = try (root(6) - root(2)).scaled(Rat(1, 4))
        case (5, 12): r = try (root(6) + root(2)).scaled(Rat(1, 4))
        case (1, 8): r = try (Form(2) - root(2)).pow(.half).scaled(.half)
        case (3, 8): r = try (Form(2) + root(2)).pow(.half).scaled(.half)
        default:
            // 不是特殊角：写成锐角的正弦或余弦
            let s = a.value < 0.25
            r = Form(atom: Atom(.fn(s == isSin ? (isSin ? "sin" : "cos") : (isSin ? "cos" : "sin"), try pi.scaled(s == isSin ? (isSin ? a : .half - a) : (isSin ? .half - a : a)))))
        }
        return neg ? -r : r
    }

    // MARK: 代入、求导

    /// 每个因子各自换掉，再乘回去
    func map(_ f: (Atom) throws -> Form?) throws -> Form {
        var out = Form.zero
        for t in self.t {
            var r = Form(t.c)
            for g in t.m.f {
                if g.a.hasX, let n = try f(g.a) { r = try r * n.pow(g.e) } else { r = try r * Form.product(.one, [g]) }
            }
            out = try out + r
        }
        return out
    }
    /// x 换成 v
    func substituting(_ v: Form) throws -> Form {
        try map { a in
            switch a.kind {
            case .x: return v
            case .exp(let f): return try Form.exp(f.substituting(v))
            case .ln(let f): return try Form.ln(f.substituting(v))
            case .fn(let n, let f): return try Form.fn(n, f.substituting(v))
            case .sum(let f): return try f.substituting(v)
            default: return nil
            }
        }
    }

    func derivative() throws -> Form {
        var out = Form.zero
        for t in self.t {
            for (k, g) in t.m.f.enumerated() where g.a.hasX {
                var rest = t.m.f
                rest[k].e = try g.e - .one
                out = try out + Form.product(try t.c * g.e, rest.filter { !$0.e.isZero }) * Form.derivative(g.a)
            }
        }
        return out
    }
    private static func derivative(_ a: Atom) throws -> Form {
        switch a.kind {
        case .x: return .one
        case .exp(let f): return try f.derivative() * Form(atom: a)
        case .ln(let f):
            if f.t.count == 1, f.t[0].m.f.count == 1, case .fn("abs", let u) = f.t[0].m.f[0].a.kind { return try u.derivative() / u }
            // ln(x + √(x²+1))：乘共轭，根号才约得掉
            let roots = f.t.flatMap { $0.m.f }.filter { if case .sum = $0.a.kind { return $0.e == .half }; return false }
            if let r = roots.first {
                let conj = try Form.collect(f.t.map { $0.m.exponent(r.a).isZero ? $0 : Term(c: -$0.c, m: $0.m) })
                let norm = try f * conj
                if norm.t.count == 1 { return try f.derivative() * conj / norm }
            }
            return try f.derivative() / f
        case .sum(let f): return try f.derivative()
        case .fn(let n, let f):
            let d = try f.derivative()
            switch n {
            case "sin": return try d * fn("cos", f)
            case "cos": return try -(d * fn("sin", f))
            case "asin": return try d * (Form.one - f * f).pow(-.half)
            case "atan": return try d * (Form.one + f * f).pow(-.one)
            default: return try d * f / Form(atom: a)
            }
        default: return .zero
        }
    }

    // MARK: 从表达式来

    static func from(_ e: Expr, _ vars: [String: Double]) throws -> Form {
        func go(_ e: Expr) throws -> Form { try from(e, vars) }
        switch e {
        case .integral: throw ExactFail()
        case .number(let v): return Form(try number(v))
        case .variable(let n):
            switch n {
            case "x": return .x
            case "pi", "π": return .pi
            case "e": return try exp(.one)
            default: guard let v = vars[n] else { throw ExactFail() }; return Form(try number(v))
            }
        case .negate(let a): return -(try go(a))
        case .binary(let op, let a, let b):
            if op == "^", case .call(let f, let args) = a, args.count == 1, !ExprParser.isBuiltinFunction(f) {
                return try go(.variable(f)) * (try power(try go(args[0]), try go(b)))
            }
            let l = try go(a), r = try go(b)
            switch op {
            case "+": return try l + r
            case "-": return try l - r
            case "*": return try l * r
            case "/": return try l / r
            case "^": return try power(l, r)
            default: throw ExactFail()
            }
        case .call(let f, let args):
            if args.count == 1, !ExprParser.isBuiltinFunction(f) || f == "x" { return try go(.variable(f)) * go(args[0]) }
            let a = try args.map(go)
            if a.count == 2 {
                switch f {
                case "log": return try ln(a[1]) / ln(a[0])
                case "root": guard let n = a[0].rational, n.isInt else { throw ExactFail() }; return try a[1].pow(try Rat(1, n.n))
                default: throw ExactFail()
                }
            }
            guard a.count == 1 else { throw ExactFail() }
            let u = a[0]
            switch f {
            case "sin", "cos", "tan", "abs": return try fn(f, u)
            case "cot": return try fn("cos", u) / fn("sin", u)
            case "sec": return try fn("cos", u).pow(-.one)
            case "csc": return try fn("sin", u).pow(-.one)
            case "asin", "arcsin": return try fn("asin", u)
            case "acos", "arccos": return try pi.scaled(.half) - fn("asin", u)
            case "atan", "arctan": return try fn("atan", u)
            case "sinh": return try (exp(u) - exp(-u)).scaled(.half)
            case "cosh": return try (exp(u) + exp(-u)).scaled(.half)
            case "tanh": return try (exp(u) - exp(-u)) / (exp(u) + exp(-u))
            case "sqrt": return try u.pow(.half)
            case "cbrt": return try u.pow(try Rat(1, 3))
            case "ln": return try ln(u)
            case "lg", "log": return try ln(u) / ln(Form(10))
            case "exp": return try exp(u)
            default: throw ExactFail()
            }
        }
    }
    static func power(_ b: Form, _ e: Form) throws -> Form {
        if let r = e.rational { return try b.pow(r) }
        if b.isZero { throw ExactFail() }
        return try exp(e * ln(b))
    }
    /// 整数、有限小数和分母不大的分数；别的小数没有精确值
    static func number(_ v: Double) throws -> Rat {
        guard v.isFinite else { throw ExactFail() }
        if v == v.rounded(), Swift.abs(v) < Swift.min(1e12, Double(Int.max / 2)) { return Rat(Int(v)) }
        guard let (p, q) = ExactValue.rational(v, maxDen: 10000, tol: 1e-12 * max(1, Swift.abs(v))) else { throw ExactFail() }
        return try Rat(p, q)
    }
}

/// 算得太久就放弃（界面上是当场算的）
enum Work {
    nonisolated(unsafe) private static var left = 0
    private static let lock = NSLock()
    static func step() throws {
        left -= 1
        if left < 0 { throw ExactFail() }
    }
    /// 递归的层数也有上限，免得把栈用光
    nonisolated(unsafe) private static var depth = 0
    static func enter() throws {
        depth += 1
        if depth > 48 { depth -= 1; throw ExactFail() }
        left -= 1
        if left < 0 { depth -= 1; throw ExactFail() }
    }
    static func leave() { depth -= 1 }
    static func run<T>(_ budget: Int, _ f: () throws -> T) -> T? {
        lock.lock()
        defer { lock.unlock() }
        left = budget
        depth = 0
        return try? f()
    }
}

/// x 的多项式，系数是不含 x 的式子；c[k] 是 x^k 的系数
struct Poly {
    var c: [Form]
    init(_ c: [Form]) {
        var c = c
        while let l = c.last, l.vanishes { c.removeLast() }
        self.c = c
    }
    init(_ f: Form) throws {
        var c: [Form] = []
        for t in f.t {
            let e = t.m.exponent(.x), rest = t.m.without(.x)
            guard e.isInt, e.n >= 0, e.n <= 40, !rest.hasX else { throw ExactFail() }
            while c.count <= e.n { c.append(.zero) }
            c[e.n] = try c[e.n] + Form(Term(c: t.c, m: rest))
        }
        self.init(c)
    }
    var degree: Int { c.count - 1 }
    var isZero: Bool { c.isEmpty }
    var form: Form {
        get throws {
            var r = Form.zero
            for (k, a) in c.enumerated() { r = try r + a * (k == 0 ? .one : Form.x.pow(Rat(k))) }
            return r
        }
    }
    static func * (a: Poly, b: Poly) throws -> Poly {
        if a.isZero || b.isZero { return Poly([]) }
        var r = [Form](repeating: .zero, count: a.c.count + b.c.count - 1)
        for (i, p) in a.c.enumerated() { for (j, q) in b.c.enumerated() { r[i + j] = try r[i + j] + p * q } }
        return Poly(r)
    }
    static func + (a: Poly, b: Poly) throws -> Poly {
var r = a.c
        for (k, q) in b.c.enumerated() { if k < r.count { r[k] = try r[k] + q } else { r.append(q) } }
        return Poly(r)
    }
    func scaled(_ k: Form) throws -> Poly { Poly(try c.map { try $0 * k }) }
    func divided(by d: Poly) throws -> (q: Poly, r: Poly) {
        guard !d.isZero else { throw ExactFail() }
        guard degree >= d.degree else { return (Poly([]), self) }
        var r = c, q = [Form](repeating: .zero, count: degree - d.degree + 1)
        let inv = try d.c[d.degree].pow(-.one)
        for k in stride(from: degree - d.degree, through: 0, by: -1) {
            let a = try r[k + d.degree] * inv
            q[k] = a
            if a.isZero { continue }
            for j in 0...d.degree { r[k + j] = try r[k + j] - a * d.c[j] }
        }
        return (Poly(q), Poly(Array(r.prefix(d.degree))))
    }
    var monic: Poly {
        get throws {
            let i = try c[degree].pow(-.one)
            return Poly(try c.dropLast().map { try $0 * i } + [.one])
        }
    }
    var derivative: Poly { get throws { Poly(try c.enumerated().dropFirst().map { try $0.element.scaled(Rat($0.offset)) }) } }
    var values: [Double] { c.map { $0.value() } }
    var isRational: Bool { c.allSatisfy { $0.rational != nil } }
}
