import AppKit
import SwiftUI
import Combine
import UniformTypeIdentifiers
import GeoKernel

extension EditorModel {
    // MARK: - 迭代工具与编辑

    /// 状态栏是否应显示“下一步”按钮（选原象点阶段且已选至少一个点）
    var canAdvanceIteration: Bool {
        tool == .iterate && iterationDraft?.phase == .pickingSources && !(iterationDraft?.sources.isEmpty ?? true)
    }

    /// 迭代工具当前状态栏提示
    var iterationHint: String {
        guard let draft = iterationDraft else {
            return "依次选择原象点，选完按回车或点“下一步”"
        }
        func name(_ id: UUID) -> String { sketch[id]?.name ?? "?" }
        switch draft.phase {
        case .pickingSources:
            if draft.sources.isEmpty {
                return "依次选择原象点，选完按回车或点“下一步”"
            }
            let list = draft.sources.map(name).joined(separator: "、")
            return "已选原象点：\(list)（继续选，或按回车 / 点“下一步”）"
        case .pickingTargets:
            let idx = draft.currentTargets.count
            guard idx < draft.sources.count else { return "配对完成" }
            let srcName = name(draft.sources[idx])
            let groupPrefix = draft.completedTargetGroups.isEmpty ? "" : "第 \(draft.completedTargetGroups.count + 1) 组："
            return "\(groupPrefix)\(srcName) 的象点是？（\(idx + 1)/\(draft.sources.count)）"
        case .configuring:
            return "在弹窗里设置深度并点击“完成”，或点“再加一组对应”"
        }
    }

    /// 从已选中的点直接进入迭代（右键菜单“迭代…”用）
    func startIteration(sources: [UUID]) {
        let valid = sources.filter { sketch[$0]?.kind == .point }
        guard !valid.isEmpty else { return }
        tool = .iterate
        var draft = IterationDraft()
        draft.sources = valid
        draft.phase = .pickingTargets
        iterationDraft = draft
        pending = valid
        selection = []
        status.message = nil
        canvasChanged.send()
    }

    /// 迭代工具画布单击处理
    func handleIterationClick(at p: CGPoint) {
        if var d = iterationDraft {
            // 清理已被删掉的点
            d.sources = d.sources.filter { sketch[$0]?.kind == .point }
            if d.sources.isEmpty { iterationDraft = nil } else { iterationDraft = d }
        }
        var draft = iterationDraft ?? IterationDraft()
        switch draft.phase {
        case .pickingSources:
            guard let id = hitTest(p, kinds: [.point]) else {
                status.message = "请单击画布上已有的点作为原象点"
                return
            }
            if draft.sources.contains(id) {
                status.message = "\(sketch[id]?.name ?? "该点") 已选为原象点"
                return
            }
            draft.sources.append(id)
            iterationDraft = draft
            pending = draft.sources
            status.message = nil
            canvasChanged.send()

        case .pickingTargets:
            let idx = draft.currentTargets.count
            guard idx < draft.sources.count else { return }
            let srcName = sketch[draft.sources[idx]]?.name ?? "?"
            guard let id = hitTest(p, kinds: [.point]) else {
                status.message = "请单击一个点作为 \(srcName) 的象点"
                return
            }
            draft.currentTargets.append(id)
            status.message = nil
            if draft.currentTargets.count == draft.sources.count {
                draft.completedTargetGroups.append(draft.currentTargets)
                draft.currentTargets = []
                draft.phase = .configuring
                iterationDraft = draft
                pending = draft.sources
                activeSheet = .iteration
            } else {
                iterationDraft = draft
                pending = draft.sources
            }
            canvasChanged.send()

        case .configuring:
            activeSheet = .iteration
        }
    }

    /// 选完原象点：按回车或点“下一步”进入象点配对
    @discardableResult
    func confirmIterationSources() -> Bool {
        guard tool == .iterate, var draft = iterationDraft, draft.phase == .pickingSources else { return false }
        draft.sources = draft.sources.filter { sketch[$0]?.kind == .point }
        guard !draft.sources.isEmpty else {
            status.message = "请先选择至少一个原象点"
            return false
        }
        draft.phase = .pickingTargets
        draft.currentTargets = []
        iterationDraft = draft
        pending = draft.sources
        status.message = nil
        canvasChanged.send()
        return true
    }

