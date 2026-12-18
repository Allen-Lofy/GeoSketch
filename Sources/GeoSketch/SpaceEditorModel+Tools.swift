import Foundation
import GeoKernel

extension SpaceEditorModel {
    func cancelSession() {
        if case .move(_, let base, _, _) = drag, moved, base.scenes[base.current].id == scene.id {
            updateScene { $0.objects = base.scenes[base.current].objects }
        }
        drag = nil
        moved = false
        rotated = false
        activeSheet = nil
        editRequest = nil
        hover = nil
        show(nil)
        clearDraft()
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

    private func finish(_ id: UUID, adding objects: [SpaceObject], action: String) {
        let added = draft + objects
        clearDraft()
        if !added.isEmpty { perform(action) { $0.objects += added } }
        selection = [id]
    }

    /// 点输入可以是现有对象，也可以是本次临时新建的点。
    private struct Input {
        let id: UUID
        var added: [SpaceObject] = []
        var solid: UUID?
        var snap: Snap?
    }

    private func pointInput(_ p: CGPoint) -> Input? {
        if let id = hitTest(p, kinds: [.point]), let o = object(id) {
            if tool != .section { return Input(id: id) }
            switch o.definition {
            case .solidVertex(let s, _), .pointOnSolid(let s, _):
                if sectionSolid == nil || sectionSolid == s { return Input(id: id, solid: s) }
            default: break
            }
        }
        let h = hit(p, kinds: tool == .section ? [.solid] : [.line, .polygon, .solid], solid: sectionSolid)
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
        return r == r.rounded() && abs(r) < 1e15 ? String(Int(r)) : String(r)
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

    /// 立体的棱和面没有独立编号，按需用隐藏的顶点、线段或平面表达引用。
    private func target(_ p: CGPoint, kinds: Set<ObjectKind>) -> Input? {
        if let id = hitTest(p, kinds: kinds) { return Input(id: id) }
        guard let h = hit(p, kinds: [.solid]), case .solid(let mesh) = geometry[h.id] else { return nil }
        var added: [SpaceObject] = []
        func helper(_ d: SpaceDefinition) -> UUID {
            if let o = scene.objects.first(where: { $0.definition == d }) { return o.id }
            let name = scene.nextName(for: d, excluding: Set(added.map(\.name)))
            let o = SpaceObject(name: name, definition: d, hidden: true)
            added.append(o)
            return o.id
        }
        func vertex(_ i: Int) -> UUID { helper(.solidVertex(solid: h.id, index: i)) }
        let id: UUID
        if let e = h.edge, kinds.contains(.line), mesh.surface == nil {
            id = helper(.segment(a: vertex(e.a), b: vertex(e.b)))
        } else if let i = h.face, kinds.contains(.polygon) {
            let f = mesh.faces[i]
            guard mesh.surface == nil || f.count > 4 else { return nil }
            id = helper(.plane3(a: vertex(f[0]), b: vertex(f[1]), c: vertex(f[2])))
        } else { return nil }
        return Input(id: id, added: added)
    }

    private func input(at p: CGPoint) -> Input? {
        switch tool {
        case .intersection, .angle: return target(p, kinds: [.line, .polygon])
        case .parallel where !pending.isEmpty: return target(p, kinds: [.line])
        case .parallelPlane where !pending.isEmpty: return target(p, kinds: [.polygon])
        case .perpendicular, .foot:
            if !pending.isEmpty { return target(p, kinds: [.line, .polygon]) }
        default: break
        }
        return pointInput(p)
    }

    /// 预览和落笔使用同一份定义。
    private func construction(_ ids: [UUID], lastKind: ObjectKind) -> SpaceDefinition? {
        guard ids.count >= 2 else { return nil }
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
        case .parallel: return .parallelLine(point: a, line: b)
        case .parallelPlane: return .parallelPlane(point: a, plane: b)
        case .foot: return .foot(point: a, target: b)
        case .angle: return .angle(a: a, b: b)
        case .perpendicular:
            return lastKind == .line ? .perpendicularLine(point: a, line: b) : .perpendicularToPlane(point: a, plane: b)
        case .intersection:
            let firstLine = object(a)?.definition.kind == .line
            if firstLine && lastKind == .line { return .intersectLines(a: a, b: b) }
            if !firstLine && lastKind == .polygon { return .intersectPlanes(p: a, q: b) }
            return .intersectLinePlane(line: firstLine ? a : b, plane: firstLine ? b : a)
        default: return nil
        }
    }

    func toolClick(at p: CGPoint) {
        switch tool {
        case .select: return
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
        case .midpoint where pending.isEmpty && hitTest(p, kinds: [.point]) == nil:
            if let line = target(p, kinds: [.line]),
               case .segment(let a, let b) = (line.added.last ?? object(line.id))?.definition {
                draft += line.added.filter { $0.id != line.id }
                create(.midpoint(a: a, b: b), action: tool.title)
                return
            }
        default: break
        }

        guard let next = input(at: p) else { status.message = hint; return }
        if tool == .point {
            finish(next.id, adding: next.added, action: "新建点")
            return
        }
        if tool == .polygon, pending.count >= 3, next.id == pending.first {
            create(.polygon(pending), action: tool.title)
            return
        }
        guard !pending.contains(next.id) else { status.message = "请选择不同的对象"; return }
        let count = draft.count
        draft += next.added
        if tool == .section { sectionSolid = next.solid }
        let ids = pending + [next.id]
        if tool != .polygon, let def = construction(ids, lastKind: object(next.id)?.definition.kind ?? .point) {
            if tool == .section, let solid = sectionSolid {
                let plane = SpaceObject(name: scene.nextName(for: def), definition: def, hidden: true)
                draft.append(plane)
                create(.section(solid: solid, plane: plane.id), action: tool.title)
            } else if case .angle = def {
                let g = geometry
                guard SpaceSolver.construct(def, { g[$0] ?? .undefined }) != .undefined else {
                    clearDraft()
                    status.message = "它们平行或重合，夹角为 0°，没有角可以标"
                    return
                }
                let name = scene.nextName(for: def)
                create(def, action: tool.title, label: LabelSpec(text: "{{angle3(\(name))}}°", fontSize: 14, color: .red, auto: true))
            } else { create(def, action: tool.title) }
            if let id = selection.first, geometry[id] == .undefined { status.message = "当前条件下构造未定义" }
        } else {
            draftSteps.append(count)
            pending.append(next.id)
        }
    }

    /// 鼠标移动时更新吸附提示
    func refreshSnap() {
        guard drag == nil, let p = mouseScreen, activeSheet == nil else { if drag == nil { show(nil) }; return }
        switch tool {
        case .select, .text, .measure, .extrude: show(nil)
        case .solid: show(solidPlacement(p))
        default: show(input(at: p)?.snap)
        }
    }

    var preview: [SpaceGeometry] {
        guard let p = mouseScreen else { return [] }
        if case .move = drag { return dragGuides }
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
        guard ![.select, .text, .measure, .extrude].contains(tool), let next = input(at: p) else { return [] }
        if pending.isEmpty {
            // 还没点第一下：只显示点会落在哪里
            guard next.added.count == 1, let q = next.snap?.point else { return [] }
            return (next.snap?.guides ?? []) + [.point(q)]
        }
        for o in next.added {
            if case .point(let x, let y, let z) = o.definition, let a = Double(x), let b = Double(y), let c = Double(z) {
                g[o.id] = .point(Vec3(a, b, c))
            } else { g[o.id] = solve(o.definition) }
        }
        var ids = pending
        if !ids.contains(next.id) { ids.append(next.id) }
        var result: [SpaceGeometry] = next.snap?.guides ?? []
        if tool == .polygon || tool == .plane || tool == .section {
            for (a, b) in zip(ids, ids.dropFirst()) { result.append(solve(.segment(a: a, b: b))) }
        }
        let kind = next.added.last?.definition.kind ?? object(next.id)?.definition.kind ?? .point
        if let d = construction(ids, lastKind: kind) {
            let value = solve(d)
            if tool == .section, let solid = sectionSolid {
                let plane = UUID()
                g[plane] = value
                result.append(solve(.section(solid: solid, plane: plane)))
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
