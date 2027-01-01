import Foundation

/// 输入区里的一行：先看清写的是什么，再交给现有的对象去画。
/// 认得：点 P=(0,3)、滑块 a=1、y=…、f(x)=…、x=2、方程、r=…（极坐标）、(cos t, sin t)、正方形ABCD，以及构造脚本。
public struct InputLine: Equatable, Sendable {
    public enum Content: Equatable, Sendable {
        case point(x: String, y: String)
        case slider(Double)
        case curve(Definition)
        case conic(ConicForm)
        /// x = a 这样带字母的竖线
        case vertical(String)
        case polygon(PolygonInfo.Shape, [String])
        case segment(LineKind, [String])
        /// a_n=…（通项）、a_{n+1}=…（递推）
        case sequence(SequenceSpec)
        case script(String)
    }
    public var name: String?
    public var content: Content
    /// 整理过的原文（去掉 $、全角符号）
    public var text: String
    /// 用到但画板上还没有的字母，按出现的先后
    public var missing: [String] = []

    public static let samples = ["y=x^2-2x", "x^2/9+y^2/4=1", "P=(0,3)", "a=1", "正方形ABCD"]

    // MARK: 读

    public static func read(_ source: String, in sketch: Sketch) throws -> InputLine {
        let t = clean(source)
        guard !t.isEmpty else { throw ExprError("这一行是空的") }
        if let c = t.first(where: { "<>≤≥".contains($0) }) ?? (["\\le", "\\ge", "\\lt", "\\gt"].contains { hasCommand($0, in: t) } ? "≤" : nil) {
            throw ExprError("“\(c)”开头的不等式还不能画，先写成等式")
        }
        if let s = shape(t) { return s }
        let sides = sides(t)
        guard sides.count <= 2 else { throw ExprError("一行只能有一个等号") }
        let names = sketch.heldNames, vars = Set(Solver.variables(of: sketch).keys)
        func isName(_ s: String) -> Bool { vars.contains(s) }
        func missing(_ e: [String], _ own: Set<String>) -> [String] {
            var own = own, wanted = e
            if own.contains("theta") { own.formUnion(["θ", "t"]) }
            if own.contains("x"), own.contains("y") {
                // x、y 连写的（xy、axy）先拆开，不然会要一个叫 xy 的滑块
                wanted = e.flatMap { s -> [String] in
                    guard let x = try? ExprParser.parse(s) else { return [s] }
                    return x.variableNames.flatMap { n in n.count > 1 && !names.contains(n) && !ExprParser.greek.contains(n) && n.allSatisfy { $0.isASCII && $0.isLetter } ? n.map(String.init) : [n] }.sorted()
                }
            }
            return CurveAssistant.missingParameters(expressions: wanted, independentVariables: own, existingVariables: vars, existingObjectNames: names)
        }
        func line(_ name: String?, _ c: Content, _ e: [String] = [], own: Set<String> = []) -> InputLine {
            InputLine(name: name, content: c, text: t, missing: missing(e, own))
        }
        /// (…, …)：点，或者含 t 的参数方程
        func pair(_ name: String?, _ p: [String]) throws -> InputLine {
            let e = try p.map { try parse($0) }
            if !vars.contains("t"), e.contains(where: { $0.variableLetters.contains("t") }) {
                return line(name, .curve(.parametric(x: p[0], y: p[1], tMin: 0, tMax: 2 * .pi)), p, own: ["t"])
            }
            return line(name, .point(x: p[0], y: p[1]), p)
        }

        if sides.count == 1 {
            if let p = tuple(t) { return try pair(nil, p) }
            // A(1,2)
            if let open = t.firstIndex(of: "("), let p = tuple(String(t[open...])), let n = identifier(String(t[..<open])), n.first?.isUppercase == true {
                return try pair(n, p)
            }
            if let c = script(t) { return line(nil, .script(c)) }
            let e = try parse(t)
            guard e.variableLetters.contains("x"), !e.variableLetters.contains("y") else {
                throw ExprError(e.variableNames.isEmpty ? "只有一个数，不知道要画什么。滑块写成 a=\(t)" : "不知道要画什么。函数写成 y=…，方程要有等号")
            }
            return line(nil, .curve(.function(expr: t, xMin: nil, xMax: nil)), [t], own: ["x"])
        }

        let left = sides[0], right = sides[1]
        guard !left.isEmpty, !right.isEmpty else { throw ExprError("等号\(left.isEmpty ? "左" : "右")边还没写") }
        let bare = left.replacingOccurrences(of: " ", with: "")
        if let line = try sequence(bare, right, t, in: sketch) { return line }
        if let n = identifier(bare), !["x", "y", "r", "ρ", "rho", "\\rho", "θ", "theta"].contains(n) || tuple(right) != nil {
            if let p = tuple(right) { return try pair(n, p) }
            if let c = script(right) { return line(n, .script(ConstructionScript.isIdentifier(n) ? n + "=" + c : "`\(n)`=" + c)) }
            let e = try parse(right)
            if let v = e.constant { return line(n, .slider(v)) }
            if e.variableLetters.contains("x"), !e.variableLetters.contains("y") {
                return line(n, .curve(.function(expr: right, xMin: nil, xMax: nil)), [right], own: ["x"])
            }
            throw ExprError("\(n) 要等于一个数，才能变成滑块")
        }
        // f(x) = …
        if bare.hasSuffix("(x)"), let n = identifier(String(bare.dropLast(3)).replacingOccurrences(of: "\\left", with: "")) ?? identifier(String(bare.dropLast(3))), !ExprParser.isBuiltinFunction(n) {
            return try function(n)
        }
        if bare.hasSuffix("\\left(x\\right)"), let n = identifier(String(bare.dropLast(14))), !ExprParser.isBuiltinFunction(n) { return try function(n) }
        func function(_ n: String?) throws -> InputLine {
            _ = try parse(right)
            return line(n, .curve(.function(expr: right, xMin: nil, xMax: nil)), [right], own: ["x"])
        }
        let l = try parse(left), r = try parse(right)
        let used = l.variableLetters.union(r.variableLetters)
        let has = { (n: String) in used.contains(n) && !vars.contains(n) || n == "x" || n == "y" ? used.contains(n) : false }
        if bare == "y", !r.variableLetters.contains("y") { return try function(nil) }
        if !has("x"), !has("y"), has("theta") || has("r") || has("rho") {
            func polar(_ s: String) -> String { s.replacingOccurrences(of: "\\rho", with: "r").replacingOccurrences(of: "ρ", with: "r") }
            if ["r", "ρ", "\\rho", "rho"].contains(bare), !r.variableLetters.contains("r") {
                return line(nil, .curve(.polarCurve(expr: right, tMin: 0, tMax: 2 * .pi)), [right], own: ["theta"])
            }
            let eq = polar(left) + "=" + polar(right)
            _ = try ImplicitGeom.parse(eq, polar: true)
            return line(nil, .curve(.implicit(equation: eq, polar: true)), [polar(left), polar(right)], own: ["r", "theta"])
        }
        guard has("x") || has("y") else { throw ExprError("方程里没有 x、y，不知道要画什么") }
        if bare == "x", !has("y"), !r.variableLetters.contains("x") {
            if let v = r.constant { return line(nil, .conic(.line(a: 1, b: 0, c: v))) }
            return line(nil, .vertical(right), [right])
        }
        let need = missing([left, right], ["x", "y"])
        if let form = ConicForm.read(t, isName: isName) {
            return InputLine(name: nil, content: .conic(form), text: t, missing: need)
        }
        _ = try ImplicitGeom.parse(t, polar: false)
        return InputLine(name: nil, content: .curve(.implicit(equation: t, polar: false)), text: t, missing: need)
    }

