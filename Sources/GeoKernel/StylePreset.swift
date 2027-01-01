import Foundation

// 整块画板的样式：一套样式管所有种类的对象（点、线、多边形、角标记、坐标轴……）各长什么样，点一下整块换掉。
// 换的时候逐项比：和原来那套一致的跟着换；单独改过的（比如把一条线改成红的）留着。

/// 样式里分别设置的几类对象
public enum StyleClass: String, Codable, CaseIterable, Sendable {
    case point, made, line, circle, polygon, curve, conic, locus, angle, area, solid, section, axes, grid

    public var title: String {
        switch self {
        case .point: return "自由点"
        case .made: return "作出来的点"
        case .line: return "线段、直线"
        case .circle: return "圆、圆弧"
        case .polygon: return "多边形"
        case .curve: return "函数图像"
        case .conic: return "圆锥曲线"
        case .locus: return "轨迹"
        case .angle: return "角标记"
        case .area: return "填充、区域"
        case .solid: return "立体图形"
        case .section: return "截面"
        case .axes: return "坐标轴"
        case .grid: return "网格"
        }
    }

    public enum Field: String, CaseIterable, Sendable {
        case color, width, dash, size, dot, hollow, fill, pattern, arrow, font, gridLines, ticks, numbers, axisArrows, textScale
        public var title: String {
            switch self {
            case .color: return "颜色"
            case .width: return "线宽"
            case .dash: return "线型"
            case .size: return "大小"
            case .dot: return "画圆点"
            case .hollow: return "空心"
            case .fill: return "填充深浅"
            case .pattern: return "填充样式"
            case .arrow: return "箭头大小"
            case .font: return "度数的字号"
            case .gridLines: return "网格线"
            case .ticks: return "刻度"
            case .numbers: return "刻度的数"
            case .axisArrows: return "箭头"
            case .textScale: return "字的大小"
            }
        }
    }

    /// 这一类能设哪些
    public var fields: [Field] {
        switch self {
        case .point, .made: return [.dot, .color, .size, .hollow]
        case .line: return [.color, .width, .dash, .arrow]
        case .circle, .polygon: return [.color, .width, .dash, .fill, .pattern]
        case .curve, .conic, .locus: return [.color, .width, .dash]
        case .angle: return [.color, .width, .fill, .font]
        case .area: return [.color, .fill, .pattern]
        case .solid: return [.color, .width]
        case .section: return [.color, .width, .fill, .pattern]
        case .axes: return [.color, .width, .textScale, .gridLines, .ticks, .numbers, .axisArrows]
        case .grid: return [.color, .width]
        }
    }

    /// 没设的项显示成哪种对象的默认值
    var sample: Definition {
        let p = UUID()
        switch self {
        case .point: return .freePoint(x: 0, y: 0)
        case .made: return .midpoint(a: p, b: p)
        case .line: return .lineThrough(a: p, b: p, kind: .segment)
        case .circle: return .circle(center: p, through: p)
        case .polygon: return .polygon(points: [p])
        case .curve: return .parametric(x: "t", y: "t", tMin: 0, tMax: 1)
        case .conic: return .ellipse(f1: p, f2: p, through: p)
        case .locus: return .locus(tracer: p, driver: p, samples: 1)
        case .angle: return .angleMark(a: p, vertex: p, c: p, radius: 1)
        case .area: return .fillArea(op: .intersection, shapes: [p])
        case .solid: return .solid(SolidSpec(kind: .cuboid))
        case .section: return .section(a: p, b: p, c: p)
        case .axes: return .axes(AxesSpec())
        case .grid: return .grid(GridSpec(origin: .zero))
        }
    }

    /// 对象归哪一类；nil 是不归样式管的（图片、手写、文本、滑块、按钮）。edge：是某个多边形的边
    init?(_ o: GeoObject, edge: Bool) {
        switch o.definition {
        case .freePoint, .pointOnLine, .pointOnCircle, .pointOnCurve, .solidEdgePoint, .solidSurfacePoint: self = .point
        case .section: self = .section
        case .region, .fillArea, .fillRegion: self = .area
        case .axisLine: return nil
        case .grid(let g): self = g.hasAxes ? .axes : .grid
        default:
            switch o.kind {
            case .point: self = .made
            case .line: self = edge ? .polygon : .line
            case .iteration: self = .line
            case .circle, .arc: self = .circle
            case .polygon: self = .polygon
            case .function, .sequence: self = .curve
            case .conic: self = .conic
            case .locus: self = .locus
            case .angle: self = .angle
            case .solid: self = .solid
            case .axes: self = .axes
            case .grid: self = .grid
            case .text, .slider, .image, .ink, .button: return nil
            }
        }
    }
}

