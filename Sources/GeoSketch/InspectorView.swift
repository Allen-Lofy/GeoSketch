import SwiftUI
import GeoKernel

/// 盖在 属性 / 模板 上面的页，从顶栏的按钮打开
enum SidePage {
    case help, assistant

    var title: String { self == .help ? "说明" : "AI 助手" }
    var icon: String { self == .help ? "questionmark.circle" : "sparkles" }
}

struct InspectorView: View {
    @ObservedObject var editor: EditorModel
    @ObservedObject var assistant: Assistant
    @Binding var tab: Int
    @Binding var page: SidePage?

    var body: some View {
        VStack(spacing: 0) {
            if let page {
                HStack {
                    Label(page.title, systemImage: page.icon).font(.headline)
                    Spacer()
                    if page == .assistant, !assistant.items.isEmpty {
                        Button { assistant.clear() } label: { Image(systemName: "square.and.pencil") }
                            .buttonStyle(.borderless)
                            .help("新对话")
                    }
                    Button { self.page = nil } label: {
                        Image(systemName: "xmark.circle.fill").foregroundStyle(.secondary)
                    }
                    .buttonStyle(.borderless)
                    .help("关闭\(page.title)")
                }
                .padding(.horizontal, 12)
                .frame(height: 44)
                Divider()
                // 最小高度定成 0：面板刚打开时宽度还没定，多行文字按极窄的宽度量出来会很高，
                // 不压住的话窗口会被撑到比屏幕还高
                Group {
                    switch page {
                    case .help: HelpView(editor: editor)
                    case .assistant: AssistantView(editor: editor, assistant: assistant)
                    }
                }
                .frame(minHeight: 0, maxHeight: .infinity)
            } else {
                Picker("", selection: $tab) {
                    Text("属性").tag(0)
                    Text("模板").tag(1)
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .padding(10)
                Divider()
                if tab == 1 {
                    TemplateLibraryView(editor: editor)
                } else {
                    PropertiesView(editor: editor)
                }
            }
        }
    }
}

// MARK: - 属性

struct PropertiesView: View {
    @ObservedObject var editor: EditorModel
    @ObservedObject private var shortcuts = ShortcutStore.shared
    @State private var askTemplateName = false

    var body: some View {
        let objs = editor.selectedObjects
        Form {
            if objs.isEmpty {
                if editor.tool == .ink {
                    InkToolSection(editor: editor)
                }
                BackgroundSection(editor: editor)
                emptyState
            } else {
                if objs.count == 1, let obj = objs.first {
                    ObjectSection(editor: editor, obj: obj)
                    if obj.kind == .solid { SolidSection(editor: editor, id: obj.id) }
                    if obj.kind == .angle { AngleSection(editor: editor, obj: obj) }
                    if obj.kind == .slider { SliderSection(editor: editor, obj: obj) }
                    if obj.kind == .button { ButtonSection(editor: editor, obj: obj) }
                    if obj.kind == .iteration { IterationSection(editor: editor, obj: obj) }
                    if obj.kind == .point { MotionSection(editor: editor, obj: obj) }
                    ExtraDefinitionSection(editor: editor, obj: obj)
                    if obj.kind == .image { ImageSection(editor: editor, id: obj.id) }
                    MeasureSection(editor: editor, obj: obj, extra: nil)
                } else {
                    Section { Text("已选择 \(objs.count) 个对象").foregroundStyle(.secondary) }
                    if let d = editor.twoPointDistance { MeasureSection(editor: editor, obj: nil, extra: d) }
                }
                if let axes = objs.first(where: { $0.kind == .axes }), objs.count == 1 {
                    AxesSection(editor: editor, id: axes.id)
                } else {
                    if objs.contains(where: { ![.text, .axes, .solid, .slider, .image, .ink, .button, .iteration].contains($0.kind) }) {
                        LabelSection(editor: editor, objs: objs)
                    }
                    if objs.contains(where: { $0.kind != .image && $0.kind != .iteration }) { StyleSection(editor: editor, objs: objs) }
                }
                RelativesSection(editor: editor)
                Section {
                    Toggle("隐藏", isOn: editor.binding(\.hidden, fallback: false, action: "隐藏", coalesce: false))
                    if objs.contains(where: { $0.hidden }) {
                        Text("隐藏的对象不显示、也不能拖动。要临时显示并编辑：显示 → 显示隐藏对象（⇧⌘H）。只想不画点、仍能拖动：在“样式”里关掉“显示圆点”。")
                            .font(.caption).foregroundStyle(.secondary)
                    }
                    if objs.contains(where: { $0.definition.isFree }) {
                        Toggle("锁定位置", isOn: editor.binding(\.locked, fallback: false, action: "锁定", coalesce: false))
                    }
                    HStack {
                        Button("存为模板…") { askTemplateName = true }
                        Spacer()
                        Button("删除", role: .destructive) { editor.deleteSelection() }
                    }
                }
            }
        }
        .formStyle(.grouped)
        .sheet(isPresented: $askTemplateName) {
            SaveTemplateSheet(editor: editor, wholeSketch: false)
        }
    }

    private var toolKeys: String {
        let t: [(Tool, String)] = [(.select, "选择"), (.point, "点"), (.segment, "线段"), (.line, "直线"), (.circle, "圆"),
                                   (.polygon, "多边形"), (.midpoint, "中点"), (.intersection, "交点"), (.text, "文本")]
        let parts = t.compactMap { tool, name in shortcuts.combo(tool).map { "\($0.display) \(name)" } }
        return parts.joined(separator: "，") + (parts.isEmpty ? "快捷键在 设置（⌘,）里自定义" : "（可在 ⌘, 设置里改）")
    }

    private var emptyState: some View {
        Section("提示") {
            VStack(alignment: .leading, spacing: 6) {
                Text("未选择对象").font(.headline)
                Group {
                    Text("• 左侧选择工具后在画布上点击作图")
                    Text("• " + toolKeys)
                    Text("• 双击对象编辑 LaTeX 标注，拖动标注可调整位置")
                    Text("• Esc 取消当前构造，Delete 删除所选")
                    Text("• ⌘ 或 ⇧ 单击多选；作图点错了，单击右键退回一步")
                    Text("• 空格 / 右键拖动平移，捏合或 ⌘ / ⌥ + 滚轮缩放，底部划条双击回到 100%")
                    Text("• 不知道某个工具怎么用？点右上角的 ? 看说明")
                    Text("• 工具太多：窗口 → 工作区，只显示常用的工具")
                }
                .font(.callout)
                .foregroundStyle(.secondary)
            }
        }
    }
}

private struct ObjectSection: View {
    @ObservedObject var editor: EditorModel
    let obj: GeoObject

