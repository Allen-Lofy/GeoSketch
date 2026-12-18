import Foundation
import GeoKernel

extension SpaceEditorModel {
    struct Hit {
        let id: UUID
        var edge: SpaceMesh.Edge?
        var face: Int?
    }

    func hitTest(_ p: CGPoint, kinds: Set<ObjectKind>? = nil) -> UUID? { hit(p, kinds: kinds)?.id }

    /// 筛选工具允许的种类之后再比较距离，隐藏段和可见段都能命中。
    func hit(_ p: CGPoint, kinds: Set<ObjectKind>? = nil, solid: UUID? = nil) -> Hit? {
        let frame = plan, g = geometry, tolerance = 6.0
        func accepts(_ kind: ObjectKind) -> Bool { kinds?.contains(kind) ?? true }
        if accepts(.point), let dot = frame.points.filter({ $0.position.distance(to: p) <= tolerance })
            .min(by: { a, b in
                let x = a.position.distance(to: p), y = b.position.distance(to: p)
                return x == y ? a.depth > b.depth : x < y
            }) {
            return Hit(id: dot.id)
        }
        for o in scene.objects.reversed() where !o.hidden && accepts(o.definition.kind) {
            if o.definition.kind == .text || o.definition.kind == .slider,
               let q = frame.labels[o.id], q.distance(to: p) <= tolerance { return Hit(id: o.id) }
        }

        func kind(_ id: UUID) -> ObjectKind {
            switch g[id] {
            case .line: return .line
            case .solid: return .solid
            case .angle: return .angle
            default: return .polygon
            }
        }
        var near: [ObjectKind: (distance: Double, hit: Hit)] = [:]
        for line in frame.lines {
            guard let id = line.id, solid == nil || solid == id else { continue }
            let k = kind(id)
            guard accepts(k) else { continue }
            for part in line.segments {
                let d = LineGeom(p: part.a.vec, q: part.b.vec, kind: .segment).distance(to: p.vec)
                // 屏幕上靠得很近时，看得见的线优先于后面被挡住的
                let cost = d + (part.visible ? 0 : 4)
                guard d <= tolerance, cost < (near[k]?.distance ?? .infinity) else { continue }
                var h = Hit(id: id)
                if case .edge(let edge) = line.source { h.edge = edge }
                near[k] = (cost, h)
            }
        }
        if let angle = near[.angle], angle.distance < near[.line]?.distance ?? .infinity { return angle.hit }
        if let line = near[.line] { return line.hit }
        for k in [ObjectKind.polygon, .solid] where accepts(k) {
            if let h = near[k]?.hit, k == .polygon || h.edge != nil { return h }
            var best: (distance: Double, hit: Hit)?
            for f in frame.faces.reversed() where kind(f.id) == k && (solid == nil || solid == f.id) {
                if GeoMath.polygonContains(f.points.map(\.vec), p.vec) {
                    return Hit(id: f.id, face: f.index)
                }
                // 解析轮廓略超出内接网格，命中轮廓时找最近的网格面。
                if near[k]?.hit.id == f.id {
                    for i in f.points.indices {
                        let side = LineGeom(p: f.points[i].vec, q: f.points[(i + 1) % f.points.count].vec, kind: .segment)
                        let d = side.distance(to: p.vec)
                        if d < best?.distance ?? .infinity { best = (d, Hit(id: f.id, face: f.index)) }
                    }
                }
            }
            if let h = best?.hit ?? near[k]?.hit { return h }
        }
        return nil
    }

    /// 新建与拖动共用同一个反算过程，拖动时只更新参数，不更换父对象。
    func attachment(to h: Hit, at p: CGPoint, snapVertex: Bool = false) -> SpaceDefinition? {
        let id = h.id
        guard let g = geometry[id] else { return nil }
        switch g {
        case .line(let a, let d, let k):
            guard let t = view.nearestParameter(p, in: viewSize, p: a, d: d, kind: k) else { return nil }
            return .pointOnLine(line: id, t: t)
        case .plane, .polygon:
            guard let uv = view.planeCoordinates(p, in: viewSize, on: g) else { return nil }
            return .pointOnPlane(plane: id, u: uv.x, v: uv.y)
        case .solid(let mesh):
            if let edge = h.edge, let i = mesh.edges.firstIndex(of: edge) {
                if snapVertex, mesh.surface == nil {
                    for j in [edge.a, edge.b] where view.project(mesh.vertices[j], in: viewSize).point.distance(to: p) <= 6 {
                        return .solidVertex(solid: id, index: j)
                    }
                }
                let a = mesh.vertices[edge.a], d = mesh.vertices[edge.b] - a
                guard let t = view.nearestParameter(p, in: viewSize, p: a, d: d, kind: .segment) else { return nil }
                return .pointOnSolid(solid: id, on: .edge(index: i, t: t))
            }
            guard let i = h.face, let on = view.faceAttachment(p, in: viewSize, mesh: mesh, index: i) else { return nil }
            return .pointOnSolid(solid: id, on: on)
        default: return nil
        }
    }