    /// 这一行画出来叫什么
    public var title: String {
        switch content {
        case .point: return "点"
        case .slider: return "滑块"
        case .conic(let f): return f.title
        case .vertical: return "直线"
        case .polygon(let s, let p): return Self.shapeTitle(s, p.count)
        case .segment(let k, _): return k == .segment ? "线段" : k == .ray ? "射线" : k == .vector ? "向量" : "直线"
        case .script: return "构造"
        case .sequence: return "数列"
        case .curve(let d):
            switch d {
            case .parametric: return "参数曲线"
            case .polarCurve: return "极坐标曲线"
            case .implicit: return "隐函数"
            default: return "函数"
            }
        }
    }

    /// a_n=1/n、a_{n+1}=a_n/2+1。递推的首项先当 1，画出来以后在行里改
    private static func sequence(_ left: String, _ right: String, _ text: String, in s: Sketch) throws -> InputLine? {
        var l = left   // a_{n+1}、a_(n+1)
        for w in ["\\left", "\\right", "{", "}", "(", ")"] { l = l.replacingOccurrences(of: w, with: "") }
        guard let c = l.first, c.isASCII, c.isLetter, !["x", "y", "r", "e"].contains(c), l == "\(c)_n" || l == "\(c)_n+1" else { return nil }
        let name = String(c)
        var spec = SequenceSpec(mode: l.hasSuffix("+1") ? .recursive : .explicit, expr: right)
        if spec.mode == .recursive { spec.first = Array(repeating: "1", count: max(1, spec.recursiveOrder(name: name))).joined(separator: ", ") }
        let c0 = EvalContext.of(s, geometry: Solver.evaluate(s))
        let need = spec.missingParameters(name: name, existingVariables: Set(c0.variables.keys), existingObjectNames: s.heldNames)
        if need.isEmpty, let why = SequenceSolver.validate(spec, context: c0, name: name) { throw ExprError(why) }
        return InputLine(name: name, content: .sequence(spec), text: text, missing: need)
    }

