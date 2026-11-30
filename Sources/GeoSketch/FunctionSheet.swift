import SwiftUI
import GeoKernel

/// 新建 / 编辑：函数图像、参数方程、圆锥曲线标准方程
struct FunctionSheet: View {
    @ObservedObject var editor: EditorModel
    let editing: UUID?
    @Environment(\.dismiss) private var dismiss

    enum Mode: Hashable { case graph, parametric, conic }

    @State private var mode: Mode = .graph
    @State private var expr = "x^2-2x"
    @State private var xExpr = "cos(t)"
    @State private var yExpr = "sin(t)"
    @State private var minText = ""
    @State private var maxText = ""
    @State private var autoLabel = true
    // 圆锥曲线
    @State private var conicKind: ConicKind = .ellipse
    @State private var vertical = false
    @State private var aText = "3"
    @State private var bText = "2"
    @State private var hText = "0"
    @State private var kText = "0"

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(editing == nil ? "新建曲线" : "编辑曲线").font(.headline)
            Picker("", selection: $mode) {
                Text("y = f(x)").tag(Mode.graph)
                Text("参数方程").tag(Mode.parametric)
                Text("圆锥曲线方程").tag(Mode.conic)
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .disabled(editing != nil)

            switch mode {
            case .graph:
                field("y =", $expr)
                domainRow("x 从", "不限", "不限")
            case .parametric:
                field("x(t) =", $xExpr)
                field("y(t) =", $yExpr)
                domainRow("t 从", "0", "2pi")
            case .conic:
                conicFields
            }

            Group {
                if let error {
                    Text(error).foregroundStyle(.red)
                } else {
                    LatexView(latex: previewLatex, fontSize: 20)
                        .frame(maxWidth: .infinity, minHeight: 56)
                        .background(Color.white)
                        .clipShape(RoundedRectangle(cornerRadius: 6))
                }
            }
            .frame(minHeight: 56)

            if mode != .parametric {
                Toggle("把方程作为标注显示", isOn: $autoLabel)
            }
            Text("支持 + − × ÷ ^、隐式乘法（2x、3(x+1)）、sin cos tan ln log sqrt abs exp、|x|、pi、e；也可以用滑块的名字作参数，例如 a*x^2。")
                .font(.caption).foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)

            HStack {
                Spacer()
                Button("取消", role: .cancel) { dismiss() }.keyboardShortcut(.cancelAction)
                Button("确定") { commit() }
                    .keyboardShortcut(.defaultAction)
                    .disabled(error != nil)
            }
        }
        .padding(18)
        .frame(width: 480)
        .onAppear(perform: load)
    }

    @ViewBuilder
    private var conicFields: some View {
        HStack {
            Picker("类型", selection: $conicKind) {
                ForEach(ConicKind.allCases, id: \.self) { Text($0.title).tag($0) }
            }
            .pickerStyle(.segmented)
            Picker("", selection: $vertical) {
                Text(conicKind == .parabola ? "开口沿 x 轴" : "焦点在 x 轴").tag(false)
                Text(conicKind == .parabola ? "开口沿 y 轴" : "焦点在 y 轴").tag(true)
            }
            .labelsHidden()
            .frame(width: 130)
        }
        HStack(spacing: 10) {
            if conicKind == .parabola {
                small("p =", $aText)
            } else {
                small("a =", $aText)
                small("b =", $bText)
            }
            small(conicKind == .parabola ? "顶点 x" : "中心 x", $hText)
            small("y", $kText)
        }
    }

    private func small(_ title: String, _ text: Binding<String>) -> some View {
        HStack(spacing: 4) {
            Text(title).font(.callout)
            TextField("", text: text).frame(width: 58).font(.system(.body, design: .monospaced))
        }
    }

    private func field(_ title: String, _ text: Binding<String>) -> some View {
        HStack {
            Text(title).font(.system(.body, design: .serif)).italic().frame(width: 56, alignment: .trailing)
            TextField("", text: text).font(.system(.body, design: .monospaced))
        }
    }

    private func domainRow(_ title: String, _ lo: String, _ hi: String) -> some View {
        HStack {
            Text(title)
            TextField(lo, text: $minText).frame(width: 90)
            Text("到")
            TextField(hi, text: $maxText).frame(width: 90)
            Spacer()
        }
        .font(.callout)
    }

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

    private func load() {
        guard let id = editing, let obj = editor.sketch[id] else { return }
        func fmt(_ v: Double?) -> String { v.map { AxesLayoutFormat.format($0) } ?? "" }
        autoLabel = obj.label.visible && obj.label.text != nil
        switch obj.definition {
        case .function(let e, let a, let b):
            mode = .graph; expr = e; minText = fmt(a); maxText = fmt(b)
        case .parametric(let x, let y, let a, let b):
            mode = .parametric; xExpr = x; yExpr = y; minText = fmt(a); maxText = fmt(b)
        case .conicEquation(let k, let a, let b, let h, let kk, let v):
            mode = .conic; conicKind = k; aText = a; bText = b; hText = h; kText = kk; vertical = v
        default: break
        }
    }

    private func commit() {
        let def: Definition
        var label: String?
        switch mode {
        case .parametric:
            let lo = (number(minText.isEmpty ? "0" : minText) ?? nil) ?? 0
            let hi = (number(maxText.isEmpty ? "2pi" : maxText) ?? nil) ?? 2 * .pi
            def = .parametric(x: xExpr, y: yExpr, tMin: lo, tMax: hi)
        case .graph:
            def = .function(expr: expr, xMin: number(minText) ?? nil, xMax: number(maxText) ?? nil)
            if autoLabel { label = previewLatex }
        case .conic:
            def = .conicEquation(kind: conicKind, a: aText, b: bText, h: hText, k: kText, vertical: vertical)
            if autoLabel { label = previewLatex }
        }
        editor.commitFunction(edit: editing, definition: def, label: label)
        dismiss()
    }
}
