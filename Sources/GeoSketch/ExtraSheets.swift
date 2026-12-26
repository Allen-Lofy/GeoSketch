import SwiftUI
import AppKit
import GeoKernel

/// 选择要插入的立体图形
struct SolidPickerSheet: View {
    @ObservedObject var editor: EditorModel
    let at: Vec2
    @ObservedObject private var settings: SettingsStore
    @Environment(\.dismiss) private var dismiss

    init(editor: EditorModel, at: Vec2) {
        self.editor = editor
        self.at = at
        settings = editor.settings
    }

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
                Toggle("保形（拖动只改大小，不变斜、不变形）", isOn: $settings.value.solidKeepsShape)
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
            MathText("名字可以直接用在函数（如 $y=ax^2$）、圆锥曲线方程、旋转角、位似比和动态文本 {{a}} 中。拖动滑块或点“播放”，相关图形会实时变化。", size: 10, dim: true)
                .font(.caption)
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
    @ObservedObject private var settings = SettingsStore.shared
    @Environment(\.dismiss) private var dismiss
    @State private var text = ""

    private var scaleError: String? {
        guard let e = try? ExprParser.parse(text) else { return "表达式不正确" }
        guard let v = try? e.evaluate(editor.evalContext), v.isFinite else { return "无法计算（滑块、点的名字写对了吗？）" }
        if v == 0 { return "位似比不能为 0" }
        return nil
    }

