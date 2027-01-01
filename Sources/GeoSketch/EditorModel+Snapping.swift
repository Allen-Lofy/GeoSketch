import AppKit
import SwiftUI
import Combine
import UniformTypeIdentifiers
import GeoKernel

extension EditorModel {
    // MARK: - 附着（拖动自由点到线 / 圆 / 交点上）

    struct AttachTarget {
        var point: Vec2
        var definition: Definition
        var curves: [UUID]
    }

    func attachTarget(for w: Vec2, excluding: Set<UUID>) -> AttachTarget? {
        guard prefs.snapAttach else { return nil }
        let k = prefs.snapStrength * Self.snapScale
        let vp = viewport, g = geometry
        let sp = vp.toScreen(w)
        // 拖动时不附着到坐标轴（坐标轴只做坐标吸附），避免点被“困”在轴上
        let axisLines = Set(sketch.objects.filter { if case .axisLine = $0.definition { return true }; return false }.map(\.id))
        let curves = curvesNear(sp, tolerance: 10 * k, excluding: excluding.union(axisLines))
        if curves.count >= 2, let (a, b, br) = nearestIntersection(curves, to: sp, tolerance: 12 * k),
           let ga = g[a], let gb = g[b], let p = GeoMath.intersections(ga, gb)[br] {
            return AttachTarget(point: p, definition: .intersection(a: a, b: b, branch: br), curves: [a, b])
        }
        guard let c = curves.first else { return nil }
        switch g[c] {
        case .line(let l)?:
            let t = l.clamp(l.parameter(of: w))
            return AttachTarget(point: l.point(at: t), definition: .pointOnLine(line: c, t: t), curves: [c])
        case .circle(let center, let r)?:
            let d = w - center
            let angle = atan2(d.y, d.x)
            return AttachTarget(point: center + Vec2(cos(angle), sin(angle)) * r,
                                definition: .pointOnCircle(circle: c, angle: angle), curves: [c])
        case let geo?:
            guard let best = closestOnCurve(geo, to: w, vp) else { return nil }
            return AttachTarget(point: best.point, definition: .pointOnCurve(curve: c, t: best.t), curves: [c])
        default:
            return nil
        }
    }

    /// 把附着在线 / 圆上的点（或交点）变回自由点，位置不变
    func detach(_ id: UUID) {
        for o in sketch.objects where o.polygonInfo != nil {
            if let poly = PolygonEdit(sketch, o.id, geometry), poly.ownsVertex(id) {
                status.message = "请先在" + poly.title + "里解锁数值或选择“恢复任意”"
                return
            }
        }
        guard let p = geometry[id]?.asPoint else { return }
        edit([id], action: "变为自由点") { $0.definition = .freePoint(x: p.x, y: p.y) }
    }

    // MARK: - 吸附

    struct SnapResult {
        var point: Vec2
        /// 与其他点对齐时显示的参考线（世界坐标）
        var guideX: Double?
        var guideY: Double?
        var snapped = false
    }

    /// 轴上的点只沿轴移动。先投影，再吸附到网格，最后仍用原直线的参数保存约束。
    func lineParameter(_ id: UUID, line: LineGeom, at w: Vec2) -> Double {
        let t = line.clamp(line.parameter(of: w))
        guard case .axisLine? = sketch[id]?.definition, prefs.snapGrid, !snapPaused else { return t }
        let target = snap(line.point(at: t), gridOnly: true).point
        return line.clamp(line.parameter(of: target))
    }

