import SwiftUI
import GeoKernel

/// 仅供编辑时对齐，既不是画板对象，也不参与导出范围计算。
struct AlignmentGrid: Codable, Equatable {
    var enabled = false
    var visible = true
    var spacing = 1.0
    static let adjustmentRange = 0.1...10.0
    static let adjustmentStep = 0.1
    static let spacingRange = 0.01...1000.0

    mutating func normalize() {
        spacing = min(Self.spacingRange.upperBound, max(Self.spacingRange.lowerBound, spacing))
    }
}

/// 仅继承点线的外观，不连带标签、锁定、动画等对象属性。
struct CreationStyles: Codable, Equatable {
    var point: Style?
    var line: Style?

    static let pointSizes = 0.5...30.0
    static let lineWidths = 0.0...20.0
    static let arrowSizes = 0.2...6.0

    var isValid: Bool {
        [point, line].compactMap { $0 }.allSatisfy { style in
            Self.pointSizes.contains(style.pointSize) && Self.lineWidths.contains(style.lineWidth)
                && (0...3).contains(style.marks) && Self.arrowSizes.contains(style.arrowSize)
                && [style.color, style.pointOutline].allSatisfy { c in
                    [c.r, c.g, c.b, c.a].allSatisfy { (0...1).contains($0) }
                }
        }
    }

    func applying(to obj: GeoObject) -> Style {
        var style = obj.style
        guard !obj.hidden, style == Style.default(for: obj.definition) else { return style }
        switch obj.kind {
        case .point:
            guard let point else { return style }
            style.color = point.color
            style.pointSize = point.pointSize
            style.hollow = point.hollow
            style.pointOutline = point.pointOutline
            style.showDot = point.showDot
        case .line:
            guard let line else { return style }
            if case .axisLine = obj.definition { return style }
            style.color = line.color
            style.dash = line.dash
            style.lineWidth = line.lineWidth
            style.arrowSize = line.arrowSize
            style.marks = line.marks
        default: break
        }
        return style
    }
}

/// 新建网格、坐标轴时的样子
struct GridPreset: Codable, Equatable {
    var spec: GridSpec
    var style: Style

    static let grid = GridPreset(GridSpec(origin: .zero))
    static let frame = GridPreset(.frame(origin: .zero))
    init(_ s: GridSpec) { spec = s; style = Style.default(for: .grid(s)) }
    init(spec: GridSpec, style: Style) { self.spec = spec; self.style = style; self.spec.origin = .zero }
}

/// 新建多边形时的样子
extension AppSettings {
    /// 多边形的填充由多边形自己画，边是单独的线段
    var polygonStyles: (fill: Style, edge: Style) {
        let base = Style.default(for: .polygon(points: []))
        var fill = base, edge = Style(color: polygonColor, lineWidth: polygonWidth)
        fill.color = polygonColor; fill.lineWidth = 0; fill.fillOpacity = polygonFill; fill.pattern = polygonPattern
        edge.dash = polygonDash; edge.marks = polygonMarks
        return (fill, edge)
    }
}

@MainActor
extension EditorModel {
    // MARK: - 网格、坐标轴

    /// 单击处放一个网格（左下角在这里）或坐标轴（原点在这里）
    func placeGrid(at p: CGPoint) {
        let preset = tool == .frame ? prefs.newFrame : prefs.newGrid
        var g = preset.spec
        g.origin = snap(viewport.toWorld(p)).point
        // 网格会伸出画面、而画面又放得下时，整格地挪回来
        if !g.hasAxes {
            let lo = viewport.worldMin, hi = viewport.worldMax
            func back(_ a: Double, _ b: Double, _ min: Double, _ max: Double, _ cell: Double) -> Double {
                guard b - a <= max - min else { return 0 }
                if b > max { let n = ((b - max) / cell - 1e-9).rounded(.up) * cell; return a - n >= min ? -n : 0 }
                return 0
            }
            g.origin = g.origin + Vec2(back(g.lo.x, g.hi.x, lo.x, hi.x, g.cell.x), back(g.lo.y, g.hi.y, lo.y, hi.y, g.cell.y))
        }
        let id = document.sketch.add(.grid(g), style: preset.style, label: LabelSpec(visible: false))
        finishSession(tool.title, created: id)
        tool = .select
        selection = [id]
    }

