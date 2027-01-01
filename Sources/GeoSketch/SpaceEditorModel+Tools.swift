import Foundation
import GeoKernel

extension SpaceEditorModel {
    func cancelSession() {
        let wasDragging = drag != nil || pressing
        let restoreMove: [SpaceObject]? = {
            if case .move(_, let base, _, _) = drag, moved, base.scenes[base.current].id == scene.id {
                return base.scenes[base.current].objects
            }
            return nil
        }()
        pressing = false
        drag = nil
        moved = false
        rotated = false
        if let objects = restoreMove { updateScene { $0.objects = objects } }
        activeSheet = nil
        editRequest = nil
        hover = nil
        show(nil)
        clearDraft()
        if wasDragging && restoreMove == nil { refreshPanels() }
    }

    private func clearDraft() {
        draft = []
        draftSteps = []
        sectionSolid = nil
        pending = []
    }

    @discardableResult
    func stepBack() -> Bool {
        guard !pending.isEmpty, let count = draftSteps.popLast() else { return false }
        draft.removeLast(draft.count - count)
        pending.removeLast()
        if pending.isEmpty { sectionSolid = nil }
        hover = nil
        status.message = "已退回上一步"
        return true
    }

    @discardableResult
    func create(_ definition: SpaceDefinition, action: String, label: LabelSpec? = nil) -> UUID {
        let result = SpaceObject(name: scene.nextName(for: definition), definition: definition, label: label)
        finish(result.id, adding: [result], action: action)
        return result.id
    }

    func finish(_ id: UUID, adding objects: [SpaceObject], action: String) {
        let added = draft + objects
        clearDraft()
        if !added.isEmpty { perform(action) { $0.objects += added } }
        selection = [id]
    }

    static let lineTools: Set<SpaceTool> = [.segment, .line, .ray, .vector, .polygon]

    /// 现在要的是一个点，而且可以按住抬高
    var canRaise: Bool {
        switch tool {
        case .point, .segment, .line, .ray, .vector, .polygon, .plane: return true
        case .perpSegment, .perpendicular, .foot, .parallel, .parallelPlane, .frame: return pending.isEmpty
        default: return false
        }
    }

    /// 点输入可以是现有对象，也可以是本次临时新建的点。
    struct Input {
        let id: UUID
        var added: [SpaceObject] = []
        var solid: UUID?
        var snap: Snap?
    }

    func pointInput(_ p: CGPoint) -> Input? {
        // 画线的第二个点：先看平行、垂直方向，再看垂足
        if Self.lineTools.contains(tool), let start = pending.last {
            if let d = snapDirection(from: start, at: p) { return d }
            if hitTest(p, kinds: [.point]) == nil, let t = target(p, kinds: [.line, .polygon]),
               let f = snapFoot(from: start, to: t, at: p) { return f }
        }
        if let id = hitTest(p, kinds: [.point]), let o = object(id) {
            if tool != .section { return Input(id: id) }
            switch o.definition {
            case .solidVertex(let s, _), .pointOnSolid(let s, _):
                if sectionSolid == nil || sectionSolid == s { return Input(id: id, solid: s) }
            default: break
            }
        }
        // 立体的顶点优先于别的线、面
        if tool != .section, let v = nearVertex(p) {
            let def = SpaceDefinition.solidVertex(solid: v.solid, index: v.index)
            let o = SpaceObject(name: scene.nextName(for: def), definition: def)
            return Input(id: o.id, added: [o], snap: Snap(point: v.point, distance: 0))
        }
        let h = hit(p, kinds: tool == .section ? [.solid] : [.line, .polygon, .solid, .function, .locus], solid: sectionSolid)
        let def: SpaceDefinition
        var snap: Snap?
        if tool != .section, let c = snapCrossing(p) {
            def = c.definition
            snap = Snap(point: solve(def) ?? .zero, hint: c.hint, distance: 0)
        } else if let h, let attached = attachment(to: h, at: p, snapVertex: true) {
            let s = snapAttachment(attached, at: p)
            def = s.definition
            snap = Snap(point: solve(def) ?? .zero, hint: s.hint, distance: def == attached ? nil : 0)
        } else {
            guard tool != .section, let s = freePlacement(p) else { return nil }
            def = .point(x: Self.number(s.point.x), y: Self.number(s.point.y), z: Self.number(s.point.z))
            snap = s
        }
        let o = SpaceObject(name: scene.nextName(for: def), definition: def)
        return Input(id: o.id, added: [o], solid: tool == .section ? h?.id : nil, snap: snap)
    }