    var body: some View {
        Section("对象") {
            LabeledContent("类型", value: editor.sketch.describe(obj))
            if obj.kind != .axes {
                NameField(editor: editor, object: .init(id: obj.id, name: obj.name)).id("name-\(obj.id)")
            }
            switch obj.definition {
            case .freePoint:
                CoordinateFields(editor: editor, id: obj.id)
                PolarFields(editor: editor, id: obj.id)
            case .pointOnLine, .pointOnCircle, .pointOnCurve:
                CoordinateFields(editor: editor, id: obj.id)
                Button("变为自由点") { editor.detach(obj.id) }
                    .help("解除附着，之后可以自由拖动")
            case .intersection:
                Button("变为自由点") { editor.detach(obj.id) }
                    .help("解除附着，之后可以自由拖动")
            case .function:
                Button("编辑函数…") { editor.curveInput = CurveInput(editing: obj.id) }
                DerivativeRow(editor: editor, obj: obj)
            case .parametric, .polarCurve, .piecewise:
                Button("编辑函数…") { editor.curveInput = CurveInput(editing: obj.id) }
            case .polarPoint(let o, let r, let a):
                LabeledContent("长度") {
                    LiveField(value: r) { editor.editPolarPoint(obj.id, r: $0, angle: nil) }.multilineTextAlignment(.trailing).id("pr-\(obj.id)")
                }
                LabeledContent("方向（°）") {
                    LiveField(value: a) { editor.editPolarPoint(obj.id, r: nil, angle: $0) }.multilineTextAlignment(.trailing).id("pa-\(obj.id)")
                }
                Text("从 \(o.flatMap { editor.sketch[$0]?.name } ?? "原点") 出发；方向从 x 轴正方向逆时针量。可以写滑块名字或表达式，弧度写成 (pi/6)*180/pi。")
                    .font(.caption).foregroundStyle(.secondary)
            case .conicEquation:
                Button("编辑方程…") { editor.curveInput = CurveInput(editing: obj.id) }
            default:
                EmptyView()
            }
            if obj.kind == .text {
                Button("编辑 LaTeX 文本…") { editor.editRequest = LabelEditRequest(target: .object(obj.id)) }
            }
        }
    }
}

/// 点的坐标输入：自由点直接改坐标；线上 / 圆上 / 曲线上的点在所在对象上找对应的点。
/// 可以写表达式（\sqrt{2}、\frac{\pi}{3}），输入后立即生效。
private struct CoordinateFields: View {
    @ObservedObject var editor: EditorModel
    let id: UUID

    private func current(_ axis: Int) -> String {
        guard let p = editor.geometry[id]?.asPoint else { return "" }
        return AxesLayoutFormat.format(axis == 0 ? p.x : p.y, decimals: 4)
    }

    private func apply(_ axis: Int, _ text: String) {
        guard editor.evaluates(text), let e = try? ExprParser.parse(text),
              let v = try? e.evaluate(EvalContext(variables: editor.solved.variables)) else { return }
        if case .freePoint(let x, let y)? = editor.sketch[id]?.definition {
            editor.edit([id], action: "修改坐标", coalesce: true) { o in
                o.definition = axis == 0 ? .freePoint(x: v, y: y) : .freePoint(x: x, y: v)
            }
        } else {
            editor.setPointCoordinate(id, axis: axis, value: v)
        }
    }

    var body: some View {
        HStack {
            Text("x").foregroundStyle(.secondary)
            LiveField(value: current(0)) { apply(0, $0) }
            Text("y").foregroundStyle(.secondary)
            LiveField(value: current(1)) { apply(1, $0) }
        }
        .id(id)
    }
}

/// 自由点的极坐标（相对原点）：长度 r、方向 θ（度）
private struct PolarFields: View {
    @ObservedObject var editor: EditorModel
    let id: UUID

    private func value(_ s: String) -> Double? {
        guard editor.evaluates(s), let e = try? ExprParser.parse(s) else { return nil }
        return try? e.evaluate(EvalContext(variables: editor.solved.variables))
    }

    var body: some View {
        let pc = editor.polarCoordinates(of: id)
        HStack {
            Text("r").foregroundStyle(.secondary)
            LiveField(value: pc.map { AxesLayoutFormat.format($0.r, decimals: 4) } ?? "") { t in
                if let r = value(t), let pc { editor.setPolar(id, r: r, degrees: pc.degrees) }
            }
            Text("θ°").foregroundStyle(.secondary)
            LiveField(value: pc.map { AxesLayoutFormat.format($0.degrees, decimals: 3) } ?? "") { t in
                if let d = value(t), let pc { editor.setPolar(id, r: pc.r, degrees: d) }
            }
        }
        .help("极坐标：到原点的距离 r，方向 θ（从 x 轴正方向逆时针，度）")
        .id("polar-\(id)")
    }
}

/// 输入后立即生效的输入框：内容能算出值就应用（半截的输入不应用）；没有聚焦时跟随外部变化（拖动、撤销）
struct LiveField: View {
    let value: String
    let apply: (String) -> Void
    @State private var text = ""
    @FocusState private var focused: Bool

    init(value: String, apply: @escaping (String) -> Void) {
        self.value = value
        self.apply = apply
    }

    var body: some View {
        TextField("", text: $text)
            .font(.system(.body, design: .monospaced))
            .focused($focused)
            .onAppear { text = value }
            .onChange(of: value) { _, v in if !focused { text = v } }
            .onChange(of: text) { _, t in if focused && t != value { apply(t) } }
            .onChange(of: focused) { _, f in if !f { text = value } }
            .onSubmit { apply(text) }
    }
}

private struct LabelSection: View {
    @ObservedObject var editor: EditorModel
    let objs: [GeoObject]

