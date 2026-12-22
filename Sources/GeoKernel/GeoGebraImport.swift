import Foundation

// MARK: - 导入 GeoGebra 文件
//
// .ggb 是 zip 包，主要内容是 geogebra.xml。<construction> 里按顺序排着三种东西：
//   <element>     自由对象（坐标、滑块的值……）和所有对象的样式、当时算出的结果（坐标、直线方程、二次曲线的系数）
//   <command>     命令：输入 → 输出，例如 Circle(A, B) → c
//   <expression>  表达式定义的对象，例如 f(x) = x^2
// 认识的命令转成我们的构造，拖动后关系不变；不认识的按存下的结果做成固定的图形；都不行的列在报告里。
// 格式见 GeoGebra 仓库的 doc/xsd/common.xsd。代码是照着格式自己写的，没有用 GeoGebra 的源码。

public enum GeoGebraImport {
    public struct Failure: Error, CustomStringConvertible {
        public var description: String
        public init(_ d: String) { description = d }
    }

    public struct Report: Sendable, Equatable {
        /// 按构造导入的对象个数（含只用来计算、不显示的数值）
        public var converted = 0
        /// 只按位置导入：拖动别的对象时它不再跟着变
        public var approximated: [String] = []
        /// 没有导入
        public var skipped: [String] = []
        /// 导入了，但算出来的位置和原文件对不上
        public var mismatched: [String] = []
        /// 其他提示
        public var notes: [String] = []

        /// 一句话的结果，放在状态栏
        public var summary: String {
            var s = "已导入 GeoGebra 文件"
            var parts: [String] = []
            if !approximated.isEmpty { parts.append("\(approximated.count) 个对象只按位置导入") }
            if !skipped.isEmpty { parts.append("\(skipped.count) 个没有导入") }
            if !mismatched.isEmpty { parts.append("\(mismatched.count) 个位置有出入") }
            if !parts.isEmpty { s += "：" + parts.joined(separator: "，") }
            return s
        }

        /// 详细说明；全部顺利导入时为 nil（只有一般提示时也不弹窗）
        public var details: String? {
            guard !(approximated.isEmpty && skipped.isEmpty && mismatched.isEmpty) else { return nil }
            var lines: [String] = []
            if !approximated.isEmpty {
                lines.append("只按位置导入（拖动别的对象时不再跟着变）：" + approximated.joined(separator: "、"))
            }
            if !skipped.isEmpty { lines.append("没有导入：" + skipped.joined(separator: "、")) }
            if !mismatched.isEmpty { lines.append("位置和原文件有出入，请检查：" + mismatched.joined(separator: "、")) }
            lines += notes
            return lines.isEmpty ? nil : lines.joined(separator: "\n")
        }
    }

    /// xml：geogebra.xml 的内容；files：包里的其他文件（图片）
    public static func convert(xml: String, files: [String: Data] = [:]) throws -> (sketch: Sketch, report: Report) {
        let root: MiniXMLNode
        do { root = try MiniXML.parse(xml) } catch { throw Failure("文件内容损坏，读不出来（\(error)）") }
        guard root.name == "geogebra" else { throw Failure("这不是 GeoGebra 文件") }
        guard let cons = root.first("construction") else { throw Failure("文件里没有图形") }
        // 有三维对象：转成三维画板的场景
        if cons.all("element").contains(where: { GGBSpaceBuilder.isSpatial($0["type"] ?? "") }) {
            let b = GGBSpaceBuilder()
            b.run(root: root, construction: cons)
            var s = Sketch()
            s.space = SpaceBoard(scenes: [b.scene])
            return (s, b.report)
        }
        let b = GGBBuilder(files: files)
        b.run(root: root, construction: cons)
        return (b.s, b.report)
    }
}

// MARK: - 转换

final class GGBBuilder {
    var s = Sketch()
    var report = GeoGebraImport.Report()
    let files: [String: Data]

    /// GeoGebra 的标签 → 我们的对象
    var ids: [String: UUID] = [:]
    /// 标签 → 它的 <element>（样式和存下的结果）
    var elements: [String: MiniXMLNode] = [:]
    /// 只用来计算的数值（距离、长度……）：标签 → 我们的表达式，引用时直接代入
    var numbers: [String: String] = [:]
    /// 角的度数（文字里显示用）：标签 → 我们的表达式（单位是度）
    var angleDegrees: [String: String] = [:]
    /// 函数：标签 → 关于 x 的表达式
    var functions: [String: String] = [:]
    /// 角度滑块：我们按度存，GeoGebra 的表达式里按弧度用
    var angleSliders: Set<String> = []
    var approximatedLabels: Set<String> = []
    /// Distance(A, B)、Length(线段) 得到的数值：两个端点（作圆时直接用“圆规”）
    var distancePairs: [String: (UUID, UUID)] = [:]
    /// 引用了别的对象的数值（我们的构造里只能用在文字中）
    var numbersWithObjects: Set<String> = []
    /// 翻译时是否用到了别的对象
    var usedObjects = false
    var helperIndex = 0
    var originID: UUID?
    var axesID: UUID?
    /// 列表：标签 → 每一项的写法（对象的标签，或 GeoGebra 的式子）
    var lists: [String: [String]] = [:]
    /// 坐标写成式子的点：标签 → 两个坐标
    var pointSources: [String: (String, String)] = [:]
    /// 三维导入借用这里的表达式翻译：x(A)、Volume(c) 这些由它回答
    var spatialCall: ((String, [String]) -> String?)?
    var view = (xZero: 400.0, yZero: 300.0, scale: 50.0, yscale: 50.0)

    init(files: [String: Data]) { self.files = files }

    // MARK: 主流程

    func run(root: MiniXMLNode, construction cons: MiniXMLNode) {
        readView(root)
        for el in cons.all("element") { if let l = el["label"] { elements[l] = el } }
        // 由命令或表达式得到的对象，它们的 <element> 只是样式
        var produced = Set<String>()
        for c in cons.children {
            if c.name == "command" { produced.formUnion(args(c.first("output"))) }
            if c.name == "expression", let l = c["label"] { produced.insert(l) }
        }
        for node in cons.children {
            switch node.name {
            case "element":
                guard let l = node["label"], !produced.contains(l), ids[l] == nil, numbers[l] == nil else { continue }
                independent(l, node)
            case "command": command(node)
            case "expression": expression(node)
            default: continue
            }
        }
        finish()
    }

    func finish() {
        if !s.isWellFormed { s.sortTopologically() }
        let g = Solver.evaluate(s)
        for o in s.objects where !approximatedLabels.contains(o.name) {
            guard let el = elements[o.name], let geo = g[o.id], let e = mismatch(geo, el) else { continue }
            if e > tolerance(el) { report.mismatched.append(o.name) }
        }
        if elements.values.contains(where: { $0.first("animation")?["playing"] == "true" }) {
            report.notes.append("原文件里有自动播放的动画，导入后请在属性栏里点“播放动画”。")
        }
        if elements.values.contains(where: { $0.first("condition") != nil }) {
            report.notes.append("原文件里有“满足条件才显示”的对象，导入后都按当时的显示状态处理。")
        }
    }

    // MARK: 视图

    func readView(_ root: MiniXMLNode) {
        guard let ev = root.all("euclidianView").first(where: { $0.first("coordSystem") != nil }) ?? root.find("euclidianView") else { return }
        if let cs = ev.first("coordSystem") {
            view.xZero = num(cs["xZero"]) ?? view.xZero
            view.yZero = num(cs["yZero"]) ?? view.yZero
            view.scale = num(cs["scale"]).flatMap { $0 > 0 ? $0 : nil } ?? view.scale
            view.yscale = num(cs["yscale"]).flatMap { $0 > 0 ? $0 : nil } ?? view.scale
        }
        let w = num(ev.first("size")?["width"]) ?? 800, h = num(ev.first("size")?["height"]) ?? 600
        s.view = ViewState(center: Vec2((w / 2 - view.xZero) / view.scale, (view.yZero - h / 2) / view.yscale), scale: view.scale)
        if abs(view.yscale / view.scale - 1) > 0.01 {
            report.notes.append("原文件横轴、纵轴的比例不同（1 : \(fmt(view.yscale / view.scale))），这里按相同的比例显示。")
        }
        if let bg = ev.first("bgColor"), let c = rgb(bg), c != RGBA(1, 1, 1) { s.background = c }
        let settings = ev.first("evSettings")
        let axesShown = settings?["axes"] == "true", grid = settings?["grid"] == "true"
        guard axesShown || grid else { return }
        var spec = AxesSpec(showGrid: grid)
        let axisNodes = ev.all("axis")
        spec.showXAxis = axesShown && axisNodes.first { $0["id"] == "0" }?["show"] != "false"
        spec.showYAxis = axesShown && axisNodes.first { $0["id"] == "1" }?["show"] != "false"
        spec.showNumbers = axisNodes.first { $0["id"] == "0" }?["showNumbers"] != "false"
        axesID = s.add(.axes(spec), name: "坐标系", label: LabelSpec(visible: false))
        _ = s.ensureAxisLines()
    }

    /// GeoGebra 里的 xAxis / yAxis
    func axisLine(_ i: Int) -> UUID {
        if axesID == nil {
            var spec = AxesSpec(showGrid: false)
            spec.showXAxis = false
            spec.showYAxis = false
            axesID = s.add(.axes(spec), name: "坐标系", label: LabelSpec(visible: false), hidden: true)
            s.objects.insert(s.objects.removeLast(), at: 0)
            _ = s.ensureAxisLines()
        }
        return s.objects.first {
            if case .axisLine(let a, let k) = $0.definition { return a == axesID && k == i }
            return false
        }!.id
    }

    /// 屏幕坐标（GeoGebra 的像素，y 向下）→ 世界坐标
    func world(screenX x: Double, y: Double) -> Vec2 {
        Vec2((x - view.xZero) / view.scale, (view.yZero - y) / view.yscale)
    }

    // MARK: 自由对象

    func independent(_ l: String, _ el: MiniXMLNode) {
        switch el["type"] ?? "" {
        case "point":
            guard let p = cachedPoint(el) else { report.skipped.append("\(l)（没有坐标的点）"); return }
            put(l, .freePoint(x: p.x, y: p.y))
            report.converted += 1
        case "numeric", "angle":
            slider(l, el)
        case "boolean": report.skipped.append("\(l)（复选框）")
        case "button", "textfield": report.skipped.append("\(l)（按钮、输入框）")
        case "image": image(l, el)
        default: approximate(l, why: "自由的\(typeName(el))")
        }
    }