    func editGrid(_ id: UUID, _ action: String = "修改网格", _ body: (inout GridSpec) -> Void) {
        edit([id], action: action, coalesce: true) { o in
            guard case .grid(var g) = o.definition else { return }
            body(&g)
            g.normalize()
            o.definition = .grid(g)
        }
    }

    /// 输入框里写的数或式子（能用滑块）
    func gridNumber(_ text: String) -> Double? {
        guard let e = try? ExprParser.parse(text), let v = try? e.evaluate(evalContext), v.isFinite else { return nil }
        return v
    }

    /// 改列数、行数：网格往右、往上长，坐标轴两边一起长
    func setGridCells(_ id: UUID, columns: Int? = nil, rows: Int? = nil) {
        editGrid(id, "网格大小") { g in
            func split(_ n: Int, _ before: Int) -> (Int, Int) {
                let n = min(GridSpec.maxCells, max(1, n)), a = g.hasAxes && before > 0 ? n / 2 : min(before, n)
                return (a, n - a)
            }
            if let columns { (g.left, g.right) = split(columns, g.left) }
            if let rows { (g.down, g.up) = split(rows, g.down) }
        }
    }

    /// 位置对齐到画板坐标系的格子（没有坐标系时对齐到整数）
    func alignGrid(_ id: UUID) {
        let step = sketch.objects.compactMap { o -> Vec2? in
            guard case .axes(let s) = o.definition, !s.polar else { return nil }
            return Vec2(AxesLayout.xStep(s, scale: viewport.scale), AxesLayout.yStep(s, scale: viewport.scale))
        }.first ?? Vec2(1, 1)
        editGrid(id, "对齐网格") { $0.origin = Vec2(($0.origin.x / step.x).rounded() * step.x, ($0.origin.y / step.y).rounded() * step.y) }
    }

    /// 放到画面正中
    func centerGrid(_ id: UUID) {
        editGrid(id, "网格居中") { $0.origin += viewport.center - ($0.lo + $0.hi) / 2 }
    }

    /// 以后新建的网格（坐标轴）都用这一个的大小和样式
    func rememberGrid(_ id: UUID) {
        guard let o = sketch[id], case .grid(let g) = o.definition else { return }
        let p = GridPreset(spec: g, style: o.style)
        if g.hasAxes { settings.value.newFrame = p } else { settings.value.newGrid = p }
        status.message = "以后新建的\(g.hasAxes ? "坐标轴" : "网格")都用这个样子"
    }

    func rememberStyle(_ id: UUID) {
        guard let obj = sketch[id] else { return }
        if let look = sketch.look {
            let s = obj.style
            keepInStyle(look, obj.kind == .point ? [.point, .made] : [.line]) { l in
                l.color = s.color; l.outline = s.pointOutline
                if obj.kind == .point { l.size = s.pointSize; l.dot = s.showDot; l.hollow = s.hollow } else { l.width = s.lineWidth; l.dash = s.dash; l.arrow = s.arrowSize }
            }
            return
        }
        var styles = prefs.creationStyles
        switch obj.kind {
        case .point: styles.point = obj.style
        case .line: styles.line = obj.style
        default: return
        }
        guard styles.isValid else { status.message = "样式超出可保存的范围"; return }
        settings.value.creationStyles = styles
        status.message = "已保存新建\(obj.kind == .point ? "点" : "线")的样式"
        objectWillChange.send()
    }

