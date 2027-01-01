import SwiftUI
import AppKit
import GeoKernel

/// 盖在属性上面的页，从顶栏的按钮打开
enum SidePage {
    case help, assistant

    var title: String { self == .help ? "说明" : "AI 助手" }
    var icon: String { self == .help ? "questionmark.circle" : "sparkles" }
}

/// 说明、AI 助手这一页：标题、关闭按钮和内容（二维、三维画板共用）
struct SidePageView<Content: View>: View {
    let page: SidePage
    @ObservedObject var assistant: Assistant
    let close: () -> Void
    @ViewBuilder let content: Content

    var body: some View {
        HStack {
            Label(page.title, systemImage: page.icon).font(.headline)
            Spacer()
            if page == .assistant, !assistant.items.isEmpty {
                Button { assistant.clear() } label: { Image(systemName: "square.and.pencil") }
                    .buttonStyle(.borderless)
                    .help("新对话")
            }
            Button(action: close) { Image(systemName: "xmark.circle.fill").foregroundStyle(.secondary) }
                .buttonStyle(.borderless)
                .help("关闭\(page.title)")
        }
        .padding(.horizontal, 12)
        .frame(height: 44)
        Divider()
        // 最小高度定成 0：面板刚打开时宽度还没定，多行文字按极窄的宽度量出来会很高，
        // 不压住的话窗口会被撑到比屏幕还高
        Group { content }
            .frame(minHeight: 0, maxHeight: .infinity)
    }
}

struct InspectorView: View {
    @ObservedObject var editor: EditorModel
    @ObservedObject var assistant: Assistant
    @Binding var tab: Int
    @Binding var page: SidePage?

    var body: some View {
        VStack(spacing: 0) {
            if let page {
                SidePageView(page: page, assistant: assistant, close: { self.page = nil }) {
                    switch page {
                    case .help: HelpView(editor: editor)
                    case .assistant: AssistantView(editor: editor, assistant: assistant)
                    }
                }
            } else {
                SidebarHeader(title: editor.sidebarTitle, tab: $tab)
                if tab == 1 {
                    TemplateLibraryView(editor: editor)
                } else {
                    PropertiesView(editor: editor, openTemplates: { tab = 1 })
                }
            }
        }
    }
}

/// 右栏最上面：选中了什么；在模板页时是返回按钮（二维、三维共用）
struct SidebarHeader: View {
    let title: String
    @Binding var tab: Int

    var body: some View {
        HStack(spacing: 6) {
            if tab == 1 {
                Button { tab = 0 } label: { Image(systemName: "chevron.left").frame(width: 22, height: 22).contentShape(Rectangle()) }
                    .buttonStyle(.borderless).help("返回").accessibilityLabel("返回")
                Text("模板").font(.headline)
            } else {
                Text(title).font(.headline).lineLimit(1)
            }
            Spacer()
        }
        .padding(.horizontal, 14).frame(height: 42)
        Divider()
    }
}

