import SwiftUI
import GeoKernel

/// 编辑 LaTeX 标注 / 文本
struct LabelEditorSheet: View {
    @ObservedObject var editor: EditorModel
    let request: LabelEditRequest
    @Environment(\.dismiss) private var dismiss
    @State private var text = ""
    @State private var fontSize = 16.0
    @FocusState private var focused: Bool

    private static let snippets: [(String, String)] = [
        ("∠", "\\angle "), ("△", "\\triangle "), ("°", "^\\circ"), ("⊥", "\\perp "),
        ("∥", "\\parallel "), ("≅", "\\cong "), ("∽", "\\sim "), ("AB̄", "\\overline{AB}"),
        ("AB⃗", "\\vec{AB}"), ("a/b", "\\frac{a}{b}"), ("√", "\\sqrt{x}"), ("x²", "^{2}"),
        ("xᵢ", "_{1}"), ("α", "\\alpha"), ("β", "\\beta"), ("θ", "\\theta"),
        ("π", "\\pi"), ("±", "\\pm "), ("≤", "\\le "), ("文字", "\\text{文字}"),
        ("长度值", "{{len(A,B)}}"), ("角度值", "{{angle(A,B,C)}}^\\circ"), ("面积值", "{{area(poly1)}}"),
        ("坐标", "({{x(A)}},{{y(A)}})"), ("空间长度", "{{len3d(A,C_1)}}"), ("滑块值", "{{a}}"),
    ]

    private var object: GeoObject? {
        if case .object(let id) = request.target { return editor.sketch[id] }
        return nil
    }

    private var title: String {
        switch request.target {
        case .newText: return "新建 LaTeX 文本"
        case .object: return object?.kind == .text ? "编辑 LaTeX 文本" : "编辑标注：\(object?.name ?? "")"
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(title).font(.headline)

            TextEditor(text: $text)
                .font(.system(.body, design: .monospaced))
                .frame(height: 70)
                .focused($focused)
                .overlay(RoundedRectangle(cornerRadius: 5).stroke(Color.secondary.opacity(0.3)))

            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 4), count: 10), spacing: 4) {
                ForEach(Self.snippets, id: \.1) { s in
                    Button(s.0) { text += s.1 }
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                        .help(s.1)
                }
            }

            Text("预览").font(.subheadline).foregroundStyle(.secondary)
            LatexView(latex: DynamicText.substitute(previewText, context: editor.evalContext), fontSize: fontSize * 1.2)
                .frame(maxWidth: .infinity, minHeight: 64)
                .background(Color.white)
                .clipShape(RoundedRectangle(cornerRadius: 6))
                .overlay(RoundedRectangle(cornerRadius: 6).stroke(Color.secondary.opacity(0.25)))

            HStack {
                Text("字号")
                Slider(value: $fontSize, in: 8...60, step: 1)
                Text("\(Int(fontSize))").monospacedDigit().frame(width: 28)
            }

            Text("{{表达式}} 会显示实时数值，拖动图形时自动更新，例如 {{len(A,B)}}、{{angle(A,B,C)}}；写成 {{len(A,B):3}} 保留 3 位小数。")
                .font(.caption).foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)

            if object?.kind != .text && object != nil {
                Text("留空则使用对象名称 “\(object?.name ?? "")”。")
                    .font(.caption).foregroundStyle(.secondary)
            }

            HStack {
                Spacer()
                Button("取消", role: .cancel) { dismiss() }
                    .keyboardShortcut(.cancelAction)
                Button("确定") {
                    editor.commitLabelEdit(request, text: text, fontSize: fontSize)
                    dismiss()
                }
                .keyboardShortcut(.defaultAction)
            }
        }
        .padding(18)
        .frame(width: 520)
        .onAppear {
            switch request.target {
            case .newText:
                text = "f(x)=x^2"
                fontSize = 20
            case .object:
                text = object?.label.text ?? ""
                fontSize = object?.label.fontSize ?? 16
            }
            focused = true
        }
    }

    private var previewText: String {
        let t = text.trimmingCharacters(in: .whitespacesAndNewlines)
        return t.isEmpty ? (object?.name ?? "") : t
    }
}
