import Foundation

extension Sketch {
    /// 改名。名字已被占用时：同类对象互换名字，不同类的给对方换一个新名字。
    /// 动态文本（{{len(A,B)}}）里的引用、滑块在表达式里的引用跟着改。
    /// 返回被挤掉名字的对象（没有则为 nil）
    @discardableResult
    public mutating func rename(_ id: UUID, to newName: String) -> UUID? {
        guard let me = self[id], me.name != newName, !newName.isEmpty else { return nil }
        let old = me.name
        let other = objects.first { $0.name == newName }
        var map = [old: newName]
        var calls = Set<String>(me.kind == .function || me.kind == .sequence ? [old] : [])
        var variables = me.kind == .slider || me.kind == .angle ? [old: newName] : [:]
        if me.kind == .sequence {
            map["S_\(old)"] = "S_\(newName)"
            calls.insert("S_\(old)")
        }
        if let other {
            self[id]?.name = newName
            let swap = other.kind == me.kind ? old : nextName(for: other.kind)
            self[other.id]?.name = swap
            map[newName] = swap
            if other.kind == .function || other.kind == .sequence { calls.insert(newName) }
            if other.kind == .sequence {
                map["S_\(newName)"] = "S_\(swap)"
                calls.insert("S_\(newName)")
            }
            if other.kind == .slider || other.kind == .angle { variables[newName] = swap }
        } else {
            self[id]?.name = newName
        }
        renameReferences(map)
        for i in objects.indices {
            if let t = objects[i].label.text { objects[i].label.text = Self.renamingDynamic(t, map, calls: calls) }
            if !variables.isEmpty {
                objects[i].definition = objects[i].definition.renamingSliders(variables)
            }
        }
        return other?.id
    }

    /// 只改 {{…}} 里面的
    static func renamingDynamic(_ text: String, _ map: [String: String], calls: Set<String>) -> String {
        var out = "", rest = Substring(text)
        while let a = rest.range(of: "{{"), let b = rest.range(of: "}}", range: a.upperBound..<rest.endIndex) {
            out += String(rest[..<a.upperBound])
            out += replacing(String(rest[a.upperBound..<b.lowerBound]), map, calls: calls)
            out += "}}"
            rest = rest[b.upperBound...]
        }
        return out + String(rest)
    }

    /// 把完整的名字换掉（同时替换，所以可以互换）。\sin 这样的命令、x(A) 这样的函数名不动；calls 里的名字可以当函数用
    static func replacing(_ s: String, _ map: [String: String], calls: Set<String>, products: Bool = false) -> String {
        let keys = map.keys.sorted { $0.count > $1.count }
        func isName(_ c: Character) -> Bool { c.isLetter || c.isNumber || c == "_" || c == "'" }
        var out = "", i = s.startIndex
        while i < s.endIndex {
            let prevOK = i == s.startIndex || { let p = s[s.index(before: i)]; return p != "\\" && !(isName(p) && !p.isNumber) }()
            if prevOK, let k = keys.first(where: { s[i...].hasPrefix($0) }) {
                let end = s.index(i, offsetBy: k.count)
                let next = end < s.endIndex ? s[end] : nil
                if next.map(isName) != true, next != "(" || calls.contains(k) {
                    out += map[k]!
                    i = end
                    continue
                }
            }
            // 跳过整个名字，避免从中间开始匹配
            if isName(s[i]) || s[i] == "\\" {
                let start = i
                i = s.index(after: i)
                while i < s.endIndex, isName(s[i]), !(s[start].isNumber && !s[i].isNumber) { i = s.index(after: i) }
                let word = String(s[start..<i])
                if products, word.allSatisfy(\.isLetter), !ExprParser.greek.contains(word),
                   !ExprParser.isBuiltinFunction(word), word.contains(where: { map[String($0)] != nil }) {
                    // kxy 等连写的乘积。改成带下标的名字后需要显式写乘号。
                    let letters = word.map { map[String($0)] ?? String($0) }
                    let product = letters.joined(separator: "*")
                    out += letters.count > 1 ? "(" + product + ")" : product
                } else {
                    out += word
                }
            } else {
                out.append(s[i])
                i = s.index(after: i)
            }
        }
        return out
    }
}

extension Definition {
    func renamingSliders(_ variables: [String: String]) -> Definition {
        if case .implicit(let equation, let polar) = self {
            let names = ImplicitGeom.freeVariables(equation, polar: polar)
            let used = variables.filter { names.contains($0.key) }
            guard !used.isEmpty else { return self }
            let e = Sketch.replacing(equation, used, calls: Set(used.keys), products: true)
            return .implicit(equation: e, polar: polar)
        }
        return mapExpressions { Sketch.replacing($0, variables, calls: []) }
    }

    /// 改写定义里的表达式（半径、函数、区域端点、变换参数……）
    func mapExpressions(_ f: (String) -> String) -> Definition {
        switch self {
        case .circleRadius(let c, let r): return .circleRadius(center: c, radius: f(r))
        case .region(let u, let l, let a, let b): return .region(upper: u, lower: l, a: f(a), b: f(b))
        case .function(let e, let lo, let hi): return .function(expr: f(e), xMin: lo, xMax: hi)
        case .piecewise(var spec):
            spec.pieces = spec.pieces.map { p in
                var q = p
                q.expr = f(p.expr)
                if !p.lo.isEmpty { q.lo = f(p.lo) }
                if !p.hi.isEmpty { q.hi = f(p.hi) }
                return q
            }
            for key in [\PiecewiseSpec.periodLo, \.periodHi, \.rangeLo, \.rangeHi] where !spec[keyPath: key].isEmpty {
                spec[keyPath: key] = f(spec[keyPath: key])
            }
            return .piecewise(spec)
        case .parametric(let x, let y, let a, let b): return .parametric(x: f(x), y: f(y), tMin: a, tMax: b)
        case .implicit(let e, let p): return .implicit(equation: f(e), polar: p)
        case .polarCurve(let e, let a, let b): return .polarCurve(expr: f(e), tMin: a, tMax: b)
        case .polarPoint(let o, let r, let a): return .polarPoint(origin: o, r: f(r), angle: f(a))
        case .conicEquation(let k, let a, let b, let h, let c, let v): return .conicEquation(kind: k, a: f(a), b: f(b), h: f(h), k: f(c), vertical: v)
        case .transformed(let s, .rotate(let c, let a), let k): return .transformed(source: s, transform: .rotate(center: c, angle: f(a)), kind: k)
        case .transformed(let s, .dilate(let c, let a), let k): return .transformed(source: s, transform: .dilate(center: c, factor: f(a)), kind: k)
        case .transformed(let s, .matrix(let m), let k): return .transformed(source: s, transform: .matrix(m.map(f)), kind: k)
        case .iteration(var spec):
            spec.depth = f(spec.depth)
            return .iteration(spec)
        case .sequence(var spec):
            spec.expr = f(spec.expr)
            if !spec.first.isEmpty { spec.first = f(spec.first) }
            spec.count = f(spec.count)
            if !spec.limitExpr.isEmpty { spec.limitExpr = f(spec.limitExpr) }
            if !spec.epsExpr.isEmpty { spec.epsExpr = f(spec.epsExpr) }
            return .sequence(spec)
        default: return self
        }
    }
}
