import SwiftUI
import AppKit
import GeoKernel

// MARK: - 输入框（能在光标处插入）

/// 记住最近获得焦点的输入框和它的光标位置，符号键插入到那里
@MainActor
final class MathFocus: ObservableObject {
    weak var field: NSTextField? { didSet { if field != nil { visual = nil } } }
    /// 可视化输入框（最近获得焦点的是它时，符号键插到它里面）
    weak var visual: VisualMathField.Coordinator? { didSet { if visual != nil { field = nil } } }
    var selection = NSRange(location: 0, length: 0)

    func remember(_ f: NSTextField) {
        field = f
        if let tv = f.currentEditor() as? NSTextView { selection = tv.selectedRange() }
    }

    /// 按模板插入：# 处放选中的文字。没有选中文字时光标停在 # 处；
    /// 有选中文字时光标跳到其后第一个空的 {} / () / []（例如 \frac{选中}{|}），没有就放到末尾。
    func insert(template: String) {
        if let v = visual { v.insert(MathFieldLatex.template(template)); return }
        guard let f = field, let window = f.window else { return }
        if f.currentEditor() == nil {
            window.makeFirstResponder(f)
            (f.currentEditor() as? NSTextView)?.setSelectedRange(selection)
        }
        guard let tv = f.currentEditor() as? NSTextView else { return }
        let ns = tv.string as NSString
        var sel = tv.selectedRange()
        sel.location = min(sel.location, ns.length)
        sel.length = min(sel.length, ns.length - sel.location)
        var chosen = ns.substring(with: sel)
        var tpl = template
        // 选中一段再点 x² / xⁿ：先括起来，(x+1)^{2}
        if tpl.hasPrefix("^"), !chosen.isEmpty {
            if chosen.count > 1 { chosen = "(" + chosen + ")" }
            tpl = chosen + tpl
            chosen = ""
        }
        let parts = tpl.components(separatedBy: "#")
        let head = parts[0], tail = parts.count > 1 ? parts[1...].joined() : ""
        let text = head + chosen + tail
        if tv.shouldChangeText(in: sel, replacementString: text) {
            tv.replaceCharacters(in: sel, with: text)
            tv.didChangeText()
        }
        var caret = sel.location + (head as NSString).length
        if parts.count == 1 {
            caret = sel.location + (text as NSString).length
        } else if !chosen.isEmpty {
            let t = tail as NSString
            let empty = ["{}", "()", "[]"].map { t.range(of: $0) }.filter { $0.location != NSNotFound }.min { $0.location < $1.location }
            caret += (chosen as NSString).length + (empty.map { $0.location + 1 } ?? t.length)
        }
        tv.setSelectedRange(NSRange(location: caret, length: 0))
        selection = tv.selectedRange()
    }
}

struct MathField: NSViewRepresentable {
    @Binding var text: String
    var placeholder: String = ""
    var focus: MathFocus
    var autofocus = false
    var fontSize: CGFloat = 15
    var onSubmit: () -> Void
    var onCancel: () -> Void
    /// 粘贴了好几行：返回 true 就不往框里粘
    var onPaste: ((String) -> Bool)?
    var onLeave: () -> Void = {}

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeNSView(context: Context) -> NSTextField {
        let f = NSTextField()
        f.font = .monospacedSystemFont(ofSize: fontSize, weight: .regular)
        f.placeholderString = placeholder
        f.bezelStyle = .roundedBezel
        f.isBezeled = true
        f.lineBreakMode = .byClipping
        f.cell?.isScrollable = true
        f.cell?.wraps = false
        f.delegate = context.coordinator
        f.stringValue = text
        if autofocus {
            DispatchQueue.main.async {
                guard let w = f.window else { return }
                w.makeFirstResponder(f)
                f.currentEditor()?.selectAll(nil)
                focus.remember(f)
            }
        }
        return f
    }

    func updateNSView(_ f: NSTextField, context: Context) {
        context.coordinator.parent = self
        if f.stringValue != text {
            if let tv = f.currentEditor() as? NSTextView {
                tv.string = text   // 保持在编辑状态（外部改了文字，例如点了范围按钮）
            } else {
                f.stringValue = text
            }
        }
    }

    @MainActor
    final class Coordinator: NSObject, NSTextFieldDelegate, NSTextViewDelegate {
        var parent: MathField
        init(_ p: MathField) { parent = p }

        func controlTextDidBeginEditing(_ obj: Notification) {
            if let f = obj.object as? NSTextField { parent.focus.remember(f) }
        }

        func controlTextDidChange(_ obj: Notification) {
            guard let f = obj.object as? NSTextField else { return }
            // 粘进来的换行还在：几行一起交出去
            if let onPaste = parent.onPaste, f.stringValue.contains(where: \.isNewline), onPaste(f.stringValue) { return }
            parent.text = f.stringValue
            parent.focus.remember(f)
        }

        func controlTextDidEndEditing(_ obj: Notification) {
            guard let f = obj.object as? NSTextField else { return }
            if parent.text != f.stringValue { parent.text = f.stringValue }
            parent.onLeave()
        }

        func control(_ control: NSControl, textView: NSTextView, doCommandBy sel: Selector) -> Bool {
            if let f = control as? NSTextField { parent.focus.field = f; parent.focus.selection = textView.selectedRange() }
            switch sel {
            case #selector(NSResponder.insertNewline(_:)):
                parent.text = textView.string
                parent.onSubmit()
                return true
            case #selector(NSResponder.cancelOperation(_:)):
                parent.onCancel()
                return true
            default:
                return false
            }
        }
    }
}