    var body: some View {
        let input = rotate ? editor.rotationInput(text) : nil
        let error = rotate ? input?.error : scaleError
        let angles = rotate ? editor.rotationAngles : []
        VStack(alignment: .leading, spacing: 12) {
            Text(rotate ? "旋转角度" : "位似比").font(.headline)
            HStack {
                TextField(rotate ? "例如 90、-45、90-ang1" : "例如 2、-1/2、k", text: $text)
                    .font(.system(.body, design: .monospaced))
                Text(rotate ? "°（逆时针为正）" : "").foregroundStyle(.secondary)
            }
            if let error { Text(error).font(.caption).foregroundStyle(.red) }
            else if let preview = input?.preview { Text(preview).font(.caption).foregroundStyle(.secondary) }
            HStack(spacing: 6) {
                ForEach(rotate ? ["90", "-90", "180", "60", "45"] : ["2", "1/2", "-1", "3"], id: \.self) { v in
                    Button(v) { text = v }.controlSize(.small)
                }
            }
            if rotate {
                if !angles.isEmpty {
                    Menu("插入角标记") {
                        ForEach(angles, id: \.name) { angle in
                            Button(angle.title) { text = EditorModel.insertingAngle(angle.name, into: text) }
                        }
                    }
                }
                Toggle("保留原图形", isOn: $settings.value.rotateKeepsOriginal)
                Toggle("标出旋转角", isOn: $settings.value.rotateMarksAngle).disabled(!settings.value.rotateKeepsOriginal)
            }
            Text(rotate ? editor.rotationHint : "可以写成滑块的名字或表达式（例如 a、2a+30），之后拖动滑块，像会跟着变。")
                .font(.caption).foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            HStack {
                if rotate {
                    Button("拖动旋转") {
                        editor.beginDragRotation(sources: sources, center: center)
                        dismiss()
                    }
                    .help("关掉这个面板，在画布上按住拖动来决定角度")
                }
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

/// 二阶矩阵的六个输入框：矩阵、向量按书上的样子排
struct MatrixFields: View {
    @Binding var spec: MatrixSpec
    var width: CGFloat = 62
    /// 属性栏里窄，竖着放
    var stacked = false

    private func cell(_ t: Binding<String>) -> some View {
        TextField("", text: t).font(.system(.body, design: .monospaced)).multilineTextAlignment(.center).textFieldStyle(.roundedBorder).frame(width: width)
    }

    private func bracketed(_ v: some View) -> some View {
        v.padding(.horizontal, 9).padding(.vertical, 5)
            .overlay {
                GeometryReader { g in
                    Path { p in
                        let w = g.size.width, h = g.size.height, k: CGFloat = 5
                        p.addLines([CGPoint(x: k, y: 0), .zero, CGPoint(x: 0, y: h), CGPoint(x: k, y: h)])
                        p.addLines([CGPoint(x: w - k, y: 0), CGPoint(x: w, y: 0), CGPoint(x: w, y: h), CGPoint(x: w - k, y: h)])
                    }
                    .stroke(.primary, lineWidth: 1.2)
                }
            }
    }

    var body: some View {
        let layout = stacked ? AnyLayout(VStackLayout(alignment: .leading, spacing: 10)) : AnyLayout(HStackLayout(spacing: 8))
        layout {
            HStack(spacing: 6) {
                if stacked { Text("矩阵").foregroundStyle(.secondary) }
                bracketed(Grid(horizontalSpacing: 6, verticalSpacing: 6) {
                    GridRow { cell($spec.a); cell($spec.b) }
                    GridRow { cell($spec.c); cell($spec.d) }
                })
            }
            if !stacked { MathText("$(x,\\ y)^{T}\\ +$") }
            HStack(spacing: 6) {
                if stacked { Text("平移").foregroundStyle(.secondary) }
                bracketed(Grid(verticalSpacing: 6) {
                    GridRow { cell($spec.tx) }
                    GridRow { cell($spec.ty) }
                })
            }
        }
        .fixedSize()
    }
}

struct MatrixSheet: View {
    @ObservedObject var editor: EditorModel
    let sources: [UUID]
    @Environment(\.dismiss) private var dismiss
    @State private var spec = MatrixSpec("1", "0", "0", "1")

    var body: some View {
        let error = editor.matrixProblem(spec)
        VStack(alignment: .leading, spacing: 14) {
            Text("矩阵变换").font(.headline)
            MatrixFields(spec: $spec).frame(maxWidth: .infinity)
            Text(error ?? " ").font(.caption).foregroundStyle(.red)
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 100), spacing: 6, alignment: .leading)], alignment: .leading, spacing: 6) {
                ForEach(MatrixSpec.presets, id: \.name) { p in Button(p.name) { spec = p.spec }.controlSize(.small) }
            }
            Text("每一格可以写数、表达式或滑块的名字（例如 cos(t)、k），之后拖动滑块，像会跟着变。圆一般会变成椭圆。")
                .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            HStack {
                Spacer()
                Button("取消", role: .cancel) { dismiss() }.keyboardShortcut(.cancelAction)
                Button("确定") { editor.commitMatrix(spec, sources: sources); dismiss() }
                    .keyboardShortcut(.defaultAction).disabled(error != nil)
            }
        }
        .padding(18)
        .frame(width: 400)
    }
}

/// 属性栏里改已有的像：写对了才生效
struct MatrixSection: View {
    @ObservedObject var editor: EditorModel
    let id: UUID, spec: MatrixSpec
    @State private var draft: MatrixSpec

    init(editor: EditorModel, id: UUID, spec: MatrixSpec) {
        self.editor = editor; self.id = id; self.spec = spec
        _draft = State(initialValue: spec)
    }

    var body: some View {
        Section("矩阵变换") {
            MatrixFields(spec: $draft, stacked: true)
                .onChange(of: draft) { _, m in if m != spec { editor.editMatrix(id, m) } }
                .onChange(of: spec) { _, m in if m != draft, editor.matrixProblem(draft) == nil { draft = m } }
            if let e = editor.matrixProblem(draft) { Text(e).font(.caption).foregroundStyle(.orange) }
            Text("可以写滑块的名字或表达式。同一次变换得到的像一起改。").font(.caption).foregroundStyle(.secondary)
        }
    }
}

/// n 等分点：份数，全部或只作第几个
struct DivideSheet: View {
    @ObservedObject var editor: EditorModel
    let target: DivideTarget
    @Environment(\.dismiss) private var dismiss
    @State private var n = 3
    @State private var onlyOne = false
    @State private var index = 1

