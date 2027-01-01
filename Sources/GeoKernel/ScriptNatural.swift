import Foundation

// AI（和人）顺手会写、但不是标准写法的构造：意思清楚的直接认，不用报错让它改一遍。
// 还有一行画完的常见图形：square(A, B, C, D) 这类，关系是作出来的，拖动不会散。
// 只改写成标准写法；存下来、导出的脚本里都是标准写法

extension ConstructionScript.Builder {
    typealias Statement = ConstructionScript.Statement
    typealias RawArg = ConstructionScript.RawArg

    /// 样式写进了圆括号：挪到方括号
    private static let styleKeys: Set<String> = ["showLengths", "showAngles", "label", "color", "dash", "width", "size", "fontSize", "fill", "hidden", "showLabel", "marks", "labelColor", "dot", "hollow", "outline", "locked"]
    /// 这些构造的圆括号里本来就有 width 之类的参数
    private static let ownKeys: Set<String> = ["solid", "axes", "frame", "grid", "button", "sequence", "slider", "piecewise", "iterate", "ink"]
    private static let renamed = ["circumcircle": "circle3", "intersect": "intersection", "intersectionPoint": "intersection", "bisector": "angleBisector", "mirror": "reflect", "symmetric": "reflect",
                                  "angle": "angleMark", "projection": "foot", "perpendicularFoot": "foot", "pointOnSegment": "pointOnLine", "inscribedCircle": "incircle", "scale": "dilate",
                                  "graph": "function", "plot": "function", "func": "function", "regularPolygon": "regular", "equilateralTriangle": "equilateral", "quad": "quadrilateral"]
    private static let centers: Set<String> = ["circumcenter", "incenter", "centroid", "orthocenter"]
    private static let shapes: Set<String> = ["triangle", "quadrilateral", "square", "rectangle", "parallelogram", "rhombus", "equilateral", "regular"]

    /// 可以直接写在别的构造里面的：pointOnLine(segment(A, B), 0.3)
    private static let nested: Set<String> = ["segment", "line", "ray", "point", "midpoint", "foot", "intersection", "circle", "circle3", "circumcircle", "incircle", "circleRadius", "compass", "perpendicular", "parallel",
                                              "perpendicularBisector", "angleBisector", "triangleCenter", "circumcenter", "incenter", "centroid", "orthocenter", "rotate", "reflect", "translate", "tangent", "pointOnLine", "pointOnCircle"]

    private func kind(_ t: String) -> ObjectKind? { names[plain(t)].flatMap { sketch[$0]?.kind } }
    private func plain(_ t: String) -> String { t.hasPrefix("`") && t.hasSuffix("`") && t.count > 2 ? String(t.dropFirst().dropLast()) : t }
    private func quoted(_ name: String) -> String { ConstructionScript.isIdentifier(name) ? name : "`\(name)`" }
    private func name(of id: UUID) -> String? { names.first { $0.value == id }.map { quoted($0.key) } }
    /// 线段、直线的两个端点
    private func ends(_ t: String) -> [String]? {
        guard let id = names[plain(t)], case .lineThrough(let a, let b, _)? = sketch[id]?.definition, let x = name(of: a), let y = name(of: b) else { return nil }
        return [x, y]
    }
    private func center(_ id: UUID) -> String? {
        switch sketch[id]?.definition {
        case .circle(let c, _)?, .circleRadius(let c, _)?, .compassCircle(let c, _, _)?: return name(of: c)
        default: return nil
        }
    }
    /// 过这两点的现成的线
    private func joining(_ a: String, _ b: String) -> String? {
        guard let x = names[plain(a)], let y = names[plain(b)] else { return nil }
        return sketch.objects.first { if case .lineThrough(let p, let q, _) = $0.definition { return (p, q) == (x, y) || (p, q) == (y, x) }; return false }.flatMap { name(of: $0.id) }
    }
    /// “BC”“A_1B” → 两个点
    private func split(_ t: String) -> [String]? {
        let s = plain(t)
        guard s.count >= 2, s.count <= 9, names[s] == nil else { return nil }
        // 名字留给了后面的语句：后面画的就是这条线才提前用，别的东西不猜
        if declared.contains(s), !statements.contains(where: { $0.name.map(plain) == s && ["segment", "line", "ray"].contains($0.ctor) }) { return nil }
        for i in s.indices.dropFirst() {
            let a = String(s[..<i]), b = String(s[i...])
            if a != b, kind(a) == .point, kind(b) == .point { return [quoted(a), quoted(b)] }
        }
        return nil
    }

