import Foundation

// MARK: - 构造脚本
//
// 一种按名字引用对象的文本格式，每行一个对象：
//
//     A = point(0, 0)
//     B = point(4, 0) [color=#d93a33, label="B'"]
//     c = circle(A, B)
//
// 用于 MCP（让模型读写模板，而不用碰带 UUID 的 JSON），也可以用来以文字描述图形。
// export → parse 是无损的（颜色以外完全一致；颜色按 8 位精度或 rgba() 保存）。

public struct ScriptError: LocalizedError, CustomStringConvertible, Equatable, Sendable {
    public var line: Int
    public var message: String
    public var description: String { line > 0 ? "第 \(line) 行：\(message)" : message }
}

public enum ConstructionScript {

    // MARK: 默认样式 / 标注（与 App 新建对象时一致；导出时只写出与默认不同的部分）

    public static func defaultLabel(for def: Definition) -> LabelSpec {
        switch def {
        case .solid, .axes, .grid, .slider, .axisLine, .image, .ink, .button, .iteration: return LabelSpec(visible: false)
        case .solidVertex: return LabelSpec(offset: .zero, auto: true)
        case .angleMark: return LabelSpec(visible: false, offset: .zero, fontSize: LabelSpec.angleSize)
        case .text: return LabelSpec(offset: .zero)
        default: return LabelSpec(visible: def.kind == .point || def.kind == .text)
        }
    }

    /// 坐标轴文字在脚本里的参数名前缀：originDx、xLabelDy、yLabelSize……
    static let axisTextNames: [(AxisText, String)] = [(.origin, "origin"), (.x, "xLabel"), (.y, "yLabel")]
    /// frame、grid 里坐标轴部分的开关和文字
    static var gridAxisFlags: [(String, WritableKeyPath<AxesSpec, Bool>)] {
        [("xAxis", \.showXAxis), ("yAxis", \.showYAxis), ("ticks", \.showTicks), ("numbers", \.showNumbers), ("arrows", \.showArrows), ("origin", \.showOrigin)]
    }
    static var gridAxisNames: [(String, WritableKeyPath<AxesSpec, String>)] {
        [("xLabel", \.xLabel), ("yLabel", \.yLabel), ("originLabel", \.originLabel)]
    }
    private static func axisTextOptions(_ s: AxesSpec) -> [String] {
        (s.textScale == AxesSpec().textScale ? [] : ["textScale=\(num(s.textScale))"]) + axisTextNames.flatMap { t, name -> [String] in
            let st = s[style: t]
            return [("Dx", st.offset.x), ("Dy", st.offset.y), ("Size", st.size)].filter { $0.1 != 0 }.map { "\(name)\($0.0)=\(num($0.1))" }
        }
    }

    static func defaultStyle(for def: Definition, axesStyle: Style?) -> Style {
        if case .axisLine = def, let s = axesStyle { return s }
        return Style.default(for: def)
    }

    // MARK: - 导出