    private var valid: Bool { (2...200).contains(n) && (!onlyOne || (1..<n).contains(index)) }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            MathText("$n$ 等分点").font(.headline)
            HStack {
                Text("份数")
                TextField("", value: $n, format: .number).frame(width: 60)
                Stepper("", value: $n, in: 2...200).labelsHidden()
                ForEach([2, 3, 4, 5, 6], id: \.self) { k in Button("\(k)") { n = k }.controlSize(.small) }
            }
            Picker("", selection: $onlyOne) {
                Text("全部").tag(false)
                Text("只作第几个").tag(true)
            }
            .pickerStyle(.segmented).labelsHidden()
            if onlyOne {
                HStack {
                    Text("第")
                    TextField("", value: $index, format: .number).frame(width: 60)
                    Stepper("", value: $index, in: 1...max(1, n - 1)).labelsHidden()
                    Text("个（1～\(max(1, n - 1))）").foregroundStyle(.secondary)
                }
            }
            Text(editor.isCircle(target) ? "从圆上已有的点（没有则从最右边）开始，逆时针数。" : "从起点数起；拖动端点，等分点跟着变。")
                .font(.caption).foregroundStyle(.secondary)
            HStack {
                Spacer()
                Button("取消", role: .cancel) { dismiss() }.keyboardShortcut(.cancelAction)
                Button("确定") {
                    editor.divide(target, into: n, only: onlyOne ? index : nil)
                    dismiss()
                }
                .keyboardShortcut(.defaultAction)
                .disabled(!valid)
            }
        }
        .padding(18)
        .frame(width: 360)
    }
}

/// 定长线段的长度 / 圆的半径 / 正多边形的边数
struct ValuePromptSheet: View {
    @ObservedObject var editor: EditorModel
    let prompt: ValuePrompt
    @State private var text = ""
    /// 角度用弧度写（存的时候换成度）
    @State private var radians = false
    /// 定角：用画板里已有的角
    @State private var copy: EditorModel.KnownAngle?
    @State private var clockwise = false
    /// 定长线段：方向（度，可空）
    @State private var direction = ""
    @State private var dirRadians = false
    private var isLength: Bool { if case .length = prompt { return true }; return false }
    private var directionExpression: String? {
        let t = direction.trimmingCharacters(in: .whitespaces)
        return t.isEmpty ? nil : EditorModel.degreesExpression(t, radians: dirRadians)
    }

    private var isSides: Bool { if case .sides = prompt { return true }; return false }
    private var newAngle: (side: UUID, vertex: UUID)? { if case .angle(let a, let v, _) = prompt { return (a, v) }; return nil }
    /// 定角：弹窗开着时点画布上的角标记 / 三个点，挑到的内容填进输入框
    private var preset: String? { if case .angle(_, _, let p) = prompt { return p }; return nil }
    /// 定角弹窗是画布上的浮动面板（不是 sheet），\.dismiss 关不掉，统一走这里
    private func close() {
        editor.sheetPickPoints = []
        editor.activeSheet = nil
    }
    private var expression: String { isAngle ? EditorModel.degreesExpression(text, radians: radians) : text }
    private var degreesValue: Double? {
        (try? ExprParser.parse(expression)).flatMap { try? $0.evaluate(editor.evalContext) }
    }

    private var isAngle: Bool {
        switch prompt { case .angle, .setAngle: return true; default: return false }
    }
    /// 给已有的线段、角设值（标题、现在的值、说明）
    private var fixed: (title: String, value: String, note: String)? { editor.fixedValuePrompt(prompt) }

    private var title: String {
        switch prompt {
        case .angle: return "角度（°）"
        case .length: return "线段长度"
        case .radius: return "半径"
        case .sides: return "正多边形的边数"
        case .setLength, .setAngle: return fixed?.title ?? ""
        }
    }