    /// 鼠标下的多面体顶点；几个重叠时取最前面的
    private func nearVertex(_ p: CGPoint) -> (solid: UUID, index: Int, point: Vec3)? {
        var best: (solid: UUID, index: Int, point: Vec3)?, depth = -Double.infinity
        let g = geometry, v = view
        for o in scene.objects where !o.hidden {
            guard case .solid(let m)? = g[o.id], m.surface == nil else { continue }
            for (i, q) in m.vertices.enumerated() {
                let s = v.project(q, in: viewSize)
                if s.point.distance(to: p) <= 10, s.depth > depth { best = (o.id, i, q); depth = s.depth }
            }
        }
        return best
    }

    private func solve(_ def: SpaceDefinition) -> Vec3? {
        let g = geometry
        return SpaceSolver.construct(def) { g[$0] ?? .undefined }.asPoint
    }

    /// 空白处：z 轴上，或 xOy 平面上吸附以后的位置
    private func freePlacement(_ p: CGPoint) -> Snap? {
        snapToZAxis(p) ?? view.placement(p, in: viewSize).map { abs($0.z) < 1e-9 ? snapFree($0) : Snap(point: $0) }
    }

    /// 写进坐标框的数：去掉反算带来的尾数，整数不带 .0
    static func number(_ v: Double) -> String {
        let r = (v * 1e6).rounded() / 1e6
        return r == r.rounded() && abs(r) < 1e15 ? String(Int64(r)) : String(r)
    }

    /// 放立体的位置：已有的点、别的立体朝上的面、z 轴或 xOy 平面
    private func solidPlacement(_ p: CGPoint) -> Snap? {
        if let id = hitTest(p, kinds: [.point]), let q = geometry[id]?.asPoint { return Snap(point: q, distance: 0) }
        if let h = hit(p, kinds: [.solid]), let i = h.face, case .solid(let m) = geometry[h.id], m.faces[i].count > 2 {
            let f = m.faces[i].map { m.vertices[$0] }, n = (f[1] - f[0]).cross(f[2] - f[0])
            if n.length > 0, abs(n.z) > 0.999 * n.length, f[0].z > (m.vertices.map(\.z).min() ?? 0) + 1e-9,
               let a = attachment(to: h, at: p) {
                let s = snapAttachment(a, at: p)
                if let q = solve(s.definition) { return Snap(point: q, hint: s.hint ?? "放在顶面上", distance: 0) }
            }
        }
        return freePlacement(p)
    }

    /// 已有同样的对象就用它，否则加一个隐藏的
    func hiddenObject(_ d: SpaceDefinition, into added: inout [SpaceObject]) -> UUID {
        if let o = (scene.objects + added).first(where: { $0.definition == d }) { return o.id }
        let o = SpaceObject(name: scene.nextName(for: d, excluding: Set(added.map(\.name))), definition: d, hidden: true)
        added.append(o)
        return o.id
    }
    func edgeLine(_ solid: UUID, _ e: SpaceMesh.Edge, into added: inout [SpaceObject]) -> UUID {
        let a = hiddenObject(.solidVertex(solid: solid, index: e.a), into: &added)
        let b = hiddenObject(.solidVertex(solid: solid, index: e.b), into: &added)
        if let o = scene.objects.first(where: { $0.definition == .segment(a: b, b: a) }) { return o.id }
        return hiddenObject(.segment(a: a, b: b), into: &added)
    }

