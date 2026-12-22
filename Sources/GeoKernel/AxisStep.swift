import Foundation

/// 坐标轴的刻度间距，由精确内核算每个刻度的写法。
/// 间距按输入的式子保存（113/335、1+\sqrt{2}、\ln 2），第 i 个刻度就是 i 乘这个式子再化简；
/// 只有小数的（旧文件、拖出来的）从数值认 p/q·c（c 为 1、π、e、√n）。认不出来的才写小数。
public final class AxisStep: @unchecked Sendable {
    private let form: Form
    /// 输入框里的写法
    public let text: String
    /// 构造脚本里的写法
    public let script: String
    /// 各项系数分母的最小公倍数：隔这么多个就没有分母了
    public let q: Int
    private let lock = NSLock()
    private var written: [Int: String] = [:]

    private init?(_ f: Form, text: String, script: String) {
        guard !f.isZero, !f.hasX, Work.run(20_000, { try f.latex() }) != nil else { return nil }
        form = f
        self.text = text
        self.script = script
        q = f.t.reduce(1) { m, t in m > 1_000_000 ? m : m / Rat.gcd(m, t.c.d) * t.c.d }
    }

    /// 含 π、e、根号、对数（这样的间距只对一根轴有意义）
    public var irrational: Bool { form.rational == nil }

    /// 第 i 个刻度的写法（LaTeX）：\frac{\pi}{2}、2e、-\frac{226}{335}、2+2\sqrt{2}；写不出来为 nil
    public func latex(_ i: Int) -> String? {
        lock.lock()
        defer { lock.unlock() }
        if let hit = written[i] { return hit }
        guard let s = Work.run(20_000, { try form.scaled(Rat(i)).latex() }) else { return nil }
        if written.count > 5000 { written.removeAll() }
        written[i] = s
        return s
    }

    /// 第 k 个刻度作为一格时，每隔几格写一个数字：先 2 个，再凑掉分母（π/3 → 2π/3 → π → 2π……）
    public static func skips(_ q: Int) -> [Int] {
        var out: Set<Int> = [1, 2]
        if q <= 12 { out.formUnion((1...max(q, 1)).filter { q % $0 == 0 }) }
        else { for m in [5, 10, 20, 50, 100, 200, 500, 1000] where m < q { out.insert(m) } }
        var m = q
        while m <= 100_000_000 { out.formUnion([m, 2 * m, 5 * m]); m *= 10 }
        return out.sorted()
    }

    // MARK: 从间距来

    private static let cacheLock = NSLock()
    nonisolated(unsafe) private static var cache: [String: AxisStep?] = [:]

    /// value 为间距的数值，source 为输入的式子（没有或和数值对不上时只看数值）。
    /// 写成小数的、没有精确写法的为 nil，刻度写小数
    public static func of(_ value: Double, _ source: String) -> AxisStep? {
        guard value > 0, value.isFinite, value < 1e9 else { return nil }
        let key = "\(value)|\(source)"
        cacheLock.lock()
        if let hit = cache[key] { cacheLock.unlock(); return hit }
        cacheLock.unlock()
        let r = typed(value, source) ?? recognized(value)
        cacheLock.lock()
        if cache.count > 500 { cache.removeAll() }
        cache[key] = .some(r)
        cacheLock.unlock()
        return r
    }

    /// 要不要记下输入的式子：直接写的数不用记，含滑块的只取当时的值
    public static func source(_ typed: String) -> String {
        let t = typed.trimmingCharacters(in: .whitespacesAndNewlines)
        guard Double(t) == nil, let e = try? ExprParser.parse(t), (try? e.evaluate(EvalContext(variables: [:]))) != nil else { return "" }
        return t
    }

