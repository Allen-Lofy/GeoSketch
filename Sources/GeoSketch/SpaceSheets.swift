import SwiftUI
import GeoKernel

/// 三维画板的小窗口：插入立体、拉伸、测量结果、编辑标注。样式和二维画板的同类窗口一致
/// （标题、表单、右下角“取消 / 确定”，回车确定、Esc 取消）

struct SpaceSolidSheet: View {
    @ObservedObject var editor: SpaceEditorModel
    let at: Vec3
    @Environment(\.dismiss) private var dismiss
    @State private var kind: SolidKind = .cuboid
    @State private var width = 2.0
    @State private var depth = 2.0
    @State private var height = 2.0
    @State private var radius = 1.0
    @State private var topRadius = 0.5
    @State private var sides = 4

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("插入立体图形").font(.headline)
            Picker("种类", selection: $kind) {
                ForEach(SolidKind.allCases, id: \.self) { Text($0.title).tag($0) }
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            Form {
                switch kind {
                case .cuboid:
                    num("长", $width); num("宽", $depth); num("高", $height)
                case .prism, .pyramid:
                    Stepper("底面边数：\(sides)", value: $sides, in: 3...12)
                    num("底面外接圆半径", $radius); num("高", $height)
                case .cylinder, .cone:
                    num("底面半径", $radius); num("高", $height)
                case .frustum:
                    num("下底半径", $radius); num("上底半径", $topRadius); num("高", $height)
                case .sphere:
                    num("半径", $radius)
                }
            }
            .formStyle(.grouped)
            .scrollDisabled(true)
            // 表单高度按这一种立体要填几项来定，不留大片空白
            .frame(height: CGFloat(rows) * 43 + 28)
            Text("底面中心放在单击的位置（球放球心）。插入后可以在右侧属性栏改尺寸。")
                .font(.caption).foregroundStyle(.secondary)
            HStack {
                if kind == .cuboid {
                    Button("正方体") { depth = width; height = width }.controlSize(.small)
                }
                Spacer()
                Button("取消", role: .cancel) { editor.activeSheet = nil; dismiss() }.keyboardShortcut(.cancelAction)
                Button("插入") {
                    _ = editor.insertSolid(kind: kind, width: width, depth: depth, height: height,
                                           radius: radius, topRadius: topRadius, sides: sides, at: at)
                    dismiss()
                }
                .keyboardShortcut(.defaultAction)
            }
        }
        .padding(18)
        .frame(width: 440)
    }

    private var rows: Int {
        switch kind {
        case .cuboid, .prism, .pyramid, .frustum: return 3
        case .cylinder, .cone: return 2
        case .sphere: return 1
        }
    }

    private func num(_ title: String, _ v: Binding<Double>) -> some View {
        NumberField(title: title, value: v, range: 0.5...10, step: 0.5, limits: 0.05...1000)
    }
}

/// 常用线面图形：缩略图，单击放入
struct SpacePresetSheet: View {
    @ObservedObject var editor: SpaceEditorModel
    @Environment(\.dismiss) private var dismiss
    @State private var hovered: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("常用线面图形").font(.headline)
            LazyVGrid(columns: Array(repeating: GridItem(.fixed(176), spacing: 12), count: 3), spacing: 12) {
                ForEach(SpacePreset.all) { p in
                    Button { editor.insertPreset(p); dismiss() } label: {
                        VStack(spacing: 6) {
                            Image(nsImage: p.thumbnail)
                                .resizable()
                                .frame(width: 176, height: 124)
                                .clipShape(RoundedRectangle(cornerRadius: 8))
                                .overlay(RoundedRectangle(cornerRadius: 8)
                                    .strokeBorder(hovered == p.id ? Color.accentColor : Color.secondary.opacity(0.25), lineWidth: hovered == p.id ? 2 : 1))
                            Text(p.title).font(.system(size: 12)).lineLimit(1).minimumScaleFactor(0.85)
                        }
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .onHover { hovered = $0 ? p.id : (hovered == p.id ? nil : hovered) }
                }
            }
            HStack {
                Text("放进来以后是普通的点、线、面：拖动点，垂足和角会跟着变。").font(.caption).foregroundStyle(.secondary)
                Spacer()
                Button("取消", role: .cancel) { editor.activeSheet = nil; dismiss() }.keyboardShortcut(.cancelAction)
            }
        }
        .padding(18)
    }
}