    /// 画板选了样式时，“以后新建的都用这个样子”记进那套样式里
    private func keepInStyle(_ look: BoardStyle, _ classes: [StyleClass], _ body: (inout Look) -> Void) {
        tweakBoardStyle { p in for c in classes { body(&p[c]) } }
        if var p = prefs.style(look.preset.id) {
            for c in classes { body(&p[c]) }
            settings.value.saveStyle(p)
        }
        status.message = "已记进“\(look.preset.name)”样式：以后新建的\(classes[0].title)都这样"
        objectWillChange.send()
    }

    func resetStyle(_ kind: ObjectKind) {
        if let look = sketch.look {
            let was = StylePreset.builtins.first { $0.id == look.preset.id }, classes: [StyleClass] = kind == .point ? [.point, .made] : [.line]
            for c in classes { keepInStyle(look, [c]) { $0 = was?[c] ?? Look() } }
            status.message = "已恢复“\(look.preset.name)”样式里\(kind == .point ? "点" : "线")的样子"
            return
        }
        switch kind {
        case .point: settings.value.creationStyles.point = nil
        case .line: settings.value.creationStyles.line = nil
        default: return
        }
        status.message = "已恢复新建\(kind == .point ? "点" : "线")的默认样式"
        objectWillChange.send()
    }

    // MARK: - 多边形的默认样式

    /// 把所选多边形的样子记成新建多边形的默认样式
    func rememberPolygonStyle(_ id: UUID) {
        guard let o = sketch[id], o.kind == .polygon else { return }
        let edge = (hasOwnEdges(o) ? edges(ofPolygon: id).first.flatMap { sketch[$0]?.style } : nil) ?? o.style
        if let look = sketch.look {
            keepInStyle(look, [.polygon]) { l in
                l.color = o.style.color; l.fill = o.style.fillOpacity; l.pattern = o.style.pattern; l.width = edge.lineWidth; l.dash = edge.dash
            }
            return
        }
        settings.value.polygonColor = o.style.color
        settings.value.polygonFill = o.style.fillOpacity
        settings.value.polygonPattern = o.style.pattern
        settings.value.polygonWidth = edge.lineWidth
        settings.value.polygonDash = edge.dash
        settings.value.polygonMarks = edge.marks
        status.message = "以后新建的多边形都用这个样式"
    }

    // MARK: - 标签字号

    private var labeled: [GeoObject] {
        sketch.objects.filter { $0.kind != .text && $0.kind != .axes && $0.kind != .grid && ($0.label.visible || $0.kind == .point) }
    }
    var hasLabels: Bool { labeled.contains { $0.label.visible } }

    /// 画板上标签的字号（各不相同时取最多的一种）
    var commonLabelSize: Double {
        let sizes = Dictionary(grouping: labeled.filter(\.label.visible), by: \.label.fontSize)
        return sizes.max { ($0.value.count, -$0.key) < ($1.value.count, -$1.key) }?.key ?? prefs.labelSize
    }

    /// 画板上的点画不画圆点。改了以后新建的点也这样
    var showsDots: Bool {
        let points = sketch.objects.filter { $0.kind == .point && !$0.hidden }
        return points.isEmpty ? boardStyle.over(prefs.baseStyle).shown(.point).dot ?? true : points.contains { $0.style.showDot }
    }
    func setDots(_ on: Bool) {
        if !tweakBoardStyle({ $0[.point].dot = on; $0[.made].dot = on }) { settings.value.pointDots = on }
        edit(Set(sketch.objects.filter { $0.kind == .point }.map(\.id)), action: on ? "点画圆点" : "点只留字母") { $0.style.showDot = on }
    }

    /// 已画图形的标签统一成一个字号；“文本”对象不动
    func setAllLabelSizes(_ size: Double) {
        edit(Set(labeled.map(\.id)), action: "全部标签字号", coalesce: true) { $0.label.fontSize = min(120, max(4, size)) }
        tweakBoardStyle { $0.labelSize = min(120, max(4, size)) }
    }
}