    private var error: String? {
        if isSides {
            guard let n = Int(text.trimmingCharacters(in: .whitespaces)), n >= 3, n <= 60 else { return "边数应为 3～60 的整数" }
            _ = n
            return nil
        }
        if copy != nil { return nil }
        if let d = directionExpression {
            guard let e = try? ExprParser.parse(d), let v = try? e.evaluate(editor.evalContext), v.isFinite else {
                return "方向写不对（例如 30、-45；弧度如 pi/6）"
            }
        }
        guard let e = try? ExprParser.parse(expression) else { return "表达式不正确" }
        guard let v = try? e.evaluate(editor.evalContext), v.isFinite else { return "无法计算（滑块、点的名字写对了吗？）" }
        if case .setAngle = prompt { return v > 0 && v < 180 ? nil : "角度应在 0° 和 180° 之间" }
        if isAngle { return v != 0 ? nil : "角度不能为 0" }
        return v > 0 ? nil : "需要大于 0"
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text(isAngle ? (newAngle != nil ? "角度" : title.replacingOccurrences(of: "（°）", with: "")) : title).font(.headline)
                Spacer()
                if isAngle && copy == nil {
                    Picker("", selection: $radians) {
                        Text("度").tag(false)
                        Text("弧度").tag(true)
                    }
                    .pickerStyle(.segmented).labelsHidden().frame(width: 110)
                }
            }
            if let k = copy {
                HStack {
                    Text("等于 \(k.title)（现在 \(AxesLayoutFormat.format(k.degrees, decimals: 2))°）").font(.body.monospacedDigit())
                    Spacer()
                    Button("改为输入数值") { copy = nil }.controlSize(.small)
                }
                Picker("方向", selection: $clockwise) {
                    Text("逆时针").tag(false)
                    Text("顺时针").tag(true)
                }
                .pickerStyle(.segmented)
            } else {
                TextField(isSides ? "例如 3、4、6" : (isAngle ? (radians ? "例如 pi/6、arcsin(1/3)、2a" : "例如 60、-45、2a") : "例如 3、sqrt(2)、2a"), text: $text)
                    .font(.system(.body, design: .monospaced))
                if let error { Text(error).font(.caption).foregroundStyle(.red) }
                else if isAngle && radians, let d = degreesValue { Text("= \(AxesLayoutFormat.format(d, decimals: 3))°").font(.caption).foregroundStyle(.secondary) }
                HStack(spacing: 6) {
                    ForEach(presets, id: \.self) { v in
                        Button(isSides ? ["3": "正三角形", "4": "正方形", "5": "五边形", "6": "六边形", "8": "八边形"][v]!
                               : (isAngle ? (radians ? v.replacingOccurrences(of: "pi", with: "π") : v + "°") : v)) { text = v }
                            .controlSize(.small)
                    }
                }
            }
            if isLength {
                HStack(spacing: 8) {
                    Text("方向")
                    TextField(dirRadians ? "可空，例如 pi/6" : "可空，例如 30、-45", text: $direction)
                        .font(.system(.body, design: .monospaced))
                    Picker("", selection: $dirRadians) {
                        Text("度").tag(false)
                        Text("弧度").tag(true)
                    }
                    .pickerStyle(.segmented).labelsHidden().frame(width: 100)
                }
                MathText(direction.trimmingCharacters(in: .whitespaces).isEmpty
                     ? "方向空着：终点可以绕起点转动。写了方向（从 $x$ 轴正方向逆时针量）：终点固定在这个方向上（极坐标）。"
                     : "终点由极坐标确定：从起点出发，这个长度、这个方向；之后在右侧属性里可以改。", size: 10, dim: true)
                    .font(.caption).fixedSize(horizontal: false, vertical: true)
            }
            if newAngle != nil, copy == nil, !known.isEmpty {
                VStack(alignment: .leading, spacing: 4) {
                    Text("或者等于已有的角（它变，新角跟着变）：").font(.caption).foregroundStyle(.secondary)
                    HStack(spacing: 6) {
                        ForEach(known) { k in
                            Button("\(k.title) \(AxesLayoutFormat.format(k.degrees, decimals: 1))°") { copy = k }.controlSize(.small)
                        }
                    }
                }
            }
            Text(fixed?.note ?? (isSides
                 ? "从第一个点到第二个点为一条边，逆时针方向作图。拖动这两个点可以平移、旋转、缩放整个图形。"
                 : (isAngle ? "从第一条边逆时针转过这个角度（顺时针写负数），得到另一条边。可以写滑块的名字，拖动滑块角度会跟着变。"
                            : "单位与坐标轴相同；可以写表达式或滑块的名字（例如 2a），之后拖动滑块长度会跟着变。")))
                .font(.caption).foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            HStack {
                Spacer()
                Button("取消", role: .cancel) { close() }.keyboardShortcut(.cancelAction)
                Button("确定") {
                    if let k = copy, let n = newAngle {
                        editor.commitCopiedAngle(side: n.side, vertex: n.vertex, from: k, clockwise: clockwise)
                    } else if case .length(let a) = prompt {
                        editor.commitFixedSegment(start: a, length: expression.trimmingCharacters(in: .whitespaces), direction: directionExpression)
                    } else {
                        editor.commitValuePrompt(prompt, value: expression.trimmingCharacters(in: .whitespaces))
                    }
                    close()
                }
                .keyboardShortcut(.defaultAction)
                .disabled(error != nil)
            }
        }
        .padding(18)
        .frame(width: 400)
        .onAppear {
            let start = preset ?? fixed?.value ?? (isSides ? "4" : (isAngle ? "60" : "3"))
            (text, radians) = isAngle ? EditorModel.splitRadians(start) : (start, false)
        }
        .onChange(of: preset) { _, p in
            guard let p else { return }
            copy = nil
            (text, radians) = EditorModel.splitRadians(p)
        }
        .onChange(of: radians) { _, r in
            // 切换单位时把常用值换过去
            let pairs = [("30", "pi/6"), ("45", "pi/4"), ("60", "pi/3"), ("90", "pi/2"), ("120", "2pi/3"), ("-60", "-pi/3")]
            if let p = pairs.first(where: { (r ? $0.0 : $0.1) == text.trimmingCharacters(in: .whitespaces) }) { text = r ? p.1 : p.0 }
        }
    }

    private var known: [EditorModel.KnownAngle] { editor.knownAngles().prefix(5).map { $0 } }

    private var presets: [String] {
        if isSides { return ["3", "4", "5", "6", "8"] }
        if !isAngle { return ["1", "2", "3", "sqrt(2)", "sqrt(3)"] }
        if radians { return fixed != nil ? ["pi/6", "pi/4", "pi/3", "pi/2", "2pi/3"] : ["pi/6", "pi/4", "pi/3", "pi/2", "2pi/3", "-pi/3"] }
        return fixed != nil ? ["30", "45", "60", "90", "120"] : ["30", "45", "60", "90", "120", "-60"]
    }
}

