import Foundation

/// 输入区里点开一行以后，下面列的东西：一行几个小件，从左到右。Mac 和网页照着画，不再各写一遍
public struct InputLinePart: Equatable, Sendable {
    public enum Kind: Equatable, Sendable {
        /// 占满一行的公式框
        case formula
        /// 小输入框
        case box
        /// 几选一：少的排成一排，多的（wide）用下拉
        case segments, menu
        /// 点亮、点灭
        case chip
        /// 区间的括号，点一下换开闭
        case bracket
        case button
        /// 删这一段
        case remove
        /// 只读的字，公式写在 $…$ 里
        case text
    }
    public var kind: Kind
    public var key = ""
    /// 框前面的字，或者按钮上的字；公式写在 $…$ 里
    public var label = ""
    public var value = ""
    public var on = false
    public var placeholder = ""
    public var choices: [InputRow.Choice] = []
    /// 不为空时不能改，写着原因
    public var fixed: String?

    public init(_ kind: Kind, _ key: String = "", _ label: String = "", _ value: String = "", on: Bool = false, placeholder: String = "", choices: [InputRow.Choice] = [], fixed: String? = nil) {
        self.kind = kind; self.key = key; self.label = label; self.value = value; self.on = on; self.placeholder = placeholder; self.choices = choices; self.fixed = fixed
    }
}

public struct InputDetailLine: Equatable, Sendable {
    /// 行首的名字：范围、中心、零点
    public var title: String
    public var parts: [InputLinePart]
    /// 整行是一句说明
    public var isNote = false
    public init(_ title: String, _ parts: [InputLinePart]) { self.title = title; self.parts = parts }
    public static func note(_ s: String) -> InputDetailLine { var l = InputDetailLine("", [.init(.text, "", "", s)]); l.isNote = true; return l }
}