/// 一类对象的样子。nil 是没设：照软件的默认（点会按种类分颜色）
public struct Look: Codable, Equatable, Sendable {
    public var color: RGBA?, outline: RGBA?
    public var width: Double?, size: Double?, fill: Double?, arrow: Double?, font: Double?, textScale: Double?
    public var dash: DashStyle?, pattern: FillPattern?
    public var dot: Bool?, hollow: Bool?, gridLines: Bool?, ticks: Bool?, numbers: Bool?, axisArrows: Bool?
    public init() {}
    public init(_ color: RGBA?, width: Double? = nil, size: Double? = nil, dot: Bool? = nil, fill: Double? = nil, pattern: FillPattern? = nil) {
        self.color = color; self.width = width; self.size = size; self.dot = dot; self.fill = fill; self.pattern = pattern
    }

    /// 自己没设的用 base 的
    func over(_ base: Look?) -> Look {
        guard let b = base else { return self }
        var l = self
        if color == nil { l.color = b.color; l.outline = outline ?? b.outline }
        l.width = width ?? b.width; l.size = size ?? b.size; l.fill = fill ?? b.fill; l.arrow = arrow ?? b.arrow
        l.font = font ?? b.font; l.textScale = textScale ?? b.textScale; l.dash = dash ?? b.dash; l.pattern = pattern ?? b.pattern
        l.dot = dot ?? b.dot; l.hollow = hollow ?? b.hollow; l.gridLines = gridLines ?? b.gridLines
        l.ticks = ticks ?? b.ticks; l.numbers = numbers ?? b.numbers; l.axisArrows = axisArrows ?? b.axisArrows
        return l
    }

    mutating func clamp() {
        func c(_ v: Double?, _ r: ClosedRange<Double>) -> Double? { v.flatMap { $0.isFinite ? min(r.upperBound, max(r.lowerBound, $0)) : nil } }
        width = c(width, 0...20); size = c(size, 0.5...30); fill = c(fill, 0...1); arrow = c(arrow, 0.2...6)
        font = c(font, 4...120); textScale = c(textScale, 0.5...4)
    }
}

/// 一套样式
public struct StylePreset: Codable, Equatable, Identifiable, Sendable {
    public var id: String
    public var name: String
    public var looks: [String: Look] = [:]
    /// 标签的字号；nil 照设置里的
    public var labelSize: Double?

    public init(id: String, name: String, labelSize: Double? = nil, looks: [StyleClass: Look] = [:]) {
        self.id = id; self.name = name; self.labelSize = labelSize
        self.looks = Dictionary(uniqueKeysWithValues: looks.map { ($0.rawValue, $1) })
    }
    public subscript(c: StyleClass) -> Look {
        get { looks[c.rawValue] ?? Look() }
        set { looks[c.rawValue] = newValue == Look() ? nil : newValue }
    }
    /// 什么都没设：就是软件的默认样子
    public var isPlain: Bool { looks.isEmpty && labelSize == nil }

    public func over(_ base: StylePreset) -> StylePreset {
        var p = self
        for c in StyleClass.allCases { p[c] = self[c].over(base.looks[c.rawValue]) }
        p.labelSize = labelSize ?? base.labelSize
        return p
    }

    public mutating func normalize() {
        looks = looks.filter { StyleClass(rawValue: $0.key) != nil }
        for c in StyleClass.allCases { self[c].clamp() }
        labelSize = labelSize.flatMap { $0.isFinite ? min(120, max(4, $0)) : nil }
        name = String(name.trimmingCharacters(in: .whitespacesAndNewlines).prefix(24))
        if name.isEmpty { name = "我的样式" }
    }

    /// 某一类现在实际的样子（没设的填上默认），界面里显示用
    public func shown(_ c: StyleClass) -> Look {
        let d = dress(c, c.sample, edge: false), s = d.style
        var l = Look(s.color, width: s.lineWidth, size: s.pointSize, dot: s.showDot, fill: s.fillOpacity, pattern: s.pattern)
        l.dash = s.dash; l.arrow = s.arrowSize; l.hollow = s.hollow; l.outline = s.pointOutline
        l.font = d.font; l.textScale = d.axes.textScale; l.gridLines = d.axes.showGrid; l.ticks = d.axes.showTicks
        l.numbers = d.axes.showNumbers; l.axisArrows = d.axes.showArrows
        return l
    }