    var body: some View {
        Section("LaTeX 标注") {
            Toggle("显示标注", isOn: editor.binding(\.label.visible, fallback: true, action: "显示标注", coalesce: false))
            if objs.count == 1, let obj = objs.first {
                HStack {
                    LatexView(latex: obj.labelLatex, fontSize: 18, color: (obj.label.color ?? SketchRenderer.labelDefault).nsColor)
                        .frame(height: 34)
                        .frame(maxWidth: .infinity)
                        .background(Color.white)
                        .clipShape(RoundedRectangle(cornerRadius: 5))
                    Button("编辑…") { editor.editRequest = LabelEditRequest(target: .object(obj.id)) }
                }
            }
            NumberField(title: "字号", value: editor.binding(\.label.fontSize, fallback: 16, action: "标注字号"),
                        range: 8...48, step: 1, limits: 4...120, decimals: 0)
            ColorField("标注颜色", color: Binding(
                get: { objs.first?.label.color ?? SketchRenderer.labelDefault },
                set: { c in editor.edit(editor.selection, action: "标注颜色", coalesce: true) { $0.label.color = c } }
            ))
            Toggle("自动避让", isOn: editor.binding(\.label.auto, fallback: false, action: "标注自动避让", coalesce: false))
                .help("自动避开图形和其他标注；手动拖动标注后会关掉")
        }
    }
}

private struct StyleSection: View {
    @ObservedObject var editor: EditorModel
    let objs: [GeoObject]

    var body: some View {
        let kinds = Set(objs.map(\.kind))
        Section("样式") {
            let color = editor.styleBinding(\.color, fallback: RGBA.ink, action: "颜色", stroke: false)
            ColorField(kinds.contains(.polygon) ? "颜色（含边）" : "颜色", color: color)
            if !kinds.isDisjoint(with: [.line, .circle, .polygon, .function, .solid, .angle, .conic, .arc, .locus, .ink]) {
                NumberField(title: "线宽", value: editor.styleBinding(\.lineWidth, fallback: 1.5, action: "线宽", stroke: true),
                            range: 0...6, step: 0.25, limits: 0...20)
            }
            if !kinds.isDisjoint(with: [.line, .circle, .polygon, .function, .solid, .angle, .conic, .arc, .locus]) {
                Picker("线型", selection: editor.styleBinding(\.dash, fallback: .solid, action: "线型", stroke: true, coalesce: false)) {
                    Text("实线").tag(DashStyle.solid)
                    Text("虚线").tag(DashStyle.dashed)
                    Text("点线").tag(DashStyle.dotted)
                }
            }
            if kinds.contains(.line) || kinds.contains(.polygon) {
                Picker("等长标记", selection: editor.styleBinding(\.marks, fallback: 0, action: "等长标记", stroke: true, coalesce: false)) {
                    Text("无").tag(0)
                    Text("|").tag(1)
                    Text("||").tag(2)
                    Text("|||").tag(3)
                }
            }
            if objs.contains(where: { if case .lineThrough(_, _, .vector) = $0.definition { return true }; return false }) {
                NumberField(title: "箭头大小", value: editor.binding(\.style.arrowSize, fallback: 1, action: "箭头大小"),
                            range: 0.5...3, step: 0.1, limits: 0.2...6)
            }
            if kinds.contains(.point) {
                Toggle("显示圆点", isOn: editor.binding(\.style.showDot, fallback: true, action: "显示圆点", coalesce: false))
                    .help("关掉后点不画出来，但仍然可以拖动（例如向量的终点）；和“隐藏”不同")
                if objs.allSatisfy({ $0.style.showDot }) {
                    NumberField(title: "点大小", value: editor.binding(\.style.pointSize, fallback: 4, action: "点大小"),
                                range: 1.5...9, step: 0.5, limits: 0.5...30)
                }
            }
            if !kinds.isDisjoint(with: [.circle, .polygon, .angle]) {
                NumberField(title: "填充", value: editor.binding(\.style.fillOpacity, fallback: 0, action: "填充"),
                            range: 0...1, step: 0.05)
            }
            if !kinds.isDisjoint(with: [.circle, .polygon, .conic, .arc]) {
                Picker("填充样式", selection: editor.binding(\.style.pattern, fallback: .solid, action: "填充样式", coalesce: false)) {
                    ForEach(FillPattern.allCases, id: \.self) { Text($0.title).tag($0) }
                }
                .help("斜线、交叉线等适合黑白讲义。图案时“填充”控制线的深浅（0.25 以上为实线）")
            }
        }
    }
}

private struct ImageSection: View {
    @ObservedObject var editor: EditorModel
    let id: UUID

    var body: some View {
        if case .image(let spec)? = editor.sketch[id]?.definition {
            Section("图片") {
                LabeledContent("宽（高按比例）") {
                    LiveField(value: AxesLayoutFormat.format(spec.width, decimals: 3)) { editor.setImageWidth(id, $0) }
                        .multilineTextAlignment(.trailing)
                        .id("image-\(id)")
                }
                NumberField(title: "不透明度", value: Binding(get: { spec.opacity }, set: { v in
                    guard case .image(var s)? = editor.sketch[id]?.definition else { return }
                    s.opacity = v
                    editor.edit([id], action: "图片不透明度", coalesce: true) { $0.definition = .image(s) }
                }), range: 0...1, step: 0.05)
                Text("当背景描图时可以锁定位置：锁定后点不到它，右键单击它可以解锁。").font(.caption).foregroundStyle(.secondary)
            }
        }
    }
}

/// 父对象、子对象：鼠标移上去在画布上高亮，点一下选中
private struct RelativesSection: View {
    @ObservedObject var editor: EditorModel

    var body: some View {
        let parents = editor.relatives(parents: true), children = editor.relatives(parents: false)
        if !parents.isEmpty || !children.isEmpty {
            Section("父子对象") {
                row("父对象", parents)
                row("子对象", children)
            }
        }
    }

    @ViewBuilder
    private func row(_ title: String, _ objs: [GeoObject]) -> some View {
        if !objs.isEmpty {
            DisclosureGroup("\(title)（\(objs.count)）") {
                ForEach(objs.prefix(30)) { o in
                    Button { editor.selection = [o.id]; editor.hover = nil } label: {
                        HStack {
                            Text(o.name).fontWeight(.medium)
                            Text(editor.sketch.describe(o)).foregroundStyle(.secondary).lineLimit(1)
                            Spacer()
                        }
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .onHover { on in
                        if on { editor.hover = o.id } else if editor.hover == o.id { editor.hover = nil }
                    }
                }
                if objs.count > 1 {
                    Button("全部选中") { editor.run(title == "父对象" ? EditorCommand.selectParents : .selectChildren) }
                }
            }
        }
    }
}

private struct InkToolSection: View {
    @ObservedObject var editor: EditorModel
    @ObservedObject private var settings = SettingsStore.shared