extension Sketch {
    /// visibleX：画面上看得见的横坐标范围，零点、极值只找这里面的；nil 是先不找
    public func inputDetail(_ id: UUID, _ result: SolveResult, visibleX: ClosedRange<Double>? = nil) -> [InputDetailLine] {
        guard let o = self[id], let row = inputRow(id, result) else { return [] }
        var out: [InputDetailLine] = []
        func f(_ k: String) -> InputRow.Field? { row.fields.first { $0.key == k } }
        func box(_ k: String, _ label: String = "", _ placeholder: String = "") -> InputLinePart {
            let x = f(k)
            return .init(.box, k, label, x?.value ?? "", placeholder: placeholder, fixed: x?.fixed)
        }
        let lock = o.locked ? "已锁定，先解锁" : nil
        func range(_ v: String, _ none: String, _ presets: [(String, String)]) {
            out.append(.init("", [box("min", "$\(v)$ 从", none), box("max", "到", none),
                                      .init(.menu, "range", "常用", choices: presets.map { .init(title: $0.0, value: $0.1) }, fixed: lock)]))
        }
        var chips = row.extras.map { InputLinePart(.chip, $0.key, $0.title, on: $0.on, fixed: lock) }
        switch o.definition {
        case .function(let e, let lo, let hi):
            range("x", "不限", [("不限", "|"), ("x ≥ 0", "0|"), ("−5 ~ 5", "-5|5"), ("0 ~ 2π", "0|2\\pi")])
            if let visibleX, let p = CurveAssistant.properties(expr: e, xMin: lo, xMax: hi, visibleX: visibleX, variables: EvalContext.of(self, result: result).variables(for: [e])) {
                if !p.zeros.isEmpty { out.append(.init("零点", [.init(.text, "", "", p.zerosText)])) }
                for (max, t) in [(true, "极大值点"), (false, "极小值点")] {
                    let q = p.extrema.filter { $0.isMaximum == max }
                    if !q.isEmpty { out.append(.init(t, [.init(.text, "", "", q.map { "$(\(AxesLayoutFormat.format($0.point.x, decimals: 3)),\\,\(AxesLayoutFormat.format($0.point.y, decimals: 3)))$" }.joined(separator: "，") + (p.totalExtrema > p.extrema.count ? " …" : ""))])) }
                }
                if p.yIntercept != nil { out.append(.init("$y$ 轴交点", [.init(.text, "", "", p.yInterceptText)])) }
            }
        case .parametric:
            range("t", "", [("0 ~ 2π", "0|2\\pi"), ("−π ~ π", "-\\pi|\\pi"), ("0 ~ 1", "0|1"), ("−5 ~ 5", "-5|5")])
        case .polarCurve:
            range("\\theta", "", [("0 ~ 2π", "0|2\\pi"), ("0 ~ π", "0|\\pi"), ("0 ~ 4π", "0|4\\pi"), ("−π ~ π", "-\\pi|\\pi")])
        case .slider:
            out.append(.init("范围", [box("min", "从"), box("max", "到"), box("step", "步长")]))
        case .conicEquation(let k, _, _, _, _, _):
            out.append(.init("", k == .parabola ? [box("a", "$p$")] : [box("a", "$a$"), box("b", "$b$")]))
            out.append(.init(k == .parabola ? "顶点" : "中心", [box("h"), box("k")]))
            if let x = f("axis") { out.append(.init(x.label, [.init(.segments, "axis", "", x.value, choices: x.choices.map { .init(title: "$\($0.value)$ 轴", value: $0.value) }, fixed: x.fixed)])) }
        case .circleRadius:
            out.append(.init("半径", [box("r")]))
            if f("h") != nil { out.append(.init("圆心", [box("h"), box("k")])) }
        case .polygon(let pts):
            if let s = f("shape") { out.append(.init("形状", [.init(.menu, "shape", "", s.value, choices: s.choices, fixed: s.fixed)])) }
            let rest = row.fields.filter { $0.key != "shape" }
            for i in stride(from: 0, to: rest.count, by: 2) {
                out.append(.init(i == 0 ? "可以改" : "", rest[i..<min(i + 2, rest.count)].map { box($0.key, "$\($0.label)$") }))
            }
            if let p = PolygonEdit(self, id, result.geometry), p.actualShape(in: self) != .free {
                let own = pts.filter { if case .freePoint = self[$0]?.definition { return true }; return false }.compactMap { self[$0]?.name }
                let by = pts.compactMap { self[$0] }.filter { p in if case .freePoint = p.definition { return false }; return true }.map(\.name)
                if !by.isEmpty, !own.isEmpty { out.append(.note("\(by.joined(separator: "、")) 由 \(own.joined(separator: "、")) 决定，跟着动")) }
            }
        case .piecewise(let s): piecewise(s, result, lock, &out)
        case .sequence(let s): sequence(o, s, result, lock, &out)
        default: break
        }
        switch o.definition {
        case .function, .polarCurve, .implicit, .conicEquation, .circleRadius, .piecewise, .sequence:
            if row.latex != nil { chips.append(.init(.chip, "label", "式子", on: o.label.visible && o.label.text != nil, fixed: lock)) }
        default: break
        }
        if !chips.isEmpty { out.append(.init("标出", chips)) }
        if let n = row.note { out.append(.note(n)) }
        return out
    }

