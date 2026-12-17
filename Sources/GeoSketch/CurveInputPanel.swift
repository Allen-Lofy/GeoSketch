import SwiftUI
import AppKit
import GeoKernel

// MARK: - 曲线输入面板
//
// 选中“函数”工具或编辑曲线时停靠在画布下方（不挡画布）：
// · 输入框里直接打字（x^2、sin x、2pi、√x、x² 都行），输入的同时曲线实时画在画布上；
// · 右边的符号键插入到光标处：函数自动带括号、光标停在括号里；先选中一段再点，会把它包起来；
// · 回车确定，Esc 取消，Tab 在输入框之间切换。

struct CurveInputPanel: View {
    @ObservedObject var editor: EditorModel
    let editing: UUID?

    enum Mode: Hashable { case graph, parametric, polar, conic }

    @ObservedObject private var settings = SettingsStore.shared
    private var visual: Bool { settings.value.visualFormula && VisualMathField.available }

    @StateObject private var focus = MathFocus()
    @State private var candidates: [String: FormulaCandidate] = [:]
    @State private var activeField = ""
    private var candidate: FormulaCandidate? { candidates[activeField] ?? candidates.values.first }
    @State private var mode: Mode = .graph
    @State private var expr = "x^2-2x"
    @State private var xExpr = "cos(t)"
    @State private var yExpr = "sin(t)"
    @State private var rExpr = #"2\cos\theta "#
    @State private var minText = ""
    @State private var maxText = ""
    @State private var autoLabel = SettingsStore.shared.value.labelFunctions
    // 圆锥曲线
    @State private var conicKind: ConicKind = .ellipse
    @State private var vertical = false
    @State private var aText = "3"
    @State private var bText = "2"
    @State private var hText = "0"
    @State private var kText = "0"
    @State private var loaded = false

    @State private var showingKeypad = false

    private var keypad: some View {
        MathKeypad(focus: focus, variable: mode == .parametric ? "t" : (mode == .polar ? "θ" : "x"),
                   sliders: editor.solved.variables.keys.sorted())
            .padding(10)
    }

    var body: some View {
        GeometryReader { panel in
            // 给公式、范围控件留出固定的最小空间。缩窄时只移动键盘，保持 WebView 和光标。
            let docked = panel.size.width >= 720
            HStack(alignment: .top, spacing: 0) {
                GeometryReader { content in
                    let width = content.size.width
                    let previewWidth = min(250, width - (mode == .conic ? 368 : 316))
                    VStack(alignment: .leading, spacing: 9) {
                        HStack(spacing: 10) {
                            Picker("", selection: $mode) {
                                Text("y = f(x)").tag(Mode.graph)
                                Text("参数方程").tag(Mode.parametric)
                                Text("极坐标").tag(Mode.polar)
                                Text("圆锥曲线").tag(Mode.conic)
                            }
                            .pickerStyle(.segmented)
                            .labelsHidden()
                            .frame(maxWidth: 360)
                            .disabled(editing != nil)
                            Spacer(minLength: 0)
                            if docked || width >= 485 {
                                Text(editing == nil ? "新建曲线" : "编辑曲线")
                                    .font(.callout).foregroundStyle(.secondary).fixedSize()
                            }
                            if !docked {
                                Button("符号") { showingKeypad.toggle() }
                                    .popover(isPresented: $showingKeypad) { keypad }
                            }
                        }
                        HStack(spacing: 12) {
                            VStack(alignment: .leading, spacing: 6) { fields }
                                .frame(maxWidth: .infinity)
                            if previewWidth >= 86 { preview(width: previewWidth) }
                        }
                        footer(width: width, hasPreview: previewWidth >= 86)
                    }
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 10)
                if docked {
                    Divider()
                    keypad
                }
            }
        }
        .frame(height: 206)
        .background(.bar)
        .onAppear { load(); push() }
        .onDisappear { editor.curvePreview = nil }
        .onChange(of: previewKey) { _, _ in push() }
        .onChange(of: candidate) { _, _ in push() }
    }

    // MARK: 输入区

