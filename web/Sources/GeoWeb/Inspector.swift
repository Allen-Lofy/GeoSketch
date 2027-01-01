// 属性栏（对应 Mac 版 InspectorView）
import AppKit
import SwiftUI
import GeoKernel

private extension Panel {
    func lineWidth(_ editor: EditorModel, axes: Bool = false) {
        let field = editor.lineWidthField(axes: axes)
        number("线宽", field.value, field.range, step: field.step, limits: field.limits,
               unit: field.unit.rawValue, decimals: field.unit.decimals)
    }
}

@MainActor
func buildInspector(_ e: EditorModel, _ app: WebApp) -> Panel {
    let p = Panel("i" + e.tool.rawValue + e.selection.map(\.uuidString).sorted().joined().hashKey)
    let objs = e.selectedObjects
    guard !objs.isEmpty else {
        if e.tool == .ink {
            let st = e.settings
            p.section("笔")
            let modes = InkMode.allCases
            p.picker("模式", modes.map(\.title), modes.firstIndex(of: st.value.inkMode) ?? 0, segmented: true) { st.value.inkMode = modes[$0] }
            if st.value.inkMode != .eraser {
                p.swatches(InkColors.presets, selected: st.value.currentInkColor) { st.value.currentInkColor = $0 }
                p.color("颜色", st.value.currentInkColor, alpha: false) { st.value.currentInkColor = $0 }
                let widths = InkWidth.allCases
                p.picker("粗细", widths.map(\.title), widths.firstIndex(of: st.value.inkWidth) ?? 1, segmented: true) { st.value.inkWidth = widths[$0] }
            } else {
                p.caption("拖过笔迹即可整笔删除；一次拖动算一步撤销。")
            }
            if e.hasInk {
                p.toggle("显示手写批注", e.showInk) { _ in e.toggleShowInk() }
                p.button("清除所有手写批注", danger: true) { e.clearAllInk() }
            }
        }
        if e.tool.isCustom { customTools(p, e, app) }
        if e.tool == .polygon || e.tool == .regularPolygon, e.sketch.look == nil { p.section("新建多边形的样式"); polygonDefaults(p, e.settings) }
        if e.tool != .ink { app.boardStyles(p, e) }
        p.section("画布")
        p.toggle("坐标轴", e.showsBoardAxes) { e.setBoardAxes($0) }
        p.toggle("网格", e.showsBoardGrid) { e.setBoardGrid($0) }
        if e.hasVisibleAxes { p.button("范围、刻度、轴名…") { e.editAxes() } }
        p.color("底色", e.sketch.background, alpha: false) { e.setBackground($0) }
        p.toggle("点画圆点", e.showsDots, tip: "关闭后只留字母；编辑时有个淡色小点，导出和打印没有") { e.setDots($0) }
        let grid = e.prefs.alignmentGrid
        p.toggle("对齐到网格", grid.enabled, tip: "辅助网格仅供编辑，不会导出") { e.settings.value.alignmentGrid.enabled = $0 }
        if grid.enabled {
            p.toggle("显示辅助网格", grid.visible, tip: "隐藏后仍可对齐") { e.settings.value.alignmentGrid.visible = $0 }
            p.number("格距", grid.spacing, AlignmentGrid.adjustmentRange, step: AlignmentGrid.adjustmentStep, limits: AlignmentGrid.spacingRange, decimals: 2) { e.settings.value.alignmentGrid.spacing = $0 }
        }
        if e.hasLabels {
            let size = e.commonLabelSize
            p.section("标签")
            p.number("全部标签的字号", size, 8...48, step: 1, limits: 4...120, decimals: 0) { e.setAllLabelSizes($0) }
            if size != e.prefs.labelSize, e.sketch.look == nil { p.button("新建的标签也用 \(AxesLayoutFormat.format(size)) 号") { e.settings.value.labelSize = size } }
        }
        p.section("")
        p.item("模板", "点一下放进画板") { app.templatesAsk += 1; app.uiDirty = true }
        return p
    }
    func live(_ id: UUID, _ axis: Int) -> (String, String, (String) -> Void) {
        (axis == 0 ? "$x$" : "$y$", e.coordinateText(id, axis: axis), { e.setCoordinate(id, axis: axis, $0) })
    }
    if objs.count == 1, let o = objs.first {
        if o.kind == .polygon, let poly = PolygonEdit(e.sketch, o.id, e.geometry) {
            polygonPanel(p, e, poly)
        } else {
            p.section("对象")
            p.text("类型", e.sketch.describeMath(o))
        }
        if o.kind != .axes { p.field("名称", o.name) { if !e.rename(o.id, to: $0) { app.uiDirty = true } } }
        switch o.definition {
        case .freePoint:
            p.fields([live(o.id, 0), live(o.id, 1)])
            if let pc = e.polarCoordinates(of: o.id) {
                func v(_ t: String) -> Double? { e.evaluates(t) ? (try? ExprParser.parse(t)).flatMap { try? $0.evaluate(e.evalContext) } : nil }
                p.fields([("$r$", AxesLayoutFormat.format(pc.r, decimals: 4), { t in if let r = v(t) { e.setPolar(o.id, r: r, degrees: pc.degrees) } }),
                          ("$\\theta$（°）", AxesLayoutFormat.format(pc.degrees, decimals: 3), { t in if let d = v(t) { e.setPolar(o.id, r: pc.r, degrees: d) } })])
            }
        case .computedPoint:
            p.fields([live(o.id, 0), live(o.id, 1)])
            p.button("变为自由点", tip: "停在现在的位置，之后可以自由拖动") { e.detach(o.id) }
        case .pointOnLine, .pointOnCircle, .pointOnCurve:
            p.fields([live(o.id, 0), live(o.id, 1)])
            p.button("变为自由点", tip: "解除附着，之后可以自由拖动") { e.detach(o.id) }
        case .intersection: p.button("变为自由点", tip: "解除附着，之后可以自由拖动") { e.detach(o.id) }
        case .function:
            p.button("编辑函数…") { e.editCurve(o.id) }
            switch e.derivative(of: o.id) {
            case .success(let d):
                p.latex("\(o.name)'(x)=" + d.latex)
                p.button("作导函数图像", tip: "作出导函数的图像，并标注它的表达式") { e.createDerivative(of: o.id) }
            case .failure(let x): p.caption(x.description)
            }
        case .parametric, .polarCurve, .piecewise, .implicit: p.button("编辑函数…") { e.editCurve(o.id) }
        case .polarPoint(let origin, let r, let a):
            p.field("长度", r, live: true) { e.editPolarPoint(o.id, r: $0, angle: nil) }
            p.field("方向（°）", a, live: true) { e.editPolarPoint(o.id, r: nil, angle: $0) }
            p.caption("从 \(origin.flatMap { e.sketch[$0]?.name } ?? "原点") 出发；方向从 $x$ 轴正方向逆时针量。可以写滑块名字或表达式，弧度写成 (pi/6)*180/pi。")
        case .conicEquation: p.button("编辑方程…") { e.editCurve(o.id) }
        case .sequence: p.button("编辑数列…") { e.editCurve(o.id) }
        default: break
        }
        if o.kind == .text { p.button("编辑 LaTeX 文本…") { e.editRequest = LabelEditRequest(target: .object(o.id)) } }
        if o.kind == .solid { solid(p, e, o.id) }
        if o.kind == .angle { angle(p, e, o) }
        if o.kind == .slider { slider(p, e, o) }
        if o.kind == .button { button(p, e, o) }
        if o.kind == .iteration { iteration(p, e, o) }
        if o.kind == .sequence { sequence(p, e, o) }
        extra(p, e, o)
        if o.kind == .image, case .image(let spec) = o.definition {
            if let scene = spec.space { spaceFigure(p, e, app, o.id, scene) }
            p.section(spec.space == nil ? "图片" : "大小")
            p.field("宽（高按比例）", AxesLayoutFormat.format(spec.width, decimals: 3), live: true) { e.setImageWidth(o.id, $0) }
            if spec.space == nil {
                p.field("角度（°）", AxesLayoutFormat.format(spec.angle ?? 0, decimals: 3), live: true) { e.setImageAngle(o.id, $0) }
            }
            if e.picture != nil { p.button("编辑图片…") { e.openPictureEditor() } }
            if spec.space == nil { p.caption("当背景描图时可以锁定位置：锁定后点不到它，右键单击它可以解锁。") }
            p.number("不透明度", spec.opacity, 0...1, step: 0.05) { v in
                guard case .image(var s)? = e.sketch[o.id]?.definition else { return }
                s.opacity = v
                e.edit([o.id], action: "图片不透明度", coalesce: true) { $0.definition = .image(s) }
            }
        }
    } else {
        p.section("所选")
        p.text("已选择 \(objs.count) 个对象", "")
    }
    if let ax = objs.first(where: { $0.kind == .axes }), objs.count == 1 {
        axes(p, e, ax.id)
    } else if objs.count == 1, objs[0].kind == .grid {
        grid(p, e, objs[0].id)
    } else {
        if objs.contains(where: { $0.kind != .image && $0.kind != .iteration }) { style(p, e, objs) }
    }
    if objs.count == 1, objs[0].kind == .polygon, let poly = PolygonEdit(e.sketch, objs[0].id, e.geometry), p.fold(.angles, "内角", summary: "\(poly.ids.count) 个") {
        polygonValues(p, e, poly, angles: true)
    }
    if labeled(objs), p.fold(.label, "标注", summary: e.labelSummary) {
        if objs.count == 1, let o = objs.first {
            p.latex(DynamicText.substitute(o.labelLatex, context: e.evalContext))
            p.button("编辑…") { e.editRequest = LabelEditRequest(target: .object(o.id)) }
        }
        p.number("字号", e.binding(\.label.fontSize, fallback: 16, action: "标注字号"), 8...48, step: 1, limits: 4...120, decimals: 0)
        p.color("标注颜色", objs.first?.label.color ?? SketchRenderer.labelDefault) { c in e.edit(e.selection, action: "标注颜色", coalesce: true) { $0.label.color = c } }
        p.toggle("自动避让", e.binding(\.label.auto, fallback: false, action: "标注自动避让", coalesce: false), tip: "自动避开图形和其他标注；手动拖动标注后会关掉")
    }
    if objs.count == 1 { measure(p, e, e.measurements(for: objs[0]), near: objs[0]) } else if let d = e.twoPointDistance { measure(p, e, [d], near: nil) }
    let parents = e.relatives(parents: true), children = e.relatives(parents: false)
    if !(parents.isEmpty && children.isEmpty), p.fold(.relatives, "父对象和子对象", summary: "\(parents.count + children.count) 个") {
        for (title, list, cmd) in [("父对象", parents, EditorCommand.selectParents), ("子对象", children, .selectChildren)] where !list.isEmpty {
            p.caption("\(title)（\(list.count)）")
            for o in list.prefix(30) {
                p.item(o.name, e.sketch.describeMath(o), hover: o.id) { e.selection = [o.id]; e.hover = nil }
            }
            if list.count > 1 { p.button("全部选中\(title)") { e.run(cmd) } }
        }
    }
    if objs.count == 1, let o = objs.first, o.kind == .point, p.fold(.motion, "运动", summary: e.traced.contains(o.id) ? "追踪中" : "") {
        if e.canAnimate(o) { animation(p, e, o) }
        p.toggle("追踪（拖动或动画时留下痕迹）", e.traced.contains(o.id)) { _ in e.toggleTrace(o.id) }
        if e.traced.contains(o.id) { p.button("清除痕迹") { e.clearTraces() } }
        p.caption("想得到可导出的轨迹曲线，用“轨迹”工具：先点这个点，再点驱动它的点或滑块。")
    }
    if p.fold(.state, "隐藏、锁定", summary: e.stateSummary) {
        p.toggle("隐藏", e.binding(\.hidden, fallback: false, action: "隐藏", coalesce: false))
        if objs.contains(where: { $0.hidden && $0.showWhen?.off != true }) { p.caption("隐藏的对象不显示、也不能拖动。要临时显示并编辑：显示 → 显示隐藏对象（⇧⌘H）。只想不画点、仍能拖动：在“样式”里关掉“显示圆点”。") }
        p.field("显示条件", e.conditionText, live: true, placeholder: "一直显示") { t in app.conditionProblem = e.setCondition(t).map { (e.selection, $0) }; app.uiDirty = true }
        if let c = app.conditionProblem, c.0 == e.selection { p.warn(c.1) }
        else if objs.contains(where: { $0.showWhen?.off == true }) { p.caption("条件不成立，现在不显示。") }
        if objs.contains(where: { $0.definition.isFree }) { p.toggle("锁定位置", e.binding(\.locked, fallback: false, action: "锁定", coalesce: false)) }
    }
    p.section("")
    p.buttons([("存为模板…", { app.saveTemplate(whole: false) }), ("删除", { e.deleteSelection() })])
    return p
}