    private func piecewise(_ s: PiecewiseSpec, _ r: SolveResult, _ lock: String?, _ out: inout [InputDetailLine]) {
        func span(_ i: String, _ lo: String, _ hi: String, _ a: Bool, _ b: Bool, _ ends: (String, String)) -> [InputLinePart] {
            [.init(.bracket, "loClosed" + i, "", a ? "[" : "(", fixed: lock), .init(.box, "lo" + i, "", lo, placeholder: ends.0, fixed: lock),
             .init(.box, "hi" + i, ",", hi, placeholder: ends.1, fixed: lock), .init(.bracket, "hiClosed" + i, "", b ? "]" : ")", fixed: lock)]
        }
        for (i, p) in s.pieces.enumerated() {
            out.append(.init("", [.init(.formula, "expr\(i)", "", p.expr, fixed: lock)]))
            out.append(.init("$x$ 在", span("\(i)", p.lo, p.hi, p.loClosed, p.hiClosed, ("-∞", "+∞")) + (s.pieces.count > 1 ? [.init(.remove, "del\(i)", "删除这一段", fixed: lock)] : [])))
        }
        out.append(.init("", [.init(.button, "add", "＋ 添加一段", fixed: lock)]))
        out.append(.init("周期", span("P", s.periodLo, s.periodHi, s.periodLoClosed, s.periodHiClosed, ("左端", "右端"))))
        if s.hasPeriodInput {
            out.append(.init("延拓", [.init(.box, "rangeLo", "从", s.rangeLo, placeholder: "不限", fixed: lock), .init(.box, "rangeHi", "到", s.rangeHi, placeholder: "不限", fixed: lock)]))
            if let h = CurveAssistant.periodHint(s, variables: EvalContext.of(self, result: r).variables(for: s.pieces.flatMap { [$0.expr, $0.lo, $0.hi] } + [s.periodLo, s.periodHi, s.rangeLo, s.rangeHi])) { out.append(.note(h.text)) }
        } else { out.append(.note("写上一个周期的两端，图像就左右重复；空着不重复")) }
        out.append(.init("端点", [.init(.chip, "endpoints", "画实心、空心点", on: s.showEndpoints, fixed: lock)]))
    }

    private func sequence(_ o: GeoObject, _ s: SequenceSpec, _ r: SolveResult, _ lock: String?, _ out: inout [InputDetailLine]) {
        let sym = SequenceSpec.baseSymbol(o.name), c = EvalContext.of(self, result: r)
        let order = s.mode == .recursive ? (try? SequenceSpec.preprocessRecursive(s.expr, name: o.name, existingVariables: Set(c.variables.keys)).order) ?? 1 : 1
        out.append(.init("写法", [.init(.segments, "mode", "", s.mode.rawValue, choices: SequenceSpec.Mode.allCases.map { .init(title: $0.title, value: $0.rawValue) }, fixed: lock)]))
        out.append(.init(s.mode == .explicit ? "$\(sym)_n=$" : "$\(sym)_{n+1}=$", [.init(.formula, "expr", "", s.expr, fixed: lock)]))
        if s.mode == .recursive {
            out.append(.init(SequenceSpec.initialTermsLabel(symbol: sym, start: s.startIndex, order: order), [.init(.box, "first", "", s.first, placeholder: SequenceSpec.initialTermsPlaceholder(order: order), fixed: lock)]))
            if order > 1 { out.append(.note(SequenceSpec.orderHint(order: order) + "，用逗号隔开")) }
        }
        out.append(.init("项数", [.init(.box, "count", "", s.count, placeholder: "20", fixed: lock), .init(.box, "start", "起点", "\(s.startIndex)", placeholder: "1", fixed: lock)]))
        let styles = SequenceSpec.PlotStyle.available(for: s.mode, order: order), style = s.effectiveStyle(name: o.name)
        out.append(.init("画法", [.init(.menu, "style", "", style.rawValue, choices: styles.map { .init(title: $0.title, value: $0.rawValue) }, fixed: lock)]))
        out.append(.note(style.about))
        var chips = [InputLinePart(.chip, "notes", "标注", on: s.showNotes, fixed: lock)]
        if style != .cobweb { chips.append(.init(.chip, "sums", "前 $n$ 项和", on: s.showPartialSums, fixed: lock)) }
        chips.append(.init(.chip, "limit", "极限带", on: s.showLimit, fixed: lock))
        out.append(.init("图上", chips))
        guard case .sequence(let g)? = r.geometry[o.id] else { return }
        if s.showLimit {
            out.append(.init("极限", [.init(.box, "L", "$L$", s.limitExpr, placeholder: "0", fixed: lock), .init(.box, "eps", "$\\varepsilon$", s.epsExpr, placeholder: "0.1", fixed: lock)]))
            if let b = g.limitBand { out.append(.note(b.n0.map { "从第 $N_0=\($0)$ 项起，全部落在宽 $2\\varepsilon$ 的带子里" } ?? "画出来的这些项还没有全部落进带子")) }
        }
        let sums = s.showPartialSums && style != .cobweb, items = g.previewItems(limit: sums ? 3 : 4, decimals: 4)
        if !items.isEmpty {
            out.append(.init("前几项", [.init(.text, "", "", items.map { "$\($0.value)$" }.joined(separator: "，") + " …")]))
            if sums { out.append(.init("$S_n$", [.init(.text, "", "", items.map { "$\($0.sum)$" }.joined(separator: "，") + " …")])) }
        }
        if let n = g.truncationNotice { out.append(.note(n)) }
    }

