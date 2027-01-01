import AppKit
import SwiftUI
import Combine
import UniformTypeIdentifiers
import GeoKernel

extension EditorModel {
    // MARK: - 构造会话

    func finishSession(_ action: String, created: UUID?) {
        if let start = sessionStart { registerUndo(from: start, action: action) }
        sessionStart = nil
        pending = []
        finishedConstruction = true
        if let created { selection = [created] }
    }

    /// 右键单击：退回作图的上一步，那一步新建的点也一起去掉。没有正在作的图时返回 false
    @discardableResult
    func stepBack() -> Bool {
        if tool == .iterate, stepBackIteration() { return true }
        guard !pending.isEmpty || (tool.isTransform && !transformSources.isEmpty) else { return false }
        var done = false
        // 中途用过 ⌘Z 的话，有的步骤已经不起作用了，跳过
        while !done, let s = steps.popLast() {
            let made = Set(s.after.map(\.id)).subtracting(s.before.map(\.id)).filter { sketch.contains($0) }
            let wanted = s.pending.filter { sketch.contains($0) }, sources = s.sources.filter { sketch.contains($0) }
            done = !made.isEmpty || wanted != pending || sources != transformSources
            if !made.isEmpty {
                if document.sketch.objects == s.after, let u = undoManager, u.canUndo {
                    u.undo()
                } else {
                    perform("退回上一步") { $0.remove(made) }
                }
            }
            pending = wanted.filter { sketch.contains($0) }
            transformSources = sources.filter { sketch.contains($0) }
        }
        if !done {
            if pending.isEmpty { transformSources = [] } else { pending.removeLast() }
        }
        if pending.isEmpty && transformSources.isEmpty { steps = [] }
        status.message = "已退回上一步"
        return true
    }

    func cancelSession() {
        if imageEdit != nil { finishPictureTool() }
        steps = []
        if let start = sessionStart { registerUndo(from: start, action: "新建点") }
        sessionStart = nil
        pending = []
        transformSources = []
        iterationDraft = nil
        if case .iteration = activeSheet { activeSheet = nil }
        marquee = nil
        activeInk = nil
    }

    /// 在曲线 c 上离 w 最近的点
    func nearest(on c: UUID, to w: Vec2) -> (point: Vec2, definition: Definition)? {
        switch geometry[c] {
        case .line(let l)?:
            let t = lineParameter(c, line: l, at: w)
            return (l.point(at: t), .pointOnLine(line: c, t: t))
        case .circle(let center, let r)?:
            let d = w - center, a = atan2(d.y, d.x)
            return (center + Vec2(cos(a), sin(a)) * r, .pointOnCircle(circle: c, angle: a))
        case let geo?:
            return closestOnCurve(geo, to: w, viewport).map { ($0.point, .pointOnCurve(curve: c, t: $0.t)) }
        default: return nil
        }
    }

    /// 现在点下去，点会落在哪、怎么建。预览和真正建点都用它，看到的就是点下去的结果
    struct Landing {
        enum Kind { case existing(UUID), smart(SmartSnap.Result), attached(Definition), free }
        var kind: Kind
        var point: Vec2
        /// 贴在线、圆、交点或立体的棱上
        var isAttached: Bool { if case .attached = kind { return true }; return false }
    }

    /// 先后：已有的点 → 智能吸附 → 交点 → 线、圆、曲线 → 立体的棱和侧面 → 网格、对齐
    func landing(at p: CGPoint) -> Landing {
        if let id = hitTest(p, kinds: [.point]), let q = geometry[id]?.asPoint { return Landing(kind: .existing(id), point: q) }
        if let m = smartResult(at: p) { return Landing(kind: .smart(m), point: m.point) }
        let w = viewport.toWorld(p)
        // 按住“暂停吸附”键：指哪落哪
        if snapPaused { return Landing(kind: .free, point: w) }
        let k = prefs.snapStrength * Self.snapScale   // 范围和拖动点时一样（attachTarget）
        let curves = curvesNear(p, tolerance: 10 * k)
        if curves.count >= 2, let (a, b, br) = nearestIntersection(curves, to: p, tolerance: 12 * k),
           let ga = geometry[a], let gb = geometry[b], let q = GeoMath.intersections(ga, gb)[br] {
            return Landing(kind: .attached(.intersection(a: a, b: b, branch: br)), point: q)
        }
        if let c = curves.first, let n = nearest(on: c, to: w) { return Landing(kind: .attached(n.definition), point: n.point) }
        // 立体图形的棱上取点；圆柱 / 圆锥 / 圆台的底面圆周、轮廓母线上取点
        let onSolid = solidEdgeNear(p).map { Definition.solidEdgePoint(solid: $0.0, i: $0.1, j: $0.2, t: $0.3) }
            ?? solidSurfaceNear(p).map { Definition.solidSurfacePoint(solid: $0.0, angle: $0.1, t: $0.2) }
        if let onSolid {
            var s = sketch
            let id = s.add(onSolid)
            return Landing(kind: .attached(onSolid), point: Solver.evaluate(s)[id]?.asPoint ?? w)
        }
        return Landing(kind: .free, point: snap(w).point)
    }

