import SwiftUI
import AppKit
import GeoKernel

// MARK: - 曲线输入面板
//
// 选中“函数”工具或编辑曲线时停靠在画布下方（不挡画布）：
// · 输入框里直接打字（x^2、sin x、2pi、√x、x² 都行），输入的同时曲线实时画在画布上；
// · 符号键插入到光标处：函数自动带括号、光标停在括号里；先选中一段再点，会把它包起来；
// · 回车确定，Esc 取消，Tab 在输入框之间切换。

struct CurveInputPanel: View {
    @ObservedObject var editor: EditorModel
    let editing: UUID?

    enum Mode: Hashable { case graph, parametric, polar, implicit, conic, piecewise, sequence }

    @ObservedObject private var settings = SettingsStore.shared
    var visual: Bool { settings.value.visualFormula && VisualMathField.available }

    @StateObject var focus = MathFocus()
    @State var candidates: [String: FormulaCandidate] = [:]
    @State private var activeField = ""
    private var candidate: FormulaCandidate? { candidates[activeField] ?? candidates.values.first }
    @State var mode: Mode = .graph
    @State var expr = "x^2-2x"
    @State var xExpr = "cos(t)"
    @State var yExpr = "sin(t)"
    @State var rExpr = #"2\cos\theta "#
    // 隐函数
    @State var implicitExpr = CurveInputExamples.implicit
    @State var implicitPolar = false
    @State var minText = ""
    @State var maxText = ""
    @State private var autoLabel = SettingsStore.shared.value.labelFunctions
    // 圆锥曲线
    @State var conicKind: ConicKind = .ellipse
    @State private var vertical = false
    @State var aText = "3"
    @State var bText = "2"
    @State var hText = "0"
    @State var kText = "0"
    // 分段函数
    @State var pieces: [PieceDraft] = PiecewiseSpec.defaultPieces.map(PieceDraft.init)
    @State var period = PeriodDraft()
    @State var showEndpoints = true
    // 数列
    @State var seqMode: SequenceSpec.Mode = .explicit
    @State var seqExplicitExpr = "1/n"
    @State var seqRecursiveExpr = "a_n/2+1"
    @State var seqFirst = "1"
    @State var seqStartText = "1"
    @State var seqCount = "20"
    @State var seqStyle: SequenceSpec.PlotStyle = .points
    @State var seqShowSums = false
    @State var seqShowLimit = false
    @State var seqLimit = "0"
    @State var seqEps = "0.1"
    @State var seqShowNotes = true
    @State private var loaded = false

    @State private var showingKeypad = false
    @State private var showingAssistant = false
    @State var cachedPropsKey = ""
    @State var cachedProps: CurveProperties? = nil

    /// 可视化输入时也给符号键（现在 iPad 有自己的公式键盘，不用了）
    private static let needsKeys = false

    private var sliders: [String] { editor.solved.variables.keys.sorted() }

    private var keypad: some View {
        let v = mode == .parametric ? "t" : (mode == .polar || (mode == .implicit && implicitPolar) ? "θ" : (mode == .sequence ? "n" : "x"))
        return MathKeypad(focus: focus, variable: v, sliders: sliders)
            .padding(10)
    }