    // MARK: 分段函数、数列里的数

    func edited(_ s: PiecewiseSpec, _ key: String, _ v: String) throws -> PiecewiseSpec {
        var s = s
        let i = Int(key.filter(\.isNumber)) ?? 0, k = key.filter { !$0.isNumber }
        func at(_ f: (inout PiecewisePiece) -> Void) { if s.pieces.indices.contains(i) { f(&s.pieces[i]) } }
        switch k {
        case "expr": at { $0.expr = CurveAssistant.droppingLeftSide(v) }
        case "lo": at { $0.lo = v }
        case "hi": at { $0.hi = v }
        case "loClosed": at { $0.loClosed.toggle() }
        case "hiClosed": at { $0.hiClosed.toggle() }
        case "loP", "hiP":
            let left = k == "loP", old = left ? s.periodHi : s.periodLo
            // 两端要成对：清空一头就是不重复；先写了一头，另一头接着分段的端点，没有就差 1
            var other = v.isEmpty ? "" : old
            if !v.isEmpty, old.isEmpty {
                let edge = left ? s.pieces.last?.hi ?? "" : s.pieces.first?.lo ?? ""
                func n(_ t: String) -> Double? { (try? ExprParser.parse(t))?.constant }
                if let a = n(v), let b = n(edge), left ? b > a : b < a { other = edge }
                else { other = n(v).map { ConicForm.text($0 + (left ? 1 : -1)) } ?? "(\(v))\(left ? "+" : "-")1" }
            }
            (s.periodLo, s.periodHi) = left ? (v, other) : (other, v)
        case "loClosedP": s.periodLoClosed.toggle()
        case "hiClosedP": s.periodHiClosed.toggle()
        case "rangeLo": s.rangeLo = v
        case "rangeHi": s.rangeHi = v
        case "endpoints": s.showEndpoints.toggle()
        case "del": if s.pieces.count > 1, s.pieces.indices.contains(i) { s.pieces.remove(at: i) }
        case "add":
            // 接着上一段的右端；上一段到无穷远，就在画面上给它截一刀
            guard let last = s.pieces.last else { break }
            var lo = last.hi.trimmingCharacters(in: .whitespaces)
            if lo.isEmpty {
                let a = (try? ExprParser.parse(last.lo))?.constant
                lo = a.map { ConicForm.text($0 + 1) } ?? (last.lo.isEmpty ? "0" : last.lo + "+1")
                s.pieces[s.pieces.count - 1].hi = lo
                s.pieces[s.pieces.count - 1].hiClosed = false
            }
            s.pieces.append(.init(expr: "x", lo: lo, hi: "", loClosed: !s.pieces[s.pieces.count - 1].hiClosed, hiClosed: false))
        default: break
        }
        return s
    }