/// 右栏里“模板”那一行：点了换到模板页
struct TemplatesRow: View {
    let open: () -> Void
    var body: some View {
        Button(action: open) {
            HStack {
                Text("模板")
                Spacer()
                Text("点一下放进画板").foregroundStyle(.secondary)
                Image(systemName: "chevron.right").font(.caption).foregroundStyle(.secondary)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}

/// 右栏里不常用的一组：平时收着，右边写一句现在是什么样；开没开都记得
struct SidebarFold<Content: View>: View {
    let id: SidebarFolds.ID, title: String
    var summary = ""
    @ObservedObject private var folds = SidebarFolds.shared
    @ViewBuilder let content: Content

    init(_ id: SidebarFolds.ID, _ title: String, summary: String = "", @ViewBuilder content: () -> Content) {
        self.id = id; self.title = title; self.summary = summary; self.content = content()
    }

    var body: some View {
        DisclosureGroup(isExpanded: Binding(get: { folds.isOpen(id) }, set: { folds.set(id, $0) })) {
            content
        } label: {
            HStack {
                Text(title)
                Spacer()
                if !folds.isOpen(id) { Text(summary).foregroundStyle(.secondary).lineLimit(1) }
            }
            .contentShape(Rectangle())
            .onTapGesture { folds.toggle(id) }
        }
    }
}

// MARK: - 属性

struct PropertiesView: View {
    @ObservedObject var editor: EditorModel
    /// 换到模板页（iPad 上模板是单独一页，不用这一行）
    var openTemplates: (() -> Void)?
    @State private var askTemplateName = false

    var body: some View {
        let objs = editor.selectedObjects
        Form {
            if objs.isEmpty {
                if editor.tool == .ink {
                    InkToolSection(editor: editor)
                }
                if editor.tool.isCustom { CustomToolSection(editor: editor) }
                if editor.tool == .polygon || editor.tool == .regularPolygon, editor.sketch.look == nil { PolygonToolSection() }
                if editor.tool != .ink { BoardStyleSection(editor: editor) }
                BackgroundSection(editor: editor)
                if editor.hasLabels { LabelSizeSection(editor: editor) }
                if let openTemplates { Section { TemplatesRow(open: openTemplates) } }
            } else {
                if objs.count == 1, let obj = objs.first {
                    if obj.kind == .polygon, let poly = PolygonEdit(editor.sketch, obj.id, editor.geometry) {
                        PolygonSection(editor: editor, poly: poly)
                    }
                    if obj.kind != .polygon { ObjectSection(editor: editor, obj: obj) }
                    if obj.kind == .solid { SolidSection(editor: editor, id: obj.id) }
                    if obj.kind == .angle { AngleSection(editor: editor, obj: obj) }
                    if obj.kind == .slider { SliderSection(editor: editor, obj: obj) }
                    if obj.kind == .button { ButtonSection(editor: editor, obj: obj) }
                    if obj.kind == .iteration { IterationSection(editor: editor, obj: obj) }
                    if obj.kind == .sequence { SequenceSection(editor: editor, obj: obj) }
                    ExtraDefinitionSection(editor: editor, obj: obj)
                    if obj.kind == .image { ImageSection(editor: editor, id: obj.id) }
                }
                if let axes = objs.first(where: { $0.kind == .axes }), objs.count == 1 {
                    AxesSection(editor: editor, id: axes.id)
                } else if objs.count == 1, objs[0].kind == .grid {
                    GridSection(editor: editor, id: objs[0].id)
                } else {
                    if objs.contains(where: { $0.kind != .image && $0.kind != .iteration }) { StyleSection(editor: editor, objs: objs) }
                }
                if objs.count == 1, objs[0].kind == .polygon { ObjectSection(editor: editor, obj: objs[0]) }
                Section {
                    if objs.count == 1, objs[0].kind == .polygon, let poly = PolygonEdit(editor.sketch, objs[0].id, editor.geometry) {
                        SidebarFold(.angles, "内角", summary: "\(poly.ids.count) 个") { PolygonValues(editor: editor, poly: poly, angles: true) }
                    }
                    if labeled(objs) { LabelFold(editor: editor, objs: objs) }
                    if objs.count == 1 { MeasureFold(editor: editor, obj: objs[0], extra: nil) }
                    else if let d = editor.twoPointDistance { MeasureFold(editor: editor, obj: nil, extra: d) }
                    RelativesFold(editor: editor)
                    if objs.count == 1, objs[0].kind == .point { MotionFold(editor: editor, obj: objs[0]) }
                    SidebarFold(.state, "隐藏、锁定", summary: editor.stateSummary) {
                    Toggle("隐藏", isOn: editor.binding(\.hidden, fallback: false, action: "隐藏", coalesce: false))
                    if objs.contains(where: { $0.hidden && $0.showWhen?.off != true }) {
                        Text("隐藏的对象不显示、也不能拖动。要临时显示并编辑：显示 → 显示隐藏对象（⇧⌘H）。只想不画点、仍能拖动：在“样式”里关掉“显示圆点”。")
                            .font(.caption).foregroundStyle(.secondary)
                    }
                    ConditionRow(editor: editor).id(editor.selection)
                    if objs.contains(where: { $0.definition.isFree }) {
                        Toggle("锁定位置", isOn: editor.binding(\.locked, fallback: false, action: "锁定", coalesce: false))
                    }
                    }
                }
                Section {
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
}

private struct ObjectSection: View {
    @ObservedObject var editor: EditorModel
    let obj: GeoObject

    var body: some View {
        Section("对象") {
            LabeledContent("类型") { MathText(editor.sketch.describeMath(obj), maxWidth: 190, dim: true) }
            if obj.kind != .axes {
                NameField(editor: editor, object: .init(id: obj.id, name: obj.name)).id("name-\(obj.id)")
            }
            switch obj.definition {
            case .freePoint, .computedPoint:
                CoordinateFields(editor: editor, id: obj.id)
                if case .freePoint = obj.definition { PolarFields(editor: editor, id: obj.id) } else {
                    Button("变为自由点") { editor.detach(obj.id) }
                        .help("停在现在的位置，之后可以自由拖动")
                }
            case .pointOnLine, .pointOnCircle, .pointOnCurve:
                CoordinateFields(editor: editor, id: obj.id)
                Button("变为自由点") { editor.detach(obj.id) }
                    .help("解除附着，之后可以自由拖动")
            case .intersection:
                Button("变为自由点") { editor.detach(obj.id) }
                    .help("解除附着，之后可以自由拖动")
            case .function:
                Button("编辑函数…") { editor.editCurve(obj.id) }
                DerivativeRow(editor: editor, obj: obj)
            case .parametric, .polarCurve, .piecewise, .implicit:
                Button("编辑函数…") { editor.editCurve(obj.id) }
            case .polarPoint(let o, let r, let a):
                LabeledContent("长度") {
                    LiveField(value: r) { editor.editPolarPoint(obj.id, r: $0, angle: nil) }.multilineTextAlignment(.trailing).id("pr-\(obj.id)")
                }
                LabeledContent("方向（°）") {
                    LiveField(value: a) { editor.editPolarPoint(obj.id, r: nil, angle: $0) }.multilineTextAlignment(.trailing).id("pa-\(obj.id)")
                }
                MathText("从 \(o.flatMap { editor.sketch[$0]?.name } ?? "原点") 出发；方向从 $x$ 轴正方向逆时针量。可以写滑块名字或表达式，弧度写成 (pi/6)*180/pi。", size: 10, dim: true)
                    .font(.caption)
            case .conicEquation:
                Button("编辑方程…") { editor.editCurve(obj.id) }
            case .sequence:
                Button("编辑数列…") { editor.editCurve(obj.id) }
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
    @State private var tick = 0

    var body: some View {
        let _ = tick
        HStack {
            MathText("$x$", dim: true)
            LiveField(value: editor.coordinateText(id, axis: 0)) { editor.setCoordinate(id, axis: 0, $0) }
            MathText("$y$", dim: true)
            LiveField(value: editor.coordinateText(id, axis: 1)) { editor.setCoordinate(id, axis: 1, $0) }
        }
        .help("可以写式子。写了滑块或别的点的坐标，如 a+1、2*x(A)，这个点就跟着变")
        .id(id)
        .followsDrag(editor, $tick)
    }
}

/// 按条件显示
private struct ConditionRow: View {
    @ObservedObject var editor: EditorModel
    @State private var problem: String?

    var body: some View {
        LabeledContent("显示条件") {
            LiveField(value: editor.conditionText, prompt: "一直显示") { problem = editor.setCondition($0) }
                .multilineTextAlignment(.trailing)
        }
        .help(EditorModel.conditionHelp)
        if let problem { Text(problem).font(.caption).foregroundStyle(.red) }
        else if editor.selectedObjects.contains(where: { $0.showWhen?.off == true }) {
            Text("条件不成立，现在不显示。").font(.caption).foregroundStyle(.secondary)
        }
    }
}

/// 自由点的极坐标（相对原点）：长度 r、方向 θ（度）
private struct PolarFields: View {
    @ObservedObject var editor: EditorModel
    let id: UUID
    @State private var tick = 0

    private func value(_ s: String) -> Double? {
        guard editor.evaluates(s), let e = try? ExprParser.parse(s) else { return nil }
        return try? e.evaluate(editor.evalContext)
    }

    var body: some View {
        let _ = tick
        let pc = editor.polarCoordinates(of: id)
        HStack {
            MathText("$r$", dim: true)
            LiveField(value: pc.map { AxesLayoutFormat.format($0.r, decimals: 4) } ?? "") { t in
                if let r = value(t), let pc { editor.setPolar(id, r: r, degrees: pc.degrees) }
            }
            MathText(#"$\theta$（°）"#, dim: true)
            LiveField(value: pc.map { AxesLayoutFormat.format($0.degrees, decimals: 3) } ?? "") { t in
                if let d = value(t), let pc { editor.setPolar(id, r: pc.r, degrees: d) }
            }
        }
        .help("极坐标：到原点的距离 r，方向 θ（从 x 轴正方向逆时针，度）")
        .id("polar-\(id)")
        .followsDrag(editor, $tick)
    }
}

/// 圆的半径
private struct RadiusField: View {
    @ObservedObject var editor: EditorModel
    let id: UUID
    @State private var tick = 0

    var body: some View {
        let _ = tick
        HStack {
            MathText("$r=$")
            if case .circleRadius(_, let r)? = editor.sketch[id]?.definition { LiveField(value: r) { editor.editRadius(id, $0) } }
        }
        .id(id)
        .followsDrag(editor, $tick)
    }
}

extension View {
    /// 拖动时面板停着不刷新，这里面的数自己跟着画布走，每秒最多 15 次（body 里要读一下 tick）
    func followsDrag(_ editor: EditorModel, _ tick: Binding<Int>) -> some View { modifier(FollowsDrag(editor: editor, tick: tick)) }
}
private struct FollowsDrag: ViewModifier {
    let editor: EditorModel
    @Binding var tick: Int
    @State private var last = Date.distantPast
    func body(content: Content) -> some View {
        content.onReceive(editor.canvasChanged) {
            guard editor.isDragging, Date().timeIntervalSince(last) >= 1.0 / 15 else { return }
            last = Date(); tick &+= 1
        }
    }
}

/// 输入后立即生效的输入框：内容能算出值就应用（半截的输入不应用）；没有聚焦时跟随外部变化（拖动、撤销）
struct LiveField: View {
    let value: String
    let prompt: String
    let apply: (String) -> Void
    @State private var text = ""
    @FocusState private var focused: Bool

    init(value: String, prompt: String = "", apply: @escaping (String) -> Void) {
        self.value = value
        self.prompt = prompt
        self.apply = apply
    }

    var body: some View {
        TextField("", text: $text, prompt: prompt.isEmpty ? nil : Text(prompt))
            .font(.system(.body, design: .monospaced))
            .focused($focused)
            .onAppear { text = value }
            .onChange(of: value) { _, v in if !focused { text = v } }
            .onChange(of: text) { _, t in if focused && t != value { apply(t) } }
            .onChange(of: focused) { _, f in if !f { text = value } }
            .onSubmit { apply(text) }
    }
}

/// 有标注可调的
private func labeled(_ objs: [GeoObject]) -> Bool {
    objs.contains { ![.text, .axes, .grid, .solid, .slider, .image, .ink, .button, .iteration].contains($0.kind) }
}

private struct LabelFold: View {
    @ObservedObject var editor: EditorModel
    let objs: [GeoObject]

    var body: some View {
        SidebarFold(.label, "标注", summary: editor.labelSummary) {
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

struct LineWidthField: View {
    @ObservedObject var editor: EditorModel
    var axes = false
    @ObservedObject private var settings = SettingsStore.shared

    var body: some View {
        let field = editor.lineWidthField(axes: axes)
        NumberField(title: "线宽", value: field.value, range: field.range, step: field.step,
                    limits: field.limits, unit: field.unit.rawValue, decimals: field.unit.decimals, preservePrecision: field.unit != .pt)
            .id(settings.value.lineWidthUnit)
    }
}

private struct StyleSection: View {
    @ObservedObject var editor: EditorModel
    let objs: [GeoObject]

    var body: some View {
        let kinds = Set(objs.map(\.kind))
        let dots = kinds.contains(.point) && objs.allSatisfy { $0.kind != .point || $0.style.showDot }
        Section("样式") {
            let color = editor.styleBinding(\.color, fallback: RGBA.ink, action: "颜色", stroke: false)
            ColorField(kinds.contains(.polygon) ? "颜色（含边）" : "颜色", color: color)
            if !kinds.isDisjoint(with: [.line, .circle, .polygon, .function, .sequence, .solid, .angle, .conic, .arc, .locus, .ink, .grid]) {
                LineWidthField(editor: editor)
            }
            if !kinds.isDisjoint(with: [.line, .circle, .polygon, .function, .solid, .angle, .conic, .arc, .locus, .grid]) {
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
                            range: 0.5...3, step: 0.1, limits: CreationStyles.arrowSizes)
            }
            if kinds.contains(.point) {
                Toggle("显示圆点", isOn: editor.pointStyleBinding(\.showDot, fallback: true, action: "显示圆点", coalesce: false))
                    .help("关掉后点不画出来，但仍然可以拖动（例如向量的终点）；和“隐藏”不同")
                if dots {
                    NumberField(title: "点大小", value: editor.pointStyleBinding(\.pointSize, fallback: 4, action: "点大小", coalesce: true),
                                range: 1.5...9, step: 0.5, limits: CreationStyles.pointSizes)
                }
            } else if kinds.contains(.sequence) {
                NumberField(title: "点大小", value: editor.binding(\.style.pointSize, fallback: 3.5, action: "点大小"),
                            range: 1.5...9, step: 0.5, limits: CreationStyles.pointSizes)
            }
            if !kinds.isDisjoint(with: [.circle, .polygon, .angle]) {
                NumberField(title: "填充", value: editor.binding(\.style.fillOpacity, fallback: 0, action: "填充"),
                            range: 0...1, step: 0.05)
            }
            if labeled(objs) {
                Toggle(kinds == [.function] ? "把式子标在图上" : "显示标注", isOn: editor.binding(\.label.visible, fallback: true, action: "显示标注", coalesce: false))
            }
            let one = objs.count == 1 ? objs[0].kind : nil
            if dots || !kinds.isDisjoint(with: [.circle, .polygon, .conic, .arc]) || one == .line {
                SidebarFold(.style, "更多样式") {
                    if dots {
                        Toggle("空心点", isOn: editor.pointStyleBinding(\.hollow, fallback: false, action: "空心点", coalesce: false))
                        ColorField("外圈颜色", color: editor.pointStyleBinding(\.pointOutline, fallback: .black, action: "外圈颜色", coalesce: true))
                    }
                    if !kinds.isDisjoint(with: [.circle, .polygon, .conic, .arc]) {
                        Picker("填充样式", selection: editor.binding(\.style.pattern, fallback: .solid, action: "填充样式", coalesce: false)) {
                            ForEach(FillPattern.allCases, id: \.self) { Text($0.title).tag($0) }
                        }
                        .help("斜线、交叉线等适合黑白讲义。图案时“填充”控制线的深浅（0.25 以上为实线）")
                    }
                    if objs.count == 1, let obj = objs.first, obj.kind == .point || obj.kind == .line {
                        let name = obj.kind == .point ? "点" : "线"
                        let defaults = editor.prefs.creationStyles
                        Button("新建的\(name)都用这个样式") { editor.rememberStyle(obj.id) }
                        if (obj.kind == .point ? defaults.point : defaults.line) != nil {
                            Button("恢复新建\(name)的默认样式") { editor.resetStyle(obj.kind) }
                        }
                    }
                    if objs.count == 1, objs[0].kind == .polygon {
                        Button("新建的多边形都用这个样式") { editor.rememberPolygonStyle(objs[0].id) }
                    }
                }
            }
        }
    }
}

private struct ImageSection: View {
    @ObservedObject var editor: EditorModel
    let id: UUID

    var body: some View {
        if case .image(let spec)? = editor.sketch[id]?.definition {
            if let scene = spec.space { SpaceFigureSection(editor: editor, id: id, scene: scene) }
            Section(spec.space == nil ? "图片" : "大小") {
                LabeledContent("宽（高按比例）") {
                    LiveField(value: AxesLayoutFormat.format(spec.width, decimals: 3)) { editor.setImageWidth(id, $0) }
                        .multilineTextAlignment(.trailing)
                        .id("image-\(id)")
                }
                if spec.space == nil {
                    LabeledContent("角度（°）") {
                        LiveField(value: AxesLayoutFormat.format(spec.angle ?? 0, decimals: 3)) { editor.setImageAngle(id, $0) }
                            .multilineTextAlignment(.trailing)
                            .id("image-angle-\(id)")
                    }
                }
                NumberField(title: "不透明度", value: Binding(get: { spec.opacity }, set: { v in
                    guard case .image(var s)? = editor.sketch[id]?.definition else { return }
                    s.opacity = v
                    editor.edit([id], action: "图片不透明度", coalesce: true) { $0.definition = .image(s) }
                }), range: 0...1, step: 0.05)
                if spec.space == nil {
                    if editor.picture != nil { Button("编辑图片…") { editor.openPictureEditor() }.buttonStyle(.bordered) }
                    Text("当背景描图时可以锁定位置：锁定后点不到它，右键单击它可以解锁。").font(.caption).foregroundStyle(.secondary)
                }
            }
        }
    }
}

/// 二维画板里的三维场景：视角、坐标轴；内容要到三维画板里改
private struct SpaceFigureSection: View {
    @ObservedObject var editor: EditorModel
    let id: UUID
    let scene: SpaceScene
    var body: some View {
        Section {
            Picker("视角", selection: Binding(get: { scene.view.preset }, set: { p in
                if let p { editor.updateSpaceFigure(id, "三维场景的视角") { $0.view.apply(p) } }
            })) {
                ForEach(SpaceViewControls.presets, id: \.0) { p in Text(p.1).tag(Optional(p.0)) }
                if scene.view.preset == nil { Text("自由视角").tag(SpaceView.Preset?.none) }
            }
            NumberField(title: "水平转角", value: Binding(get: { scene.view.yaw }, set: { v in
                editor.updateSpaceFigure(id, "三维场景的视角") { $0.view.yaw = v }
            }), range: -180...180, step: 5, unit: "°", decimals: 1)
            NumberField(title: "俯仰角", value: Binding(get: { scene.view.pitch }, set: { v in
                editor.updateSpaceFigure(id, "三维场景的视角") { $0.view.pitch = editor.settings.value.constrainedPitch(v) }
            }), range: editor.settings.value.pitchRange, step: 5, unit: "°", decimals: 1)
            Toggle("显示坐标轴", isOn: Binding(get: { scene.axes.showAxes }, set: { v in
                editor.updateSpaceFigure(id, "坐标轴") { $0.axes.showAxes = v }
            }))
            if case .image(let spec)? = editor.sketch[id]?.definition {
                Picker("跟随三维画板", selection: Binding(get: { spec.follow }, set: { editor.setSpaceFollow(id, $0) })) {
                    Text("图形").tag(ImageSpec.Follow?.some(.figure))
                    Text("图形和视角").tag(ImageSpec.Follow?.some(.all))
                    Text("不跟随").tag(ImageSpec.Follow?.none)
                }
            }
            #if os(macOS)
            Button("在三维画板中打开") { editor.openSpaceFigure?(id) }
            #endif
            Button("转为平面图形") { editor.flattenSpaceFigure(id) }
                .help("像 Photoshop 的栅格化图层：变成普通的点、线、面，可以单独改；不再跟随三维画板")
        } header: {
            Text("三维场景")
        } footer: {
            Text("双击图形，在三维画板里改；两个画板都开着时，这里跟着变。选“不跟随”就固定成现在的样子。“转为平面图形”变成普通的点、线、面，每一处都能单独改，但不能再换视角（可以撤销）。")
                .font(.caption).foregroundStyle(.secondary)
                .multilineTextAlignment(.leading)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
    }
}

/// 父对象、子对象：鼠标移上去在画布上高亮，点一下选中
private struct RelativesFold: View {
    @ObservedObject var editor: EditorModel

    var body: some View {
        let parents = editor.relatives(parents: true), children = editor.relatives(parents: false)
        if !parents.isEmpty || !children.isEmpty {
            SidebarFold(.relatives, "父对象和子对象", summary: "\(parents.count + children.count) 个") {
                row("父对象", parents)
                row("子对象", children)
            }
        }
    }

    @ViewBuilder
    private func row(_ title: String, _ objs: [GeoObject]) -> some View {
        if !objs.isEmpty {
            Text("\(title)（\(objs.count)）").font(.callout).foregroundStyle(.secondary)
            Group {
                ForEach(objs.prefix(30)) { o in
                    Button { editor.selection = [o.id]; editor.hover = nil } label: {
                        HStack {
                            Text(o.name).fontWeight(.medium)
                            MathText(editor.sketch.describeMath(o), maxWidth: 190, dim: true).lineLimit(1)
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

private struct BackgroundSection: View {
    @ObservedObject var editor: EditorModel
    @ObservedObject private var settings = SettingsStore.shared

    var body: some View {
        Section {
            Toggle("坐标轴", isOn: Binding(get: { editor.showsBoardAxes }, set: { editor.setBoardAxes($0) }))
            Toggle("网格", isOn: Binding(get: { editor.showsBoardGrid }, set: { editor.setBoardGrid($0) }))
            if editor.hasVisibleAxes {
                Button("范围、刻度、轴名…") { editor.editAxes() }
            }
            ColorField("底色", color: Binding(get: { editor.sketch.background }, set: { editor.setBackground($0) }), allowsAlpha: false)
                .help("白色在导出时是透明底")
            Toggle("点画圆点", isOn: Binding(get: { editor.showsDots }, set: { editor.setDots($0) }))
                .help("关闭后只留字母；编辑时有个淡色小点，导出和打印没有")
            Toggle("对齐到网格", isOn: $settings.value.alignmentGrid.enabled)
                .help("辅助网格仅供编辑，不会导出。吸附开关在设置中。")
            if settings.value.alignmentGrid.enabled {
                Toggle("显示辅助网格", isOn: $settings.value.alignmentGrid.visible)
                    .help("隐藏后仍可对齐，关闭正交网格对齐可停止吸附")
                NumberField(title: "格距", value: $settings.value.alignmentGrid.spacing,
                            range: AlignmentGrid.adjustmentRange, step: AlignmentGrid.adjustmentStep, limits: AlignmentGrid.spacingRange, decimals: 2)
                if !settings.value.snapGrid { Text("已关闭吸附到网格").font(.caption).foregroundStyle(.secondary) }
            }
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
            Picker(selection: Binding(get: { finite }, set: { editor.setAxisFinite(id, axis: axis, $0) })) {
                Text("无限").tag(false)
                Text("有限").tag(true)
            } label: { MathText(axis == 0 ? "$x$ 轴延伸" : "$y$ 轴延伸") }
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

    private var spec: AxesSpec { if case .axes(let s)? = editor.sketch[id]?.definition { return s }; return AxesSpec() }
    private static let stepHelp = #"可以写式子：\pi/2、113/335、1+\sqrt{2}、\ln 2，刻度照着精确地标；写小数就标小数，空着为自动"#

    var body: some View {
        Section("坐标轴") {
            Toggle(isOn: editor.axesBinding(id, \.showXAxis, fallback: true)) { MathText("$x$ 轴") }
            Toggle(isOn: editor.axesBinding(id, \.showYAxis, fallback: true)) { MathText("$y$ 轴") }
            Toggle("箭头", isOn: editor.axesBinding(id, \.showArrows, fallback: true))
            if isPolar {
                TextField("极坐标网格半径", value: editor.axesBinding(id, \.xMax, fallback: 5), format: .number.precision(.fractionLength(0...3)))
                    .help("同心圆画到这个半径，角度标在最外圈外面；平移、缩放时不变")
            } else {
                AxisRangeRows(editor: editor, id: id, axis: 0)
                AxisRangeRows(editor: editor, id: id, axis: 1)
            }
        }
        Section("刻度和网格") {
            Toggle("刻度", isOn: editor.axesBinding(id, \.showTicks, fallback: true))
            Toggle("刻度数字", isOn: editor.axesBinding(id, \.showNumbers, fallback: true))
            Toggle("网格", isOn: editor.axesBinding(id, \.showGrid, fallback: true))
            LabeledContent {
                LiveField(value: AxisStep.fieldText(spec.tickStep, spec.tickText), prompt: "自动") { editor.setAxisStep(id, axis: 0, $0) }.multilineTextAlignment(.trailing).id("xs-\(id)")
            } label: { MathText(isPolar ? "刻度间距" : "$x$ 轴间距") }
            .help(Self.stepHelp)
            if !isPolar {
                LabeledContent {
                    LiveField(value: AxisStep.fieldText(spec.yTickStep, spec.yTickText), prompt: "自动") { editor.setAxisStep(id, axis: 1, $0) }.multilineTextAlignment(.trailing).id("ys-\(id)")
                } label: { MathText("$y$ 轴间距") }
                .help(Self.stepHelp)
            }
            Toggle("极坐标网格（同心圆 + 射线）", isOn: editor.axesBinding(id, \.polar, fallback: false))
        }
        Section("文字") {
            Toggle("原点标注", isOn: editor.axesBinding(id, \.showOrigin, fallback: true))
            if spec.showOrigin {
                LabeledContent("原点写成") { FormulaField(text: editor.axesBinding(id, \.originLabel, fallback: "O"), placeholder: "LaTeX") }
            }
            LabeledContent { FormulaField(text: editor.axesBinding(id, \.xLabel, fallback: "x"), placeholder: "LaTeX") } label: { MathText("$x$ 轴名称") }
            LabeledContent { FormulaField(text: editor.axesBinding(id, \.yLabel, fallback: "y"), placeholder: "LaTeX") } label: { MathText("$y$ 轴名称") }
            if AxisText.allCases.contains(where: { spec[style: $0].offset != .zero }) {
                Button("文字回到默认位置") { editor.resetAxisTexts(id) }
            }
            Text("画布上的这三个字可以直接拖动，双击改字和字号。").font(.caption).foregroundStyle(.secondary)
        }
        Section("样式") {
            ColorField("颜色", color: Binding(
                get: { editor.sketch[id]?.style.color ?? .gray },
                set: { c in editor.edit([id], action: "颜色", coalesce: true) { $0.style.color = c } }
            ))
            LineWidthField(editor: editor, axes: true)
        }
    }
}

// MARK: - 度量

private struct MeasureFold: View {
    @ObservedObject var editor: EditorModel
    let obj: GeoObject?
    let extra: EditorModel.Measurement?

    var body: some View {
        let items = (obj.map { editor.measurements(for: $0) } ?? []) + (extra.map { [$0] } ?? [])
        if !items.isEmpty {
            SidebarFold(.measure, "测量", summary: items.map(\.title).joined(separator: "、")) {
                ForEach(items) { m in
                    if let ex = m.exact {
                        // 精确值（1/3、e²−1、π/4…）+ 近似值；公式长的单独占一行
                        let latex = ex + m.unit.replacingOccurrences(of: "°", with: "^\\circ")
                        let width = LatexRenderer.shared.item(latex, size: 16, color: .black).size.width + 10
                        let formula = LatexView(latex: latex, fontSize: 16, color: .labelColor).frame(height: width > 90 ? 34 : 30)
                        if width > 90 {
                            VStack(spacing: 2) {
                                HStack { title(m); Spacer(minLength: 4); formula.frame(maxWidth: width) }
                                HStack { Spacer(); approximate(m); add(m) }
                            }
                        } else {
                            HStack { title(m); Spacer(minLength: 4); formula.frame(width: max(width, 24)); approximate(m); add(m) }
                        }
                    } else {
                        HStack {
                            title(m)
                            Spacer(minLength: 4)
                            Text(m.display ?? (AxesLayoutFormat.format(m.value, decimals: 3) + m.unit))
                                .monospacedDigit()
                                .textSelection(.enabled)
                            add(m)
                        }
                    }
                }
            }
        }
    }

    private func title(_ m: EditorModel.Measurement) -> some View { MathText(m.title.count == 1 ? "$\(m.title)$" : m.title).lineLimit(1).fixedSize() }
    private func approximate(_ m: EditorModel.Measurement) -> some View {
        Text("≈" + AxesLayoutFormat.format(m.value, decimals: 3)).font(.caption).foregroundStyle(.secondary).monospacedDigit()
    }
    private func add(_ m: EditorModel.Measurement) -> some View {
        Button { editor.addMeasurementText(m, near: obj) } label: { Image(systemName: "plus.bubble") }
            .buttonStyle(.borderless)
            .help("在画布上添加会随图形实时更新的数值标注")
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
            #if os(macOS)
            Section {
                Button("在三维画板中打开") { editor.openSolidInSpace(id) }
                    .help("变成能转动的三维图形；顶点、棱上的点、连线、截面都带过去，这里的图不变")
            }
            #endif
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

private struct MotionFold: View {
    @ObservedObject var editor: EditorModel
    let obj: GeoObject

    var body: some View {
        SidebarFold(.motion, "运动", summary: editor.traced.contains(obj.id) ? "追踪中" : "") {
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

// MARK: - 其他构造的参数

private struct ExtraDefinitionSection: View {
    @ObservedObject var editor: EditorModel
    let obj: GeoObject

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
            case .matrix(let m): MatrixSection(editor: editor, id: obj.id, spec: m).id(obj.id)
            default:
                EmptyView()
            }
        case .region(_, _, let a, let b):
            Section("区域范围") {
                HStack {
                    MathText("$x$ 从")
                    LiveField(value: a) { editor.editRegionBounds(obj.id, a: $0, b: b) }
                    Text("到")
                    LiveField(value: b) { editor.editRegionBounds(obj.id, a: a, b: $0) }
                }
                .id(obj.id)
                Text(#"可以写表达式（\sqrt{7}、e、\pi）或滑块名字，输入后立即生效。"#).font(.caption).foregroundStyle(.secondary)
            }
        case .circleRadius:
            Section("半径") {
                RadiusField(editor: editor, id: obj.id)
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

private struct PolygonSection: View {
    @ObservedObject var editor: EditorModel
    let poly: PolygonEdit

    var body: some View {
        Section {
            let choices = poly.variants
            Menu(poly.info.shape == .free ? "设为特殊图形" : "设为 · " + poly.info.shape.title) {
                ForEach(choices.indices, id: \.self) { i in
                    let choice = choices[i]
                    let reason = poly.reason(choice.shape, in: editor.sketch)
                    Button(choice.title + (reason.map { "（\($0)）" } ?? "")) {
                        editor.setShape(poly.id, choice.shape, choice.corner)
                    }.disabled(reason != nil)
                }
            }
        }
        Section("边长") { PolygonValues(editor: editor, poly: poly, angles: false) }
    }
}

/// 正在改的那条边、那个角：回车生效，Esc 取消
private struct PolygonEditRow: View {
    @ObservedObject var editor: EditorModel
    let poly: PolygonEdit
    let input: PolygonInput
    @FocusState private var focused: Bool

    var body: some View {
        let k = input.key, choices = poly.choices(k, in: editor.sketch)
        HStack {
            MathText("$\(poly.texName(k))$")
            TextField(poly.name(k), text: Binding(get: { editor.polygonInput?.value ?? "" }, set: { editor.polygonInput?.value = $0 }), prompt: Text("数或式子"))
                .labelsHidden().textFieldStyle(.roundedBorder).multilineTextAlignment(.trailing).focused($focused)
                .onSubmit { editor.commitPolygonEdit() }
                #if os(macOS)
                .onExitCommand { editor.polygonInput = nil }
                #endif
            if k < 0 { Text("°").foregroundStyle(.secondary) }
        }
        .onAppear { DispatchQueue.main.async { focused = true } }
        .onChange(of: k) { _, _ in focused = true }
        if choices.count > 1 {
            Picker("移动", selection: Binding(get: { input.moving }, set: { editor.polygonInput?.moving = $0 })) {
                ForEach(choices, id: \.self) { i in Text(poly.names[i]).tag(i) }
            }.pickerStyle(.segmented)
        } else if let i = choices.first { Text("移动 " + poly.names[i]).font(.caption).foregroundStyle(.secondary) }
        Toggle("改完锁定这个数", isOn: Binding(get: { input.locked }, set: { editor.polygonInput?.locked = $0 }))
        if !input.error.isEmpty { Text(input.error).foregroundStyle(.red) }
        HStack {
            Button("取消") { editor.polygonInput = nil }
            Spacer()
            Button("确定") { editor.commitPolygonEdit() }
        }.buttonStyle(.borderless)
    }
}

/// 多边形的边长或内角：显示、改、锁定
private struct PolygonValues: View {
    @ObservedObject var editor: EditorModel
    let poly: PolygonEdit
    let angles: Bool

    var body: some View {
        let title = angles ? "内角" : "边长"
        Group {
            Toggle("显示" + title, isOn: Binding(get: { angles ? poly.info.showAngles : poly.info.showLengths }, set: {
                editor.showPolygonValues(poly.id, angles: angles, visible: $0)
            }))
            if poly.partiallyShown(angles: angles) {
                Button("隐藏已标出的" + title) { editor.showPolygonValues(poly.id, angles: angles, visible: false) }
            }
            ForEach(poly.ids.indices, id: \.self) { i in
                let key = angles ? ~i : i
                let locked = poly.lock(key) != nil
                if let input = editor.polygonInput, input.id == poly.id, input.key == key {
                    PolygonEditRow(editor: editor, poly: poly, input: input)
                } else {
                    HStack {
                        MathText("$\(poly.texName(key))$")
                        Spacer()
                        if poly.choices(key, in: editor.sketch).isEmpty {
                            MathText("$\(poly.tex(key))$", dim: true)
                            Image(systemName: "info.circle").foregroundStyle(.secondary).help(poly.disabledReason(key)).accessibilityLabel(poly.disabledReason(key))
                        } else {
                            // 像输入框一样：点一下原地改
                            Button { editor.beginPolygonEdit(poly, key) } label: {
                                MathText("$\(poly.tex(key))$").frame(minWidth: 70, minHeight: 20, alignment: .trailing).padding(.horizontal, 7).padding(.vertical, 1)
                                    .background(RoundedRectangle(cornerRadius: 5).fill(Color(nsColor: .textBackgroundColor)))
                                    .overlay(RoundedRectangle(cornerRadius: 5).strokeBorder(Color.secondary.opacity(0.3)))
                                    .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain).help("点一下修改").accessibilityLabel("\(poly.name(key))，\(poly.text(key))，点一下修改")
                            Button { editor.togglePolygonLock(poly, key) } label: {
                                Image(systemName: locked ? "lock.fill" : "lock.open").foregroundStyle(locked ? Color.accentColor : .secondary)
                            }
                            .help(locked ? "已锁定，拖动时保持不变；点一下解锁" : "锁定：拖动时保持这个数").accessibilityLabel(locked ? "解锁" : "锁定")
                        }
                    }.buttonStyle(.borderless)
                }
            }
        }
    }
}
