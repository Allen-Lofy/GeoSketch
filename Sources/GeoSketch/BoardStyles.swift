import AppKit
import GeoKernel

// 整块画板的样式（内核里是 StylePreset）：设置里存着哪些、画板上怎么换。Mac、网页、iPad 共用

extension AppSettings {
    /// 能选的样式：自带的四套（改过的用改过的），后面是自己建的
    var styles: [StylePreset] {
        StylePreset.builtins.map { b in stylePresets.first { $0.id == b.id } ?? b } + stylePresets.filter { !$0.builtin }
    }
    func style(_ id: String) -> StylePreset? { styles.first { $0.id == id } }
    func isStyleModified(_ id: String) -> Bool { StylePreset.builtins.contains { $0.id == id } && stylePresets.contains { $0.id == id } }

    mutating func saveStyle(_ p: StylePreset) {
        var p = p
        p.normalize()
        if let i = stylePresets.firstIndex(where: { $0.id == p.id }) { stylePresets[i] = p } else { stylePresets.append(p) }
        stylePresets.removeAll { StylePreset.builtins.contains($0) }      // 改回原样就不用存
    }
    /// 以 p 为底新建一套，返回编号
    mutating func newStyle(from p: StylePreset, name: String? = nil) -> String {
        var n = p
        n.id = "my." + UUID().uuidString.prefix(8)
        let base = name ?? p.name + " 副本", used = Set(styles.map(\.name))
        n.name = used.contains(base) ? (2...).lazy.map { "\(base) \($0)" }.first { !used.contains($0) }! : base
        saveStyle(n)
        return n.id
    }
    /// 自己建的删掉；自带的还原
    mutating func removeStyle(_ id: String) {
        stylePresets.removeAll { $0.id == id }
        if style(newLook) == nil { newLook = StylePreset.plainID }
    }
    mutating func normalizeStyles() {
        var seen = Set<String>()
        stylePresets = stylePresets.filter { !$0.id.isEmpty && seen.insert($0.id).inserted }.map { var p = $0; p.normalize(); return p }
        if style(newLook) == nil { newLook = StylePreset.plainID }
    }

    /// 样式里没设的项用这些：设置里和“以后新建的都用这个样子”记下的
    var baseStyle: StylePreset {
        var p = StylePreset(id: "", name: "", labelSize: labelSize)
        if let s = creationStyles.point {
            var l = Look(s.color, size: s.pointSize, dot: s.showDot)
            l.outline = s.pointOutline; l.hollow = s.hollow
            p[.point] = l; p[.made] = l
        }
        if !pointDots { p[.point].dot = false; p[.made].dot = false }
        if let s = creationStyles.line {
            var l = Look(s.color, width: s.lineWidth)
            l.dash = s.dash; l.arrow = s.arrowSize
            p[.line] = l
        }
        var l = Look(polygonColor, width: polygonWidth, fill: polygonFill, pattern: polygonPattern)
        l.dash = polygonDash
        p[.polygon] = l
        return p
    }

    /// 新画板一开始的样式；默认的不用记
    var freshLook: BoardStyle? { style(newLook).flatMap { $0.isPlain ? nil : BoardStyle($0) } }
}

@MainActor
extension EditorModel {
    /// 这块画板现在用的（在画板上微调过的，和设置里存的可能不同）
    var boardStyle: StylePreset { sketch.look?.preset ?? .color }

    /// 换一套。force：单独改过的也一起换
    func applyStyle(_ id: String, force: Bool = false) {
        guard let p = prefs.style(id) else { return }
        performKeepingLabels(force ? "全部换成“\(p.name)”" : "换成“\(p.name)”样式") { $0.apply(p, base: prefs.baseStyle, force: force) }
        status.message = force ? "全部换成“\(p.name)”样式了" : "换成“\(p.name)”样式了，单独改过的没有动"
    }

    /// 在这块画板上调了一类对象：画板自己的样式跟着改；没选样式的画板返回 false，由调用的地方改设置
    @discardableResult
    func tweakBoardStyle(_ body: (inout StylePreset) -> Void) -> Bool {
        guard var b = sketch.look else { return false }
        body(&b.preset)
        document.sketch.look = b
        return true
    }

    /// 把这块画板现在的样子存成一套新样式，返回编号
    func saveBoardStyle() -> String {
        let id = settings.value.newStyle(from: StylePreset.collect(sketch, base: prefs.baseStyle, from: boardStyle), name: "我的样式")
        tweakBoardStyle { $0.id = id; $0.name = settings.value.style(id)?.name ?? $0.name }
        status.message = "已存成“\(settings.value.style(id)?.name ?? "")”，在 设置 → 样式 里改名、调整"
        return id
    }
}