    /// 取得一个点：命中已有点，或在交点 / 线上 / 空白处新建
    private func resolvePoint(at p: CGPoint) -> UUID {
        let l = landing(at: p)
        switch l.kind {
        case .existing(let id): return id
        case .attached(let def): return document.sketch.add(def)
        case .free: return document.sketch.add(.freePoint(x: l.point.x, y: l.point.y))
        case .smart(let m):
            // iPad 上吸附一直开着：方向只对齐位置，不然点会在不知情时被限制在一条线上
            if prefs.smartRelations, !(Self.alwaysSmart && Self.isDirection(m)) {
                return SmartSnap.apply(m.recipe, at: m.point, curve: m.curve, to: &document.sketch)
            }
            if let c = m.curve, let n = nearest(on: c, to: m.point) { return document.sketch.add(n.definition) }   // 和直接点在曲线上一样
            return document.sketch.add(.freePoint(x: m.point.x, y: m.point.y))
        }
    }

    /// 选了第一个点以后，下一下一定是取点的工具：预览跟着落点走
    private static let aimingTools: Set<Tool> = [.segment, .line, .ray, .vector, .circle, .circle3, .arc, .ellipse, .hyperbola, .polygon,
                                                 .midpoint, .perpBisector]
    func aim(at p: CGPoint) -> Landing? {
        Self.aimingTools.contains(tool) && !pending.isEmpty ? landing(at: p) : nil
    }

    /// 鼠标所指的立体图形的棱的两个端点
    private func solidEdgeEnds(at p: CGPoint) -> (UUID, UUID)? {
        guard let (sid, i, j, _) = solidEdgeNear(p) else { return nil }
        func vertex(_ k: Int) -> UUID? {
            sketch.objects.first { if case .solidVertex(let s, let n) = $0.definition { return s == sid && n == k }; return false }?.id
        }
        guard let a = vertex(i), let b = vertex(j) else { return nil }
        return (a, b)
    }

    /// 鼠标所指的线段（含立体图形的棱）的两个端点
    private func segmentEnds(at p: CGPoint) -> (UUID, UUID)? {
        if let seg = hitTest(p, kinds: [.line]) {
            if case .lineThrough(let a, let b, let k)? = sketch[seg]?.definition, k.isFinite { return (a, b) }
            return nil
        }
        return solidEdgeEnds(at: p)
    }

    /// 鼠标所指的线；指着立体图形的棱时，用一条隐藏的辅助线代表它
    private func lineOrSolidEdge(at p: CGPoint) -> UUID? {
        if let l = hitTest(p, kinds: [.line]) { return l }
        guard let (a, b) = solidEdgeEnds(at: p) else { return nil }
        let old = sketch.objects.first {
            if case .lineThrough(let x, let y, _) = $0.definition { return Set([x, y]) == Set([a, b]) }
            return false
        }
        if let old { return old.id }
        let used = Set(sketch.objects.map(\.name))
        var i = 1
        while used.contains("\(SmartSnap.helperPrefix)\(i)") { i += 1 }
        return document.sketch.add(.lineThrough(a: a, b: b, kind: .line), name: "\(SmartSnap.helperPrefix)\(i)", label: LabelSpec(visible: false), hidden: true)
    }

    /// 鼠标附近的立体图形棱：(立体, 端点下标 i, j, 比例 t)
    /// 拖动旋转体表面上的点：圆周上的点沿圆周走，母线上的点沿母线走
    static func dragSurfacePoint(_ spec: SolidSpec, solid: UUID, angle a: Double, t: Double, to mouse: Vec2) -> Definition {
        let project = SolidBuilder.projector(spec)
        if t <= 0 || t >= 1 {
            var bestA = a, bestD = Double.infinity
            for i in 0..<360 {
                let x = 2 * Double.pi * Double(i) / 360
                let d = project(SolidBuilder.surfacePoint(spec, angle: x, t: t)).distance(to: mouse)
                if d < bestD { bestD = d; bestA = x }
            }
            var step = 2 * Double.pi / 360
            for _ in 0..<16 {
                for x in [bestA - step, bestA + step] {
                    let d = project(SolidBuilder.surfacePoint(spec, angle: x, t: t)).distance(to: mouse)
                    if d < bestD { bestD = d; bestA = x }
                }
                step /= 2
            }
            return .solidSurfacePoint(solid: solid, angle: bestA, t: t)
        }
        let e = LineGeom(p: project(SolidBuilder.surfacePoint(spec, angle: a, t: 0)),
                         q: project(SolidBuilder.surfacePoint(spec, angle: a, t: 1)), kind: .segment)
        return .solidSurfacePoint(solid: solid, angle: a, t: min(0.999, max(0.001, e.clamp(e.parameter(of: mouse)))))
    }