/// 区域（定积分）：输入上下限，实时显示积分和面积
struct RegionSheet: View {
    @ObservedObject var editor: EditorModel
    let upper: UUID
    let lower: UUID?
    @Environment(\.dismiss) private var dismiss
    @State private var aText = ""
    @State private var bText = ""

    private func value(_ s: String) -> Double? {
        guard let e = try? ExprParser.parse(s), let v = try? e.evaluate(editor.evalContext), v.isFinite else { return nil }
        return v
    }

    private var preview: String {
        guard let a = value(aText), let b = value(bText) else { return "上下限要写成数字或表达式，例如 0、pi、-sqrt(2)" }
        guard a != b else { return "上下限不能相同" }
        guard let r = editor.regionIntegrals(upper: upper, lower: lower, a: a, b: b) else { return "这个范围内曲线没有定义" }
        return "定积分 ≈ " + AxesLayoutFormat.format(r.signed, decimals: 4) + "，面积 ≈ " + AxesLayoutFormat.format(r.area, decimals: 4)
    }

    var body: some View {
        let un = editor.sketch[upper]?.name ?? "?", ln = lower.flatMap { editor.sketch[$0]?.name } ?? "$x$ 轴"
        VStack(alignment: .leading, spacing: 12) {
            MathText("$\(un)$ 与 \(lower == nil ? ln : "$\(ln)$") 之间的区域").font(.headline)
            HStack {
                MathText("$x$ 从")
                TextField("a", text: $aText).frame(width: 90).font(.system(.body, design: .monospaced))
                Text("到")
                TextField("b", text: $bText).frame(width: 90).font(.system(.body, design: .monospaced))
            }
            Text(preview).font(.callout).foregroundStyle(.secondary).monospacedDigit()
            Text("默认取画面中间相邻的两个交点。上下限可以写表达式或滑块名字，之后在右侧属性里也能改。")
                .font(.caption).foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            HStack {
                Spacer()
                Button("取消", role: .cancel) { dismiss() }.keyboardShortcut(.cancelAction)
                Button("确定") {
                    editor.commitRegion(upper: upper, lower: lower, a: aText, b: bText)
                    dismiss()
                }
                .keyboardShortcut(.defaultAction)
                .disabled(value(aText) == nil || value(bText) == nil || value(aText) == value(bText))
            }
        }
        .padding(18)
        .frame(width: 400)
        .onAppear { (aText, bText) = editor.suggestedBounds(upper: upper, lower: lower) }
    }
}

