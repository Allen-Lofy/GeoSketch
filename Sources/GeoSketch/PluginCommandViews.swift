import AppKit
import SwiftUI
import GeoKernel

/// 运行插件程序之前填参数
struct PluginRunSheet: View {
    @ObservedObject var editor: EditorModel
    let command: Plugin.Command, file: PluginInput.File?
    @ObservedObject private var store = PluginStore.shared
    @State private var bad: [String: String] = [:]
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(command.name).font(.headline)
            if !command.help.isEmpty { Text(command.help).font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true) }
            if let file { Text(file.name).font(.callout).foregroundStyle(.secondary) }
            Grid(alignment: .leadingFirstTextBaseline, horizontalSpacing: 12, verticalSpacing: 8) {
                ForEach(command.params) { p in
                    GridRow {
                        Text(p.shownTitle)
                        VStack(alignment: .leading, spacing: 2) {
                            field(p)
                            if let b = bad[p.name] { Text(b).font(.caption).foregroundStyle(.red) }
                        }
                    }
                }
            }
            HStack {
                Spacer()
                Button("取消", role: .cancel) { dismiss() }.keyboardShortcut(.cancelAction)
                Button(title) { dismiss(); DispatchQueue.main.async { editor.runPlugin(command, file: file, asked: true) } }
                    .keyboardShortcut(.defaultAction).disabled(!bad.isEmpty)
            }
        }
        .padding(20)
        .frame(width: 360)
    }
    private var title: String {
        switch command.kind {
        case .draw: return "运行"
        case .save: return "导出"
        case .open: return "导入"
        }
    }
    @ViewBuilder private func field(_ p: Plugin.Param) -> some View {
        let value = Binding(get: { store.value(command.id, p) }, set: { bad[p.name] = store.setValue(command, p, $0) })
        if p.kind == .choice {
            Picker("", selection: value) { ForEach(p.options ?? [], id: \.value) { Text($0.title).tag($0.value) } }.labelsHidden().fixedSize()
        } else {
            LiveField(value: value.wrappedValue) { value.wrappedValue = $0 }.textFieldStyle(.roundedBorder)
        }
    }
}

/// 写自己的插件程序
struct PluginCodeSheet: View {
    @ObservedObject var editor: EditorModel
    let command: Plugin.Command?
    @State private var code: String
    /// 上次运行时的错
    @State private var last: String?
    @State private var copied = false
    @Environment(\.dismiss) private var dismiss

    init(editor: EditorModel, command: Plugin.Command?) {
        self.editor = editor; self.command = command
        _code = State(initialValue: command?.code ?? PluginGuide.sample)
        _last = State(initialValue: command.flatMap { PluginStore.shared.problems[$0.id] })
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(command == nil ? "新建命令" : "修改“\(command?.name ?? "")”").font(.headline)
            Text("用 JavaScript 写。不会写也没关系：把说明拷贝给 AI，告诉它你想要什么，再把它写的程序粘贴到这里。").font(.callout).foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            CodeEditor(text: $code)
                .frame(minHeight: 300)
                .overlay(RoundedRectangle(cornerRadius: 6).stroke(.quaternary))
            let wrong = Plugin.Command(code: code).problem
            if let problem = wrong ?? last { Text(problem).font(.callout).foregroundStyle(.red).textSelection(.enabled).fixedSize(horizontal: false, vertical: true) }
            HStack {
                Button(copied ? "已拷贝" : "拷贝给 AI 的说明") {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(PluginGuide.text, forType: .string)
                    copied = true
                }
                Spacer()
                Button("取消", role: .cancel) { dismiss() }.keyboardShortcut(.cancelAction)
                Button("存储") { save(run: false) }.disabled(wrong != nil)
                Button("存储并运行") { save(run: true) }.keyboardShortcut(.return, modifiers: .command).disabled(wrong != nil)
            }
        }
        .padding(20)
        .frame(width: 640)
        .onChange(of: code) { _, _ in last = nil; copied = false }
    }
    private func save(run: Bool) {
        guard let c = editor.saveMyCommand(command?.id, code: code).command else { return }
        dismiss()
        if run { DispatchQueue.main.async { editor.runPlugin(c) } }
    }
}

/// 写程序的输入框：等宽字体，不自动换引号、横线
private struct CodeEditor: View {
    @Binding var text: String
    var body: some View {
        #if os(macOS)
        PlainCodeView(text: $text)
        #else
        TextEditor(text: $text).font(.system(size: 13, design: .monospaced)).autocorrectionDisabled().textInputAutocapitalization(.never)
        #endif
    }
}

#if os(macOS)
private struct PlainCodeView: NSViewRepresentable {
    @Binding var text: String
    func makeCoordinator() -> Coordinator { Coordinator(self) }
    func makeNSView(context: Context) -> NSScrollView {
        let s = NSTextView.scrollableTextView(), v = s.documentView as! NSTextView
        v.isRichText = false; v.allowsUndo = true; v.usesFindBar = true
        v.isAutomaticQuoteSubstitutionEnabled = false; v.isAutomaticDashSubstitutionEnabled = false
        v.isAutomaticTextReplacementEnabled = false; v.isAutomaticSpellingCorrectionEnabled = false; v.isContinuousSpellCheckingEnabled = false
        v.font = .monospacedSystemFont(ofSize: 12, weight: .regular)
        v.textContainerInset = NSSize(width: 6, height: 8)
        v.setAccessibilityLabel("程序")
        v.string = text
        v.delegate = context.coordinator
        return s
    }
    func updateNSView(_ s: NSScrollView, context: Context) {
        context.coordinator.parent = self
        if let v = s.documentView as? NSTextView, v.string != text { v.string = text }
    }
    @MainActor final class Coordinator: NSObject, NSTextViewDelegate {
        var parent: PlainCodeView
        init(_ p: PlainCodeView) { parent = p }
        func textDidChange(_ n: Notification) { if let v = n.object as? NSTextView { parent.text = v.string } }
    }
}
#endif

/// 菜单里的插件命令（菜单栏、导出菜单、iPad 的菜单共用）
struct PluginMenuItems: View {
    let editor: EditorModel?
    /// 只列导出的
    var exportsOnly = false
    @ObservedObject private var store = PluginStore.shared
    var body: some View {
        ForEach(store.commands.filter { c in !exportsOnly || c.isExport }) { c in Button(c.title) { editor?.runPlugin(c) }.disabled(editor == nil) }
    }
}