    // MARK: 自带的

    public static let plainID = "color"
    /// 默认：点线按种类分颜色
    public static let color = StylePreset(id: plainID, name: "彩色")
    /// 放进试卷：只有黑线和字母，不画圆点，不填充，区域画斜线
    public static let print = StylePreset(id: "print", name: "试卷", looks: ink(line: 1.6, curve: 2, dots: false, fill: 0, shade: .hatch))
    /// 讲义：黑白灰，小圆点，浅灰填充
    public static let handout = StylePreset(id: "handout", name: "讲义", looks: ink(line: 1.8, curve: 2.2, dots: true, fill: 0.1, shade: .solid))
    /// 投影上课：都放大
    public static let projector: StylePreset = {
        var looks: [StyleClass: Look] = [:]
        for c in [StyleClass.line, .circle, .solid, .section] { looks[c] = Look(nil, width: 3.2) }
        for c in [StyleClass.curve, .conic, .locus] { looks[c] = Look(nil, width: 4.2) }
        looks[.point] = Look(nil, size: 7)
        looks[.made] = Look(nil, size: 6)
        looks[.polygon] = Look(nil, width: 3.2, fill: 0.2)
        looks[.angle] = Look(nil, width: 2.6)
        looks[.angle]!.font = 24
        looks[.axes] = Look(nil, width: 2.2)
        looks[.axes]!.textScale = 1.7
        looks[.grid] = Look(nil, width: 1.4)
        return StylePreset(id: "projector", name: "投影", labelSize: 28, looks: looks)
    }()
    public static let builtins = [color, print, handout, projector]
    public var builtin: Bool { Self.builtins.contains { $0.id == id } }
    public var note: String? {
        switch id {
        case "color": return "点线按种类分颜色"
        case "print": return "黑线和字母，不画点，不填充"
        case "handout": return "黑白灰，小圆点，浅灰填充"
        case "projector": return "线、点、字都放大"
        default: return nil
        }
    }

    private static func ink(line w: Double, curve: Double, dots: Bool, fill: Double, shade: FillPattern) -> [StyleClass: Look] {
        let k = RGBA(0, 0, 0)
        var out: [StyleClass: Look] = [
            .point: Look(k, size: 3, dot: dots), .made: Look(k, size: 3, dot: dots),
            .line: Look(k, width: w), .circle: Look(k, width: w, fill: 0), .polygon: Look(k, width: w, fill: fill),
            .curve: Look(k, width: curve), .conic: Look(k, width: curve), .locus: Look(k, width: curve),
            .angle: Look(k, width: 1.4, fill: 0), .area: Look(k, fill: shade == .solid ? 0.2 : 0.25, pattern: shade),
            .solid: Look(k, width: w), .section: Look(k, width: w, fill: shade == .solid ? 0.15 : 0.25, pattern: shade),
            .axes: Look(k, width: 1.4),
        ]
        for c in [StyleClass.point, .made] { out[c]!.hollow = false }
        return out
    }
}

/// 画板现在用的样式，存进文件。origin 是各对象换样式以前的样子，换回“彩色”时照它还原
public struct BoardStyle: Codable, Equatable, Sendable {
    public var preset: StylePreset
    var origin: [String: Dress] = [:]
    public init(_ p: StylePreset) { preset = p }
}

/// 一个对象归样式管的部分
struct Dress: Codable, Equatable, Sendable {
    var style: Style
    var font: Double
    var axes = AxesSpec()

    init(style: Style, font: Double) { self.style = style; self.font = font }
    init(_ o: GeoObject) {
        style = o.style; font = o.label.fontSize
        if case .axes(let a) = o.definition { axes = a }
    }
    func put(on o: inout GeoObject) {
        o.style = style; o.label.fontSize = font
        if case .axes = o.definition { o.definition = .axes(axes) }
    }
}