    /// 吸附规则（屏幕像素）：
    /// - 网格交点 12px（x、y 同时吸附）
    /// - 坐标轴 8px、网格线 6px、与其他点水平 / 竖直对齐 7px（各方向独立）
    /// 按住“暂停吸附”键（默认 ⌥）可临时关闭。
    func snap(_ w: Vec2, excluding: Set<UUID> = [], gridOnly: Bool = false) -> SnapResult {
        var r = SnapResult(point: w)
        if snapPaused { return r }
        let scale = viewport.scale, k = prefs.snapStrength * Self.snapScale
        var xCands: [(value: Double, tol: Double, guide: Bool)] = []
        var yCands: [(value: Double, tol: Double, guide: Bool)] = []

        // 所有直角网格共用同一套候选，按距离选格点，不受图层顺序影响。
        var nearest: Vec2?
        func considerGrid(origin: Vec2, cell: Vec2) {
            guard cell.x > 0, cell.y > 0 else { return }
            let q = w - origin
            let node = origin + Vec2((q.x / cell.x).rounded() * cell.x, (q.y / cell.y).rounded() * cell.y)
            let d = node.distance(to: w)
            if d * scale <= 12 * k, d < (nearest?.distance(to: w) ?? .infinity) { nearest = node }
            xCands.append((node.x, 6, false))
            yCands.append((node.y, 6, false))
        }
        for obj in sketch.objects where !obj.hidden && !excluding.contains(obj.id) {
            if case .grid(let g) = obj.definition {
                let pad = 6 * k / scale
                guard w.x >= g.lo.x - pad, w.x <= g.hi.x + pad, w.y >= g.lo.y - pad, w.y <= g.hi.y + pad else { continue }
                if g.showGrid && prefs.snapGrid { considerGrid(origin: g.origin, cell: g.cell) }
                // 独立坐标轴只吸附到实际画出的轴和刻度，不能在空白处生成一张隐形网格。
                if !g.showGrid && g.axes.showTicks && prefs.snapGrid {
                    let q = w - g.origin
                    if g.axes.showXAxis && abs(q.y) <= pad {
                        xCands.append((g.origin.x + (q.x / g.cell.x).rounded() * g.cell.x, 6, false))
                    }
                    if g.axes.showYAxis && abs(q.x) <= pad {
                        yCands.append((g.origin.y + (q.y / g.cell.y).rounded() * g.cell.y, 6, false))
                    }
                }
                if !gridOnly && prefs.snapAxes {
                    if g.axes.showYAxis { xCands.append((g.origin.x, 8, false)) }
                    if g.axes.showXAxis { yCands.append((g.origin.y, 8, false)) }
                }
                continue
            }
            guard case .axes(let spec) = obj.definition else { continue }
            if spec.polar {
                // 极坐标网格：同心圆和每 15° 一条射线的交点 12px；否则吸到最近的圆（沿半径方向）或射线 6px
                let R = AxesPlan.polarRadius(spec), step = AxesLayout.xStep(spec, scale: scale)
                let rho = w.length
                if spec.showGrid && prefs.snapGrid && rho <= R + 6 / scale {
                    let unit = Double.pi / 12
                    let th = atan2(w.y, w.x)
                    let rr = min((rho / step).rounded() * step, R), tt = (th / unit).rounded() * unit
                    let node = rr < 1e-12 ? Vec2.zero : Vec2(cos(tt), sin(tt)) * rr
                    if node.distance(to: w) * scale <= 12 * k { r.point = node; r.snapped = true; return r }
                    // 最近的圆（含最外圈）
                    let ring = abs(rho - R) < abs(rho - rr) ? R : rr
                    let onRing = rho > 1e-12 ? w * (ring / rho) : w
                    // 最近的射线
                    let dir = Vec2(cos(tt), sin(tt)), along = max(0, w.dot(dir))
                    let onRay = dir * along
                    let dRing = onRing.distance(to: w), dRay = onRay.distance(to: w)
                    if ring > 0, dRing <= dRay, dRing * scale <= 6 * k { r.point = onRing; r.snapped = true; return r }
                    if dRay * scale <= 6 * k { r.point = onRay; r.snapped = true; return r }
                }
                // 极轴（x 轴正半轴）、y 轴
                if !gridOnly && spec.showXAxis && prefs.snapAxes && w.x >= 0 { yCands.append((0, 8, false)) }
                if !gridOnly && spec.showYAxis && prefs.snapAxes { xCands.append((0, 8, false)) }
                continue
            }
            // 有限的网格外面不吸附到网格
            let onGrid = (!spec.xFinite || (w.x >= spec.xMin && w.x <= spec.xMax)) && (!spec.yFinite || (w.y >= spec.yMin && w.y <= spec.yMax))
            if spec.showGrid && prefs.snapGrid && onGrid {
                let sx = AxesLayout.xStep(spec, scale: scale), sy = AxesLayout.yStep(spec, scale: scale)
                considerGrid(origin: .zero, cell: Vec2(sx, sy))
            }
            if !gridOnly && spec.showYAxis && prefs.snapAxes { xCands.append((0, 8, false)) }
            if !gridOnly && spec.showXAxis && prefs.snapAxes { yCands.append((0, 8, false)) }
        }
        let grid = prefs.alignmentGrid
        if prefs.snapGrid && grid.enabled {
            considerGrid(origin: .zero, cell: Vec2(grid.spacing, grid.spacing))
        }
        if let nearest { return SnapResult(point: nearest, snapped: true) }
        if !gridOnly && prefs.snapAlign {
            let g = geometry
            func align(_ p: Vec2) {
                xCands.append((p.x, 7, true))
                yCands.append((p.y, 7, true))
            }
            for obj in sketch.objects where !obj.hidden && !excluding.contains(obj.id) {
                if obj.kind == .point, let p = g[obj.id]?.asPoint { align(p) }
                if obj.kind == .image, !obj.locked, case .image(let image)? = g[obj.id] {
                    image.corners.forEach(align)
                    align(image.center)
                }
            }
        }

        func best(_ v: Double, _ cands: [(value: Double, tol: Double, guide: Bool)]) -> (value: Double, tol: Double, guide: Bool)? {
            cands.filter { abs($0.value - v) * scale <= $0.tol * k }
                .min { abs($0.value - v) < abs($1.value - v) }
        }
        if let c = best(w.x, xCands) {
            r.point.x = c.value
            r.snapped = true
            if c.guide { r.guideX = c.value }
        }
        if let c = best(w.y, yCands) {
            r.point.y = c.value
            r.snapped = true
            if c.guide { r.guideY = c.value }
        }
        return r
    }