/// 三角形的心：选要作的心、圆和辅助线
struct TriangleCenterSheet: View {
    @ObservedObject var editor: EditorModel
    let a: UUID, b: UUID, c: UUID
    @Environment(\.dismiss) private var dismiss
    @AppStorage("triangleCenterChoice") private var choice = "centroid"
    @AppStorage("triangleCenterAux") private var aux = true

    private var chosen: Set<String> { Set(choice.split(separator: ",").map(String.init)) }

    private func binding(_ key: String) -> Binding<Bool> {
        Binding(get: { chosen.contains(key) }, set: { on in
            var s = chosen
            if on { s.insert(key) } else { s.remove(key) }
            choice = s.sorted().joined(separator: ",")
        })
    }

    var body: some View {
        let n = { (id: UUID) in editor.sketch[id]?.name ?? "?" }
        VStack(alignment: .leading, spacing: 12) {
            Text("△\(n(a))\(n(b))\(n(c)) 的心").font(.headline)
            Grid(alignment: .leading, horizontalSpacing: 24, verticalSpacing: 8) {
                GridRow {
                    Toggle("外心 O（垂直平分线的交点）", isOn: binding("circumcenter"))
                    Toggle("外接圆", isOn: binding("circumcircle"))
                }
                GridRow {
                    Toggle("内心 I（角平分线的交点）", isOn: binding("incenter"))
                    Toggle("内切圆", isOn: binding("incircle"))
                }
                GridRow { Toggle("重心 G（中线的交点）", isOn: binding("centroid")) }
                GridRow { Toggle("垂心 H（高的交点）", isOn: binding("orthocenter")) }
            }
            .toggleStyle(.checkbox)
            Toggle("同时画出辅助线（虚线）", isOn: $aux).toggleStyle(.checkbox)
            Text("拖动三个顶点，这些点和圆会跟着变。辅助线：外心画垂直平分线，内心画角平分线，重心画中线，垂心画高。")
                .font(.caption).foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            HStack {
                Spacer()
                Button("取消", role: .cancel) { dismiss() }.keyboardShortcut(.cancelAction)
                Button("确定") {
                    editor.commitTriangleCenters(a: a, b: b, c: c, choice: chosen, aux: aux)
                    dismiss()
                }
                .keyboardShortcut(.defaultAction)
                .disabled(chosen.isEmpty)
            }
        }
        .padding(18)
        .frame(width: 440)
    }
}

/// 新建迭代：设置深度、只显示最后一层、查看/管理对应组，或再加一组对应
struct IterationSheet: View {
    @ObservedObject var editor: EditorModel
    @Environment(\.dismiss) private var dismiss
    @State private var depthText = "3"
    @State private var onlyLast = false

    private var depthError: String? { editor.iterationDepthError(depthText) }
    private var sliders: [String] { editor.solved.variables.keys.sorted() }

