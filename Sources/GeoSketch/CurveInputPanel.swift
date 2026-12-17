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

    enum Mode: Hashable { case graph, parametric, polar, conic, piecewise }

    /// 分段输入面板中的单段草稿（稳定 id 避免增删行时输入框失焦或错位）
    struct PieceDraft: Identifiable, Equatable {
        var id = UUID()
        var expr: String
        var lo: String
        var hi: String
        var loClosed: Bool
        var hiClosed: Bool

        init(id: UUID = UUID(), expr: String, lo: String = "", hi: String = "", loClosed: Bool = true, hiClosed: Bool = false) {
            self.id = id; self.expr = expr; self.lo = lo; self.hi = hi
            self.loClosed = loClosed; self.hiClosed = hiClosed
        }

        init(_ p: PiecewisePiece) {
            self.init(expr: p.expr, lo: p.lo, hi: p.hi, loClosed: p.loClosed, hiClosed: p.hiClosed)
        }

        var piece: PiecewisePiece {
            PiecewisePiece(expr: expr, lo: lo, hi: hi, loClosed: loClosed, hiClosed: hiClosed)
        }
    }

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
    // 分段函数
    @State private var pieces: [PieceDraft] = PiecewiseSpec.defaultPieces.map(PieceDraft.init)
    @State private var period = PeriodDraft()
    @State private var showEndpoints = true
    @State private var loaded = false

    @State private var showingKeypad = false
    @State private var showingAssistant = false
    @State private var cachedPropsKey = ""
    @State private var cachedProps: CurveProperties? = nil

    private var sliders: [String] { editor.solved.variables.keys.sorted() }

    private var keypad: some View {
        MathKeypad(focus: focus, variable: mode == .parametric ? "t" : (mode == .polar ? "θ" : "x"),
                   sliders: sliders)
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
            let hasAssistant = visual && ((mode != .conic && mode != .piecewise) || !missingParams.isEmpty)
            let dockedAssistant = hasAssistant && panel.size.width >= (mode == .piecewise ? 820 : 760)
            HStack(alignment: .top, spacing: 0) {
                GeometryReader { content in
                    let width = content.size.width
                    let minFieldsWidth: CGFloat = mode == .piecewise ? 420 : (mode == .conic ? 368 : 316)
                    let previewWidth = min(mode == .piecewise ? 260 : 250, width - minFieldsWidth)
                    VStack(alignment: .leading, spacing: 9) {
                        HStack(spacing: 10) {
                            Picker("", selection: $mode) {
                                Text("y = f(x)").tag(Mode.graph)
                                Text("参数方程").tag(Mode.parametric)
                                Text("极坐标").tag(Mode.polar)
                                Text("圆锥曲线").tag(Mode.conic)
                                Text("分段").tag(Mode.piecewise)
                            }
                            .pickerStyle(.segmented)
                            .labelsHidden()
                            .frame(maxWidth: 420)
                            .disabled(editing != nil)
                            Spacer(minLength: 0)
                            if dockedKeypad || width >= 540 {
                                Text(editing == nil ? "新建曲线" : "编辑曲线")
                                    .font(.callout).foregroundStyle(.secondary).fixedSize()
                            }
                            if !visual && !dockedKeypad {
                                Button("符号") { showingKeypad.toggle() }
                                    .popover(isPresented: $showingKeypad) { keypad }
                            } else if hasAssistant && !dockedAssistant {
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
                            VStack(alignment: .leading, spacing: 6) { fields }
                                .frame(maxWidth: .infinity)
                            if previewWidth >= 86 { preview(width: previewWidth) }
                        }
                        if visual && !sliders.isEmpty {
                            sliderRow
                        }
                        footer(width: width, hasPreview: previewWidth >= 86)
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
        .onChange(of: previewKey) { _, _ in push() }
        .onChange(of: candidate) { _, _ in push() }
        .onChange(of: variablesKey) { _, _ in push() }
        .onChange(of: propertiesKey) { _, _ in refreshProperties() }
    }

    private var panelHeight: CGFloat {
        if mode == .piecewise {
            let base: CGFloat = visual ? 314 : 284
            return visual && !sliders.isEmpty ? base + 32 : base
        }
        return visual && !sliders.isEmpty && mode == .parametric ? 236 : 206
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
        case .piecewise:
            piecewiseFields
        }
    }

    /// 分段函数输入区：可滚动的段列表 + 添加一段 + 周期延拓与端点开关
    private var piecewiseFields: some View {
        let hint = CurveAssistant.periodHint(currentPiecewiseSpec, variables: variables)
        return VStack(alignment: .leading, spacing: 5) {
            ScrollView(.vertical, showsIndicators: true) {
                VStack(alignment: .leading, spacing: 5) {
                    ForEach(Array(pieces.enumerated()), id: \.element.id) { idx, item in
                        pieceRow(index: idx, id: item.id)
                    }
                }
                .padding(.trailing, 4)
            }
            .frame(height: visual ? 94 : 68)

            HStack(spacing: 8) {
                Button {
                    addPiece()
                } label: {
                    Label("添加一段", systemImage: "plus")
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
                .focusable(false)
                if let h = hint {
                    Label(h.text, systemImage: h.fits ? "arrow.left.and.right" : "exclamationmark.triangle")
                        .font(.caption).foregroundStyle(h.fits ? Color.secondary : Color.orange)
                        .lineLimit(2).fixedSize(horizontal: false, vertical: true)
                        .help(h.text)
                }
                Spacer(minLength: 0)
            }

            HStack(spacing: 5) {
                Text("周期区间").fixedSize()
                bracket($period.loClosed, left: true)
                boundField($period.lo, "左端")
                Text(",").foregroundStyle(.secondary)
                boundField($period.hi, "右端")
                bracket($period.hiClosed, left: false)
                if let t = hint?.length {
                    Text("T = \(t)").foregroundStyle(.secondary).lineLimit(1)
                } else if hint == nil {
                    Text("留空不延拓").foregroundStyle(.secondary).lineLimit(1)
                }
            }
            .font(.callout)

            HStack(spacing: 5) {
                Text("延拓范围 从").fixedSize()
                boundField($period.rangeLo, "不限")
                Text("到")
                boundField($period.rangeHi, "不限")
                Spacer(minLength: 0)
                Toggle("端点画实心/空心点", isOn: $showEndpoints)
                    .toggleStyle(.checkbox)
                    .fixedSize()
            }
            .font(.callout)
        }
    }

    private func boundField(_ text: Binding<String>, _ placeholder: String) -> some View {
        MathField(text: text, placeholder: placeholder, focus: focus, fontSize: 12, onSubmit: commit, onCancel: cancel)
            .frame(width: 52, height: 24)
    }

    private func bracket(_ closed: Binding<Bool>, left: Bool) -> some View {
        Button(left ? (closed.wrappedValue ? "[" : "(") : (closed.wrappedValue ? "]" : ")")) {
            closed.wrappedValue.toggle()
        }
        .font(.system(size: 13, weight: .medium, design: .monospaced))
        .frame(width: 24, height: 24)
        .buttonStyle(.bordered)
        .controlSize(.small)
        .focusable(false)
        .help(left ? "切换左端点闭/开区间" : "切换右端点闭/开区间")
    }

    private func pieceBinding<T>(_ id: UUID, _ kp: WritableKeyPath<PieceDraft, T>, fallback: T) -> Binding<T> {
        Binding(
            get: { pieces.first { $0.id == id }?[keyPath: kp] ?? fallback },
            set: { val in
                if let i = pieces.firstIndex(where: { $0.id == id }) {
                    pieces[i][keyPath: kp] = val
                }
            }
        )
    }

    private func pieceRow(index: Int, id: UUID) -> some View {
        return HStack(spacing: 4) {
            exprField("piece-\(id.uuidString)", pieceBinding(id, \.expr, fallback: ""), autofocus: index == 0, fontSize: 15)
                .frame(minWidth: 110, maxWidth: .infinity)
                .frame(height: visual ? 36 : 26)

            bracket(pieceBinding(id, \.loClosed, fallback: true), left: true)
            boundField(pieceBinding(id, \.lo, fallback: ""), "-∞")
            Text(",").font(.callout).foregroundStyle(.secondary)
            boundField(pieceBinding(id, \.hi, fallback: ""), "+∞")
            bracket(pieceBinding(id, \.hiClosed, fallback: false), left: false)

            Button {
                removePiece(id)
            } label: {
                Image(systemName: "minus.circle")
                    .foregroundStyle(pieces.count > 1 ? Color.secondary : Color.secondary.opacity(0.3))
            }
            .buttonStyle(.borderless)
            .disabled(pieces.count <= 1)
            .focusable(false)
            .help("删除这一段")
        }
    }

    private func addPiece() {
        let prevHi = pieces.last?.hi.trimmingCharacters(in: .whitespaces) ?? ""
        let prevHiClosed = pieces.last?.hiClosed ?? false
        pieces.append(PieceDraft(expr: "x", lo: prevHi, hi: "", loClosed: !prevHiClosed, hiClosed: false))
    }

    private func removePiece(_ id: UUID) {
        guard pieces.count > 1 else { return }
        candidates["piece-\(id.uuidString)"] = nil
        pieces.removeAll { $0.id == id }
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
    private func exprField(_ name: String, _ text: Binding<String>, autofocus: Bool, fontSize: CGFloat = 16) -> some View {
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
            case .piecewise:
                _ = try PiecewiseGeom(spec: currentPiecewiseSpec, variables: variables, validatingInput: true)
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
        case .piecewise:
            return currentPiecewiseSpec.previewLatex()
        }
    }

    private var currentPiecewiseSpec: PiecewiseSpec {
        period.spec(pieces.map(\.piece), showEndpoints: showEndpoints)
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
        case .piecewise:
            return .piecewise(currentPiecewiseSpec)
        }
    }

    private var previewKey: String {
        let pwKey = pieces.map { "\($0.expr)|\($0.lo)|\($0.hi)|\($0.loClosed)|\($0.hiClosed)" }.joined(separator: ";")
        return [String(describing: mode), expr, xExpr, yExpr, rExpr, minText, maxText, conicKind.rawValue, "\(vertical)",
                aText, bText, hText, kText, pwKey, period.lo, period.hi, period.rangeLo, period.rangeHi,
                "\(period.loClosed)", "\(period.hiClosed)", "\(showEndpoints)"].joined(separator: "\u{1}")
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
        case .piecewise(let spec):
            mode = .piecewise
            pieces = spec.pieces.isEmpty ? PiecewiseSpec.defaultPieces.map(PieceDraft.init) : spec.pieces.map(PieceDraft.init)
            period = PeriodDraft(spec)
            showEndpoints = spec.showEndpoints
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

    // MARK: 可视化模式右侧助手栏（常用预设、缺少参数、函数性质）

    private var presetMode: CurvePresetMode? {
        switch mode {
        case .graph: return .graph
        case .parametric: return .parametric
        case .polar: return .polar
        case .conic, .piecewise: return nil
        }
    }

    private var currentExpressions: [String] {
        switch mode {
        case .graph: return [expr, minText, maxText]
        case .parametric: return [xExpr, yExpr, minText, maxText]
        case .polar: return [rExpr, minText, maxText]
        case .conic: return conicKind == .parabola ? [aText, hText, kText] : [aText, bText, hText, kText]
        case .piecewise: return pieces.flatMap { [$0.expr, $0.lo, $0.hi] } + period.expressions
        }
    }

    private var independentVariables: Set<String> {
        switch mode {
        case .graph, .piecewise: return ["x"]
        case .parametric: return ["t"]
        case .polar: return ["theta", "θ", "t"]
        case .conic: return []
        }
    }

    private var missingParams: [String] {
        CurveAssistant.missingParameters(
            expressions: currentExpressions,
            independentVariables: independentVariables,
            existingVariables: Set(variables.keys),
            existingObjectNames: Set(editor.sketch.objects.map(\.name))
        )
    }

    private var variablesKey: String {
        variables.keys.sorted().map { "\($0)=\(variables[$0] ?? 0)" }.joined(separator: ";")
    }

    private var visibleXRange: ClosedRange<Double> {
        let vp = editor.viewport
        let lo = min(vp.worldMin.x, vp.worldMax.x)
        let hi = max(vp.worldMin.x, vp.worldMax.x)
        return hi > lo ? lo...hi : -10...10
    }

    private var propertiesKey: String {
        guard visual, mode == .graph, error == nil else { return "" }
        let r = visibleXRange
        let loStr = String(format: "%.2f", r.lowerBound)
        let hiStr = String(format: "%.2f", r.upperBound)
        return [expr, minText, maxText, variablesKey, loStr, hiStr].joined(separator: "\u{1}")
    }

    private func refreshProperties() {
        let key = propertiesKey
        guard !key.isEmpty else {
            cachedPropsKey = ""
            cachedProps = nil
            return
        }
        guard key != cachedPropsKey else { return }
        cachedPropsKey = key
        cachedProps = CurveAssistant.properties(
            expr: expr,
            xMin: number(minText) ?? nil,
            xMax: number(maxText) ?? nil,
            visibleX: visibleXRange,
            variables: variables,
            limit: 3
        )
    }

    private func applyPreset(_ preset: CurvePreset) {
        candidates = [:]
        switch preset.mode {
        case .graph:
            expr = preset.primary
            minText = preset.minText
            maxText = preset.maxText
        case .parametric:
            xExpr = preset.primary
            yExpr = preset.secondary ?? "0"
            minText = preset.minText
            maxText = preset.maxText
        case .polar:
            rExpr = preset.primary
            minText = preset.minText
            maxText = preset.maxText
        }
        push()
        refreshProperties()
    }

    private func createSliders(_ names: [String]) {
        let created = editor.insertParameterSliders(names, expressions: currentExpressions)
        if !created.isEmpty {
            push()
            refreshProperties()
        }
    }

    private var assistantSidebar: some View {
        ScrollView(.vertical, showsIndicators: true) {
            VStack(alignment: .leading, spacing: 9) {
                if let pMode = presetMode {
                    presetsSection(CurvePreset.presets(for: pMode))
                }
                if !missingParams.isEmpty {
                    parametersSection(missingParams)
                }
                if mode == .graph, error == nil, let props = cachedProps {
                    propertiesSection(props)
                }
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 8)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private func presetsSection(_ presets: [CurvePreset]) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            Text("常用")
                .font(.caption.weight(.medium))
                .foregroundStyle(.secondary)
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 5), count: 4), spacing: 5) {
                ForEach(presets) { preset in
                    Button {
                        applyPreset(preset)
                    } label: {
                        VStack(spacing: 2) {
                            CurvePresetThumbnail(preset: preset)
                                .frame(width: 40, height: 28)
                            Text(preset.name)
                                .font(.system(size: 10))
                                .lineLimit(1)
                                .foregroundStyle(.primary)
                        }
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 3)
                        .padding(.horizontal, 2)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(MathKeypad.KeyStyle())
                    .focusable(false)
                    .help("\(preset.name)：\(preset.displayExpression)")
                }
            }
        }
    }

    private func parametersSection(_ names: [String]) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            HStack(spacing: 6) {
                Text("参数")
                    .font(.caption.weight(.medium))
                    .foregroundStyle(.secondary)
                Spacer(minLength: 0)
                if names.count > 1 {
                    Button("全部创建") {
                        createSliders(names)
                    }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.mini)
                    .focusable(false)
                }
            }
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 84), spacing: 5)], alignment: .leading, spacing: 5) {
                ForEach(names, id: \.self) { name in
                    Button {
                        createSliders([name])
                    } label: {
                        Text("创建滑块 \(name)")
                            .font(.caption)
                            .lineLimit(1)
                            .padding(.horizontal, 6)
                            .padding(.vertical, 3)
                            .frame(maxWidth: .infinity)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(MathKeypad.KeyStyle())
                    .focusable(false)
                    .help("在画板左上角新建滑块 \(name)（范围 -5～5，初值 1）")
                }
            }
        }
    }

    private func propertiesSection(_ props: CurveProperties) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text("性质")
                .font(.caption.weight(.medium))
                .foregroundStyle(.secondary)
            VStack(alignment: .leading, spacing: 3) {
                propertyRow("零点", props.zerosText)
                propertyRow("极值", props.extremaText)
                propertyRow("y 轴交点", props.yInterceptText)
            }
            .font(.caption)
            .monospacedDigit()
        }
    }

    private func propertyRow(_ title: String, _ value: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 5) {
            Text(title)
                .foregroundStyle(.secondary)
                .fixedSize()
            Text(value)
                .foregroundStyle(.primary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }
}