    func edited(_ s: SequenceSpec, _ key: String, _ v: String, name: String) throws -> SequenceSpec {
        var s = s
        switch key {
        case "mode":
            guard let m = SequenceSpec.Mode(rawValue: v), m != s.mode else { break }
            s.mode = m
            // 通项、递推的式子互相用不上，换一个能画的
            s.expr = m == .explicit ? "1/n" : "\(SequenceSpec.baseSymbol(name))_n/2+1"
            if m == .recursive, SequenceSpec.splitInitialTerms(s.first).isEmpty { s.first = "1" }
        case "expr": s.expr = v
        case "first": s.first = v
        case "count": s.count = v
        case "start":
            guard let n = Int(v), abs(n) <= 10000 else { throw ExprError("起始项号应为整数") }
            s.startIndex = n
        case "style": if let p = SequenceSpec.PlotStyle(rawValue: v) { s.plotStyle = p }
        case "notes": s.showNotes.toggle()
        case "sums": s.showPartialSums.toggle()
        case "L": s.limitExpr = v
        case "eps": s.epsExpr = v
        case "limit":
            s.showLimit.toggle()
            // 刚打开、还没写极限：按最后几项估一个
            if s.showLimit, ["", "0"].contains(s.limitExpr.trimmingCharacters(in: .whitespaces)) {
                s.limitExpr = SequenceSolver.estimatedLimit(s, context: EvalContext.of(self, geometry: Solver.evaluate(self)), name: name) ?? "0"
            }
        default: break
        }
        let styles = SequenceSpec.PlotStyle.available(for: s.mode, order: s.recursiveOrder(name: name))
        if !styles.contains(s.plotStyle) { s.plotStyle = .points }
        return s
    }

    /// 式子标在图上、去掉
    mutating func toggleFormulaLabel(_ id: UUID) {
        guard let o = self[id], let tex = inputRow(id, Solver.solve(self))?.latex else { return }
        if o.label.visible, o.label.text != nil { self[id]?.label.visible = false }
        else { self[id]?.label.text = tex; self[id]?.label.visible = true }
    }
}

// MARK: - “＋”里能选的

public struct InputTemplate: Identifiable, Sendable {
    public var title: String
    /// 先填进新的一行里的字
    public var text: String
    public var presets: [(name: String, text: String)] = []
    public var id: String { title }

    /// 有好几个框的（分段、数列）直接放进画板，再在行里改
    public var definition: Definition? {
        switch title {
        case "分段函数": return .piecewise(.init(pieces: PiecewiseSpec.defaultPieces))
        case "数列": return .sequence(.init())
        default: return nil
        }
    }

    public static func all(in s: Sketch) -> [InputTemplate] {
        let used = Set(s.objects.map(\.name))
        func free(_ from: [String]) -> String { from.first { !used.contains($0) } ?? from[0] + "_1" }
        func presets(_ m: CurvePresetMode) -> [(String, String)] {
            CurvePreset.presets(for: m).map { p in
                switch m {
                case .graph: return (p.name, "y=" + p.primary)
                case .parametric: return (p.name, "(\(p.primary),\(p.secondary ?? "0"))")
                case .polar: return (p.name, "r=" + p.primary)
                case .implicit: return (p.name, p.primary)
                }
            }
        }
        return [
            .init(title: "函数", text: "y=x^2", presets: presets(.graph)),
            .init(title: "圆锥曲线", text: "x^2/9+y^2/4=1", presets: [("椭圆", "x^2/9+y^2/4=1"), ("双曲线", "x^2/4-y^2/3=1"), ("抛物线", "y^2=4x"), ("圆", "(x-1)^2+(y-2)^2=4")]),
            .init(title: "参数方程", text: "(2cos(t),2sin(t))", presets: presets(.parametric)),
            .init(title: "极坐标", text: "r=2cos(\\theta)", presets: presets(.polar)),
            .init(title: "隐函数", text: "x^3+y^3=3xy", presets: presets(.implicit)),
            .init(title: "分段函数", text: ""),
            .init(title: "数列", text: ""),
            .init(title: "滑块", text: free(["a", "b", "c", "k", "m", "d", "p", "q"]) + "=1"),
            .init(title: "点", text: free(["P", "Q", "A", "B", "C", "D", "M", "N"]) + "=(1,2)"),
        ]
    }
}
