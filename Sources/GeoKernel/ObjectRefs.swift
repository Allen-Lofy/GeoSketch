import Foundation

// 式子里按名字用到别的图形：x(A)、y(A)（也可以写 x_A）、dist(A,B)、area(poly1)……，以及角的名字。
// 求值时把用到的几个量按 "x(A)" 这样的键放进变量表，曲线、分段函数、隐函数就都能用，不必各自去查画板。

extension Expr {
    /// 参数是图形名字的度量函数
    static let measureFunctions: Set<String> = [
        "x", "y", "len", "dist", "angle", "signedAngle", "directedAngle", "area", "perimeter", "slope", "radius", "len3d", "angle3d",
    ]

    /// x(A)、dist(A,B) 这样的度量：变量表里的键，和用到的名字。x(k)（k 是滑块）写法相同，要看画板上 k 是什么
    var measure: (key: String, function: String, names: [String])? {
        guard case .call(let f, let args) = self, Self.measureFunctions.contains(f), !args.isEmpty else { return nil }
        var names: [String] = []
        for a in args { guard case .variable(let n) = a else { return nil }; names.append(n) }
        if f == "x" || f == "y", names.count != 1 { return nil }
        return (f + "(" + names.joined(separator: ",") + ")", f, names)
    }

    /// 把度量换掉；f 返回 nil 的保持原样
    func mappingMeasures(_ f: (_ key: String, _ function: String, _ names: [String]) -> Expr?) -> Expr {
        if let m = measure, let e = f(m.key, m.function, m.names) { return e }
        switch self {
        case .number, .variable: return self
        case .negate(let a): return .negate(a.mappingMeasures(f))
        case .binary(let op, let a, let b): return .binary(op, a.mappingMeasures(f), b.mappingMeasures(f))
        case .call(let n, let args): return .call(n, args.map { $0.mappingMeasures(f) })
        case .integral(let v, let a, let b, let body):
            return .integral(variable: v, lower: a.mappingMeasures(f), upper: b.mappingMeasures(f), body: body.mappingMeasures(f))
        }
    }

    /// 变量表里有的度量换成数（求导、化简时就是常数）
    func bindingMeasures(_ vars: [String: Double]) -> Expr {
        mappingMeasures { key, _, _ in vars[key].map { .number($0) } }
    }

    var hasIntegral: Bool {
        switch self {
        case .integral: return true
        case .number, .variable: return false
        case .negate(let a): return a.hasIntegral
        case .binary(_, let a, let b): return a.hasIntegral || b.hasIntegral
        case .call(_, let args): return args.contains(where: \.hasIntegral)
        }
    }

    /// 要靠画板上的滑块、图形才算得出来（不是一个固定的数）
    public var dependsOnBoard: Bool { (try? evaluate(EvalContext())) == nil }

    /// 式子里的名字是不是都有值（自变量取什么都行）。含定积分的不试算，太慢
    func resolves(_ independent: String, _ vars: [String: Double]) -> Bool {
        if hasIntegral { return true }
        var v = vars
        v[independent] = 0.5
        return (try? evaluate(EvalContext(variables: v))) != nil
    }
}

/// 一段式子用到的名字（按式子的文字缓存：拖动时每一帧都要查）
struct ObjectRefs {
    var measures: [(key: String, function: String, names: [String], expr: Expr)] = []
    /// 单独出现的名字：滑块、角，或 x_A 这样的坐标
    var variables: Set<String> = []

    nonisolated(unsafe) private static var cache: [String: ObjectRefs] = [:]
    private static let lock = NSLock()

    static func of(_ source: String) -> ObjectRefs {
        lock.lock()
        let hit = cache[source]
        lock.unlock()
        if let hit { return hit }
        var r = ObjectRefs()
        for part in source.replacingOccurrences(of: "θ", with: " theta ").split(separator: "=") {
            guard let e = try? DynamicText.cachedParse(String(part)) else { continue }
            r.variables.formUnion(e.variableLetters)
            _ = e.mappingMeasures { key, f, names in
                if !r.measures.contains(where: { $0.key == key }) { r.measures.append((key, f, names, .call(f, names.map { .variable($0) }))) }
                return nil
            }
        }
        lock.lock()
        if cache.count > 2000 { cache.removeAll() }
        cache[source] = r
        lock.unlock()
        return r
    }

    /// x_A、y_A：哪个坐标、哪个点
    static func subscripted(_ name: String) -> (axis: Character, point: String)? {
        guard name.count > 2, let a = name.first, a == "x" || a == "y", name.dropFirst().first == "_" else { return nil }
        return (a, String(name.dropFirst(2)))
    }
}