    private func solidEdgeNear(_ p: CGPoint, tolerance: Double = 7) -> (UUID, Int, Int, Double)? {
        let vp = viewport
        var best: (UUID, Int, Int, Double, Double)?
        for obj in sketch.objects where obj.kind == .solid && (!obj.hidden || showHidden) {
            guard case .solid(let sg)? = geometry[obj.id] else { continue }
            for seg in sg.segments {
                guard let i = seg.ia, let j = seg.ib else { continue }
                let e = LineGeom(p: vp.toScreen(seg.a).vec, q: vp.toScreen(seg.b).vec, kind: .segment)
                let d = e.distance(to: p.vec)
                if d <= tolerance && (best == nil || d < best!.4) {
                    best = (obj.id, i, j, e.clamp(e.parameter(of: p.vec)), d)
                }
            }
        }
        return best.map { ($0.0, $0.1, $0.2, $0.3) }
    }

    /// 鼠标附近的旋转体底面圆周或轮廓母线：(立体, 方位角, 沿母线的比例 t)
    private func solidSurfaceNear(_ p: CGPoint, tolerance: Double = 7) -> (UUID, Double, Double)? {
        let vp = viewport
        var best: (UUID, Double, Double, Double)?
        func consider(_ id: UUID, _ a: Double, _ t: Double, _ d: Double) {
            if d <= tolerance && (best == nil || d < best!.3) { best = (id, a, t, d) }
        }
        for obj in sketch.objects where obj.kind == .solid && (!obj.hidden || showHidden) {
            guard case .solid(let spec) = obj.definition, SolidBuilder.isRevolution(spec) else { continue }
            let project = SolidBuilder.projector(spec)
            func screen(_ a: Double, _ t: Double) -> Vec2 {
                vp.toScreen(project(SolidBuilder.surfacePoint(spec, angle: a, t: t))).vec
            }
            // 底面圆周：先粗采样再细化
            let (_, r2) = SolidBuilder.radii(spec)
            for t in (r2 > 0 ? [0.0, 1.0] : [0.0]) {
                var bestA = 0.0, bestD = Double.infinity
                for i in 0..<180 {
                    let a = 2 * Double.pi * Double(i) / 180
                    let d = screen(a, t).distance(to: p.vec)
                    if d < bestD { bestD = d; bestA = a }
                }
                var step = 2 * Double.pi / 180
                for _ in 0..<20 {
                    for a in [bestA - step, bestA + step] {
                        let d = screen(a, t).distance(to: p.vec)
                        if d < bestD { bestD = d; bestA = a }
                    }
                    step /= 2
                }
                let norm = bestA.truncatingRemainder(dividingBy: 2 * .pi)
                consider(obj.id, norm < 0 ? norm + 2 * .pi : norm, t, bestD)
            }
            // 轮廓母线（靠近两端时归到底面圆周上，避免出现 t≈0 的“母线上的点”）
            for a in SolidBuilder.silhouetteAngles(spec) {
                let e = LineGeom(p: screen(a, 0), q: screen(a, 1), kind: .segment)
                let t = e.clamp(e.parameter(of: p.vec))
                if t > 0.03 && t < 0.97 { consider(obj.id, a, t, e.distance(to: p.vec) - 0.01) }
            }
        }
        return best.map { ($0.0, $0.1, $0.2) }
    }

    /// 作切线：点在曲线上作一条；在曲线外作出所有切线并标出切点
    private func createTangents(curve: UUID, point: UUID) {
        guard let geo = geometry[curve], let P = geometry[point]?.asPoint else { return }
        let known = GeoMath.knownParameter(of: sketch[point]?.definition, on: curve)
        let sols = GeoMath.tangents(of: geo, through: P, knownParameter: known)
        guard !sols.isEmpty else {
            pending = []
            status.message = "过 \(sketch[point]?.name ?? "这个点") 作不出 \(sketch[curve]?.name ?? "曲线") 的切线（点可能在曲线内部）"
            return
        }
        let onCurve = known != nil || sols.count == 1 && sols[0].point.distance(to: P) < 1e-7 * max(1, P.length)
        var made: [UUID] = []
        for i in sols.indices.prefix(6) {
            let t = document.sketch.add(.tangent(curve: curve, point: point, branch: i))
            made.append(t)
            if !onCurve { document.sketch.add(.tangentPoint(tangent: t)) }
        }
        finishSession("切线", created: made.first)
        selection = Set(made)
        if sols.count > 1 { status.message = "作出了 \(sols.count) 条切线" }
    }