    static func shapeTitle(_ s: PolygonInfo.Shape, _ n: Int) -> String {
        switch s {
        case .free: return n == 3 ? "三角形" : ["", "", "", "", "四", "五", "六", "七", "八"].indices.contains(n) ? ["四", "五", "六", "七", "八"][n - 4] + "边形" : "\(n) 边形"
        case .regular: return n == 3 ? "等边三角形" : n == 4 ? "正方形" : "正" + shapeTitle(.free, n)
        default: return s.title
        }
    }

    // MARK: 小工具

    private static func parse(_ s: String) throws -> Expr {
        let open = s.filter { "([{".contains($0) }.count, close = s.filter { ")]}".contains($0) }.count
        if open != close, !s.contains("\\") { throw ExprError(open > close ? "少一个右括号" : "多一个右括号") }
        return try ExprParser.parse(s)
    }

    private static func hasCommand(_ c: String, in t: String) -> Bool {
        var rest = Substring(t)
        while let r = rest.range(of: c) {
            rest = rest[r.upperBound...]
            if rest.first?.isLetter != true || c == "\\le" && rest.hasPrefix("q") || c == "\\ge" && rest.hasPrefix("q") { return true }
        }
        return false
    }

    static func clean(_ s: String) -> String {
        var t = s.trimmingCharacters(in: .whitespacesAndNewlines)
        while t.count > 1, t.hasPrefix("$"), t.hasSuffix("$") { t = String(t.dropFirst().dropLast()).trimmingCharacters(in: .whitespaces) }
        for (a, b) in [("\\(", ""), ("\\)", ""), ("（", "("), ("）", ")"), ("，", ","), ("＝", "="), ("＋", "+"), ("－", "-"), ("；", ";"), ("\u{00A0}", " "),
                       ("\\,", " "), ("\\;", " "), ("\\!", ""), ("\\dfrac", "\\frac"), ("\\tfrac", "\\frac")] { t = t.replacingOccurrences(of: a, with: b) }
        // 题目里抄来的句末标点
        while let c = t.last, "。.;,、".contains(c) { t.removeLast() }
        return t.trimmingCharacters(in: .whitespaces)
    }