extension EvalContext {
    /// 变量表，加上这些式子用到的坐标、长度等。算不出来的（点不存在、没有定义）不放进去
    public func variables(for sources: [String]) -> [String: Double] {
        var v = variables
        for s in sources {
            let r = ObjectRefs.of(s)
            for m in r.measures where v[m.key] == nil {
                // x(k)、k 是滑块时是乘法
                if m.function == "x" || m.function == "y", object(m.names[0])?.asPoint == nil { continue }
                if let d = try? m.expr.evaluate(self), d.isFinite { v[m.key] = d }
            }
            for n in r.variables where v[n] == nil {
                if let c = ObjectRefs.subscripted(n), let p = object(c.point)?.asPoint { v[n] = c.axis == "x" ? p.x : p.y }
            }
        }
        return v
    }
}

extension EvalContext {
    /// 式子里用到的坐标、长度等有算不出来的：说明原因（没有这个图形、种类不对）
    public func referenceProblem(in sources: [String]) -> String? {
        for s in sources {
            let r = ObjectRefs.of(s)
            for m in r.measures {
                let coordinate = m.function == "x" || m.function == "y"
                // x(k) 是 x 乘 k，小写的交给“创建滑块”去提示
                if coordinate, m.names[0].first?.isUppercase != true || variables[m.names[0]] != nil { continue }
                for n in m.names where object(n) == nil && space(n) == nil { return "画板上没有叫 \(n) 的\(coordinate ? "点" : "图形")" }
                do {
                    if coordinate, object(m.names[0])?.asPoint == nil { return "\(m.names[0]) 不是点，没有坐标" }
                    if try !m.expr.evaluate(self).isFinite { return "\(m.key) 现在没有值" }
                } catch { return (error as? ExprError)?.message ?? "\(m.key) 现在没有值" }
            }
            for n in r.variables where variables[n] == nil {
                if let c = ObjectRefs.subscripted(n), c.point.first?.isUppercase == true, object(c.point)?.asPoint == nil { return "画板上没有叫 \(c.point) 的点" }
            }
        }
        return nil
    }
}

extension Definition {
    /// 定义里的式子（半径、函数、端点……）
    public var expressions: [String] {
        var out: [String] = []
        _ = mapExpressions { out.append($0); return $0 }
        return out
    }

    /// 图形改了名：x(A)、x_A、dist(A,B) 里的名字跟着改
    func renamingObjects(_ map: [String: String]) -> Definition { mapExpressions { MeasureText.renaming($0, map) } }
}

/// 直接改式子的文字（保留用户的写法和空格）
enum MeasureText {
    private static let functions = Expr.measureFunctions.sorted { $0.count > $1.count }

    /// 逐个处理 x(A)、\mathrm{dist}\left(A,B\right) 和 x_A。f 得到函数名、参数的原文，返回要换上的整段（nil 不变）
    static func map(_ s: String, _ f: (_ function: String, _ args: String, _ whole: (String) -> String) -> String?) -> String {
        var out = "", i = s.startIndex
        func skip(_ j: inout String.Index, _ t: String) { if s[j...].hasPrefix(t) { j = s.index(j, offsetBy: t.count) } }
        func spaces(_ j: inout String.Index) { while j < s.endIndex, s[j] == " " { j = s.index(after: j) } }
        scan: while i < s.endIndex {
            let prev = i == s.startIndex ? nil : s[s.index(before: i)]
            if prev.map({ $0.isLetter || $0 == "\\" || $0 == "_" }) != true, let fn = functions.first(where: { s[i...].hasPrefix($0) }) {
                let named = s.index(i, offsetBy: fn.count)
                var j = named
                // x_A、x_{A}
                if fn.count == 1, j < s.endIndex, s[j] == "_" {
                    j = s.index(after: j)
                    let braced = j < s.endIndex && s[j] == "{"
                    if braced { j = s.index(after: j) }
                    let a = j
                    while j < s.endIndex, s[j].isLetter || s[j].isNumber || s[j] == "'" || (braced && s[j] == "_") { j = s.index(after: j) }
                    let name = String(s[a..<j])
                    if !name.isEmpty, !braced || (j < s.endIndex && s[j] == "}") {
                        if braced { j = s.index(after: j) }
                        if let t = f(fn, name, { braced || $0.count > 1 ? "\(fn)_{\($0)}" : "\(fn)_\($0)" }) { out += t; i = j; continue scan }
                    }
                } else {
                    let wrapped = out.hasSuffix("{")
                    if wrapped { skip(&j, "}") }
                    spaces(&j); skip(&j, "\\left"); spaces(&j)
                    if j < s.endIndex, s[j] == "(" {
                        let a = s.index(after: j)
                        if let b = s[a...].firstIndex(where: { $0 == ")" || $0 == "(" }), s[b] == ")" {
                            var args = String(s[a..<b]), tail = ")"
                            if args.hasSuffix("\\right") { args.removeLast(6); tail = "\\right)" }
                            let head = String(s[i..<a])
                            if let t = f(fn, args, { head + $0 + tail }) {
                                // 整段换成数时，外面的 \mathrm{ 也去掉
                                if wrapped, !t.hasPrefix(fn) { for w in ["\\mathrm{", "\\operatorname{"] where out.hasSuffix(w) { out.removeLast(w.count) } }
                                out += t; i = s.index(after: b); continue scan
                            }
                        }
                    }
                }
            }
            out.append(s[i])
            i = s.index(after: i)
        }
        return out
    }