    /// 可视化模式下保留的紧凑滑块按钮行，点击后向当前焦点输入框插入滑块名
    private var sliderRow: some View {
        HStack(spacing: 6) {
            Text("滑块").font(.caption).foregroundStyle(.secondary)
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 4) {
                    ForEach(sliders, id: \.self) { name in
                        Button {
                            focus.insert(template: name)
                        } label: {
                            Text(name)
                                .font(.system(size: 13, design: .serif))
                                .padding(.horizontal, 10)
                                .frame(minWidth: 32, minHeight: 22)
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(MathKeypad.KeyStyle())
                        .focusable(false)
                        .help("滑块 \(name)")
                    }
                }
            }
        }
        .frame(height: 24)
    }

    var body: some View {
        GeometryReader { panel in
            // 给公式、范围控件留出固定的最小空间。缩窄时收起键盘或辅助栏到弹出框，保持 WebView 和光标。
            let dockedKeypad = !visual && panel.size.width >= 720
            let hasAssistant = visual && (mode == .sequence || (mode != .conic && mode != .piecewise) || !missingParams.isEmpty)
            let dockedAssistant = hasAssistant && panel.size.width >= ((mode == .piecewise || mode == .sequence) ? 820 : 760)
            HStack(alignment: .top, spacing: 0) {
                GeometryReader { content in
                    let width = content.size.width
                    let minFieldsWidth: CGFloat = mode == .piecewise ? 420 : (mode == .sequence ? 450 : (mode == .conic ? 368 : 316))
                    let previewWidth = min(mode == .piecewise ? 260 : 250, width - minFieldsWidth)
                    VStack(alignment: .leading, spacing: 9) {
                        HStack(spacing: 10) {
                            Picker("", selection: $mode) {
                                Text("y = f(x)").tag(Mode.graph)
                                Text("参数方程").tag(Mode.parametric)
                                Text("极坐标").tag(Mode.polar)
                                Text("隐函数").tag(Mode.implicit)
                                Text("圆锥曲线").tag(Mode.conic)
                                Text("分段").tag(Mode.piecewise)
                                Text("数列").tag(Mode.sequence)
                            }
                            .pickerStyle(.segmented)
                            .labelsHidden()
                            .frame(maxWidth: 560)
                            .disabled(editing != nil)
                            Spacer(minLength: 0)
                            if dockedKeypad || width >= 540 {
                                Text(editing == nil ? (mode == .sequence ? "新建数列" : "新建曲线") : (mode == .sequence ? "编辑数列" : "编辑曲线"))
                                    .font(.callout).foregroundStyle(.secondary).fixedSize()
                            }
                            if (!visual && !dockedKeypad) || Self.needsKeys {
                                Button("符号") { showingKeypad.toggle() }
                                    .popover(isPresented: $showingKeypad) { keypad }
                            }
                            if hasAssistant && !dockedAssistant {
                                Button(missingParams.isEmpty ? "更多" : "更多 (\(missingParams.count))") {
                                    showingAssistant.toggle()
                                }
                                .popover(isPresented: $showingAssistant) {
                                    assistantSidebar
                                        .frame(width: 280, height: 260)
                                }
                            }
                        }
                        HStack(alignment: .top, spacing: 12) {
                            if mode == .sequence {
                                ScrollView(.vertical, showsIndicators: true) {
                                    sequenceFields
                                        .padding(.trailing, 4)
                                }
                                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                            } else {
                                VStack(alignment: .leading, spacing: 6) { fields }
                                    .frame(maxWidth: .infinity)
                            }
                            if previewWidth >= 86, !sideHasPreview(dockedAssistant) { preview(width: previewWidth) }
                        }
                        .frame(maxHeight: mode == .sequence ? .infinity : nil, alignment: .top)
                        if visual && !sliders.isEmpty {
                            sliderRow
                        }
                        footer(width: width, hasPreview: previewWidth >= 86 || sideHasPreview(dockedAssistant))
                    }
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 10)
                if dockedKeypad {
                    Divider()
                    keypad
                } else if dockedAssistant {
                    Divider()
                    assistantSidebar
                        .frame(width: 280)
                        .frame(maxHeight: .infinity)
                }
            }
        }
        .frame(height: panelHeight)
        .background(.bar)
        .onAppear { load(); push(); refreshProperties() }
        .onDisappear { editor.curvePreview = nil }
        .onChange(of: pieces) { _, rows in period.suggest(rows.map(\.piece)) }
        .onChange(of: seqMode) { _, m in
            if m == .explicit && seqStyle == .cobweb { seqStyle = .points }
        }
        // 换一种图：画板上没有别的东西时，把图放到合适的大小
        .onChange(of: [mode == .sequence ? "1" : "0", seqMode.rawValue, seqStyle.rawValue, "\(seqShowSums)"]) { _, _ in frameSequence() }
        .onChange(of: seqOrder) { _, order in
            if order > 1 && seqStyle == .cobweb { seqStyle = .points }
        }
        .onChange(of: previewKey) { _, _ in push() }
        .onChange(of: candidate) { _, _ in push() }
        .onChange(of: variablesKey) { _, _ in push() }
        .onChange(of: propertiesKey) { _, _ in refreshProperties() }
    }

    /// 数列：右栏够宽时公式预览放在右栏里，中间全留给输入
    private func sideHasPreview(_ docked: Bool) -> Bool { mode == .sequence && docked }

    private var panelHeight: CGFloat {
        if mode == .piecewise {
            let base: CGFloat = visual ? 314 : 284
            return visual && !sliders.isEmpty ? base + 32 : base
        }
        if mode == .sequence {
            var base: CGFloat = visual ? 268 : 238
            if seqMode == .recursive { base += 28 }
            if seqShowLimit { base += 36 }
            base = min(base, visual ? 316 : 286)
            if visual && !sliders.isEmpty { base += 30 }
            return base
        }
        return visual && !sliders.isEmpty && mode == .parametric ? 236 : 206
    }

    // MARK: 输入区

    @ViewBuilder
    private var fields: some View {
        switch mode {
        case .graph:
            row("y=", $expr, autofocus: true)
            domainRow("$x$ 从", "不限", "不限", presets: [("不限", "", ""), ("x ≥ 0", "0", ""), ("−5 ~ 5", "-5", "5"), ("0 ~ 2π", "0", #"2\pi"#)])
        case .parametric:
            row("x(t)=", $xExpr, autofocus: true)
            row("y(t)=", $yExpr)
            domainRow("$t$ 从", "0", "2pi", presets: [("0 ~ 2π", "0", #"2\pi"#), ("−π ~ π", #"-\pi"#, #"\pi"#), ("0 ~ 1", "0", "1"), ("−5 ~ 5", "-5", "5")])
        case .polar:
            row("\\rho=", $rExpr, autofocus: true)
            domainRow(#"$\theta$ 从"#, "0", "2pi", presets: [("0 ~ 2π", "0", #"2\pi"#), ("0 ~ π", "0", #"\pi"#), ("0 ~ 4π", "0", #"4\pi"#), ("−π ~ π", #"-\pi"#, #"\pi"#)])
        case .implicit:
            row("方程", $implicitExpr, autofocus: true)
            HStack(spacing: 8) {
                Text("坐标").font(.callout).frame(width: 52, alignment: .trailing)
                Picker("", selection: Binding(get: { implicitPolar }, set: { setImplicitPolar($0) })) {
                    Text("直角坐标 x、y").tag(false)
                    Text("极坐标 r、θ").tag(true)
                }
                .pickerStyle(.segmented).labelsHidden().fixedSize()
                Text("写成等式；不写等号时当作等于 0").font(.caption).foregroundStyle(.secondary).lineLimit(1)
                Spacer(minLength: 0)
            }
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
                    small("$p=$", $aText, autofocus: true)
                } else {
                    small("$a=$", $aText, autofocus: true)
                    small("$b=$", $bText)
                }
                small(conicKind == .parabola ? "顶点 (" : "中心 (", $hText)
                small(",", $kText)
                Text(")").font(.callout)
            }
        case .piecewise:
            piecewiseFields
        case .sequence:
            sequenceFields
        }
    }

    /// 空白函数框补全时可以试画示例。只有明确选用示例才写入输入框。
    private var example: String? {
        guard mode == .graph else { return nil }
        if let candidate { return candidate.standalone ? candidate.example : nil }
        return [#"\int"#, #"\intop"#].contains(expr) ? MathKeys.integralExample : nil
    }

    func preview(width: CGFloat) -> some View {
        Group {
            if let example {
                LatexView(latex: "y=" + example, fontSize: 19)
                    .overlay(alignment: .topLeading) {
                        Text("示例").font(.caption2).foregroundStyle(Color.gray).padding(5)
                    }
            } else if let candidate {
                CandidatePreview(item: candidate, size: 26)
            } else {
                LatexView(latex: previewLatex, fontSize: mode == .piecewise ? 16 : 19)
            }
        }
        .frame(width: width, height: mode == .piecewise ? (visual ? 150 : 128) : 74)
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
    func exprField(_ name: String, _ text: Binding<String>, autofocus: Bool, fontSize: CGFloat = 16) -> some View {
        if visual {
            VisualMathField(text: text, expression: true, fontSize: fontSize, autofocus: autofocus, focus: focus,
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
            MathText(title == "方程" ? title : "$\(title)$", size: title == "方程" ? 13 : 15).font(title == "方程" ? .callout : .system(size: 15)).fixedSize().frame(width: 52, alignment: .trailing)
            exprField(title, text, autofocus: autofocus).frame(maxWidth: .infinity).frame(height: visual ? 44 : 26)
        }
    }

    private func small(_ title: String, _ text: Binding<String>, autofocus: Bool = false) -> some View {
        HStack(spacing: 4) {
            MathText(title, size: 12).font(.callout)
            MathField(text: text, focus: focus, autofocus: autofocus, fontSize: 13, onSubmit: commit, onCancel: cancel)
                .frame(width: 64, height: 24)
        }
    }

    private func domainRow(_ title: String, _ lo: String, _ hi: String, presets: [(String, String, String)]) -> some View {
        HStack(spacing: 6) {
            MathText(title, size: 12).font(.callout).frame(width: 52, alignment: .trailing)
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
    var variables: [String: Double] { editor.solved.variables }

    func number(_ s: String) -> Double?? {
        let t = s.trimmingCharacters(in: .whitespaces)
        if t.isEmpty { return .some(nil) }
        guard let e = try? ExprParser.parse(t), let v = try? e.evaluate(EvalContext(variables: variables)), v.isFinite else { return nil }
        return .some(v)
    }

    var error: String? {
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
            case .implicit:
                _ = try ImplicitGeom.parse(implicitExpr, polar: implicitPolar)
                if let k = implicitMissing.first { return "没有叫 \(k) 的滑块" }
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
            case .piecewise:
                _ = try PiecewiseGeom(spec: currentPiecewiseSpec, variables: variables, validatingInput: true)
            case .sequence:
                guard parsedSeqStart != nil else { return "起始项号应为整数" }
                if let msg = SequenceSolver.validate(currentSequenceSpec, context: editor.evalContext, name: currentSequenceName) {
                    return msg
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
        case .implicit:
            let sides = implicitExpr.split(separator: "=", omittingEmptySubsequences: false).map { tex(String($0)) }
            return sides.count == 2 ? sides[0] + "=" + sides[1] : tex(implicitExpr) + "=0"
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
        case .piecewise:
            return currentPiecewiseSpec.previewLatex()
        case .sequence:
            let sym = editing.flatMap { editor.sketch[$0]?.name } ?? "a"
            return currentSequenceSpec.previewLatex(name: sym)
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
        case .implicit:
            return .implicit(equation: implicitExpr, polar: implicitPolar)
        case .conic:
            return .conicEquation(kind: conicKind, a: aText, b: bText, h: hText, k: kText, vertical: vertical)
        case .piecewise:
            return .piecewise(currentPiecewiseSpec)
        case .sequence:
            return .sequence(currentSequenceSpec)
        }
    }

    private var previewKey: String {
        let pwKey = pieces.map { "\($0.expr)|\($0.lo)|\($0.hi)|\($0.loClosed)|\($0.hiClosed)" }.joined(separator: ";")
        let seqKey = [seqMode.rawValue, seqExplicitExpr, seqRecursiveExpr, seqFirst, seqStartText, seqCount,
                      seqStyle.rawValue, "\(seqShowSums)", "\(seqShowLimit)", seqLimit, seqEps, "\(seqShowNotes)"].joined(separator: "|")
        return [String(describing: mode), expr, xExpr, yExpr, rExpr, implicitExpr, "\(implicitPolar)", minText, maxText, conicKind.rawValue, "\(vertical)",
                aText, bText, hText, kText, pwKey, period.lo, period.hi, period.rangeLo, period.rangeHi,
                "\(period.loClosed)", "\(period.hiClosed)", "\(showEndpoints)", seqKey].joined(separator: "\u{1}")
    }

    /// 示例仅用于预览，提交始终校验完整的输入。
    func push() {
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
        case .implicit(let e, let p):
            mode = .implicit; implicitExpr = e; implicitPolar = p
        case .conicEquation(let k, let a, let b, let h, let kk, let v):
            mode = .conic; conicKind = k; aText = a; bText = b; hText = h; kText = kk; vertical = v
        case .piecewise(let spec):
            mode = .piecewise
            pieces = spec.pieces.isEmpty ? PiecewiseSpec.defaultPieces.map(PieceDraft.init) : spec.pieces.map(PieceDraft.init)
            period = PeriodDraft(spec)
            showEndpoints = spec.showEndpoints
        case .sequence(let spec):
            mode = .sequence
            seqMode = spec.mode
            if spec.mode == .explicit { seqExplicitExpr = spec.expr } else { seqRecursiveExpr = spec.expr }
            seqFirst = spec.first
            seqStartText = "\(spec.startIndex)"
            seqCount = spec.count
            seqStyle = spec.effectiveStyle(name: obj.name)
            seqShowSums = spec.showPartialSums
            seqShowLimit = spec.showLimit
            seqLimit = spec.limitExpr
            seqEps = spec.epsExpr
            seqShowNotes = spec.showNotes
        default: break
        }
    }

    func cancel() { editor.closeCurveInput() }

    func commit() {
        guard candidate == nil else { return }
        guard let def = definition else { NSSound.beep(); return }
        let label: String? = (mode != .parametric && autoLabel) ? previewLatex : nil
        editor.commitFunction(edit: editing, definition: def, label: label)
        editor.viewBeforeCurve = nil
        editor.closeCurveInput()
    }

}