    enum Drag {
        case pan(CGPoint, right: Bool)
        case rotate(CGPoint)
        case move(start: CGPoint, base: SpaceBoard, positions: [UUID: Vec3], toggle: UUID?)
        case extrude(UUID, CGPoint)
        /// 放点：松开才落下，往上拖就抬高
        case place(CGPoint)
        case patch(CGPoint)
    }

    var changingContinuously: Bool { drag != nil }

    func mouseDown(at p: CGPoint, clickCount: Int = 1, shift: Bool = false, command: Bool = false,
                   panning: Bool = false, right: Bool = false) {
        mouseScreen = p
        status.message = nil
        drag = nil
        dragShift = shift
        if panning || right { drag = .pan(p, right: right); return }
        if tool == .planePatch { drag = .patch(p); return }
        if canRaise { drag = .place(p); refreshSnap(); return }
        guard tool == .select else { toolClick(at: p); return }
        guard let id = hitTest(p) else { drag = .rotate(p); return }
        if clickCount >= 2 {
            selection = [id]
            editRequest = LabelEditRequest(target: .object(id))
            return
        }
        let multi = shift || command
        let toggle = multi && selection.contains(id)
        if multi { selection.insert(id) }
        else if !selection.contains(id) { selection = [id] }
        drag = .move(start: p, base: board, positions: movablePositions(), toggle: toggle ? id : nil)
    }

    /// 拖线、面时移动它们的控制点，共用的端点只移动一次。
    private func movablePositions() -> [UUID: Vec3] {
        var result: [UUID: Vec3] = [:], visited = Set<UUID>()
        let g = geometry
        func add(_ id: UUID) {
            guard visited.insert(id).inserted, let o = object(id), !o.locked else { return }
            switch o.definition {
            case .point, .pointOnLine, .pointOnPlane, .pointOnSolid:
                result[id] = g[id]?.asPoint
            case .solid(let s):
                if let c = s.center { add(c) } else { result[id] = s.origin }
            case .planePatch(let s): result[id] = s.center
            case .text(let x, let y): result[id] = Vec3(x, y, 0)
            case .line, .segment, .vector, .ray, .polygon, .plane3, .prismFrom, .pyramidFrom:
                for parent in o.definition.dependencies { add(parent) }
            default: break
            }
        }
        for id in selection { add(id) }
        return result
    }

    func mouseDragged(to p: CGPoint, shift: Bool? = nil) {
        mouseScreen = p
        if let shift { dragShift = shift }
        switch drag {
        case .pan(let last, _):
            guard p != last else { return }
            pan(byScreen: CGSize(width: p.x - last.x, height: p.y - last.y))
            drag = .pan(p, right: false)
        case .rotate(let last):
            rotate(dx: p.x - last.x, dy: p.y - last.y)
            if last != p { drag = .rotate(p); rotated = true }
        case .move(let start, let base, let positions, _):
            guard p.distance(to: start) >= 2 || moved else { return }
            moved = true
            let delta = p.vec - start.vec
            let original = base.scenes[base.current]
            guard original.id == scene.id else { return }
            var objects = original.objects
            let shift = freeShift(original, positions, delta: delta)
            for i in objects.indices {
                guard let q = positions[objects[i].id] else { continue }
                let target = CGPoint(view.project(q, in: viewSize).point.vec + delta)
                if let def = movedDefinition(objects[i].definition, from: q, to: target, delta: delta, shift: shift) {
                    objects[i].definition = def
                }
            }
            updateScene { $0.objects = objects }
        case .place: refreshSnap(); canvasChanged.send()
        case .extrude, .patch: canvasChanged.send()
        case nil: break
        }
    }