    func slider(_ l: String, _ el: MiniXMLNode) {
        let isAngle = el["type"] == "angle"
        let sl = el.first("slider")
        // 角度：GeoGebra 存弧度（写了 ° 的除外），我们按度
        func value(_ s: String?) -> Double? {
            guard var t = s?.trimmingCharacters(in: .whitespaces), !t.isEmpty else { return nil }
            if t.hasSuffix("°") { t.removeLast(); return Double(t.trimmingCharacters(in: .whitespaces)) }
            guard let v = Double(t) else { return nil }
            return isAngle ? v * 180 / .pi : v
        }
        let v = value(el.first("value")?["val"]) ?? 0
        var lo = value(sl?["min"]) ?? (isAngle ? 0 : min(v, -5)), hi = value(sl?["max"]) ?? (isAngle ? 360 : max(v, 5))
        if lo > hi { swap(&lo, &hi) }
        var step = value(el.first("animation")?["step"]) ?? (isAngle ? 1 : 0.1)
        if step <= 0 { step = isAngle ? 1 : 0.1 }
        var pos = s.view.center
        if let sl, let x = num(sl["x"]), let y = num(sl["y"]) {
            // 固定在屏幕上的滑块：x、y 是屏幕像素（GeoGebra 写成 <slider absoluteScreenLocation="true">，旧文件用 fixed）
            let onScreen = sl["absoluteScreenLocation"] == "true" || sl["fixed"] == "true" || el.first("absoluteScreenLocation") != nil
            pos = onScreen ? world(screenX: x, y: y) : Vec2(x, y)
        }
        if isAngle { angleSliders.insert(l) }
        let id = put(l, .slider(value: v, min: lo, max: hi, step: step, x: pos.x, y: pos.y))
        // 没有滑块的数值（只在计算里用）在 GeoGebra 里不显示
        if sl == nil { s[id]?.hidden = true }
        report.converted += 1
    }

    func image(_ l: String, _ el: MiniXMLNode) {
        guard let file = el.first("file")?["name"], let data = files[file], let size = Self.pixelSize(data) else {
            report.skipped.append("\(l)（图片）"); return
        }
        var corners: [Int: Vec2] = [:]
        for c in el.all("startPoint") {
            let k = Int(c["number"] ?? "0") ?? 0
            if let x = num(c["x"]), let y = num(c["y"]) {
                corners[k] = Vec2(x, y) / (num(c["z"]) ?? 1)
            } else if let e = c["exp"], let id = ids[e], let p = geo(id)?.asPoint {
                corners[k] = p
            }
        }
        let c1 = corners[0] ?? s.view.center
        let width = corners[1].map { $0.distance(to: c1) } ?? size.w / view.scale
        let height = width * size.h / max(size.w, 1)
        let alpha = num(el.first("objColor")?["alpha"]).map { 1 - $0 } ?? 1
        put(l, .image(ImageSpec(center: c1 + Vec2(width / 2, height / 2), width: width, height: height,
                                opacity: alpha > 0 ? alpha : 1, data: data)))
        if corners.count > 2 || corners[1].map({ abs($0.y - c1.y) > 1e-9 }) == true {
            report.notes.append("图片 \(l) 在原文件里是斜放或拉伸的，这里按水平放置。")
        }
        report.converted += 1
    }

    /// PNG / JPEG 的像素尺寸
    static func pixelSize(_ d: Data) -> (w: Double, h: Double)? {
        let b = [UInt8](d.prefix(70_000))
        func be16(_ i: Int) -> Int { Int(b[i]) << 8 | Int(b[i + 1]) }
        if b.count > 24, b[0] == 0x89, b[1] == 0x50 {
            return (Double(be16(16) << 16 | be16(18)), Double(be16(20) << 16 | be16(22)))
        }
        if b.count > 4, b[0] == 0xFF, b[1] == 0xD8 {
            var i = 2
            while i + 9 < b.count {
                guard b[i] == 0xFF else { i += 1; continue }
                let m = b[i + 1]
                if (0xC0...0xCF).contains(m), m != 0xC4, m != 0xC8, m != 0xCC {
                    return (Double(be16(i + 7)), Double(be16(i + 5)))
                }
                i += 2 + be16(i + 2)
            }
        }
        return nil
    }

    // MARK: 表达式定义的对象

    func expression(_ node: MiniXMLNode) {
        guard let l = node["label"], let exp = node["exp"] else { return }
        let el = elements[l]
        let type = el?["type"] ?? ""
        switch type {
        case "function":
            var rhs = exp, variable = "x"
            if let (v, r) = Self.splitDefinition(exp) { variable = v; rhs = r }
            guard let e = construction(rhs, variable: variable, as: "x") else { report.skipped.append("\(l)（函数 \(exp)）"); return }
            functions[l] = e
            put(l, .function(expr: e, xMin: nil, xMax: nil))
            report.converted += 1
        case "numeric", "angle":
            if el?.first("slider") != nil || Double(exp.trimmingCharacters(in: .whitespaces)) != nil {
                if let el { slider(l, el) }
            } else if let e = { usedObjects = false; return expr(exp) }() {
                numbers[l] = "(\(e))"
                if usedObjects { numbersWithObjects.insert(l) }
                report.converted += 1
            } else {
                approximate(l, why: exp)
            }
        case "point":
            if let p = pointValue(exp) {
                put(l, .freePoint(x: p.x, y: p.y))
                report.converted += 1
            } else if let (x, y) = pointExpressions(exp) {
                pointSources[l] = (x, y)
                put(l, computed(x, y))
                report.converted += 1
            } else {
                approximate(l, why: exp)
            }
        case "text":
            text(l, exp, el)
        case "list":
            if !list(l, exp) { report.skipped.append("\(l)（列表 \(exp)）") }
        case "line", "conic":
            // 直接写方程的（y = 2x + 1、x² + y² = 4）本来就是固定的，按结果导入不丢东西
            if Self.isPlainEquation(exp) {
                if approximate(l, why: exp, quiet: true) { report.converted += 1 }
            } else if let d = lineEquation(l, exp) {
                put(l, d)
                report.converted += 1
            } else {
                approximate(l, why: exp)
            }
        default:
            approximate(l, why: exp)
        }
    }

    /// (a, b + 1) 这样跟着滑块、单元格动的坐标
    func pointExpressions(_ src: String) -> (String, String)? {
        let t = src.trimmingCharacters(in: .whitespaces)
        guard t.hasPrefix("("), t.hasSuffix(")") else { return nil }
        let p = Self.splitTopLevel(String(t.dropFirst().dropLast()), by: ",")
        guard p.count == 2, let x = construction(p[0]), let y = construction(p[1]) else { return nil }
        return (x, y)
    }

    /// 坐标是式子的点：先沿 x 轴走 x，再往上走 y
    func computed(_ x: String, _ y: String) -> Definition {
        .polarPoint(origin: helper(.polarPoint(origin: nil, r: x, angle: "0")), r: y, angle: "90")
    }

    /// x = a、y = a x + b，里面有滑块或算出来的数
    func lineEquation(_ l: String, _ exp: String) -> Definition? {
        let side = (exp.split(separator: ":", maxSplits: 1).last.map(String.init) ?? exp).split(separator: "=", omittingEmptySubsequences: false).map { $0.trimmingCharacters(in: .whitespaces) }
        guard side.count == 2, side[0] == "x" || side[0] == "y" else { return nil }
        var ends: [Definition]
        if side[0] == "x" {
            guard let e = construction(side[1]) else { return nil }
            ends = [computed(e, "0"), computed(e, "1")]
        } else {
            func at(_ x: Int) -> String { Self.replaceWord(side[1], "x", with: "(\(x))") }
            guard let a = value(at(0)), let b = value(at(1)), let c = value(at(3)), abs(a + 3 * (b - a) - c) < 1e-9 * max(1, abs(c)),
                  let p = construction(at(0)), let q = construction(at(1)) else { return nil }
            ends = [computed("0", p), computed("1", q)]
        }
        let d = Definition.lineThrough(a: helper(ends[0]), b: helper(ends[1]), kind: .line)
        guard let (_, e) = best(l, [d]), e < 1e-6 else { return nil }
        return d
    }

    /// 一列点的坐标：都写成式子（回归、相关系数用）
    func coordinates(_ src: String, _ f: (String) -> (String, String)?) -> ([String], [String])? {
        guard let l = items(src), l.count >= 2, l.count <= 40 else { return nil }
        let c = l.compactMap(f)
        return c.count == l.count ? (c.map(\.0), c.map(\.1)) : nil
    }

    /// n·Σxy − Σx·Σy；x、y 相同时就是 n·Σx² − (Σx)²
    static func moment(_ x: [String], _ y: [String]) -> String {
        func sum(_ v: [String]) -> String { "(" + v.map { "(\($0))" }.joined(separator: "+") + ")" }
        let both = zip(x, y).map { a, b in "(\(a))*(\(b))" }
        return "(\(x.count)*\(sum(both))-\(sum(x))*\(sum(y)))"
    }

    func text(_ l: String, _ exp: String, _ el: MiniXMLNode?) {
        let latex = el?.first("isLaTeX")?["val"] == "true"
        guard let content = textContent(exp, latex: latex) else { report.skipped.append("\(l)（文本 \(exp)）"); return }
        var pos = s.view.center
        if let el {
            if let sp = el.first("startPoint") {
                if let x = num(sp["x"]), let y = num(sp["y"]) { pos = Vec2(x, y) / (num(sp["z"]) ?? 1) }
                else if let e = sp["exp"], let id = ids[e], let p = geo(id)?.asPoint { pos = p }
            } else if let a = el.first("absoluteScreenLocation"), let x = num(a["x"]), let y = num(a["y"]) {
                pos = world(screenX: x, y: y)
            }
        }
        let id = put(l, .text(x: pos.x, y: pos.y))
        let color = s[id]?.style.color
        s[id]?.label = LabelSpec(text: content, visible: true, offset: .zero, fontSize: 16, color: color)
        report.converted += 1
    }

    /// GeoGebra 的文字："AB = " + Distance(A, B) → AB = {{dist(A,B)}}
    func textContent(_ exp: String, latex: Bool) -> String? {
        var out = ""
        for part in Self.splitTopLevel(exp, by: "+").map({ $0.trimmingCharacters(in: .whitespaces) }) {
            if part.count >= 2, part.hasPrefix("\""), part.hasSuffix("\"") {
                let t = String(part.dropFirst().dropLast())
                out += latex ? t : Self.plainToLatex(t)
            } else if let d = angleDegrees[part] ?? angleCall(part) {
                out += "{{\(d):1}}°"
            } else if let e = expr(part) {
                out += "{{\(e)}}"
            } else {
                return nil
            }
        }
        return out
    }