    /// 按最外层的等号分开（括号、引号里的不算）
    static func sides(_ s: String) -> [String] { split(s, at: "=") }
    private static func split(_ s: String, at mark: Character) -> [String] {
        var out: [String] = [], cur = "", depth = 0, quoted = false
        for c in s {
            if c == "\"" { quoted.toggle() }
            if !quoted { if "([{".contains(c) { depth += 1 } else if ")]}".contains(c) { depth -= 1 } }
            if c == mark, depth == 0, !quoted { out.append(cur); cur = "" } else { cur.append(c) }
        }
        return (out + [cur]).map { $0.trimmingCharacters(in: .whitespaces) }
    }

    /// (a, b)
    private static func tuple(_ s: String) -> [String]? {
        var t = s.trimmingCharacters(in: .whitespaces)
        if t.hasPrefix("\\left(") { t.removeFirst(5) }
        if t.hasSuffix("\\right)") { t = String(t.dropLast(7)) + ")" }
        guard t.hasPrefix("("), t.hasSuffix(")") else { return nil }
        let p = split(String(t.dropFirst().dropLast()), at: ",")
        return p.count == 2 && p.allSatisfy { !$0.isEmpty } ? p : nil
    }

    /// 名字：A、A_1、A_{1}、A'、\alpha
    private static func identifier(_ s: String) -> String? {
        var t = plainPrimes(s.trimmingCharacters(in: .whitespaces)).replacingOccurrences(of: "{", with: "").replacingOccurrences(of: "}", with: "")
        if t.hasPrefix("\\"), ExprParser.greek.contains(String(t.dropFirst())) { t.removeFirst() }
        guard let c = t.first, c.isLetter, t.allSatisfy({ $0.isLetter || $0.isNumber || $0 == "_" || $0 == "'" }),
              !["²", "³"].contains(where: t.contains), t == "x" || t == "y" || t == "r" || !CurveAssistant.reservedIdentifiers.contains(t),
              !ExprParser.isBuiltinFunction(t) || t == "x" || t == "y" else { return nil }
        // 2 个以上的 ASCII 小写字母连写多半是乘积（ax），不是名字；带下标、大写的可以
        if t.count > 1, t.allSatisfy({ $0.isASCII && $0.isLowercase }), !ExprParser.greek.contains(t), t.contains("x") || t.contains("y") { return nil }
        return t
    }

    /// circle(A, B)、midpoint(A, B)：不是数学函数的“名字(…)”，或者点开头的脚本写法
    private static func script(_ source: String) -> String? {
        // 公式框里的括号是 \left( … \right)，单词也可能包着 \mathrm、\operatorname
        var s = source.replacingOccurrences(of: "\\left", with: "").replacingOccurrences(of: "\\right", with: "")
        for w in ["mathrm", "operatorname"] { s = MathFieldLatex.unwrapping(w, in: s) }
        // tangent、intersect 里的 tan、sec 会被公式框换成命令
        for f in ExprParser.mathFunctions.sorted(by: { $0.count > $1.count }) where !["sqrt", "cbrt", "frac"].contains(f) {
            s = s.replacingOccurrences(of: "\\\(f) ", with: f).replacingOccurrences(of: "\\" + f, with: f)
        }
        guard let open = s.firstIndex(of: "("), s.contains(")") else { return nil }
        let head = String(s[..<open]).trimmingCharacters(in: .whitespaces)
        guard head.count > 1, head.allSatisfy({ $0.isASCII && ($0.isLetter || $0.isNumber) }), head.first?.isLowercase == true else { return nil }
        let ok = !ExprParser.mathFunctions.contains(head) && !["min", "max", "len", "dist", "area", "perimeter", "slope", "radius", "len3d", "mod", "root", "signedAngle", "directedAngle", "angle3d", "angle"].contains(head)
            && !ExprParser.greek.contains(head) && (ConstructionScript.constructors.contains(head) || head.count > 4)   // 名字写错的，让脚本说像哪一个
        return ok ? s : nil
    }