    var body: some View {
        Section("笔") {
            Picker("模式", selection: $settings.value.inkMode) {
                ForEach(InkMode.allCases) { Text($0.title).tag($0) }
            }
            .pickerStyle(.segmented)
            if settings.value.inkMode != .eraser {
                HStack(spacing: 6) {
                    ForEach(InkColors.presets, id: \.name) { item in
                        let active = settings.value.currentInkColor == item.color
                        Button { settings.value.currentInkColor = item.color } label: {
                            Circle()
                                .fill(Color(nsColor: item.color.nsColor))
                                .frame(width: 20, height: 20)
                                .overlay(Circle().strokeBorder(active ? Color.accentColor : Color.primary.opacity(0.25), lineWidth: active ? 2.5 : 1))
                        }
                        .buttonStyle(.plain)
                        .help(item.name)
                    }
                    Spacer(minLength: 0)
                }
                ColorField("颜色", color: $settings.value.currentInkColor, allowsAlpha: false)
                Picker("粗细", selection: $settings.value.inkWidth) {
                    ForEach(InkWidth.allCases) { Text($0.title).tag($0) }
                }
                .pickerStyle(.segmented)
            } else {
                Text("拖过笔迹即可整笔删除；一次拖动算一步撤销。")
                    .font(.caption).foregroundStyle(.secondary)
            }
            if editor.hasInk {
                Toggle("显示手写批注", isOn: Binding(get: { editor.showInk }, set: { _ in editor.toggleShowInk() }))
                Button("清除所有手写批注", role: .destructive) { editor.clearAllInk() }
            }
        }
    }
}

private struct BackgroundSection: View {
    @ObservedObject var editor: EditorModel

    var body: some View {
        Section("画布") {
            ColorField("底色", color: Binding(get: { editor.sketch.background }, set: { editor.setBackground($0) }), allowsAlpha: false)
                .help("白色在导出时是透明底")
        }
    }
}

/// 一条轴的范围：无限 / 有限，有限时填两端
private struct AxisRangeRows: View {
    @ObservedObject var editor: EditorModel
    let id: UUID
    let axis: Int

    var body: some View {
        if case .axes(let spec)? = editor.sketch[id]?.definition {
            let finite = axis == 0 ? spec.xFinite : spec.yFinite
            let lo = axis == 0 ? spec.xMin : spec.yMin, hi = axis == 0 ? spec.xMax : spec.yMax
            Picker(axis == 0 ? "x 轴延伸" : "y 轴延伸", selection: Binding(get: { finite }, set: { editor.setAxisFinite(id, axis: axis, $0) })) {
                Text("无限").tag(false)
                Text("有限").tag(true)
            }
            .pickerStyle(.segmented)
            if finite {
                HStack {
                    Text("从").foregroundStyle(.secondary)
                    LiveField(value: AxesLayoutFormat.format(lo, decimals: 4)) { editor.setAxisBound(id, axis: axis, upper: false, $0) }
                    Text("到").foregroundStyle(.secondary)
                    LiveField(value: AxesLayoutFormat.format(hi, decimals: 4)) { editor.setAxisBound(id, axis: axis, upper: true, $0) }
                }
            }
        }
    }
}

private struct AxesSection: View {
    @ObservedObject var editor: EditorModel
    let id: UUID
    private var isPolar: Bool { if case .axes(let s)? = editor.sketch[id]?.definition { return s.polar }; return false }

    var body: some View {
        Section("坐标轴") {
            Toggle("x 轴", isOn: editor.axesBinding(id, \.showXAxis, fallback: true))
            Toggle("y 轴", isOn: editor.axesBinding(id, \.showYAxis, fallback: true))
            if isPolar {
                TextField("极坐标网格半径", value: editor.axesBinding(id, \.xMax, fallback: 5), format: .number.precision(.fractionLength(0...3)))
                    .help("同心圆画到这个半径，角度标在最外圈外面；平移、缩放时不变")
            } else {
                AxisRangeRows(editor: editor, id: id, axis: 0)
                AxisRangeRows(editor: editor, id: id, axis: 1)
            }
            Toggle("网格", isOn: editor.axesBinding(id, \.showGrid, fallback: true))
            Toggle("刻度", isOn: editor.axesBinding(id, \.showTicks, fallback: true))
            Toggle("刻度数字", isOn: editor.axesBinding(id, \.showNumbers, fallback: true))
            Toggle("箭头", isOn: editor.axesBinding(id, \.showArrows, fallback: true))
            Toggle("原点标注", isOn: editor.axesBinding(id, \.showOrigin, fallback: true))
            if !isPolar {
                Toggle("横轴按 π 标刻度（π/2、π、3π/2…）", isOn: editor.axesBinding(id, \.xPiTicks, fallback: false))
            }
            Toggle("极坐标网格（同心圆 + 射线）", isOn: editor.axesBinding(id, \.polar, fallback: false))
            TextField("刻度间距（0 为自动）", value: editor.axesBinding(id, \.tickStep, fallback: 0),
                      format: .number.precision(.fractionLength(0...4)))
            LabeledContent("x 轴名称") { FormulaField(text: editor.axesBinding(id, \.xLabel, fallback: "x"), placeholder: "LaTeX") }
            LabeledContent("y 轴名称") { FormulaField(text: editor.axesBinding(id, \.yLabel, fallback: "y"), placeholder: "LaTeX") }
        }
        Section("样式") {
            ColorField("颜色", color: Binding(
                get: { editor.sketch[id]?.style.color ?? .gray },
                set: { c in editor.edit([id], action: "颜色", coalesce: true) { $0.style.color = c } }
            ))
            NumberField(title: "线宽", value: editor.binding(\.style.lineWidth, fallback: 1, action: "线宽"),
                        range: 0.5...4, step: 0.25, limits: 0.25...20)
        }
    }
}

// MARK: - 度量

private struct MeasureSection: View {
    @ObservedObject var editor: EditorModel
    let obj: GeoObject?
    let extra: EditorModel.Measurement?

    var body: some View {
        let items = (obj.map { editor.measurements(for: $0) } ?? []) + (extra.map { [$0] } ?? [])
        if !items.isEmpty {
            Section("测量") {
                ForEach(items) { m in
                    HStack {
                        Text(m.title)
                            .lineLimit(1)
                            .fixedSize()
                        Spacer(minLength: 4)
                        if let ex = m.exact {
                            // 精确值（1/3、e²−1、π/4…）+ 近似值
                            LatexView(latex: ex + m.unit.replacingOccurrences(of: "°", with: "^\\circ"), fontSize: 16, color: .labelColor)
                                .frame(width: 72, height: 30)
                            Text("≈" + AxesLayoutFormat.format(m.value, decimals: 3))
                                .font(.caption)
                                .foregroundStyle(.secondary)
                                .monospacedDigit()
                        } else {
                            Text(m.display ?? (AxesLayoutFormat.format(m.value, decimals: 3) + m.unit))
                                .monospacedDigit()
                                .textSelection(.enabled)
                        }
                        Button {
                            editor.addMeasurementText(m, near: obj)
                        } label: {
                            Image(systemName: "plus.bubble")
                        }
                        .buttonStyle(.borderless)
                        .help("在画布上添加会随图形实时更新的数值标注")
                    }
                }
            }
        }
    }
}

// MARK: - 角标记

private struct AngleSection: View {
    @ObservedObject var editor: EditorModel
    let obj: GeoObject