    /// 吸附状态变化时给触控板一个轻微的震动反馈
    func feedbackIfNeeded(_ r: SnapResult) {
        feedback(key: r.snapped ? "\(r.point.x),\(r.point.y)" : nil)
    }

    func feedback(key: String?) {
        if key != nil && key != lastSnapKey && prefs.haptics {
            NSHapticFeedbackManager.defaultPerformer.perform(.alignment, performanceTime: .now)
        }
        lastSnapKey = key
    }

    // MARK: - 智能吸附

    var snapPaused: Bool { modifiers.contains(prefs.pauseKey.flag) }
    /// iPad 上没有按键可按：智能吸附一直开着，按住拇指键（相当于暂停吸附键）时停
    static var alwaysSmart = false
    /// 吸附范围的倍数：iPad 上用放大镜瞄准时看得更细，范围跟着缩小
    static var snapScale = 1.0

    /// 吸到的是方向（平行、垂直、水平、竖直），不是一个确定的点
    static func isDirection(_ m: SmartSnap.Result) -> Bool { m.recipe.isDirection }

    /// 不按键时的智能吸附：中点、垂足这些点照常吸；平行、垂直这些方向只在很接近时才吸，免得乱跳
    private func quietSmart(_ g: [UUID: Geometry], start: UUID?, mouse w: Vec2, radius r: Double) -> SmartSnap.Result? {
        let from = Self.directionTools.contains(tool) ? start : nil
        var found = [SmartSnap.relation(sketch, g, space: space, start: from, mouse: w, radius: r)]
        if let from { found.append(SmartSnap.axisOrPerpendicular(sketch, g, space: space, start: from, mouse: w, radius: r)) }
        else if pending.isEmpty { found.append(SmartSnap.center(sketch, g, space: space, mouse: w, radius: r, nearOnly: true)) }
        // 已经在某条线上、吸附网格上时不让方向抢走
        return found.compactMap { $0 }.filter { !Self.isDirection($0) || $0.point.distance(to: w) <= r * 0.45 }
            .min { (Self.isDirection($0) ? 1 : 0, $0.point.distance(to: w)) < (Self.isDirection($1) ? 1 : 0, $1.point.distance(to: w)) }
    }