    /// 立体的棱和面没有独立编号，按需用隐藏的顶点、线段或平面表达引用。
    private func target(_ p: CGPoint, kinds: Set<ObjectKind>) -> Input? {
        if let id = hitTest(p, kinds: kinds) { return Input(id: id) }
        guard let h = hit(p, kinds: [.solid]), case .solid(let mesh) = geometry[h.id] else { return nil }
        var added: [SpaceObject] = []
        let id: UUID
        if let e = h.edge, kinds.contains(.line), mesh.surface == nil {
            id = edgeLine(h.id, e, into: &added)
        } else if let i = h.face, kinds.contains(.polygon) {
            let f = mesh.faces[i]
            guard mesh.surface == nil || f.count > 4 else { return nil }
            let v = f[0..<3].map { hiddenObject(.solidVertex(solid: h.id, index: $0), into: &added) }
            id = hiddenObject(.plane3(a: v[0], b: v[1], c: v[2]), into: &added)
        } else { return nil }
        return Input(id: id, added: added)
    }

    private func input(at p: CGPoint) -> Input? {
        switch tool {
        case .intersection:
            // 选过曲面以后不再选曲面：指着曲面前面也能选到穿过它的平面、直线
            switch pending.first.flatMap(object)?.definition.kind {
            case .function: return target(p, kinds: [.line, .polygon])
            case .locus: return target(p, kinds: [.polygon])
            case .line: return target(p, kinds: [.line, .polygon, .function])
            default: return target(p, kinds: [.line, .polygon, .function, .locus])
            }
        case .angle:
            // 点的是点（或立体的顶点）：按三个点定角；否则是线、面
            let points = pending.allSatisfy { object($0)?.definition.kind == .point }
            if points, let q = pointInput(p), q.added.isEmpty || q.added.allSatisfy({ if case .solidVertex = $0.definition { return true }; return false }) { return q }
            return pending.isEmpty || !points ? target(p, kinds: [.line, .polygon]) : nil
        case .normalVector:
            // 先点的是点（或立体的顶点）：从它画出；否则就是面
            if pending.isEmpty, let q = pointInput(p), q.added.isEmpty || q.added.allSatisfy({ if case .solidVertex = $0.definition { return true }; return false }) { return q }
            return target(p, kinds: [.polygon])
        case .circumsphere, .insphere, .completion:
            // 只用已有的点和立体的顶点
            guard let q = pointInput(p), q.added.isEmpty || q.added.allSatisfy({ if case .solidVertex = $0.definition { return true }; return false }) else { return nil }
            return q
        case .parallel where !pending.isEmpty: return target(p, kinds: [.line])
        case .parallelPlane where !pending.isEmpty: return target(p, kinds: [.polygon])
        case .perpendicular, .foot, .perpSegment:
            if !pending.isEmpty { return target(p, kinds: [.line, .polygon]) }
        default: break
        }
        return pointInput(p)
    }