    /// 正方形ABCD、△ABC、线段AB、正六边形ABCDEF
    private static func shape(_ s: String) -> InputLine? {
        let t = s.replacingOccurrences(of: " ", with: "").replacingOccurrences(of: "\\triangle", with: "△").replacingOccurrences(of: "\\rm", with: "")
            .replacingOccurrences(of: "{", with: "").replacingOccurrences(of: "}", with: "").replacingOccurrences(of: "▱", with: "平行四边形").replacingOccurrences(of: "Rt△", with: "直角三角形")
        guard let i = t.firstIndex(where: { $0.isASCII && $0.isUppercase }) else { return nil }
        let head = String(t[..<i])
        var names: [String] = []
        for c in plainPrimes(String(t[i...])) {
            if c.isASCII, c.isUppercase { names.append(String(c)) }
            else if c.isNumber || c == "_" || c == "'", !names.isEmpty { names[names.count - 1].append(c) }
            else { return nil }
        }
        guard Set(names).count == names.count else { return nil }
        let lines: [String: LineKind] = ["线段": .segment, "直线": .line, "射线": .ray, "向量": .vector]
        if let k = lines[head] { return names.count == 2 ? InputLine(name: nil, content: .segment(k, names), text: s) : nil }
        let three: [String: PolygonInfo.Shape] = ["△": .free, "三角形": .free, "等边三角形": .equilateral, "正三角形": .equilateral, "正△": .equilateral, "等腰三角形": .isosceles, "直角三角形": .right, "等腰直角三角形": .rightIsosceles]
        let four: [String: PolygonInfo.Shape] = ["四边形": .free, "正方形": .square, "矩形": .rectangle, "长方形": .rectangle, "平行四边形": .parallelogram, "菱形": .rhombus, "梯形": .trapezoid, "等腰梯形": .isoscelesTrapezoid, "直角梯形": .rightTrapezoid]
        if let k = three[head] { return names.count == 3 ? InputLine(name: nil, content: .polygon(k, names), text: s) : nil }
        if let k = four[head] { return names.count == 4 ? InputLine(name: nil, content: .polygon(k, names), text: s) : nil }
        if head.hasSuffix("边形"), names.count >= 5, names.count <= 12 { return InputLine(name: nil, content: .polygon(head.hasPrefix("正") ? .regular : .free, names), text: s) }
        return nil
    }
}

// MARK: - 放进画板

/// 新图形放在哪：现在看得见的那一块
public struct InputPlace: Sendable {
    public var center: Vec2, size: Double
    public init(center: Vec2 = .zero, size: Double = 6) { self.center = center; self.size = size }
}