    var body: some View {
        Section("角标记") {
            Toggle("显示角度值", isOn: Binding(
                get: { obj.label.visible && (obj.label.text ?? "").contains("{{") },
                set: { editor.setAngleValueShown(obj.id, $0) }
            ))
            Picker("弧数", selection: editor.styleBinding(\.marks, fallback: 1, action: "弧数", stroke: true, coalesce: false)) {
                Text("1").tag(1)
                Text("2").tag(2)
                Text("3").tag(3)
            }
            .pickerStyle(.segmented)
            NumberField(title: "大小", value: Binding(
                get: { if case .angleMark(_, _, _, let r) = obj.definition { return r }; return 20 },
                set: { r in
                    editor.edit([obj.id], action: "角标记大小", coalesce: true) { o in
                        if case .angleMark(let a, let v, let c, _) = o.definition {
                            o.definition = .angleMark(a: a, vertex: v, c: c, radius: r)
                        }
                    }
                }
            ), range: 8...60, step: 1, limits: 4...200, decimals: 0)
            Picker("90° 时", selection: editor.binding(\.style.rightAngle, fallback: nil, action: "直角符号", coalesce: false)) {
                Text("跟随设置").tag(Bool?.none)
                Text("画直角符号").tag(Bool?.some(true))
                Text("画圆弧").tag(Bool?.some(false))
            }
            Text("跟随设置：设置 → 标签里的“90° 的角自动画直角符号”（默认画）。").font(.caption).foregroundStyle(.secondary)
        }
    }
}

// MARK: - 立体图形

private struct SolidSection: View {
    @ObservedObject var editor: EditorModel
    let id: UUID

    var body: some View {
        if case .solid(let spec)? = editor.sketch[id]?.definition {
            Section(spec.kind.title) {
                switch spec.kind {
                case .cuboid:
                    if spec.base == nil {
                        slider("长", \.width, 0.5...10)
                        slider("宽", \.depth, 0.5...10)
                    }
                    slider("高", \.height, 0.5...10)
                case .prism, .pyramid:
                    Stepper("底面边数：\(spec.sides)", value: editor.solidBinding(id, \.sides, fallback: 4), in: 3...12)
                    if spec.base == nil { slider("底面半径", \.radius, 0.5...6) }
                    slider("高", \.height, 0.5...10)
                    if spec.kind == .pyramid {
                        let n = spec.clampedSides, names = editor.solidBaseNames(id)
                        let feet = SolidBuilder.feet(spec).prefix(n + 1).enumerated().map { i, f in (i > 0 && i <= names.count ? names[i - 1] : f.name, f.at) }
                        Picker("顶点在正上方", selection: Binding(
                            get: { feet.firstIndex { $0.1.distance(to: spec.shift) < 1e-6 } ?? -1 },
                            set: { i in if feet.indices.contains(i) { editor.editSolid(id, action: "棱锥的顶点") { $0.shift = feet[i].1 } } })) {
                            ForEach(feet.indices, id: \.self) { Text(feet[$0].0).tag($0) }
                            if !feet.contains(where: { $0.1.distance(to: spec.shift) < 1e-6 }) { Text("其他").tag(-1) }
                        }
                    }
                case .cylinder, .cone:
                    slider("半径", \.radius, 0.3...6)
                    slider("高", \.height, 0.5...10)
                case .frustum:
                    slider("下底半径", \.radius, 0.3...6)
                    slider("上底半径", \.topRadius, 0.1...6)
                    slider("高", \.height, 0.5...10)
                case .sphere:
                    slider("半径", \.radius, 0.3...6)
                }
                Toggle("保形（拖动只改大小）", isOn: editor.solidBinding(id, \.keepShape, fallback: false, action: "保形"))
                let options = editor.reshapeOptions(id)
                if !options.isEmpty {
                    Menu("快速变形") {
                        ForEach(options, id: \.title) { o in Button(o.title) { editor.reshapeSolid(id, o.shape, action: "变形") } }
                    }
                }
            }
            Section("投影") {
                slider("纵深角度", \.angle, 0...90, unit: "°")
                slider("纵深比例", \.ratio, 0.1...1)
                HStack {
                    Button("斜二测（45°，1/2）") {
                        editor.editSolid(id, action: "投影") { $0.angle = 45; $0.ratio = 0.5 }
                    }
                    Button("正视俯视") {
                        editor.editSolid(id, action: "投影") { $0.angle = 90; $0.ratio = 0.35 }
                    }
                }
                .controlSize(.small)
                Toggle("被挡住的线画成虚线", isOn: editor.solidBinding(id, \.dashHidden, fallback: true))
                Text("拖顶点或小方块改形状，拖棱平移。顶点是独立的点，可以直接连线、取中点、作垂线。")
                    .font(.caption).foregroundStyle(.secondary)
            }
        }
    }

    /// 长度类参数：滑块按 0.5 停靠，可直接输入任意正数
    private func slider(_ title: String, _ kp: WritableKeyPath<SolidSpec, Double>, _ range: ClosedRange<Double>, unit: String = "") -> some View {
        let b = editor.solidBinding(id, kp, fallback: range.lowerBound)
        if unit == "°" {
            return NumberField(title: title, value: b, range: range, step: 5, limits: 0...90, unit: unit, decimals: 1)
        }
        if kp == \SolidSpec.ratio {
            return NumberField(title: title, value: b, range: range, step: 0.05, limits: 0.05...1)
        }
        return NumberField(title: title, value: b, range: range, step: 0.5, limits: 0.05...1000)
    }
}


// MARK: - 滑块

private struct SliderSection: View {
    @ObservedObject var editor: EditorModel
    let obj: GeoObject

