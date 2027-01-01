import SwiftUI
import AppKit
import WebKit
import GeoKernel

/// MathLive 当前高亮项。只把选中的一项带出 WebView，列表再长也不会挤掉当前命令。
struct FormulaCandidate: Equatable {
    // 参数方程有两个输入框，点候选按钮时应回到产生它的那一个。
    weak var field: VisualMathField.Coordinator?
    let name: String
    let symbol: String
    let index: Int
    let count: Int
    let standalone: Bool

    var example: String? {
        switch name {
        case #"\int"#, #"\intop"#: return MathKeys.integralExample
        case #"\sin"#, #"\cos"#, #"\tan"#, #"\sinh"#, #"\cosh"#, #"\tanh"#, #"\ln"#, #"\exp"#: return name + "(x)"
        case #"\sqrt"#: return #"\sqrt{x}"#
        case #"\frac"#: return #"\frac{1}{x}"#
        default: return nil
        }
    }
}

struct CandidatePreview: View {
    let item: FormulaCandidate
    let size: CGFloat

    var body: some View {
        if item.name.isEmpty {
            Text("继续输入命令…").font(.callout).foregroundStyle(Color.gray)
        } else if LatexRenderer.shared.item(item.name, size: size, color: .black).errorText == nil {
            LatexView(latex: item.name, fontSize: size)
        } else if !item.symbol.isEmpty && !item.symbol.contains("\\") {
            Text(item.symbol).font(.system(size: size, design: .serif)).foregroundStyle(Color.black)
        } else {
            Text("填入参数后预览").font(.callout).foregroundStyle(Color.gray)
        }
    }
}

struct CandidateControls: View {
    let item: FormulaCandidate

    var body: some View {
        HStack(spacing: 6) {
            Button { item.field?.perform("geo.step(-1)") } label: { Image(systemName: "chevron.up") }
                .disabled(item.count < 2).help("上一项 ↑")
            Button { item.field?.perform("geo.step(1)") } label: { Image(systemName: "chevron.down") }
                .disabled(item.count < 2).help("下一项 ↓")
            if item.name.isEmpty {
                Text("继续输入命令…").foregroundStyle(.secondary)
            } else {
                Button { item.field?.perform("geo.complete()") } label: {
                    Text(item.name).font(.system(.callout, design: .monospaced)).lineLimit(1)
                }
                .buttonStyle(.borderedProminent).help("回车补全")
                Text("\(item.index + 1)/\(item.count)").monospacedDigit().foregroundStyle(.secondary)
            }
        }
        .controlSize(.small).focusable(false)
    }
}

/// 可视化公式输入框（MathLive，在 WKWebView 里运行）：直接看到排好的公式，/ 变分式、^ 变上标，
/// 打 \ 开头的命令有补全。绑定的是 GeoSketch 存的 LaTeX（实时数值 {{…}} 在框里显示成小方框）。
/// 组件在 Contents/Resources/MathLive（开发时在仓库的 Resources/MathLive）
struct VisualMathField: NSViewRepresentable {
    @Binding var text: String
    @ObservedObject private var settings = SettingsStore.shared
    /// 曲线方程：输出交给表达式解析器
    var expression = false
    var fontSize: CGFloat = 18
    var placeholder = ""
    var autofocus = false
    /// 获得光标时全选；写了一半的（y=）把光标放在最后
    var selectsAll = true
    /// 符号键插到最近获得焦点的输入框
    var focus: MathFocus? = nil
    var onCommand: (FormulaCandidate?) -> Void = { _ in }
    var onSubmit: () -> Void = {}
    var onCancel: () -> Void = {}
    /// 粘贴了好几行：返回 true 就不往框里粘
    var onPaste: ((String) -> Bool)?
    /// 光标去了窗口里别的地方
    var onLeave: () -> Void = {}