    /// Angle(A, B, C) 写在文字里：显示度数
    func angleCall(_ part: String) -> String? {
        guard part.hasPrefix("Angle(") || part.hasPrefix("Angle["), part.count > 7 else { return nil }
        let inner = String(part.dropFirst(6).dropLast())
        let a = Self.splitTopLevel(inner, by: ",").map { $0.trimmingCharacters(in: .whitespaces) }
        guard a.count == 3, a.allSatisfy({ isPoint($0) }) else { return nil }
        return "angle(\(a[0]),\(a[1]),\(a[2]))"
    }

    // MARK: 命令

    func command(_ node: MiniXMLNode) {
        let name = node["name"] ?? ""
        let inp = args(node.first("input")).map { $0.trimmingCharacters(in: .whitespaces) }
        let out = args(node.first("output"))
        if out.count == 1, elements[out[0]]?["type"] == "list", list(out[0], "\(name)(\(inp.joined(separator: ",")))") { return }
        let ok = handle(name, inp, out)
        var done = 0
        for l in out where !l.isEmpty {
            if ids[l] != nil || numbers[l] != nil { if !approximatedLabels.contains(l) { done += 1 } } else { approximate(l, why: name) }
        }
        if ok { report.converted += done }
    }

    // swiftlint:disable:next cyclomatic_complexity function_body_length
    func handle(_ name: String, _ inp: [String], _ out: [String]) -> Bool {
        guard let first = out.first, !first.isEmpty || out.count > 1 else { return false }
        // Polygon(列表)、Polyline(列表)
        var inp = inp
        if ["Polygon", "Polyline", "PolyLine"].contains(name), inp.count == 1, let all = items(inp[0]) { inp = all }
        let pts = inp.map { point($0) }
        let allPoints = !pts.isEmpty && pts.allSatisfy { $0 != nil }
        func P(_ i: Int) -> UUID { pts[i]! }

        switch name {
        case "Point":
            guard let path = inp.first.flatMap({ ids[$0] ?? line($0) }), let d = pathPoint(first, path: path) else { return false }
            put(first, d)
        case "PointIn":
            guard let p = elements[first].flatMap(cachedPoint) else { return false }
            put(first, .freePoint(x: p.x, y: p.y))

        case "Midpoint", "Center", "Centre":
            if inp.count == 2, allPoints { put(first, .midpoint(a: P(0), b: P(1))); break }
            guard inp.count == 1, let id = ids[inp[0]], let d = s[id]?.definition else { return false }
            switch d {
            case .lineThrough(let a, let b, .segment), .lineThrough(let a, let b, .vector): put(first, .midpoint(a: a, b: b))
            case .circle(let c, _), .circleRadius(let c, _), .compassCircle(let c, _, _), .arc(let c, _, _, _): put(first, .midpoint(a: c, b: c))
            case .ellipse(let f1, let f2, _), .hyperbola(let f1, let f2, _): put(first, .midpoint(a: f1, b: f2))
            case .circle3(let a, let b, let c): put(first, .triangleCenter(a: a, b: b, c: c, kind: .circumcenter))
            case .incircle(let a, let b, let c): put(first, .triangleCenter(a: a, b: b, c: c, kind: .incenter))
            default: return false
            }

        case "Intersect", "IntersectPath":
            guard inp.count >= 2, let a = curve(inp[0]), let b = curve(inp[1]) else { return false }
            let index = inp.count >= 3 ? Int(inp[2]).map { $0 - 1 } : nil
            for (k, l) in out.enumerated() where !l.isEmpty {
                let cands = (0..<8).map { Definition.intersection(a: a, b: b, branch: $0) }
                let fallback = index ?? k
                put(l, best(l, cands)?.0 ?? cands[min(max(fallback, 0), 7)])
            }

        case "Segment", "Ray", "Line", "Vector":
            guard inp.count == 2, let a = pts[0] else { return false }
            let kind: LineKind = ["Segment": .segment, "Ray": .ray, "Line": .line, "Vector": .vector][name]!
            if let b = pts[1] {
                put(first, .lineThrough(a: a, b: b, kind: kind))
            } else if name == "Line", let l = line(inp[1]) {
                put(first, .parallel(line: l, point: a))
            } else {
                return false
            }

        case "OrthogonalLine", "PerpendicularLine":
            guard inp.count == 2 else { return false }
            if let p = pts[0], let l = line(inp[1]) { put(first, .perpendicular(line: l, point: p)) }
            else if let p = pts[1], let l = line(inp[0]) { put(first, .perpendicular(line: l, point: p)) }
            else { return false }

        case "LineBisector", "PerpendicularBisector":
            if inp.count == 2, allPoints { put(first, .perpendicularBisector(a: P(0), b: P(1))); break }
            guard inp.count == 1, let (a, b) = endpoints(inp[0]) else { return false }
            put(first, .perpendicularBisector(a: a, b: b))

        case "AngularBisector", "AngleBisector":
            guard inp.count == 3, allPoints else { return false }
            put(first, .angleBisector(a: P(0), vertex: P(1), c: P(2)))

        case "Tangent":
            guard inp.count == 2 else { return false }
            let (p, c): (UUID?, UUID?) = pts[0] != nil ? (pts[0], curve(inp[1])) : (pts[1], curve(inp[0]))
            guard let p, let c else { return false }
            for (k, l) in out.enumerated() where !l.isEmpty {
                let cands = (0..<4).map { Definition.tangent(curve: c, point: p, branch: $0) }
                put(l, best(l, cands)?.0 ?? cands[min(k, 3)])
            }

        case "Circle":
            if inp.count == 3, allPoints { put(first, .circle3(a: P(0), b: P(1), c: P(2))); break }
            guard inp.count == 2, let c = pts[0] else { return false }
            if let b = pts[1] { put(first, .circle(center: c, through: b)) }
            else if let (a, b) = endpoints(inp[1]) ?? distancePairs[inp[1]] { put(first, .compassCircle(center: c, a: a, b: b)) }
            else if let r = construction(inp[1]) { put(first, .circleRadius(center: c, radius: r)) }
            else { return false }

        case "Incircle":
            guard inp.count == 3, allPoints else { return false }
            put(first, .incircle(a: P(0), b: P(1), c: P(2)))

        case "CircleArc", "CircularArc", "CircleSector", "CircularSector":
            guard inp.count == 3, allPoints else { return false }
            put(first, .arc(center: P(0), start: P(1), end: P(2), sector: name.contains("Sector")))

        case "CircumcircleArc", "CircumcircularArc", "CircumcircleSector", "CircumcircularSector":
            guard inp.count == 3, allPoints, let a = geo(P(0))?.asPoint, let b = geo(P(1))?.asPoint, let c = geo(P(2))?.asPoint else { return false }
            let o = helper(.triangleCenter(a: P(0), b: P(1), c: P(2), kind: .circumcenter))
            let ccw = (b - a).cross(c - a) > 0   // A → B → C 逆时针：弧从 A 逆时针到 C
            put(first, .arc(center: o, start: ccw ? P(0) : P(2), end: ccw ? P(2) : P(0), sector: name.contains("Sector")))

        case "Semicircle":
            guard inp.count == 2, allPoints else { return false }
            // 在 AB 的左侧（A 在左、B 在右时是上方）：从 B 逆时针到 A
            put(first, .arc(center: helper(.midpoint(a: P(0), b: P(1))), start: P(1), end: P(0), sector: false))

        case "Polygon":
            return polygon(inp, out)

        case "Polyline", "PolyLine":
            guard inp.count >= 2, allPoints else { return false }
            // 我们没有折线：拆成线段，只有第一段显示 GeoGebra 的标签
            for i in 0..<(inp.count - 1) {
                let id = put(i == 0 ? first : "\(first)_\(i + 1)", .lineThrough(a: P(i), b: P(i + 1), kind: .segment), styleFrom: first)
                if i > 0 { s[id]?.label.visible = false }
            }

        case "TriangleCenter":
            let kinds: [Int: TriangleCenterKind] = [1: .incenter, 2: .centroid, 3: .circumcenter, 4: .orthocenter]
            guard inp.count == 4, pts[0] != nil, pts[1] != nil, pts[2] != nil, let k = Int(inp[3]).flatMap({ kinds[$0] }) else { return false }
            put(first, .triangleCenter(a: P(0), b: P(1), c: P(2), kind: k))
        case "Centroid":
            guard inp.count == 1, let id = ids[inp[0]], case .polygon(let v)? = s[id]?.definition, v.count == 3 else { return false }
            put(first, .triangleCenter(a: v[0], b: v[1], c: v[2], kind: .centroid))

        case "Ellipse", "Hyperbola":
            guard inp.count == 3, allPoints else { return false }
            put(first, name == "Ellipse" ? .ellipse(f1: P(0), f2: P(1), through: P(2)) : .hyperbola(f1: P(0), f2: P(1), through: P(2)))
        case "Parabola":
            guard inp.count == 2, let f = pts[0], let l = line(inp[1]) else { return false }
            put(first, .parabola(focus: f, directrix: l))

        case "Rotate", "Mirror", "Reflect", "Translate", "Dilate":
            return transform(name, inp, out)

        case "Locus":
            guard inp.count == 2, let q = pts[0], let d = ids[inp[1]] else { return false }
            put(first, .locus(tracer: q, driver: d, samples: 300))

        case "Angle":
            guard inp.count == 3, allPoints else { return false }
            let n = pts.map { s[$0!]!.name }
            let deg = "angle(\(n[0]),\(n[1]),\(n[2]))"
            let r = (num(elements[first]?.first("arcSize")?["val"]) ?? 30) * 2 / 3
            let id = put(first, .angleMark(a: P(0), vertex: P(1), c: P(2), radius: r))
            numbers[first] = "(\(deg)*pi/180)"
            numbersWithObjects.insert(first)
            angleDegrees[first] = deg
            if let el = elements[first], let mode = el.first("labelMode")?["val"], mode == "1" || mode == "2" {
                s[id]?.label.text = (mode == "1" ? "\(first)=" : "") + "{{\(deg):1}}^\\circ"
            }

        case "Distance", "Length", "Radius", "Area", "Perimeter", "Slope":
            guard let e = measure(name, inp) else { return false }
            numbers[first] = e
            numbersWithObjects.insert(first)
            if name == "Distance", let a = point(inp[0]), let b = point(inp[1]) { distancePairs[first] = (a, b) }
            if name == "Length", let ab = endpoints(inp[0]) { distancePairs[first] = ab }

        case "Function":
            guard inp.count == 3, let f = functions[inp[0]], let a = value(inp[1]), let b = value(inp[2]) else { return false }
            functions[first] = f
            put(first, .function(expr: f, xMin: a, xMax: b))

        case "Root", "Roots", "Extremum":
            guard let f = inp.first.flatMap({ curve($0) }), s[f]?.kind == .function else { return false }
            let kind: FunctionPointKind = name.hasPrefix("Root") ? .zero : .extremum
            for (k, l) in out.enumerated() where !l.isEmpty {
                let cands = (0..<16).map { Definition.functionPoint(curve: f, kind: kind, index: $0) }
                put(l, best(l, cands)?.0 ?? cands[k])
            }

        case "Derivative":
            guard let src = inp.first.flatMap({ functions[$0] }) else { return false }
            let times = inp.count >= 2 ? (value(inp[1], sliders: false).map { Int($0) } ?? 0) : 1
            guard (1...4).contains(times), var e = try? ExprParser.parse(src) else { return false }
            for _ in 0..<times { guard let d = try? Symbolic.derivative(e) else { return false }; e = d }
            functions[first] = e.latex
            put(first, .function(expr: e.latex, xMin: nil, xMax: nil))

        case "Integral", "IntegralBetween":
            // 定积分：画出阴影区域（数值本身不导入）
            let k = name == "Integral" ? 1 : 2
            guard inp.count == k + 2, let f = curve(inp[0]), s[f]?.kind == .function else { return false }
            let g = k == 2 ? curve(inp[1]) : nil
            guard k == 1 || g != nil, let a = construction(inp[k]), let b = construction(inp[k + 1]) else { return false }
            put(first, .region(upper: f, lower: g, a: a, b: b))

        case "Curve", "CurveCartesian":
            guard inp.count == 5, let a = value(inp[3]), let b = value(inp[4]),
                  let x = construction(inp[0], variable: inp[2], as: "t"), let y = construction(inp[1], variable: inp[2], as: "t") else { return false }
            put(first, .parametric(x: x, y: y, tMin: a, tMax: b))

        case "BarChart":
            guard inp.count == 2, let w = value(inp[1]), w > 0, let all = items(inp[0]), !all.isEmpty else { return false }
            let v = all.compactMap { value($0) }
            guard v.count == all.count else { return false }
            for (x, n) in Dictionary(grouping: v, by: { $0 }).mapValues(\.count).sorted(by: { $0.key < $1.key }) {
                let c = [Vec2(x - w / 2, 0), Vec2(x + w / 2, 0), Vec2(x + w / 2, Double(n)), Vec2(x - w / 2, Double(n))].map { helper(.freePoint(x: $0.x, y: $0.y)) }
                let label = "\(first)_\(fmt(x))"
                let id = put(label, .polygon(points: c), styleFrom: first)
                s[id]?.label.visible = false
                approximatedLabels.insert(label)
            }
            numbers[first] = "(\(fmt(Double(v.count) * w)))"
            approximatedLabels.insert(first)
            report.approximated.append("\(first)（条形图）")

        case "FitLineY", "FitLine":
            // 坐标都由数值、滑块算出来的点：回归直线跟着变
            guard inp.count == 1, let (x, y) = coordinates(inp[0], { pointSources[$0] ?? pointValue($0).map { (fmt($0.x), fmt($0.y)) } }) else { return false }
            let xx = Self.moment(x, x), xy = Self.moment(x, y), n = Double(x.count)
            func mean(_ v: [String]) -> String { "((" + v.map { "(\($0))" }.joined(separator: "+") + ")/\(fmt(n)))" }
            let m = "(\(xy)/\(xx))"
            put(first, .lineThrough(a: helper(computed(mean(x), mean(y))), b: helper(computed("(\(mean(x))+1)", "(\(mean(y))+\(m))")), kind: .line))

        case "PMCC", "CorrelationCoefficient":
            guard inp.count == 1, let (x, y) = coordinates(inp[0], { l in
                pointSources[l] ?? pointValue(l).map { (fmt($0.x), fmt($0.y)) } ?? (isPoint(l) ? ("x(\(l))", "y(\(l))") : nil)
            }) else { return false }
            numbers[first] = "(\(Self.moment(x, y))/sqrt(\(Self.moment(x, x))*\(Self.moment(y, y))))"
            numbersWithObjects.insert(first)

        case "Element", "First", "Last":
            guard let t = listElement(name, inp) else { return false }
            if let id = point(t) { put(first, .midpoint(a: id, b: id)) }
            else if let e = expr(t) { numbers[first] = "(\(e))"; if usedObjects { numbersWithObjects.insert(first) } }
            else { return false }

        default:
            usedObjects = false
            guard let e = listNumber(name, inp) else { return false }
            numbers[first] = e
            if usedObjects { numbersWithObjects.insert(first) }
        }
        return true
    }

