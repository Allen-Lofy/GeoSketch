import AppKit
import SwiftUI
import Combine
import UniformTypeIdentifiers
import GeoKernel

extension EditorModel {
    // MARK: - 曲线与数列

    func closeCurveInput() {
        curveInput = nil
        curvePreview = nil
        if let v = viewBeforeCurve, sketch.view == v.framed { document.sketch.view = v.old }
        viewBeforeCurve = nil
        if tool == .function { tool = .select }
    }

    /// 画布上的高亮：正在输入的曲线也亮着。数列图上细节多，光晕会盖住，所以不加
    func shownHighlight(preview: UUID?) -> Set<UUID> {
        guard let id = preview, curvePreview?.kind != .sequence else { return highlighted.subtracting(preview.map { [$0] } ?? []) }
        return highlighted.union([id])
    }

    /// 新建数列、画板上还没有别的图形时：把图放到合适的大小（蛛网图在 100% 下常常挤成一小团）
    func frameSequencePreview(_ spec: SequenceSpec) {
        guard curveInput?.editing == nil, viewSize.width > 10, !sketch.objects.contains(where: { o in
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
        guard let def = curvePreview else { return (sketch, geometry, nil) }
        if let cached = displayCache, cached.revision == document.revision, cached.definition == def {
            return (cached.sketch, cached.geometry, cached.preview)
        }
        var s = sketch
        let pid: UUID
        if let id = curveInput?.editing, s.contains(id) {
            s[id]?.definition = def
            pid = id
        } else {
            pid = s.add(def)
        }
        let g = Solver.solve(s).geometry
        displayCache = (document.revision, def, s, g, pid)
        return (s, g, pid)
    }

    func commitFunction(edit id: UUID?, definition def: Definition, label: String?) {
        let isSeq = def.kind == .sequence
        if let id {
            edit([id], action: isSeq ? "修改数列" : "修改函数") { o in
                o.definition = def
                if let label { o.label.text = label }
            }
        } else {
            var newId: UUID?
            perform(isSeq ? "数列" : "函数图像") { s in
                newId = s.add(def, label: LabelSpec(text: label, visible: label != nil, offset: Vec2(6, 6), fontSize: 16))
            }
            if let newId { selection = [newId] }
            tool = .select
        }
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

    /// 表达式能用当前的滑块变量算出有限的值（边输入边生效时，半截的输入不应用）
    func evaluates(_ s: String) -> Bool {
        guard let e = try? ExprParser.parse(s), let v = try? e.evaluate(EvalContext(variables: solved.variables)) else { return false }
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