    /// 预览和落笔使用同一份定义。
    private func construction(_ ids: [UUID], lastKind: ObjectKind) -> SpaceDefinition? {
        if tool == .normalVector, let last = ids.last, lastKind == .polygon { return .normalVector(plane: last, at: ids.count > 1 ? ids[0] : nil) }
        guard ids.count >= 2 else { return nil }
        if Self.sphereTools.contains(tool) { return ids.count == 4 ? sphereDefinition(ids) : nil }
        let a = ids[0], b = ids[1]
        switch tool {
        case .segment: return .segment(a: a, b: b)
        case .line: return .line(a: a, b: b)
        case .ray: return .ray(a: a, b: b)
        case .vector: return .vector(a: a, b: b)
        case .midpoint: return .midpoint(a: a, b: b)
        case .plane, .section:
            return ids.count == 3 ? .plane3(a: a, b: b, c: ids[2]) : nil
        case .polygon: return ids.count >= 3 ? .polygon(ids) : nil
        case .frame: return ids.count == 3 ? .frame(origin: a, x: b, y: ids[2], z: nil) : nil
        case .parallel: return .parallelLine(point: a, line: b)
        case .parallelPlane: return .parallelPlane(point: a, plane: b)
        case .foot, .perpSegment: return .foot(point: a, target: b)
        case .angle:
            if object(a)?.definition.kind ?? .line == .point { return ids.count == 3 ? .angleAt(a: a, vertex: b, c: ids[2]) : nil }
            return .angle(a: a, b: b)
        case .perpendicular:
            return lastKind == .line ? .perpendicularLine(point: a, line: b) : .perpendicularToPlane(point: a, plane: b)
        case .intersection:
            let first = object(a)?.definition.kind ?? .line
            if first == .function || lastKind == .function {
                let (s, other) = first == .function ? (a, lastKind) : (b, first), o = s == a ? b : a
                return other == .polygon ? .sectionCurve(surface: s, plane: o) : other == .line ? .hitPoint(a: o, b: s, index: 0) : nil
            }
            if first == .locus || lastKind == .locus { return first == .polygon || lastKind == .polygon ? .hitPoint(a: a, b: b, index: 0) : nil }
            let firstLine = object(a)?.definition.kind == .line
            if firstLine && lastKind == .line { return .intersectLines(a: a, b: b) }
            if !firstLine && lastKind == .polygon { return .intersectPlanes(p: a, q: b) }
            return .intersectLinePlane(line: firstLine ? a : b, plane: firstLine ? b : a)
        default: return nil
        }
    }