extension InputLine {
    /// 加进画板；写的是已有的名字就改那一个。返回画出来的主要对象
    @discardableResult
    public func add(to s: inout Sketch, place: InputPlace = .init()) throws -> [UUID] {
        if let n = name, !isScriptLine { s.takeName(n) }
        for n in missing { s.addParameter(n, value: CurveAssistant.suggestedValue(for: n, in: Self.sides(text)), place: place) }
        if let n = name, let old = s.objects.first(where: { $0.name == n }), !isScriptLine {
            guard s.canEdit(old, to: self) else { throw ExprError("已经有叫 \(n) 的\(old.kind.chineseName)了，换个名字") }
            try s.edit(old.id, to: self)
            return [old.id]
        }
        switch content {
        case .script(let t):
            let before = Set(s.objects.map(\.id))
            s.objects = try ConstructionScript.apply(t, to: s.objects)
            s.ensureAxisLines()
            let new = s.objects.filter { !before.contains($0.id) }
            if let bad = new.first(where: { !$0.hidden && !SmartSnap.isHelper($0) && Solver.evaluate(s)[$0.id]?.isDefined != true }) { throw ExprError("\(bad.name) 现在作不出来") }
            return new.map(\.id)
        case .segment(let kind, let names):
            let ids = try points(names, .free, &s, place)
            return [s.add(.lineThrough(a: ids[0], b: ids[1], kind: kind), label: LabelSpec(visible: false))]
        case .polygon(let shape, let names):
            let fresh = names.filter { n in !s.objects.contains { $0.name == n } }
            let ids = try points(names, shape, &s, place)
            var info = PolygonInfo()
            info.shape = .free
            let id = s.add(.polygon(points: ids), label: LabelSpec(visible: false))
            s[id]?.polygonInfo = info
            guard shape != .free else { return [id] }
            guard let p = PolygonEdit(s, id) else { throw ExprError("这几个点作不成图形") }
            if let why = p.reason(shape, in: s) { throw ExprError((fresh.isEmpty ? "作不成\(Self.shapeTitle(shape, names.count))：" : "") + why) }
            s = try p.reshape(s, to: shape, corner: 2)
            return [id]
        default:
            let id: UUID
            if case .conic(.circle(let h, let k, let r)) = content {
                let c = s.add(Self.pointDefinition(h, k), name: s.freeCenterName, hidden: true)
                id = s.add(.circleRadius(center: c, radius: r), label: LabelSpec(visible: false))
            } else if let (p, q) = linePoints {
                let a = s.add(p, name: SmartSnap.nextHelperName(s), label: LabelSpec(visible: false), hidden: true)
                let b = s.add(q, name: SmartSnap.nextHelperName(s), label: LabelSpec(visible: false), hidden: true)
                id = s.add(.lineThrough(a: a, b: b, kind: .line), label: LabelSpec(visible: false))
            } else {
                guard let d = definition(place) else { throw ExprError("画不出来") }
                let isPoint = d.kind == .point, isSlider = d.kind == .slider
                id = s.add(d, name: name, label: isPoint ? nil : LabelSpec(visible: isSlider))
            }
            if case .conic = content { s[id]?.typed = text } else if name != nil, case .curve(.function) = content { s[id]?.typed = text }
            if let why = s.undefinedReason(id) { throw ExprError(why) }
            return [id]
        }
    }

    private var isScriptLine: Bool { if case .script = content { return true }; return false }

    /// 单个对象就能表示的定义
    func definition(_ place: InputPlace) -> Definition? {
        switch content {
        case .point(let x, let y): return Self.pointDefinition(x, y)
        case .slider(let v): return Sketch.parameter(v, place)
        case .sequence(let s): return .sequence(s)
        case .curve(let d): return d
        case .conic(.conic(let k, let a, let b, let h, let kk, let v)): return .conicEquation(kind: k, a: a, b: b, h: h, k: kk, vertical: v)
        default: return nil
        }
    }

    static func pointDefinition(_ x: String, _ y: String) -> Definition {
        func n(_ s: String) -> Double? { (try? ExprParser.parse(s))?.constant }
        if let a = n(x), let b = n(y) { return .freePoint(x: a, y: b) }
        return .computedPoint(x: x, y: y)
    }

    /// 直线用两个隐藏的点表示，能取点、作垂线
    var linePoints: (Definition, Definition)? {
        switch content {
        case .vertical(let x): return (Self.pointDefinition(x, "0"), Self.pointDefinition(x, "1"))
        case .conic(.line(let a, let b, let c)):
            if b == 0 { return (.freePoint(x: c / a, y: 0), .freePoint(x: c / a, y: 1)) }
            return (.freePoint(x: 0, y: c / b), .freePoint(x: 1, y: (c - a) / b))
        default: return nil
        }
    }