    @ViewBuilder
    private var fields: some View {
        switch mode {
        case .graph:
            row("y =", $expr, autofocus: true)
            domainRow("x 从", "不限", "不限", presets: [("不限", "", ""), ("x ≥ 0", "0", ""), ("−5 ~ 5", "-5", "5"), ("0 ~ 2π", "0", #"2\pi"#)])
        case .parametric:
            row("x(t) =", $xExpr, autofocus: true)
            row("y(t) =", $yExpr)
            domainRow("t 从", "0", "2pi", presets: [("0 ~ 2π", "0", #"2\pi"#), ("−π ~ π", #"-\pi"#, #"\pi"#), ("0 ~ 1", "0", "1"), ("−5 ~ 5", "-5", "5")])
        case .polar:
            row("ρ =", $rExpr, autofocus: true)
            domainRow("θ 从", "0", "2pi", presets: [("0 ~ 2π", "0", #"2\pi"#), ("0 ~ π", "0", #"\pi"#), ("0 ~ 4π", "0", #"4\pi"#), ("−π ~ π", #"-\pi"#, #"\pi"#)])
        case .conic:
            HStack(spacing: 8) {
                Picker("", selection: $conicKind) {
                    ForEach(ConicKind.allCases, id: \.self) { Text($0.title).tag($0) }
                }
                .pickerStyle(.segmented).labelsHidden().frame(width: 190)
                Picker("", selection: $vertical) {
                    Text(conicKind == .parabola ? "开口沿 x 轴" : "焦点在 x 轴").tag(false)
                    Text(conicKind == .parabola ? "开口沿 y 轴" : "焦点在 y 轴").tag(true)
                }
                .labelsHidden().frame(width: 120)
            }
            HStack(spacing: 10) {
                if conicKind == .parabola {
                    small("p =", $aText, autofocus: true)
                } else {
                    small("a =", $aText, autofocus: true)
                    small("b =", $bText)
                }
                small(conicKind == .parabola ? "顶点 (" : "中心 (", $hText)
                small(",", $kText)
                Text(")").font(.callout)
            }
        }
    }

    /// 空白函数框补全时可以试画示例。只有明确选用示例才写入输入框。
    private var example: String? {
        guard mode == .graph else { return nil }
        if let candidate { return candidate.standalone ? candidate.example : nil }
        return [#"\int"#, #"\intop"#].contains(expr) ? MathKeys.integralExample : nil
    }

    private func preview(width: CGFloat) -> some View {
        Group {
            if let example {
                LatexView(latex: "y=" + example, fontSize: 19)
                    .overlay(alignment: .topLeading) {
                        Text("示例").font(.caption2).foregroundStyle(Color.gray).padding(5)
                    }
            } else if let candidate {
                CandidatePreview(item: candidate, size: 26)
            } else {
                LatexView(latex: previewLatex, fontSize: 19)
            }
        }
        .frame(width: width, height: 74)
        .background(Color.white)
        .clipShape(RoundedRectangle(cornerRadius: 6))
        .overlay(RoundedRectangle(cornerRadius: 6).stroke(Color.primary.opacity(0.12)))
    }

    private func footer(width: CGFloat, hasPreview: Bool) -> some View {
        HStack(spacing: 8) {
            if let candidate {
                CandidateControls(item: candidate).layoutPriority(1)
                if !hasPreview && !candidate.name.isEmpty {
                    CandidatePreview(item: candidate, size: 17)
                        .frame(width: 38, height: 23).background(.white, in: RoundedRectangle(cornerRadius: 4))
                } else if width >= 500 {
                    Text("↑ ↓ 切换，回车补全").font(.caption).foregroundStyle(.secondary).lineLimit(1)
                }
            } else if example != nil {
                Text(width < 420 ? "补全积分或使用示例" : "请补全定积分，如 ∫₀ˣ t dt").font(.callout).lineLimit(1)
            } else if let error {
                Label(error, systemImage: "exclamationmark.circle").foregroundStyle(.red).font(.callout).lineLimit(1)
            } else {
                Text(#"回车确定 · Esc 取消 · LaTeX 写法：\sqrt{x}、\frac{1}{x}、\lfloor x\rfloor；也可以用滑块名字作参数"#)
                    .font(.caption).foregroundStyle(.secondary).lineLimit(1)
            }
            Spacer(minLength: 8)
            if let example {
                Button("使用示例") {
                    if let candidate { candidate.field?.useExample(example) } else { expr = example }
                }
                .help(example)
            } else if mode != .parametric && candidate == nil {
                Toggle("方程作为标注", isOn: $autoLabel).toggleStyle(.checkbox).font(.callout)
            }
            Button("取消", action: cancel)
            if candidate == nil {
                Button("确定", action: commit)
                    .buttonStyle(.borderedProminent)
                    .disabled(error != nil)
            }
        }
    }

    /// 方程的输入框：按设置用可视化编辑或纯 LaTeX
    @ViewBuilder
    private func exprField(_ name: String, _ text: Binding<String>, autofocus: Bool) -> some View {
        if visual {
            VisualMathField(text: text, expression: true, fontSize: 16, autofocus: autofocus, focus: focus,
                            onCommand: { command in
                                if command != nil { activeField = name }
                                candidates[name] = command
                            }, onSubmit: commit, onCancel: cancel)
                .onDisappear { candidates[name] = nil }
                .background(Color(nsColor: .textBackgroundColor))
                .clipShape(RoundedRectangle(cornerRadius: 5))
                .overlay(RoundedRectangle(cornerRadius: 5).stroke(Color.secondary.opacity(0.35)))
        } else {
            MathField(text: text, focus: focus, autofocus: autofocus, onSubmit: commit, onCancel: cancel)
        }
    }

    private func row(_ title: String, _ text: Binding<String>, autofocus: Bool = false) -> some View {
        HStack(spacing: 8) {
            Text(title).font(.system(size: 15, design: .serif)).italic().frame(width: 52, alignment: .trailing)
            exprField(title, text, autofocus: autofocus).frame(maxWidth: .infinity).frame(height: visual ? 44 : 26)
        }
    }

    private func small(_ title: String, _ text: Binding<String>, autofocus: Bool = false) -> some View {
        HStack(spacing: 4) {
            Text(title).font(.callout)
            MathField(text: text, focus: focus, autofocus: autofocus, fontSize: 13, onSubmit: commit, onCancel: cancel)
                .frame(width: 64, height: 24)
        }
    }

    private func domainRow(_ title: String, _ lo: String, _ hi: String, presets: [(String, String, String)]) -> some View {
        HStack(spacing: 6) {
            Text(title).font(.callout).frame(width: 52, alignment: .trailing)
            MathField(text: $minText, placeholder: lo, focus: focus, fontSize: 13, onSubmit: commit, onCancel: cancel)
                .frame(width: 66, height: 24)
            Text("到").font(.callout).fixedSize()
            MathField(text: $maxText, placeholder: hi, focus: focus, fontSize: 13, onSubmit: commit, onCancel: cancel)
                .frame(width: 66, height: 24)
            Menu("常用范围") {
                ForEach(presets, id: \.0) { p in
                    Button(p.0) { minText = p.1; maxText = p.2 }
                }
            }
            .menuStyle(.borderlessButton)
            .fixedSize()
            .font(.callout)
            Spacer(minLength: 0)
        }
    }

    // MARK: 解析

    /// 可用的变量：所有滑块
    private var variables: [String: Double] { editor.solved.variables }

    private func number(_ s: String) -> Double?? {
        let t = s.trimmingCharacters(in: .whitespaces)
        if t.isEmpty { return .some(nil) }
        guard let e = try? ExprParser.parse(t), let v = try? e.evaluate(EvalContext(variables: variables)), v.isFinite else { return nil }
        return .some(v)
    }

    private var error: String? {
        do {
            switch mode {
            case .parametric:
                var v = variables; v["t"] = 0.5
                _ = try ExprParser.parse(xExpr).evaluate(EvalContext(variables: v))
                _ = try ExprParser.parse(yExpr).evaluate(EvalContext(variables: v))
                guard let a = number(minText.isEmpty ? "0" : minText), let b = number(maxText.isEmpty ? "2pi" : maxText),
                      let lo = a, let hi = b, hi > lo else { return "参数范围不正确" }
            case .polar:
                var v = variables; v["theta"] = 0.5; v["t"] = 0.5
                _ = try ExprParser.parse(rExpr).evaluate(EvalContext(variables: v))
                guard let a = number(minText.isEmpty ? "0" : minText), let b = number(maxText.isEmpty ? "2pi" : maxText),
                      let lo = a, let hi = b, hi > lo else { return "θ 的范围不正确" }
            case .graph:
                var v = variables; v["x"] = 0.5
                _ = try ExprParser.parse(expr).evaluate(EvalContext(variables: v))
                guard let a = number(minText), let b = number(maxText) else { return "定义域不正确" }
                if let lo = a, let hi = b, hi <= lo { return "定义域不正确" }
            case .conic:
                for (name, t) in [("a", aText), ("b", bText), ("h", hText), ("k", kText)] where !(conicKind == .parabola && name == "b") {
                    let v = try ExprParser.parse(t).evaluate(EvalContext(variables: variables))
                    if conicKind == .parabola, name == "a", v == 0 { return "p 不能为 0" }
                    if conicKind != .parabola, name == "a" || name == "b", v <= 0 { return "a、b 需要大于 0" }
                }
            }
            return nil
        } catch let e as ExprError {
            return e.message
        } catch {
            return error.localizedDescription
        }
    }

    private func tex(_ s: String) -> String { (try? ExprParser.parse(s).latex) ?? s }

    /// (x−h)² 之类
    private func shifted(_ v: String, _ c: String) -> String {
        if let n = number(c) ?? nil, n == 0 { return "\(v)^2" }
        if let n = number(c) ?? nil, n < 0 { return "(\(v)+\(AxesLayoutFormat.format(-n)))^2" }
        return "(\(v)-\(tex(c)))^2"
    }

    private func squared(_ s: String) -> String {
        if let n = number(s) ?? nil { return AxesLayoutFormat.format(n * n) }
        return "\(tex(s))^2"
    }

    private var previewLatex: String {
        switch mode {
        case .parametric:
            return "\\left\\{\\begin{matrix}x=\(tex(xExpr))\\\\y=\(tex(yExpr))\\end{matrix}\\right."
        case .graph:
            return "y=" + tex(expr)
        case .polar:
            return "\\rho=" + tex(rExpr)
        case .conic:
            let (u, w) = vertical ? ("y", "x") : ("x", "y")
            let (cu, cw) = vertical ? (kText, hText) : (hText, kText)
            switch conicKind {
            case .ellipse, .hyperbola:
                let sign = conicKind == .ellipse ? "+" : "-"
                return "\\frac{\(shifted(u, cu))}{\(squared(aText))}\(sign)\\frac{\(shifted(w, cw))}{\(squared(bText))}=1"
            case .parabola:
                let p2 = (number(aText) ?? nil).map { AxesLayoutFormat.format(2 * $0) } ?? "2\(tex(aText))"
                let lin = (number(cu) ?? nil) == 0 ? u : "(\(u)-\(tex(cu)))"
                return "\(shifted(w, cw))=\(p2)\(lin)"
            }
        }
    }

    private var definition: Definition? {
        guard error == nil else { return nil }
        switch mode {
        case .parametric:
            let lo = (number(minText.isEmpty ? "0" : minText) ?? nil) ?? 0
            let hi = (number(maxText.isEmpty ? "2pi" : maxText) ?? nil) ?? 2 * .pi
            return .parametric(x: xExpr, y: yExpr, tMin: lo, tMax: hi)
        case .graph:
            return .function(expr: expr, xMin: number(minText) ?? nil, xMax: number(maxText) ?? nil)
        case .polar:
            let lo = (number(minText.isEmpty ? "0" : minText) ?? nil) ?? 0
            let hi = (number(maxText.isEmpty ? "2pi" : maxText) ?? nil) ?? 2 * .pi
            return .polarCurve(expr: rExpr, tMin: lo, tMax: hi)
        case .conic:
            return .conicEquation(kind: conicKind, a: aText, b: bText, h: hText, k: kText, vertical: vertical)
        }
    }

    private var previewKey: String {
        [String(describing: mode), expr, xExpr, yExpr, rExpr, minText, maxText, conicKind.rawValue, "\(vertical)",
         aText, bText, hText, kText].joined(separator: "\u{1}")
    }

    /// 示例仅用于预览，提交始终校验完整的输入。
    private func push() {
        guard loaded else { return }
        if let example {
            editor.curvePreview = .function(expr: example, xMin: number(minText) ?? nil, xMax: number(maxText) ?? nil)
        } else {
            editor.curvePreview = candidate == nil ? definition : nil
        }
    }

    private func load() {
        defer { loaded = true }
        guard let id = editing, let obj = editor.sketch[id] else { return }
        func fmt(_ v: Double?) -> String { v.map { AxesLayoutFormat.format($0) } ?? "" }
        autoLabel = obj.label.visible && obj.label.text != nil
        switch obj.definition {
        case .function(let e, let a, let b):
            mode = .graph; expr = e; minText = fmt(a); maxText = fmt(b)
        case .parametric(let x, let y, let a, let b):
            mode = .parametric; xExpr = x; yExpr = y; minText = fmt(a); maxText = fmt(b)
        case .polarCurve(let e, let a, let b):
            mode = .polar; rExpr = e; minText = a == 0 ? "" : fmt(a); maxText = abs(b - 2 * .pi) < 1e-12 ? "" : fmt(b)
        case .conicEquation(let k, let a, let b, let h, let kk, let v):
            mode = .conic; conicKind = k; aText = a; bText = b; hText = h; kText = kk; vertical = v
        default: break
        }
    }

    private func cancel() { editor.closeCurveInput() }

    private func commit() {
        guard candidate == nil else { return }
        guard let def = definition else { NSSound.beep(); return }
        let label: String? = (mode != .parametric && autoLabel) ? previewLatex : nil
        editor.commitFunction(edit: editing, definition: def, label: label)
        editor.closeCurveInput()
    }
}

// MARK: - 符号键盘

struct MathKeypad: View {
    @ObservedObject var focus: MathFocus
    var variable: String
    var sliders: [String]

    private var rows: [[MathKeys.Key]] { MathKeys.rows(variable) }

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            ForEach(rows.indices, id: \.self) { r in
                HStack(spacing: 4) {
                    ForEach(rows[r], id: \.label) { k in key(k) }
                }
            }
            if !sliders.isEmpty {
                HStack(spacing: 4) {
                    Text("滑块").font(.caption).foregroundStyle(.secondary)
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 4) {
                            ForEach(sliders, id: \.self) { name in
                                key((name, name, "滑块 \(name)"))
                            }
                        }
                    }
                }
                .frame(width: 266, height: 23)
            }
        }
    }

    private func key(_ k: MathKeys.Key) -> some View {
        Button {
            focus.insert(template: k.template)
        } label: {
            Text(k.label)
                .font(k.label.count > 3 ? .system(size: 11) : .system(size: 14, design: .serif))
                .frame(width: 50, height: 23)
                .contentShape(Rectangle())
        }
        .buttonStyle(KeyStyle())
        .focusable(false)
        .help(k.help.isEmpty ? k.template.replacingOccurrences(of: "#", with: "x") : k.help)
    }

    struct KeyStyle: ButtonStyle {
        func makeBody(configuration: Configuration) -> some View {
            configuration.label
                .background(RoundedRectangle(cornerRadius: 6)
                    .fill(configuration.isPressed ? Color.accentColor.opacity(0.25) : Color(nsColor: .controlBackgroundColor)))
                .overlay(RoundedRectangle(cornerRadius: 6).stroke(Color.primary.opacity(0.12)))
        }
    }
}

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
            parent.text = f.stringValue
            parent.focus.remember(f)
        }

        func controlTextDidEndEditing(_ obj: Notification) {
            guard let f = obj.object as? NSTextField else { return }
            parent.text = f.stringValue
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