extension StylePreset {
    /// 用这套样式新画的 def 长什么样
    func dress(_ c: StyleClass, _ def: Definition, edge: Bool) -> Dress {
        var s = Dress.bare(def, c, edge: edge).style, l = self[c]
        l.clamp()
        if let v = l.color { s.color = v; s.pointOutline = v }
        if let v = l.outline { s.pointOutline = v }
        if let v = l.width { s.lineWidth = v }
        if let v = l.dash { s.dash = v }
        if let v = l.size { s.pointSize = v }
        if let v = l.dot { s.showDot = v }
        if let v = l.hollow { s.hollow = v }
        if let v = l.arrow { s.arrowSize = v }
        if !edge {
            if let v = l.fill { s.fillOpacity = v }
            if let v = l.pattern { s.pattern = v }
        }
        var d = Dress(style: s, font: c == .angle ? l.font ?? LabelSpec.angleSize : labelSize ?? LabelSpec.standardSize)
        if case .axes(let a) = def { d.axes = a }
        let plain = AxesSpec()
        d.axes.textScale = l.textScale ?? plain.textScale
        d.axes.showGrid = l.gridLines ?? plain.showGrid; d.axes.showTicks = l.ticks ?? plain.showTicks
        d.axes.showNumbers = l.numbers ?? plain.showNumbers; d.axes.showArrows = l.axisArrows ?? plain.showArrows
        return d
    }
}

extension StylePreset {
    /// 从一张画好的图归纳出一套样式：每一类取最多的那种样子。图里没有的种类照 from 里的
    public static func collect(_ s: Sketch, base: StylePreset, from: StylePreset) -> StylePreset {
        var out = from, seen: [StyleClass: [Dress]] = [:]
        for o in s.objects where !o.hidden { if let c = StyleClass(o, edge: false) { seen[c, default: []].append(Dress(o)) } }
        for (c, list) in seen {
            func most<T: Hashable>(_ f: (Dress) -> T) -> T {
                Dictionary(grouping: list, by: f).max { ($0.value.count, $1.value[0].style.lineWidth) < ($1.value.count, $0.value[0].style.lineWidth) }!.key
            }
            let was = from.over(base).shown(c)
            var l = from[c]
            func put<T: Equatable>(_ k: WritableKeyPath<Look, T?>, _ v: T) { if was[keyPath: k] != v { l[keyPath: k] = v } }
            for f in c.fields {
                switch f {
                case .color: let v = most { "\($0.style.color)" }; put(\.color, list.first { "\($0.style.color)" == v }!.style.color)
                case .width: let v = most(\.style.lineWidth); if v > 0 { put(\.width, v) }
                case .dash: put(\.dash, most(\.style.dash))
                case .size: put(\.size, most(\.style.pointSize))
                case .dot: put(\.dot, most(\.style.showDot))
                case .hollow: put(\.hollow, most(\.style.hollow))
                case .fill: put(\.fill, most(\.style.fillOpacity))
                case .pattern: put(\.pattern, most(\.style.pattern))
                case .arrow: put(\.arrow, most(\.style.arrowSize))
                case .font: put(\.font, most(\.font))
                case .gridLines: put(\.gridLines, most(\.axes.showGrid))
                case .ticks: put(\.ticks, most(\.axes.showTicks))
                case .numbers: put(\.numbers, most(\.axes.showNumbers))
                case .axisArrows: put(\.axisArrows, most(\.axes.showArrows))
                case .textScale: put(\.textScale, most(\.axes.textScale))
                }
            }
            out[c] = l
        }
        let sizes = s.objects.filter { $0.label.visible && ![.text, .angle, .axes, .grid].contains($0.kind) }.map(\.label.fontSize)
        if let v = Dictionary(grouping: sizes, by: { $0 }).max(by: { $0.value.count < $1.value.count })?.key, v != (from.labelSize ?? base.labelSize ?? LabelSpec.standardSize) { out.labelSize = v }
        out.normalize()
        return out
    }
}

extension Sketch {
    /// 整块画板换一套样式。base 是设置里“新建的都用这个样子”那些；force：单独改过的也一起换
    public mutating func apply(_ p: StylePreset, base: StylePreset = .color, force: Bool = false) {
        let old = look
        var next = BoardStyle(p)
        next.origin = old?.origin ?? [:]
        restyle(nil, from: old?.preset, to: p, base: base, origin: &next.origin, force: force)
        // 换回默认：不用再记
        look = p.isPlain ? nil : next
    }

    /// 画板上选了样式：刚画出来的对象也按它来
    public mutating func dress(_ ids: Set<UUID>, base: StylePreset = .color) {
        guard var b = look, !ids.isEmpty else { return }
        restyle(ids, from: nil, to: b.preset, base: base, origin: &b.origin, force: false)
        look = b
    }