    /// 按名字找点；没有的先随便放好，再由形状去摆
    private func points(_ names: [String], _ shape: PolygonInfo.Shape, _ s: inout Sketch, _ place: InputPlace) throws -> [UUID] {
        let n = names.count, r = place.size * 0.3
        // 四边形从左下角开始逆时针；三角形底边在下。不是特殊图形的稍微歪一点，免得看着像正的
        let g = Solver.evaluate(s)
        var spots: [Vec2]
        switch n {
        case 2: spots = [Vec2(-1, -0.3), Vec2(1, 0.3)]
        case 3: spots = [Vec2(-1, -0.7), Vec2(1, -0.7), Vec2(shape == .free ? -0.35 : 0, 0.95)]
        case 4: spots = [Vec2(-1, -0.7), Vec2(1, -0.7), Vec2(shape == .rectangle ? 1 : shape == .trapezoid || shape == .free || shape == .isoscelesTrapezoid || shape == .rightTrapezoid ? 0.6 : 1.4, 0.6), Vec2(-0.5, 0.6)]
        default: spots = (0..<n).map { let a = -Double.pi / 2 - Double.pi / Double(n) + 2 * .pi * Double($0) / Double(n); return Vec2(cos(a), sin(a)) }
        }
        if n == 4, shape == .trapezoid || shape == .isoscelesTrapezoid || shape == .rightTrapezoid { spots = [Vec2(-0.6, 0.6), Vec2(-1, -0.7), Vec2(1, -0.7), Vec2(0.5, 0.6)] }
        // 已有的点先定下来，新的点围着它们放
        let old = names.map { m in s.objects.first { $0.name == m } }
        for (m, o) in zip(names, old) { if let o, o.kind != .point { throw ExprError("\(m) 是\(o.kind.chineseName)，这里要用点") } }
        let have = old.indices.compactMap { i in old[i].flatMap { g[$0.id]?.asPoint }.map { (i, $0) } }
        var move: (Vec2) -> Vec2 = { place.center + $0 * r }
        if have.count == 1 { let d = have[0].1 - spots[have[0].0] * r; move = { d + $0 * r } }
        if have.count >= 2 {
            // 相似变换，把前两个已有的点对上
            let (i, p) = have[0], (j, q) = have[1], u = spots[j] - spots[i], v = q - p, l = u.dot(u)
            guard v.length > geoEpsilon else { throw ExprError("\(names[i]) 和 \(names[j]) 重合了") }
            let a = u.dot(v) / l, b = u.cross(v) / l
            move = { let d = $0 - spots[i]; return p + Vec2(a * d.x - b * d.y, b * d.x + a * d.y) }
        }
        return names.indices.map { i in
            if let o = old[i] { return o.id }
            let p = move(spots[i])
            let step = have.isEmpty && place.size >= 2 ? 0.5 : 0
            return s.add(.freePoint(x: step > 0 ? (p.x / step).rounded() * step : p.x, y: step > 0 ? (p.y / step).rounded() * step : p.y), name: names[i])
        }
    }
}

extension Sketch {
    static func parameter(_ v: Double, _ place: InputPlace = .init()) -> Definition {
        // 范围盖得住这个数，步长取整
        let top = v.magnitude <= 5 ? 5 : [10, 20, 50, 100, 200, 500, 1000].first { v.magnitude <= $0 } ?? v.magnitude * 2
        return .slider(value: v, min: -top, max: top, step: top <= 10 ? 0.1 : top / 100, x: 30, y: 30)
    }
    /// 新滑块排在已有滑块下面
    @discardableResult
    mutating func addParameter(_ name: String, value: Double, place: InputPlace) -> UUID {
        takeName(name)
        let row = objects.filter { $0.kind == .slider }.count
        guard case .slider(let v, let lo, let hi, let st, let x, let y) = Self.parameter(value, place) else { fatalError() }
        return add(.slider(value: v, min: lo, max: hi, step: st, x: x, y: y + Double(row) * 34), name: name)
    }
    /// 圆心习惯叫 O
    var freeCenterName: String {
        let used = Set(objects.map(\.name))
        return !used.contains("O") ? "O" : (1...).lazy.map { "O_\($0)" }.first { !used.contains($0) }!
    }
    /// 刚写的这一个作不出来：说原因
    func undefinedReason(_ id: UUID) -> String? {
        let r = Solver.solve(self)
        guard let o = self[id], r.geometry[id]?.isDefined != true, o.kind != .slider else { return nil }
        if let why = EvalContext.of(self, result: r).referenceProblem(in: o.definition.expressions) { return why }
        switch o.definition {
        case .circleRadius: return "半径要大于 0"
        case .conicEquation(let k, _, _, _, _, _): return k == .parabola ? "p 不能是 0" : "a、b 要大于 0"
        default:
            let known = Set(r.variables.keys)
            let lost = o.definition.expressions.compactMap { try? ExprParser.parse($0) }.flatMap(\.variableNames).filter { !known.contains($0) && !["x", "y", "t", "pi", "e", "π"].contains($0) }
            return o.kind == .point && !lost.isEmpty ? "\(lost[0]) 不能当滑块的名字，换个字母，例如 a" : "按现在的数作不出来"
        }
    }
}