    // MARK: 列表

    /// f(…) 或旧写法 f[…] → 名字和参数
    static func call(_ src: String) -> (name: String, args: [String])? {
        let t = src.trimmingCharacters(in: .whitespaces)
        guard let open = t.firstIndex(where: { $0 == "[" || $0 == "(" }), t.last == "]" || t.last == ")" else { return nil }
        let name = String(t[..<open])
        guard let f = name.first, f.isLetter, name.allSatisfy({ $0.isLetter || $0.isNumber || $0 == "_" }) else { return nil }
        let inner = String(t[t.index(after: open)..<t.index(before: t.endIndex)])
        // 括号要正好配到最后：Element(a, 1) + Element(b, 2) 不是一次调用
        var depth = 1
        for ch in inner { if ch == "(" || ch == "[" { depth += 1 } else if ch == ")" || ch == "]" { depth -= 1; if depth == 0 { return nil } } }
        return (name, splitTopLevel(inner, by: ",").map { $0.trimmingCharacters(in: .whitespaces) })
    }

    /// 一个列表的每一项；不是列表时为 nil
    func items(_ src: String) -> [String]? {
        let t = src.trimmingCharacters(in: .whitespaces)
        if let l = lists[t] { return l }
        if t.hasPrefix("{"), t.hasSuffix("}") {
            let inner = String(t.dropFirst().dropLast())
            return inner.trimmingCharacters(in: .whitespaces).isEmpty ? [] : Self.splitTopLevel(inner, by: ",").map { $0.trimmingCharacters(in: .whitespaces) }
        }
        guard let (name, a) = Self.call(t) else { return nil }
        func count(_ i: Int) -> Int? { a.indices.contains(i) ? value(a[i]).map { Int($0.rounded()) } : nil }
        switch name {
        case "Sequence", "序列":
            if a.count <= 3, let x = value(a[0]) {      // Sequence(5)、Sequence(2, 8)
                let lo = a.count == 1 ? 1 : x, hi = a.count == 1 ? x : value(a[1]) ?? x, step = a.count == 3 ? value(a[2]) ?? 1 : 1
                guard step != 0, (hi - lo) / step >= 0, (hi - lo) / step < 400 else { return nil }
                return stride(from: lo, through: hi + step * 1e-9, by: step).map(fmt)
            }
            guard a.count == 4 || a.count == 5, let lo = value(a[2]), let hi = value(a[3]), let step = a.count == 5 ? value(a[4]) : 1,
                  step != 0, (hi - lo) / step >= 0, (hi - lo) / step < 400 else { return nil }
            // 换成具体的数。用 [ ] 括起来的旧写法里也要换到
            return (0...Int((hi - lo) / step + 1e-9)).map { i in Self.replaceWord(a[0], a[1], with: "(\(fmt(lo + step * Double(i))))") }
        case "CellRange":
            guard a.count >= 2, let p = Self.cell(a[0]), let q = Self.cell(a[1]), q.0 >= p.0, q.1 >= p.1, (q.0 - p.0 + 1) * (q.1 - p.1 + 1) <= 400 else { return nil }
            return (p.0...q.0).flatMap { c in (p.1...q.1).map { Self.cellName(c, $0) } }.filter { elements[$0] != nil }
        case "Join":
            let parts = (a.count == 1 ? items(a[0]) ?? a : a).map(items)
            return parts.allSatisfy { $0 != nil } ? parts.flatMap { $0! } : nil
        case "Append":
            guard a.count == 2 else { return nil }
            if let l = items(a[0]) { return l + [a[1]] }
            return items(a[1]).map { [a[0]] + $0 }
        case "Reverse": return a.count == 1 ? items(a[0])?.reversed() : nil
        case "First", "Last":
            guard a.count == 2, let l = items(a[0]), let n = count(1), n >= 0 else { return nil }
            return name == "First" ? Array(l.prefix(n)) : Array(l.suffix(n))
        case "Take":
            guard let l = items(a[0]), let i = count(1), i >= 1, i <= l.count else { return nil }
            return Array(l[(i - 1)..<min(l.count, max(i - 1, count(2) ?? l.count))])
        default: return nil
        }
    }

    /// 表格单元格的名字：B12 → (1, 12)
    static func cell(_ s: String) -> (Int, Int)? {
        let letters = s.prefix { $0.isASCII && $0.isUppercase }
        guard !letters.isEmpty, let row = Int(s.dropFirst(letters.count)) else { return nil }
        return (letters.unicodeScalars.reduce(0) { $0 * 26 + Int($1.value) - 64 } - 1, row)
    }
    static func cellName(_ c: Int, _ row: Int) -> String {
        var n = c + 1, s = ""
        while n > 0 { s = String(UnicodeScalar(UInt8(65 + (n - 1) % 26))) + s; n = (n - 1) / 26 }
        return s + String(row)
    }

    /// Element(列表, 第几个)、First(列表)、Last(列表) 取到的那一项
    func listElement(_ name: String, _ a: [String]) -> String? {
        guard let l = a.first.flatMap(items), !l.isEmpty else { return nil }
        switch (name, a.count) {
        case ("Element", 2):
            guard let i = value(a[1]).map({ Int($0.rounded()) }), l.indices.contains(i - 1) else { return nil }
            return l[i - 1]
        case ("First", 1): return l.first
        case ("Last", 1): return l.last
        default: return nil
        }
    }