    mutating func natural(_ st: Statement) throws -> [Statement] {
        var s = st, before: [Statement] = []
        func number(_ t: String) -> Double? { Double(t) }
        func expr(_ t: String) -> String { t.hasPrefix("\"") ? t : "\"\(t)\"" }
        func helper(_ ctor: String, _ args: [String], hidden: Bool = true) -> String {
            var i = 1
            while declared.contains("\(SmartSnap.helperPrefix)\(i)") || names["\(SmartSnap.helperPrefix)\(i)"] != nil { i += 1 }
            let n = "\(SmartSnap.helperPrefix)\(i)"
            declared.insert(n)
            before.append(Statement(line: st.line, name: n, ctor: ctor, args: args.map { RawArg(key: nil, text: $0) },
                                    attrs: (hidden ? [RawArg(key: nil, text: "hidden")] : []) + [RawArg(key: "showLabel", text: "false")]))
            return n
        }
        func set(_ ctor: String, _ args: [String]) { s.ctor = ctor; s.args = args.map { RawArg(key: nil, text: $0) } + s.args.filter { $0.key != nil } }
        func take(_ keys: String...) -> String? {
            guard let i = s.args.firstIndex(where: { $0.key.map(keys.contains) ?? false }) else { return nil }
            return s.args.remove(at: i).text
        }
        // 求交点时按直线算：延长线上的交点也要有
        func line(_ a: String, _ b: String) -> String { joining(a, b) ?? helper(s.ctor == "intersection" ? "line" : "segment", [a, b]) }
        func fresh(_ t: String) -> Statement? { before.first { $0.name == t } }
        var pos: [String] { s.args.filter { $0.key == nil }.map(\.text) }

        let c = s.ctor
        if !Self.ownKeys.contains(c) {
            for a in s.args { if let k = a.key, Self.styleKeys.contains(k) { s.attrs.append(a) } }
            s.args.removeAll { $0.key.map(Self.styleKeys.contains) ?? false }
        }
        if let n = Self.renamed[c] { s.ctor = n }
        if ["polygon"].contains(s.ctor) || Self.shapes.contains(s.ctor), pos.count == 1, let t = pos.first, t.hasPrefix("["), t.hasSuffix("]") {
            set(s.ctor, try ConstructionScript.splitArgs(String(t.dropFirst().dropLast()), line: st.line).map(\.text))
        }
        if ["segment", "line", "ray", "vector", "midpoint", "perpendicularBisector"].contains(s.ctor), pos.count == 1, let e = ends(pos[0]) ?? split(pos[0]) { set(s.ctor, e) }
        // 没画出来的 BC：现成的线，或者补一条隐藏的
        if !["point", "text", "function"].contains(s.ctor), !Self.shapes.contains(s.ctor) {
            for i in s.args.indices where s.args[i].key == nil || s.args[i].key == "line" {
                let t = s.args[i].text
                if let e = split(t) { s.args[i].text = line(e[0], e[1]) }
                else if let o = t.firstIndex(of: "("), t.hasSuffix(")"), Self.nested.contains(String(t[..<o])), var inner = try ConstructionScript.statements(t).first, inner.ctor == t[..<o] {
                    let n = helper("", [])
                    before.removeLast()
                    inner.name = n; inner.line = st.line
                    inner.attrs += [RawArg(key: nil, text: "hidden"), RawArg(key: "showLabel", text: "false")]
                    before += try natural(inner)
                    s.args[i].text = n
                }
                else if t.hasPrefix("("), t.hasSuffix(")"), s.ctor != "iterate", let xy = try? ConstructionScript.splitArgs(String(t.dropFirst().dropLast()), line: st.line), xy.count == 2 { s.args[i].text = helper("point", xy.map(\.text)) }
            }
        }
        let p = pos, k = p.map { t in fresh(t).map { ["segment", "line", "ray", "perpendicular", "parallel", "perpendicularBisector", "angleBisector", "tangent"].contains($0.ctor) ? .line : $0.ctor.lowercased().contains("circle") && $0.ctor != "pointOnCircle" || $0.ctor == "compass" ? .circle : .point } ?? kind(t) }
        func points(_ r: Range<Int>) -> Bool { r.upperBound <= k.count && r.allSatisfy { k[$0] == .point } }
        let onCurve: [ObjectKind] = [.circle, .arc, .conic, .function, .polygon]

        switch s.ctor {
        case _ where Self.centers.contains(s.ctor): set("triangleCenter", p + [s.ctor])
        case "angleMark":
            if let i = s.attrs.firstIndex(where: { $0.key == "radius" }), !s.args.contains(where: { $0.key == "radius" }) { s.args.append(s.attrs.remove(at: i)) }
        case "rightAngle": s.ctor = "angleMark"; s.attrs.append(RawArg(key: "right", text: "true"))
        case "circle":
            if p.count == 1, let r = take("r", "radius") { set("circleRadius", [p[0], expr(r)]) }
        case "foot":
            let l = take("line", "to") ?? (p.count == 2 && k[1] == .line ? p[1] : nil)
            guard let l, let q = p.first else { break }
            if let e = ends(l) ?? fresh(l).flatMap({ ["segment", "line", "ray"].contains($0.ctor) ? $0.args.map(\.text) : nil }) { set("foot", [q] + e) } else { set("intersection", [helper("perpendicular", [l, q]), l]) }
        case "perpendicular", "parallel":
            if p.count == 3, points(0..<3) { set(s.ctor, [line(p[1], p[2]), p[0]]) }
            else if p.count == 2, k[0] == .point, k[1] == .line { set(s.ctor, [p[1], p[0]]) }
        case "tangent":
            if p.count >= 2, k[0] == .point, let x = k[1], onCurve.contains(x) { set("tangent", [p[1], p[0]] + p.dropFirst(2)) }
        case "intersection":
            if p.count == 4, points(0..<4) { set("intersection", [line(p[0], p[1]), line(p[2], p[3])]) }
            // 没说要第几个交点：取现在真有的那个（圆心在线段端点上时，第 0 个常常落在线段外面）
            if p.count == 2, k.contains(where: { $0 != .line }), let a = names[plain(p[0])], let b = names[plain(p[1])] {
                var t = sketch
                let tries = (0..<4).map { t.add(.intersection(a: a, b: b, branch: $0), name: "?\($0)", hidden: true) }
                let g = Solver.solve(t).geometry
                if let i = tries.firstIndex(where: { if case .point? = g[$0] { return true }; return false }), i > 0 { set("intersection", p + ["\(i)"]) }
            }
        case "pointOn", "pointOnLine", "pointOnCircle", "pointOnCurve":
            var a = p
            if a.count >= 2, points(0..<2) { a = [line(p[0], p[1])] + p.dropFirst(2) }
            if let t = take("t", "ratio", "angle", "x", "at") { a.append(t) }
            guard let on = a.first else { break }
            let what = kind(on) ?? (fresh(on) != nil ? k.first ?? .line : nil) ?? (fresh(on) != nil ? .line : nil)
            let ctor = what == .line ? "pointOnLine" : what == .circle ? "pointOnCircle" : what == nil ? s.ctor : "pointOnCurve"
            if a.count == 1, ctor != "pointOnCurve" { a.append(ctor == "pointOnLine" ? "0.4" : "1") }
            // 圆上的角是弧度；写 60、90 的是把它当成了度
            if ctor == "pointOnCircle", a.count == 2, let v = number(a[1]), v.rounded() == v, abs(v) >= 15, Int(v) % 5 == 0 { a[1] = "\(v / 180 * .pi)" }
            // 位置写成式子（"1-2*dist(A,E)/dist(A,C)"、滑块 "t"）：按坐标公式作
            // 滑块没加引号也认
            if a.count == 2, !a[1].hasPrefix("\""), a[1].split(whereSeparator: { !($0.isLetter || $0.isNumber || $0 == "_") }).contains(where: { names[String($0)] != nil }) { a[1] = expr(a[1]) }
            if a.count == 2, a[1].hasPrefix("\""), let v = ConstructionScript.unquote(a[1]) {
                if ctor == "pointOnLine", let e = ends(a[0]) ?? fresh(a[0]).flatMap({ ["segment", "line", "ray"].contains($0.ctor) ? $0.args.map(\.text) : nil }) {
                    set("point", ["x", "y"].map { "\"\($0)(\(e[0]))+(\($0)(\(e[1]))-\($0)(\(e[0])))*(\(v))\"" })
                    break
                }
                if ctor == "pointOnCircle", let id = names[plain(a[0])], let o = center(id) {
                    set("point", ["\"x(\(o))+radius(\(a[0]))*cos(\(v))\"", "\"y(\(o))+radius(\(a[0]))*sin(\(v))\""])
                    break
                }
            }
            set(ctor, a)
        case "compass":
            // compass(C, "2*dist(A,E)")：半径写成式子
            if p.count == 2, k[1] == nil { set("circleRadius", [p[0], expr(p[1])]) }
        case "reflect", "reflectPoint":
            if p.count == 3, points(1..<3) { set("reflect", [p[0], line(p[1], p[2])]) }
            else if p.count == 2, k[1] == .point { s.ctor = "reflectPoint" }
            else if p.count == 2, k[1] == .line { s.ctor = "reflect" }
        case "translate":
            if p.count == 3, k[0] == .point, k[1] == nil, let dx = number(p[1]), let dy = number(p[2]) { set("point", ["\"x(\(p[0]))+(\(dx))\"", "\"y(\(p[0]))+(\(dy))\""]) }
        case "text":
            if let i = p.firstIndex(where: { $0.hasPrefix("\"") }), p.count == 3 {
                set("text", p.enumerated().filter { $0.offset != i }.map(\.element))
                if !s.attrs.contains(where: { $0.key == "label" }) { s.attrs.append(RawArg(key: "label", text: p[i])) }
            } else if p.count == 2, p.contains(where: { $0.hasPrefix("\"") }), p.allSatisfy({ Double($0) != nil || ConstructionScript.unquote($0).map { t in t.contains("(") } == true }) {
                // 位置跟着图形走的文字：看不见的点，字写在它的标注里
                set("point", p.map(expr))
                s.attrs.append(RawArg(key: "dot", text: "false"))
            }
        case "sector": s.ctor = "arc"; s.args.append(RawArg(key: "sector", text: "true"))
        case "semicircle": if p.count == 2 { set("arc", [helper("midpoint", p), p[1], p[0]]) }      // AB 从左到右时画在上面
        case "altitude": if p.count == 3 { set("segment", [p[0], helper("foot", p)]) }
        case "median": if p.count == 3 { set("segment", [p[0], helper("midpoint", [p[1], p[2]])]) }
        case "ellipse":
            if let a = take("a") ?? (p.count == 2 && k[0] == nil ? p[0] : nil), let b = take("b") ?? p.last { set("conic", ["ellipse", expr(a), expr(b)]) }
        case "parabola": if p.count == 1, p[0].hasPrefix("\"") { s.ctor = "function" }
        case _ where Self.shapes.contains(s.ctor): return before + (try shape(s, p))
        default: break
        }
        return before + [s]
    }