/// 设置里“一起调”
extension StylePreset {
    mutating func scaleWidths(_ k: Double, base: StylePreset) {
        let now = over(base)
        for c in StyleClass.allCases where c.fields.contains(.width) {
            if let w = now.shown(c).width, w > 0 { self[c].width = min(20, max(0.4, (w * k * 10).rounded() / 10)) }
        }
    }
    mutating func scalePoints(_ k: Double, base: StylePreset) {
        let now = over(base)
        for c in [StyleClass.point, .made] { if let s = now.shown(c).size { self[c].size = min(30, max(1, (s * k * 10).rounded() / 10)) } }
    }
    mutating func noFill() { for c in StyleClass.allCases where c.fields.contains(.fill) { self[c].fill = 0 } }
    /// nil：按种类分颜色。网格不跟着变，它本来就该淡
    mutating func recolor(_ color: RGBA?) { for c in StyleClass.allCases where c != .grid { self[c].color = color; self[c].outline = nil } }
}

extension StyleClass {
    /// 一行说清现在的样子
    func summary(_ l: Look, unit: LineWidthUnit) -> String {
        var s: [String] = []
        if fields.contains(.dot) { s.append(l.dot == false ? "不画圆点" : (l.hollow == true ? "空心 " : "大小 ") + AxesLayoutFormat.format(l.size ?? 0, decimals: 1)) }
        if fields.contains(.width) { s.append(AxesLayoutFormat.format(unit.display(l.width ?? 0), decimals: 2) + " " + unit.rawValue) }
        if fields.contains(.dash), l.dash != .solid { s.append(l.dash == .dashed ? "虚线" : "点线") }
        if fields.contains(.fill) { s.append((l.fill ?? 0) <= 0 ? "不填充" : (l.pattern ?? .solid) == .solid ? "填充 " + AxesLayoutFormat.format(l.fill!, decimals: 2) : l.pattern!.title) }
        if self == .axes { s += [l.gridLines == true ? "网格" : "", l.numbers == true ? "" : "不标数"].filter { !$0.isEmpty } }
        return s.joined(separator: "，")
    }
}

/// 样式的小样
@MainActor
enum StyleSample {
    private static let figure = """
    A = (-0.4,2.2) [labelDx=-5, labelDy=16]
    B = (-2,0) [labelDx=-24, labelDy=-4]
    C = (2,0) [labelDx=10, labelDy=-4]
    p = polygon(A,B,C) [width=0, color=#B3661A]
    ab = segment(A,B) [color=#B3661A]
    bc = segment(B,C) [color=#B3661A]
    ca = segment(C,A) [color=#B3661A]
    D = foot(A,bc) [labelDx=-6, labelDy=-22]
    ad = segment(A,D) [dash=dashed]
    r = angleMark(C,B,A)
    """
    private static let graph = """
    ax = axes(xMin=-2.2, xMax=2.8, yMin=-1.8, yMax=3, grid=false)
    f = function("x^2-1", xMin=-1.95, xMax=1.95)
    g = function("x+1", xMin=-2.1, xMax=2)
    s = region(g, f, "-1", "1.5")
    P = (1.5,1.25) [labelDx=8, labelDy=-16]
    """

    static func sketch(_ p: StylePreset, base: StylePreset, graph: Bool = false) -> Sketch {
        var s = Sketch(objects: (try? ConstructionScript.parse(graph ? Self.graph : figure)) ?? [])
        let brown = Style.default(for: .polygon(points: [])).color
        for i in s.objects.indices where ["p", "ab", "bc", "ca"].contains(s.objects[i].name) { s.objects[i].style.color = brown }
        s.apply(p.isPlain ? StylePreset(id: "", name: "", looks: [.grid: Look(nil, width: 1)]) : p, base: base)
        return s
    }

    static func draw(_ p: StylePreset, base: StylePreset, graph: Bool = false, in ctx: CGContext, size: CGSize) {
        if graph {      // 坐标轴不算内容，自动取景会把它裁掉；固定取景
            let s = sketch(p, base: base, graph: true), k = size.height / 220
            let v = Viewport(ViewState(center: Vec2(0.3, 0.6), scale: 38), size: CGSize(width: size.width / k, height: size.height / k))
            ctx.scaleBy(x: k, y: k)
            return SketchRenderer(sketch: s, geometry: Solver.evaluate(s), viewport: v).draw(in: ctx)
        }
        let l = TemplateThumbnail.layout(sketch(p, base: base, graph: graph), size: size)
        ctx.scaleBy(x: l.scale, y: l.scale)
        SketchRenderer(sketch: l.sketch, geometry: l.geometry, viewport: l.viewport).draw(in: ctx)
    }
}
