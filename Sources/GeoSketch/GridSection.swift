import SwiftUI
import GeoKernel

/// 放在画板上的网格、坐标轴的属性
struct GridSection: View {
    @ObservedObject var editor: EditorModel
    let id: UUID

    private var spec: GridSpec { if case .grid(let g)? = editor.sketch[id]?.definition { return g }; return GridSpec(origin: .zero) }

    private func number(_ title: String, _ v: Double, _ set: @escaping (Double) -> Void) -> some View {
        LabeledContent {
            LiveField(value: AxesLayoutFormat.format(v, decimals: 4)) { t in
                if let v = editor.gridNumber(t) { set(v) }
            }
            .multilineTextAlignment(.trailing).id("\(title)-\(id)")
        } label: { MathText(title) }
    }

    var body: some View {
        let g = spec
        Section(g.hasAxes ? "坐标轴" : "网格") {
            Stepper(value: Binding(get: { g.columns }, set: { editor.setGridCells(id, columns: $0) }), in: 1...GridSpec.maxCells) {
                LabeledContent("横向格数", value: "\(g.columns)")
            }
            Stepper(value: Binding(get: { g.rows }, set: { editor.setGridCells(id, rows: $0) }), in: 1...GridSpec.maxCells) {
                LabeledContent("纵向格数", value: "\(g.rows)")
            }
            number("格宽", g.cell.x) { v in editor.editGrid(id, "格子大小") { $0.cell.x = v } }
            number("格高", g.cell.y) { v in editor.editGrid(id, "格子大小") { $0.cell.y = v } }
            if g.hasAxes { Toggle("同时画网格", isOn: Binding(get: { g.showGrid }, set: { v in editor.editGrid(id) { $0.showGrid = v } })) }
            if g.showGrid {
                Stepper(value: Binding(get: { g.major }, set: { v in editor.editGrid(id, "粗线间隔") { $0.major = v } }), in: 0...50) {
                    LabeledContent("粗线间隔", value: g.major == 0 ? "没有粗线" : "每 \(g.major) 格")
                }
            }
        }
        if g.hasAxes {
            Section("刻度和文字") {
                Toggle("箭头", isOn: editor.axesBinding(id, \.showArrows, fallback: true))
                Toggle("刻度", isOn: editor.axesBinding(id, \.showTicks, fallback: true))
                Toggle("刻度数字", isOn: editor.axesBinding(id, \.showNumbers, fallback: true))
                Toggle("原点标注", isOn: editor.axesBinding(id, \.showOrigin, fallback: true))
                LabeledContent { FormulaField(text: editor.axesBinding(id, \.xLabel, fallback: "x"), placeholder: "LaTeX") } label: { MathText("$x$ 轴名称") }
                LabeledContent { FormulaField(text: editor.axesBinding(id, \.yLabel, fallback: "y"), placeholder: "LaTeX") } label: { MathText("$y$ 轴名称") }
                if AxisText.allCases.contains(where: { g.axes[style: $0].offset != .zero }) {
                    Button("文字回到默认位置") { editor.resetAxisTexts(id) }
                }
            }
        }
        Section("位置") {
            number(g.hasAxes ? "原点 $x$" : "左下角 $x$", g.origin.x) { v in editor.editGrid(id, "移动网格") { $0.origin.x = v } }
            number(g.hasAxes ? "原点 $y$" : "左下角 $y$", g.origin.y) { v in editor.editGrid(id, "移动网格") { $0.origin.y = v } }
            HStack {
                Button("对齐到格子") { editor.alignGrid(id) }.help("移到最近的整格上；没有坐标系时移到整数位置")
                Button("画面居中") { editor.centerGrid(id) }
            }
        }
        Section("样式") {
            ColorField("颜色", color: editor.binding(\.style.color, fallback: .gray, action: "颜色"))
            LineWidthField(editor: editor, axes: true)
            Picker(g.hasAxes ? "网格线型" : "线型", selection: editor.binding(\.style.dash, fallback: .solid, action: "线型", coalesce: false)) {
                Text("实线").tag(DashStyle.solid)
                Text("虚线").tag(DashStyle.dashed)
                Text("点线").tag(DashStyle.dotted)
            }
            Button("新建的都用这个样子") { editor.rememberGrid(id) }
                .help("以后用\(g.hasAxes ? "“坐标轴”" : "“网格”")工具放的，大小和样式都和这一个一样")
        }
    }
}

/// 多边形的默认样式：设置里一份，选着多边形工具时属性栏里也显示
struct PolygonDefaults: View {
    @ObservedObject var settings: SettingsStore

    var body: some View {
        ColorField("颜色", color: $settings.value.polygonColor)
        NumberField(title: "填充", value: $settings.value.polygonFill, range: 0...1, step: 0.05)
        NumberField(title: "线宽", value: Binding(get: { settings.value.lineWidthUnit.display(settings.value.polygonWidth) },
                                                set: { settings.value.polygonWidth = settings.value.lineWidthUnit.points($0) }),
                    range: settings.value.lineWidthUnit.display(0...6), step: settings.value.lineWidthUnit.display(0.25), unit: settings.value.lineWidthUnit.rawValue)
        Picker("线型", selection: $settings.value.polygonDash) {
            Text("实线").tag(DashStyle.solid)
            Text("虚线").tag(DashStyle.dashed)
            Text("点线").tag(DashStyle.dotted)
        }
        Picker("填充样式", selection: $settings.value.polygonPattern) {
            ForEach(FillPattern.allCases, id: \.self) { Text($0.title).tag($0) }
        }
        Picker("等长标记", selection: $settings.value.polygonMarks) {
            Text("无").tag(0)
            Text("|").tag(1)
            Text("||").tag(2)
            Text("|||").tag(3)
        }
    }
}

struct PolygonToolSection: View {
    var body: some View {
        Section("新建多边形的样式") {
            PolygonDefaults(settings: .shared)
        }
    }
}

/// 什么都没选中时：画板上全部标签的字号
struct LabelSizeSection: View {
    @ObservedObject var editor: EditorModel

    var body: some View {
        let size = editor.commonLabelSize
        Section("标签") {
            NumberField(title: "全部标签的字号", value: Binding(get: { size }, set: { editor.setAllLabelSizes($0) }), range: 8...48, step: 1, limits: 4...120)
            if size != editor.prefs.labelSize, editor.sketch.look == nil {
                Button("新建的标签也用 \(AxesLayoutFormat.format(size)) 号") { editor.settings.value.labelSize = size }
            }
        }
    }
}
