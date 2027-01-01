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
    /// 作图工具的范围比选择大一些，容易指中
    func hit(_ p: CGPoint, kinds: Set<ObjectKind>? = nil, solid: UUID? = nil, excluding: Set<UUID> = []) -> Hit? {
        let frame = plan, g = geometry, tolerance = tool == .select ? 6.0 : 9.0
        func accepts(_ kind: ObjectKind) -> Bool { kinds?.contains(kind) ?? true }
        if accepts(.point), let dot = frame.points.filter({ $0.position.distance(to: p) <= tolerance && !excluding.contains($0.id) })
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
            case .surface: return .function
            case .curve: return .locus
            case .frame: return .axes
            default: return .polygon
            }
        }
        var near: [ObjectKind: (distance: Double, hit: Hit)] = [:]
        // 外接球、补成的长方体是透明的：指在它的线上才算，面不算，不然会挡住里面的图形
        let clear = Set(scene.objects.lazy.filter { $0.definition.isAuxiliarySolid }.map(\.id))
        var outline: (distance: Double, id: UUID)?
        for line in frame.lines {
            guard let id = line.id, solid == nil || solid == id, !excluding.contains(id) else { continue }
            let k = kind(id)
            guard accepts(k) else { continue }
            for part in line.segments {
                let d = LineGeom(p: part.a.vec, q: part.b.vec, kind: .segment).distance(to: p.vec)
                // 屏幕上靠得很近时，看得见的线优先于后面被挡住的
                let cost = d + (part.visible ? 0 : 4)
                guard d <= tolerance, cost < (near[k]?.distance ?? .infinity) else { continue }
                var h = Hit(id: id)
                if case .edge(let edge) = line.source { h.edge = edge }
                else if clear.contains(id) {
                    if cost < outline?.distance ?? .infinity { outline = (cost, id) }
                    continue
                }
                near[k] = (cost, h)
            }
        }
        if let angle = near[.angle], angle.distance < near[.line]?.distance ?? .infinity { return angle.hit }
        if let line = near[.line] { return line.hit }
        if let axes = near[.axes] { return axes.hit }
        if let curve = near[.locus] { return curve.hit }
        // 曲面和平面混在一起时按前后，指着谁就是谁
        if accepts(.function), near[.polygon] == nil, solid == nil {
            if let f = frame.faces.last(where: { f in
                let k = kind(f.id)
                return (k == .function || (k == .polygon && accepts(k))) && !excluding.contains(f.id) && GeoMath.polygonContains(f.points.map(\.vec), p.vec)
            }), kind(f.id) == .function { return Hit(id: f.id, face: f.index) }
            if let h = near[.function]?.hit { return h }
        }
        for k in [ObjectKind.polygon, .solid] where accepts(k) {
            if let h = near[k]?.hit, k == .polygon || h.edge != nil { return h }
            if k == .solid, let outline { return Hit(id: outline.id) }
            var best: (distance: Double, hit: Hit)?
            for f in frame.faces.reversed() where kind(f.id) == k && !clear.contains(f.id) && (solid == nil || solid == f.id) && !excluding.contains(f.id) {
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
            // 只在画出来的这块面里：拖到外面就停在边上
            guard let q = surfacePoint(id, at: p),
                  case .plane(let a, _, let u, let v) = g.supportingPlane else { return nil }
            return .pointOnPlane(plane: id, u: (q - a).dot(u), v: (q - a).dot(v))
        case .surface(let s):
            guard let q = surfaceParameters(s, at: p) else { return nil }
            return .pointOnSurface(surface: id, u: q.u, v: q.v)
        case .curve(let c):
            guard let t = c.nearest({ Double(self.view.project($0, in: self.viewSize).point.distance(to: p)) }) else { return nil }
            return .pointOnCurve(curve: id, t: t)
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
        /// 拖平面的角改大小
        case corner(UUID, Int, base: SpaceBoard)
    }

    var isDragging: Bool { drag != nil }
    var changingContinuously: Bool { drag != nil }

    func mouseDown(at p: CGPoint, clickCount: Int = 1, shift: Bool = false, command: Bool = false,
                   panning: Bool = false, right: Bool = false) {
        mouseScreen = p
        status.message = nil
        drag = nil
        pressing = true
        dragShift = shift
        if panning || right { drag = .pan(p, right: right); return }
        if tool != .select { stopMotion() }
        if tool == .planePatch { drag = .patch(p); return }
        if canRaise { drag = .place(p); refreshSnap(); return }
        guard tool == .select else { toolClick(at: p); return }
        guard let id = hitTest(p) else { drag = .rotate(p); return }
        if clickCount >= 2 {
            pressing = false
            selection = [id]
            switch object(id)?.definition {
            case .surface, .curve: activeSheet = .surface(edit: id)
            default: editRequest = LabelEditRequest(target: .object(id))
            }
            return
        }
        let multi = shift || command
        let toggle = multi && selection.contains(id)
        if multi { selection.insert(id) }
        else if !selection.contains(id) { selection = [id] }
        if !multi, let i = patchCorner(id, at: p) {
            selection = [id]
            drag = .corner(id, i, base: board)
            return
        }
        stopMotion()
        drag = .move(start: p, base: board, positions: movablePositions(), toggle: toggle ? id : nil)
    }

    /// 拖线、面时移动它们的控制点，共用的端点只移动一次。
    private func movablePositions() -> [UUID: Vec3] {
        var result: [UUID: Vec3] = [:], visited = Set<UUID>()
        let g = geometry
        func add(_ id: UUID) {
            guard visited.insert(id).inserted, let o = object(id), !o.locked else { return }
            switch o.definition {
            case .point:
                if let d = driver(of: id) { add(d) } else { result[id] = g[id]?.asPoint }
            case .pointOnLine, .pointOnPlane, .pointOnSolid, .pointOnSurface, .pointOnCurve:
                result[id] = g[id]?.asPoint
            case .solid(let s):
                if let c = s.center { add(c) } else { result[id] = s.origin }
            case .planePatch(let s):
                result[id] = s.center
                // 平面上的图形跟着平面走：决定垂足、交点的自由点也一起平移
                for child in followers(of: [id]) where child != id {
                    for x in ancestors(of: child) { if case .point? = object(x)?.definition { add(x) } }
                }
            case .text(let x, let y): result[id] = Vec3(x, y, 0)
            case .line, .segment, .vector, .ray, .polygon, .plane3, .prismFrom, .pyramidFrom,
                 .circumsphere, .insphere, .completion:
                for parent in o.definition.dependencies { add(parent) }
            default: break
            }
        }
        for id in selection { add(id) }
        // 附着在别的对象上的点，那个对象自己会动时不用再拖一遍
        let keys = Set(result.keys)
        return result.filter { id, _ in
            switch object(id)?.definition {
            case .pointOnLine, .pointOnPlane, .pointOnSolid, .pointOnSurface, .pointOnCurve: return ancestors(of: id).isDisjoint(with: keys)
            default: return true
            }
        }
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
            if selection.count == 1, let id = selection.first, let objects = dragFoot(id, by: delta, in: original) {
                updateScene { $0.objects = objects }
                return
            }
            var objects = original.objects
            let shift = freeShift(original, positions, delta: delta)
            for i in objects.indices {
                guard let q = positions[objects[i].id] else { continue }
                let target = CGPoint(view.project(q, in: viewSize).point.vec + delta)
                if positions.count == 1, case .point = objects[i].definition, Self.numericAxes(objects[i].definition).count < 3 {
                    if let def = movedAlongFreeAxes(objects[i], from: q, to: target) { objects[i].definition = def }
                } else if positions.count == 1, let def = magnetDefinition(objects[i], from: q, to: target, shift: shift) {
                    objects[i].definition = def
                } else if let def = movedDefinition(objects[i].definition, from: q, to: target, delta: delta, shift: shift) {
                    objects[i].definition = def
                }
            }
            updateScene { $0.objects = objects }
        case .place: refreshSnap(); canvasChanged.send()
        case .corner(let id, let i, let base):
            let original = base.scenes[base.current]
            guard original.id == scene.id, let objects = resizePatch(id, corner: i, to: p, in: original) else { return }
            moved = true
            updateScene { $0.objects = objects }
        case .extrude, .patch: canvasChanged.send()
        case nil: break
        }
    }

    /// 单独拖一个点时的强吸附：按住方向键沿平行、垂直方向；自由点靠近线、棱，或本来就在某个面所在的平面上时附着上去
    private func magnetDefinition(_ o: SpaceObject, from q: Vec3, to p: CGPoint, shift: Vec3?) -> SpaceDefinition? {
        guard !dragShift, !snapPaused else { return nil }
        let moving = followers(of: [o.id])
        // 这个点是哪条线的端点：另一头当起点
        if directionKeyDown {
            let g = geometry
            for line in scene.objects where !line.hidden {
                let other: UUID
                switch line.definition {
                case .segment(let a, let b), .line(let a, let b), .ray(let a, let b), .vector(let a, let b):
                    guard a == o.id || b == o.id else { continue }
                    other = a == o.id ? b : a
                default: continue
                }
                guard let a = g[other]?.asPoint else { continue }
                switch o.definition {
                case .point(let x, let y, let z) where Double(x) != nil && Double(y) != nil && Double(z) != nil:
                    if let s = direction(from: a, at: p, excluding: moving) {
                        show(s.snap)
                        let c = s.snap.point
                        return .point(x: Self.number(c.x), y: Self.number(c.y), z: Self.number(c.z))
                    }
                case .pointOnPlane(let id, _, _):
                    guard case .plane(let base, let n, let u, let v)? = g[id]?.supportingPlane, let host = object(id),
                          let s = direction(from: a, at: p, excluding: moving, allow: { abs($0.unitOrZero.dot(n)) < 1e-9 && abs((a - base).dot(n)) < 1e-6 }) else { continue }
                    let c = s.snap.point
                    guard view.closestPoint(view.project(c, in: viewSize).point, in: viewSize, outline: scene.outline(of: host, g))
                        .map({ $0.distance(to: c) < 1e-6 }) == true else { continue }
                    show(s.snap)
                    return .pointOnPlane(plane: id, u: (c - base).dot(u), v: (c - base).dot(v))
                default: break
                }
            }
        }
        guard prefs.snapAttach, case .point(let x, let y, let z) = o.definition,
              Double(x) != nil, Double(y) != nil, Double(z) != nil else { return nil }
        // 线、棱
        if let h = hit(p, kinds: [.line, .solid], excluding: moving), h.edge != nil || geometry[h.id].map({ if case .line = $0 { return true }; return false }) == true,
           let a = attachment(to: h, at: p, snapVertex: true) {
            let s = snapAttachment(a, at: p), g = geometry
            show(Snap(point: SpaceSolver.construct(s.definition) { g[$0] ?? .undefined }.asPoint ?? q, hint: s.hint ?? "附在\(h.edge == nil ? "线" : "棱")上", distance: 0))
            return s.definition
        }
        // 面：点正好落在这块面上
        if let shift, let h = hit(p, kinds: [.polygon], excluding: moving), let host = object(h.id) {
            let dest = q + shift, g = geometry
            if case .plane(let base, let n, _, _)? = g[h.id]?.supportingPlane, abs((dest - base).dot(n)) < 1e-6,
               let a = attachment(to: h, at: view.project(dest, in: viewSize).point) {
                show(Snap(point: dest, hint: "附在\(host.label.text == nil ? "面" : "平面")上", distance: 0))
                return a
            }
        }
        return nil
    }

    /// 自由点和立体一起平移多少：只对一个代表（离鼠标最近的）算吸附，其余跟着走，形状不变
    private func freeShift(_ scene: SpaceScene, _ positions: [UUID: Vec3], delta: Vec2) -> Vec3? {
        let free = scene.objects.filter { o in
            guard positions[o.id] != nil else { return false }
            switch o.definition {
            case .point: return Self.numericAxes(o.definition).count == 3
            case .solid, .planePatch: return true
            default: return false
            }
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
        let shift = keepingFeet(snap.point - q, moving: Set(positions.keys), in: scene)
        if (q + shift).distance(to: snap.point) > 1e-9 { snap = Snap(point: q + shift, hint: "垂足到平面的边了") }
        show(snap)
        return shift
    }

    private func movedDefinition(_ def: SpaceDefinition, from q: Vec3, to p: CGPoint, delta: Vec2, shift: Vec3?) -> SpaceDefinition? {
        func attached(_ h: Hit) -> SpaceDefinition? {
            guard let a = attachment(to: h, at: p) else { return nil }
            let s = snapAttachment(a, at: p)
            let g = geometry, at = SpaceSolver.construct(s.definition) { g[$0] ?? .undefined }.asPoint
            show(Snap(point: at ?? q, hint: s.hint, distance: s.definition == a ? nil : 0))
            return s.definition
        }
        switch def {
        case .pointOnLine(let id, _), .pointOnPlane(let id, _, _), .pointOnSurface(let id, _, _), .pointOnCurve(let id, _):
            // 按住暂停键拖：从线、面上拿下来，变回自由点
            if snapPaused, let free = view.unproject(p, in: viewSize, onPlane: q) {
                show(Snap(point: free, hint: "已脱离，变成自由点"))
                return .point(x: Self.number(free.x), y: Self.number(free.y), z: Self.number(free.z))
            }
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
        // 写成公式的坐标自己会跟着变，不改
        let free = Self.numericAxes(def)
        if dragShift { return free.contains(2) ? .point(x: x, y: y, z: Self.number(dest.z)) : nil }
        return .point(x: free.contains(0) ? Self.number(dest.x) : x, y: free.contains(1) ? Self.number(dest.y) : y, z: z)
    }

    func mouseUp(at p: CGPoint) {
        defer { pressing = false; drag = nil; moved = false; rotated = false; show(nil); canvasChanged.send(); refreshPanels() }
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
        case .corner(_, _, let base):
            if moved { registerUndo(from: base, action: "平面大小") }
            status.smartHint = nil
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