    /// 弹窗中点“再加一组对应”：回到象点配对阶段，为同一组原象点配下一组象点
    func addIterationGroup(depth: String, onlyLast: Bool) {
        guard var draft = iterationDraft else { return }
        draft.depth = depth
        draft.onlyLast = onlyLast
        draft.currentTargets = []
        draft.phase = .pickingTargets
        iterationDraft = draft
        activeSheet = nil
        status.message = nil
        canvasChanged.send()
    }

    /// 在创建弹窗中删掉已配好的某一组对应
    func removeIterationDraftGroup(at index: Int) {
        guard var draft = iterationDraft, draft.completedTargetGroups.count > 1,
              draft.completedTargetGroups.indices.contains(index) else { return }
        draft.completedTargetGroups.remove(at: index)
        iterationDraft = draft
        canvasChanged.send()
    }

    /// 弹窗中点“完成”：创建迭代对象
    func commitIterationDraft(depth: String, onlyLast: Bool) {
        guard let draft = iterationDraft, !draft.completedTargetGroups.isEmpty else {
            cancelIterationDraft()
            return
        }
        let cleaned = depth.trimmingCharacters(in: .whitespacesAndNewlines)
        let spec = IterationSpec(maps: draft.maps, depth: cleaned.isEmpty ? "3" : cleaned, onlyLast: onlyLast)
        activeSheet = nil
        iterationDraft = nil
        pending = []
        var createdID: UUID?
        perform("迭代") { s in
            createdID = s.add(.iteration(spec), label: LabelSpec(visible: false))
        }
        if let createdID {
            selection = [createdID]
            if case .iterationCopies(let ig)? = geometry[createdID], let notice = ig.truncationNotice {
                status.message = notice
            } else {
                status.message = "已创建迭代"
            }
        }
        if prefs.returnToSelect { tool = .select }
        canvasChanged.send()
    }

    /// 取消当前迭代创建流程
    func cancelIterationDraft() {
        iterationDraft = nil
        pending = []
        if case .iteration = activeSheet { activeSheet = nil }
        status.message = nil
        canvasChanged.send()
    }

    /// 迭代工具右键退回一步
    func stepBackIteration() -> Bool {
        guard var draft = iterationDraft else { return false }
        switch draft.phase {
        case .pickingSources:
            guard !draft.sources.isEmpty else { iterationDraft = nil; pending = []; return false }
            draft.sources.removeLast()
            if draft.sources.isEmpty {
                iterationDraft = nil
                pending = []
            } else {
                iterationDraft = draft
                pending = draft.sources
            }
            status.message = "已退回上一步"
            canvasChanged.send()
            return true
        case .pickingTargets:
            if !draft.currentTargets.isEmpty {
                draft.currentTargets.removeLast()
                iterationDraft = draft
            } else if !draft.completedTargetGroups.isEmpty {
                draft.currentTargets = draft.completedTargetGroups.removeLast()
                if !draft.currentTargets.isEmpty { draft.currentTargets.removeLast() }
                iterationDraft = draft
            } else {
                draft.phase = .pickingSources
                iterationDraft = draft
            }
            status.message = "已退回上一步"
            canvasChanged.send()
            return true
        case .configuring:
            activeSheet = nil
            if !draft.completedTargetGroups.isEmpty {
                draft.currentTargets = draft.completedTargetGroups.removeLast()
                if !draft.currentTargets.isEmpty { draft.currentTargets.removeLast() }
            }
            draft.phase = .pickingTargets
            iterationDraft = draft
            status.message = "已退回上一步"
            canvasChanged.send()
            return true
        }
    }