    func toolClick(at p: CGPoint, using given: Input? = nil) {
        switch tool {
        case .select, .preset, .surface, .planePatch, .threeViews: return
        case .net:
            if let id = hitTest(p, kinds: [.solid]), let o = object(id), !o.definition.isAuxiliarySolid, !o.definition.isNet { makeNet(id) }
            else { status.message = "请单击一个立体" }
            return
        case .text:
            editRequest = LabelEditRequest(target: .newText(p.vec))
            return
        case .solid:
            if let q = solidPlacement(p) { show(nil); activeSheet = .solid(at: q.point) }
            return
        case .extrude:
            if let id = hitTest(p, kinds: [.polygon]), case .polygon = geometry[id] {
                selection = [id]
                drag = .extrude(id, p)
            } else { status.message = "请选择一个多边形" }
            return
        case .measure: measure(at: p); return
        case .circumsphere, .insphere, .completion:
            if let body = sphereBody(at: p) { makeSphere([body]); return }
        case .midpoint where given == nil && pending.isEmpty && hitTest(p, kinds: [.point]) == nil:
            if let line = target(p, kinds: [.line]),
               case .segment(let a, let b) = (line.added.last ?? object(line.id))?.definition {
                draft += line.added.filter { $0.id != line.id }
                create(.midpoint(a: a, b: b), action: tool.title)
                return
            }
        default: break
        }

        guard let next = given ?? input(at: p) else { status.message = hint; return }
        if tool == .point {
            finish(next.id, adding: next.added, action: "新建点")
            return
        }
        if tool == .polygon, pending.count >= 3, next.id == pending.first {
            create(.polygon(pending), action: tool.title)
            return
        }
        if tool == .frame, pending.count == 1, next.id == pending[0] {
            var added: [SpaceObject] = []
            guard let def = autoFrame(at: next.id, into: &added) else {
                status.message = "这个点上没有三条两两垂直的棱；请接着选 x 轴上的点，再选 y 轴上的点"
                return
            }
            draft += added
            frameCreated(create(def, action: tool.title))
            return
        }
        guard !pending.contains(next.id) else { status.message = "请选择不同的对象"; return }
        let count = draft.count
        // 坐标轴上的点只用来定方向，新取的不显示
        draft += tool == .frame && !pending.isEmpty ? next.added.map { var o = $0; o.hidden = true; return o } : next.added
        if tool == .section { sectionSolid = next.solid }
        let ids = pending + [next.id]
        if tool != .polygon, let def = construction(ids, lastKind: object(next.id)?.definition.kind ?? .point) {
            if tool == .section, let solid = sectionSolid {
                let plane = SpaceObject(name: scene.nextName(for: def), definition: def, hidden: true)
                draft.append(plane)
                create(.section(solid: solid, plane: plane.id), action: tool.title)
            } else if Self.sphereTools.contains(tool) {
                // 作不出来就退回最后一个点
                if !makeSphere(ids) { draft.removeLast(draft.count - count) }
                return
            } else if case .hitPoint(let x, let y, _) = def {
                if !createHits(x, y, with: next.added) { draft.removeLast(draft.count - count) }
                return
            } else if tool == .perpSegment {
                perpendicularSegment(from: ids[0], to: ids[1], foot: def)
                return
            } else if case .frame = def {
                let g = geometry, p = ids.compactMap { g[$0]?.asPoint }, n = ids.map { object($0)?.name ?? "?" }
                if p.count == 3, let why = SpaceFrame.problem(origin: p[0], x: p[1], y: p[2], originName: n[0], xName: n[1], yName: n[2]) {
                    // 退回到选 y 轴上的点
                    draft.removeLast(draft.count - count)
                    status.message = why
                    return
                }
                frameCreated(create(def, action: tool.title))
            } else if case .normalVector = def {
                let used = Set(scene.objects.compactMap(\.label.text))
                let text = ["\\vec{n}"] + (1...20).map { "\\vec{n_\($0)}" }
                var o = SpaceObject(name: scene.nextName(for: def), definition: def, style: Style(color: .red, lineWidth: 1.8),
                                    label: LabelSpec(text: text.first { !used.contains($0) }, visible: true, auto: true))
                if !scene.objects.contains(where: { $0.name == "n" }) { o.name = "n" }
                finish(o.id, adding: [o], action: tool.title)
            } else if def.kind == .angle {
                let g = geometry
                guard SpaceSolver.construct(def, { g[$0] ?? .undefined }) != .undefined else {
                    clearDraft()
                    status.message = ids.count == 3 ? "三个点在一条直线上，没有角可以标" : "它们平行或重合，夹角为 0°，没有角可以标"
                    return
                }
                let name = scene.nextName(for: def)
                create(def, action: tool.title, label: LabelSpec(text: "{{angle3(\(name))}}°", fontSize: LabelSpec.angleSize, color: .red, auto: true))
            } else {
                let id = create(def, action: tool.title)
                markFoot(of: id, def, next: next)
            }
            if let id = selection.first, geometry[id] == .undefined { status.message = "当前条件下构造未定义" }
        } else if tool == .intersection, ids.count == 2 {
            draft.removeLast(draft.count - count)
            status.message = "这两个对象作不出交点；曲面可以和直线、平面相交，空间曲线可以和平面相交"
        } else {
            draftSteps.append(count)
            pending.append(next.id)
        }
    }

    /// 垂线段：垂足、线段、直角标记一次作好
    private func perpendicularSegment(from p: UUID, to target: UUID, foot def: SpaceDefinition) {
        let g = geometry
        guard let a = g[p]?.asPoint, let h = SpaceSolver.construct(def, { g[$0] ?? .undefined }).asPoint, h.distance(to: a) > 1e-6 else {
            clearDraft()
            status.message = "这个点就在它上面，作不出垂线段；过它作垂线请用“垂线（直线）”"
            return
        }
        let foot = SpaceObject(name: scene.nextName(for: def), definition: def)
        draft.append(foot)
        let line = SpaceDefinition.segment(a: p, b: foot.id)
        let segment = SpaceObject(name: scene.nextName(for: line), definition: line)
        draft.append(segment)
        finish(segment.id, adding: [rightMark(segment.id, target)], action: tool.title)
    }