    // MARK: - 工具点击与分步构造

    func create(_ def: Definition, action: String) {
        let id = document.sketch.add(def)
        finishSession(action, created: id)
    }

    func pointPairDefinition(_ t: Tool, _ a: UUID, _ b: UUID) -> Definition {
        switch t {
        case .segment: .lineThrough(a: a, b: b, kind: .segment)
        case .line: .lineThrough(a: a, b: b, kind: .line)
        case .ray: .lineThrough(a: a, b: b, kind: .ray)
        case .vector: .lineThrough(a: a, b: b, kind: .vector)
        case .circle: .circle(center: a, through: b)
        case .midpoint: .midpoint(a: a, b: b)
        default: .perpendicularBisector(a: a, b: b)
        }
    }

    func harmonicConstruction(_ a: UUID, _ b: UUID, _ c: UUID, lines: Bool) -> (Definition, String) {
        lines ? (.harmonicLine(a: a, b: b, c: c), "调和线") : (.harmonicPoint(a: a, b: b, c: c), "调和点")
    }

    func harmonicWarning(_ id: UUID, lines: Bool) -> String? {
        guard case .undefined? = geometry[id] else { return nil }
        return lines ? "这三条线作不出调和线（要有两条相交，或三条都平行）"
                     : "C 在 AB 的中点（或 A、B 重合），调和点在无穷远，暂时不画；拖动 C 就会出现"
    }

    func requestAngle(vertex: UUID, side: UUID) {
        sheetPickPoints = []
        activeSheet = .valuePrompt(.angle(side: side, vertex: vertex))
    }

    func intersectionCandidates(_ a: UUID, _ b: UUID) -> [Vec2?] {
        GeoMath.intersections(geometry[a] ?? .undefined, geometry[b] ?? .undefined)
    }

    /// 立体的垂足按空间位置算，画在投影上。
    func pointLineDefinition(_ t: Tool, line: UUID, point: UUID, in s: inout Sketch) -> Definition? {
        guard t == .perpendicular else { return .parallel(line: line, point: point) }
        if case .lineThrough(let a, let b, _)? = s[line]?.definition,
           let p = space[point], let x = space[a], let y = space[b], p.solid == x.solid, p.solid == y.solid {
            guard let u = GeoMath.footParameter(p.p, x.p, y.p),
                  let pa = geometry[a]?.asPoint, let pb = geometry[b]?.asPoint, let q = geometry[point]?.asPoint,
                  Vec2.lerp(pa, pb, u).distance(to: q) > 1e-9 else { return nil }
            let def = Definition.footPoint(p: point, a: a, b: b)
            let foot = s.objects.first { $0.definition == def }?.id ?? s.add(def)
            return .lineThrough(a: point, b: foot, kind: .segment)
        }
        return .perpendicular(line: line, point: point)
    }

