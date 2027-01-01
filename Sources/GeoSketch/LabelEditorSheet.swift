import SwiftUI
import AppKit
import GeoKernel

/// 编辑 LaTeX 标注 / 文本
struct LabelEditorSheet: View {
    @ObservedObject var editor: EditorModel
    let request: LabelEditRequest
    @Environment(\.dismiss) private var dismiss
    @State private var text = ""
    @State private var fontSize = LabelSpec.standardSize
    @FocusState private var focused: Bool
    @StateObject private var focus = MathFocus()
    @ObservedObject private var settings = SettingsStore.shared
    @State private var done = false

    @AppStorage("labelShowsSource") private var showSource = false
    @FocusState private var sourceFocused: Bool
    @State private var command: FormulaCandidate?
    private var visual: Bool { settings.value.visualFormula && VisualMathField.available }

    private static let snippets = LabelSnippets.dynamic

    private var object: GeoObject? {
        if case .object(let id) = request.target { return editor.sketch[id] }
        return nil
    }

    /// 坐标轴上的字不支持动态数值
    private var axisPart: AxisText? {
        if case .axisText(_, let part) = request.target { return part }
        return nil
    }

    private var title: String {
        switch request.target {
        case .newText: return request.replacement == nil ? "新建 LaTeX 文本" : "图片换字（留空只擦除）"
        case .axisText(_, let part): return "编辑" + part.title
        case .object: return object?.kind == .text ? "编辑 LaTeX 文本" : "编辑标注：\(object?.name ?? "")"
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text(title).font(.headline).lineLimit(1)
                Spacer()
                Menu("插入矩阵") {
                    ForEach(2...3, id: \.self) { rows in
                        ForEach(2...3, id: \.self) { columns in
                            Button("\(rows) × \(columns)") { insertMatrix(rows, columns) }
                        }
                    }
                }
                .fixedSize()
            }

            Group {
                if visual {
                    // 正在改源代码时，框里整理过的写法不倒灌回来，不然光标会跳
                    VisualMathField(text: Binding(get: { text }, set: { if !sourceFocused { text = $0 } }), fontSize: 22, autofocus: true, focus: focus,
                                    onCommand: { command = $0 }, onSubmit: commit, onCancel: { dismiss() })
                } else if request.replacement != nil {
                    TextField("留空只擦除", text: $text)
                        .font(.system(.body, design: .monospaced))
                        .focused($focused)
                        .onAppear { focused = true }
                        .onSubmit(commit)
                } else {
                    TextEditor(text: $text)
                        .font(.system(.body, design: .monospaced))
                        .focused($focused)
                        .onAppear { focused = true }
                }
            }
            .frame(height: 84)
            .background(Color(nsColor: .textBackgroundColor))
            .clipShape(RoundedRectangle(cornerRadius: 7))
            .overlay(RoundedRectangle(cornerRadius: 7).strokeBorder(Color.secondary.opacity(0.3)))

            if visual {
                HStack {
                    if let command {
                        CandidateControls(item: command)
                        Spacer()
                        Text("↑ ↓ 切换，回车补全").font(.caption).foregroundStyle(.secondary)
                    } else {
                        Text(#"/ 分式    ^ 上标    _ 下标    \ 命令补全    Tab 下一个空位"#)
                            .font(.caption).foregroundStyle(.secondary)
                        Spacer()
                        Button(showSource ? "收起源代码" : "源代码") { showSource.toggle() }
                            .buttonStyle(.plain).font(.caption).foregroundStyle(Color.accentColor)
                            .focusable(false).help("直接改 LaTeX")
                    }
                }.frame(height: 26)
            }

            // 源代码是给会写 LaTeX 的人直接改的：和上面的框同一份内容，改哪边都一样
            if visual, showSource {
                TextEditor(text: Binding(get: { text }, set: { text = $0 }))
                    .font(.system(.callout, design: .monospaced))
                    .focused($sourceFocused)
                    .scrollContentBackground(.hidden)
                    .padding(.horizontal, 4).padding(.vertical, 5)
                    .frame(height: 50)
                    .background(Color.primary.opacity(0.04), in: RoundedRectangle(cornerRadius: 6))
            }
            if axisPart == nil {
                HStack(spacing: 6) {
                    Text("动态数值").font(.callout).foregroundStyle(.secondary)
                        .help("拖动图形时数值自动更新。可在表达式后加 :3 保留三位小数，例如 {{len(A,B):3}}。")
                    ForEach(Self.snippets, id: \.1) { snippet($0) }
                }
            }

            Divider()
            HStack {
                Text(command == nil ? "预览" : "命令预览").font(.subheadline.weight(.medium))
                Spacer()
                Text("字号").foregroundStyle(.secondary)
                Slider(value: Binding(get: { fontSize }, set: { fontSize = $0.rounded() }), in: 8...60)
                    .frame(width: 130)
                Text("\(Int(fontSize))").monospacedDigit().frame(width: 24)
            }
            ZStack {
                if let command {
                    CandidatePreview(item: command, size: max(24, fontSize * 1.2))
                } else {
                    LatexView(latex: DynamicText.substitute(previewText, context: editor.evalContext),
                              fontSize: fontSize * 1.2)
                }
            }
            .frame(maxWidth: .infinity).frame(height: 84)
            .background(Color.white)
            .clipShape(RoundedRectangle(cornerRadius: 7))
            .overlay(RoundedRectangle(cornerRadius: 7).strokeBorder(Color.secondary.opacity(0.25)))

            HStack {
                if let part = axisPart {
                    Text("留空则不显示\(part == .origin ? "原点标注" : "这根轴的名称")").font(.caption).foregroundStyle(.secondary)
                }
                if let object, object.kind != .text {
                    Text("留空使用对象名称“\(object.name)”").lineLimit(1)
                        .font(.caption).foregroundStyle(.secondary)
                }
                Spacer()
                Button("取消", role: .cancel) { dismiss() }
                    .keyboardShortcut(command == nil ? .cancelAction : nil)
                Button(command == nil ? "确定" : "补全命令", action: commit)
                    .buttonStyle(.borderedProminent)
                    .keyboardShortcut(visual ? nil : .defaultAction)
            }
        }
        .padding(20)
        .frame(width: 568)
        .onAppear {
            switch request.target {
            case .newText:
                text = request.replacement == nil ? "f(x)=x^2" : ""
                fontSize = request.replacement?.size ?? 20
            case .axisText(let id, let part):
                guard let spec = editor.sketch[id]?.definition.axesPart else { break }
                text = spec[text: part]
                fontSize = spec.size(part)
            case .object:
                text = object?.label.text ?? ""
                fontSize = object?.label.fontSize ?? LabelSpec.standardSize
            }
        }
    }

    private func insertMatrix(_ rows: Int, _ columns: Int) {
        let row = Array(repeating: visual ? "#?" : "0", count: columns).joined(separator: " & ")
        let cells = Array(repeating: row, count: rows).joined(separator: #" \\ "#)
        let matrix = #"\begin{pmatrix}"# + cells + #"\end{pmatrix}"#
        if visual { focus.visual?.insert(matrix) } else { text += matrix; focused = true }
    }

    private func snippet(_ s: (String, String)) -> some View {
        Button {
            if visual, !sourceFocused { focus.insert(template: s.1) } else { text += s.1; if !visual { focused = true } }
        } label: {
            Text(s.0).lineLimit(1).frame(maxWidth: .infinity, minHeight: 18)
        }
        .buttonStyle(.bordered).controlSize(.small)
        .focusable(false).help(s.1)
    }

    private func commit() {
        guard !done else { return }
        if let command {
            command.field?.perform("geo.complete()")
            return
        }
        done = true
        editor.commitLabelEdit(request, text: text, fontSize: fontSize)
        dismiss()
    }

    private var previewText: String {
        let t = text.trimmingCharacters(in: .whitespacesAndNewlines)
        return t.isEmpty ? (object?.name ?? "") : t
    }
}