    var body: some View {
        if let f = SliderFields(obj.definition) {
            Section("滑块 \(obj.name)") {
                NumberField(title: "当前值", value: editor.sliderBinding(obj.id, \.value, action: "调整滑块"),
                            range: min(f.min, f.max)...max(f.min, f.max) + (f.min == f.max ? 1 : 0),
                            step: f.step > 0 ? f.step : 0.01, limits: f.min...max(f.min, f.max), decimals: 4)
                HStack {
                    Text("范围")
                    TextField("最小", value: editor.sliderBinding(obj.id, \.min, action: "滑块范围"), format: .number)
                    Text("~")
                    TextField("最大", value: editor.sliderBinding(obj.id, \.max, action: "滑块范围"), format: .number)
                }
                TextField("步长（0 为连续）", value: editor.sliderBinding(obj.id, \.step, action: "滑块步长"), format: .number)
                AnimationControls(editor: editor, obj: obj)
                Text("在函数、方程、旋转角、位似比里写 \(obj.name)，或在文本里写 {{\(obj.name)}}，都会随滑块变化。")
                    .font(.caption).foregroundStyle(.secondary)
            }
        }
    }
}

// MARK: - 动画设置

/// 播放按钮和运动控制台的入口（快慢、方向等都在控制台里设）；滑块另外可以填动画范围
private struct AnimationControls: View {
    @ObservedObject var editor: EditorModel
    let obj: GeoObject

    var body: some View {
        let playing = editor.animating.contains(obj.id)
        HStack {
            Button(playing ? "暂停动画" : "播放动画") { editor.toggleAnimation(obj.id) }
            Button("运动控制台…") { editor.addToMotionConsole([obj.id]) }
                .help("加进画布下方的运动控制台，在那里调快慢、方向、只播一次")
        }
        if let f = SliderFields(obj.definition) {
            HStack {
                Text("动画范围")
                TextField(format(min(f.min, f.max)), value: editor.animationBinding(obj.id, \.from, action: "动画范围"), format: .number)
                Text("~")
                TextField(format(max(f.min, f.max)), value: editor.animationBinding(obj.id, \.to, action: "动画范围"), format: .number)
            }
        }
    }

    private func format(_ v: Double) -> String { AxesLayoutFormat.format(v, decimals: 3) }
}

// MARK: - 点的动画与追踪

private struct MotionSection: View {
    @ObservedObject var editor: EditorModel
    let obj: GeoObject

    var body: some View {
        Section("运动") {
            if editor.canAnimate(obj) { AnimationControls(editor: editor, obj: obj) }
            Toggle("追踪（拖动或动画时留下痕迹）", isOn: Binding(
                get: { editor.traced.contains(obj.id) },
                set: { _ in editor.toggleTrace(obj.id) }
            ))
            if editor.traced.contains(obj.id) {
                Button("清除痕迹") { editor.clearTraces() }
            }
            Text("想得到可导出的轨迹曲线，用“轨迹”工具：先点这个点，再点驱动它的点或滑块。")
                .font(.caption).foregroundStyle(.secondary)
        }
    }
}

// MARK: - 操作按钮

private struct ButtonSection: View {
    @ObservedObject var editor: EditorModel
    let obj: GeoObject

    private func titleBinding(_ alt: Bool) -> Binding<String> {
        Binding(
            get: {
                guard case .button(let s)? = editor.sketch[obj.id]?.definition else { return "" }
                return alt ? s.altTitle : s.title
            },
            set: { v in
                editor.editButton(obj.id, action: "按钮标题", coalesce: true) { s in
                    if alt { s.altTitle = v } else { s.title = v }
                }
            }
        )
    }

    var body: some View {
        if case .button(let spec) = obj.definition {
            let enabled = spec.isEnabled(in: editor.sketch)
            Section("操作按钮") {
                LabeledContent("动作", value: spec.action.kindTitle)
                Text(spec.action.summary)
                    .font(.caption).foregroundStyle(.secondary)

                switch spec.action {
                case .toggle:
                    LabeledContent("标题") {
                        TextField("留空用默认，如“辅助线”", text: titleBinding(false))
                            .multilineTextAlignment(.trailing)
                    }
                    LabeledContent("隐藏时标题") {
                        TextField("可选（留空自动加前缀）", text: titleBinding(true))
                            .multilineTextAlignment(.trailing)
                    }
                    Text("只填标题（如“辅助线”）会自动加“显示 / 隐藏”前缀；两个都填则分别显示。")
                        .font(.caption).foregroundStyle(.secondary)

                case .animate:
                    LabeledContent("标题") {
                        TextField("留空用默认（开始）", text: titleBinding(false))
                            .multilineTextAlignment(.trailing)
                    }
                    LabeledContent("播放中标题") {
                        TextField("可选（留空自动变“停止”）", text: titleBinding(true))
                            .multilineTextAlignment(.trailing)
                    }

                case .move(_, _, let duration, let returnToOrigin):
                    LabeledContent("标题") {
                        TextField("留空用默认", text: titleBinding(false))
                            .multilineTextAlignment(.trailing)
                    }
                    if returnToOrigin {
                        LabeledContent("复原时标题") {
                            TextField("可选", text: titleBinding(true))
                                .multilineTextAlignment(.trailing)
                        }
                    }
                    NumberField(title: "移动时长", value: Binding(
                        get: {
                            if case .button(let s)? = editor.sketch[obj.id]?.definition,
                               case .move(_, _, let d, _) = s.action { return d }
                            return duration
                        },
                        set: { v in
                            editor.editButton(obj.id, action: "移动时长", coalesce: true) { s in
                                if case .move(let p, let t, _, let ret) = s.action {
                                    s.action = .move(point: p, target: t, duration: max(0, v), returnToOrigin: ret)
                                }
                            }
                        }
                    ), range: 0.1...5, step: 0.1, limits: 0...30, unit: " 秒", decimals: 1)
                    Toggle("再点一次回到原位", isOn: Binding(
                        get: { returnToOrigin },
                        set: { v in
                            editor.editButton(obj.id, action: "回到原位", coalesce: false) { s in
                                if case .move(let p, let t, let d, _) = s.action {
                                    s.action = .move(point: p, target: t, duration: d, returnToOrigin: v)
                                }
                            }
                        }
                    ))

                case .series(_, let simultaneous):
                    LabeledContent("标题") {
                        TextField("留空用默认（系列演示）", text: titleBinding(false))
                            .multilineTextAlignment(.trailing)
                    }
                    Picker("执行方式", selection: Binding(
                        get: { simultaneous },
                        set: { v in
                            editor.editButton(obj.id, action: "系列执行方式", coalesce: false) { s in
                                if case .series(let bs, _) = s.action {
                                    s.action = .series(buttons: bs, simultaneous: v)
                                }
                            }
                        }
                    )) {
                        Text("依次").tag(false)
                        Text("同时").tag(true)
                    }
                    .pickerStyle(.segmented)
                }

                NumberField(title: "字号", value: editor.binding(\.label.fontSize, fallback: 16, action: "按钮字号"),
                            range: 10...36, step: 1, limits: 9...72, decimals: 0)

                Button("点击测试") { editor.triggerButton(obj.id) }
                    .disabled(!enabled)
            }

            Section("目标") {
                switch spec.action {
                case .toggle(let targets), .animate(let targets):
                    targetList(targets, numbered: false)
                case .series(let buttons, _):
                    targetList(buttons, numbered: true)
                case .move(let p, let t, _, _):
                    moveTargetRow("移动的点", id: p)
                    moveTargetRow("目标点", id: t)
                    if !enabled {
                        Text("目标缺失或起点不是自由点，按钮已失效（显示为灰色）。")
                            .font(.caption).foregroundStyle(.secondary)
                    }
                }
            }
        }
    }

