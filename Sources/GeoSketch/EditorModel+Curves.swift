import AppKit
import SwiftUI
import Combine
import UniformTypeIdentifiers
import GeoKernel

extension EditorModel {
    // MARK: - 曲线与数列

    /// 曲线面板现在的情形：新曲线还没加入画板 / 画板上的曲线改过、还没确定 / 没有要保存的
    enum CurveStage { case new, changed, saved }
    var curveStage: CurveStage { editingCurve == nil ? .new : curveDraft == curveSaved && curveDraft != nil ? .saved : .changed }

    /// 面板里正在改的、画板上已有的曲线（被删掉或撤销掉以后，面板里的算新曲线）
    var editingCurve: UUID? { curveInput?.editing.flatMap { sketch.contains($0) ? $0 : nil } }

    /// 工具栏上这一格要不要亮着：“曲线”看面板开没开
    func isOn(_ t: Tool) -> Bool { t == .function ? inputArea.map { !$0.newText.isEmpty } ?? (curveInput != nil) : tool == t }

    /// 工具栏的“曲线”、快捷键：打开或关上面板。写了还没加入的式子不会丢，只收成一行
    func toggleCurvePanel() {
        if let inputArea { inputArea.toggle(); return }
        guard curveInput != nil else { curveInput = CurveInput(editing: nil); return }
        if curveParked { curveParked = false; return }
        switch curveStage {
        case .new: if curveDraft == curveSaved { closeCurveInput() } else { curveParked = true }
        case .saved: closeCurveInput()
        case .changed: if commitCurveDraft() { closeCurveInput() } else { curveParked = true }
        }
    }

    /// 改画板上的一条曲线。面板里写好还没加入的先加入，不丢
    func editCurve(_ id: UUID) {
        if let inputArea { inputArea.edit(id); return }
        if editingCurve == id { curveParked = false; return }
        if curveInput != nil, curveDraft != curveSaved { commitCurveDraft() }
        curveInput = CurveInput(editing: id)
    }

    func closeCurveInput() {
        inputArea?.reset()
        curveInput = nil
        curvePreview = nil
        curveParked = false
        if let v = viewBeforeCurve, sketch.view == v.framed { document.sketch.view = v.old }
        viewBeforeCurve = nil
    }

    /// 在式子框里按回车：加入画板或保存修改，面板留着；没有要保存的就关上
    func submitCurve() {
        if curveStage == .saved { closeCurveInput() } else { commitCurveDraft() }
    }

    /// 右边的主按钮：加入画板 / 完成修改 / 新建下一条
    func curveMainAction() {
        switch curveStage {
        case .new: commitCurveDraft()
        case .changed: if commitCurveDraft() { closeCurveInput() }
        case .saved:
            let parked = curveParked
            curveInput = CurveInput(editing: nil)
            if parked { curveParked = true; curveInput?.focuses = true }
        }
    }
    var curveMainTitle: String {
        switch curveStage { case .new: return "加入画板"; case .changed: return "完成修改"; case .saved: return "新建下一条" }
    }

    /// 左边的按钮、式子框里按 Esc：丢弃 / 放弃修改 / 关闭
    func cancelCurve() {
        if let o = curveOriginal, sketch.contains(o.id) {
            curveInput = nil
            edit([o.id], action: "放弃修改") { $0.definition = o.definition; $0.label = o.label }
        }
        closeCurveInput()
    }
    var curveCancelTitle: String {
        switch curveStage { case .new: return "丢弃"; case .changed: return "放弃修改"; case .saved: return "关闭" }
    }

    /// 把面板里写好的曲线放进画板（或改好正在编辑的那条），面板留着接着改这一条。
    /// confirmed 为 false：点画布时先用上，还可以“放弃修改”
    @discardableResult
    func commitCurveDraft(confirmed: Bool = true) -> Bool {
        guard curveInput != nil, let draft = curveDraft else { return false }
        let id = editingCurve
        if let id, draft != curveApplied {
            let before = sketch[id]
            writeCurve(draft, id)
            guard sketch[id]?.definition == draft.definition else { return false }
            if curveOriginal == nil { curveOriginal = before }
        } else if id == nil {
            curveInput?.editing = writeCurve(draft, nil)
            viewBeforeCurve = nil
        }
        curveApplied = draft
        if confirmed || id == nil { curveSaved = draft; curveOriginal = nil }
        return true
    }