    /// 直角标记：不写度数，颜色和线一致
    func rightMark(_ a: UUID, _ b: UUID) -> SpaceObject {
        let def = SpaceDefinition.angle(a: a, b: b)
        return SpaceObject(name: scene.nextName(for: def), definition: def, style: Style(color: .ink, lineWidth: 1.1, fillOpacity: 0),
                           label: LabelSpec(visible: false, auto: true))
    }

    /// 画的线正好吸到垂足：补一个直角标记
    private func markFoot(of line: UUID, _ def: SpaceDefinition, next: Input) {
        guard case .segment(let a, let b) = def, b == next.id,
              case .foot(let from, let target)? = next.added.last?.definition, from == a else { return }
        let mark = rightMark(line, target)
        // 和刚画的线段算一步撤销
        updateScene { $0.objects.append(mark) }
        selection = [line]
    }

    // MARK: 平面 α

    /// 单击放默认大小，拖动时是拖出来的矩形（吸附到网格）
    func patch(from start: CGPoint, to p: CGPoint) -> SpacePlanePatch? {
        guard let a = solidPlacement(start)?.point else { return nil }
        guard p.distance(to: start) >= 10, let q = view.unproject(p, in: viewSize, onPlane: a) else { return SpacePlanePatch(center: a) }
        let b = snapFree(q).point
        guard abs(b.x - a.x) > 0.2, abs(b.y - a.y) > 0.2 else { return SpacePlanePatch(center: a) }
        return SpacePlanePatch(center: (a + b) * 0.5, depth: abs(b.x - a.x), width: abs(b.y - a.y))
    }

    static let planeNames = ["\\alpha", "\\beta", "\\gamma", "\\delta", "\\pi"]
    var nextPlaneLabel: String {
        let used = Set(scene.objects.compactMap(\.label.text))
        return Self.planeNames.first { !used.contains($0) } ?? "\\alpha"
    }

    @discardableResult
    func insertPatch(_ s: SpacePlanePatch) -> UUID {
        let id = create(.planePatch(s), action: "放平面", label: LabelSpec(text: nextPlaneLabel, auto: true))
        tool = .select
        selection = [id]
        return id
    }

    func editPatch(_ id: UUID, action: String = "修改平面", _ body: (inout SpacePlanePatch) -> Void) {
        edit([id], action: action) { o in
            guard case .planePatch(var s) = o.definition else { return }
            body(&s)
            o.definition = .planePatch(s)
        }
    }

    /// 现在鼠标对应的输入：按住抬高时是抬起来的点
    private func currentInput(_ p: CGPoint) -> Input? {
        if case .place(let start) = drag { return raisedInput(from: start, to: p) ?? input(at: start) }
        return input(at: p)
    }

    /// 鼠标移动时更新吸附提示
    func refreshSnap() {
        var placing = drag == nil
        if case .place = drag { placing = true }
        guard placing, let p = mouseScreen, activeSheet == nil else { if drag == nil { show(nil) }; return }
        switch tool {
        case .select, .text, .measure, .extrude, .preset, .surface, .net, .threeViews: show(nil)
        case .solid, .planePatch: show(solidPlacement(p))
        default: show(currentInput(p)?.snap)
        }
    }