// MARK: - 预设曲线缩略图

/// 在固定范围内采样并绘制单个预设的小缩略图（40×28pt）
private struct CurvePresetThumbnail: View {
    let preset: CurvePreset

    @MainActor
    private static var polylineCache: [String: [[Vec2]]] = [:]

    private var polylines: [[Vec2]] {
        if let cached = Self.polylineCache[preset.id] { return cached }
        let sampled = preset.samplePolylines(samples: preset.mode == .graph ? 64 : 110)
        Self.polylineCache[preset.id] = sampled
        return sampled
    }

    var body: some View {
        GeometryReader { geo in
            let rect = CGRect(origin: .zero, size: geo.size).insetBy(dx: 3, dy: 2.5)
            let mapping = coordinateMapping(in: rect)
            ZStack {
                // 淡色坐标轴参考线
                Path { path in
                    if let x0 = mapping.mapX(0), x0 >= rect.minX, x0 <= rect.maxX {
                        path.move(to: CGPoint(x: x0, y: rect.minY))
                        path.addLine(to: CGPoint(x: x0, y: rect.maxY))
                    }
                    if let y0 = mapping.mapY(0), y0 >= rect.minY, y0 <= rect.maxY {
                        path.move(to: CGPoint(x: rect.minX, y: y0))
                        path.addLine(to: CGPoint(x: rect.maxX, y: y0))
                    }
                }
                .stroke(Color.secondary.opacity(0.24), lineWidth: 0.7)

                // 曲线本体
                Path { path in
                    for line in polylines where line.count >= 2 {
                        var started = false
                        for pt in line {
                            guard let x = mapping.mapX(pt.x), let y = mapping.mapY(pt.y) else { continue }
                            let p = CGPoint(x: x, y: y)
                            if !started {
                                path.move(to: p)
                                started = true
                            } else {
                                path.addLine(to: p)
                            }
                        }
                    }
                }
                .stroke(Color.accentColor, style: StrokeStyle(lineWidth: 1.35, lineCap: .round, lineJoin: .round))
            }
            .clipped()
        }
    }