    @ViewBuilder
    private func targetList(_ ids: [UUID], numbered: Bool) -> some View {
        let valid = ids.compactMap { editor.sketch[$0] }
        if valid.isEmpty {
            Text("没有目标，按钮已失效（显示为灰色）。")
                .font(.caption).foregroundStyle(.secondary)
        } else {
            ForEach(Array(valid.enumerated()), id: \.element.id) { idx, target in
                HStack {
                    if numbered {
                        Text("\(idx + 1).").foregroundStyle(.secondary).monospacedDigit()
                    }
                    Text(target.name).fontWeight(.medium)
                    Text(editor.sketch.describe(target)).foregroundStyle(.secondary).lineLimit(1)
                    Spacer()
                    Button {
                        editor.removeButtonTarget(obj.id, targetID: target.id)
                    } label: {
                        Image(systemName: "xmark.circle.fill").foregroundStyle(.secondary)
                    }
                    .buttonStyle(.borderless)
                    .help("从目标列表移除")
                }
                .contentShape(Rectangle())
                .onHover { on in
                    if on { editor.hover = target.id } else if editor.hover == target.id { editor.hover = nil }
                }
            }
        }
    }

    @ViewBuilder
    private func moveTargetRow(_ label: String, id: UUID?) -> some View {
        if let id, let target = editor.sketch[id] {
            HStack {
                Text(label).foregroundStyle(.secondary)
                Spacer()
                Text(target.name).fontWeight(.medium)
                Button {
                    editor.removeButtonTarget(obj.id, targetID: id)
                } label: {
                    Image(systemName: "xmark.circle.fill").foregroundStyle(.secondary)
                }
                .buttonStyle(.borderless)
                .help("移除")
            }
            .onHover { on in
                if on { editor.hover = id } else if editor.hover == id { editor.hover = nil }
            }
        } else {
            LabeledContent(label, value: "已删除")
                .foregroundStyle(.secondary)
        }
    }
}

// MARK: - 迭代

private struct IterationSection: View {
    @ObservedObject var editor: EditorModel
    let obj: GeoObject

    private func integerDepth(_ s: String) -> Int? {
        Int(s.trimmingCharacters(in: .whitespacesAndNewlines))
    }

    private func stepDepth(_ current: String, delta: Int) {
        let base: Int
        if let n = integerDepth(current) {
            base = n
        } else if let e = try? ExprParser.parse(current),
                  let v = try? e.evaluate(EvalContext(variables: editor.solved.variables)), v.isFinite {
            base = Int(floor(v + 1e-9))
        } else {
            base = 3
        }
        let next = min(IterationSpec.maxDepth, max(0, base + delta))
        editor.editIteration(obj.id, action: "迭代深度", coalesce: true) { $0.depth = "\(next)" }
    }

    var body: some View {
        if case .iteration(let spec) = obj.definition {
            let ig: IterationGeom? = {
                if case .iterationCopies(let g)? = editor.geometry[obj.id] { return g }
                return nil
            }()
            let sliders = editor.solved.variables.keys.sorted()

            Section("迭代") {
                HStack(spacing: 6) {
                    Text("深度")
                    LiveField(value: spec.depth) { text in
                        guard editor.iterationDepthError(text) == nil else { return }
                        editor.editIteration(obj.id, action: "迭代深度", coalesce: true) {
                            $0.depth = text.trimmingCharacters(in: .whitespacesAndNewlines)
                        }
                    }
                    .id("iter-depth-\(obj.id)")
                    Button("−") { stepDepth(spec.depth, delta: -1) }
                        .controlSize(.small)
                        .disabled((integerDepth(spec.depth) ?? 1) <= 0 && integerDepth(spec.depth) != nil)
                    Button("+") { stepDepth(spec.depth, delta: 1) }
                        .controlSize(.small)
                        .disabled((integerDepth(spec.depth) ?? 0) >= IterationSpec.maxDepth && integerDepth(spec.depth) != nil)
                }

                if !sliders.isEmpty {
                    HStack(spacing: 4) {
                        Text("滑块").font(.caption).foregroundStyle(.secondary)
                        ForEach(sliders.prefix(5), id: \.self) { name in
                            Button(name) {
                                editor.editIteration(obj.id, action: "迭代深度") { $0.depth = name }
                            }
                            .controlSize(.mini)
                        }
                    }
                }

                Toggle("只显示最后一层", isOn: Binding(
                    get: { spec.onlyLast },
                    set: { v in editor.editIteration(obj.id, action: "只显示最后一层") { $0.onlyLast = v } }
                ))
                Toggle("副本里也画点", isOn: Binding(
                    get: { spec.showPoints },
                    set: { v in editor.editIteration(obj.id, action: "副本里也画点") { $0.showPoints = v } }
                ))

                if let ig {
                    let countText = spec.onlyLast
                        ? "\(ig.visibleCopies.count) 份（第 \(ig.actualDepth) 层）"
                        : "\(ig.copies.count) 份（\(ig.actualDepth) 层）"
                    LabeledContent("当前份数", value: countText)
                    if let notice = ig.truncationNotice {
                        Text(notice)
                            .font(.caption)
                            .foregroundStyle(.orange)
                    }
                } else {
                    Text("当前深度或对应关系无效。")
                        .font(.caption)
                        .foregroundStyle(.red)
                }

                Text("深度可填数字（0～\(IterationSpec.maxDepth)）或滑块名字，拖动滑块时层数自动更新。")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            Section("对应（\(spec.maps.count) 组）") {
                ForEach(Array(spec.maps.enumerated()), id: \.offset) { idx, group in
                    HStack {
                        if spec.maps.count > 1 {
                            Text("\(idx + 1).").foregroundStyle(.secondary).monospacedDigit()
                        }
                        Text(editor.iterationMapSummary(group))
                            .font(.system(.callout, design: .monospaced))
                            .lineLimit(2)
                        Spacer()
                        if spec.maps.count > 1 {
                            Button {
                                editor.editIteration(obj.id, action: "删除迭代对应") { s in
                                    if s.maps.count > 1, s.maps.indices.contains(idx) {
                                        s.maps.remove(at: idx)
                                    }
                                }
                            } label: {
                                Image(systemName: "xmark.circle.fill").foregroundStyle(.secondary)
                            }
                            .buttonStyle(.borderless)
                            .help("删除这一组对应")
                        }
                    }
                }
            }
        }
    }
}

// MARK: - 其他构造的参数

private struct ExtraDefinitionSection: View {
    @ObservedObject var editor: EditorModel
    let obj: GeoObject
    @State private var valueText = ""
    @State private var valueText2 = ""