    /// 点画布时：面板里的曲线先正式用上，这一下点到的才和看到的一样（取线上的点、交点、切线…）。
    /// 新曲线只在点到它时加入；正在改的曲线，改动直接用上
    func useDraftCurve(at p: CGPoint) {
        inputArea?.settle()
        guard let draft = curveDraft, let id = display.preview else { return }
        if editingCurve == nil {
            let kinds = tool.hoverKinds
            guard kinds?.isEmpty != true, hitTest(p, kinds: kinds, onlyPreview: id) != nil else { return }
        } else if draft == curveApplied { return }
        commitCurveDraft(confirmed: false)
    }

    /// 正在改的曲线在别处变了（撤销、属性栏、点改名）：面板重新读一遍
    func rereadCurve(since old: Sketch) {
        inputArea?.sketchChanged()
        guard !writingCurve, let input = curveInput, let id = input.editing, let a = old[id], let b = sketch[id], a.definition != b.definition else { return }
        let parked = curveParked
        curveInput = CurveInput(editing: id, focuses: false)
        if parked { curveParked = true }
    }

    @discardableResult
    private func writeCurve(_ draft: CurveDraft, _ id: UUID?) -> UUID? {
        writingCurve = true
        defer { writingCurve = false }
        let def = draft.definition, isSeq = def.kind == .sequence
        var written = id
        func write(_ s: inout Sketch) {
            if let id {
                s[id]?.definition = def
                if let label = draft.label { s[id]?.label.text = label; s[id]?.label.visible = true }
                else if s[id]?.label.text != nil, { if case .parametric = def { return false }; return true }() { s[id]?.label.visible = false }
            } else {
                written = s.add(def, label: LabelSpec(text: draft.label, visible: draft.label != nil, offset: Vec2(6, 6)))
            }
        }
        perform(id == nil ? (isSeq ? "数列" : "函数图像") : (isSeq ? "修改数列" : "修改函数"), write)
        if id == nil, tool == .select, let written { selection = [written] }
        return written
    }

    /// 画布上的高亮：正在输入的曲线也亮着。数列图上细节多，光晕会盖住，所以不加
    func shownHighlight(preview: UUID?) -> Set<UUID> {
        guard let id = preview, curvePreview?.kind != .sequence, inputArea?.draft == nil || display.sketch[id]?.kind != .sequence else { return highlighted.subtracting(preview.map { [$0] } ?? []) }
        return highlighted.union([id])
    }

    /// 新建数列、画板上还没有别的图形时：把图放到合适的大小（蛛网图在 100% 下常常挤成一小团）
    func frameSequencePreview(_ spec: SequenceSpec) {
        guard editingCurve == nil, viewSize.width > 10, !sketch.objects.contains(where: { o in
            if case .axisLine = o.definition { return false }
            return !o.hidden && o.kind != .axes && o.kind != .slider
        }) else { return }
        var s = sketch
        s.objects.removeAll { $0.kind == .slider }
        s.add(.sequence(spec))
        guard var v = SketchRenderer.fittingView(for: s, geometry: Solver.evaluate(s), size: viewSize, padding: 44) else { return }
        v.scale = min(v.scale, 400)
        viewBeforeCurve = (viewBeforeCurve?.old ?? sketch.view, v)
        document.sketch.view = v
    }

    /// 画布实际显示的画板：曲线输入面板打开时，把正在输入的曲线放进去（新建的加一个临时对象，编辑的替换定义）
    var display: (sketch: Sketch, geometry: [UUID: Geometry], preview: UUID?) {
        guard let def = curvePreview else { return inputArea?.shown ?? (sketch, geometry, nil) }
        if let cached = displayCache, cached.revision == document.revision, cached.definition == def {
            return (cached.sketch, cached.geometry, cached.preview)
        }
        var s = sketch
        let pid: UUID
        if let id = editingCurve {
            s[id]?.definition = def
            pid = id
        } else {
            pid = s.add(def)
        }
        let g = Solver.solve(s).geometry
        displayCache = (document.revision, def, s, g, pid)
        return (s, g, pid)
    }