/// 有标注可调的
private func labeled(_ objs: [GeoObject]) -> Bool {
    objs.contains { ![.text, .axes, .grid, .solid, .slider, .image, .ink, .button, .iteration].contains($0.kind) }
}

@MainActor private func measure(_ p: Panel, _ e: EditorModel, _ items: [EditorModel.Measurement], near o: GeoObject?) {
    guard !items.isEmpty, p.fold(.measure, "测量", summary: items.map(\.title).joined(separator: "、")) else { return }
    for m in items {
        if let ex = m.exact {
            p.measure(m.title.count == 1 ? "$\(m.title)$" : m.title, tex: ex + m.unit.replacingOccurrences(of: "°", with: "^\\circ"), "≈" + AxesLayoutFormat.format(m.value, decimals: 3)) { e.addMeasurementText(m, near: o) }
        } else { p.measure(m.title.count == 1 ? "$\(m.title)$" : m.title, tex: nil, m.display ?? (AxesLayoutFormat.format(m.value, decimals: 3) + m.unit)) { e.addMeasurementText(m, near: o) } }
    }
}

@MainActor private func style(_ p: Panel, _ e: EditorModel, _ objs: [GeoObject]) {
    let kinds = Set(objs.map(\.kind))
    p.section("样式")
    let c = e.styleBinding(\.color, fallback: RGBA.ink, action: "颜色", stroke: false)
    p.color(kinds.contains(.polygon) ? "颜色（含边）" : "颜色", c.wrappedValue) { c.wrappedValue = $0 }
    if !kinds.isDisjoint(with: [.line, .circle, .polygon, .function, .sequence, .solid, .angle, .conic, .arc, .locus, .ink, .grid]) {
        p.lineWidth(e)
    }
    if !kinds.isDisjoint(with: [.line, .circle, .polygon, .function, .solid, .angle, .conic, .arc, .locus, .grid]) {
        p.picker("线型", [("实线", DashStyle.solid), ("虚线", .dashed), ("点线", .dotted)], e.styleBinding(\.dash, fallback: .solid, action: "线型", stroke: true, coalesce: false), segmented: true)
    }
    if kinds.contains(.line) || kinds.contains(.polygon) {
        p.picker("等长标记", [("无", 0), ("|", 1), ("||", 2), ("|||", 3)], e.styleBinding(\.marks, fallback: 0, action: "等长标记", stroke: true, coalesce: false), segmented: true)
    }
    if objs.contains(where: { if case .lineThrough(_, _, .vector) = $0.definition { return true }; return false }) {
        p.number("箭头大小", e.binding(\.style.arrowSize, fallback: 1, action: "箭头大小"), 0.5...3, step: 0.1, limits: CreationStyles.arrowSizes)
    }
    if kinds.contains(.point) {
        p.toggle("显示圆点", e.pointStyleBinding(\.showDot, fallback: true, action: "显示圆点", coalesce: false), tip: "关掉后点不画出来，但仍然可以拖动（例如向量的终点）；和“隐藏”不同")
        if objs.allSatisfy({ $0.kind != .point || $0.style.showDot }) {
            p.number("点大小", e.pointStyleBinding(\.pointSize, fallback: 4, action: "点大小", coalesce: true), 1.5...9, step: 0.5, limits: CreationStyles.pointSizes)
        }
    } else if kinds.contains(.sequence) {
        p.number("点大小", e.binding(\.style.pointSize, fallback: 3.5, action: "点大小"), 1.5...9, step: 0.5, limits: CreationStyles.pointSizes)
    }
    if !kinds.isDisjoint(with: [.circle, .polygon, .angle, .conic, .arc]) {
        p.number("填充", e.binding(\.style.fillOpacity, fallback: 0, action: "填充"), 0...1, step: 0.05)
    }
    if labeled(objs) { p.toggle(kinds == [.function] ? "把式子标在图上" : "显示标注", e.binding(\.label.visible, fallback: true, action: "显示标注", coalesce: false)) }
    let dots = kinds.contains(.point) && objs.allSatisfy { $0.kind != .point || $0.style.showDot }, one = objs.count == 1 ? objs[0].kind : nil
    guard dots || !kinds.isDisjoint(with: [.circle, .polygon, .conic, .arc]) || one == .line, p.fold(.style, "更多样式") else { return }
    if dots {
        p.toggle("空心点", e.pointStyleBinding(\.hollow, fallback: false, action: "空心点", coalesce: false))
        let outline = e.pointStyleBinding(\.pointOutline, fallback: RGBA.black, action: "外圈颜色", coalesce: true)
        p.color("外圈颜色", outline.wrappedValue) { outline.wrappedValue = $0 }
    }
    if !kinds.isDisjoint(with: [.circle, .polygon, .conic, .arc]) {
        p.picker("填充样式", FillPattern.allCases.map { ($0.title, $0) }, e.binding(\.style.pattern, fallback: .solid, action: "填充样式", coalesce: false))
    }
    if objs.count == 1, let obj = objs.first, obj.kind == .point || obj.kind == .line {
        let name = obj.kind == .point ? "点" : "线"
        let defaults = e.prefs.creationStyles
        p.button("新建的\(name)都用这个样式") { e.rememberStyle(obj.id) }
        if (obj.kind == .point ? defaults.point : defaults.line) != nil {
            p.button("恢复新建\(name)的默认样式") { e.resetStyle(obj.kind) }
        }
    }
    if objs.count == 1, objs[0].kind == .polygon { p.button("新建的多边形都用这个样式") { e.rememberPolygonStyle(objs[0].id) } }
}