    private var integerDepth: Int? {
        Int(depthText.trimmingCharacters(in: .whitespacesAndNewlines))
    }

    private func stepDepth(_ delta: Int) {
        let base: Int
        if let n = integerDepth {
            base = n
        } else if let e = try? ExprParser.parse(depthText),
                  let v = try? e.evaluate(editor.evalContext), v.isFinite {
            base = Int(limited: floor(v + 1e-9))
        } else {
            base = 3
        }
        depthText = "\(min(IterationSpec.maxDepth, max(0, base + delta)))"
    }

    var body: some View {
        let groups = editor.iterationDraft?.maps ?? []
        VStack(alignment: .leading, spacing: 12) {
            Text("新建迭代").font(.headline)

            if !groups.isEmpty {
                VStack(alignment: .leading, spacing: 6) {
                    Text("已配好的对应（\(groups.count) 组）").font(.subheadline).foregroundStyle(.secondary)
                    ForEach(Array(groups.enumerated()), id: \.offset) { idx, pairs in
                        HStack {
                            if groups.count > 1 {
                                Text("\(idx + 1).").foregroundStyle(.secondary).monospacedDigit()
                            }
                            Text(editor.iterationMapSummary(pairs))
                                .font(.system(.body, design: .monospaced))
                                .lineLimit(2)
                            Spacer()
                            if groups.count > 1 {
                                Button {
                                    editor.removeIterationDraftGroup(at: idx)
                                } label: {
                                    Image(systemName: "xmark.circle.fill").foregroundStyle(.secondary)
                                }
                                .buttonStyle(.borderless)
                                .help("删除这一组对应")
                            }
                        }
                    }
                }
                .padding(8)
                .background(Color.secondary.opacity(0.08))
                .clipShape(RoundedRectangle(cornerRadius: 6))
            }

            HStack(spacing: 8) {
                Text("深度")
                TextField("数字或滑块名", text: $depthText)
                    .font(.system(.body, design: .monospaced))
                    .frame(width: 90)
                Button("−") { stepDepth(-1) }
                    .controlSize(.small)
                    .disabled((integerDepth ?? 1) <= 0 && integerDepth != nil)
                Button("+") { stepDepth(1) }
                    .controlSize(.small)
                    .disabled((integerDepth ?? 0) >= IterationSpec.maxDepth && integerDepth != nil)
                Spacer()
            }
            if let err = depthError {
                Text(err).font(.caption).foregroundStyle(.red)
            }
            if !sliders.isEmpty {
                HStack(spacing: 6) {
                    Text("引用滑块：").font(.caption).foregroundStyle(.secondary)
                    ForEach(sliders.prefix(6), id: \.self) { name in
                        Button(name) { depthText = name }.controlSize(.small)
                    }
                }
            }

            Toggle("只显示最后一层", isOn: $onlyLast)
                .toggleStyle(.checkbox)

            Text("深度可填整数（0～\(IterationSpec.maxDepth)）或滑块名；多组对应可画出分形（如谢尔宾斯基三角形）。总份数上限 \(IterationSpec.maxCopies) 份。")
                .font(.caption).foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)

            HStack {
                Button("再加一组对应") {
                    editor.addIterationGroup(depth: depthText, onlyLast: onlyLast)
                    dismiss()
                }
                .help("回到画布，为同一组原象点再配一组象点")
                Spacer()
                Button("取消", role: .cancel) {
                    editor.cancelIterationDraft()
                    dismiss()
                }
                .keyboardShortcut(.cancelAction)
                Button("完成") {
                    editor.commitIterationDraft(depth: depthText, onlyLast: onlyLast)
                    dismiss()
                }
                .keyboardShortcut(.defaultAction)
                .disabled(depthError != nil || groups.isEmpty)
            }
        }
        .padding(18)
        .frame(width: 420)
        .onAppear {
            if let d = editor.iterationDraft {
                depthText = d.depth
                onlyLast = d.onlyLast
            }
        }
        .onDisappear {
            if editor.iterationDraft?.phase == .configuring {
                editor.cancelIterationDraft()
            }
        }
    }
}