    var body: some View {
        switch obj.definition {
        case .arc(let c, let a, let b, let sector):
            Section("圆弧") {
                Toggle("画成扇形", isOn: Binding(get: { sector }, set: { v in
                    editor.edit([obj.id], action: "扇形") { o in
                        o.definition = .arc(center: c, start: a, end: b, sector: v)
                        if v && o.style.fillOpacity == 0 { o.style.fillOpacity = 0.15 }
                    }
                }))
            }
        case .transformed(_, let t, _):
            switch t {
            case .rotate(_, let v), .dilate(_, let v):
                Section(t.title) {
                    HStack {
                        Text(isRotate(t) ? "角度（°）" : "位似比")
                        LiveField(value: v) { editor.editTransformValue(obj.id, $0) }
                    }
                    .id(obj.id)
                    Text("可以写滑块的名字或表达式，输入后立即生效。").font(.caption).foregroundStyle(.secondary)
                }
            default:
                EmptyView()
            }
        case .region(_, _, let a, let b):
            Section("区域范围") {
                HStack {
                    Text("x 从")
                    LiveField(value: a) { editor.editRegionBounds(obj.id, a: $0, b: b) }
                    Text("到")
                    LiveField(value: b) { editor.editRegionBounds(obj.id, a: a, b: $0) }
                }
                .id(obj.id)
                Text(#"可以写表达式（\sqrt{7}、e、\pi）或滑块名字，输入后立即生效。"#).font(.caption).foregroundStyle(.secondary)
            }
        case .circleRadius(_, let r):
            Section("半径") {
                HStack {
                    Text("r =")
                    LiveField(value: r) { editor.editRadius(obj.id, $0) }
                }
                .id(obj.id)
                Text("可以写表达式或滑块名字，输入后立即生效。").font(.caption).foregroundStyle(.secondary)
            }
        case .ink(let spec):
            Section("笔迹") {
                Toggle("荧光笔（半透明、加粗）", isOn: Binding(get: { spec.highlighter }, set: { v in
                    editor.edit([obj.id], action: "笔迹类型", coalesce: false) { o in
                        if case .ink(var s) = o.definition { s.highlighter = v; o.definition = .ink(s) }
                    }
                }))
            }
        case .lineThrough(_, _, .segment):
            if let c = editor.fixedLengthCircle(of: obj), case .circleRadius(_, let r)? = editor.sketch[c]?.definition {
                Section("定长线段") {
                    HStack {
                        Text("长度")
                        LiveField(value: r) { editor.editRadius(c, $0) }
                    }
                    .id(obj.id)
                    Text("拖动终点可以绕起点转动，长度不变。可以写表达式或滑块名字，输入后立即生效。")
                        .font(.caption).foregroundStyle(.secondary)
                }
            }
        case .solidSurfacePoint(let sid, let a, let t):
            let onRim = t <= 0 || t >= 1
            Section(onRim ? "圆周上的点" : "母线上的点") {
                NumberField(title: "方位角", value: Binding(
                    get: { (a * 180 / .pi).truncatingRemainder(dividingBy: 360) },
                    set: { v in editor.edit([obj.id], action: "方位角", coalesce: true) { $0.definition = .solidSurfacePoint(solid: sid, angle: v * .pi / 180, t: t) } }
                ), range: 0...360, step: 15, limits: -720...720, unit: "°", decimals: 1)
                if !onRim {
                    NumberField(title: "高度比例", value: Binding(
                        get: { t },
                        set: { v in editor.edit([obj.id], action: "高度比例", coalesce: true) { $0.definition = .solidSurfacePoint(solid: sid, angle: a, t: min(0.999, max(0.001, v))) } }
                    ), range: 0...1, step: 0.05, decimals: 3)
                }
                Text(onRim
                     ? "方位角从正右方开始逆时针计（0° 在右，90° 在后，270° 在前）。拖动时沿圆周移动。"
                     : "高度比例 0 在下底面、1 在上底面（圆锥为顶点）。三个点取相同的高度比例，截面就平行于底面。")
                    .font(.caption).foregroundStyle(.secondary)
            }
        case .locus(let tr, let dr, let n):
            Section("轨迹") {
                Stepper("采样点数：\(n)", value: Binding(get: { n }, set: { v in
                    editor.edit([obj.id], action: "轨迹采样") { $0.definition = .locus(tracer: tr, driver: dr, samples: v) }
                }), in: 50...2000, step: 50)
            }
        default:
            EmptyView()
        }
    }

    private func isRotate(_ t: TransformSpec) -> Bool { if case .rotate = t { return true }; return false }
}

// MARK: - 导函数

/// 函数图像：显示符号求导的结果，可以一键作出导函数图像
private struct DerivativeRow: View {
    @ObservedObject var editor: EditorModel
    let obj: GeoObject

    var body: some View {
        switch editor.derivative(of: obj.id) {
        case .success(let d):
            VStack(alignment: .leading, spacing: 6) {
                LatexView(latex: "\(obj.name)'(x)=" + d.latex, fontSize: 17, color: .labelColor)
                    .frame(maxWidth: .infinity, minHeight: 40, alignment: .leading)
                Button("作导函数图像") { editor.createDerivative(of: obj.id) }
                    .help("作出导函数的图像，并标注它的表达式")
            }
        case .failure(let e):
            Text(e.description).font(.caption).foregroundStyle(.secondary)
        }
    }
}