    static let resourceDir: URL? = {
        let fm = FileManager.default
        var candidates: [URL] = []
        if let r = Bundle.main.resourceURL { candidates.append(r.appendingPathComponent("MathLive")) }
        candidates.append(URL(fileURLWithPath: #filePath).deletingLastPathComponent()
            .deletingLastPathComponent().deletingLastPathComponent().appendingPathComponent("Resources/MathLive"))
        return candidates.first { fm.fileExists(atPath: $0.appendingPathComponent("editor.html").path) }
    }()

    /// 找不到组件时退回普通输入框
    static var available: Bool { resourceDir != nil }

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeNSView(context: Context) -> WKWebView {
        let cfg = WKWebViewConfiguration()
        cfg.userContentController.add(WeakHandler(context.coordinator), name: "geo")
        let w = WKWebView(frame: .zero, configuration: cfg)
        #if os(macOS)
        w.setValue(false, forKey: "drawsBackground")
        w.allowsMagnification = false
        #else
        w.isOpaque = false
        w.backgroundColor = .clear
        w.scrollView.isScrollEnabled = false
        w.scrollView.backgroundColor = .clear
        #endif
        context.coordinator.web = w
        if let dir = Self.resourceDir {
            w.loadFileURL(dir.appendingPathComponent("editor.html"), allowingReadAccessTo: dir)
        }
        return w
    }

    func updateNSView(_ w: WKWebView, context: Context) {
        let c = context.coordinator
        c.parent = self
        guard c.ready else { return }
        if text != c.value || c.macroSource != settings.value.latexMacros { c.value = text; c.push() }
        if fontSize != c.shownSize { c.shownSize = fontSize; c.js("geo.size(\(fontSize))") }
    }

    static func dismantleNSView(_ w: WKWebView, coordinator: Coordinator) {
        w.configuration.userContentController.removeScriptMessageHandler(forName: "geo")
    }

    @MainActor
    final class Coordinator: NSObject, WKScriptMessageHandler {
        var parent: VisualMathField
        weak var web: WKWebView?
        var ready = false
        /// 框里现在的内容（存的写法）
        var value = ""
        var shownSize: CGFloat = 0
        init(_ p: VisualMathField) { parent = p }

        func js(_ s: String) { web?.evaluateJavaScript(s, completionHandler: nil) }
        static func quote(_ s: String) -> String {
            let d = (try? JSONEncoder().encode([s])).map { String(decoding: $0, as: UTF8.self) } ?? "[\"\"]"
            return String(d.dropFirst().dropLast())
        }
        var macroSource: String?
        func push() {
            let settings = parent.settings
            let text = Self.quote(MathFieldLatex.toField(value, expression: parent.expression))
            if macroSource != settings.value.latexMacros, let data = try? JSONEncoder().encode(settings.macros.mathLive) {
                macroSource = settings.value.latexMacros
                js("geo.set(\(text), \(String(decoding: data, as: UTF8.self)))")
            } else {
                js("geo.set(\(text))")
            }
        }

        private func focusWeb() {
            guard let w = web else { return }
            #if os(macOS)
            w.window?.makeFirstResponder(w)
            #else
            w.becomeFirstResponder()
            #endif
        }

        func perform(_ script: String) {
            focusWeb()
            js(script)
        }

        func useExample(_ example: String) { perform("geo.useExample(\(Self.quote(example)))") }
        func insert(_ template: String) { perform("geo.insert(\(Self.quote(template)))") }
        /// MathLive 的编辑命令（deleteBackward、moveToNextChar……）
        func command(_ name: String) { perform("geo.cmd(\(Self.quote(name)))") }
        /// iPad：网页准备好以后挂上原生公式键盘
        static var attach: ((WKWebView, Coordinator) -> Void)?

        func userContentController(_ uc: WKUserContentController, didReceive message: WKScriptMessage) {
            guard let body = message.body as? [String: Any], let t = body["t"] as? String else { return }
            switch t {
            case "ready":
                ready = true
                if let w = web { Self.attach?(w, self) }
                value = parent.text
                shownSize = parent.fontSize
                js("geo.size(\(parent.fontSize))")
                if parent.expression { js("expressionTyping(mf)") }
                if parent.onPaste != nil { js("geo.takesLines = true") }
                if !parent.placeholder.isEmpty { js("geo.placeholder(\(Self.quote(parent.placeholder)))") }
                push()
                if parent.autofocus {
                    focusWeb()
                    js("geo.focus(\(parent.selectsAll))")
                    parent.focus?.visual = self
                }
            case "command":
                parent.focus?.visual = self
                parent.onCommand(FormulaCandidate(field: self, name: body["v"] as? String ?? "",
                                                    symbol: body["symbol"] as? String ?? "",
                                                    index: body["index"] as? Int ?? -1,
                                                    count: body["count"] as? Int ?? 0,
                                                    standalone: body["standalone"] as? Bool ?? false))
            case "input":
                parent.onCommand(nil)
                let v = MathFieldLatex.fromField(body["v"] as? String ?? "", expression: parent.expression)
                value = v
                if parent.text != v { parent.text = v }
            case "focus":
                parent.focus?.visual = self
            case "submit": parent.onSubmit()
            case "cancel": parent.onCancel()
            case "paste": _ = parent.onPaste?(body["v"] as? String ?? "")
            case "leave":
                #if os(macOS)
                // 切到别的窗口、别的软件不算离开
                DispatchQueue.main.async { [weak self] in
                    guard let self, let w = self.web, let win = w.window, win.isKeyWindow, let r = win.firstResponder as? NSView, !r.isDescendant(of: w) else { return }
                    self.parent.onLeave()
                }
                #endif
            default: break
            }
        }
    }

    /// WKUserContentController 会强引用处理者，用它断开循环
    final class WeakHandler: NSObject, WKScriptMessageHandler {
        weak var target: Coordinator?
        init(_ t: Coordinator) { target = t }
        func userContentController(_ uc: WKUserContentController, didReceive message: WKScriptMessage) {
            MainActor.assumeIsolated { target?.userContentController(uc, didReceive: message) }
        }
    }
}

/// 按设置选可视化或纯 LaTeX 的单行输入框（坐标轴名称这类地方）
struct FormulaField: View {
    @Binding var text: String
    var placeholder = ""
    /// 曲线方程这类要计算的式子
    var expression = false
    @ObservedObject private var settings = SettingsStore.shared

    var body: some View {
        if settings.value.visualFormula && VisualMathField.available {
            VisualMathField(text: $text, expression: expression, fontSize: 15, placeholder: placeholder)
                .frame(height: 38)
                .background(Color(nsColor: .textBackgroundColor))
                .clipShape(RoundedRectangle(cornerRadius: 5))
                .overlay(RoundedRectangle(cornerRadius: 5).stroke(Color.secondary.opacity(0.3)))
        } else {
            TextField(placeholder, text: $text)
        }
    }
}