/// 自定义工具和插件（对应 Mac 版 CustomToolSection）
@MainActor private func customTools(_ p: Panel, _ e: EditorModel, _ app: WebApp) {
    let store = PluginStore.shared, ws = WorkspaceStore.shared
    if e.tool.isPlugin, let t = e.customTool {
        p.section(t.name)
        p.text("依次选", PluginStore.shared.inputNames(t).joined(separator: "、"))
        if let h = t.help, !h.isEmpty { p.caption(h) }
        if let params = t.params, !params.isEmpty {
            p.section("参数")
            for q in params {
                func set(_ v: String) { app.paramProblem = store.setValue(t, q, v).map { (t.id + q.name, $0) }; app.uiDirty = true }
                let v = store.value(t, q)
                if q.kind == .choice {
                    let o = q.options ?? []
                    p.picker(q.shownTitle, o.map(\.title), o.firstIndex { $0.value == v } ?? 0) { set(o[$0].value) }
                } else { p.field(q.shownTitle, v, live: true, set) }
                if let c = app.paramProblem, c.0 == t.id + q.name { p.warn(c.1) }
            }
            if store.values[t.id] != nil { p.button("恢复默认值") { store.resetValues(t); app.paramProblem = nil } }
        }
        if store.isMine(t) {
            func change(_ f: @escaping (inout Plugin.Tool) -> Void) { store.changeMine { l in if let i = l.firstIndex(where: { $0.id == t.id }) { f(&l[i]) } } }
            let points = t.choices()
            if points.count > 1 {
                p.section("要单击的点")
                for q in points { p.toggle(q.name, q.on) { v in e.cancelSession(); change { $0.setInput(q.name, v) } } }
                p.caption(Plugin.Tool.placedHelp)
            }
            p.section("改这个工具")
            p.field("名字", t.name) { v in change { $0.name = v } }
            p.field("说明", t.help ?? "", placeholder: "可以不写") { v in change { $0.help = v.isEmpty ? nil : v } }
            p.button("删除这个工具", danger: true) { e.removeMyTool(t.id) }
        }
        p.button("管理自定义工具和插件…") { e.tool = .custom }
        return
    }
    p.section("命令")
    if store.commands.isEmpty { p.caption("命令是一小段程序：按选中的图形算出新图形，或导入、导出别的格式。可以自己写，也可以让 AI 写。") }
    for c in store.commands {
        p.item(c.title, "运行") { e.runPlugin(c) }
        if let w = store.problems[c.id] { p.warn(w) } else if !c.about.isEmpty { p.caption(c.about) }
        if store.mine.programs.contains(where: { $0.id == c.id }) {
            p.buttons([("修改…", { e.activeSheet = .pluginCode(c) }), ("删除", { e.removeMyCommand(c.id) })])
        }
    }
    p.button("新建命令…") { e.activeSheet = .pluginCode(nil) }
    p.section("自定义工具")
    if store.tools.isEmpty {
        p.caption("先作好一个图（比如三角形的外接圆和圆心），选中要的部分，右键“把所选做成自定义工具”。工具栏上会多出一个按钮，以后依次单击已知的点就能作出同样的图。")
    }
    for t in store.tools { p.item(t.name, ws.current.contains(.plugin(t.id)) ? "" : "不在工具栏上") { e.tool = .plugin(t.id) } }
    let hidden = store.tools.map(\.id).filter { !ws.current.contains(.plugin($0)) }
    if !hidden.isEmpty { p.button("都放到工具栏上") { ws.setShown(hidden, true) } }
    p.section("插件")
    for q in store.installed {
        p.toggle(q.name + (q.version.map { " \($0)" } ?? ""), !store.off.contains(q.id), tip: q.contents + (q.help.map { "。" + $0 } ?? "")) { e.setPluginEnabled(q.id, $0) }
        p.button("移除“\(q.name)”", danger: true) { e.removePlugin(q.id) }
    }
    p.button("导入插件…") { app.pluginPick += 1; app.uiDirty = true }
    p.caption(PluginPlan.safety)
    p.section("导出成插件")
    if !store.mine.tools.isEmpty { p.text("我的工具", "\(store.mine.tools.count) 个") }
    if !store.mine.programs.isEmpty { p.text("我的命令", "\(store.mine.programs.count) 个") }
    let x = app.pluginExport
    p.toggle("带上我的模板", x.templates) { app.pluginExport.templates = $0; app.uiDirty = true }
    p.toggle("带上样式、宏和导言区", x.styles) { app.pluginExport.styles = $0; app.uiDirty = true }
    p.toggle("带上现在的工作区", x.workspace) { app.pluginExport.workspace = $0; app.uiDirty = true }
    p.button("导出…", disabled: store.mine.tools.isEmpty && store.mine.programs.isEmpty && !x.templates && !x.styles && !x.workspace) {
        do { app.download("GeoSketch 工具.\(Plugin.fileExtension)", "application/json", try e.exportedPlugin(name: store.mine.shareName, templates: x.templates, styles: x.styles, workspace: x.workspace)) }
        catch { e.status.message = (error as? LocalizedError)?.errorDescription ?? "导出不了" }
    }
}