    /// 对一列数的统计 → 我们的表达式；里面的滑块、单元格照样联动
    func listNumber(_ name: String, _ a: [String]) -> String? {
        if let t = listElement(name, a) { return expr(t).map { "(\($0))" } }
        guard a.count == 1, let l = items(a[0]) else { return nil }
        if name == "Length" { return "(\(l.count))" }
        guard !l.isEmpty, l.count <= 80 else { return nil }
        if name == "Median" || name == "Mode" || name == "Q1" || name == "Q3" {
            // 要排序，写不成式子：数据固定的才算
            let v = l.compactMap { value($0, sliders: false) }.sorted(), n = v.count
            guard n == l.count, name == "Median" else { return nil }
            return "(\(fmt((v[(n - 1) / 2] + v[n / 2]) / 2)))"
        }
        let e = l.compactMap { expr($0) }
        guard e.count == l.count else { return nil }
        let sum = "(" + e.map { "(\($0))" }.joined(separator: "+") + ")", n = Double(e.count)
        func fold(_ f: String) -> String { e.dropFirst().reduce("(\(e[0]))") { "\(f)(\($0),\($1))" } }
        // 方差用平方的平均减去平均的平方，式子短
        let variance = "((" + e.map { "(\($0))^2" }.joined(separator: "+") + ")/\(fmt(n))-(\(sum)/\(fmt(n)))^2)"
        switch name {
        case "Sum": return sum
        case "Product": return "(" + e.map { "(\($0))" }.joined(separator: "*") + ")"
        case "mean", "Mean": return "(\(sum)/\(fmt(n)))"
        case "Max": return fold("max")
        case "Min": return fold("min")
        case "Variance", "variance": return variance
        case "SD", "stdevp": return "sqrt(\(variance))"
        case "stdev", "SampleSD": return n > 1 ? "sqrt(\(variance)*\(fmt(n))/\(fmt(n - 1)))" : nil
        default: return nil
        }
    }

    /// 列表拆成一个个对象画出来：点、线段、函数……；只有数的列表留着给别的式子用。认不出来时返回 false
    func list(_ l: String, _ src: String) -> Bool {
        guard let all = items(src) else { return false }
        lists[l] = all
        report.converted += 1
        let el = elements[l], shown = el?.first("show")?["object"] != "false"
        guard shown else { return true }
        var failed = 0, fixed = false
        for (i, t) in all.enumerated() {
            if let id = ids[t] {        // 本来就有的对象：列表显示着，它也显示
                if s[id]?.hidden == true { s[id]?.hidden = false }
                continue
            }
            if numbers[t] != nil { continue }
            let label = "\(l)_\(i + 1)"
            elements[label] = el
            if t.hasPrefix("(") {
                if let p = pointValue(t) { put(label, .freePoint(x: p.x, y: p.y)) }
                else if let p = pointValue(t, sliders: true) { put(label, .freePoint(x: p.x, y: p.y)); fixed = true }
            } else if let (name, a) = Self.call(t), name.first?.isUppercase == true, functions[name] == nil, listNumber(name, a) == nil {
                _ = handle(name, a, [label])
            } else if construction(t, variable: "x", as: "x") != nil, value(t) == nil, let e = construction(t, variable: "x", as: "x") {
                put(label, .function(expr: e, xMin: nil, xMax: nil))
            }
            elements[label] = nil
            if let id = ids[label] { s[id]?.label.visible = false } else if value(t) == nil { failed += 1 }
        }
        if fixed { report.approximated.append("\(l)（列表里的点跟着滑块动，这里固定在现在的位置）") }
        if failed > 0 { report.skipped.append("\(l) 里的 \(failed) 项") }
        return true
    }

    func polygon(_ inp: [String], _ out: [String]) -> Bool {
        guard let first = out.first, !first.isEmpty || out.count > 1 else { return false }
        var verts: [UUID]
        let pts = inp.map { point($0) }
        if inp.count == 3, let a = pts[0], let b = pts[1], let n = value(inp[2]).map({ Int($0.rounded()) }), n >= 3, n <= 100 {
            // 正多边形：输出里新的顶点按位置对应到第几个顶点
            verts = [a, b]
            var made: [Int: UUID] = [:]
            for l in out.dropFirst() where elements[l]?["type"] == "point" {
                let cands = (2..<n).filter { made[$0] == nil }.map { Definition.regularVertex(a: a, b: b, n: n, index: $0) }
                guard let (d, _) = best(l, cands) ?? cands.first.map({ ($0, 0.0) }), case .regularVertex(_, _, _, let k) = d else { continue }
                made[k] = put(l, d)
            }
            for k in 2..<n { verts.append(made[k] ?? helper(.regularVertex(a: a, b: b, n: n, index: k))) }
        } else {
            guard inp.count >= 3, pts.allSatisfy({ $0 != nil }) else { return false }
            verts = pts.map { $0! }
        }
        let poly = first.isEmpty ? helper(.polygon(points: verts)) : put(first, .polygon(points: verts))
        // 各条边：GeoGebra 的第 i 个输出是第 i 条边（顶点 i−1 → i）；正多边形的边按位置对应
        let edges = verts.indices.map { Definition.lineThrough(a: verts[$0], b: verts[($0 + 1) % verts.count], kind: .segment) }
        let segs = out.dropFirst().filter { !$0.isEmpty && elements[$0]?["type"] == "segment" }
        for (i, l) in segs.enumerated() {
            let d = inp.count == 3 && pts[2] == nil ? (best(l, edges)?.0 ?? edges[i % edges.count]) : edges[i % edges.count]
            put(l, d)
        }
        if !segs.isEmpty { s[poly]?.style.lineWidth = 0 }   // 边由线段画，和我们的多边形工具一样
        return true
    }

    func transform(_ name: String, _ inp: [String], _ out: [String]) -> Bool {
        guard inp.count >= 2, let src = ids[inp[0]], let srcObj = s[src], let first = out.first else { return false }
        let spec: TransformSpec
        switch name {
        case "Rotate":
            guard let deg = degrees(inp[1]), let c = inp.count >= 3 ? point(inp[2]) : Optional(origin()) else { return false }
            spec = .rotate(center: c, angle: deg)
        case "Mirror", "Reflect":
            guard let t = ids[inp[1]], let k = s[t]?.kind else { return false }
            if k == .point { spec = .reflectPoint(center: t) } else if k == .line { spec = .reflectLine(line: t) } else { return false }
        case "Translate":
            guard let v = ids[inp[1]], case .lineThrough(let a, let b, .vector)? = s[v]?.definition else { return false }
            spec = .translate(from: a, to: b)
        default:   // Dilate
            guard let f = construction(inp[1]), let c = inp.count >= 3 ? point(inp[2]) : Optional(origin()) else { return false }
            spec = .dilate(center: c, factor: f)
        }
        let main = first.isEmpty ? nil : put(first, .transformed(source: src, transform: spec, kind: srcObj.kind))
        // 多边形的像：其余输出是顶点和边的像，按位置对应
        var parts: [UUID] = []
        if case .polygon(let v) = srcObj.definition {
            parts = v + s.objects.filter {
                if case .lineThrough(let a, let b, .segment) = $0.definition {
                    return v.indices.contains { Set([v[$0], v[($0 + 1) % v.count]]) == Set([a, b]) }
                }
                return false
            }.map(\.id)
        }
        var extra = false
        for l in out.dropFirst() where !l.isEmpty {
            let cands = parts.compactMap { id in s[id].map { Definition.transformed(source: id, transform: spec, kind: $0.kind) } }
            guard let (d, _) = best(l, cands) else { continue }
            put(l, d)
            extra = true
        }
        if extra, let main { s[main]?.style.lineWidth = 0 }
        return main != nil || extra
    }

    /// Distance(A, B) 等度量 → 我们的表达式
    func measure(_ name: String, _ inp: [String]) -> String? {
        func n(_ l: String) -> String? { ids[l].flatMap { s[$0]?.name } }
        switch (name, inp.count) {
        case ("Distance", 2) where isPoint(inp[0]) && isPoint(inp[1]): return "dist(\(n(inp[0])!),\(n(inp[1])!))"
        case ("Length", 1):
            if let (a, b) = endpoints(inp[0]) { return "len(\(s[a]!.name),\(s[b]!.name))" }
            return nil
        case ("Radius", 1): return n(inp[0]).map { "radius(\($0))" }
        case ("Area", 1): return n(inp[0]).map { "area(\($0))" }
        case ("Perimeter", 1): return n(inp[0]).map { "perimeter(\($0))" }
        case ("Slope", 1): return n(inp[0]).map { "slope(\($0))" }
        default: return nil
        }
    }

    // MARK: 按结果导入

    /// 按文件里存的结果做成固定的图形。quiet：本来就是固定的（直接写的方程），不算“只按位置”
    @discardableResult
    func approximate(_ l: String, why: String, quiet: Bool = false) -> Bool {
        guard let el = elements[l] else { report.skipped.append("\(l)（\(why)）"); return false }
        var def: Definition?
        switch el["type"] ?? "" {
        case "point":
            if let p = cachedPoint(el) { def = .freePoint(x: p.x, y: p.y) }
        case "line":
            if let (a, b, c) = cachedLine(el) {
                let n2 = a * a + b * b
                let p0 = Vec2(-a * c / n2, -b * c / n2), dir = Vec2(-b, a).normalized
                def = .lineThrough(a: helper(.freePoint(x: p0.x, y: p0.y)), b: helper(.freePoint(x: p0.x + dir.x, y: p0.y + dir.y)), kind: .line)
            }
        case "conic":
            if let m = cachedConic(el) { def = staticConic(m) }
        case "numeric", "angle":
            if let v = num(el.first("value")?["val"]) {
                let isAngle = el["type"] == "angle"
                numbers[l] = "(\(fmt(v)))"
                if isAngle { angleDegrees[l] = fmt(v * 180 / .pi) }
                if quiet { return true }
                approximatedLabels.insert(l)
                // 显示在画面上的数值是统计图、矩形和之类的图形，我们画不出来
                if el.first("show")?["object"] == "true", el.first("slider") == nil {
                    report.skipped.append("\(l)（\(why)）")
                } else {
                    report.approximated.append("\(l)（\(why)）")
                }
                return true
            }
        default: break
        }
        guard let def else { report.skipped.append("\(l)（\(why)）"); return false }
        put(l, def)
        if !quiet { approximatedLabels.insert(l); report.approximated.append("\(l)（\(why)）") }
        return true
    }