    /// 修改已有数列并记撤销（超出项数上限时在状态栏提示）
    func editSequence(_ id: UUID, action: String, coalesce: Bool = false, _ body: (inout SequenceSpec) -> Void) {
        edit([id], action: action, coalesce: coalesce) { obj in
            guard case .sequence(var spec) = obj.definition else { return }
            body(&spec)
            obj.definition = .sequence(spec)
        }
        if case .sequence(let seq)? = geometry[id], let notice = seq.truncationNotice {
            status.message = notice
        }
    }

    // MARK: - 区域

    /// 区域的默认上下限：画面中心附近相邻的两个交点（或与 x 轴的交点）；没有就取画面中间一段
    func suggestedBounds(upper: UUID, lower: UUID?) -> (String, String) {
        let lo = viewport.worldMin.x, hi = viewport.worldMax.x, mid = (lo + hi) / 2
        let fallback = (AxesLayoutFormat.format((mid - (hi - lo) / 6).rounded()), AxesLayoutFormat.format((mid + (hi - lo) / 6).rounded()))
        guard let up = geometry[upper].flatMap(FunctionFeatures.evaluator) else { return fallback }
        let low = lower.flatMap { geometry[$0].flatMap(FunctionFeatures.evaluator) }
        func d(_ x: Double) -> Double? {
            guard let a = up(x) else { return nil }
            if let low { return low(x).map { a - $0 } }
            return a
        }
        var roots: [Double] = []
        let n = 3000
        var px = lo, pv = d(lo)
        for i in 1...n {
            let x = lo + (hi - lo) * Double(i) / Double(n)
            let v = d(x)
            if let a = pv, let b = v, a * b <= 0, a != b {
                var l = px, h = x, fl = a
                for _ in 0..<60 {
                    let m = (l + h) / 2
                    guard let fm = d(m) else { break }
                    if (fm < 0) == (fl < 0) { l = m; fl = fm } else { h = m }
                }
                roots.append((l + h) / 2)
            }
            px = x; pv = v
        }
        // 采样点恰好落在根上时，相邻两个区间会各报一次：去重
        var uniq: [Double] = []
        for r in roots where !uniq.contains(where: { abs($0 - r) < 1e-6 * max(1, hi - lo) }) { uniq.append(r) }
        roots = uniq
        guard roots.count >= 2 else { return fallback }
        var best = (roots[0], roots[1])
        for i in 0..<(roots.count - 1) where abs((roots[i] + roots[i + 1]) / 2 - mid) < abs((best.0 + best.1) / 2 - mid) {
            best = (roots[i], roots[i + 1])
        }
        let f = { (x: Double) in AxesLayoutFormat.format(x, decimals: 4) }
        return (f(best.0), f(best.1))
    }

    func commitRegion(upper: UUID, lower: UUID?, a: String, b: String) {
        var id: UUID?
        perform("区域") { s in id = s.add(.region(upper: upper, lower: lower, a: a, b: b)) }
        if let id { selection = [id] }
    }

    /// 表达式能用当前的滑块、坐标和长度算出有限的值（边输入边生效时，半截的输入不应用）
    func evaluates(_ s: String) -> Bool {
        guard let e = try? ExprParser.parse(s), let v = try? e.evaluate(evalContext) else { return false }
        return v.isFinite
    }

    func editRegionBounds(_ id: UUID, a: String, b: String) {
        guard evaluates(a), evaluates(b) else { return }
        edit([id], action: "修改区域范围", coalesce: true) { o in
            if case .region(let u, let l, _, _) = o.definition { o.definition = .region(upper: u, lower: l, a: a, b: b) }
        }
    }

    /// 区域的定积分与面积
    func regionIntegrals(upper: UUID, lower: UUID?, a: Double, b: Double) -> (signed: Double, area: Double)? {
        guard let up = geometry[upper].flatMap(FunctionFeatures.evaluator) else { return nil }
        var low: ((Double) -> Double?)?
        if let lower {
            guard let e = geometry[lower].flatMap(FunctionFeatures.evaluator) else { return nil }
            low = e
        }
        return FunctionFeatures.integrals(upper: up, lower: low, a: a, b: b)
    }
}