/// 新建多边形的默认样式：设置里和选着多边形工具时用同一份
@MainActor func polygonDefaults(_ p: Panel, _ st: SettingsStore) {
    let u = st.value.lineWidthUnit, dashes: [DashStyle] = [.solid, .dashed, .dotted], patterns = FillPattern.allCases
    p.color("颜色", st.value.polygonColor) { st.value.polygonColor = $0 }
    p.number("填充", st.value.polygonFill, 0...1, step: 0.05) { st.value.polygonFill = $0 }
    p.number("线宽", u.display(st.value.polygonWidth), u.display(0...6), step: u.display(0.25), limits: u.display(0...20), unit: u.rawValue) { st.value.polygonWidth = u.points($0) }
    p.picker("线型", ["实线", "虚线", "点线"], dashes.firstIndex(of: st.value.polygonDash) ?? 0, segmented: true) { st.value.polygonDash = dashes[$0] }
    p.picker("填充样式", patterns.map(\.title), patterns.firstIndex(of: st.value.polygonPattern) ?? 0) { st.value.polygonPattern = patterns[$0] }
    p.picker("等长标记", ["无", "|", "||", "|||"], st.value.polygonMarks, segmented: true) { st.value.polygonMarks = $0 }
}

@MainActor private func grid(_ p: Panel, _ e: EditorModel, _ id: UUID) {
    guard case .grid(let g)? = e.sketch[id]?.definition else { return }
    func number(_ s: String, _ v: Double, _ set: @escaping (Double) -> Void) {
        p.field(s, AxesLayoutFormat.format(v, decimals: 4), live: true) { if let v = e.gridNumber($0) { set(v) } }
    }
    p.section(g.hasAxes ? "坐标轴" : "网格")
    p.number("横向格数", Double(g.columns), 1...40, step: 1, limits: 1...Double(GridSpec.maxCells), decimals: 0) { e.setGridCells(id, columns: Int($0)) }
    p.number("纵向格数", Double(g.rows), 1...40, step: 1, limits: 1...Double(GridSpec.maxCells), decimals: 0) { e.setGridCells(id, rows: Int($0)) }
    number("格宽", g.cell.x) { v in e.editGrid(id, "格子大小") { $0.cell.x = v } }
    number("格高", g.cell.y) { v in e.editGrid(id, "格子大小") { $0.cell.y = v } }
    if g.hasAxes { p.toggle("同时画网格", g.showGrid) { v in e.editGrid(id) { $0.showGrid = v } } }
    if g.showGrid {
        p.number("粗线间隔", Double(g.major), 0...20, step: 1, limits: 0...50, decimals: 0) { v in e.editGrid(id, "粗线间隔") { $0.major = Int(v) } }
        p.caption("每隔几格画一条粗线，0 是没有粗线")
    }
    if g.hasAxes {
        p.section("刻度和文字")
        p.toggle("箭头", e.axesBinding(id, \.showArrows, fallback: true))
        p.toggle("刻度", e.axesBinding(id, \.showTicks, fallback: true))
        p.toggle("刻度数字", e.axesBinding(id, \.showNumbers, fallback: true))
        p.toggle("原点标注", e.axesBinding(id, \.showOrigin, fallback: true))
        let xl = e.axesBinding(id, \.xLabel, fallback: "x"), yl = e.axesBinding(id, \.yLabel, fallback: "y")
        p.formula("$x$ 轴名称", xl.wrappedValue, placeholder: "LaTeX") { xl.wrappedValue = $0 }
        p.formula("$y$ 轴名称", yl.wrappedValue, placeholder: "LaTeX") { yl.wrappedValue = $0 }
        if AxisText.allCases.contains(where: { g.axes[style: $0].offset != .zero }) { p.button("文字回到默认位置") { e.resetAxisTexts(id) } }
    }
    p.section("位置")
    number(g.hasAxes ? "原点 $x$" : "左下角 $x$", g.origin.x) { v in e.editGrid(id, "移动网格") { $0.origin.x = v } }
    number(g.hasAxes ? "原点 $y$" : "左下角 $y$", g.origin.y) { v in e.editGrid(id, "移动网格") { $0.origin.y = v } }
    p.buttons([("对齐到格子", { e.alignGrid(id) }), ("画面居中", { e.centerGrid(id) })])
    p.section("样式")
    let c = e.binding(\.style.color, fallback: RGBA.gray, action: "颜色")
    p.color("颜色", c.wrappedValue) { c.wrappedValue = $0 }
    p.lineWidth(e, axes: true)
    p.picker(g.hasAxes ? "网格线型" : "线型", [("实线", DashStyle.solid), ("虚线", .dashed), ("点线", .dotted)], e.binding(\.style.dash, fallback: .solid, action: "线型", coalesce: false), segmented: true)
    p.button("新建的都用这个样子", tip: "以后用这个工具放的，大小和样式都和这一个一样") { e.rememberGrid(id) }
}