    /// 二次曲线 A0x² + A1y² + A2 + 2A3xy + 2A4x + 2A5y = 0 → 用辅助点作出的圆、椭圆、双曲线、抛物线
    func staticConic(_ m: [Double]) -> Definition? {
        let (A0, A1, A2, A3, A4, A5) = (m[0], m[1], m[2], m[3], m[4], m[5])
        let scaleM = max(abs(A0), abs(A1), abs(A3), 1e-300)
        let det = A0 * A1 - A3 * A3
        // 特征值、特征向量（对称矩阵）
        let mid = (A0 + A1) / 2, rad = (((A0 - A1) / 2) * ((A0 - A1) / 2) + A3 * A3).squareRoot()
        let l1 = mid + rad, l2 = mid - rad
        func eigen(_ l: Double) -> Vec2 {
            let u = Vec2(A3, l - A0), w = Vec2(l - A1, A3)
            let v = u.lengthSquared > w.lengthSquared ? u : w
            return v.lengthSquared > 1e-300 ? v.normalized : Vec2(1, 0)
        }
        func pt(_ p: Vec2) -> UUID { helper(.freePoint(x: p.x, y: p.y)) }
        if abs(det) > 1e-10 * scaleM * scaleM {
            let c = Vec2((-A4 * A1 + A5 * A3) / det, (-A5 * A0 + A4 * A3) / det)
            let k = A2 + A4 * c.x + A5 * c.y
            let e1 = eigen(l1), e2 = e1.perp
            let q1 = -k / l1, q2 = -k / l2   // 半轴的平方（带符号）
            if det > 0 {
                guard q1 > 0, q2 > 0 else { return nil }
                if abs(q1 - q2) < 1e-9 * max(q1, q2) {
                    return .circleRadius(center: pt(c), radius: fmt(q1.squareRoot()))
                }
                let (a2, b2, dir) = q1 > q2 ? (q1, q2, e1) : (q2, q1, e2)
                let f = (a2 - b2).squareRoot()
                return .ellipse(f1: pt(c + dir * f), f2: pt(c - dir * f), through: pt(c + dir * a2.squareRoot()))
            }
            // 双曲线：实轴方向是“半轴平方”为正的那个
            let (a2, b2, dir) = q1 > 0 ? (q1, -q2, e1) : (q2, -q1, e2)
            guard a2 > 0, b2 > 0 else { return nil }
            let f = (a2 + b2).squareRoot()
            return .hyperbola(f1: pt(c + dir * f), f2: pt(c - dir * f), through: pt(c + dir * a2.squareRoot()))
        }
        // 抛物线：一个特征值为 0。轴方向 e2（对应 0），在 (u, v) 坐标里 λ(u − u0)² = −2E(v − v0)
        let (lam, e1) = abs(l1) > abs(l2) ? (l1, eigen(l1)) : (l2, eigen(l2))
        guard abs(lam) > 1e-12 else { return nil }
        let e2 = e1.perp
        let D = Vec2(A4, A5).dot(e1), E = Vec2(A4, A5).dot(e2)
        guard abs(E) > 1e-12 * scaleM else { return nil }
        let u0 = -D / lam, v0 = (D * D / lam - A2) / (2 * E)
        let p = -E / (2 * lam)   // (u − u0)² = 4p(v − v0)
        let vertex = e1 * u0 + e2 * v0
        let focus = vertex + e2 * p
        let d0 = vertex - e2 * p
        let dl = helper(.lineThrough(a: pt(d0), b: pt(d0 + e1), kind: .line))
        return .parabola(focus: pt(focus), directrix: dl)
    }

    // MARK: 对象

    /// 加一个有 GeoGebra 标签的对象，样式照 <element>
    @discardableResult
    func put(_ label: String, _ def: Definition, styleFrom: String? = nil) -> UUID {
        if label.isEmpty { return helper(def) }
        if let old = ids[label], s[old] != nil { s[old]?.definition = def; return old }
        var o = GeoObject(name: label, definition: def)
        applyStyle(&o, elements[styleFrom ?? label])
        if o.label.text == nil, let latex = Self.labelLatex(label) { o.label.text = latex }
        s.objects.append(o)
        ids[label] = o.id
        return o.id
    }

    /// 隐藏的辅助对象
    func helper(_ def: Definition) -> UUID {
        s.add(def, name: nextHelperName(), label: LabelSpec(visible: false), hidden: true, locked: true)
    }

    func nextHelperName() -> String {
        helperIndex += 1
        while s.objects.contains(where: { $0.name == "\(SmartSnap.helperPrefix)\(helperIndex)" }) { helperIndex += 1 }
        return "\(SmartSnap.helperPrefix)\(helperIndex)"
    }

    func origin() -> UUID {
        if let originID { return originID }
        let id = helper(.freePoint(x: 0, y: 0))
        originID = id
        return id
    }

    func applyStyle(_ o: inout GeoObject, _ el: MiniXMLNode?) {
        guard let el else { return }
        let kind = o.kind
        if let c = el.first("objColor"), let col = rgb(c) {
            o.style.color = col
            if let a = num(c["alpha"]), [.polygon, .circle, .conic, .arc, .angle, .function].contains(kind) { o.style.fillOpacity = a }
        }
        if let ls = el.first("lineStyle") {
            if let t = num(ls["thickness"]) { o.style.lineWidth = max(0.5, t * 0.3) }
            switch Int(ls["type"] ?? "0") ?? 0 {
            case 0: o.style.dash = .solid
            case 20: o.style.dash = .dotted
            default: o.style.dash = .dashed
            }
        }
        if let ps = num(el.first("pointSize")?["val"]) { o.style.pointSize = max(1.5, ps * 0.8) }
        if let show = el.first("show") {
            o.hidden = show["object"] == "false"
            o.label.visible = show["label"] == "true"
        }
        if el.first("fixed")?["val"] == "true", kind == .point { o.locked = true }
        if let mode = el.first("labelMode")?["val"], mode == "3" || mode == "9", let cap = el.first("caption")?["val"], !cap.isEmpty {
            o.label.text = cap.replacingOccurrences(of: "%n", with: o.name).replacingOccurrences(of: "%v", with: "")
        }
        if let off = el.first("labelOffset"), let x = num(off["x"]), let y = num(off["y"]) {
            o.label.offset = o.label.offset + Vec2(x, -y)
        }
        if kind == .line, let d = Int(el.first("decoration")?["type"] ?? ""), (1...3).contains(d) { o.style.marks = d }
    }

    // MARK: 输入

    func args(_ node: MiniXMLNode?) -> [String] {
        guard let node else { return [] }
        var out: [String] = []
        while let v = node["a\(out.count)"] { out.append(v) }
        return out
    }

    func isPoint(_ l: String) -> Bool { ids[l].flatMap { s[$0]?.kind } == .point }

    /// 点：标签，或者 (1, 2) 这样的坐标（作成隐藏的辅助点）
    func point(_ l: String) -> UUID? {
        if let id = ids[l], s[id]?.kind == .point { return id }
        if let (name, a) = Self.call(l), let t = listElement(name, a), t != l { return point(t) }
        if let p = pointValue(l) { return helper(.freePoint(x: p.x, y: p.y)) }
        if let id = inline(l), s[id]?.kind == .point { return id }
        return nil
    }

    func line(_ l: String) -> UUID? {
        if l == "xAxis" { return axisLine(0) }
        if l == "yAxis" { return axisLine(1) }
        if let (name, a) = Self.call(l), let t = listElement(name, a), t != l { return line(t) }
        guard let id = ids[l] ?? inline(l), s[id]?.kind == .line else { return nil }
        return id
    }

    /// 可以求交、作切线的对象
    func curve(_ l: String) -> UUID? {
        if let id = line(l) { return id }
        guard let id = ids[l] ?? inline(l), let k = s[id]?.kind, [.circle, .conic, .arc, .function].contains(k) else { return nil }
        return id
    }

    /// 线段（向量）的两个端点
    func endpoints(_ l: String) -> (UUID, UUID)? {
        guard let id = ids[l] ?? inline(l) else { return nil }
        switch s[id]?.definition {
        case .lineThrough(let a, let b, .segment)?, .lineThrough(let a, let b, .vector)?: return (a, b)
        default: return nil
        }
    }

    /// 曲线上的点：位置按文件里存的坐标
    func pathPoint(_ label: String, path: UUID) -> Definition? {
        guard let g = geo(path) else { return nil }
        let p = elements[label].flatMap(cachedPoint)
        switch g {
        case .line(let l):
            var t = p.map { l.parameter(of: $0) } ?? 0.5
            if l.kind.isFinite { t = min(1, max(0, t)) } else if l.kind == .ray { t = max(0, t) }
            return .pointOnLine(line: path, t: t)
        case .circle(let c, _):
            return .pointOnCircle(circle: path, angle: p.map { atan2($0.y - c.y, $0.x - c.x) } ?? 0)
        case .arc(let a):
            let ang = p.map { atan2($0.y - a.center.y, $0.x - a.center.x) } ?? a.start + a.sweep / 2
            return .pointOnCircle(circle: path, angle: a.clamp(angle: ang))
        case .conic, .function:
            guard let t = Self.nearestParameter(g, p) else { return nil }
            return .pointOnCurve(curve: path, t: t)
        default:
            return nil
        }
    }

    /// 曲线上离 p 最近的参数（p 为空时取参数范围的中点）
    static func nearestParameter(_ g: Geometry, _ p: Vec2?) -> Double? {
        guard let prm = GeoMath.param(g), let dom0 = prm.domains.first else { return nil }
        guard let p else { return (dom0.lowerBound + dom0.upperBound) / 2 }
        var best = (t: Double.nan, d: Double.infinity, h: 0.0)
        for dom in prm.domains {
            let n = max(200, min(prm.samples, 4000)), h = (dom.upperBound - dom.lowerBound) / Double(n)
            for i in 0...n {
                let t = dom.lowerBound + h * Double(i)
                if let q = prm.point(t), q.isFinite, case let d = q.distance(to: p), d < best.d { best = (t, d, h) }
            }
        }
        guard best.d.isFinite else { return nil }
        // 黄金分割细化
        var a = best.t - best.h, b = best.t + best.h
        func dist(_ t: Double) -> Double { prm.point(t).map { $0.distance(to: p) } ?? .infinity }
        let g = (5.0.squareRoot() - 1) / 2
        for _ in 0..<60 {
            let c = b - g * (b - a), d = a + g * (b - a)
            if dist(c) < dist(d) { b = d } else { a = c }
        }
        let t = (a + b) / 2
        return dist(t) <= best.d ? t : best.t
    }

    // MARK: 和文件里存的结果比较

    /// 只算需要的那部分（祖先和滑块）
    func solve(_ want: [UUID], in sketch: Sketch? = nil) -> [UUID: Geometry] {
        let base = sketch ?? s
        let keep = base.ancestors(of: Set(want)).union(want)
        var sub = base
        sub.objects = base.objects.filter { keep.contains($0.id) || $0.kind == .slider }
        return Solver.evaluate(sub)
    }

