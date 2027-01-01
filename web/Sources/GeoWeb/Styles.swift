// 整块画板的样式：属性栏的按钮、设置里的一页（对应 Mac 版 StyleViews.swift）
import AppKit
import GeoKernel

extension WebApp {
    /// 小样：style:编号 是设置里存着的，draft-style:编号:0/1 是设置窗口里正在改的（1 是函数图）
    func styleThumb(_ id: String, _ w: Double, _ h: Double) -> CGContext? {
        let parts = id.split(separator: ":").map(String.init)
        guard parts.count >= 2 else { return nil }
        let s = (parts[0] == "style" ? SettingsStore.shared : settingsSession.settings).value
        guard let p = s.style(parts[1]) else { return nil }
        let c = CGContext(), width = parts.count > 2 ? 440.0 : 190.0
        c.setFillColor(.white)
        c.fill(CGRect(x: 0, y: 0, width: w, height: h))
        c.scaleBy(x: w / width, y: w / width)
        StyleSample.draw(p, base: s.baseStyle, graph: parts.last == "1" && parts.count > 2, in: c, size: CGSize(width: width, height: h * width / w))
        return c
    }

    /// 样子变了才换一个版本号，网页据此重画小样
    func styleVersion(_ id: String, _ p: StylePreset, _ base: StylePreset) -> Int {
        if let (a, b, n) = styleVersions[id], a == p, b == base { return n }
        styleCount += 1
        styleVersions[id] = (p, base, styleCount)
        return styleCount
    }

    /// 属性栏：什么都没选时，点一下整块换
    func boardStyles(_ p: Panel, _ e: EditorModel) {
        let now = e.boardStyle.id
        p.section("样式")
        p.chips(e.prefs.styles.map { x in (x.name, x.note.map { "\(x.name)：\($0)" } ?? x.name, x.id == now, { e.applyStyle(x.id) }) })
        p.caption("整块画板一起换。单独改过颜色、粗细的对象不动。")
    }

    func editStyle(_ id: String) {
        if !settingsSession.dirty { settingsSession.reload() }
        settingsPage = Self.stylePage
        styleID = id
        prefsRequest += 1
        uiDirty = true
    }
    static let stylePage = 9

    /// 设置 → 样式
    func buildStyles(_ p: Panel, _ st: SettingsStore) {
        let s = st.value, base = s.baseStyle
        if s.style(styleID) == nil { styleID = s.newLook }
        guard let x = s.style(styleID) else { return }
        let was = StylePreset.builtins.first { $0.id == x.id }, full = x.over(base), unit = s.lineWidthUnit
        func edit(_ f: (inout StylePreset) -> Void) { var y = st.value.style(x.id) ?? x; f(&y); st.value.saveStyle(y) }

        p.section("")
        for y in s.styles {
            p.card(y.name, id: "draft-style:" + y.id, version: styleVersion("draft:" + y.id, y, base), badge: s.isStyleModified(y.id) ? "改过" : "", tip: y.name, selected: y.id == x.id) { self.styleID = y.id }
        }
        var tools: [(String, () -> Void)] = [("新建（以“\(x.name)”为底）", { self.styleID = st.value.newStyle(from: x) })]
        if !x.builtin { tools.append(("删除“\(x.name)”", { self.confirm("删除样式“\(x.name)”？", "用了这套样式的画板不会变。", "删除") { st.value.removeStyle(x.id) } })) }
        if s.isStyleModified(x.id) { tools.append(("还原“\(x.name)”", { st.value.removeStyle(x.id) })) }
        p.buttons(tools)

        p.section(x.name)
        p.figures((0...1).map { "draft-style:\(x.id):\($0)" }, version: styleVersion("draft:" + x.id, x, base))
        if x.builtin { p.caption(x.note ?? "") } else { p.field("名字", x.name) { v in if !v.trimmingCharacters(in: .whitespaces).isEmpty { edit { $0.name = v } } } }
        p.toggle("新画板用这一套", s.newLook == x.id, disabled: s.newLook == x.id && x.id == StylePreset.plainID) { st.value.newLook = $0 ? x.id : StylePreset.plainID }
        p.number("标签的字号", full.labelSize ?? LabelSpec.standardSize, 8...48, step: 1, limits: 4...120, decimals: 0) { v in edit { $0.labelSize = v } }
        p.caption("已经用了这套样式的画板，要再点一次样式名才会跟着变。")

        let dots = full.shown(.point).dot != false
        p.section("一起调")
        p.buttons([("细一点", { edit { $0.scaleWidths(1 / 1.15, base: base) } }), ("粗一点", { edit { $0.scaleWidths(1.15, base: base) } })], label: "所有的线")
        p.buttons([("小一点", { edit { $0.scalePoints(1 / 1.15, base: base) } }), ("大一点", { edit { $0.scalePoints(1.15, base: base) } }),
                   (dots ? "只留字母" : "画圆点", { edit { $0[.point].dot = !dots; $0[.made].dot = !dots } })], label: "所有的点")
        p.buttons([("全部黑色", { edit { $0.recolor(RGBA(0, 0, 0)) } }), ("按种类分颜色", { edit { $0.recolor(nil) } }), ("都不填充", { edit { $0.noFill() } })], label: "颜色和填充")

        p.section("分开调")
        for c in StyleClass.allCases {
            let now = full.shown(c), open = styleOpen.contains(c)
            p.item((open ? "▾ " : "▸ ") + c.title, c.summary(now, unit: unit), on: open) { if open { self.styleOpen.remove(c) } else { self.styleOpen.insert(c) } }
            guard open else { continue }
            for f in c.fields { field(p, f, now, unit) { body in edit { body(&$0[c]) } } }
            if x[c] != (was?[c] ?? Look()) {
                p.button(was == nil ? "“\(c.title)”改回软件默认的样子" : "“\(c.title)”改回自带的样子") { edit { $0[c] = was?[c] ?? Look() } }
            }
        }
    }