@MainActor private func axes(_ p: Panel, _ e: EditorModel, _ id: UUID) {
    guard case .axes(let s)? = e.sketch[id]?.definition else { return }
    p.section("坐标轴")
    p.toggle("$x$ 轴", e.axesBinding(id, \.showXAxis, fallback: true))
    p.toggle("$y$ 轴", e.axesBinding(id, \.showYAxis, fallback: true))
    p.toggle("箭头", e.axesBinding(id, \.showArrows, fallback: true))
    if s.polar {
        let r = e.axesBinding(id, \.xMax, fallback: 5)
        p.field("极坐标网格半径", AxesLayoutFormat.format(r.wrappedValue)) { if let v = Double($0), v > 0, v.isFinite { r.wrappedValue = v } }
        p.caption("同心圆画到这个半径，角度标在最外圈外面；平移、缩放时不变。")
    } else {
        for a in 0...1 {
            let finite = a == 0 ? s.xFinite : s.yFinite, lo = a == 0 ? s.xMin : s.yMin, hi = a == 0 ? s.xMax : s.yMax
            p.picker(a == 0 ? "$x$ 轴延伸" : "$y$ 轴延伸", ["无限", "有限"], finite ? 1 : 0, segmented: true) { e.setAxisFinite(id, axis: a, $0 == 1) }
            if finite {
                p.fields([("从", AxesLayoutFormat.format(lo, decimals: 4), { _ = e.setAxisBound(id, axis: a, upper: false, $0) }),
                          ("到", AxesLayoutFormat.format(hi, decimals: 4), { _ = e.setAxisBound(id, axis: a, upper: true, $0) })])
            }
        }
    }
    p.section("刻度和网格")
    p.toggle("刻度", e.axesBinding(id, \.showTicks, fallback: true))
    p.toggle("刻度数字", e.axesBinding(id, \.showNumbers, fallback: true))
    p.toggle("网格", e.axesBinding(id, \.showGrid, fallback: true))
    p.field(s.polar ? "刻度间距" : "$x$ 轴间距", AxisStep.fieldText(s.tickStep, s.tickText), placeholder: "自动") { _ = e.setAxisStep(id, axis: 0, $0) }
    if !s.polar {
        p.field("$y$ 轴间距", AxisStep.fieldText(s.yTickStep, s.yTickText), placeholder: "自动") { _ = e.setAxisStep(id, axis: 1, $0) }
    }
    p.toggle("极坐标网格（同心圆 + 射线）", e.axesBinding(id, \.polar, fallback: false))
    p.section("文字")
    p.toggle("原点标注", e.axesBinding(id, \.showOrigin, fallback: true))
    let ol = e.axesBinding(id, \.originLabel, fallback: "O")
    if s.showOrigin { p.formula("原点写成", ol.wrappedValue, placeholder: "LaTeX") { ol.wrappedValue = $0 } }
    let xl = e.axesBinding(id, \.xLabel, fallback: "x"), yl = e.axesBinding(id, \.yLabel, fallback: "y")
    p.formula("$x$ 轴名称", xl.wrappedValue, placeholder: "LaTeX") { xl.wrappedValue = $0 }
    p.formula("$y$ 轴名称", yl.wrappedValue, placeholder: "LaTeX") { yl.wrappedValue = $0 }
    if AxisText.allCases.contains(where: { s[style: $0].offset != .zero }) { p.button("文字回到默认位置") { e.resetAxisTexts(id) } }
    p.caption("画布上的这三个字可以直接拖动，双击改字和字号。")
    p.section("样式")
    p.color("颜色", e.sketch[id]?.style.color ?? .gray) { c in e.edit([id], action: "颜色", coalesce: true) { $0.style.color = c } }
    p.lineWidth(e, axes: true)
}

@MainActor private func angle(_ p: Panel, _ e: EditorModel, _ o: GeoObject) {
    p.section("角标记")
    p.toggle("显示角度值", o.label.visible && (o.label.text ?? "").contains("{{")) { e.setAngleValueShown(o.id, $0) }
    p.picker("弧数", [("1", 1), ("2", 2), ("3", 3)], e.styleBinding(\.marks, fallback: 1, action: "弧数", stroke: true, coalesce: false), segmented: true)
    var r = 20.0
    if case .angleMark(_, _, _, let x) = o.definition { r = x }
    p.number("大小", r, 8...60, step: 1, limits: 4...200, decimals: 0) { v in
        e.edit([o.id], action: "角标记大小", coalesce: true) { if case .angleMark(let a, let b, let c, _) = $0.definition { $0.definition = .angleMark(a: a, vertex: b, c: c, radius: v) } }
    }
    p.picker("90° 时", [("跟随设置", Bool?.none), ("直角符号", Bool?.some(true)), ("圆弧", Bool?.some(false))],
             e.binding(\.style.rightAngle, fallback: nil, action: "直角符号", coalesce: false), segmented: true)
    p.caption("跟随设置：设置 → 标签里的“90° 的角自动画直角符号”（默认画）。")
}

@MainActor private func slider(_ p: Panel, _ e: EditorModel, _ o: GeoObject) {
    guard let f = SliderFields(o.definition) else { return }
    p.section("滑块 \(o.name)")
    p.number("当前值", e.sliderBinding(o.id, \.value, action: "调整滑块"), min(f.min, f.max)...max(f.min, f.max) + (f.min == f.max ? 1 : 0), step: f.step > 0 ? f.step : 0.01, limits: f.min...max(f.min, f.max), decimals: 4)
    func num(_ kp: WritableKeyPath<SliderFields, Double>, _ a: String) -> (String, (String) -> Void) {
        let b = e.sliderBinding(o.id, kp, action: a)
        return (AxesLayoutFormat.format(b.wrappedValue), { if let v = Double($0), v.isFinite { b.wrappedValue = v } })
    }
    let a = num(\.min, "滑块范围"), b = num(\.max, "滑块范围"), c = num(\.step, "滑块步长")
    p.fields([("最小", a.0, a.1), ("最大", b.0, b.1)], live: false)
    p.field("步长（0 为连续）", c.0, c.1)
    animation(p, e, o)
    p.caption("在函数、方程、旋转角、位似比里写 \(o.name)，或在文本里写 {{\(o.name)}}，都会随滑块变化。")
}