    static func names(_ args: String) -> [String] { args.split(separator: ",").map { clean(String($0)) } }
    /// A_{1} 和 A_1 是同一个名字
    private static func clean(_ s: String) -> String { s.filter { $0 != " " && $0 != "{" && $0 != "}" } }

    static func renaming(_ s: String, _ map: [String: String]) -> String {
        Self.map(s) { _, args, whole in
            let old = args.components(separatedBy: ",")
            guard old.contains(where: { map[clean($0)] != nil }) else { return nil }
            return whole(old.map { map[clean($0)] ?? $0 }.joined(separator: ","))
        }
    }

    /// 用到这些名字的度量换成现在的数
    static func freezing(_ s: String, _ gone: Set<String>, _ ctx: EvalContext) -> String {
        let vars = ctx.variables(for: [s])
        return Self.map(s) { f, args, _ in
            let n = names(args)
            guard n.contains(where: gone.contains), let v = vars[f + "(" + n.joined(separator: ",") + ")"] ?? vars[f + "_" + n[0]] else { return nil }
            return number(v)
        }
    }
    static func number(_ v: Double) -> String {
        let t = AxesLayoutFormat.format(v, decimals: 10)
        return v < 0 ? "(" + t + ")" : t
    }
}

extension Sketch {
    /// 式子里按名字用到的图形（点、线、圆、角……，不含滑块）
    func namedParents(of def: Definition) -> [UUID] { namedParents(in: def.expressions) }
    func namedParents(in expressions: [String]) -> [UUID] {
        var names = Set<String>(), angles = Set<String>()
        for s in expressions {
            let r = ObjectRefs.of(s)
            for m in r.measures { names.formUnion(m.names) }
            for n in r.variables { if let c = ObjectRefs.subscripted(n) { names.insert(c.point) }; angles.insert(n) }
        }
        guard !names.isEmpty || !angles.isEmpty else { return [] }
        return objects.compactMap { o in
            o.kind != .slider && names.contains(o.name) || o.kind == .angle && angles.contains(o.name) ? o.id : nil
        }
    }

    /// 把 id 的定义换成 def 之后会不会绕成一圈（曲线用了 A 的坐标，A 又在这条曲线上）。返回惹事的那个图形的名字
    public func nameCycle(_ id: UUID, _ def: Definition) -> String? {
        let used = namedParents(of: def)
        guard !used.isEmpty else { return nil }
        if used.contains(id) { return self[id]?.name }
        let below = descendants(of: [id]).union([id])
        return used.first(where: below.contains).flatMap { self[$0]?.name }
    }

    /// 按名字用到的图形排到前面再求解。本来就排好的（绝大多数）原样返回
    func inReferenceOrder() -> Sketch {
        var place: [UUID: Int]?
        for (i, o) in objects.enumerated() {
            let used = namedParents(of: o.definition)
            guard !used.isEmpty else { continue }
            if place == nil { place = Dictionary(objects.enumerated().map { ($1.id, $0) }, uniquingKeysWith: { a, _ in a }) }
            if used.contains(where: { place![$0]! > i }) {
                var s = self
                s.sortTopologically()
                return s
            }
        }
        return self
    }

    /// 图形改名后，别的图形的式子和标注里跟着改
    mutating func renameReferences(_ map: [String: String], in ids: Set<UUID>? = nil) {
        guard !map.isEmpty else { return }
        for i in objects.indices where ids?.contains(objects[i].id) != false {
            objects[i].mapCondition { MeasureText.renaming($0, map) }
            let d = objects[i].definition.renamingObjects(map)
            guard d != objects[i].definition else { continue }
            objects[i].definition = d
            // 曲线的标注就是式子
            if let t = objects[i].label.text { objects[i].label.text = MeasureText.renaming(t, map) }
        }
    }
}