    private static func typed(_ v: Double, _ source: String) -> AxisStep? {
        guard !source.isEmpty, let e = try? ExprParser.parse(source),
              let x = try? e.evaluate(EvalContext(variables: [:])), abs(x - v) <= 1e-12 * v,
              let f = Work.run(20_000, { try Form.from(e, [:]) }), abs(f.value() - v) <= 1e-9 * v else { return nil }
        let bare = source.allSatisfy { $0.isASCII && ($0.isLetter || $0.isNumber || "+-*/.()^".contains($0)) }
        return AxisStep(f, text: source, script: bare ? source : ConstructionScript.quote(source))
    }

    private static func recognized(_ v: Double) -> AxisStep? {
        if decimals(v) != nil { return nil }
        func ratio(_ c: Double, _ maxQ: Int) -> Rat? {
            for q in 1...maxQ {
                let x = v / c * Double(q), n = x.rounded()
                if n >= 1, n < 1e6, abs(x - n) <= 1e-11 * n { return try? Rat(Int(n), q) }
            }
            return nil
        }
        func make(_ r: Rat, _ c: Form, _ t: String, _ s: String) -> AxisStep? {
            guard let f = try? c.scaled(r) else { return nil }
            func plain(_ c: String, _ times: String) -> String { (c.isEmpty ? "\(r.n)" : r.n == 1 ? c : "\(r.n)\(times)\(c)") + (r.d == 1 ? "" : "/\(r.d)") }
            return AxisStep(f, text: plain(t, ""), script: plain(s, "*"))
        }
        if let r = ratio(1, 99) { return make(r, .one, "", "") }
        if let r = ratio(.pi, 36) { return make(r, .pi, "π", "pi") }
        if let r = ratio(M_E, 12), let e = try? Form.exp(.one) { return make(r, e, "e", "e") }
        for n in [2, 3, 5, 6, 7, 10, 11, 13, 14, 15, 17, 19] {
            if let r = ratio(Double(n).squareRoot(), 12), let c = Work.run(1000, { try Form(n).pow(.half) }) { return make(r, c, "\\sqrt{\(n)}", "sqrt(\(n))") }
        }
        return nil
    }

    // MARK: 小数

    /// 写得完的小数有几位（最多 10 位）；写不完为 nil
    static func decimals(_ v: Double) -> Int? {
        var t = abs(v)
        for d in 0...10 {
            if abs(t - t.rounded()) <= 1e-12 * max(t, 1e-3), t == 0 || t.rounded() >= 1 { return d }
            t *= 10
        }
        return nil
    }
    /// 间距为 step 时刻度要写几位小数，相邻的才分得开、不走样
    public static func places(_ step: Double) -> Int { decimals(step) ?? min(12, max(4, Int(ceil(-log10(step))) + 3)) }

    /// 间距在输入框里的写法，0 为空（自动）
    public static func fieldText(_ v: Double, _ source: String) -> String {
        v > 0 ? of(v, source)?.text ?? AxesLayoutFormat.format(v, decimals: places(v)) : ""
    }

    /// 只写了横轴间距时纵轴要不要一样：1、0.5、1/3 两根轴一样；π、e 只用在横轴，纵轴自动
    static func sharedWithY(_ x: Double, _ source: String) -> Bool { of(x, source)?.irrational != true }
}

extension AxesSpec {
    /// 两根轴的刻度间距（极坐标时纵轴也用横轴的）；nil 表示写小数或自动
    public var xExact: AxisStep? { AxisStep.of(tickStep, tickText) }
    public var yExact: AxisStep? { polar ? xExact : AxisStep.of(yTickStep, yTickText) }

    /// 设间距：数值和输入的式子一起改
    public mutating func setStep(axis: Int, _ v: Double, _ source: String) {
        if axis == 0 { (tickStep, tickText) = (v, source) } else { (yTickStep, yTickText) = (v, source) }
    }
    /// 没有单独写纵轴间距时：旧文件、脚本都按这个换算
    mutating func implyY() {
        if AxisStep.sharedWithY(tickStep, tickText) { (yTickStep, yTickText) = (tickStep, tickText) } else { (yTickStep, yTickText) = (0, "") }
    }
}