@MainActor private func button(_ p: Panel, _ e: EditorModel, _ o: GeoObject) {
    guard case .button(let spec) = o.definition else { return }
    let enabled = spec.isEnabled(in: e.sketch)
    p.section("操作按钮")
    p.text("动作", spec.action.kindTitle)
    p.caption(spec.action.summary)
    switch spec.action {
    case .toggle:
        p.field("标题", spec.title, live: true, placeholder: "留空用默认，如“辅助线”") { v in
            e.editButton(o.id, action: "按钮标题", coalesce: true) { $0.title = v }
        }
        p.field("隐藏时标题", spec.altTitle, live: true, placeholder: "可选（留空自动加前缀）") { v in
            e.editButton(o.id, action: "按钮标题", coalesce: true) { $0.altTitle = v }
        }
        p.caption("只填标题（如“辅助线”）会自动加“显示 / 隐藏”前缀；两个都填则分别显示。")
    case .animate:
        p.field("标题", spec.title, live: true, placeholder: "留空用默认（开始）") { v in
            e.editButton(o.id, action: "按钮标题", coalesce: true) { $0.title = v }
        }
        p.field("播放中标题", spec.altTitle, live: true, placeholder: "可选（留空自动变“停止”）") { v in
            e.editButton(o.id, action: "按钮标题", coalesce: true) { $0.altTitle = v }
        }
    case .move(_, _, let duration, let returnToOrigin):
        p.field("标题", spec.title, live: true, placeholder: "留空用默认") { v in
            e.editButton(o.id, action: "按钮标题", coalesce: true) { $0.title = v }
        }
        if returnToOrigin {
            p.field("复原时标题", spec.altTitle, live: true, placeholder: "可选") { v in
                e.editButton(o.id, action: "按钮标题", coalesce: true) { $0.altTitle = v }
            }
        }
        p.number("移动时长", duration, 0.1...5, step: 0.1, limits: 0...30, unit: " 秒", decimals: 1) { v in
            e.editButton(o.id, action: "移动时长", coalesce: true) { s in
                if case .move(let pt, let tgt, _, let ret) = s.action {
                    s.action = .move(point: pt, target: tgt, duration: max(0, v), returnToOrigin: ret)
                }
            }
        }
        p.toggle("再点一次回到原位", returnToOrigin) { v in
            e.editButton(o.id, action: "回到原位", coalesce: false) { s in
                if case .move(let pt, let tgt, let d, _) = s.action {
                    s.action = .move(point: pt, target: tgt, duration: d, returnToOrigin: v)
                }
            }
        }
    case .series(_, let simultaneous):
        p.field("标题", spec.title, live: true, placeholder: "留空用默认（系列演示）") { v in
            e.editButton(o.id, action: "按钮标题", coalesce: true) { $0.title = v }
        }
        p.picker("执行方式", ["依次", "同时"], simultaneous ? 1 : 0, segmented: true) { i in
            e.editButton(o.id, action: "系列执行方式", coalesce: false) { s in
                if case .series(let bs, _) = s.action {
                    s.action = .series(buttons: bs, simultaneous: i == 1)
                }
            }
        }
    }
    p.number("字号", e.binding(\.label.fontSize, fallback: 16, action: "按钮字号"), 10...36, step: 1, limits: 9...72, decimals: 0)
    p.button("点击测试", disabled: !enabled) { e.triggerButton(o.id) }

    p.section("目标")
    func showList(_ ids: [UUID], numbered: Bool) {
        let valid = ids.compactMap { e.sketch[$0] }
        if valid.isEmpty {
            p.caption("没有目标，按钮已失效（显示为灰色）。")
            return
        }
        for (idx, t) in valid.enumerated() {
            let prefix = numbered ? "\(idx + 1). " : ""
            p.item("\(prefix)\(t.name)　\(e.sketch.describe(t))", "移除", hover: t.id) { e.removeButtonTarget(o.id, targetID: t.id) }
        }
    }
    switch spec.action {
    case .toggle(let targets), .animate(let targets):
        showList(targets, numbered: false)
    case .series(let buttons, _):
        showList(buttons, numbered: true)
    case .move(let pt, let tgt, _, _):
        for (label, tid) in [("移动的点", pt), ("目标点", tgt)] {
            if let tid, let t = e.sketch[tid] {
                p.item("\(label)：\(t.name)", "移除", hover: tid) { e.removeButtonTarget(o.id, targetID: tid) }
            } else {
                p.text(label, "已删除")
            }
        }
        if !enabled { p.caption("目标缺失或起点不是自由点，按钮已失效（显示为灰色）。") }
    }
}

@MainActor private func iteration(_ p: Panel, _ e: EditorModel, _ o: GeoObject) {
    guard case .iteration(let spec) = o.definition else { return }
    let ig: IterationGeom? = {
        if case .iterationCopies(let g)? = e.geometry[o.id] { return g }
        return nil
    }()
    func stepDepth(_ delta: Int) {
        let base: Int
        if let n = Int(spec.depth.trimmingCharacters(in: .whitespacesAndNewlines)) {
            base = n
        } else if let ex = try? ExprParser.parse(spec.depth),
                  let v = try? ex.evaluate(e.evalContext), v.isFinite {
            base = Int(floor(v + 1e-9))
        } else {
            base = 3
        }
        let next = min(IterationSpec.maxDepth, max(0, base + delta))
        e.editIteration(o.id, action: "迭代深度", coalesce: true) { $0.depth = "\(next)" }
    }
    p.section("迭代")
    p.field("深度", spec.depth, live: true, placeholder: "数字或滑块名") { text in
        guard e.iterationDepthError(text) == nil else { return }
        e.editIteration(o.id, action: "迭代深度", coalesce: true) {
            $0.depth = text.trimmingCharacters(in: .whitespacesAndNewlines)
        }
    }
    var quickBtns: [(String, () -> Void)] = [
        ("−", { stepDepth(-1) }),
        ("+", { stepDepth(1) }),
    ]
    for sName in e.solved.variables.keys.sorted().prefix(4) {
        quickBtns.append((sName, { e.editIteration(o.id, action: "迭代深度") { $0.depth = sName } }))
    }
    p.buttons(quickBtns)
    p.toggle("只显示最后一层", spec.onlyLast) { v in
        e.editIteration(o.id, action: "只显示最后一层") { $0.onlyLast = v }
    }
    p.toggle("副本里也画点", spec.showPoints) { v in
        e.editIteration(o.id, action: "副本里也画点") { $0.showPoints = v }
    }
    if let ig {
        let countText = spec.onlyLast
            ? "\(ig.visibleCopies.count) 份（第 \(ig.actualDepth) 层）"
            : "\(ig.copies.count) 份（\(ig.actualDepth) 层）"
        p.text("当前份数", countText)
        if let notice = ig.truncationNotice {
            p.warn(notice)
        }
    } else {
        p.warn("当前深度或对应关系无效。")
    }
    p.caption("深度可填数字（0～\(IterationSpec.maxDepth)）或滑块名字，拖动滑块时层数自动更新。")

    p.section("对应（\(spec.maps.count) 组）")
    for (idx, group) in spec.maps.enumerated() {
        let label = (spec.maps.count > 1 ? "\(idx + 1). " : "") + e.iterationMapSummary(group)
        if spec.maps.count > 1 {
            p.item(label, "删除") {
                e.editIteration(o.id, action: "删除迭代对应") { s in
                    if s.maps.count > 1, s.maps.indices.contains(idx) { s.maps.remove(at: idx) }
                }
            }
        } else {
            p.text("对应", label)
        }
    }
}