    private func field(_ p: Panel, _ f: StyleClass.Field, _ l: Look, _ unit: LineWidthUnit, _ set: @escaping ((inout Look) -> Void) -> Void) {
        func number(_ k: WritableKeyPath<Look, Double?>, _ r: ClosedRange<Double>, _ step: Double, _ limits: ClosedRange<Double>) {
            p.number(f.title, l[keyPath: k] ?? 0, r, step: step, limits: limits) { v in set { $0[keyPath: k] = v } }
        }
        func toggle(_ k: WritableKeyPath<Look, Bool?>) { p.toggle(f.title, l[keyPath: k] ?? false) { v in set { $0[keyPath: k] = v } } }
        switch f {
        case .color: p.color(f.title, l.color ?? RGBA(0, 0, 0), alpha: false) { v in set { $0.color = v; $0.outline = nil } }
        case .width:
            p.number(f.title, unit.display(l.width ?? 0), unit.display(0...6), step: unit.display(0.2), limits: unit.display(CreationStyles.lineWidths), unit: unit.rawValue, decimals: unit.decimals) { v in set { $0.width = unit.points(v) } }
        case .dash:
            let all: [DashStyle] = [.solid, .dashed, .dotted]
            p.picker(f.title, ["实线", "虚线", "点线"], all.firstIndex(of: l.dash ?? .solid) ?? 0, segmented: true) { v in set { $0.dash = all[v] } }
        case .pattern:
            let all = FillPattern.allCases
            p.picker(f.title, all.map(\.title), all.firstIndex(of: l.pattern ?? .solid) ?? 0) { v in set { $0.pattern = all[v] } }
        case .size: number(\.size, 1.5...9, 0.5, CreationStyles.pointSizes)
        case .fill: number(\.fill, 0...1, 0.05, 0...1)
        case .arrow: number(\.arrow, 0.5...3, 0.1, CreationStyles.arrowSizes)
        case .font: number(\.font, 8...48, 1, 4...120)
        case .textScale: number(\.textScale, 0.5...3, 0.05, 0.5...4)
        case .dot: toggle(\.dot)
        case .hollow: toggle(\.hollow)
        case .gridLines: toggle(\.gridLines)
        case .ticks: toggle(\.ticks)
        case .numbers: toggle(\.numbers)
        case .axisArrows: toggle(\.axisArrows)
        }
    }
}
