import SwiftUI
import GeoKernel

/// 选择要插入的立体图形
struct SolidPickerSheet: View {
    @ObservedObject var editor: EditorModel
    let at: Vec2
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("插入立体图形").font(.headline)
            LazyVGrid(columns: Array(repeating: GridItem(.fixed(120), spacing: 10), count: 3), spacing: 10) {
                ForEach(SolidKind.allCases, id: \.self) { kind in
                    Button {
                        editor.insertSolid(kind, at: at)
                        dismiss()
                    } label: {
                        VStack(spacing: 4) {
                            Image(nsImage: Self.thumbnail(kind))
                                .resizable()
                                .aspectRatio(1.2, contentMode: .fit)
                                .background(Color.white)
                                .clipShape(RoundedRectangle(cornerRadius: 6))
                            Text(kind.title).font(.caption)
                        }
                    }
                    .buttonStyle(.plain)
                }
            }
            Text("插入后可在右侧调整尺寸、边数和投影方式；被挡住的棱会自动画成虚线。")
                .font(.caption).foregroundStyle(.secondary)
            HStack {
                Spacer()
                Button("取消", role: .cancel) { dismiss() }.keyboardShortcut(.cancelAction)
            }
        }
        .padding(18)
    }

    @MainActor
    static func thumbnail(_ kind: SolidKind) -> NSImage {
        var s = Sketch()
        var spec = SolidSpec(kind: kind)
        if kind == .cuboid { spec.width = 3; spec.depth = 3; spec.height = 3 }
        s.addSolid(spec)
        return TemplateStore.render(s, size: CGSize(width: 240, height: 200))
    }
}

/// 新建参数滑块
struct SliderSheet: View {
    @ObservedObject var editor: EditorModel
    let at: Vec2
    @Environment(\.dismiss) private var dismiss
    @State private var name = ""
    @State private var lo = -5.0
    @State private var hi = 5.0
    @State private var step = 0.1
    @State private var value = 1.0

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("新建参数滑块").font(.headline)
            Form {
                TextField("名字（变量名）", text: $name)
                if let problem = editor.sliderNameProblem(name) {
                    Text(problem).font(.caption).foregroundStyle(.red)
                }
                TextField("最小值", value: $lo, format: .number)
                TextField("最大值", value: $hi, format: .number)
                TextField("步长", value: $step, format: .number)
                TextField("初始值", value: $value, format: .number)
            }
            .formStyle(.columns)
            Text("名字可以直接用在函数（如 y = a x²）、圆锥曲线方程、旋转角、位似比和动态文本 {{a}} 中。拖动滑块或点“播放”，相关图形会实时变化。")
                .font(.caption).foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            HStack {
                Spacer()
                Button("取消", role: .cancel) { dismiss() }.keyboardShortcut(.cancelAction)
                Button("确定") {
                    editor.insertSlider(at: at, name: name, min: min(lo, hi), max: max(lo, hi),
                                        step: max(0, step), value: min(max(value, min(lo, hi)), max(lo, hi)))
                    dismiss()
                }
                .keyboardShortcut(.defaultAction)
                .disabled(editor.sliderNameProblem(name) != nil || hi == lo)
            }
        }
        .padding(18)
        .frame(width: 380)
        .onAppear { name = editor.defaultSliderName() }
    }
}

/// 旋转角 / 位似比输入
struct TransformParamSheet: View {
    @ObservedObject var editor: EditorModel
    let rotate: Bool
    let sources: [UUID]
    let center: UUID
    @Environment(\.dismiss) private var dismiss
    @State private var text = ""

    private var error: String? {
        guard let e = try? ExprParser.parse(text) else { return "表达式不正确" }
        guard let v = try? e.evaluate(EvalContext(variables: editor.solved.variables)), v.isFinite else { return "无法计算（滑块名字写对了吗？）" }
        if !rotate && v == 0 { return "位似比不能为 0" }
        return nil
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(rotate ? "旋转角度" : "位似比").font(.headline)
            HStack {
                TextField(rotate ? "例如 90、-45、a" : "例如 2、-1/2、k", text: $text)
                    .font(.system(.body, design: .monospaced))
                Text(rotate ? "°（逆时针为正）" : "").foregroundStyle(.secondary)
            }
            if let error { Text(error).font(.caption).foregroundStyle(.red) }
            HStack(spacing: 6) {
                ForEach(rotate ? ["90", "-90", "180", "60", "45"] : ["2", "1/2", "-1", "3"], id: \.self) { v in
                    Button(v) { text = v }.controlSize(.small)
                }
            }
            Text("可以写成滑块的名字或表达式（例如 a、2a+30），之后拖动滑块，像会跟着变。")
                .font(.caption).foregroundStyle(.secondary)
            HStack {
                Spacer()
                Button("取消", role: .cancel) { dismiss() }.keyboardShortcut(.cancelAction)
                Button("确定") {
                    editor.commitTransformParam(rotate: rotate, sources: sources, center: center, value: text)
                    dismiss()
                }
                .keyboardShortcut(.defaultAction)
                .disabled(error != nil)
            }
        }
        .padding(18)
        .frame(width: 360)
        .onAppear { text = rotate ? "90" : "2" }
    }
}