@MainActor private func sequence(_ p: Panel, _ e: EditorModel, _ o: GeoObject) {
    guard case .sequence(let spec) = o.definition else { return }
    let seq: SequenceGeom? = {
        if case .sequence(let g)? = e.geometry[o.id] { return g }
        return nil
    }()
    func evaluates(_ text: String) -> Bool {
        let t = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !t.isEmpty, let ex = try? ExprParser.parse(t),
              let v = try? ex.evaluate(e.evalContext), v.isFinite else { return false }
        return true
    }
    let order = spec.recursiveOrder(name: o.name)
    let styles = SequenceSpec.PlotStyle.available(for: spec.mode, order: order)
    let effStyle = spec.effectiveStyle(name: o.name)
    let sym = SequenceSpec.baseSymbol(o.name)
    p.section("数列")
    p.picker("画法", styles.map(\.title), styles.firstIndex(of: effStyle) ?? 0, segmented: true) { i in
        e.editSequence(o.id, action: "数列画法") { $0.plotStyle = styles[i] }
    }
    p.field("项数 $N$", spec.count, live: true, placeholder: "数字或滑块名") { text in
        let t = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard evaluates(t) else { return }
        e.editSequence(o.id, action: "数列项数", coalesce: true) { $0.count = t }
    }
    let sliders = e.solved.variables.keys.sorted().prefix(4)
    if !sliders.isEmpty {
        p.buttons(sliders.map { name in
            (name, { e.editSequence(o.id, action: "数列项数") { $0.count = name } })
        }, label: "滑块")
    }
    if effStyle != .cobweb {
        p.toggle("显示前 $n$ 项和 $S_n$", spec.showPartialSums) { v in
            e.editSequence(o.id, action: "显示前 n 项和") { $0.showPartialSums = v }
        }
    }
    p.caption(effStyle.about)
    p.toggle("图上标注", spec.showNotes) { v in e.editSequence(o.id, action: "图上标注") { $0.showNotes = v } }
    p.button("编辑坐标轴…", tip: "改范围、刻度、原点和轴名") { e.editAxes() }
    p.toggle("极限带", spec.showLimit) { v in
        e.editSequence(o.id, action: "极限带") { s in
            s.showLimit = v
            if v && s.limitExpr.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { s.limitExpr = "0" }
            if v && s.epsExpr.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { s.epsExpr = "0.1" }
        }
    }
    if spec.showLimit {
        p.fields([
            ("极限 $L$", spec.limitExpr, { text in
                let t = text.trimmingCharacters(in: .whitespacesAndNewlines)
                guard evaluates(t) else { return }
                e.editSequence(o.id, action: "极限值 L", coalesce: true) { $0.limitExpr = t }
            }),
            ("$\\varepsilon$", spec.epsExpr, { text in
                let t = text.trimmingCharacters(in: .whitespacesAndNewlines)
                guard let ex = try? ExprParser.parse(t),
                      let v = try? ex.evaluate(e.evalContext), v.isFinite, v > 0 else { return }
                e.editSequence(o.id, action: "容差 ε", coalesce: true) { $0.epsExpr = t }
            }),
        ])
    }
    if let seq {
        let items = seq.previewItems(limit: 5, decimals: 4)
        if !items.isEmpty {
            p.section("前 \(items.count) 项")
            p.text("$\(sym)_n$", items.map(\.value).joined(separator: "，"))
            if spec.showPartialSums && effStyle != .cobweb { p.text("$S_n$", items.map(\.sum).joined(separator: "，")) }
        }
        if let band = seq.limitBand {
            p.text("$N_0$", band.n0.map { "第 \($0) 项起落入带内" } ?? "前 $N$ 项里还没有全部落进带子")
        }
        if let notice = seq.truncationNotice { p.warn(notice) }
    } else {
        p.warn("当前数列定义无效或无法求值。")
    }
    p.caption("在文本标注中可写 {{\(o.name)(5)}} 取第 5 项，写 {{S_\(o.name)(5)}} 取前 5 项和。")
}

@MainActor private func solid(_ p: Panel, _ e: EditorModel, _ id: UUID) {
    guard case .solid(let spec)? = e.sketch[id]?.definition else { return }
    func s(_ t: String, _ kp: WritableKeyPath<SolidSpec, Double>, _ r: ClosedRange<Double>, step: Double = 0.5, limits: ClosedRange<Double> = 0.05...1000, unit: String = "") {
        p.number(t, e.solidBinding(id, kp, fallback: r.lowerBound), r, step: step, limits: limits, unit: unit)
    }
    p.section(spec.kind.title)
    switch spec.kind {
    case .cuboid:
        if spec.base == nil { s("长", \.width, 0.5...10); s("宽", \.depth, 0.5...10) }
        s("高", \.height, 0.5...10)
    case .prism, .pyramid:
        let n = e.solidBinding(id, \.sides, fallback: 4)
        p.number("底面边数", Double(spec.sides), 3...12, step: 1, decimals: 0) { n.wrappedValue = Int($0.rounded()) }
        if spec.base == nil { s("底面半径", \.radius, 0.5...6) }
        s("高", \.height, 0.5...10)
        if spec.kind == .pyramid {
            let names = e.solidBaseNames(id)
            let feet = SolidBuilder.feet(spec).prefix(spec.clampedSides + 1).enumerated().map { i, f in (i > 0 && i <= names.count ? names[i - 1] : f.name, f.at) }
            let i = feet.firstIndex { $0.1.distance(to: spec.shift) < 1e-6 }
            p.picker("顶点在正上方", feet.map(\.0) + (i == nil ? ["其他"] : []), i ?? feet.count) { k in if feet.indices.contains(k) { e.editSolid(id, action: "棱锥的顶点") { $0.shift = feet[k].1 } } }
        }
    case .cylinder, .cone: s("半径", \.radius, 0.3...6); s("高", \.height, 0.5...10)
    case .frustum: s("下底半径", \.radius, 0.3...6); s("上底半径", \.topRadius, 0.1...6); s("高", \.height, 0.5...10)
    case .sphere: s("半径", \.radius, 0.3...6)
    }
    p.toggle("保形（拖动只改大小）", e.solidBinding(id, \.keepShape, fallback: false, action: "保形"))
    let opt = e.reshapeOptions(id)
    if !opt.isEmpty { p.menu("快速变形", opt.map { o in (o.title, { e.reshapeSolid(id, o.shape, action: "变形") }) }) }
    p.button("在三维画板中打开", tip: "变成能转动的三维图形；顶点、棱上的点、连线、截面都带过去，这里的图不变") { e.openSolidInSpace(id) }
    p.section("投影")
    s("纵深角度", \.angle, 0...90, step: 5, limits: 0...90, unit: "°")
    s("纵深比例", \.ratio, 0.1...1, step: 0.05, limits: 0.05...1)
    p.buttons([("斜二测（45°，1/2）", { e.editSolid(id, action: "投影") { $0.angle = 45; $0.ratio = 0.5 } }), ("正视俯视", { e.editSolid(id, action: "投影") { $0.angle = 90; $0.ratio = 0.35 } })])
    p.toggle("被挡住的线画成虚线", e.solidBinding(id, \.dashHidden, fallback: true))
    p.caption("拖顶点或小方块改形状，拖棱平移。顶点是独立的点，可以直接连线、取中点、作垂线。")
}