    /// 点 p 处的智能吸附；没按键、这个工具用不上、或者正指着已有的点时为 nil
    func smartResult(at p: CGPoint) -> SmartSnap.Result? {
        guard let m = smartTarget(at: p) else { return nil }
        guard Self.isDirection(m) else { return m }
        let r = 14 * prefs.snapStrength * Self.snapScale
        return SmartSnap.meeting(m, curvesNear(p, tolerance: r), sketch, geometry, radius: r / viewport.scale)
    }

    private func smartTarget(at p: CGPoint) -> SmartSnap.Result? {
        guard prefs.smartSnap, Self.smartTools.contains(tool) || tool.isCustom, !snapPaused, hitTest(p, kinds: [.point]) == nil else { return nil }
        let g = geometry, w = viewport.toWorld(p), r = 14 * prefs.snapStrength * Self.snapScale / viewport.scale
        let start = pending.last { g[$0]?.asPoint != nil }
        if Self.alwaysSmart {
            // 几个候选挨得很近（比如三角形的几个心）：已经吸住的那个不轻易换，除非手指明显更靠近另一个
            let found = quietSmart(g, start: start, mouse: w, radius: r)
            if let old = smart, let found, old.recipe != found.recipe, old.point.distance(to: w) <= r,
               found.point.distance(to: w) > old.point.distance(to: w) * 0.6 { return old }
            return found
        }
        if modifiers.contains(prefs.relationKey.flag) {
            return SmartSnap.relation(sketch, g, space: space, start: Self.directionTools.contains(tool) ? start : nil, mouse: w, radius: r)
        }
        if modifiers.contains(prefs.directionKey.flag) {
            if let start, Self.directionTools.contains(tool) {
                return SmartSnap.axisOrPerpendicular(sketch, g, space: space, start: start, mouse: w, radius: r)
            }
            return pending.isEmpty ? SmartSnap.center(sketch, g, space: space, mouse: w, radius: r) : nil
        }
        return nil
    }

    func refreshSmart() {
        let new = isDragging ? nil : mouseScreen.flatMap { smartResult(at: $0) }
        guard new != smart else { return }
        smart = new
        status.smartHint = new.map { $0.hint + (makesCircle($0) ? "：单击作\(circleTitle($0))" : "") }
        if let new { feedback(key: "smart-\(new.recipe)\(new.curve?.uuidString ?? "")") } else { lastSnapKey = nil }
        canvasChanged.send()   // 提示在状态栏里，它自己会刷新
    }

    /// 圆工具上吸到外心、内心：单击直接作外接圆、内切圆
    func makesCircle(_ r: SmartSnap.Result) -> Bool {
        guard tool == .circle, pending.isEmpty, case .center(let k, let a, _, _) = r.recipe, space[a] == nil else { return false }   // 立体上的圆画出来是椭圆
        return k == .circumcenter || k == .incenter   // 重心、垂心只当圆心用
    }
    private func circleTitle(_ r: SmartSnap.Result) -> String {
        if case .center(.incenter, _, _, _) = r.recipe { return "内切圆" }
        return "外接圆"
    }

    /// 在圆工具里单击外心、内心：作圆。返回是否处理了
    func createTriangleCircle(at p: CGPoint) -> Bool {
        guard let r = smartResult(at: p), makesCircle(r), case .center(let kind, let a, let b, let c) = r.recipe else { return false }
        let def: Definition
        if prefs.smartRelations {
            let o = SmartSnap.apply(r.recipe, at: r.point, to: &document.sketch)
            def = kind == .incenter ? .incircle(a: a, b: b, c: c) : .circle(center: o, through: a)
        } else {
            let g = geometry
            guard let pa = g[a]?.asPoint, let pb = g[b]?.asPoint else { return false }
            let o = document.sketch.add(.freePoint(x: r.point.x, y: r.point.y))
            let radius = kind == .incenter ? LineGeom(p: pa, q: pb, kind: .line).distance(to: r.point) : pa.distance(to: r.point)
            def = .circleRadius(center: o, radius: String(format: "%.10f", radius))
        }
        create(def, action: circleTitle(r))
        return true
    }
}