    private mutating func restyle(_ ids: Set<UUID>?, from: StylePreset?, to: StylePreset, base: StylePreset, origin: inout [String: Dress], force: Bool) {
        var pairs = Set<Set<UUID>>()
        for o in objects { if case .polygon(let v) = o.definition { for i in v.indices { pairs.insert([v[i], v[(i + 1) % v.count]]) } } }
        let old = (from ?? .color).over(base), new = to.over(base)
        let legacyLabel = 16.0
        for i in objects.indices where ids?.contains(objects[i].id) != false {
            let o = objects[i], key = o.id.uuidString, was = origin[key], now = Dress(o)
            var edge = false
            if case .lineThrough(let a, let b, .segment) = o.definition, pairs.contains([a, b]) {
                // 单独画在多边形边上的线段还算线段：看它原来是不是多边形的颜色
                edge = (was ?? now).style.color == base.dress(.polygon, o.definition, edge: true).style.color
            }
            guard let c = StyleClass(o, edge: edge) else { continue }
            let a = old.dress(c, o.definition, edge: edge), b = new.dress(c, o.definition, edge: edge)
            let plain = base.dress(c, o.definition, edge: edge), bare = Dress.bare(o.definition, c, edge: edge)
            var d = now
            /// 一项：没单独改过的换成新样式的
            func swap<T: Equatable>(_ k: WritableKeyPath<Dress, T>, _ f: StyleClass.Field?, legacy: [T] = []) {
                let v = now[keyPath: k]
                if force, f.map(c.fields.contains) ?? false { d[keyPath: k] = b[keyPath: k]; return }
                let mine = was.map { $0[keyPath: k] }
                // 换样式以前就单独改过的：一直留着
                if from != nil, let mine, mine == v, mine != plain[keyPath: k], mine != bare[keyPath: k], !legacy.contains(mine) { return }
                let untouched = v == a[keyPath: k] || from == nil && (v == bare[keyPath: k] || legacy.contains(v))
                guard untouched else { return }
                d[keyPath: k] = to.isPlain ? mine ?? b[keyPath: k] : b[keyPath: k]
            }
            let ownEdges = c == .polygon && o.style.lineWidth <= 0
            swap(\.style.color, .color)
            swap(\.style.pointOutline, .color)
            if !ownEdges, c != .area { swap(\.style.lineWidth, .width, legacy: c.legacyWidths) }
            swap(\.style.dash, .dash)
            swap(\.style.pointSize, .size, legacy: [4, 3.5, 2.5])
            swap(\.style.showDot, .dot)
            swap(\.style.hollow, .hollow)
            swap(\.style.arrowSize, .arrow)
            if !edge {
                swap(\.style.fillOpacity, .fill)
                swap(\.style.pattern, .pattern)
            }
            if c == .angle { swap(\.font, .font, legacy: [14, 13]) }
            else if ![.axes, .grid].contains(c), !(force && o.kind == .text) {
                if force { d.font = b.font } else { swap(\.font, nil, legacy: [legacyLabel]) }
            }
            if case .axes = o.definition {
                swap(\.axes.textScale, .textScale, legacy: [1])
                swap(\.axes.showGrid, .gridLines); swap(\.axes.showTicks, .ticks)
                swap(\.axes.showNumbers, .numbers); swap(\.axes.showArrows, .axisArrows)
            }
            if !to.isPlain, was == nil { origin[key] = now }
            guard d != now else { continue }
            d.put(on: &objects[i])
        }
        if ids == nil { let have = Set(objects.map(\.id.uuidString)); origin = origin.filter { have.contains($0.key) } }
    }
}

extension StyleClass {
    /// 0.5.4 以前的默认线宽
    var legacyWidths: [Double] {
        switch self {
        case .line, .circle, .polygon, .solid, .section: return [1.5]
        case .curve, .conic, .locus: return [2, 1.5]
        case .angle: return [1.2]
        case .axes: return [1, 1.4]
        case .point, .made, .area, .grid: return []
        }
    }
}

extension Dress {
    /// 软件自己的默认，不管设置
    static func bare(_ def: Definition, _ c: StyleClass, edge: Bool) -> Dress {
        var s = Style.default(for: def)
        if edge { s.color = Style.default(for: .polygon(points: [])).color }
        return Dress(style: s, font: c == .angle ? LabelSpec.angleSize : LabelSpec.standardSize)
    }
}