    func geo(_ id: UUID) -> Geometry? {
        guard let g = solve([id])[id], g != .undefined else { return nil }
        return g
    }

    /// 几个候选定义里，算出来和文件里存的结果最接近的；文件里没存结果时为 nil
    func best(_ label: String, _ candidates: [Definition]) -> (Definition, Double)? {
        guard let el = elements[label] else { return nil }
        var found: (Definition, Double)?
        for d in candidates {
            var t = s
            let tmp = GeoObject(name: "候选", definition: d)
            t.objects.append(tmp)
            guard let g = solve([tmp.id], in: t)[tmp.id], let e = mismatch(g, el), e.isFinite else { continue }
            if found == nil || e < found!.1 { found = (d, e) }
        }
        return found
    }

    /// 我们算出的几何和文件里存的结果差多少（世界坐标的距离）；文件里没存结果时为 nil
    func mismatch(_ g: Geometry, _ el: MiniXMLNode) -> Double? {
        switch el["type"] ?? "" {
        case "point":
            guard let p = cachedPoint(el) else { return nil }
            return g.asPoint.map { $0.distance(to: p) } ?? .infinity
        case "vector":
            guard let c = el.first("coords"), let x = num(c["x"]), let y = num(c["y"]) else { return nil }
            guard let l = g.asLine else { return .infinity }
            return (l.direction - Vec2(x, y)).length
        case "line", "segment", "ray":
            guard let (a, b, c) = cachedLine(el) else { return nil }
            guard let l = g.asLine else { return .infinity }
            let n = (a * a + b * b).squareRoot()
            return max(abs(a * l.p.x + b * l.p.y + c), abs(a * l.q.x + b * l.q.y + c)) / n
        case "conic", "conicpart":
            guard let m = cachedConic(el) else { return nil }
            let pts = Self.samplePoints(g)
            guard !pts.isEmpty else { return .infinity }
            return pts.map { Self.conicDistance(m, $0) }.max()!
        default:
            return nil
        }
    }

    func tolerance(_ el: MiniXMLNode) -> Double {
        let p = cachedPoint(el).map { max(abs($0.x), abs($0.y)) } ?? 1
        return 1e-6 * max(1, p) + 1e-9 * view.scale
    }

    static func samplePoints(_ g: Geometry) -> [Vec2] {
        switch g {
        case .circle(let c, let r): return (0..<8).map { c + Vec2(cos(Double($0) * .pi / 4), sin(Double($0) * .pi / 4)) * r }
        default:
            guard let prm = GeoMath.param(g) else { return [] }
            return prm.domains.flatMap { d in
                (0...8).compactMap { prm.point(d.lowerBound + (d.upperBound - d.lowerBound) * Double($0) / 8) }.filter { $0.isFinite && $0.length < 1e6 }
            }
        }
    }

    /// 点到二次曲线的近似距离：|F| / |∇F|
    static func conicDistance(_ m: [Double], _ p: Vec2) -> Double {
        let (x, y) = (p.x, p.y)
        let f = m[0] * x * x + m[1] * y * y + m[2] + 2 * m[3] * x * y + 2 * m[4] * x + 2 * m[5] * y
        let gx = 2 * (m[0] * x + m[3] * y + m[4]), gy = 2 * (m[1] * y + m[3] * x + m[5])
        let gn = (gx * gx + gy * gy).squareRoot()
        return gn > 1e-12 ? abs(f) / gn : abs(f)
    }

    func cachedPoint(_ el: MiniXMLNode) -> Vec2? {
        guard let c = el.first("coords"), let x = num(c["x"]), let y = num(c["y"]) else { return nil }
        let z = num(c["z"]) ?? 1
        guard abs(z) > 1e-12 else { return nil }
        let p = Vec2(x / z, y / z)
        return p.isFinite ? p : nil
    }

    /// 直线 ax + by + c = 0
    func cachedLine(_ el: MiniXMLNode) -> (Double, Double, Double)? {
        guard let c = el.first("coords"), let a = num(c["x"]), let b = num(c["y"]), let z = num(c["z"]),
              a.isFinite, b.isFinite, z.isFinite, a * a + b * b > 1e-24 else { return nil }
        return (a, b, z)
    }

    func cachedConic(_ el: MiniXMLNode) -> [Double]? {
        guard let m = el.first("matrix") else { return nil }
        let v = (0..<6).compactMap { num(m["A\($0)"]) }
        return v.count == 6 && v.allSatisfy(\.isFinite) ? v : nil
    }

    // MARK: 表达式翻译

    /// 数值：可以是 2π、√2 这样的表达式；sliders 为 false 时不许引用滑块（结果必须是常数）
    func value(_ src: String, sliders: Bool = true) -> Double? {
        guard let e = construction(src), let p = try? ExprParser.parse(e) else { return nil }
        var vars: [String: Double] = [:]
        if sliders {
            for o in s.objects { if case .slider(let v, _, _, _, _, _) = o.definition { vars[o.name] = v } }
        }
        guard let v = try? p.evaluate(EvalContext(variables: vars)), v.isFinite else { return nil }
        return v
    }

    /// (1, 2)、(2π, √3) 这样的坐标；只认常数
    func pointValue(_ src: String, sliders: Bool = false) -> Vec2? {
        let t = src.trimmingCharacters(in: .whitespaces)
        guard t.hasPrefix("("), t.hasSuffix(")") else { return nil }
        let p = Self.splitTopLevel(String(t.dropFirst().dropLast()), by: ",")
        guard p.count == 2, let x = value(p[0], sliders: sliders), let y = value(p[1], sliders: sliders) else { return nil }
        return Vec2(x, y)
    }

    /// 写在输入里的命令，例如 OrthogonalLine(A, Line[B, C]) 里的 Line[B, C]：作成隐藏的辅助对象
    var inlineCount = 0
    func inline(_ src: String) -> UUID? {
        let t = src.trimmingCharacters(in: .whitespaces)
        guard let open = t.firstIndex(where: { $0 == "[" || $0 == "(" }), t.last == "]" || t.last == ")" else { return nil }
        let name = String(t[..<open])
        guard let f = name.first, f.isUppercase, name.allSatisfy({ $0.isLetter }) else { return nil }
        let inner = String(t[t.index(after: open)..<t.index(before: t.endIndex)])
        let args = Self.splitTopLevel(inner, by: ",").map { $0.trimmingCharacters(in: .whitespaces) }
        inlineCount += 1
        let label = "\u{1}内联\(inlineCount)"
        defer { ids[label] = nil }
        guard handle(name, args, [label]), let id = ids[label], s[id] != nil else { return nil }
        let helperName = nextHelperName()
        s[id]?.name = helperName
        s[id]?.hidden = true
        s[id]?.label.visible = false
        return id
    }

    /// 角度（GeoGebra 的弧度，或写了 °）→ 我们的度数表达式
    func degrees(_ src: String) -> String? {
        let t = src.trimmingCharacters(in: .whitespaces)
        if t.hasSuffix("°"), let v = Double(t.dropLast().trimmingCharacters(in: .whitespaces)) { return fmt(v) }
        if angleSliders.contains(t) { return t }
        return construction(t).map { "(\($0))*180/pi" }
    }

    /// 构造里用的表达式（半径、角度、函数……）：我们的求解器在这里只认数字和滑块，不能引用别的对象
    func construction(_ src: String, variable: String? = nil, as target: String? = nil) -> String? {
        usedObjects = false
        guard let e = expr(src, variable: variable, as: target), !usedObjects else { return nil }
        return e
    }

    /// GeoGebra 的表达式 → 我们的表达式；翻译不了为 nil。
    /// variable：自变量的名字；as：在我们这边改叫什么（函数是 x，参数曲线是 t）
    func expr(_ src: String, variable: String? = nil, as target: String? = nil) -> String? {
        let v = variable ?? "x", vOut = target ?? v
        let t = Self.normalize(src)
        let c = Array(t)
        var out = ""
        var i = 0
        func peekParen(_ j: Int) -> Int? {
            var k = j
            while k < c.count, c[k] == " " { k += 1 }
            return k < c.count && c[k] == "(" ? k : nil
        }
        /// 从 c[open] 的 "(" 开始，取到配对的 ")"，返回括号里的内容和 ")" 之后的位置
        func group(_ open: Int) -> (String, Int)? {
            var depth = 0, k = open
            while k < c.count {
                if c[k] == "(" { depth += 1 } else if c[k] == ")" { depth -= 1; if depth == 0 { return (String(c[(open + 1)..<k]), k + 1) } }
                k += 1
            }
            return nil
        }
        while i < c.count {
            let ch = c[i]
            if ch.isLetter {
                var j = i + 1
                while j < c.count, c[j].isLetter || c[j].isNumber || c[j] == "'" || c[j] == "_" {
                    if c[j] == "_", j + 1 < c.count, c[j + 1] == "{", let close = c[(j + 1)...].firstIndex(of: "}") { j = close + 1; continue }
                    j += 1
                }
                let name = String(c[i..<j])
                if let open = peekParen(j) {
                    guard let (inner, end) = group(open) else { return nil }
                    guard let call = callExpr(name, inner, v, vOut) else { return nil }
                    out += call
                    i = end
                    continue
                }
                guard let word = wordExpr(name, v, vOut) else { return nil }
                out += word
                i = j
                continue
            }
            if ch == "\"" { return nil }
            out.append(ch)
            i += 1
        }
        guard (try? ExprParser.parse(out)) != nil else { return nil }
        return out
    }

    /// 单独的名字：自变量、常数、滑块、数值、线段（长度）……
    func wordExpr(_ name: String, _ v: String, _ vOut: String) -> String? {
        if name == v { return vOut }
        if ["pi", "e"].contains(name) { return name }
        if let n = numbers[name] {
            if numbersWithObjects.contains(name) { usedObjects = true }
            return n
        }
        if angleSliders.contains(name) { return "(\(name)*pi/180)" }
        guard let id = ids[name], let o = s[id] else { return nil }
        if case .slider = o.definition { return name }
        usedObjects = true
        switch o.definition {
        case .lineThrough(let a, let b, .segment): return "len(\(s[a]!.name),\(s[b]!.name))"
        case .polygon: return "area(\(name))"
        default: return o.kind == .point ? name : nil
        }
    }