// MARK: - 一次粘贴很多行

public struct InputBatch {
    public struct Result: Equatable, Sendable {
        public var text: String
        public var ids: [UUID] = []
        public var title = ""
        /// 画不出来的原因
        public var problem: String?
    }
    public private(set) var sketch: Sketch
    public private(set) var results: [Result] = []
    /// 顺便建的滑块
    public private(set) var parameters: [String] = []
    public var failed: [Result] { results.filter { $0.problem != nil } }

    /// 一行一行地画；用到后面才写的名字，等后面的先画。错的那几行不影响别的
    public init(_ text: String, on base: Sketch, place: InputPlace = .init()) {
        sketch = base
        let lines = Self.lines(text)
        results = lines.map { Result(text: $0) }
        var waiting = Array(lines.indices)
        /// 这一行要定的名字
        let names = lines.map { l in (try? InputLine.read(l, in: base))?.name ?? Self.head(l) }
        while !waiting.isEmpty {
            var next: [Int] = [], moved = false
            for (n, i) in waiting.enumerated() {
                let later = Set((next + waiting[(n + 1)...]).compactMap { names[$0] })
                do {
                    var line = try InputLine.read(lines[i], in: sketch)
                    let wait = Set(line.missing).union(Self.pointNames(line)).intersection(later).subtracting([line.name ?? ""])
                    if !wait.isEmpty || Self.mentions(lines[i], later.subtracting([names[i] ?? ""])) { next.append(i); continue }
                    var s = sketch
                    let before = Set(s.objects.map(\.name))
                    results[i].ids = try line.add(to: &s, place: place)
                    parameters += line.missing.filter { !before.contains($0) }
                    line.missing = []
                    results[i].title = line.title
                    sketch = s
                } catch { results[i].problem = Self.message(error) }
                moved = true
            }
            if !moved {
                for i in next { results[i].problem = "和别的行互相用到了，分不出先后" }
                break
            }
            waiting = next
        }
    }

    public static func message(_ e: Error) -> String {
        if let e = e as? ExprError { return e.message }
        if let e = e as? ScriptError { return e.message }
        return String(describing: e)
    }

    public static func lines(_ text: String) -> [String] {
        text.replacingOccurrences(of: "\\\\", with: "\n").components(separatedBy: .newlines)
            .flatMap { $0.contains("\"") || $0.contains("[") ? [$0] : $0.replacingOccurrences(of: "；", with: ";").components(separatedBy: ";") }
            .map { InputLine.clean($0) }.filter { !$0.isEmpty && !$0.hasPrefix("#") && !$0.hasPrefix("//") }
    }
    private static func head(_ l: String) -> String? {
        let s = InputLine.sides(l)
        return s.count == 2 && ConstructionScript.isIdentifier(s[0]) && !["x", "y", "r"].contains(s[0]) ? s[0] : nil
    }
    /// 正方形ABCD 要等后面的 A=(0,0)
    private static func pointNames(_ l: InputLine) -> [String] {
        switch l.content { case .polygon(_, let p), .segment(_, let p): return p; default: return [] }
    }
    /// 脚本、x(A) 里用到的名字
    private static func mentions(_ l: String, _ names: Set<String>) -> Bool {
        guard !names.isEmpty else { return false }
        let right = InputLine.sides(l).last ?? l
        return right.split { !($0.isLetter || $0.isNumber || $0 == "_" || $0 == "'") }.contains { names.contains(String($0)) }
    }
}
