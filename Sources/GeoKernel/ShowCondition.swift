import Foundation

/// 按条件显示：条件成立时才画出来，例如 a > 1、0 < k ≤ 3 且 dist(A,B) < 2。
/// 条件算出来的结果直接写进图形的 hidden，所以选中、吸附、导出都不用另外管它；off 记着“是条件让它隐藏的”，
/// 条件重新成立时只还原这一种，用户自己隐藏的不动
public struct ShowCondition: Codable, Equatable, Sendable {
    public var text: String
    public var off = false
    public init(_ text: String, off: Bool = false) { self.text = text; self.off = off }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        text = try c.decode(String.self, forKey: .text)
        off = try c.decodeIfPresent(Bool.self, forKey: .off) ?? false
    }

    /// 几个“且”用“或”连起来；每一项是一串连着的比较（0 < a ≤ 3）
    struct Chain { var sides: [String]; var ops: [Character] }

    /// 读过的条件（拖动时每一帧都要用）
    nonisolated(unsafe) private static var cache: [String: [[Chain]]] = [:]
    private static let lock = NSLock()

    /// 读条件；写得不对时说明原因
    static func parse(_ text: String) throws -> [[Chain]] {
        lock.lock()
        let hit = cache[text]
        lock.unlock()
        if let hit { return hit }
        let r = try read(text)
        lock.lock()
        if cache.count > 500 { cache.removeAll() }
        cache[text] = r
        lock.unlock()
        return r
    }

    private static func read(_ text: String) throws -> [[Chain]] {
        var s = text
        for (a, b) in [("\\leqslant", "≤"), ("\\geqslant", "≥"), ("\\leq", "≤"), ("\\geq", "≥"), ("\\neq", "≠"), ("\\land", "且"), ("\\lor", "或"), ("\\lt", "<"), ("\\gt", ">"),
                       ("<=", "≤"), (">=", "≥"), ("!=", "≠"), ("==", "="), ("&&", "且"), ("||", "或"), ("并且", "且"), ("或者", "或"), (" and ", " 且 "), (" or ", " 或 "), ("，", ",")] {
            s = s.replacingOccurrences(of: a, with: b)
        }
        for (a, b) in [("\\le", "≤"), ("\\ge", "≥"), ("\\ne", "≠")] { s = command(s, a, b) }
        func split(_ s: String, _ by: Set<Character>) -> (parts: [String], ops: [Character]) {
            var parts = [""], ops: [Character] = [], depth = 0
            for ch in s {
                if "([{".contains(ch) { depth += 1 }
                if ")]}".contains(ch) { depth -= 1 }
                if depth == 0, by.contains(ch) { parts.append(""); ops.append(ch) } else { parts[parts.count - 1].append(ch) }
            }
            return (parts.map { $0.trimmingCharacters(in: .whitespaces) }, ops)
        }
        guard !s.trimmingCharacters(in: .whitespaces).isEmpty else { throw ExprError("还没有写条件") }
        return try split(s, ["或"]).parts.map { any in
            try split(any, ["且", ","]).parts.map { part in
                let (sides, ops) = split(part, ["<", ">", "≤", "≥", "=", "≠"])
                guard !ops.isEmpty else { throw ExprError("条件里要有 <、>、≤、≥、= 或 ≠，例如 a > 1") }
                for x in sides {
                    guard !x.isEmpty else { throw ExprError("比较的一边还没有写") }
                    _ = try ExprParser.parse(x)
                }
                return Chain(sides: sides, ops: ops)
            }
        }
    }
    /// 换 \le 这样的命令，不碰 \left
    private static func command(_ s: String, _ name: String, _ to: String) -> String {
        let parts = s.components(separatedBy: name)
        var out = parts[0]
        for p in parts.dropFirst() { out += (p.first?.isLetter == true ? name : to) + p }
        return out
    }

    /// 条件里的各个式子（写错的为空）
    static func sides(_ text: String) -> [String] { ((try? parse(text)) ?? []).flatMap { $0.flatMap(\.sides) } }

    /// 条件用不了的原因（写法不对、没有这个名字）；能用时为 nil
    public static func problem(_ text: String, in context: EvalContext) -> String? {
        do { _ = try holds(text, in: context); return nil } catch { return (error as? ExprError)?.message ?? "条件写得不对" }
    }

    /// 现在成不成立
    public static func holds(_ text: String, in context: EvalContext) throws -> Bool {
        let any = try parse(text)
        let sides = any.flatMap { $0.flatMap(\.sides) }
        if let why = context.referenceProblem(in: sides) { throw ExprError(why) }
        var ctx = context
        ctx.variables = context.variables(for: sides)
        func value(_ s: String) throws -> Double {
            let v = try DynamicText.cachedParse(s).evaluate(ctx)
            guard v.isFinite else { throw ExprError("\(s) 现在没有值") }
            return v
        }
        // 先把每一项都算一遍：写错的名字不会因为前面已经成立而漏掉
        return try any.map { all in
            try all.map { c in
                let v = try c.sides.map(value)
                return c.ops.indices.map { i in
                    let l = v[i], r = v[i + 1], same = abs(l - r) <= 1e-9 * max(1, abs(l), abs(r))
                    switch c.ops[i] {
                    case "<": return l < r && !same
                    case ">": return l > r && !same
                    case "≤": return l < r || same
                    case "≥": return l > r || same
                    case "≠": return !same
                    default: return same
                    }
                }.allSatisfy { $0 }
            }.allSatisfy { $0 }
        }.contains(true)
    }
}

extension GeoObject {
    /// 改写条件里的式子（改名时用）
    mutating func mapCondition(_ f: (String) -> String) { if let t = showWhen?.text { showWhen?.text = f(t) } }
}

extension Sketch {
    /// 按条件把图形显示或隐藏。算不出来的条件（名字写错、图形被删了）当作成立，免得图形不见了找不到
    public mutating func settleConditions() {
        let mine = objects.indices.filter { objects[$0].showWhen != nil }
        guard !mine.isEmpty else { return }
        // 只算条件用得到的那几个图形
        let used = Set(mine.flatMap { namedParents(in: ShowCondition.sides(objects[$0].showWhen!.text)) })
        let part = Sketch(objects: objects.filter { $0.kind == .slider } + extract(used).filter { $0.kind != .slider })
        let ctx = EvalContext.of(part, result: Solver.solve(part))
        var known: [String: Bool] = [:]
        for i in mine {
            let text = objects[i].showWhen!.text
            let on = known[text] ?? (try? ShowCondition.holds(text, in: ctx)) ?? true
            known[text] = on
            if on, objects[i].showWhen!.off { objects[i].hidden = false; objects[i].showWhen!.off = false }
            else if !on, !objects[i].hidden { objects[i].hidden = true; objects[i].showWhen!.off = true }
        }
    }

    /// 设条件；nil 去掉条件（因为条件而隐藏的重新显示）
    public mutating func setCondition(_ text: String?, for id: UUID) {
        guard var o = self[id] else { return }
        if o.showWhen?.off == true { o.hidden = false }
        o.showWhen = text.map { ShowCondition($0) }
        self[id] = o
        settleConditions()
    }
}