    private struct Mapping {
        let mapX: (Double) -> CGFloat?
        let mapY: (Double) -> CGFloat?
    }

    private func coordinateMapping(in rect: CGRect) -> Mapping {
        guard rect.width > 1, rect.height > 1 else {
            return Mapping(mapX: { _ in nil }, mapY: { _ in nil })
        }
        if preset.mode == .graph, let yLo = preset.yMin, let yHi = preset.yMax, yHi > yLo {
            let xLo = preset.sampleMin, xHi = preset.sampleMax
            let xSpan = max(1e-9, xHi - xLo)
            let ySpan = yHi - yLo
            return Mapping(
                mapX: { x in rect.minX + CGFloat((x - xLo) / xSpan) * rect.width },
                mapY: { y in rect.maxY - CGFloat((y - yLo) / ySpan) * rect.height }
            )
        }
        let all = polylines.flatMap { $0 }
        guard let minX = all.map(\.x).min(), let maxX = all.map(\.x).max(),
              let minY = all.map(\.y).min(), let maxY = all.map(\.y).max() else {
            return Mapping(mapX: { _ in nil }, mapY: { _ in nil })
        }
        let w = max(1e-6, maxX - minX)
        let h = max(1e-6, maxY - minY)
        let scale = min(Double(rect.width) / w, Double(rect.height) / h)
        let cx = (minX + maxX) / 2
        let cy = (minY + maxY) / 2
        let midX = Double(rect.midX)
        let midY = Double(rect.midY)
        return Mapping(
            mapX: { x in CGFloat(midX + (x - cx) * scale) },
            mapY: { y in CGFloat(midY - (y - cy) * scale) }
        )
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