    /// 校验迭代深度表达式（支持数字、滑块名和表达式，须 >= 0）
    func iterationDepthError(_ text: String) -> String? {
        let t = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !t.isEmpty else { return "请输入深度（数字或滑块名）" }
        guard let e = try? ExprParser.parse(t) else { return "表达式不正确" }
        guard let v = try? e.evaluate(EvalContext(variables: solved.variables)), v.isFinite else {
            return "无法计算（滑块名字写对了吗？）"
        }
        guard v >= -1e-9 else { return "深度不能为负数" }
        return nil
    }

    /// 把一组对应格式化成“A→E, B→F …”
    func iterationMapSummary(_ pairs: [IterationPair]) -> String {
        pairs.map { "\(sketch[$0.source]?.name ?? "?")→\(sketch[$0.target]?.name ?? "?")" }.joined(separator: ", ")
    }

    /// 修改已有迭代对象并记撤销（若触发截断则在状态栏提示）
    func editIteration(_ id: UUID, action: String, coalesce: Bool = false, _ body: (inout IterationSpec) -> Void) {
        edit([id], action: action, coalesce: coalesce) { obj in
            guard case .iteration(var spec) = obj.definition else { return }
            body(&spec)
            obj.definition = .iteration(spec)
        }
        if case .iterationCopies(let ig)? = geometry[id], let notice = ig.truncationNotice {
            status.message = notice
        }
    }

    /// 绘制迭代工具配对时的虚线小箭头与高亮圈
    func drawIterationOverlay(_ draft: IterationDraft, in ctx: CGContext) {
        let vp = viewport
        let g = geometry
        ctx.saveGState()

        func drawArrow(from a: Vec2, to b: Vec2, alpha: Double) {
            let sa = vp.toScreen(a), sb = vp.toScreen(b)
            let dx = sb.x - sa.x, dy = sb.y - sa.y
            let dist = hypot(dx, dy)
            ctx.setStrokeColor(SketchRenderer.accent.withAlpha(alpha))
            ctx.setFillColor(SketchRenderer.accent.withAlpha(alpha))
            if dist < 4 {
                // 原象与象点重合（如谢尔宾斯基里的 A→A）：画一个虚线圆环标记自映射
                ctx.setLineWidth(1.5)
                ctx.setLineDash(phase: 0, lengths: [3, 2.5])
                ctx.strokeEllipse(in: CGRect(x: sa.x - 10, y: sa.y - 10, width: 20, height: 20))
                return
            }
            let ux = dx / dist, uy = dy / dist
            let start = CGPoint(x: sa.x + ux * 6, y: sa.y + uy * 6)
            let tip = CGPoint(x: sb.x - ux * 6, y: sb.y - uy * 6)
            let arrowLen: CGFloat = min(9, max(5, dist * 0.25))
            let half: CGFloat = arrowLen * 0.45
            let base = CGPoint(x: tip.x - ux * arrowLen, y: tip.y - uy * arrowLen)
            let nx = -uy, ny = ux
            // 虚线箭杆
            ctx.setLineWidth(1.5)
            ctx.setLineCap(.round)
            ctx.setLineDash(phase: 0, lengths: [4, 3])
            ctx.move(to: start)
            ctx.addLine(to: base)
            ctx.strokePath()
            // 实心小箭头
            ctx.setLineDash(phase: 0, lengths: [])
            ctx.addLines(between: [
                tip,
                CGPoint(x: base.x + nx * half, y: base.y + ny * half),
                CGPoint(x: base.x - nx * half, y: base.y - ny * half),
            ])
            ctx.closePath()
            ctx.fillPath()
        }

        // 已配好的历史对应组（略淡）
        for group in draft.completedTargetGroups {
            for (s, t) in zip(draft.sources, group) {
                if let pa = g[s]?.asPoint, let pb = g[t]?.asPoint {
                    drawArrow(from: pa, to: pb, alpha: 0.45)
                }
            }
        }
        // 当前正在配的这一组（醒目）
        for (s, t) in zip(draft.sources, draft.currentTargets) {
            if let pa = g[s]?.asPoint, let pb = g[t]?.asPoint {
                drawArrow(from: pa, to: pb, alpha: 0.92)
            }
        }
        // 标出当前正在寻找象点的原象点，以及指向鼠标的淡虚线
        if draft.phase == .pickingTargets, draft.currentTargets.count < draft.sources.count,
           let cur = g[draft.sources[draft.currentTargets.count]]?.asPoint {
            let sc = vp.toScreen(cur)
            ctx.setStrokeColor(SketchRenderer.accent.withAlpha(0.95))
            ctx.setLineWidth(2)
            ctx.setLineDash(phase: 0, lengths: [])
            ctx.strokeEllipse(in: CGRect(x: sc.x - 10, y: sc.y - 10, width: 20, height: 20))
            if let m = mouseScreen {
                ctx.setStrokeColor(SketchRenderer.accent.withAlpha(0.45))
                ctx.setLineWidth(1.2)
                ctx.setLineDash(phase: 0, lengths: [4, 4])
                ctx.move(to: sc)
                ctx.addLine(to: m)
                ctx.strokePath()
            }
        }
        ctx.restoreGState()
    }

