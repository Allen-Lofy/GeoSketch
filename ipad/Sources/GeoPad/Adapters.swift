import SwiftUI
import AppKit
import GeoKernel
import UniformTypeIdentifiers

// Mac 面板在 iPad 上缺的零件：名字、用法和 Mac 上一样，里面换成 UIKit

/// Mac 写法的包装视图：实现 makeNSView、updateNSView 就行
@MainActor @preconcurrency
protocol NSViewRepresentable: UIViewRepresentable where UIViewType == NSViewType {
    associatedtype NSViewType: UIView
    func makeNSView(context: Context) -> NSViewType
    func updateNSView(_ v: NSViewType, context: Context)
    static func dismantleNSView(_ v: NSViewType, coordinator: Coordinator)
}
extension NSViewRepresentable {
    func makeUIView(context: Context) -> NSViewType { makeNSView(context: context) }
    func updateUIView(_ v: NSViewType, context: Context) { updateNSView(v, context: context) }
    static func dismantleUIView(_ v: NSViewType, coordinator: Coordinator) { dismantleNSView(v, coordinator: coordinator) }
    static func dismantleNSView(_ v: NSViewType, coordinator: Coordinator) {}
}

extension Color { init(nsColor: UIColor) { self.init(uiColor: nsColor) } }
extension Image { init(nsImage: UIImage) { self.init(uiImage: nsImage) } }
extension ToggleStyle where Self == SwitchToggleStyle { static var checkbox: SwitchToggleStyle { .init() } }

/// SwiftUI 里的 LaTeX 预览（和画布使用同一套渲染，支持中文）
struct LatexView: UIViewRepresentable {
    @ObservedObject private var settings = SettingsStore.shared
    var latex: String
    var fontSize: CGFloat = 20
    var color: UIColor = .black
    var leading = false

    final class PreviewView: UIView {
        var latex = "", fontSize: CGFloat = 20, color = UIColor.black, leading = false
        override init(frame: CGRect) { super.init(frame: frame); backgroundColor = .clear; contentMode = .redraw; isUserInteractionEnabled = false }
        required init?(coder: NSCoder) { fatalError() }
        override func draw(_ rect: CGRect) {
            guard !latex.isEmpty, let ctx = UIGraphicsGetCurrentContext() else { return }
            let r = LatexRenderer.shared, item = r.item(latex, size: fontSize, color: RGBA(color.resolvedColor(with: traitCollection)))
            let k = min(1, (bounds.width - 8) / max(item.size.width, 1), (bounds.height - 4) / max(item.size.height, 1))
            ctx.translateBy(x: leading ? 0 : bounds.midX - item.size.width * k / 2, y: bounds.midY + item.size.height * k / 2)
            ctx.scaleBy(x: k, y: -k)
            r.draw(item, at: .zero, in: ctx)
        }
        override func traitCollectionDidChange(_ old: UITraitCollection?) { super.traitCollectionDidChange(old); setNeedsDisplay() }
    }
    func makeUIView(context: Context) -> PreviewView { PreviewView() }
    func updateUIView(_ v: PreviewView, context: Context) {
        v.latex = latex; v.fontSize = fontSize; v.color = color; v.leading = leading
        v.setNeedsDisplay()
    }
}

enum StatusBar { static func rateTitle(_ r: Double) -> String { "×" + AxesLayoutFormat.format(r, decimals: 2) } }
enum SpaceViewControls {
    static let presets: [(SpaceView.Preset, String, String)] = [(.oblique, "斜二测", ""), (.front, "正视", ""), (.side, "侧视", ""), (.top, "俯视", ""), (.isometric, "等轴测", "")]
}

// MARK: 输入框

/// 记住最近获得焦点的输入框，符号键插入到那里
@MainActor
final class MathFocus: ObservableObject {
    weak var field: UITextField? { didSet { if field != nil { visual = nil } } }
    weak var visual: VisualMathField.Coordinator? { didSet { if visual != nil { field = nil } } }