extension SpacePreset {
    @MainActor private static var images: [String: NSImage] = [:]
    /// 画成图片：嵌一个 NSView 会把按钮的点击挡住
    @MainActor var thumbnail: NSImage {
        if let i = Self.images[id] { return i }
        let size = CGSize(width: 176, height: 124), scale = 3.0
        guard let cs = CGColorSpace(name: CGColorSpace.sRGB),
              let ctx = CGContext(data: nil, width: Int(size.width * scale), height: Int(size.height * scale), bitsPerComponent: 8, bytesPerRow: 0,
                                  space: cs, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return NSImage(size: size) }
        ctx.scaleBy(x: scale, y: scale)
        ctx.setFillColor(NSColor.white.cgColor)
        ctx.fill(CGRect(origin: .zero, size: size))
        drawThumbnail(in: ctx, size: size)
        guard let cg = ctx.makeImage() else { return NSImage(size: size) }
        let image = NSImage(cgImage: cg, size: size)
        Self.images[id] = image
        return image
    }
}

/// 三视图：预览、几个开关、拷贝
struct SpaceThreeViewsSheet: View {
    @ObservedObject var editor: SpaceEditorModel
    @Environment(\.dismiss) private var dismiss
    @State private var options = SpaceFlatFigure.Options()
    @State private var onlySelected = true

    var body: some View {
        let chosen = editor.threeViewSolids
        let views = editor.threeViews(only: onlySelected ? chosen : [])
        let figure = views.map { SpaceFlatFigure.sketch($0, options) }
        VStack(alignment: .leading, spacing: 14) {
            Text("三视图").font(.headline)
            Group {
                if let figure {
                    Image(nsImage: Self.image(figure, CGSize(width: 480, height: 340))).resizable()
                } else {
                    Color.white.overlay(Text("没有可以画的立体").foregroundStyle(Color.gray))
                }
            }
            .frame(width: 480, height: 340)
            .clipShape(RoundedRectangle(cornerRadius: 8))
            .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(Color.secondary.opacity(0.25)))
            HStack(spacing: 18) {
                Toggle("图名", isOn: $options.names)
                Toggle("长、宽、高", isOn: $options.sizes)
                Toggle("对齐线", isOn: $options.guides)
                if !chosen.isEmpty { Toggle("只画选中的立体", isOn: $onlySelected) }
            }
            .toggleStyle(.checkbox)
            Text("正对着 x 轴看是正视图。看不见的棱画虚线。拷贝后到二维画板里粘贴，可以继续改；也能直接粘到 Word。")
                .font(.caption).foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            HStack {
                Spacer()
                Button("取消", role: .cancel) { editor.activeSheet = nil; dismiss() }.keyboardShortcut(.cancelAction)
                Button("拷贝") {
                    if let figure { SpaceFlatFigure.copy(figure, what: "三视图", from: editor) }
                    editor.activeSheet = nil
                    dismiss()
                }
                .buttonStyle(.borderedProminent)
                .keyboardShortcut(.defaultAction)
                .disabled(figure == nil)
            }
        }
        .padding(18)
        .frame(width: 516)
    }

    static func image(_ s: Sketch, _ size: CGSize) -> NSImage {
        let scale = 2.0
        guard let cs = CGColorSpace(name: CGColorSpace.sRGB),
              let ctx = CGContext(data: nil, width: Int(size.width * scale), height: Int(size.height * scale), bitsPerComponent: 8, bytesPerRow: 0,
                                  space: cs, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return NSImage(size: size) }
        ctx.scaleBy(x: scale, y: scale)
        ctx.setFillColor(NSColor.white.cgColor)
        ctx.fill(CGRect(origin: .zero, size: size))
        SpaceFlatFigure.draw(s, in: ctx, size: size)
        return ctx.makeImage().map { NSImage(cgImage: $0, size: size) } ?? NSImage(size: size)
    }
}

struct SpaceExtrudeSheet: View {
    @ObservedObject var editor: SpaceEditorModel
    let polygon: UUID
    @Environment(\.dismiss) private var dismiss
    @State private var height = 2.0

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("拉伸成柱体").font(.headline)
            Form { NumberField(title: "高度", value: $height, range: -10...10, step: 0.5, limits: -1000...1000) }
                .formStyle(.grouped)
                .scrollDisabled(true)
                .frame(height: 72)
            Text("沿多边形所在平面的法向拉伸；高度为负时往另一侧。").font(.caption).foregroundStyle(.secondary)
            HStack {
                Spacer()
                Button("取消", role: .cancel) { editor.activeSheet = nil; dismiss() }.keyboardShortcut(.cancelAction)
                Button("拉伸") { editor.extrude(polygon, height: height); editor.activeSheet = nil; dismiss() }
                    .keyboardShortcut(.defaultAction)
            }
        }
        .padding(18)
        .frame(width: 360)
    }
}