    /// 命中检测：点在迭代副本的任一笔上即可选中该迭代对象（优先级略低于原图控制点）
    func hitIteration(_ ig: IterationGeom, to p: CGPoint, vp: Viewport) -> (Int, Double)? {
        let copies = ig.visibleCopies
        guard !copies.isEmpty else { return nil }
        let byId = Dictionary(sketch.objects.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        var best: (Int, Double)?
        func consider(_ pr: Int, _ dist: Double) {
            if best == nil || pr < best!.0 || (pr == best!.0 && dist < best!.1) {
                best = (pr, dist)
            }
        }
        for copy in copies {
            for item in copy.items {
                let st = byId[item.sourceID]?.style ?? Style(color: .ink)
                switch item.geometry {
                case .point(let w):
                    guard st.showDot else { continue }
                    let d = Double(vp.toScreen(w).distance(to: p))
                    if d <= st.pointSize + 5 { consider(1, d) }
                case .line(let l):
                    let d = vp.toScreen(l).distance(to: p.vec)
                    if d <= 6 { consider(1, d) }
                case .circle(let c, let r):
                    let d = abs(Double(vp.toScreen(c).distance(to: p)) - r * vp.scale)
                    if d <= 6 { consider(1, d) }
                case .polygon(let pts):
                    let sp = pts.map { vp.toScreen($0).vec }
                    var dmin = Double.infinity
                    for i in sp.indices {
                        let e = LineGeom(p: sp[i], q: sp[(i + 1) % sp.count], kind: .segment)
                        dmin = min(dmin, e.distance(to: p.vec))
                    }
                    if dmin <= 6 { consider(1, dmin) }
                    else if GeoMath.polygonContains(sp, p.vec) { consider(2, 0.5) }
                case .fill(let f):
                    if f.contains(vp.toWorld(p)) { consider(2, 1.5) }
                case .function(let f):
                    if let d = functionDistance(f, to: p, vp), d <= 6 { consider(1, d) }
                case .conic, .arc, .polyline:
                    if let d = curveScreenDistance(item.geometry, to: p, vp), d <= 6 { consider(1, d) }
                    else if case .arc(let a) = item.geometry, a.sector, a.contains(point: vp.toWorld(p)),
                            vp.toWorld(p).distance(to: a.center) <= a.radius {
                        consider(2, 0.5)
                    }
                case .angle(let a):
                    let c = vp.toScreen(a.vertex)
                    let d = Double(c.distance(to: p))
                    if d <= a.radius + 4 && d > 3 { consider(2, d) }
                case .solid(let sg):
                    var dmin = Double.infinity
                    for seg in sg.segments {
                        let e = LineGeom(p: vp.toScreen(seg.a).vec, q: vp.toScreen(seg.b).vec, kind: .segment)
                        dmin = min(dmin, e.distance(to: p.vec))
                    }
                    if dmin <= 6 { consider(1, dmin) }
                default:
                    break
                }
                if let b = best, b.0 == 1, b.1 < 1.0 { return b }
            }
        }
        return best
    }
}