    /// 按模板插入：# 处放选中的文字；没有选中文字时光标停在 # 处
    func insert(template: String) {
        if let v = visual { v.insert(MathFieldLatex.template(template)); return }
        guard let f = field else { return }
        if !f.isFirstResponder { f.becomeFirstResponder() }
        guard let range = f.selectedTextRange else { return }
        var chosen = f.text(in: range) ?? "", tpl = template
        if tpl.hasPrefix("^"), !chosen.isEmpty {
            tpl = (chosen.count > 1 ? "(" + chosen + ")" : chosen) + tpl
            chosen = ""
        }
        let parts = tpl.components(separatedBy: "#")
        let head = parts[0], tail = parts.dropFirst().joined()
        let start = f.offset(from: f.beginningOfDocument, to: range.start)
        f.replace(range, withText: head + chosen + tail)
        let caret = start + (head as NSString).length + (parts.count == 1 ? 0 : (chosen as NSString).length)
        if let p = f.position(from: f.beginningOfDocument, offset: caret) { f.selectedTextRange = f.textRange(from: p, to: p) }
        f.sendActions(for: .editingChanged)
    }
}

struct MathField: UIViewRepresentable {
    @Binding var text: String
    var placeholder: String = ""
    var focus: MathFocus
    var autofocus = false
    var fontSize: CGFloat = 15
    var onSubmit: () -> Void
    var onCancel: () -> Void

    func makeCoordinator() -> Coordinator { Coordinator(self) }
    func makeUIView(context: Context) -> UITextField {
        let f = UITextField()
        f.font = .monospacedSystemFont(ofSize: fontSize + 2, weight: .regular)
        f.placeholder = placeholder
        f.borderStyle = .roundedRect
        f.autocorrectionType = .no; f.autocapitalizationType = .none; f.smartDashesType = .no; f.smartQuotesType = .no; f.spellCheckingType = .no
        f.returnKeyType = .done
        f.delegate = context.coordinator
        f.text = text
        f.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        f.addTarget(context.coordinator, action: #selector(Coordinator.changed(_:)), for: .editingChanged)
        if autofocus { DispatchQueue.main.async { f.becomeFirstResponder(); f.selectAll(nil); focus.field = f } }
        return f
    }
    func updateUIView(_ f: UITextField, context: Context) {
        context.coordinator.parent = self
        if f.text != text { f.text = text }
    }

    @MainActor
    final class Coordinator: NSObject, UITextFieldDelegate {
        var parent: MathField
        init(_ p: MathField) { parent = p }
        @objc func changed(_ f: UITextField) { parent.text = f.text ?? "" }
        func textFieldDidBeginEditing(_ f: UITextField) { parent.focus.field = f }
        func textFieldShouldReturn(_ f: UITextField) -> Bool { parent.text = f.text ?? ""; parent.onSubmit(); return true }
    }
}

// MARK: 还没搬过来的

/// AI 助手：下一步再搬
@MainActor final class Assistant: ObservableObject {
    @Published var items: [Int] = []
    func clear() {}
}
struct AssistantView: View {
    let editor: EditorModel, assistant: Assistant
    var body: some View { ContentUnavailableView("AI 助手还没搬到 iPad", systemImage: "sparkles") }
}

// MARK: 插件程序要读的文件

extension PluginHost {
    private final class Picker: NSObject, UIDocumentPickerDelegate {
        let done: (String, Data) -> Void
        init(_ d: @escaping (String, Data) -> Void) { done = d }
        func documentPicker(_ c: UIDocumentPickerViewController, didPickDocumentsAt urls: [URL]) {
            guard let u = urls.first else { return }
            let open = u.startAccessingSecurityScopedResource()
            defer { if open { u.stopAccessingSecurityScopedResource() } }
            if let d = try? Data(contentsOf: u) { done(u.lastPathComponent, d) } else { EditorModel.current?.status.message = "读不了这个文件" }
        }
    }
    private static var picker: Picker?

    static func pick(_ types: [String], _ done: @escaping (String, Data) -> Void) {
        let c = UIDocumentPickerViewController(forOpeningContentTypes: types.compactMap { UTType(filenameExtension: $0) }), p = Picker(done)
        picker = p
        c.delegate = p
        var top = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first { $0.activationState == .foregroundActive }?.keyWindow?.rootViewController
        while let n = top?.presentedViewController, !n.isBeingDismissed { top = n }
        top?.present(c, animated: true)
    }
}