    func toolClick(at p: CGPoint, using input: UUID? = nil, feature: FunctionPointKind? = nil) {
        pending = pending.filter { sketch.contains($0) }
        // 每次点击单独记一步撤销：多点了一个点，⌘Z 只会撤掉这个点，不会连带上一个图形
        sessionStart = document.sketch
        let before = document.sketch.objects, pendingBefore = pending, sourcesBefore = transformSources
        defer {
            if let start = sessionStart { registerUndo(from: start, action: "新建点") }
            sessionStart = nil
            if pending.isEmpty && transformSources.isEmpty {
                steps = []
            } else if pending != pendingBefore || transformSources != sourcesBefore {
                steps.append(Step(pending: pendingBefore, sources: sourcesBefore, before: before, after: document.sketch.objects))
            }
        }
        if input == nil, createTriangleCircle(at: p) { return }
        switch tool {
        case .select, .ink, .freeTransform:
            break

        case .trim:
            trim(at: p)
            finishedConstruction = false

        case .fill:
            fillClick(at: p)

        case .point:
            let id = resolvePoint(at: p)
            finishSession("新建点", created: id)

        case .segment, .line, .ray, .vector, .circle, .midpoint, .perpBisector:
            if input == nil, pending.isEmpty, tool == .midpoint || tool == .perpBisector,
               hitTest(p, kinds: [.point]) == nil,
               let (a, b) = segmentEnds(at: p) {
                create(pointPairDefinition(tool, a, b), action: tool.title)
                return
            }
            let isNew = input == nil && !sketch.contains(hitTest(p, kinds: [.point]) ?? UUID())
            let id = input ?? resolvePoint(at: p)
            if pending.last == id { return }
            pending.append(id)
            if pending.count == 2 {
                let (a, b) = (pending[0], pending[1])
                // 向量的终点是新建的点时不画圆点（箭头已经标出终点），仍然可以拖动箭头尖
                if tool == .vector, isNew { document.sketch[b]?.style.showDot = false }
                create(pointPairDefinition(tool, a, b), action: tool.title)
            }

        case .harmonic:
            // 三个点 → 调和点；三条直线 → 调和线（由第一下点到的是点还是线决定）
            let lines = pending.first.map { sketch[$0]?.kind == .line } ?? (hitTest(p, kinds: [.point]) == nil && hitTest(p, kinds: [.line]) != nil)
            let id: UUID
            if lines {
                guard let l = hitTest(p, kinds: [.line]) else { status.message = "再选一条直线（三条线要交于一点）"; return }
                id = l
            } else {
                id = resolvePoint(at: p)
            }
            if pending.contains(id) { return }
            pending.append(id)
            if pending.count == 3 {
                let (a, b, c) = (pending[0], pending[1], pending[2])
                let (def, action) = harmonicConstruction(a, b, c, lines: lines)
                create(def, action: action)
                if let id = selection.first, let warning = harmonicWarning(id, lines: lines) { status.message = warning }
            }

        case .arc, .ellipse, .hyperbola:
            let id = resolvePoint(at: p)
            if pending.contains(id) { return }
            pending.append(id)
            if pending.count == 3 {
                let (a, b, c) = (pending[0], pending[1], pending[2])
                switch tool {
                case .arc: create(.arc(center: a, start: b, end: c, sector: false), action: "圆弧")
                case .ellipse: create(.ellipse(f1: a, f2: b, through: c), action: "椭圆")
                default: create(.hyperbola(f1: a, f2: b, through: c), action: "双曲线")
                }
                if case .undefined? = geometry[selection.first ?? UUID()] {
                    status.message = tool == .ellipse ? "这三点不能确定椭圆（到两焦点距离之和需大于焦距）"
                        : "这三点不能确定双曲线（到两焦点距离之差需小于焦距）"
                }
            }

        case .parabola:
            let hasLine = pending.contains { sketch[$0]?.kind == .line }
            let hasPoint = pending.contains { sketch[$0]?.kind == .point }
            if !hasLine, hitTest(p, kinds: [.point]) == nil, let l = hitTest(p, kinds: [.line]) {
                pending.append(l)
            } else if !hasPoint {
                pending.append(resolvePoint(at: p))
            }
            if let l = pending.first(where: { sketch[$0]?.kind == .line }),
               let f = pending.first(where: { sketch[$0]?.kind == .point }) {
                create(.parabola(focus: f, directrix: l), action: "抛物线")
            }

        case .translate, .rotate, .reflect, .centralSymmetry, .dilate, .invert, .matrix:
            if transformSources.isEmpty {
                guard let id = hitTest(p, kinds: tool.hoverKinds), let o = sketch[id], Sketch.isTransformable(o) else {
                    status.message = "请单击要\(tool.title)的对象（点、线、圆、多边形、曲线…）"
                    return
                }
                transformSources = [id]
                if let poly = sketch[id], poly.kind == .polygon { selection = [poly.id] }
                if tool == .matrix { askMatrix() }
                return
            }
            switch tool {
            case .matrix: askMatrix()
            case .invert:
                guard let c = hitTest(p, kinds: [.circle]) else {
                    status.message = "请选择一个圆作为反演圆"
                    return
                }
                applyTransform(.invert(circle: c))
            case .reflect:
                guard let l = hitTest(p, kinds: [.line]) else {
                    status.message = "请选择一条直线、线段或坐标轴作为对称轴"
                    return
                }
                applyTransform(.reflectLine(line: l))
            case .centralSymmetry:
                applyTransform(.reflectPoint(center: resolvePoint(at: p)))
            case .translate:
                let id = resolvePoint(at: p)
                if pending.last == id { return }
                pending.append(id)
                if pending.count == 2 { applyTransform(.translate(from: pending[0], to: pending[1])) }
            default:
                let c = resolvePoint(at: p)
                steps = []
                activeSheet = .transformParam(rotate: tool == .rotate, sources: Array(transformSources), center: c)
            }

        case .divide:
            if pending.isEmpty, hitTest(p, kinds: [.point]) == nil, let id = hitTest(p, kinds: [.line, .arc, .circle]),
               let o = sketch[id], let t = divideTarget(of: o) {
                activeSheet = .divide(t)
                return
            }
            if pending.isEmpty, hitTest(p, kinds: [.point]) == nil, let (a, b) = solidEdgeEnds(at: p) {
                activeSheet = .divide(.points(a, b))
                return
            }
            let id = resolvePoint(at: p)
            if pending.contains(id) { return }
            pending.append(id)
            if pending.count == 2 {
                let (a, b) = (pending[0], pending[1])
                pending = []
                activeSheet = .divide(.points(a, b))
            }

        case .slider:
            sessionStart = nil
            activeSheet = .slider(at: viewport.toWorld(p))

        case .triangleCenters:
            if pending.isEmpty, hitTest(p, kinds: [.point]) == nil, let poly = hitTest(p, kinds: [.polygon]),
               case .polygon(let pts)? = sketch[poly]?.definition, pts.count == 3 {
                activeSheet = .triangleCenters(a: pts[0], b: pts[1], c: pts[2])
                return
            }
            let id = resolvePoint(at: p)
            if pending.contains(id) { return }
            pending.append(id)
            if pending.count == 3 {
                let (a, b, c) = (pending[0], pending[1], pending[2])
                pending = []
                activeSheet = .triangleCenters(a: a, b: b, c: c)
            }

        case .angleWithSize:
            // [改动] 先点顶点，再点角一边上的点（和 0.3.4 改版一致）
            let id = resolvePoint(at: p)
            if pending.contains(id) { return }
            pending.append(id)
            if pending.count == 2 {
                let (v, a) = (pending[0], pending[1])
                pending = []
                requestAngle(vertex: v, side: a)
            }

        case .compass:
            if pending.isEmpty, hitTest(p, kinds: [.point]) == nil, let (a, b) = segmentEnds(at: p) {
                pending = [a, b]
                status.message = "半径取 \(sketch[a]?.name ?? "")\(sketch[b]?.name ?? "")，再选择圆心"
                return
            }
            let id = resolvePoint(at: p)
            if pending.count < 2, pending.contains(id) { return }
            pending.append(id)
            if pending.count == 3 {
                create(.compassCircle(center: pending[2], a: pending[0], b: pending[1]), action: "圆规")
            }

        case .functionPoints:
            guard let fid = input ?? hitTest(p, kinds: [.function]), case .function(let f)? = geometry[fid], f.isGraph else {
                status.message = "请单击一个函数图像 y = f(x)"
                return
            }
            let lo = viewport.worldMin.x, hi = viewport.worldMax.x
            var made: [UUID] = []
            var counts: [String] = []
            for kind in FunctionPointKind.allCases where feature == nil || feature == kind {
                let pts = FunctionFeatures.points(f, kind)
                var n = 0
                for (i, q) in pts.enumerated() where q.x >= lo && q.x <= hi && n < 12 {
                    // 已经标过的不重复
                    let exists = sketch.objects.contains {
                        if case .functionPoint(let c, let k, let j) = $0.definition { return c == fid && k == kind && j == i }
                        return false
                    }
                    if exists { continue }
                    made.append(document.sketch.add(.functionPoint(curve: fid, kind: kind, index: i)))
                    n += 1
                }
                counts.append("\(n) 个\(kind.title)")
            }
            finishSession("零点与极值点", created: made.first)
            selection = Set(made)
            status.message = made.isEmpty ? "当前画面里没有新的零点或极值点" : "标出了 " + counts.joined(separator: "、")

        case .region:
            let kinds: Set<ObjectKind> = [.function, .line]
            func usable(_ id: UUID) -> Bool { geometry[id].flatMap(FunctionFeatures.evaluator) != nil }
            if pending.isEmpty {
                guard let u = hitTest(p, kinds: kinds), usable(u) else {
                    status.message = "请单击函数图像 y = f(x) 或一条不竖直的直线"
                    return
                }
                pending = [u]
                return
            }
            let upper = pending[0]
            var lower: UUID?
            if let l = hitTest(p, kinds: kinds), l != upper, usable(l) {
                if case .axisLine(_, 0)? = sketch[l]?.definition { lower = nil } else { lower = l }
            }
            pending = []
            activeSheet = .region(upper: upper, lower: lower)

        case .vectorAt:
            if pending.isEmpty {
                guard let v = hitTest(p, kinds: [.line]), case .lineThrough(_, _, .vector)? = sketch[v]?.definition else {
                    status.message = "请先选择一个向量"
                    return
                }
                pending = [v]
                return
            }
            guard case .lineThrough(let a, let b, .vector)? = sketch[pending[0]]?.definition else { pending = []; return }
            let start = resolvePoint(at: p)
            // 终点 = 起点按向量平移的像，这样拖动原向量时新向量跟着变（平行四边形法则等）
            let endDef = Definition.transformed(source: start, transform: .translate(from: a, to: b), kind: .point)
            var endStyle = Style.default(for: endDef)
            endStyle.showDot = false
            let end = document.sketch.add(endDef, style: endStyle)
            let id = document.sketch.add(.lineThrough(a: start, b: end, kind: .vector),
                                         style: sketch[pending[0]]?.style)
            finishSession("平移向量", created: id)

        case .fixedSegment, .circleRadius:
            let id = resolvePoint(at: p)
            pending = []
            activeSheet = .valuePrompt(tool == .fixedSegment ? .length(start: id) : .radius(center: id))

        case .regularPolygon:
            let id = resolvePoint(at: p)
            if pending.contains(id) { return }
            pending.append(id)
            if pending.count == 2 {
                let (a, b) = (pending[0], pending[1])
                pending = []
                activeSheet = .valuePrompt(.sides(a: a, b: b))
            }

        case .locus:
            if pending.isEmpty {
                guard let t = hitTest(p, kinds: [.point]) else {
                    status.message = "请选择要描出轨迹的点"
                    return
                }
                pending = [t]
                return
            }
            guard let d = hitTest(p, kinds: [.point, .slider]), d != pending[0], let drv = sketch[d] else { return }
            switch drv.definition {
            case .pointOnLine, .pointOnCircle, .pointOnCurve, .solidEdgePoint, .solidSurfacePoint:
                guard sketch.descendants(of: [d]).contains(pending[0]) else {
                    status.message = "\(drv.name) 运动时 \(sketch[pending[0]]?.name ?? "") 不会跟着动，换一个驱动点"
                    return
                }
            case .slider:
                break
            default:
                status.message = "驱动点需要是线上、圆上、曲线上或棱上的点（可以在上面拖动的点），也可以选滑块"
                return
            }
            create(.locus(tracer: pending[0], driver: d, samples: 300), action: "轨迹")

        case .iterate:
            sessionStart = nil
            handleIterationClick(at: p)

        case .section:
            var id = hitTest(p, kinds: [.point])
            if id == nil, let (sid, i, j, t) = solidEdgeNear(p) {
                id = document.sketch.add(.solidEdgePoint(solid: sid, i: i, j: j, t: t))
            }
            if id == nil, let (sid, a, t) = solidSurfaceNear(p) {
                id = document.sketch.add(.solidSurfacePoint(solid: sid, angle: a, t: t))
            }
            guard let id else {
                status.message = "请选择立体图形上的点：顶点、棱上的点、底面圆周或母线上的点，或它们的中点"
                return
            }
            guard space[id] != nil else {
                status.message = "\(sketch[id]?.name ?? "这个点") 不是立体图形上的点（顶点、棱上的点、圆周或母线上的点，或它们的中点）"
                return
            }
            if pending.contains(id) { return }
            pending.append(id)
            if pending.count == 3 {
                let ids = pending
                let solids = Set(ids.compactMap { space[$0]?.solid })
                guard solids.count == 1 else {
                    status.message = "三个点需要在同一个立体图形上"
                    pending = []
                    return
                }
                create(.section(a: ids[0], b: ids[1], c: ids[2]), action: "截面")
                if case .undefined? = geometry[selection.first ?? UUID()] {
                    status.message = "这三点确定的平面截不到这个立体（三点不能共线；球暂不支持截面）"
                }
            }

        case .circle3, .angleBisector, .angleMark:
            let id = input ?? resolvePoint(at: p)
            if pending.contains(id) { return }
            pending.append(id)
            if pending.count == 3 {
                let (a, b, c) = (pending[0], pending[1], pending[2])
                let def: Definition
                switch tool {
                case .circle3: def = .circle3(a: a, b: b, c: c)
                case .angleBisector: def = .angleBisector(a: a, vertex: b, c: c)
                default: def = .angleMark(a: a, vertex: b, c: c, radius: 20)
                }
                if tool == .angleMark {
                    let id = document.sketch.add(def, label: LabelSpec(visible: false, offset: .zero, fontSize: LabelSpec.angleSize))
                    finishSession(tool.title, created: id)
                } else {
                    create(def, action: tool.title)
                }
            }

        case .polygon:
            let id = input ?? resolvePoint(at: p)
            if pending.count >= 3 && id == pending[0] {
                // 同时生成各条边（独立线段，可用于后续作图：垂线、交点等）
                let pts = pending
                let (polyStyle, edgeStyle) = prefs.polygonStyles
                for i in pts.indices {
                    let a = pts[i], b = pts[(i + 1) % pts.count]
                    let exists = sketch.objects.contains {
                        if case .lineThrough(let x, let y, .segment) = $0.definition { return Set([x, y]) == Set([a, b]) }
                        return false
                    }
                    if !exists {
                        // 三角形：边按惯例用对角顶点的小写字母命名（BC = a，CA = b，AB = c）
                        var name: String?
                        if pts.count == 3, let opp = sketch[pts[(i + 2) % 3]]?.name, opp.count == 1,
                           opp.uppercased() == opp {
                            let n = opp.lowercased()
                            if !sketch.objects.contains(where: { $0.name == n }) { name = n }
                        }
                        document.sketch.add(.lineThrough(a: a, b: b, kind: .segment), name: name, style: edgeStyle)
                    }
                }
                let id = document.sketch.add(.polygon(points: pts), style: polyStyle)
                finishSession("多边形", created: id)
                return
            }
            if pending.contains(id) { return }
            pending.append(id)

        case .tangent:
            let curveKinds: Set<ObjectKind> = [.circle, .conic, .arc, .function]
            if pending.isEmpty {
                if let pid = hitTest(p, kinds: [.point]) { pending = [pid]; return }
                if let c = hitTest(p, kinds: curveKinds) { pending = [c]; return }
                pending = [resolvePoint(at: p)]
                return
            }
            let first = pending[0]
            let curve: UUID, point: UUID
            if sketch[first]?.kind == .point {
                guard let c = input ?? hitTest(p, kinds: curveKinds) else {
                    status.message = "请选择曲线：圆、圆弧、圆锥曲线、函数图像或参数曲线"
                    return
                }
                (curve, point) = (c, first)
            } else {
                (curve, point) = (first, hitTest(p, kinds: [.point]) ?? resolvePoint(at: p))
            }
            createTangents(curve: curve, point: point)
            return

        case .intersection:
            if pending.isEmpty {
                let curves = curvesNear(p)
                if curves.count >= 2, let (a, b, br) = nearestIntersection(curves, to: p, tolerance: 12) {
                    create(.intersection(a: a, b: b, branch: br), action: "交点")
                    return
                }
            }
            guard let c = input ?? hitTest(p, kinds: [.line, .circle, .conic, .arc, .function]), !pending.contains(c) else { return }
            pending.append(c)
            if pending.count == 2 {
                let (a, b) = (pending[0], pending[1])
                let cands = intersectionCandidates(a, b)
                let vp = viewport
                let near = cands.enumerated().compactMap { i, pt in pt.map { (i, vp.toScreen($0).distance(to: p)) } }
                    .filter { $0.1 <= 15 }.min { $0.1 < $1.1 }
                var branches = (input == nil ? near : nil).map { [$0.0] } ?? cands.indices.filter { cands[$0] != nil }
                if branches.isEmpty {
                    branches = [0]
                    status.message = "这两个对象目前没有交点，交点会在相交时出现"
                }
                var last: UUID?
                for br in branches { last = document.sketch.add(.intersection(a: a, b: b, branch: br)) }
                finishSession("交点", created: last)
            }

        case .perpendicular, .parallel:
            let hasLine = pending.contains { sketch[$0]?.kind == .line }
            let hasPoint = pending.contains { sketch[$0]?.kind == .point }
            if !hasLine, hitTest(p, kinds: [.point]) == nil, let l = lineOrSolidEdge(at: p) {
                pending.append(l)
            } else if !hasPoint {
                pending.append(input ?? resolvePoint(at: p))
            }
            if let l = pending.first(where: { sketch[$0]?.kind == .line }),
               let pt = pending.first(where: { sketch[$0]?.kind == .point }) {
                var s = sketch
                guard let def = pointLineDefinition(tool, line: l, point: pt, in: &s) else {
                    if let start = sessionStart { document.sketch = start }
                    sessionStart = nil
                    pending = []
                    status.message = "这个点在这条棱上，空间里过它的垂线不止一条"
                    return
                }
                if s.objects.count != sketch.objects.count { document.sketch = s }
                create(def, action: tool.title)
            }

        case .text:
            sessionStart = nil
            editRequest = LabelEditRequest(target: .newText(viewport.toWorld(p)))

        case .function:
            sessionStart = nil   // 是面板的开关，不会成为当前工具

        case .custom, .plugin:
            customToolClick(at: p, point: resolvePoint)

        case .grid, .frame:
            placeGrid(at: p)

        case .solid:
            sessionStart = nil
            activeSheet = .solid(at: snap(viewport.toWorld(p)).point)
        }
    }
}