    /// 自由点和立体一起平移多少：只对一个代表（离鼠标最近的）算吸附，其余跟着走，形状不变
    private func freeShift(_ scene: SpaceScene, _ positions: [UUID: Vec3], delta: Vec2) -> Vec3? {
        let free = scene.objects.filter { o in
            guard positions[o.id] != nil else { return false }
            switch o.definition { case .point, .solid, .planePatch: return true; default: return false }
        }
        guard case .move(let start, _, _, _) = drag,
              let lead = free.min(by: { view.project(positions[$0.id]!, in: viewSize).point.distance(to: start)
                                      < view.project(positions[$1.id]!, in: viewSize).point.distance(to: start) }) else {
            return nil
        }
        let q = positions[lead.id]!, moving = followers(of: Set(positions.keys))
        let p = CGPoint(view.project(q, in: viewSize).point.vec + delta)
        var snap: Snap
        if dragShift {
            let dy = view.project(q + .unitZ, in: viewSize).point.y - view.project(q, in: viewSize).point.y
            let t = abs(dy) > 1e-6 ? view.nearestParameter(p, in: viewSize, p: q, d: .unitZ, kind: .line) : nil
            snap = snapHeight(q + .unitZ * (t ?? delta.y / view.scale), excluding: moving)
            if case .point = lead.definition, abs(snap.point.z) > 1e-9 {
                // 离开 xOy 平面：画出垂线，看得出点在哪里的上方
                snap.guides.append(Self.guide(Vec3(q.x, q.y, 0), snap.point))
            }
            snap.hint = snap.hint ?? "高度 \(AxesLayoutFormat.format(snap.point.z, decimals: 2))"
        } else {
            guard let dest = view.unproject(p, in: viewSize, onPlane: q) else { return nil }
            if case .solid(var spec) = lead.definition {
                spec.origin = q
                snap = snapSolid(spec, to: dest, excluding: moving)
            } else { snap = snapFree(dest, excluding: moving) }
        }
        show(snap)
        return snap.point - q
    }

    private func movedDefinition(_ def: SpaceDefinition, from q: Vec3, to p: CGPoint, delta: Vec2, shift: Vec3?) -> SpaceDefinition? {
        func attached(_ h: Hit) -> SpaceDefinition? {
            guard let a = attachment(to: h, at: p) else { return nil }
            let s = snapAttachment(a, at: p)
            show(Snap(point: q, hint: s.hint, distance: s.definition == a ? nil : 0))
            return s.definition
        }
        switch def {
        case .pointOnLine(let id, _), .pointOnPlane(let id, _, _):
            return attached(Hit(id: id))
        case .pointOnSolid(let id, let on):
            guard case .solid(let mesh) = geometry[id] else { return nil }
            switch on {
            case .edge(let i, _):
                guard mesh.edges.indices.contains(i) else { return nil }
                return attached(Hit(id: id, edge: mesh.edges[i]))
            case .face(let i, _, _):
                // 曲面上的网格只用于求参数，跨网格拖动不能被细分边卡住。
                if mesh.surface != nil, mesh.faces.indices.contains(i), mesh.faces[i].count <= 4,
                   let j = hit(p, kinds: [.solid], solid: id)?.face, mesh.faces[j].count <= 4 {
                    return attached(Hit(id: id, face: j))
                }
                return attached(Hit(id: id, face: i))
            }
        case .text(let x, let y): return .text(x: x + delta.x, y: y + delta.y)
        default: break
        }
        guard let shift else { return nil }
        if case .solid(var s) = def { s.origin = q + shift; return .solid(s) }
        if case .planePatch(var s) = def { s.center = q + shift; return .planePatch(s) }
        guard case .point(let x, let y, let z) = def else { return nil }
        let dest = q + shift
        return dragShift ? .point(x: x, y: y, z: Self.number(dest.z)) : .point(x: Self.number(dest.x), y: Self.number(dest.y), z: z)
    }

    func mouseUp(at p: CGPoint) {
        defer { drag = nil; moved = false; rotated = false; show(nil); canvasChanged.send() }
        switch drag {
        case .place(let start):
            let raised = raisedInput(from: start, to: p)
            drag = nil
            toolClick(at: start, using: raised)
        case .patch(let start):
            let s = patch(from: start, to: p)
            drag = nil
            if let s { insertPatch(s) }
        case .pan(_, true): stepBack()
        case .rotate where !rotated: selection = []
        case .move(_, let base, _, let toggle):
            if moved { registerUndo(from: base, action: "移动") }
            else if let toggle { selection.remove(toggle) }
        case .extrude(let id, let start):
            if abs(p.y - start.y) > 2 { extrude(id, height: (p.y - start.y) / view.scale) }
            else { activeSheet = .extrude(polygon: id) }
        default: break
        }
    }

    func mouseMoved(to p: CGPoint?) {
        mouseScreen = p
        let next = p.flatMap { hitTest($0) }
        if next != hover { hover = next }
        refreshSnap()
        if tool != .select { canvasChanged.send() }
    }
}