@MainActor private func extra(_ p: Panel, _ e: EditorModel, _ o: GeoObject) {
    let tip = "可以写表达式（\\sqrt{7}、e、\\pi）或滑块名字，输入后立即生效。"
    switch o.definition {
    case .arc(let c, let a, let b, let sector):
        p.section("圆弧")
        p.toggle("画成扇形", sector) { v in
            e.edit([o.id], action: "扇形") { x in x.definition = .arc(center: c, start: a, end: b, sector: v); if v && x.style.fillOpacity == 0 { x.style.fillOpacity = 0.15 } }
        }
    case .transformed(_, let t, _):
        switch t {
        case .rotate(_, let v): p.section(t.title); p.field("角度（°）", v, live: true) { e.editTransformValue(o.id, $0) }; p.caption(tip)
        case .matrix(let m): p.section(t.title); matrixFields(p, { if case .transformed(_, .matrix(let now), _)? = e.sketch[o.id]?.definition { return now }; return m }) { e.editMatrix(o.id, $0) }; p.caption("同一次变换得到的像一起改。" + tip)
        case .dilate(_, let v): p.section(t.title); p.field("位似比", v, live: true) { e.editTransformValue(o.id, $0) }; p.caption(tip)
        default: break
        }
    case .region(_, _, let a, let b):
        p.section("区域范围")
        p.fields([("$x$ 从", a, { e.editRegionBounds(o.id, a: $0, b: b) }), ("到", b, { e.editRegionBounds(o.id, a: a, b: $0) })])
        p.caption(tip)
    case .circleRadius(_, let r):
        p.section("半径"); p.field("$r=$", r, live: true) { e.editRadius(o.id, $0) }; p.caption(tip)
    case .lineThrough(_, _, .segment):
        if let c = e.fixedLengthCircle(of: o), case .circleRadius(_, let r)? = e.sketch[c]?.definition {
            p.section("定长线段"); p.field("长度", r, live: true) { e.editRadius(c, $0) }; p.caption("拖动终点可以绕起点转动，长度不变。" + tip)
        }
    case .solidSurfacePoint(let sid, let a, let t):
        let rim = t <= 0 || t >= 1
        p.section(rim ? "圆周上的点" : "母线上的点")
        p.number("方位角", (a * 180 / .pi).truncatingRemainder(dividingBy: 360), 0...360, step: 15, limits: -720...720, unit: "°", decimals: 1) { v in
            e.edit([o.id], action: "方位角", coalesce: true) { $0.definition = .solidSurfacePoint(solid: sid, angle: v * .pi / 180, t: t) }
        }
        p.caption("方位角从正右方开始逆时针计（0° 在右，90° 在后，270° 在前）。拖动时沿圆周移动。")
        if !rim { p.caption("高度比例 0 在下底面、1 在上底面（圆锥为顶点）。三个点取相同的高度比例，截面就平行于底面。"); p.number("高度比例", t, 0...1, step: 0.05, decimals: 3) { v in e.edit([o.id], action: "高度比例", coalesce: true) { $0.definition = .solidSurfacePoint(solid: sid, angle: a, t: min(0.999, max(0.001, v))) } } }
    case .locus(let tr, let dr, let n):
        p.section("轨迹")
        p.number("采样点数", Double(n), 50...2000, step: 50, decimals: 0) { v in e.edit([o.id], action: "轨迹采样") { $0.definition = .locus(tracer: tr, driver: dr, samples: Int(v)) } }
    case .ink(let spec):
        p.section("笔迹")
        p.toggle("荧光笔（半透明、加粗）", spec.highlighter) { v in
            e.edit([o.id], action: "笔迹类型", coalesce: false) { x in
                if case .ink(var s) = x.definition { s.highlighter = v; x.definition = .ink(s) }
            }
        }
    default: break
    }
}

extension String {
    /// 短的稳定键
    var hashKey: String { var h: UInt64 = 1469598103934665603; for b in utf8 { h = (h ^ UInt64(b)) &* 1099511628211 }; return String(h, radix: 36) }
}

/// 播放按钮和运动控制台的入口（和 Mac 版的 AnimationControls 一样）；滑块另外可以填动画范围
@MainActor private func animation(_ p: Panel, _ e: EditorModel, _ o: GeoObject) {
    p.buttons([(e.animating.contains(o.id) ? "暂停动画" : "播放动画", { e.toggleAnimation(o.id) }),
               ("运动控制台…", { e.addToMotionConsole([o.id]) })])
    if let f = SliderFields(o.definition) {
        func opt(_ kp: WritableKeyPath<AnimationSpec, Double?>) -> (String, (String) -> Void) {
            let b = e.animationBinding(o.id, kp, action: "动画范围")
            return (b.wrappedValue.map { AxesLayoutFormat.format($0) } ?? "", { t in
                let v = Double(t.trimmingCharacters(in: .whitespaces))
                b.wrappedValue = v.flatMap { $0.isFinite ? $0 : nil }
            })
        }
        let a = opt(\.from), b = opt(\.to)
        p.fields([("动画从（空着为 \(AxesLayoutFormat.format(min(f.min, f.max)))）", a.0, a.1), ("到（空着为 \(AxesLayoutFormat.format(max(f.min, f.max)))）", b.0, b.1)], live: false)
    }
}

@MainActor private func polygonPanel(_ p: Panel, _ e: EditorModel, _ poly: PolygonEdit) {
    let info = poly.info
    p.section("形状")
    let variants = poly.variants.filter { poly.reason($0.shape, in: e.sketch) == nil }
    let reasons = Set(poly.variants.compactMap { poly.reason($0.shape, in: e.sketch) })
    if !variants.isEmpty {
        p.menu(info.shape == .free ? "设为特殊图形" : "设为 · " + info.shape.title, variants.map { variant in
            (variant.title, { e.setShape(poly.id, variant.shape, variant.corner) })
        })
    }
    for why in reasons.sorted() { p.caption("部分图形不可用 · " + why) }
    p.section("边长")
    polygonValues(p, e, poly, angles: false)
    p.section("对象")
}

/// 多边形的边长或内角：显示、改、锁定
@MainActor private func polygonValues(_ p: Panel, _ e: EditorModel, _ poly: PolygonEdit, angles: Bool) {
    let info = poly.info
    let title = angles ? "内角" : "边长"
    p.toggle("显示" + title, angles ? info.showAngles : info.showLengths) { e.showPolygonValues(poly.id, angles: angles, visible: $0) }
    if poly.partiallyShown(angles: angles) {
        p.button("隐藏已标出的" + title) { e.showPolygonValues(poly.id, angles: angles, visible: false) }
    }
    for i in poly.ids.indices {
        let k = angles ? ~i : i, name = "$\(poly.texName(k))$", choices = poly.choices(k, in: e.sketch)
        if let input = e.polygonInput, input.id == poly.id, input.key == k {
            // 正在改的那一个：原地变成输入框
            p.editing(name, input.value, label: poly.name(k), unit: k < 0 ? "°" : "", { e.polygonInput?.value = $0 }, done: { e.commitPolygonEdit() }, cancel: { e.polygonInput = nil })
            if choices.count > 1 {
                p.picker("移动", choices.map { poly.names[$0] }, choices.firstIndex(of: input.moving) ?? 0, segmented: true) { e.polygonInput?.moving = choices[$0] }
            } else if let i = choices.first { p.caption("移动 " + poly.names[i]) }
            p.toggle("改完锁定这个数", input.locked) { e.polygonInput?.locked = $0 }
            if !input.error.isEmpty { p.warn(input.error) }
            p.buttons([("取消", { e.polygonInput = nil }), ("确定", { e.commitPolygonEdit() })])
        } else if choices.isEmpty {
            p.value(name, "$\(poly.tex(k))$", label: poly.name(k), why: poly.disabledReason(k))
        } else {
            p.value(name, "$\(poly.tex(k))$", label: poly.name(k), text: poly.text(k), locked: poly.lock(k) != nil, edit: { e.beginPolygonEdit(poly, k) }, lock: { e.togglePolygonLock(poly, k) })
        }
    }
}