    var preview: [SpaceGeometry] {
        guard let p = mouseScreen else { return [] }
        if case .move = drag { return dragGuides }
        if tool == .planePatch {
            var start = p
            if case .patch(let q) = drag { start = q }
            return patch(from: start, to: p).map { [.polygon($0.corners)] } ?? []
        }
        if tool == .solid {
            guard activeSheet == nil, let s = solidPlacement(p) else { return [] }
            return s.guides + [.point(s.point)]
        }
        var g = geometry
        func solve(_ def: SpaceDefinition) -> SpaceGeometry {
            SpaceSolver.construct(def) { g[$0] ?? .undefined }
        }
        if case .extrude(let id, let start) = drag {
            let solid = solve(.prismFrom(polygon: id, extrusion: .height((p.y - start.y) / view.scale)))
            return solid == .undefined ? [] : [solid]
        }
        if Self.sphereTools.contains(tool), let body = sphereBody(at: p) {
            return [sphereDefinition([body]).map(solve) ?? .undefined].filter { $0 != .undefined }
        }
        guard ![.select, .text, .measure, .extrude, .net].contains(tool), let next = currentInput(p) else { return [] }
        if pending.isEmpty {
            // 还没点第一下：只显示点会落在哪里
            guard next.added.last?.definition.kind == .point, let q = next.snap?.point else { return [] }
            return (next.snap?.guides ?? []) + [.point(q)]
        }
        g = geometryWith(next.added)
        var ids = pending
        if !ids.contains(next.id) { ids.append(next.id) }
        var result: [SpaceGeometry] = next.snap?.guides ?? []
        if tool == .polygon || tool == .plane || tool == .section || Self.sphereTools.contains(tool) {
            for (a, b) in zip(ids, ids.dropFirst()) { result.append(solve(.segment(a: a, b: b))) }
        }
        let kind = next.added.last?.definition.kind ?? object(next.id)?.definition.kind ?? .point
        if tool == .angle, object(ids[0])?.definition.kind == .point {
            for (a, b) in zip(ids, ids.dropFirst()) { result.append(solve(.segment(a: a, b: b))) }
        }
        if let d = construction(ids, lastKind: kind) {
            let value = solve(d)
            if tool == .perpSegment, let a = g[ids[0]]?.asPoint, let h = value.asPoint { result.append(Self.guide(a, h)) }
            if tool == .section, let solid = sectionSolid {
                let plane = UUID()
                g[plane] = value
                result.append(solve(.section(solid: solid, plane: plane)))
            } else if case .hitPoint(let x, let y, _) = d {
                result += SpaceSolver.crossings(g[x] ?? .undefined, g[y] ?? .undefined).map(SpaceGeometry.point)
            } else { result.append(value) }
        }
        if let q = g[next.id]?.asPoint { result.append(.point(q)) }
        return result.filter { $0 != .undefined }
    }

    func extrude(_ polygon: UUID, height: Double) {
        guard height.isFinite, abs(height) > geoEpsilon, case .polygon = geometry[polygon] else {
            status.message = "请输入非零高度"
            return
        }
        create(.prismFrom(polygon: polygon, extrusion: .height(height)), action: "拉伸")
        activeSheet = nil
    }

    private func measure(at p: CGPoint) {
        guard let id = hitTest(p, kinds: [.point, .line, .polygon, .solid]), let o = object(id) else { return }
        let ctx = evalContext
        var results: [EditorModel.Measurement] = []
        func add(_ title: String, _ expr: String, _ unit: String = "") {
            guard let v = try? ExprParser.parse(expr).evaluate(ctx), v.isFinite else { return }
            results.append(.init(title: title, value: v, unit: unit, text: "{{\(expr)}}\(unit)"))
        }
        if o.definition.kind == .solid {
            add("体积", "volume(\(o.name))")
            add("表面积", "surface(\(o.name))")
            if case .solid(let m)? = geometry[id], m.ball != nil { add("半径", "radius(\(o.name))") }
        } else if let a = pending.first, let first = object(a) {
            if a == id { add("面积", "area(\(o.name))") }
            else {
                let args = "\(first.name),\(o.name)"
                add("距离", "dist(\(args))")
                add("夹角", "angle3(\(args))", "°")
            }
        } else {
            pending = [id]
            draftSteps = [0]
            return
        }
        guard !results.isEmpty else { status.message = "无法测量所选对象"; return }
        clearDraft()
        activeSheet = .measurement(results, at: p)
    }

    func addMeasurementText(_ m: EditorModel.Measurement, at p: CGPoint) {
        create(.text(x: p.x, y: p.y), action: "测量", label: LabelSpec(text: m.text, offset: .zero))
        activeSheet = nil
    }
}