struct SpaceMeasurementSheet: View {
    @ObservedObject var editor: SpaceEditorModel
    let measurements: [EditorModel.Measurement]
    let at: CGPoint
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("测量结果").font(.headline)
            ForEach(measurements) { m in
                HStack {
                    Text(m.title)
                    Spacer()
                    Text(m.display ?? (AxesLayoutFormat.format(m.value, decimals: 4) + m.unit))
                        .font(.system(.body, design: .monospaced))
                        .textSelection(.enabled)
                    Button("放到画布上") { editor.addMeasurementText(m, at: at); dismiss() }
                        .controlSize(.small)
                        .help("放一个会随图形实时更新的文本")
                }
            }
            HStack {
                Spacer()
                Button("好") { editor.activeSheet = nil; dismiss() }.keyboardShortcut(.defaultAction)
            }
        }
        .padding(18)
        .frame(width: 420)
    }
}

/// 编辑三维对象的标注 / 新建文本：和二维的标注窗口一样，按设置用可视化输入或 LaTeX 源码
struct SpaceLabelSheet: View {
    @ObservedObject var editor: SpaceEditorModel
    let request: LabelEditRequest
    @Environment(\.dismiss) private var dismiss
    @ObservedObject private var settings = SettingsStore.shared
    @State private var text = ""
    @State private var fontSize = 16.0
    @State private var done = false
    @StateObject private var focus = MathFocus()

    private var visual: Bool { settings.value.visualFormula && VisualMathField.available }
    private var object: SpaceObject? {
        if case .object(let id) = request.target { return editor.object(id) }
        return nil
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(object.map { $0.definition.kind == .text ? "编辑 LaTeX 文本" : "编辑标注：\($0.name)" } ?? "新建 LaTeX 文本")
                .font(.headline)
            Group {
                if visual {
                    VisualMathField(text: $text, fontSize: 22, autofocus: true, focus: focus, onSubmit: commit, onCancel: { dismiss() })
                } else {
                    TextEditor(text: $text).font(.system(.body, design: .monospaced))
                }
            }
            .frame(height: 70)
            .background(Color(nsColor: .textBackgroundColor))
            .clipShape(RoundedRectangle(cornerRadius: 7))
            .overlay(RoundedRectangle(cornerRadius: 7).strokeBorder(Color.secondary.opacity(0.3)))
            HStack {
                Text("预览").font(.subheadline.weight(.medium))
                Spacer()
                Text("字号").foregroundStyle(.secondary)
                Slider(value: Binding(get: { fontSize }, set: { fontSize = $0.rounded() }), in: 8...60).frame(width: 130)
                Text("\(Int(fontSize))").monospacedDigit().frame(width: 24)
            }
            LatexView(latex: DynamicText.substitute(text.isEmpty ? (object?.name ?? "") : text, context: editor.evalContext),
                      fontSize: fontSize * 1.2)
                .frame(maxWidth: .infinity).frame(height: 70)
                .background(Color.white)
                .clipShape(RoundedRectangle(cornerRadius: 7))
                .overlay(RoundedRectangle(cornerRadius: 7).strokeBorder(Color.secondary.opacity(0.25)))
            Text("{{dist(A,B)}}、{{angle3(l,p1)}} 这样写会显示实时数值。")
                .font(.caption).foregroundStyle(.secondary)
            HStack {
                if let o = object, o.definition.kind != .text {
                    Text("留空使用对象名称“\(o.name)”").font(.caption).foregroundStyle(.secondary)
                }
                Spacer()
                Button("取消", role: .cancel) { dismiss() }.keyboardShortcut(.cancelAction)
                Button("确定", action: commit).buttonStyle(.borderedProminent).keyboardShortcut(visual ? nil : .defaultAction)
            }
        }
        .padding(20)
        .frame(width: 520)
        .onAppear {
            switch request.target {
            case .newText, .axisText: text = "f(x)"; fontSize = 20
            case .object: text = object?.label.text ?? ""; fontSize = object?.label.fontSize ?? 16
            }
        }
    }

    private func commit() {
        guard !done else { return }
        done = true
        editor.commitLabelEdit(request, text: text, fontSize: fontSize)
        dismiss()
    }
}