    public static func export(_ objects: [GeoObject]) -> String {
        // 名字：合法且不重复的直接写；否则用反引号别名，并用 name= 保存真实名字
        var alias: [UUID: String] = [:]
        var used = Set<String>()
        for o in objects {
            var a = o.name
            if a.isEmpty || used.contains(a) {
                var i = 2
                while used.contains("\(o.name)#\(i)") { i += 1 }
                a = "\(o.name.isEmpty ? "obj" : o.name)#\(i)"
            }
            used.insert(a)
            alias[o.id] = a
        }
        let byId = Dictionary(objects.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        func ref(_ id: UUID) -> String { token(alias[id] ?? "?") }

        var lines: [String] = []
        for o in objects {
            if o.kind == .image {
                lines.append("# 图片 \(o.name)：脚本里写不了图片")
                continue
            }
            let (ctor, args) = constructor(o.definition, name: o.name, ref: ref)
            var line = "\(token(alias[o.id]!)) = \(ctor)(\(args.joined(separator: ", ")))"
            var attrs: [String] = []
            if alias[o.id] != o.name { attrs.append("name=\(quote(o.name))") }
            var axesStyle: Style?
            if case .axisLine(let a, _) = o.definition { axesStyle = byId[a]?.style }
            attrs += styleAttrs(o.style, default: defaultStyle(for: o.definition, axesStyle: axesStyle))
            if let info = o.polygonInfo {
                if info.showLengths { attrs.append("showLengths=true") }
                if info.showAngles { attrs.append("showAngles=true") }
                if info.shape != .free || !info.marked.isEmpty || !info.locks.isEmpty {
                    let encoder = JSONEncoder()
                    encoder.outputFormatting = .sortedKeys
                    if let data = try? encoder.encode(info) {
                        attrs.append("polygonData=" + quote(data.base64EncodedString()))
                    }
                }
            }
            attrs += labelAttrs(o.label, default: defaultLabel(for: o.definition))
            if let c = o.showWhen { attrs.append("showWhen=\(quote(c.text))") }
            if o.hidden, o.showWhen?.off != true { attrs.append("hidden") }
            if o.locked { attrs.append("locked") }
            if let a = o.animation {
                if a.isDefault { attrs.append("anim") }
                if let d = a.direction { attrs.append("animDir=\(d.rawValue)") }
                if a.speed != 1 { attrs.append("animSpeed=\(num(a.speed))") }
                if a.once { attrs.append("animOnce") }
                if let f = a.from { attrs.append("animFrom=\(num(f))") }
                if let t = a.to { attrs.append("animTo=\(num(t))") }
                if a.autoplay { attrs.append("autoplay") }
            }
            if !attrs.isEmpty { line += " [\(attrs.joined(separator: ", "))]" }
            lines.append(line)
        }
        return lines.joined(separator: "\n")
    }

    static func constructor(_ def: Definition, name: String = "a", ref r: (UUID) -> String) -> (String, [String]) {
        switch def {
        case .freePoint(let x, let y): return ("point", [num(x), num(y)])
        case .computedPoint(let x, let y): return ("point", [quote(x), quote(y)])
        case .pointOnLine(let l, let t): return ("pointOnLine", [r(l), num(t)])
        case .pointOnCircle(let c, let a): return ("pointOnCircle", [r(c), num(a)])
        case .midpoint(let a, let b): return ("midpoint", [r(a), r(b)])
        case .intersection(let a, let b, let br): return ("intersection", [r(a), r(b)] + (br == 0 ? [] : ["\(br)"]))
        case .lineThrough(let a, let b, let k): return (k.rawValue, [r(a), r(b)])
        case .perpendicular(let l, let p): return ("perpendicular", [r(l), r(p)])
        case .parallel(let l, let p): return ("parallel", [r(l), r(p)])
        case .perpendicularBisector(let a, let b): return ("perpendicularBisector", [r(a), r(b)])
        case .angleBisector(let a, let v, let c): return ("angleBisector", [r(a), r(v), r(c)])
        case .tangent(let c, let p, let br): return ("tangent", [r(c), r(p)] + (br == 0 ? [] : ["\(br)"]))
        case .tangentPoint(let t): return ("tangentPoint", [r(t)])
        case .circle(let c, let p): return ("circle", [r(c), r(p)])
        case .circle3(let a, let b, let c): return ("circle3", [r(a), r(b), r(c)])
        case .circleRadius(let c, let rad): return ("circleRadius", [r(c), quote(rad)])
        case .functionPoint(let c, let k, let i): return ("functionPoint", [r(c), k.rawValue, "\(i)"])
        case .triangleCenter(let a, let b, let c, let k): return ("triangleCenter", [r(a), r(b), r(c), k.rawValue])
        case .incircle(let a, let b, let c): return ("incircle", [r(a), r(b), r(c)])
        case .compassCircle(let o, let a, let b): return ("compass", [r(o), r(a), r(b)])
        case .region(let u, let l, let a, let b): return ("region", [r(u)] + (l.map { [r($0)] } ?? []) + [quote(a), quote(b)])
        case .regularVertex(let a, let b, let n, let i): return ("regularVertex", [r(a), r(b), "\(n)", "\(i)"])
        case .footPoint(let p, let a, let b): return ("foot", [r(p), r(a), r(b)])
        case .divisionPoint(let a, let b, let n, let i): return ("division", [r(a), r(b), "\(n)", "\(i)"])
        case .curveDivision(let c, let n, let i, let f): return ("curveDivision", [r(c), "\(n)", "\(i)"] + (f.map { [r($0)] } ?? []))
        case .fillArea(let op, let s): return (op == .difference ? "fillDifference" : "fillIntersection", s.map(r))
        case .fillRegion(let c, let seeds, let sides):
            // 曲线名字，然后每块面里的一个点；sides 记下在每条曲线的哪一侧（拖动后靠它认出原来那一块）
            var args = c.map(r) + seeds.flatMap { [num($0.x), num($0.y)] }
            if sides.count == seeds.count, sides.allSatisfy({ $0.count == c.count }) {
                args.append("sides=" + quote(sides.map { $0.map(String.init).joined(separator: ",") }.joined(separator: ";")))
            }
            return ("fillRegion", args)
        case .polygon(let pts): return ("polygon", pts.map(r))
        case .axes(let s):
            let d = AxesSpec()
            var kw: [String] = []
            if s.showGrid != d.showGrid { kw.append("grid=\(s.showGrid)") }
            if s.showTicks != d.showTicks { kw.append("ticks=\(s.showTicks)") }
            if s.showNumbers != d.showNumbers { kw.append("numbers=\(s.showNumbers)") }
            if s.showArrows != d.showArrows { kw.append("arrows=\(s.showArrows)") }
            func step(_ v: Double, _ t: String) -> String { AxisStep.of(v, t)?.script ?? num(v) }
            var implied = s
            implied.implyY()
            if s.tickStep != d.tickStep { kw.append("tickStep=\(step(s.tickStep, s.tickText))") }
            if s.yTickStep != implied.yTickStep || s.yTickText != implied.yTickText { kw.append("yTickStep=\(step(s.yTickStep, s.yTickText))") }
            if s.polar { kw.append("polar=true") }
            if s.polar, !s.xFinite, s.xMax != d.xMax { kw.append("radius=\(num(s.xMax))") }
            if s.xLabel != d.xLabel { kw.append("xLabel=\(quote(s.xLabel))") }
            if s.yLabel != d.yLabel { kw.append("yLabel=\(quote(s.yLabel))") }
            if s.showOrigin != d.showOrigin { kw.append("origin=\(s.showOrigin)") }
            if s.originLabel != d.originLabel { kw.append("originLabel=\(quote(s.originLabel))") }
            kw += axisTextOptions(s)
            if s.showXAxis != d.showXAxis { kw.append("xAxis=\(s.showXAxis)") }
            if s.showYAxis != d.showYAxis { kw.append("yAxis=\(s.showYAxis)") }
            if s.xFinite { kw += ["xMin=\(num(s.xMin))", "xMax=\(num(s.xMax))"] }
            if s.yFinite { kw += ["yMin=\(num(s.yMin))", "yMax=\(num(s.yMax))"] }
            return ("axes", kw)
        case .grid(let g):
            let d = g.hasAxes ? GridSpec.frame(origin: g.origin, columns: g.columns, rows: g.rows) : GridSpec(origin: g.origin, columns: g.columns, rows: g.rows)
            let s = g.axes, ds = d.axes
            var args = [num(g.origin.x), num(g.origin.y), "\(g.columns)", "\(g.rows)"]
            if g.cell.x != 1 { args.append("cell=\(num(g.cell.x))") }
            if g.cell.y != g.cell.x { args.append("cellY=\(num(g.cell.y))") }
            if g.left != d.left { args.append("left=\(g.left)") }
            if g.down != d.down { args.append("down=\(g.down)") }
            if g.showGrid != d.showGrid { args.append("lines=\(g.showGrid)") }
            if g.major != 0 { args.append("major=\(g.major)") }
            if g.hasAxes {
                for (key, kp) in gridAxisFlags where s[keyPath: kp] != ds[keyPath: kp] { args.append("\(key)=\(s[keyPath: kp])") }
                for (key, kp) in gridAxisNames where s[keyPath: kp] != ds[keyPath: kp] { args.append("\(key)=\(quote(s[keyPath: kp]))") }
                args += axisTextOptions(s)
            }
            return (g.hasAxes ? "frame" : "grid", args)
        case .axisLine(let a, let axis): return (axis == 0 ? "xAxis" : "yAxis", [r(a)])
        case .image: return ("image", [])   // 不会用到：导出时写成注释
        case .ink(let s):
            var args = s.points.flatMap { [num($0.x), num($0.y)] }
            if s.highlighter { args.append("highlighter=true") }
            return ("ink", args)
        case .button(let s):
            var args: [String] = [quote(s.title)]
            switch s.action {
            case .toggle(let targets):
                args.append("toggle")
                args += targets.map(r)
            case .animate(let targets):
                args.append("animate")
                args += targets.map(r)
            case .move(let p, let t, let d, let ret):
                args.append("move")
                args.append(p.map(r) ?? "none")
                args.append(t.map(r) ?? "none")
                if abs(d - 1.0) > 1e-12 { args.append("duration=\(num(d))") }
                if !ret { args.append("return=false") }
            case .series(let buttons, let sim):
                args.append("series")
                args += buttons.map(r)
                if sim { args.append("simultaneous=true") }
            }
            if !s.altTitle.isEmpty { args.append("alt=\(quote(s.altTitle))") }
            if s.x != 0 { args.append("x=\(num(s.x))") }
            if s.y != 0 { args.append("y=\(num(s.y))") }
            return ("button", args)
        case .text(let x, let y): return ("text", [num(x), num(y)])
        case .function(let e, let lo, let hi):
            var a = [quote(e)]
            if let lo { a.append("xMin=\(num(lo))") }
            if let hi { a.append("xMax=\(num(hi))") }
            return ("function", a)
        case .piecewise(let spec):
            var a: [String] = []
            for p in spec.pieces {
                let brackets = (p.loClosed ? "[" : "(") + (p.hiClosed ? "]" : ")")
                a += [quote(p.expr), quote(p.lo), quote(p.hi), quote(brackets)]
            }
            if spec.hasPeriodInput { a.append("period=\(spec.periodInterval)") }
            if !spec.rangeLo.isEmpty || !spec.rangeHi.isEmpty { a.append("range=[\(spec.rangeLo),\(spec.rangeHi)]") }
            if !spec.showEndpoints { a.append("endpoints=false") }
            return ("piecewise", a)
        case .parametric(let x, let y, let lo, let hi): return ("parametric", [quote(x), quote(y), num(lo), num(hi)])
        case .implicit(let e, let p): return ("implicit", [quote(e)] + (p ? ["polar=true"] : []))
        case .polarCurve(let e, let lo, let hi): return ("polar", [quote(e)] + (lo == 0 && abs(hi - 2 * .pi) < 1e-12 ? [] : [num(lo), num(hi)]))
        case .polarPoint(let o, let rr, let a): return ("polarPoint", (o.map { [r($0)] } ?? []) + [quote(rr), quote(a)])
        case .harmonicPoint(let a, let b, let c): return ("harmonic", [r(a), r(b), r(c)])
        case .harmonicLine(let a, let b, let c): return ("harmonicLine", [r(a), r(b), r(c)])
        case .curvePiece(let c, let f, let t, let h0, let h1): return ("piece", [r(c), f.map(r) ?? "none", t.map(r) ?? "none", num(h0), num(h1)])
        case .pointOnCurve(let c, let t): return ("pointOnCurve", [r(c), num(t)])
        case .angleMark(let a, let v, let c, let rad):
            return ("angleMark", [r(a), r(v), r(c)] + (rad == 20 ? [] : ["radius=\(num(rad))"]))
        case .solid(let s):
            let d = SolidSpec(kind: s.kind)
            var a = [s.kind.rawValue]
            if s.origin.x != 0 { a.append("x=\(num(s.origin.x))") }
            if s.origin.y != 0 { a.append("y=\(num(s.origin.y))") }
            if s.width != d.width { a.append("width=\(num(s.width))") }
            if s.depth != d.depth { a.append("depth=\(num(s.depth))") }
            if s.height != d.height { a.append("height=\(num(s.height))") }
            if s.radius != d.radius { a.append("radius=\(num(s.radius))") }
            if s.topRadius != d.topRadius { a.append("topRadius=\(num(s.topRadius))") }
            if s.sides != d.sides { a.append("sides=\(s.sides)") }
            if let b = s.base, b.count == s.clampedSides { a.append("base=" + quote(b.map { "\(num($0.x)),\(num($0.y))" }.joined(separator: " "))) }
            if s.shift != .zero { a.append("shift=" + quote("\(num(s.shift.x)),\(num(s.shift.y))")) }
            if s.keepShape { a.append("keepShape=true") }
            if s.angle != d.angle { a.append("angle=\(num(s.angle))") }
            if s.ratio != d.ratio { a.append("ratio=\(num(s.ratio))") }
            if s.dashHidden != d.dashHidden { a.append("dashHidden=\(s.dashHidden)") }
            return ("solid", a)
        case .solidVertex(let s, let i): return ("vertex", [r(s), "\(i)"])
        case .solidEdgePoint(let s, let i, let j, let t): return ("edgePoint", [r(s), "\(i)", "\(j)", num(t)])
        case .solidSurfacePoint(let s, let a, let t): return ("surfacePoint", [r(s), num(a), num(t)])
        case .section(let a, let b, let c): return ("section", [r(a), r(b), r(c)])
        case .ellipse(let a, let b, let c): return ("ellipse", [r(a), r(b), r(c)])
        case .hyperbola(let a, let b, let c): return ("hyperbola", [r(a), r(b), r(c)])
        case .parabola(let f, let d): return ("parabola", [r(f), r(d)])
        case .conicEquation(let k, let a, let b, let h, let kk, let v):
            return ("conic", [k.rawValue, quote(a), quote(b), quote(h), quote(kk)] + (v ? ["vertical=true"] : []))
        case .arc(let c, let s, let e, let sector): return ("arc", [r(c), r(s), r(e)] + (sector ? ["sector=true"] : []))
        case .transformed(let src, let t, let kind):
            // 像不一定和原来同类，写出来读回时才一样
            let shape = ["kind=\(kind.rawValue)"]
            switch t {
            case .invert(let c): return ("invert", [r(src), r(c)] + shape)
            case .matrix(let m):
                let moved = m.tx != "0" || m.ty != "0"
                return ("matrix", [r(src)] + (moved ? m.entries : Array(m.entries.prefix(4))).map(quote) + shape)
            case .translate(let a, let b): return ("translate", [r(src), r(a), r(b)])
            case .rotate(let c, let ang): return ("rotate", [r(src), r(c), quote(ang)])
            case .reflectLine(let l): return ("reflect", [r(src), r(l)])
            case .reflectPoint(let c): return ("reflectPoint", [r(src), r(c)])
            case .dilate(let c, let k): return ("dilate", [r(src), r(c), quote(k)])
            case .rotateByAngle(let o, let a, let v, let c, let cw):
                return ("rotateByAngle", [r(src), r(o), r(a), r(v), r(c)] + (cw ? ["clockwise=true"] : []))
            }
        case .slider(let v, let lo, let hi, let st, let x, let y):
            return ("slider", [num(v), num(lo), num(hi), num(st), num(x), num(y)])
        case .locus(let t, let d, let n): return ("locus", [r(t), r(d)] + (n == 300 ? [] : ["samples=\(n)"]))
        case .iteration(let spec):
            var args = spec.maps.map { group in
                let lhs = group.map { r($0.source) }.joined(separator: ", ")
                let rhs = group.map { r($0.target) }.joined(separator: ", ")
                return "[\(lhs)] -> [\(rhs)]"
            }
            let d = spec.depth.trimmingCharacters(in: .whitespacesAndNewlines)
            let depthArg: String
            if Int(d) != nil || (isIdentifier(d) && !reserved.contains(d)) {
                depthArg = "depth=\(d)"
            } else {
                depthArg = "depth=\(quote(d))"
            }
            args.append(depthArg)
            if spec.onlyLast { args.append("onlyLast=true") }
            if spec.showPoints { args.append("showPoints=true") }
            return ("iterate", args)
        case .sequence(let spec):
            var args: [String] = []
            switch spec.mode {
            case .explicit:
                args.append(quote(spec.expr))
            case .recursive:
                args.append("recursive=\(quote(spec.expr))")
                args.append("first=\(quote(spec.first))")
            }
            if spec.startIndex != 1 { args.append("start=\(spec.startIndex)") }
            let nTrim = spec.count.trimmingCharacters(in: .whitespacesAndNewlines)
            if Int(nTrim) != nil || (isIdentifier(nTrim) && !reserved.contains(nTrim)) {
                args.append("N=\(nTrim)")
            } else {
                args.append("N=\(quote(nTrim))")
            }
            let st = spec.effectiveStyle(name: name)
            if st != .points { args.append("style=\(st.rawValue)") }
            if spec.showPartialSums { args.append("sums=true") }
            if spec.showLimit {
                args.append("limit=\(quote(spec.limitExpr))")
                args.append("eps=\(quote(spec.epsExpr))")
            }
            if !spec.showNotes { args.append("notes=false") }
            return ("sequence", args)
        }
    }

    static func styleAttrs(_ s: Style, default d: Style) -> [String] {
        var a: [String] = []
        if s.color != d.color { a.append("color=\(color(s.color))") }
        if s.lineWidth != d.lineWidth { a.append("width=\(num(s.lineWidth))") }
        if s.dash != d.dash { a.append("dash=\(s.dash.rawValue)") }
        if s.pointSize != d.pointSize { a.append("size=\(num(s.pointSize))") }
        if s.fillOpacity != d.fillOpacity { a.append("fill=\(num(s.fillOpacity))") }
        if s.marks != d.marks { a.append("marks=\(s.marks)") }
        if s.hollow != d.hollow { a.append("hollow=\(s.hollow)") }
        if s.pointOutline != d.pointOutline { a.append("outline=\(color(s.pointOutline))") }
        if s.showDot != d.showDot { a.append("dot=\(s.showDot)") }
        if s.arrowSize != d.arrowSize { a.append("arrow=\(num(s.arrowSize))") }
        if s.pattern != d.pattern { a.append("pattern=\(s.pattern.rawValue)") }
        if let r = s.rightAngle, r != d.rightAngle { a.append("right=\(r)") }
        return a
    }

    static func labelAttrs(_ l: LabelSpec, default d: LabelSpec) -> [String] {
        var a: [String] = []
        if l.text != d.text, let t = l.text { a.append("label=\(quote(t))") }
        // 写了 label 却没写 showLabel 时读回来是显示：隐藏的要明写
        if l.visible != d.visible || (!l.visible && l.text != d.text && l.text != nil) { a.append("showLabel=\(l.visible)") }
        if l.offset.x != d.offset.x { a.append("labelDx=\(num(l.offset.x))") }
        if l.offset.y != d.offset.y { a.append("labelDy=\(num(l.offset.y))") }
        if l.fontSize != d.fontSize { a.append("fontSize=\(num(l.fontSize))") }
        if l.color != d.color, let c = l.color { a.append("labelColor=\(color(c))") }
        // 用户挪过的位置：写明不避让，AI 照抄去画新图时也不会动它
        if l.auto != d.auto || (!l.auto && l.offset != d.offset) { a.append("autoLabel=\(l.auto)") }
        return a
    }

    // MARK: 词法辅助

    static func num(_ v: Double) -> String {
        if v == v.rounded(), abs(v) < 1e15 { return String(Int64(v)) }
        return "\(v)"
    }

    /// 加引号。为了让 LaTeX 好读，只有 \" 和 \\ 是转义：\frac 原样写出，不会被当成转义
    public static func quote(_ s: String) -> String {
        var out = "\""
        let chars = Array(s.replacingOccurrences(of: "\n", with: " "))
        for (i, ch) in chars.enumerated() {
            if ch == "\"" {
                out += "\\\""
            } else if ch == "\\" {
                let next: Character? = i + 1 < chars.count ? chars[i + 1] : nil
                out += (next == nil || next == "\\" || next == "\"") ? "\\\\" : "\\"
            } else {
                out.append(ch)
            }
        }
        return out + "\""
    }

    static func isIdentifier(_ s: String) -> Bool {
        guard let f = s.first, f.isLetter || f == "_" else { return false }
        return s.allSatisfy { $0.isLetter || $0.isNumber || $0 == "_" || $0 == "'" || $0 == "′" }
    }

    static let reserved: Set<String> = ["true", "false"]

    /// 名字写进脚本时的形式（不合法时加反引号）
    static func token(_ name: String) -> String {
        isIdentifier(name) && !reserved.contains(name) ? name : "`\(name.replacingOccurrences(of: "`", with: "'"))`"
    }

    static func color(_ c: RGBA) -> String {
        for n in ["ink", "black", "blue", "gray", "red", "brown", "green", "orange", "purple", "white"] where namedColors[n] == c {
            return n
        }
        let comps = [c.r, c.g, c.b, c.a]
        let bytes = comps.map { ($0 * 255).rounded() }
        if zip(comps, bytes).allSatisfy({ abs($0 - $1 / 255) < 1e-12 }) {
            let hex = bytes.prefix(c.a == 1 ? 3 : 4).map { String(format: "%02x", Int($0)) }.joined()
            return "#" + hex
        }
        return "rgba(\(comps.map(num).joined(separator: ", ")))"
    }

    static let namedColors: [String: RGBA] = [
        "black": .black, "ink": .ink, "blue": .blue, "gray": .gray, "grey": .gray, "red": .red, "brown": .brown,
        "green": RGBA(0.15, 0.6, 0.3), "orange": RGBA(0.9, 0.45, 0.1), "purple": RGBA(0.55, 0.25, 0.75),
        "white": RGBA(1, 1, 1),
    ]

    // MARK: - 解析

    /// 一个参数：位置参数或 key=value
    struct RawArg {
        var key: String?
        var text: String
    }

    struct Statement {
        var line: Int
        /// nil：没写名字，自动命名
        var name: String?
        var ctor: String
        var args: [RawArg]
        var attrs: [RawArg]
    }

    public static func parse(_ text: String) throws -> [GeoObject] {
        let stmts = try statements(text)
        var builder = Builder(statements: stmts)
        return try builder.build()
    }

    /// 在已有对象的基础上执行脚本（输入栏用）：可以引用已有对象；名字可省略（自动命名）；
    /// 给已有的名字赋值表示重新定义（例如 A = (2, 3) 移动自由点，A = midpoint(B, C) 改成中点）。
    /// 返回执行后的全部对象（已按依赖排好序）。
    public static func apply(_ text: String, to objects: [GeoObject]) throws -> [GeoObject] {
        let stmts = try statements(text)
        var builder = Builder(statements: stmts, base: objects)
        return try builder.build()
    }

    /// 按分号拆开同一行里的多条语句（引号、括号里的分号不算）
    static func splitSemicolons(_ line: String) -> [String] {
        var parts: [String] = [], cur = ""
        var depth = 0, inString = false, escaped = false
        for ch in line {
            if inString {
                if escaped { escaped = false } else if ch == "\\" { escaped = true } else if ch == "\"" { inString = false }
            } else if ch == "\"" { inString = true
            } else if "([{".contains(ch) { depth += 1
            } else if ")]}".contains(ch) { depth -= 1
            } else if ch == ";", depth == 0 { parts.append(cur); cur = ""; continue }
            cur.append(ch)
        }
        parts.append(cur)
        return parts
    }

    /// axes(…) 里明写了要画的部分（grid、ticks、numbers）：配图样式默认去掉这些，写了的要留着
    public static func writtenAxisParts(_ text: String) -> Set<String> {
        var out = Set<String>()
        for s in (try? statements(text)) ?? [] where s.ctor == "axes" {
            for a in s.args { if let k = a.key, ["grid", "ticks", "numbers"].contains(k), ["true", "yes"].contains(a.text) { out.insert(k) } }
        }
        return out
    }

    static func statements(_ text: String) throws -> [Statement] {
        var out: [Statement] = []
        for (i, rawLine) in text.components(separatedBy: .newlines).enumerated() {
          let n = i + 1
          let whole = rawLine.trimmingCharacters(in: .whitespaces)
          if whole.isEmpty || whole.hasPrefix("#") || whole.hasPrefix("//") { continue }
          for piece in splitSemicolons(whole) {
            // 引号外面的撇号统一（引号里是标注，照原样）
            var quoted = false
            let line = String(piece.trimmingCharacters(in: .whitespaces).map { ch -> Character in
                if ch == "\"" { quoted.toggle() }
                return !quoted && (ch == "′" || ch == "’" || ch == "ʹ") ? "'" : ch
            })
            if line.isEmpty { continue }
            var s = Substring(line)
            // 名字 = …；名字可以省略（直接写构造）
            var name: String?
            let save = s
            if let nm = takeName(&s) {
                skipSpaces(&s)
                if s.first == "=" {
                    name = nm
                    s = s.dropFirst()
                    skipSpaces(&s)
                } else {
                    s = save
                }
            }
            var ctor = "point"
            if s.first != "(" {
                // (x, y) 是 point(x, y) 的简写
                ctor = String(s.prefix { $0.isLetter || $0.isNumber || $0 == "_" })
                guard !ctor.isEmpty else {
                    throw ScriptError(line: n, message: "应写成 名字 = 构造(参数)，例如 A = point(0, 0)、A = (1, 2) 或 c = circle(A, B)")
                }
                s = s.dropFirst(ctor.count)
                skipSpaces(&s)
            }
            guard s.first == "(" else { throw ScriptError(line: n, message: "\(ctor) 后面缺少 (") }
            guard let argsText = takeGroup(&s, open: "(", close: ")") else { throw ScriptError(line: n, message: "括号不配对") }
            skipSpaces(&s)
            var attrsText = ""
            if s.first == "[" {
                guard let a = takeGroup(&s, open: "[", close: "]") else { throw ScriptError(line: n, message: "方括号不配对") }
                attrsText = a
                skipSpaces(&s)
            }
            guard s.isEmpty else { throw ScriptError(line: n, message: "无法理解行尾的 “\(s)”") }
            out.append(Statement(line: n, name: name, ctor: ctor,
                                 args: try splitArgs(argsText, line: n), attrs: try splitArgs(attrsText, line: n)))
          }
        }
        return out
    }

    static func skipSpaces(_ s: inout Substring) { s = s.drop { $0 == " " || $0 == "\t" } }

    static func takeName(_ s: inout Substring) -> String? {
        if s.first == "`" {
            let body = s.dropFirst()
            guard let end = body.firstIndex(of: "`") else { return nil }
            let name = String(body[body.startIndex..<end])
            s = body[body.index(after: end)...]
            return name
        }
        let name = String(s.prefix { $0.isLetter || $0.isNumber || $0 == "_" || $0 == "'" || $0 == "′" })
        guard isIdentifier(name) else { return nil }
        s = s.dropFirst(name.count)
        return name
    }

    /// 取出 open…close 之间的内容（考虑嵌套和引号）
    static func takeGroup(_ s: inout Substring, open: Character, close: Character) -> String? {
        guard s.first == open else { return nil }
        var depth = 0
        var inString = false, escaped = false, inTick = false
        var idx = s.startIndex
        while idx < s.endIndex {
            let ch = s[idx]
            if inString {
                if escaped { escaped = false } else if ch == "\\" { escaped = true } else if ch == "\"" { inString = false }
            } else if inTick {
                if ch == "`" { inTick = false }
            } else if ch == "\"" { inString = true
            } else if ch == "`" { inTick = true
            } else if ch == "(" || ch == "[" || ch == "{" { depth += 1
            } else if ch == ")" || ch == "]" || ch == "}" {
                depth -= 1
                if depth == 0 {
                    guard ch == close else { return nil }
                    let content = String(s[s.index(after: s.startIndex)..<idx])
                    s = s[s.index(after: idx)...]
                    return content
                }
            }
            idx = s.index(after: idx)
        }
        return nil
    }

    static func splitArgs(_ text: String, line: Int) throws -> [RawArg] {
        var parts: [String] = []
        var cur = ""
        var depth = 0
        var inString = false, escaped = false, inTick = false
        for ch in text {
            if inString {
                if escaped { escaped = false } else if ch == "\\" { escaped = true } else if ch == "\"" { inString = false }
            } else if inTick {
                if ch == "`" { inTick = false }
            } else if ch == "\"" { inString = true
            } else if ch == "`" { inTick = true
            } else if "([{".contains(ch) { depth += 1
            } else if ")]}".contains(ch) { depth -= 1
            } else if ch == ",", depth == 0 {
                parts.append(cur); cur = ""; continue
            }
            cur.append(ch)
        }
        if !cur.trimmingCharacters(in: .whitespaces).isEmpty || !parts.isEmpty { parts.append(cur) }
        return try parts.map { raw in
            let t = raw.trimmingCharacters(in: .whitespaces)
            if t.isEmpty { throw ScriptError(line: line, message: "参数之间多了逗号") }
            // key=value（不是 ==）
            let key = t.prefix { $0.isLetter || $0.isNumber || $0 == "_" }
            if !key.isEmpty, key.first!.isLetter {
                var rest = t.dropFirst(key.count)
                skipSpaces(&rest)
                if rest.first == "=", rest.dropFirst().first != "=" {
                    return RawArg(key: String(key), text: rest.dropFirst().trimmingCharacters(in: .whitespaces))
                }
            }
            return RawArg(key: nil, text: t)
        }
    }

    static func unquote(_ t: String) -> String? {
        guard t.count >= 2, t.first == "\"", t.last == "\"" else { return nil }
        let chars = Array(t.dropFirst().dropLast())
        var out = ""
        var i = 0
        while i < chars.count {
            if chars[i] == "\\", i + 1 < chars.count, chars[i + 1] == "\\" || chars[i + 1] == "\"" {
                out.append(chars[i + 1])
                i += 2
            } else {
                out.append(chars[i])
                i += 1
            }
        }
        return out
    }

    // MARK: 构建

    struct Builder {
        let statements: [Statement]
        var sketch = Sketch()
        var names: [String: UUID] = [:]
        /// 脚本里显式写出的立体顶点 / 坐标轴直线（否则自动生成）
        var explicitVertices = Set<String>()
        var explicitAxisLines = Set<String>()
        var declared = Set<String>()
        var line = 0

        /// 执行前已有的对象（只有它们可以被重新定义）
        var existing = Set<UUID>()

        init(statements: [Statement], base: [GeoObject] = []) {
            self.statements = statements
            sketch = Sketch(objects: base)
            for o in base {
                names[o.name] = o.id
                declared.insert(o.name)
                existing.insert(o.id)
            }
            for s in statements {
                if let n = s.name { declared.insert(n) }
                if let first = s.args.first, first.key == nil {
                    let target = first.text.hasPrefix("`") ? String(first.text.dropFirst().dropLast()) : first.text
                    if s.ctor == "vertex" { explicitVertices.insert(target) }
                    if s.ctor == "xAxis" || s.ctor == "yAxis" { explicitAxisLines.insert(target) }
                }
            }
        }

        func fail(_ m: String) -> ScriptError { ScriptError(line: line, message: m) }

        mutating func build() throws -> [GeoObject] {
            var redefined = false
            var seen: [String: String] = [:]
            for raw in statements {
              line = raw.line
              // 一模一样的语句写了两遍：第二遍不管
              if let n = raw.name {
                  let same = ([raw.ctor] + (raw.args + [RawArg(key: nil, text: "|")] + raw.attrs).map { ($0.key ?? "") + "=" + $0.text }).joined(separator: ",")
                  if seen[n] == same { continue }
                  seen[n] = same
              }
              for st in try natural(raw) {
                var args = Args(raw: st.args, line: st.line, names: names, sketch: sketch)
                let def = try definition(st.ctor, &args, targetName: st.name)
                try args.finish(st.ctor)
                if let n = st.name, let old = names[n] {
                    guard existing.contains(old), let obj = sketch[old] else { throw fail("名字 \(n) 重复了") }
                    // 重新定义已有对象
                    guard obj.kind == def.kind else {
                        throw fail("\(n) 是\(obj.kind.chineseName)，不能重新定义成\(def.kind.chineseName)")
                    }
                    let forbidden = sketch.descendants(of: [old]).union([old])
                    guard !def.dependencies.contains(where: forbidden.contains) else {
                        throw fail("\(n) 不能依赖它自己（或依赖它的对象）")
                    }
                    if let c = sketch.nameCycle(old, def) { throw fail("\(n) 的式子里用了 \(c)，而 \(c) 又依赖 \(n)，不能绕成一圈") }
                    let (name, style, label, hidden, locked) = try attributes(st, def, baseName: n, base: obj)
                    sketch[old] = GeoObject(id: old, name: name, definition: def, style: style, label: label,
                                            hidden: hidden, locked: locked)
                    let anim = try animation(st, base: obj.animation)
                    let poly = try polygonInfo(st, def, base: obj.definition == def ? obj.polygonInfo : nil)
                    sketch[old]?.polygonInfo = poly
                    sketch[old]?.animation = anim
                    let when = try condition(st, base: obj.showWhen)
                    sketch[old]?.showWhen = when
                    if when == nil, obj.showWhen?.off == true, !st.attrs.contains(where: { ($0.key ?? $0.text) == "hidden" }) { sketch[old]?.hidden = false }
                    redefined = true
                    continue
                }
                let auto = st.name ?? autoName(for: def.kind)
                let (name, style, label, hidden, locked) = try attributes(st, def, baseName: auto, base: nil)
                let id = sketch.add(def, name: name, style: style, label: label, hidden: hidden, locked: locked)
                let anim = try animation(st, base: nil)
                let poly = try polygonInfo(st, def, base: nil)
                sketch[id]?.polygonInfo = poly
                sketch[id]?.animation = anim
                let when = try condition(st, base: nil)
                sketch[id]?.showWhen = when
                names[auto] = id   // 脚本里用左边的名字引用（name= 属性只改显示名）
                autoChildren(st, def, id)
              }
            }
            if redefined { sketch.sortTopologically() }
            for o in sketch.objects where o.kind == .solid { sketch.syncSolidVertices(o.id) }
            guard sketch.isWellFormed else { throw ScriptError(line: 0, message: "对象之间的引用关系有误") }
            sketch.settleConditions()
            return sketch.objects
        }

        /// 没写名字时：和 App 一样按类型取下一个空闲名字（也避开脚本里后面声明的名字）
        mutating func autoName(for kind: ObjectKind) -> String {
            var probe = sketch
            var n = probe.nextName(for: kind)
            while declared.contains(n) {
                probe.objects.append(GeoObject(name: n, definition: .freePoint(x: 0, y: 0)))
                n = probe.nextName(for: kind)
            }
            declared.insert(n)
            return n
        }

        /// 立体图形的顶点、坐标轴的 x / y 轴直线：脚本没有写出时自动生成，可以直接用默认名字引用
        mutating func autoChildren(_ st: Statement, _ def: Definition, _ id: UUID) {
            /// 名字被占用时：和 App 一样取下一个空闲的大写字母（A…Z，再 A_1…）
            func unique(_ want: String, _ fallback: () -> String) -> String {
                let taken = Set(sketch.objects.map(\.name)).union(declared)
                if !taken.contains(want) { return want }
                let f = fallback()
                if !f.isEmpty, !taken.contains(f) { return f }
                for r in 0..<100 {
                    for c in (65...90).map({ String(UnicodeScalar($0)!) }) {
                        let n = r == 0 ? c : "\(c)_\(r)"
                        if !taken.contains(n) { return n }
                    }
                }
                return want + "_v"
            }
            switch def {
            case .solid(let spec) where !explicitVertices.contains(st.name ?? ""):
                for (i, n) in SolidBuilder.vertexNames(spec).enumerated() {
                    let name = unique(n) { "" }
                    let vid = sketch.add(.solidVertex(solid: id, index: i), name: name, label: LabelSpec(offset: .zero, auto: true))
                    names[name] = vid
                }
            case .axes where !explicitAxisLines.contains(st.name ?? ""):
                let style = sketch[id]?.style
                for axis in 0..<2 {
                    let n = unique(axis == 0 ? "x轴" : "y轴") { axis == 0 ? "xAxis" : "yAxis" }
                    let lid = sketch.add(.axisLine(axes: id, axis: axis), name: n, style: style, label: LabelSpec(visible: false))
                    names[n] = lid
                }
            default:
                break
            }
        }

        func definition(_ ctor: String, _ a: inout Args, targetName: String? = nil) throws -> Definition {
            switch ctor {
            case "point":
                // 坐标带引号：由式子决定的点
                if a.quoted(0) || a.quoted(1) { return .computedPoint(x: try a.expression(0), y: try a.expression(1)) }
                return .freePoint(x: try a.number(0), y: try a.number(1))
            case "pointOnLine": return .pointOnLine(line: try a.ref(0, kinds: [.line]), t: try a.number(1))
            case "pointOnCircle": return .pointOnCircle(circle: try a.ref(0, kinds: [.circle]), angle: try a.number(1))
            case "pointOnCurve": return .pointOnCurve(curve: try a.ref(0, kinds: [.function, .conic, .arc, .locus]), t: try a.number(1))
            case "midpoint": return .midpoint(a: try a.ref(0, kinds: [.point]), b: try a.ref(1, kinds: [.point]))
            case "intersection":
                return .intersection(a: try a.ref(0), b: try a.ref(1), branch: try a.int(2, default: 0))
            case "segment", "line", "ray", "vector":
                return .lineThrough(a: try a.ref(0, kinds: [.point]), b: try a.ref(1, kinds: [.point]), kind: LineKind(rawValue: ctor)!)
            case "perpendicular": return .perpendicular(line: try a.ref(0, kinds: [.line]), point: try a.ref(1, kinds: [.point]))
            case "parallel": return .parallel(line: try a.ref(0, kinds: [.line]), point: try a.ref(1, kinds: [.point]))
            case "perpendicularBisector":
                return .perpendicularBisector(a: try a.ref(0, kinds: [.point]), b: try a.ref(1, kinds: [.point]))
            case "angleBisector":
                return .angleBisector(a: try a.ref(0, kinds: [.point]), vertex: try a.ref(1, kinds: [.point]), c: try a.ref(2, kinds: [.point]))
            case "tangent":
                return .tangent(curve: try a.ref(0, kinds: [.circle, .conic, .arc, .function]), point: try a.ref(1, kinds: [.point]),
                                branch: try a.int(2, default: 0))
            case "tangentPoint": return .tangentPoint(tangent: try a.ref(0, kinds: [.line]))
            case "circle":
                // circle(A, B, C) 过三点；circle(O, 2)、circle(O, "r") 是圆心和半径
                if a.positionalCount == 3 { return .circle3(a: try a.ref(0, kinds: [.point]), b: try a.ref(1, kinds: [.point]), c: try a.ref(2, kinds: [.point])) }
                if let t = a.pos(1), t.hasPrefix("\"") || Double(t) != nil { return .circleRadius(center: try a.ref(0, kinds: [.point]), radius: try a.expression(1)) }
                return .circle(center: try a.ref(0, kinds: [.point]), through: try a.ref(1, kinds: [.point]))
            case "triangleCenter":
                let kindName = try a.word(3)
                guard let k = TriangleCenterKind(rawValue: kindName) else {
                    throw fail("三角形的心应为 circumcenter（外心）、incenter（内心）、centroid（重心）或 orthocenter（垂心）")
                }
                return .triangleCenter(a: try a.ref(0, kinds: [.point]), b: try a.ref(1, kinds: [.point]), c: try a.ref(2, kinds: [.point]), kind: k)
            case "incircle":
                return .incircle(a: try a.ref(0, kinds: [.point]), b: try a.ref(1, kinds: [.point]), c: try a.ref(2, kinds: [.point]))
            case "compass":
                return .compassCircle(center: try a.ref(0, kinds: [.point]), a: try a.ref(1, kinds: [.point]), b: try a.ref(2, kinds: [.point]))
            case "functionPoint":
                let kindName = try a.word(1)
                guard let k = FunctionPointKind(rawValue: kindName) else { throw fail("functionPoint 的类型应为 zero（零点）或 extremum（极值点）") }
                return .functionPoint(curve: try a.ref(0, kinds: [.function]), kind: k, index: try a.int(2, default: 0))
            case "region":
                // region(f, "a", "b") 或 region(f, g, "a", "b")
                let upper = try a.ref(0, kinds: [.function, .line])
                if a.positionalCount >= 4 {
                    return .region(upper: upper, lower: try a.ref(1, kinds: [.function, .line]), a: try a.expression(2), b: try a.expression(3))
                }
                return .region(upper: upper, lower: nil, a: try a.expression(1), b: try a.expression(2))
            case "circleRadius": return .circleRadius(center: try a.ref(0, kinds: [.point]), radius: try a.expression(1))
            case "polarPoint":
                // polarPoint(A, "3", "30") 或 polarPoint("3", "30")（从原点出发）
                if a.positionalCount >= 3 {
                    return .polarPoint(origin: try a.ref(0, kinds: [.point]), r: try a.expression(1), angle: try a.expression(2))
                }
                return .polarPoint(origin: nil, r: try a.expression(0), angle: try a.expression(1))
            case "implicit":
                let e = try a.word(0), polar = try a.bool("polar", default: false)
                do { _ = try ImplicitGeom.parse(e, polar: polar) }
                catch let error as ExprError { throw fail("隐函数方程有误：\(error.message)") }
                return .implicit(equation: e, polar: polar)
            case "polar":
                return .polarCurve(expr: try a.expression(0), tMin: try a.number(1, default: 0), tMax: try a.number(2, default: 2 * .pi))
            case "harmonic":
                return .harmonicPoint(a: try a.ref(0, kinds: [.point]), b: try a.ref(1, kinds: [.point]), c: try a.ref(2, kinds: [.point]))
            case "piece":
                // piece(k, X, Y, t0, t1)：曲线 k 从 X 到 Y 的一段；none 表示到曲线的端点
                let c = try a.ref(0, kinds: [.function, .conic])
                func end(_ i: Int) throws -> UUID? {
                    if a.positional.count > i, a.positional[i] == "none" { _ = a.pos(i); return nil }
                    return try a.ref(i, kinds: [.point])
                }
                let f = try end(1), t = try end(2)
                return .curvePiece(curve: c, from: f, to: t, hintFrom: try a.number(3, default: 0), hintTo: try a.number(4, default: 0))
            case "harmonicLine":
                return .harmonicLine(a: try a.ref(0, kinds: [.line]), b: try a.ref(1, kinds: [.line]), c: try a.ref(2, kinds: [.line]))
            case "foot":
                return .footPoint(p: try a.ref(0, kinds: [.point]), a: try a.ref(1, kinds: [.point]), b: try a.ref(2, kinds: [.point]))
            case "division":
                let n = try a.int(2), i = try a.int(3)
                guard n >= 2, n <= 200, i >= 0, i <= n else { throw fail("division 的份数应为 2…200，序号 0…n") }
                return .divisionPoint(a: try a.ref(0, kinds: [.point]), b: try a.ref(1, kinds: [.point]), n: n, index: i)
            case "curveDivision":
                let n = try a.int(1), i = try a.int(2)
                guard n >= 2, n <= 200, i >= 0, i <= n else { throw fail("curveDivision 的份数应为 2…200，序号 0…n") }
                return .curveDivision(curve: try a.ref(0, kinds: [.circle, .arc, .line]), n: n, index: i,
                                      from: a.positionalCount > 3 ? try a.ref(3, kinds: [.point]) : nil)
            case "fillRegion":
                // fillRegion(曲线…, x1, y1, x2, y2, …)：由这些曲线围成、包含各点的面
                var curves: [UUID] = [], nums: [Double] = []
                for (i, t) in a.positional.enumerated() {
                    if Double(t) != nil || t.hasPrefix("-") || t.first.map({ $0.isNumber }) == true { nums.append(try a.number(i)) }
                    else { curves.append(try a.ref(i, kinds: [.line, .circle, .conic, .arc, .function, .polygon, .solid])) }
                }
                guard !curves.isEmpty, !nums.isEmpty, nums.count % 2 == 0 else { throw fail("fillRegion(曲线…, x, y)：先写围成区域的线，再写区域里一个点的坐标") }
                let seeds = stride(from: 0, to: nums.count, by: 2).map { Vec2(nums[$0], nums[$0 + 1]) }
                var sides: [[Int]] = []
                if let t = a.kw("sides") {
                    let raw = t.filter { $0 != "\"" && $0 != " " }   // 网页版没有 CharacterSet
                    sides = raw.split(separator: ";").map { $0.split(separator: ",").compactMap { Int(String($0)) } }
                    if sides.count != seeds.count || sides.contains(where: { $0.count != curves.count }) { sides = [] }
                }
                return .fillRegion(curves: curves, seeds: seeds, sides: sides)
            case "fillDifference", "fillIntersection":
                guard a.positionalCount >= 2 else { throw fail("\(ctor) 至少需要 2 个封闭图形") }
                return .fillArea(op: ctor == "fillDifference" ? .difference : .intersection,
                                 shapes: try (0..<a.positionalCount).map { try a.ref($0, kinds: [.polygon, .circle, .conic, .arc, .function]) })
            case "regularVertex":
                let n = try a.int(2), i = try a.int(3)
                guard n >= 3, n <= 60, i >= 0, i < n else { throw fail("regularVertex 的边数应为 3…60，顶点下标 0…n−1") }
                return .regularVertex(a: try a.ref(0, kinds: [.point]), b: try a.ref(1, kinds: [.point]), n: n, index: i)
            case "circle3": return .circle3(a: try a.ref(0, kinds: [.point]), b: try a.ref(1, kinds: [.point]), c: try a.ref(2, kinds: [.point]))
            case "polygon":
                guard a.positionalCount >= 3 else { throw fail("polygon 至少需要 3 个顶点") }
                return .polygon(points: try (0..<a.positionalCount).map { try a.ref($0, kinds: [.point]) })
            case "axes":
                var s = AxesSpec()
                s.showGrid = try a.bool("grid", default: s.showGrid)
                s.showTicks = try a.bool("ticks", default: s.showTicks)
                s.showNumbers = try a.bool("numbers", default: s.showNumbers)
                s.showArrows = try a.bool("arrows", default: s.showArrows)
                if let (v, t) = try a.step("tickStep") { s.setStep(axis: 0, v, t) }
                if let (v, t) = try a.step("yTickStep") { s.setStep(axis: 1, v, t) } else { s.implyY() }
                s.polar = try a.bool("polar", default: s.polar)
                // 旧写法 piTicks=true 就是横轴间距 π/2
                if try a.bool("piTicks", default: false), !s.polar, s.xExact?.irrational != true { s.setStep(axis: 0, .pi / 2, "pi/2") }
                let radius = try a.number("radius", default: 0)
                if radius > 0 { s.xMax = radius }
                s.xLabel = try a.string("xLabel", default: s.xLabel)
                s.yLabel = try a.string("yLabel", default: s.yLabel)
                s.showOrigin = try a.bool("origin", default: s.showOrigin)
                s.originLabel = try a.string("originLabel", default: s.originLabel)
                for (t, name) in ConstructionScript.axisTextNames {
                    s[style: t] = AxisTextStyle(offset: Vec2(try a.number("\(name)Dx", default: 0), try a.number("\(name)Dy", default: 0)),
                                                size: try a.number("\(name)Size", default: 0))
                }
                s.textScale = min(4, max(0.4, try a.number("textScale", default: s.textScale)))
                s.showXAxis = try a.bool("xAxis", default: s.showXAxis)
                s.showYAxis = try a.bool("yAxis", default: s.showYAxis)
                // 写了范围就是有限延伸，两端要一起写
                if let lo = try a.optionalNumber("xMin"), let hi = try a.optionalNumber("xMax") {
                    guard hi > lo else { throw fail("xMax 要比 xMin 大") }
                    (s.xFinite, s.xMin, s.xMax) = (true, lo, hi)
                }
                if let lo = try a.optionalNumber("yMin"), let hi = try a.optionalNumber("yMax") {
                    guard hi > lo else { throw fail("yMax 要比 yMin 大") }
                    (s.yFinite, s.yMin, s.yMax) = (true, lo, hi)
                }
                return .axes(s)
            case "grid", "frame":
                // 四个参数都可以不写，也可以写名字：grid(columns=8, rows=6)
                let o = Vec2(try a.number("x", default: try a.number(0, default: 0)), try a.number("y", default: try a.number(1, default: 0)))
                let cols = try a.int("columns", default: try a.int(2, default: ctor == "grid" ? 8 : 10)), rows = try a.int("rows", default: try a.int(3, default: ctor == "grid" ? 6 : 10))
                guard (1...GridSpec.maxCells).contains(cols), (1...GridSpec.maxCells).contains(rows) else { throw fail("\(ctor) 的列数、行数应为 1…\(GridSpec.maxCells)") }
                var g = ctor == "grid" ? GridSpec(origin: o, columns: cols, rows: rows) : .frame(origin: o, columns: cols, rows: rows)
                let w = try a.number("cell", default: 1), h = try a.number("cellY", default: w)
                guard w > 0, h > 0 else { throw fail("cell 要大于 0") }
                g.cell = Vec2(w, h)
                if let l = try a.optionalNumber("left") { g.left = min(cols, max(0, Int(limited: l))); g.right = cols - g.left }
                if let d = try a.optionalNumber("down") { g.down = min(rows, max(0, Int(limited: d))); g.up = rows - g.down }
                g.showGrid = try a.bool("lines", default: g.showGrid)
                g.major = Int(limited: try a.number("major", default: 0), 1e6)
                for (key, kp) in ConstructionScript.gridAxisFlags { g.axes[keyPath: kp] = try a.bool(key, default: g.axes[keyPath: kp]) }
                for (key, kp) in ConstructionScript.gridAxisNames { g.axes[keyPath: kp] = try a.string(key, default: g.axes[keyPath: kp]) }
                for (t, name) in ConstructionScript.axisTextNames {
                    g.axes[style: t] = AxisTextStyle(offset: Vec2(try a.number("\(name)Dx", default: 0), try a.number("\(name)Dy", default: 0)),
                                                size: try a.number("\(name)Size", default: 0))
                }
                g.axes.textScale = min(4, max(0.4, try a.number("textScale", default: g.axes.textScale)))
                g.normalize()
                return .grid(g)
            case "xAxis", "yAxis": return .axisLine(axes: try a.ref(0, kinds: [.axes]), axis: ctor == "xAxis" ? 0 : 1)
            case "text": return .text(x: try a.number(0), y: try a.number(1))
            case "ink":
                guard a.positionalCount >= 2, a.positionalCount % 2 == 0 else {
                    throw fail("ink(x1, y1, x2, y2, …) 需要至少一对坐标（偶数个数字）")
                }
                var pts: [Vec2] = []
                pts.reserveCapacity(a.positionalCount / 2)
                for i in stride(from: 0, to: a.positionalCount, by: 2) {
                    pts.append(Vec2(try a.number(i), try a.number(i + 1)))
                }
                return .ink(InkSpec(points: pts, highlighter: try a.bool("highlighter", default: false)))
            case "function":
                // 范围也可以按顺序写：function("x^2", -1, 3)
                let lo = try a.optionalNumber("xMin") ?? (a.positionalCount > 1 ? a.number(1) : nil)
                return .function(expr: try a.expression(0, leftSide: "y"), xMin: lo, xMax: try a.optionalNumber("xMax") ?? (a.positionalCount > 2 ? a.number(2) : nil))
            case "piecewise":
                guard a.positionalCount >= 4, a.positionalCount % 4 == 0 else {
                    throw fail("piecewise 每段需要 4 个参数：表达式、左端点、右端点、开闭标记（\"[]\" / \"[)\" / \"(]\" / \"()\"）")
                }
                var pieces: [PiecewisePiece] = []
                for idx in stride(from: 0, to: a.positionalCount, by: 4) {
                    let expr = try a.expression(idx)
                    let loRaw = a.pos(idx + 1) ?? ""
                    let lo = ConstructionScript.unquote(loRaw) ?? loRaw
                    if !lo.trimmingCharacters(in: .whitespaces).isEmpty {
                        do { _ = try ExprParser.parse(lo) } catch let e as ExprError { throw fail("左端点 \(lo) 有误：\(e.message)") }
                    }
                    let hiRaw = a.pos(idx + 2) ?? ""
                    let hi = ConstructionScript.unquote(hiRaw) ?? hiRaw
                    if !hi.trimmingCharacters(in: .whitespaces).isEmpty {
                        do { _ = try ExprParser.parse(hi) } catch let e as ExprError { throw fail("右端点 \(hi) 有误：\(e.message)") }
                    }
                    let brRaw = a.pos(idx + 3) ?? ""
                    let br = ConstructionScript.unquote(brRaw) ?? brRaw
                    let loClosed: Bool, hiClosed: Bool
                    switch br {
                    case "[]": (loClosed, hiClosed) = (true, true)
                    case "[)": (loClosed, hiClosed) = (true, false)
                    case "(]": (loClosed, hiClosed) = (false, true)
                    case "()": (loClosed, hiClosed) = (false, false)
                    default: throw fail("第 \(idx / 4 + 1) 段的开闭标记 \(br) 有误，应为 \"[]\"、\"[)\"、\"(]\" 或 \"()\"")
                    }
                    pieces.append(PiecewisePiece(expr: expr, lo: lo, hi: hi, loClosed: loClosed, hiClosed: hiClosed))
                }
                // 复用参数分割器，min(a,b) 等表达式内部的逗号不分割区间。
                func interval(_ raw: String, range: Bool) throws -> (String, String)? {
                    guard let l = raw.first, let h = raw.last, "[(".contains(l), "])".contains(h) else { return nil }
                    var body = raw.dropFirst().dropLast().trimmingCharacters(in: .whitespaces)
                    if range {
                        guard l == "[", h == "]" else { throw fail("延拓范围应写成 [下限,上限]") }
                        if body.first == "," { body = "\"\"" + body }
                        if body.last == "," { body += "\"\"" }
                    }
                    if !body.contains(",") { return nil }
                    let parts = try ConstructionScript.splitArgs(body, line: line)
                    guard parts.count == 2 else { return nil }
                    let ends = parts.map { ConstructionScript.unquote($0.text) ?? $0.text }
                    for end in ends where !range || !end.isEmpty {
                        do { _ = try ExprParser.parse(end) } catch { throw fail("区间端点 \(end) 有误") }
                    }
                    return (ends[0], ends[1])
                }
                let period = try a.string("period", default: "").trimmingCharacters(in: .whitespaces)
                let extStr = try a.string("extend", default: PeriodicExtend.both.rawValue)
                guard let ext = PeriodicExtend(rawValue: extStr) else { throw fail("extend 应为 both 或 right") }
                let show = try a.bool("endpoints", default: true)
                var spec: PiecewiseSpec
                if let (lo, hi) = try interval(period, range: false) {
                    spec = PiecewiseSpec(pieces: pieces, periodLo: lo, periodHi: hi,
                                         periodLoClosed: period.first == "[", periodHiClosed: period.last == "]",
                                         rangeLo: ext == .right ? lo : "", showEndpoints: show)
                } else {
                    if !period.isEmpty {
                        do { _ = try ExprParser.parse(period) } catch { throw fail("周期区间 \(period) 有误") }
                    }
                    spec = PiecewiseSpec(pieces: pieces, period: period, extend: ext, showEndpoints: show)
                }
                if let raw = a.kw("range") {
                    guard let bounds = try interval(ConstructionScript.unquote(raw) ?? raw, range: true) else {
                        throw fail("延拓范围应写成 [下限,上限]")
                    }
                    (spec.rangeLo, spec.rangeHi) = bounds
                }
                return .piecewise(spec)
            case "parametric":
                return .parametric(x: try a.expression(0), y: try a.expression(1), tMin: try a.number(2), tMax: try a.number(3))
            case "angleMark":
                return .angleMark(a: try a.ref(0, kinds: [.point]), vertex: try a.ref(1, kinds: [.point]), c: try a.ref(2, kinds: [.point]),
                                  radius: try a.number("radius", default: a.positionalCount > 3 ? a.number(3) : 20))
            case "solid":
                let kindName = try a.word(0)
                guard let kind = SolidKind(rawValue: kindName) else {
                    throw fail("立体类型 \(kindName) 不存在，可用：\(SolidKind.allCases.map(\.rawValue).joined(separator: "、"))")
                }
                var s = SolidSpec(kind: kind)
                s.origin = Vec2(try a.number("x", default: 0), try a.number("y", default: 0))
                s.width = try a.number("width", default: s.width)
                s.depth = try a.number("depth", default: s.depth)
                s.height = try a.number("height", default: s.height)
                s.radius = try a.number("radius", default: s.radius)
                s.topRadius = try a.number("topRadius", default: s.topRadius)
                s.sides = try a.int("sides", default: s.sides)
                func pairs(_ t: String, _ what: String) throws -> [Vec2] {
                    try t.split(separator: " ").map { p in
                        let xy = p.split(separator: ",").compactMap { Double($0) }
                        guard xy.count == 2, xy.allSatisfy(\.isFinite) else { throw fail("\(what) 写成 \"x,y x,y …\"，例如 \"-2,-1 2,-1 0,2\"") }
                        return Vec2(xy[0], xy[1])
                    }
                }
                let baseText = try a.string("base", default: ""), shiftText = try a.string("shift", default: "")
                if !baseText.isEmpty {
                    let b = try pairs(baseText, "base")
                    guard [.cuboid, .prism, .pyramid].contains(kind) else { throw fail("base 只用于 cuboid、prism、pyramid") }
                    guard kind != .cuboid || b.count == 4 else { throw fail("cuboid 的 base 应有 4 个顶点") }
                    guard b.count <= 12, SolidBuilder.isConvex(b) else { throw fail("base 应是 3…12 个顶点的凸多边形，俯视逆时针") }
                    s.base = b
                    s.sides = b.count
                }
                if !shiftText.isEmpty {
                    guard kind != .sphere, let v = try pairs(shiftText, "shift").first else { throw fail("shift 不能用于 sphere") }
                    s.shift = v
                }
                s.keepShape = try a.bool("keepShape", default: false)
                s.angle = try a.number("angle", default: s.angle)
                s.ratio = try a.number("ratio", default: s.ratio)
                s.dashHidden = try a.bool("dashHidden", default: s.dashHidden)
                return .solid(s)
            case "vertex":
                let sid = try a.ref(0, kinds: [.solid])
                let i = try a.int(1)
                if case .solid(let spec)? = sketch[sid]?.definition {
                    let n = SolidBuilder.vertexNames(spec).count
                    guard i >= 0 && i < n else { throw fail("这个立体只有 \(n) 个顶点（下标 0…\(n - 1)）") }
                }
                return .solidVertex(solid: sid, index: i)
            case "edgePoint":
                return .solidEdgePoint(solid: try a.ref(0, kinds: [.solid]), i: try a.int(1), j: try a.int(2), t: try a.number(3))
            case "surfacePoint":
                return .solidSurfacePoint(solid: try a.ref(0, kinds: [.solid]), angle: try a.number(1), t: try a.number(2))
            case "section":
                return .section(a: try a.ref(0, kinds: [.point]), b: try a.ref(1, kinds: [.point]), c: try a.ref(2, kinds: [.point]))
            case "ellipse", "hyperbola":
                let f1 = try a.ref(0, kinds: [.point]), f2 = try a.ref(1, kinds: [.point]), p = try a.ref(2, kinds: [.point])
                return ctor == "ellipse" ? .ellipse(f1: f1, f2: f2, through: p) : .hyperbola(f1: f1, f2: f2, through: p)
            case "parabola": return .parabola(focus: try a.ref(0, kinds: [.point]), directrix: try a.ref(1, kinds: [.line]))
            case "conic":
                let kindName = try a.word(0)
                guard let kind = ConicKind(rawValue: kindName) else { throw fail("圆锥曲线类型应为 ellipse、hyperbola 或 parabola") }
                return .conicEquation(kind: kind, a: try a.expression(1), b: try a.expression(2, default: "0"),
                                      h: try a.expression(3, default: "0"), k: try a.expression(4, default: "0"),
                                      vertical: try a.bool("vertical", default: false))
            case "arc":
                return .arc(center: try a.ref(0, kinds: [.point]), start: try a.ref(1, kinds: [.point]), end: try a.ref(2, kinds: [.point]),
                            sector: try a.bool("sector", default: false))
            case "translate", "rotate", "reflect", "reflectPoint", "dilate", "rotateByAngle", "invert", "matrix":
                let src = try a.ref(0)
                guard let srcObj = sketch[src], Sketch.isTransformable(srcObj) else {
                    throw fail("\(a.raw.first?.text ?? "") 不能作变换（坐标轴、文本、函数、滑块不行）")
                }
                let t: TransformSpec
                switch ctor {
                case "translate": t = .translate(from: try a.ref(1, kinds: [.point]), to: try a.ref(2, kinds: [.point]))
                case "rotate": t = .rotate(center: try a.ref(1, kinds: [.point]), angle: try a.expression(2))
                case "reflect": t = .reflectLine(line: try a.ref(1, kinds: [.line]))
                case "reflectPoint": t = .reflectPoint(center: try a.ref(1, kinds: [.point]))
                case "rotateByAngle":
                    t = .rotateByAngle(center: try a.ref(1, kinds: [.point]), a: try a.ref(2, kinds: [.point]), vertex: try a.ref(3, kinds: [.point]),
                                       c: try a.ref(4, kinds: [.point]), clockwise: try a.bool("clockwise", default: false))
                case "invert": t = .invert(circle: try a.ref(1, kinds: [.circle]))
                case "matrix":
                    t = .matrix(MatrixSpec(try a.expression(1), try a.expression(2), try a.expression(3), try a.expression(4),
                                           tx: try a.expression(5, default: "0"), ty: try a.expression(6, default: "0")))
                default: t = .dilate(center: try a.ref(1, kinds: [.point]), factor: try a.expression(2))
                }
                var kind = t.defaultKind(for: srcObj)
                if t.changesKind, let k = a.kw("kind") {
                    guard let x = ObjectKind(rawValue: k) else { throw fail("kind 不认识：\(k)") }
                    kind = x
                }
                return .transformed(source: src, transform: t, kind: kind)
            case "slider":
                let v = try a.number(0), lo = try a.number(1), hi = try a.number(2)
                return .slider(value: v, min: lo, max: hi, step: try a.number(3, default: 0.1),
                               x: try a.number(4, default: 0), y: try a.number(5, default: 0))
            case "locus":
                return .locus(tracer: try a.ref(0, kinds: [.point]), driver: try a.ref(1, kinds: [.point, .slider]),
                              samples: try a.int("samples", default: 300))
            case "iterate":
                guard a.positionalCount >= 1 else {
                    throw fail("iterate 需要至少一组对应，例如 iterate([A,B,C,D] -> [E,F,G,H], depth=4)")
                }
                var maps: [[IterationPair]] = []
                for i in 0..<a.positionalCount {
                    guard let raw = a.pos(i) else { continue }
                    let parts: (String, String)
                    if let arrow = raw.range(of: "->") {
                        parts = (String(raw[..<arrow.lowerBound]), String(raw[arrow.upperBound...]))
                    } else if let arrow = raw.range(of: "→") {
                        parts = (String(raw[..<arrow.lowerBound]), String(raw[arrow.upperBound...]))
                    } else {
                        throw fail("第 \(i + 1) 组对应格式有误，应写成 [原象点…] -> [象点…]")
                    }
                    let lhs = try a.pointList(parts.0)
                    let rhs = try a.pointList(parts.1)
                    guard !lhs.isEmpty, lhs.count == rhs.count else {
                        throw fail("第 \(i + 1) 组对应的原象点与象点数量必须一致且非空")
                    }
                    guard Set(lhs).count == lhs.count else {
                        throw fail("第 \(i + 1) 组对应的原象点不能重复")
                    }
                    if let first = maps.first, first.map(\.source) != lhs {
                        throw fail("多组对应的原象点必须完全相同")
                    }
                    maps.append(zip(lhs, rhs).map { IterationPair(source: $0, target: $1) })
                }
                let depthRaw = a.kw("depth") ?? "3"
                let depth = (ConstructionScript.unquote(depthRaw) ?? depthRaw).trimmingCharacters(in: .whitespacesAndNewlines)
                guard !depth.isEmpty else { throw fail("depth 不能为空") }
                do { _ = try ExprParser.parse(depth) } catch let e as ExprError { throw fail("depth 表达式 \(depth) 有误：\(e.message)") }
                let onlyLast = try a.bool("onlyLast", default: false)
                let showPoints = try a.bool("showPoints", default: false)
                return .iteration(IterationSpec(maps: maps, depth: depth, onlyLast: onlyLast, showPoints: showPoints))
            case "sequence":
                let mode: SequenceSpec.Mode
                let expr: String
                var first = "1"
                var recursiveOrder = 1
                let seqName = targetName ?? "a"
                if let recRaw = a.kw("recursive") {
                    mode = .recursive
                    expr = (ConstructionScript.unquote(recRaw) ?? recRaw).trimmingCharacters(in: .whitespacesAndNewlines)
                    guard !expr.isEmpty else { throw fail("recursive 递推表达式不能为空") }
                    do {
                        let parsedRec = try SequenceSpec.preprocessRecursive(expr, name: seqName)
                        _ = try ExprParser.parse(parsedRec.preprocessed)
                        recursiveOrder = parsedRec.order
                    } catch let e as ExprError {
                        throw fail("递推表达式 \(expr) 有误：\(e.message)")
                    }
                    let firstRaw = a.kw("first") ?? "1"
                    first = (ConstructionScript.unquote(firstRaw) ?? firstRaw).trimmingCharacters(in: .whitespacesAndNewlines)
                    let firstItems = SequenceSpec.splitInitialTerms(first)
                    guard !firstItems.isEmpty else {
                        throw fail(SequenceSpec.missingInitialTermsMessage(order: recursiveOrder))
                    }
                    for (idx, item) in firstItems.prefix(recursiveOrder).enumerated() where item.isEmpty {
                        throw fail(recursiveOrder == 1 ? "first 首项表达式不能为空" : "第 \(idx + 1) 个首项不能为空")
                    }
                    guard firstItems.count >= recursiveOrder else {
                        throw fail(SequenceSpec.missingInitialTermsMessage(order: recursiveOrder))
                    }
                    for (idx, item) in firstItems.prefix(recursiveOrder).enumerated() {
                        do {
                            _ = try ExprParser.parse(item)
                        } catch let e as ExprError {
                            throw fail(recursiveOrder == 1 ? "首项表达式 \(item) 有误：\(e.message)" : "第 \(idx + 1) 个首项表达式 \(item) 有误：\(e.message)")
                        }
                    }
                } else {
                    mode = .explicit
                    if let kwExpr = a.kw("expr") {
                        expr = (ConstructionScript.unquote(kwExpr) ?? kwExpr).trimmingCharacters(in: .whitespacesAndNewlines)
                        guard !expr.isEmpty else { throw fail("通项表达式不能为空") }
                        do { _ = try ExprParser.parse(expr) } catch let e as ExprError { throw fail("通项表达式 \(expr) 有误：\(e.message)") }
                    } else {
                        expr = try a.expression(0)
                    }
                    if let firstRaw = a.kw("first") {
                        first = (ConstructionScript.unquote(firstRaw) ?? firstRaw).trimmingCharacters(in: .whitespacesAndNewlines)
                    }
                }
                let start = try a.int("start", default: 1)
                let countRaw = a.kw("N") ?? a.kw("n") ?? a.kw("count") ?? "20"
                let count = (ConstructionScript.unquote(countRaw) ?? countRaw).trimmingCharacters(in: .whitespacesAndNewlines)
                guard !count.isEmpty else { throw fail("项数 N 不能为空") }
                do { _ = try ExprParser.parse(count) } catch let e as ExprError { throw fail("项数 N 表达式 \(count) 有误：\(e.message)") }

                let styleRaw = try a.string("style", default: "points")
                let connect = try a.bool("connect", default: false)
                let plotStyle: SequenceSpec.PlotStyle
                switch styleRaw {
                case "points": plotStyle = connect ? .polyline : .points
                case "polyline", "line": plotStyle = .polyline
                case "bars", "bar": plotStyle = .bars
                case "numberLine", "numberline", "axis": plotStyle = .numberLine
                case "cobweb":
                    guard mode == .recursive else { throw fail("蛛网图 style=cobweb 仅适用于递推数列") }
                    guard recursiveOrder <= 1 else { throw fail("蛛网图 style=cobweb 仅适用于一阶递推数列") }
                    plotStyle = .cobweb
                default:
                    throw fail("style 应为 points（点列）、polyline（折线）、bars（竖条）、numberLine（数轴）或 cobweb（蛛网图）")
                }
                let s1 = try a.bool("sums", default: false)
                let s2 = try a.bool("showSum", default: false)
                let s3 = try a.bool("partialSums", default: false)
                let showSums = s1 || s2 || s3
                let limRaw = a.kw("limit")
                let epsRaw = a.kw("eps")
                let explicitShowLimit = a.kw("showLimit") != nil ? (try a.bool("showLimit", default: false)) : nil
                let showLimit = explicitShowLimit ?? (limRaw != nil)
                let limitExpr = limRaw.map { (ConstructionScript.unquote($0) ?? $0).trimmingCharacters(in: .whitespacesAndNewlines) } ?? ""
                let epsExpr = epsRaw.map { (ConstructionScript.unquote($0) ?? $0).trimmingCharacters(in: .whitespacesAndNewlines) } ?? "0.1"
                if showLimit {
                    if !limitExpr.isEmpty {
                        do { _ = try ExprParser.parse(limitExpr) } catch let e as ExprError { throw fail("limit 表达式 \(limitExpr) 有误：\(e.message)") }
                    }
                    if !epsExpr.isEmpty {
                        do { _ = try ExprParser.parse(epsExpr) } catch let e as ExprError { throw fail("eps 表达式 \(epsExpr) 有误：\(e.message)") }
                    }
                }
                return .sequence(SequenceSpec(
                    mode: mode,
                    expr: expr,
                    first: first,
                    startIndex: start,
                    count: count,
                    plotStyle: plotStyle,
                    showPartialSums: showSums,
                    showLimit: showLimit,
                    limitExpr: limitExpr,
                    epsExpr: epsExpr,
                    showNotes: try a.bool("notes", default: true)
                ))
            case "button":
                guard a.positionalCount >= 2 else {
                    throw fail("button(\"标题\", toggle|animate|move|series, 目标…) 至少需要标题和动作类型")
                }
                let titleRaw = a.pos(0) ?? ""
                let title = ConstructionScript.unquote(titleRaw) ?? titleRaw
                let kindName = try a.word(1)
                let altTitle = try a.string("alt", default: "")
                let x = try a.number("x", default: 0)
                let y = try a.number("y", default: 0)
                let action: ButtonAction
                switch kindName {
                case "toggle":
                    let targets = try (2..<a.positionalCount).map { try a.ref($0) }
                    action = .toggle(targets: targets)
                case "animate":
                    let targets = try (2..<a.positionalCount).map { try a.ref($0, kinds: [.point, .slider]) }
                    action = .animate(targets: targets)
                case "move":
                    guard a.positionalCount <= 4 else { throw fail("move 按钮最多两个点参数（自由点和目标点）") }
                    func optPoint(_ idx: Int) throws -> UUID? {
                        guard let raw = a.pos(idx) else { return nil }
                        if raw == "none" { return nil }
                        return try a.ref(idx, kinds: [.point])
                    }
                    let p = try optPoint(2)
                    let t = try optPoint(3)
                    let duration = max(0, try a.number("duration", default: 1.0))
                    let ret = try a.bool("return", default: true)
                    action = .move(point: p, target: t, duration: duration, returnToOrigin: ret)
                case "series":
                    let buttons = try (2..<a.positionalCount).map { try a.ref($0, kinds: [.button]) }
                    let sim = try a.bool("simultaneous", default: false)
                    action = .series(buttons: buttons, simultaneous: sim)
                default:
                    throw fail("按钮动作应为 toggle（显示/隐藏）、animate（动画）、move（移动）或 series（系列）")
                }
                return .button(ButtonSpec(x: x, y: y, title: title, altTitle: altTitle, action: action))
            default:
                throw fail("不认识的构造 \(ctor)。可用的构造见 script_reference")
            }
        }

        /// 动画属性：animDir=bounce|forward|backward animSpeed=1 animOnce animFrom= animTo= autoplay
        func animation(_ st: Statement, base: AnimationSpec?) throws -> AnimationSpec? {
            var a = base ?? AnimationSpec()
            var listed = base != nil
            for at in st.attrs {
                if ["anim", "animDir", "animSpeed", "animOnce", "animFrom", "animTo", "autoplay"].contains(at.key ?? at.text) { listed = true }
                switch (at.key, at.text) {
                case (nil, "anim"): break
                case (nil, "animOnce"): a.once = true
                case (nil, "autoplay"): a.autoplay = true
                case ("animDir"?, let v):
                    guard let d = AnimationSpec.Direction(rawValue: ConstructionScript.unquote(v) ?? v) else { throw fail("animDir 应为 bounce（往返）、forward（正向）或 backward（反向）") }
                    a.direction = d
                case ("animSpeed"?, let v): a.speed = max(0, try number(v, "animSpeed"))
                case ("anim"?, let v): if try !bool(v, "anim") { return nil }       // anim=false：不动
                case ("animOnce"?, let v): a.once = try bool(v, "animOnce")
                case ("animFrom"?, let v): a.from = try number(v, "animFrom")
                case ("animTo"?, let v): a.to = try number(v, "animTo")
                case ("autoplay"?, let v): a.autoplay = try bool(v, "autoplay")
                default: break
                }
            }
            return listed ? a : nil
        }

        /// base 不为空时（重新定义）：在原有样式上修改
        func polygonInfo(_ st: Statement, _ def: Definition, base: PolygonInfo?) throws -> PolygonInfo? {
            let attrs = st.attrs.filter { ["showLengths", "showAngles", "polygonData"].contains($0.key ?? "") }
            guard !attrs.isEmpty else { return base }
            guard case .polygon(let pts) = def else { throw fail("边长、内角标注只用于多边形") }
            var info = base ?? PolygonInfo()
            if let raw = attrs.first(where: { $0.key == "polygonData" })?.text {
                guard let bytes = Data(base64Encoded: ConstructionScript.unquote(raw) ?? raw),
                      let meta = try? JSONDecoder().decode(PolygonInfo.self, from: bytes),
                      PolygonInfo.Shape.choices(pts.count).contains(meta.shape), (0...2).contains(meta.corner),
                      meta.locks.allSatisfy({ pts.indices.contains($0.moved) && (-pts.count..<pts.count).contains($0.key) })
                else { throw fail("多边形编辑信息无效") }
                info = meta
            }
            for attr in attrs where attr.key != "polygonData" {
                let angles = attr.key == "showAngles"
                let on = try bool(attr.text, attr.key ?? "")
                if angles { info.showAngles = on } else { info.showLengths = on }
                if !on { info.show(false, angles: angles) }
            }
            return info
        }

        func attributes(_ st: Statement, _ def: Definition, baseName: String, base: GeoObject?) throws
            -> (String, Style, LabelSpec, Bool, Bool) {
            var axesStyle: Style?
            if case .axisLine(let a, _) = def { axesStyle = sketch[a]?.style }
            let style = base?.style ?? ConstructionScript.defaultStyle(for: def, axesStyle: axesStyle)
            let label = base?.label ?? ConstructionScript.defaultLabel(for: def)
            return try attributes(st, baseName: baseName, style: style, label: label,
                                  hidden: base?.hidden ?? false, locked: base?.locked ?? false)
        }

        func attributes(_ st: Statement, baseName: String, style: Style, label: LabelSpec,
                        hidden: Bool = false, locked: Bool = false) throws -> (String, Style, LabelSpec, Bool, Bool) {
            var name = baseName, style = style, label = label, hidden = hidden, locked = locked
            for at in st.attrs {
                let v = at.text
                guard let key = at.key else {
                    switch v {
                    case "hidden": hidden = true
                    case "locked": locked = true
                    case "autoLabel": label.auto = true
                    case "anim", "animOnce", "autoplay": break   // 动画属性，见 animation(_:base:)
                    default: throw fail("不认识的属性 \(v)（属性写成 key=value，或 hidden、locked）")
                    }
                    continue
                }
                switch key {
                case "name": name = try str(v, key)
                case "color": style.color = try parseColor(v)
                case "width": style.lineWidth = try number(v, key)
                case "dash":
                    guard let d = DashStyle(rawValue: ConstructionScript.unquote(v) ?? v) else { throw fail("dash 应为 solid、dashed 或 dotted") }
                    style.dash = d
                case "size": style.pointSize = try number(v, key)
                case "fill": style.fillOpacity = try number(v, key)
                case "showLengths", "showAngles", "polygonData": break
                case "marks": style.marks = Int(max(0, min(20, try number(v, key).rounded(.towardZero))))
                case "hollow": style.hollow = try bool(v, key)
                case "outline": style.pointOutline = try parseColor(v)
                case "dot": style.showDot = try bool(v, key)
                case "arrow": style.arrowSize = try number(v, key)
                case "pattern":
                    guard let p = FillPattern(rawValue: ConstructionScript.unquote(v) ?? v) else {
                        throw fail("pattern 应为 " + FillPattern.allCases.map(\.rawValue).joined(separator: "、"))
                    }
                    style.pattern = p
                case "right": style.rightAngle = try bool(v, key)
                case "label": label.text = try str(v, key)
                case "showLabel": label.visible = try bool(v, key)
                case "labelDx": label.offset.x = try number(v, key)
                case "labelDy": label.offset.y = try number(v, key)
                case "fontSize": label.fontSize = try number(v, key)
                case "labelColor": label.color = try parseColor(v)
                case "autoLabel": label.auto = try bool(v, key)
                case "hidden": hidden = try bool(v, key)
                case "locked": locked = try bool(v, key)
                case "anim", "animDir", "animSpeed", "animOnce", "animFrom", "animTo", "autoplay", "showWhen": break   // 见 animation(_:base:)、condition(_:base:)
                default:
                    throw fail("不认识的属性 \(key)。可用：name color width dash size fill pattern marks dot arrow right label showLabel showLengths showAngles labelDx labelDy fontSize labelColor autoLabel hidden showWhen locked")
                }
            }
            // 写了 label 却没说显示与否：默认显示
            if st.attrs.contains(where: { $0.key == "label" }), !st.attrs.contains(where: { $0.key == "showLabel" }) {
                label.visible = true
            }
            return (name, style, label, hidden, locked)
        }

        /// 按条件显示：showWhen="a > 1"，空字符串去掉条件
        func condition(_ st: Statement, base: ShowCondition?) throws -> ShowCondition? {
            guard let v = st.attrs.last(where: { $0.key == "showWhen" })?.text else { return base }
            let t = try str(v, "showWhen").trimmingCharacters(in: .whitespaces)
            if t.isEmpty { return nil }
            do { _ = try ShowCondition.parse(t) } catch { throw fail("showWhen 的条件有误：\((error as? ExprError)?.message ?? "写法不对")") }
            return ShowCondition(t, off: base?.off ?? false)
        }

        func str(_ v: String, _ key: String) throws -> String {
            if let s = ConstructionScript.unquote(v) { return s }
            throw fail("\(key) 的值要用双引号括起来")
        }

        func number(_ v: String, _ key: String) throws -> Double {
            if let d = Double(v) { return d }
            if let e = try? ExprParser.parse(v), let d = try? e.evaluate(EvalContext(variables: [:])), d.isFinite { return d }
            throw fail("\(key) 应是数字")
        }

        func bool(_ v: String, _ key: String) throws -> Bool {
            switch v {
            case "true", "yes": return true
            case "false", "no": return false
            default: throw fail("\(key) 应为 true 或 false")
            }
        }

        func parseColor(_ v: String) throws -> RGBA {
            let t = ConstructionScript.unquote(v) ?? v
            if let c = ConstructionScript.namedColors[t.lowercased()] { return c }
            if t.hasPrefix("#") {
                let hex = t.dropFirst()
                guard hex.count == 6 || hex.count == 8, let n = UInt64(hex, radix: 16) else { throw fail("颜色 \(t) 格式不对，应为 #rrggbb") }
                let c = hex.count == 8 ? n : (n << 8 | 0xff)
                return RGBA(Double((c >> 24) & 0xff) / 255, Double((c >> 16) & 0xff) / 255,
                            Double((c >> 8) & 0xff) / 255, Double(c & 0xff) / 255)
            }
            if t.hasPrefix("rgba("), t.hasSuffix(")") {
                let parts = t.dropFirst(5).dropLast().split(separator: ",").map { Double($0.trimmingCharacters(in: .whitespaces)) }
                if parts.count == 4, let r = parts[0], let g = parts[1], let b = parts[2], let a = parts[3] { return RGBA(r, g, b, a) }
            }
            throw fail("颜色 \(t) 无法识别：用 #rrggbb、rgba(r,g,b,a)（0~1）或 red、blue、green、orange、purple、gray、black")
        }
    }

    /// 一行的参数
    struct Args {
        let raw: [RawArg]
        let line: Int
        let names: [String: UUID]
        let sketch: Sketch
        var usedKeys = Set<String>()
        var maxPositional = -1

        init(raw: [RawArg], line: Int, names: [String: UUID], sketch: Sketch) {
            self.raw = raw; self.line = line; self.names = names; self.sketch = sketch
        }

        var positional: [String] { raw.filter { $0.key == nil }.map(\.text) }
        var positionalCount: Int { positional.count }

        func fail(_ m: String) -> ScriptError { ScriptError(line: line, message: m) }

        mutating func pos(_ i: Int) -> String? {
            maxPositional = max(maxPositional, i)
            let p = positional
            return i < p.count ? p[i] : nil
        }

        mutating func kw(_ k: String) -> String? {
            usedKeys.insert(k)
            return raw.first { $0.key == k }?.text
        }

        mutating func ref(_ i: Int, kinds: Set<ObjectKind>? = nil) throws -> UUID {
            guard let t = pos(i) else { throw fail("缺少第 \(i + 1) 个参数（对象名字）") }
            return try refText(t, kinds: kinds)
        }

        func refText(_ t: String, kinds: Set<ObjectKind>? = nil) throws -> UUID {
            let trimmed = t.trimmingCharacters(in: .whitespaces)
            let name = trimmed.hasPrefix("`") && trimmed.hasSuffix("`") && trimmed.count >= 2
                ? String(trimmed.dropFirst().dropLast()) : trimmed
            guard let id = names[name] else {
                throw fail("找不到对象 \(name)（对象要先定义、后使用；立体顶点、x轴/y轴 写在立体 / 坐标轴之后才能引用）")
            }
            if let kinds, let k = sketch[id]?.kind, !kinds.contains(k) {
                throw fail("\(name) 是\(k.chineseName)，这里需要\(kinds.map(\.chineseName).sorted().joined(separator: "或"))")
            }
            return id
        }

        /// 解析 [A, B, C] 或单点 A 为点 UUID 列表（支持反引号名字）
        func pointList(_ raw: String) throws -> [UUID] {
            var body = raw.trimmingCharacters(in: .whitespaces)
            if body.hasPrefix("[") || body.hasSuffix("]") {
                guard body.hasPrefix("[") && body.hasSuffix("]") else {
                    throw fail("点列表方括号不配对：\(raw)")
                }
                body = String(body.dropFirst().dropLast()).trimmingCharacters(in: .whitespaces)
            }
            guard !body.isEmpty else { return [] }
            var items: [String] = []
            var cur = ""
            var inTick = false
            for ch in body {
                if inTick {
                    if ch == "`" { inTick = false }
                    cur.append(ch)
                } else if ch == "`" {
                    inTick = true
                    cur.append(ch)
                } else if ch == "," {
                    items.append(cur)
                    cur = ""
                } else {
                    cur.append(ch)
                }
            }
            items.append(cur)
            return try items.map { item in
                let trimmed = item.trimmingCharacters(in: .whitespaces)
                guard !trimmed.isEmpty else { throw fail("点列表里多了逗号：\(raw)") }
                return try refText(trimmed, kinds: [.point])
            }
        }

        func numberValue(_ t: String) throws -> Double {
            if let d = Double(t) { return d }
            guard let e = try? ExprParser.parse(t), let d = try? e.evaluate(EvalContext(variables: [:])), d.isFinite else {
                throw fail("\(t) 不是数字（这里不能用滑块变量；需要随滑块变化的量请用带引号的表达式参数）")
            }
            return d
        }

        /// 第 i 个参数带引号
        mutating func quoted(_ i: Int) -> Bool { pos(i).flatMap(ConstructionScript.unquote) != nil }

        mutating func number(_ i: Int, default d: Double? = nil) throws -> Double {
            guard let t = pos(i) else {
                if let d { return d }
                throw fail("缺少第 \(i + 1) 个参数（数字）")
            }
            return try numberValue(t)
        }

        mutating func number(_ k: String, default d: Double) throws -> Double {
            guard let t = kw(k) else { return d }
            return try numberValue(t)
        }

        /// 刻度间距：数值和写的式子（可以带引号，写 LaTeX）
        mutating func step(_ k: String) throws -> (Double, String)? {
            guard let raw = kw(k) else { return nil }
            let t = ConstructionScript.unquote(raw) ?? raw, v = try numberValue(t)
            return (v, AxisStep.source(t))
        }

        mutating func optionalNumber(_ k: String) throws -> Double? {
            guard let t = kw(k) else { return nil }
            return try numberValue(t)
        }

        mutating func int(_ i: Int, default d: Int? = nil) throws -> Int {
            let v = try number(i, default: d.map(Double.init))
            guard v == v.rounded(), abs(v) < 1e9 else { throw fail("第 \(i + 1) 个参数应是整数") }
            return Int(v)
        }

        mutating func int(_ k: String, default d: Int) throws -> Int {
            let v = try number(k, default: Double(d))
            guard v == v.rounded(), abs(v) < 1e9 else { throw fail("\(k) 应是整数") }
            return Int(v)
        }

        mutating func bool(_ k: String, default d: Bool) throws -> Bool {
            guard let t = kw(k) else { return d }
            switch t {
            case "true", "yes": return true
            case "false", "no": return false
            default: throw fail("\(k) 应为 true 或 false")
            }
        }

        mutating func string(_ k: String, default d: String) throws -> String {
            guard let t = kw(k) else { return d }
            return ConstructionScript.unquote(t) ?? t
        }

        /// 表达式参数：带引号的字符串，或者直接写数字 / 简单表达式
        mutating func expression(_ i: Int, default d: String? = nil, leftSide: String? = nil) throws -> String {
            guard let t = pos(i) else {
                if let d { return d }
                throw fail("缺少第 \(i + 1) 个参数（表达式，例如 \"x^2\"）")
            }
            var s = ConstructionScript.unquote(t) ?? t
            if let leftSide { s = CurveAssistant.droppingLeftSide(s, leftSide) }   // "y = 2x" 里的 y = 可以不写，写了也行
            do { _ = try ExprParser.parse(s) } catch let e as ExprError { throw fail("表达式 \(s) 有误：\(e.message)") }
            return s
        }

        /// 不带引号的单词（类型名）
        mutating func word(_ i: Int) throws -> String {
            guard let t = pos(i) else { throw fail("缺少第 \(i + 1) 个参数") }
            return ConstructionScript.unquote(t) ?? t
        }

        func finish(_ ctor: String) throws {
            let extraKeys = raw.compactMap(\.key).filter { !usedKeys.contains($0) }
            if let k = extraKeys.first { throw fail("\(ctor) 没有参数 \(k)") }
            if ctor != "polygon", positionalCount > maxPositional + 1 {
                throw fail("\(ctor) 的参数太多了（最多 \(maxPositional + 1) 个位置参数）")
            }
        }
    }

    // MARK: - 检查

    /// 作不出来的对象（例如三点共线时的外接圆、圆内一点的切线）
    /// 为什么作不出来：说清楚才知道怎么改，不然会照原样再试
    private static func noPlace(_ o: GeoObject, _ s: Sketch, _ geo: [UUID: Geometry]) -> String? {
        if let p = o.parents.first(where: { if case .undefined? = geo[$0] { return true }; return false }), let n = s[p]?.name { return "因为 \(n) 作不出来" }
        switch o.definition {
        case .intersection(let a, let b, _):
            guard let g = geo[a], let h = geo[b], let m = s[a], let n = s[b] else { return nil }
            func called(_ o: GeoObject) -> String { o.hidden ? s.describe(o) : o.name }
            let outside = [(m, g), (n, h)].filter { if case .line(let l) = $0.1 { return l.kind != .line }; return false }.map { called($0.0) }
            let longer = outside.isEmpty ? nil : "交点在 \(outside.joined(separator: "、")) 的延长线上，要用延长线就换成直线 line(…) [hidden]"
            switch (g, h) {
            case (.line(let l), .line(let k)):
                return abs(l.direction.cross(k.direction)) < 1e-9 * l.direction.length * k.direction.length ? "两条线平行，没有交点" : longer
            case (.line(let l), .circle(let c, let r)), (.circle(let c, let r), .line(let l)):
                guard l.direction.length > geoEpsilon else { return nil }
                return abs(l.direction.cross(c - l.p)) / l.direction.length > r ? "线离圆心比半径远，碰不到圆" : longer.map { $0 + "；或者换第 0、1 个交点" }
            case (.circle(let c, let r), .circle(let d, let q)):
                let e = c.distance(to: d)
                return e > r + q ? "两个圆离得太远，没有交点" : e < abs(r - q) ? "一个圆在另一个圆里面，没有交点" : nil
            default: return nil
            }
        case .tangent(let c, let p, _):
            if case .circle(let o, let r)? = geo[c], case .point(let q)? = geo[p], q.distance(to: o) < r { return "点在圆里面，没有切线" }
            return nil
        default: return nil
        }
    }

    public static func problems(_ objects: [GeoObject]) -> [String] {
        let sketch = Sketch(objects: objects)
        let geo = Solver.solve(sketch).geometry
        let ctx = EvalContext.of(sketch, geometry: geo)
        return objects.compactMap { o in
            guard case .undefined? = geo[o.id] else { return nil }
            var why = sketch.nameCycle(o.id, o.definition).map { "式子用到 \($0)，而 \($0) 又依赖 \(o.name)" }
            if why == nil { why = ctx.referenceProblem(in: o.definition.expressions) }
            if why == nil { why = noPlace(o, sketch, geo) }
            return "\(o.name)（\(sketch.describe(o))\(why.map { "，" + $0 } ?? "")）"
        }
    }
}

extension ObjectKind {
    var chineseName: String {
        switch self {
        case .point: return "点"
        case .line: return "直线 / 线段 / 射线"
        case .circle: return "圆"
        case .polygon: return "多边形"
        case .axes: return "坐标轴"
        case .grid: return "网格"
        case .image: return "图片"
        case .ink: return "笔迹"
        case .button: return "操作按钮"
        case .text: return "文本"
        case .function: return "函数图像 / 参数曲线"
        case .angle: return "角标记"
        case .solid: return "立体图形"
        case .conic: return "圆锥曲线"
        case .arc: return "圆弧"
        case .slider: return "滑块"
        case .locus: return "轨迹"
        case .iteration: return "迭代"
        case .sequence: return "数列"
        }
    }
}