    /// 一行画完的图形：缺的顶点作出来，边画好。写了名字的另外给一个多边形（用来量面积、填色）
    private mutating func shape(_ s: Statement, _ given: [String]) throws -> [Statement] {
        var out: [Statement] = [], p = given, size: String?
        func add(_ name: String?, _ ctor: String, _ args: [String], _ attrs: [RawArg] = []) { out.append(Statement(line: s.line, name: name.map(plain), ctor: ctor, args: args.map { RawArg(key: nil, text: $0) }, attrs: attrs)) }
        let need = ["triangle": 3, "equilateral": 3][s.ctor] ?? (s.ctor == "regular" ? 0 : 4)
        // 最后可以带一个数：长方形的高、菱形的角、正多边形的边数
        if let l = p.last, names[plain(l)] == nil, l.hasPrefix("\"") || Double(l) != nil { size = p.removeLast() }
        if let v = s.args.first(where: { ["height", "h", "angle", "n", "sides"].contains($0.key ?? "") })?.text { size = v }
        guard p.count >= 2, p.allSatisfy({ ConstructionScript.isIdentifier(plain($0)) || $0.hasPrefix("`") }) else { throw fail("\(s.ctor) 要写顶点的名字，例如 \(s.ctor)(A, B, C\(need == 3 ? "" : ", D"))") }
        for x in p { if let k = kind(x), k != .point { throw fail("\(x) 是\(k.chineseName)，\(s.ctor) 这里需要点") } }
        let n = s.ctor == "regular" ? size.flatMap { Int($0.replacingOccurrences(of: "\"", with: "")) } ?? max(3, p.count) : need
        guard n >= 3, n <= 60, p.count <= n else { throw fail("\(s.ctor) 的顶点数不对") }
        // 只写了两个点：后面的顶点按字母往下取
        var letters = (65...90).map { String(UnicodeScalar($0)!) }.drop { $0 != plain(p.last!) }.dropFirst() + (1...3).flatMap { i in (65...90).map { "\(UnicodeScalar($0)!)_\(i)" } }
        while p.count < n { let l = letters.removeFirst(); if names[l] == nil, !declared.contains(l) { p.append(l) } }
        let new = p.map { names[plain($0)] == nil }
        for x in p { declared.insert(plain(x)) }
        func have(_ i: Int) throws { if new[i] { throw fail("先写出 \(p[i]) 的位置，例如 \(p[i]) = point(\(i == 0 ? "0, 0" : i == 1 ? "4, 0" : "1, 3"))") } }
        func helper(_ ctor: String, _ args: [String]) -> String {
            var i = 1
            while declared.contains("\(SmartSnap.helperPrefix)\(i)") { i += 1 }
            let h = "\(SmartSnap.helperPrefix)\(i)"
            declared.insert(h)
            add(h, ctor, args, [RawArg(key: nil, text: "hidden"), RawArg(key: "showLabel", text: "false")])
            return h
        }
        try have(0)
        switch s.ctor {
        case "square", "equilateral", "regular":
            try have(1)
            for i in 2..<n where new[i] { add(p[i], "regularVertex", [p[0], p[1], "\(n)", "\(i)"]) }
        case "rectangle", "parallelogram", "rhombus":
            try have(1)
            if new[3] {
                if s.ctor == "rectangle" {
                    let e = joining(p[0], p[1]) ?? helper("segment", [p[0], p[1]])
                    let h = helper("perpendicular", [e, p[0]])
                    add(p[3], "pointOnLine", [h, size ?? "3"])
                } else if s.ctor == "rhombus" {
                    add(p[3], "rotate", [p[1], p[0], size.map { $0.hasPrefix("\"") ? $0 : "\"\($0)\"" } ?? "\"60\""])
                } else { try have(2); add(p[3], "translate", [p[2], p[1], p[0]]) }
            }
            if new[2] { add(p[2], "translate", [p[3], p[0], p[1]]) }
        default: for i in p.indices { try have(i) }
        }
        let skip: Set<String> = ["showLengths", "showAngles", "label", "showLabel", "fill", "pattern", "name", "size", "fontSize", "labelColor"]
        let edge = s.attrs.filter { !skip.contains($0.key ?? $0.text) }
        for i in p.indices {
            let a = p[i], b = p[(i + 1) % n], pair = Set([plain(a), plain(b)])
            if joining(a, b) != nil { continue }
            // 脚本里自己画了这条边的，不重复画
            if statements.contains(where: { $0.ctor == "segment" && $0.args.filter { $0.key == nil }.count == 2 && Set($0.args.filter { $0.key == nil }.map { plain($0.text) }) == pair }) { continue }
            let want = plain(a) + plain(b), ok = !declared.contains(want) && names[want] == nil && ConstructionScript.isIdentifier(want)
            if ok { declared.insert(want) }
            add(ok ? want : nil, "segment", [a, b], edge)
        }
        if s.name != nil || s.attrs.contains(where: { $0.key == "showAngles" || $0.key == "showLengths" }) { add(s.name, "polygon", p, [RawArg(key: "width", text: "0")] + (s.attrs.contains { $0.key == "fill" } ? [] : [RawArg(key: "fill", text: "0")]) + s.attrs.filter { ["fill", "color", "pattern", "label", "showLabel", "showLengths", "showAngles"].contains($0.key ?? "") }) }
        return out
    }
}