    /// 条件 → 成立时为 1、不成立时为 0 的表达式。支持 x < 1、-1 ≤ x < 2、条件 ∧ 条件
    func indicator(_ cond: String, _ v: String, _ vOut: String) -> String? {
        let c = cond.replacingOccurrences(of: "<=", with: "≤").replacingOccurrences(of: ">=", with: "≥")
            .replacingOccurrences(of: "&&", with: "∧")
        var factors: [String] = []
        for part in Self.splitTopLevel(c, by: "∧") {
            var exprs: [String] = [], ops: [Character] = [], cur = "", depth = 0
            for ch in part {
                if "([{".contains(ch) { depth += 1 }
                if ")]}".contains(ch) { depth -= 1 }
                if depth == 0, "<>≤≥".contains(ch) { exprs.append(cur); ops.append(ch); cur = ""; continue }
                cur.append(ch)
            }
            exprs.append(cur)
            guard !ops.isEmpty else { return nil }
            for (i, op) in ops.enumerated() {
                guard let l = expr(exprs[i], variable: v, as: vOut), let r = expr(exprs[i + 1], variable: v, as: vOut) else { return nil }
                switch op {
                case "<": factors.append("max(0,sign((\(r))-(\(l))))")
                case ">": factors.append("max(0,sign((\(l))-(\(r))))")
                case "≤": factors.append("(1-max(0,sign((\(l))-(\(r)))))")
                default: factors.append("(1-max(0,sign((\(r))-(\(l)))))")
                }
            }
        }
        return factors.isEmpty ? nil : factors.joined(separator: "*")
    }

    /// 带括号的调用：数学函数、度量、用户定义的函数
    func callExpr(_ name: String, _ inner: String, _ v: String, _ vOut: String) -> String? {
        let parts = Self.splitTopLevel(inner, by: ",").map { $0.trimmingCharacters(in: .whitespaces) }
        func sub(_ k: Int) -> String? { expr(parts[k], variable: v, as: vOut) }
        if name == "If", parts.count == 2 || parts.count == 3, let h = indicator(parts[0], v, vOut), let a = sub(1) {
            // 分段：条件写成 0 / 1 的乘子。没有“否则”的，条件不成立时没有定义
            if parts.count == 2 { return "((\(a))/(\(h)))" }
            guard let b = sub(2) else { return nil }
            return "((\(a))*(\(h))+(\(b))*(1-(\(h))))"
        }
        if let f = functions[name], parts.count == 1, let a = sub(0) {
            return "(\(Self.replaceWord(f, "x", with: "(\(a))")))"
        }
        if let e = spatialCall?(name, parts) { usedObjects = true; return e }
        if let e = listNumber(name, parts) { return e }
        let math: [String: String] = ["sin": "sin", "cos": "cos", "tan": "tan", "cot": "cot", "sec": "sec", "csc": "csc",
                                      "asin": "asin", "acos": "acos", "atan": "atan", "arcsin": "asin", "arccos": "acos", "arctan": "atan",
                                      "sinh": "sinh", "cosh": "cosh", "tanh": "tanh", "sqrt": "sqrt", "cbrt": "cbrt", "abs": "abs",
                                      "ln": "ln", "log": "ln", "lg": "lg", "exp": "exp", "floor": "floor", "ceil": "ceil",
                                      "round": "round", "sgn": "sign", "sign": "sign"]
        if let m = math[name], parts.count == 1, let a = sub(0) { return "\(m)(\(a))" }
        if name == "log", parts.count == 2, let b = sub(0), let a = sub(1) { return "(ln(\(a))/ln(\(b)))" }
        if name == "nroot", parts.count == 2, let a = sub(0), let n = sub(1) { return "root(\(a),\(n))" }
        if name == "min" || name == "max", parts.count == 2, let a = sub(0), let b = sub(1) { return "\(name)(\(a),\(b))" }
        if (name == "x" || name == "y"), parts.count == 1, isPoint(parts[0]) { usedObjects = true; return "\(name)(\(parts[0]))" }
        if name == "Angle", let d = angleCall("Angle(\(inner))") { usedObjects = true; return "(\(d)*pi/180)" }
        if let m = measure(name, parts) { usedObjects = true; return "(\(m))" }
        // a(x + 1)、x(x − 1)：乘法
        if parts.count == 1, let w = wordExpr(name, v, vOut), let a = sub(0) { return "\(w)*(\(a))" }
        return nil
    }

    // MARK: 文本工具

    /// 统一写法：旧语法的方括号、上标数字、°、ℯ、≤ 等
    static func normalize(_ src: String) -> String {
        var t = src.replacingOccurrences(of: "[", with: "(").replacingOccurrences(of: "]", with: ")")
        t = t.replacingOccurrences(of: "ℯ", with: "e").replacingOccurrences(of: "π", with: "pi")
            .replacingOccurrences(of: "·", with: "*").replacingOccurrences(of: "−", with: "-")
        let sup: [Character: Character] = ["⁰": "0", "¹": "1", "²": "2", "³": "3", "⁴": "4", "⁵": "5", "⁶": "6", "⁷": "7", "⁸": "8", "⁹": "9", "⁻": "-"]
        var out = ""
        var run = ""
        for ch in t {
            if let d = sup[ch] { run.append(d); continue }
            if !run.isEmpty { out += "^(\(run))"; run = "" }
            if ch == "°" { out += "*pi/180" } else { out.append(ch) }
        }
        if !run.isEmpty { out += "^(\(run))" }
        return out
    }

    /// 按顶层的分隔符切开（不切括号、引号里面的）
    static func splitTopLevel(_ s: String, by sep: Character) -> [String] {
        var parts: [String] = [], cur = "", depth = 0, quoted = false
        for ch in s {
            if ch == "\"" { quoted.toggle() }
            if !quoted {
                if ch == "(" || ch == "[" || ch == "{" { depth += 1 }
                if ch == ")" || ch == "]" || ch == "}" { depth -= 1 }
                if ch == sep && depth == 0 { parts.append(cur); cur = ""; continue }
            }
            cur.append(ch)
        }
        parts.append(cur)
        return parts
    }

    /// GeoGebra 的名字 → 标注：U_15 是 U 下标 15，LaTeX 里要写成 U_{15}
    static func labelLatex(_ name: String) -> String? {
        guard let u = name.firstIndex(of: "_"), name.index(after: u) < name.endIndex else { return nil }
        let sub = name[name.index(after: u)...]
        guard !sub.hasPrefix("{"), sub.count > 1 else { return nil }
        return "\(name[..<u])_{\(sub)}"
    }

    /// 把单独的一个词换掉（不换更长的名字里的）
    static func replaceWord(_ s: String, _ word: String, with r: String) -> String {
        let c = Array(s), w = Array(word)
        var out = "", i = 0
        // 前面是数字不算连在一起（2x 是 2 乘 x），后面是数字算（x2 是另一个名字）；LaTeX 命令（\\exp）前面是字母
        func before(_ ch: Character) -> Bool { ch.isLetter || ch == "_" || ch == "\\" }
        func after(_ ch: Character) -> Bool { ch.isLetter || ch.isNumber || ch == "_" }
        while i < c.count {
            if i + w.count <= c.count, Array(c[i..<(i + w.count)]) == w,
               i == 0 || !before(c[i - 1]), i + w.count == c.count || !after(c[i + w.count]) {
                out += r
                i += w.count
            } else {
                out.append(c[i])
                i += 1
            }
        }
        return out
    }

    /// "f(x) = …" → ("x", "…")
    static func splitDefinition(_ exp: String) -> (String, String)? {
        guard let eq = exp.firstIndex(of: "=") else { return nil }
        let lhs = exp[..<eq].trimmingCharacters(in: .whitespaces)
        guard let open = lhs.firstIndex(of: "("), lhs.hasSuffix(")") else { return nil }
        let v = lhs[lhs.index(after: open)..<lhs.index(before: lhs.endIndex)].trimmingCharacters(in: .whitespaces)
        guard !v.isEmpty, v.allSatisfy({ $0.isLetter }) else { return nil }
        return (v, String(exp[exp.index(after: eq)...]))
    }

    /// 只含 x、y、数字和运算的方程（不引用别的对象）
    static func isPlainEquation(_ exp: String) -> Bool {
        let rhs = exp.split(separator: ":", maxSplits: 1).last.map(String.init) ?? exp
        var word = ""
        for ch in normalize(rhs) + " " {
            if ch.isLetter || (!word.isEmpty && (ch.isNumber || ch == "_")) { word.append(ch); continue }
            if !word.isEmpty, !word.allSatisfy({ $0 == "x" || $0 == "y" }),
               !["pi", "e", "sqrt", "sin", "cos", "tan", "abs", "ln", "exp"].contains(word) { return false }
            word = ""
        }
        return true
    }

    /// GeoGebra 的普通文字 → 我们的标注（LaTeX）：中文直接写，其他放进 \text{}
    static func plainToLatex(_ s: String) -> String {
        var out = "", run = ""
        func isCJK(_ ch: Character) -> Bool { ch.unicodeScalars.contains { $0.value >= 0x2E80 } }
        func flush() {
            guard !run.isEmpty else { return }
            if run.trimmingCharacters(in: .whitespaces).isEmpty { out += run } else {
                var e = ""
                for ch in run {
                    switch ch {
                    case "\\": e += "\\textbackslash "
                    case "{", "}", "$", "%", "#", "&", "_": e += "\\" + String(ch)
                    case "^": e += "\\^{}"
                    case "~": e += "\\~{}"
                    case "\n": e += " "
                    default: e.append(ch)
                    }
                }
                out += "\\text{\(e)}"
            }
            run = ""
        }
        for ch in s {
            if isCJK(ch) { flush(); out.append(ch) } else { run.append(ch) }
        }
        flush()
        return out
    }

    func typeName(_ el: MiniXMLNode) -> String {
        ["line": "直线", "segment": "线段", "conic": "二次曲线", "polygon": "多边形", "vector": "向量", "text": "文本",
         "function": "函数", "locus": "轨迹", "list": "列表", "implicitpoly": "隐式曲线"][el["type"] ?? ""] ?? (el["type"] ?? "对象")
    }

    func rgb(_ n: MiniXMLNode) -> RGBA? {
        guard let r = num(n["r"]), let g = num(n["g"]), let b = num(n["b"]) else { return nil }
        return RGBA(r / 255, g / 255, b / 255)
    }
}

func ggbNumber(_ s: String?) -> Double? { num(s) }
func ggbFormat(_ v: Double) -> String { fmt(v) }

private func num(_ s: String?) -> Double? {
    guard let s, let v = Double(s.trimmingCharacters(in: .whitespaces)), v.isFinite else { return nil }
    return v
}

/// 写进表达式的数字：去掉多余的 0
private func fmt(_ v: Double) -> String {
    if v == v.rounded(), abs(v) < 1e15 { return String(Int64(v)) }
    return "\(v)"
}
