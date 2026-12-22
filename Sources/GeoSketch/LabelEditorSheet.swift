import SwiftUI
import AppKit
import GeoKernel

/// 编辑 LaTeX 标注 / 文本
struct LabelEditorSheet: View {
    @ObservedObject var editor: EditorModel
    let request: LabelEditRequest
    @Environment(\.dismiss) private var dismiss
    @State private var text = ""
    @State private var fontSize = 16.0
    @FocusState private var focused: Bool
    @StateObject private var focus = MathFocus()
    @ObservedObject private var settings = SettingsStore.shared
    @State private var done = false

    @State private var visualOverride: Bool?
    @State private var command: FormulaCandidate?
    private var visual: Bool { (visualOverride ?? settings.value.visualFormula) && VisualMathField.available }

    private static let snippets = LabelSnippets.all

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
        case .newText: return "新建 LaTeX 文本"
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
                if VisualMathField.available {
                    Picker("输入方式", selection: Binding(get: { visual }, set: { visualOverride = $0 })) {
                        Text("可视化").tag(true)
                        Text("LaTeX 源码").tag(false)
                    }
                    .labelsHidden().pickerStyle(.segmented).fixedSize()
                    .disabled(command != nil)
                    .help("仅切换本次编辑的输入方式")
                }
            }

            Group {
                if visual {
                    VisualMathField(text: $text, fontSize: 22, autofocus: true, focus: focus,
                                    onCommand: { command = $0 }, onSubmit: commit, onCancel: { dismiss() })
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
                    }
                }.frame(height: 26)
            }

            // 仅纯 LaTeX 源码模式保留常用符号键；可视化模式只显示动态数值
            if !visual {
                LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 5), count: 10), spacing: 5) {
                    ForEach(Self.snippets.prefix(20), id: \.1) { snippet($0) }
                }
            }
            if axisPart == nil {
                HStack(spacing: 6) {
                    Text("动态数值").font(.callout).foregroundStyle(.secondary)
                        .help("拖动图形时数值自动更新。可在表达式后加 :3 保留三位小数，例如 {{len(A,B):3}}。")
                    ForEach(Self.snippets.dropFirst(20), id: \.1) { snippet($0) }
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
                text = "f(x)=x^2"
                fontSize = 20
            case .axisText(let id, let part):
                guard case .axes(let spec)? = editor.sketch[id]?.definition else { break }
                text = spec[text: part]
                fontSize = spec.size(part)
            case .object:
                text = object?.label.text ?? ""
                fontSize = object?.label.fontSize ?? 16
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
            if visual { focus.insert(template: s.1) } else { text += s.1; focused = true }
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
