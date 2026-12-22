import Foundation
import GeoKernel

/// 拖动时保住图形里的关系：垂足、交点能直接拖并留在平面里；坐标写成公式的点只在能动的方向上动；平面拖角改大小
extension SpaceEditorModel {
    /// 坐标里写成数的几项（x、y、z 对应 0、1、2）；写成公式、滑块的不动
    static func numericAxes(_ d: SpaceDefinition) -> [Int] {
        guard case .point(let x, let y, let z) = d else { return [] }
        return [x, y, z].enumerated().filter { Double($0.element) != nil }.map(\.offset)
    }

    /// 自己依赖的全部对象（不含自己）
    func ancestors(of id: UUID) -> Set<UUID> {
        var out = Set<UUID>(), work = [id]
        while let x = work.popLast() {
            guard let o = object(x) else { continue }
            for p in o.parents(in: scene, includeLabel: false) where out.insert(p).inserted { work.append(p) }
        }
        return out
    }

    /// 三个坐标全是公式的点（平行四边形的第四个顶点）：拖它等于拖它跟着的那个点
    func driver(of id: UUID) -> UUID? {
        guard let o = object(id), case .point = o.definition, Self.numericAxes(o.definition).isEmpty else { return nil }
        let parents = o.parents(in: scene, includeLabel: false).filter { object($0)?.definition.kind == .point }
        let above = parents.reduce(into: Set<UUID>()) { $0.formUnion(ancestors(of: $1)) }
        let top = parents.filter { !above.contains($0) }
        return top.count == 1 ? top.first : nil
    }

    /// 能不能拖
    func isDraggable(_ o: SpaceObject) -> Bool {
        guard !o.locked else { return false }
        switch o.definition {
        case .point: return !Self.numericAxes(o.definition).isEmpty || driver(of: o.id) != nil
        case .pointOnLine, .pointOnPlane, .pointOnSolid, .pointOnSurface, .pointOnCurve: return true
        case .foot, .intersectLinePlane: return !freeSources(o.definition).isEmpty
        default: return false
        }
    }

    /// 指着或选中一条线、一个面时，显出它上面没画圆点、但能拖的端点
    var handles: Set<UUID> {
        guard tool == .select else { return [] }
        var ids = selection
        if let hover { ids.insert(hover) }
        for _ in 0..<2 { for id in ids { ids.formUnion(object(id)?.definition.dependencies ?? []) } }
        return ids.filter { id in object(id).map { !$0.hidden && !$0.style.showDot && isDraggable($0) } ?? false }
    }

    /// 面上离鼠标最近的点：画出来的面停在边上，隐藏的辅助平面没有边
    func surfacePoint(_ id: UUID, at p: CGPoint) -> Vec3? {
        guard let o = object(id), let g = geometry[id] else { return nil }
        if o.hidden, case .plane(let a, let n, _, _) = g { return view.unproject(p, in: viewSize, onPlane: a, normal: n) }
        return view.closestPoint(p, in: viewSize, outline: scene.outline(of: o, geometry))
    }

    // MARK: 垂足、线面交点

    /// 决定垂足、交点位置的自由点（不含平面自己的）
    private func freeSources(_ d: SpaceDefinition) -> [UUID] {
        let source: UUID, target: UUID
        switch d {
        case .foot(let p, let t): (source, target) = (p, t)
        case .intersectLinePlane(let l, let t): (source, target) = (l, t)
        default: return []
        }
        let fixed = ancestors(of: target).union([target])
        let all = ancestors(of: source).union([source]).subtracting(fixed)
        // 源头上还有附着在别处的点时，平移不了
        for id in all {
            guard let o = object(id) else { continue }
            switch o.definition {
            case .point where Self.numericAxes(o.definition).count < 3 || o.locked: return []
            case .pointOnLine, .pointOnPlane, .pointOnSolid, .pointOnSurface, .pointOnCurve, .hitPoint, .solidVertex, .solid: return []
            default: break
            }
        }
        return all.filter { if case .point? = object($0)?.definition { return true }; return false }
    }

    /// 拖垂足、线面交点：它沿平面（或线）走，决定它的点一起平移
    func dragFoot(_ id: UUID, by delta: Vec2, in original: SpaceScene) -> [SpaceObject]? {
        guard let o = original.objects.first(where: { $0.id == id }), !o.locked else { return nil }
        let target: UUID
        switch o.definition {
        case .foot(_, let t), .intersectLinePlane(_, let t): target = t
        default: return nil
        }
        let sources = Set(freeSources(o.definition))
        guard !sources.isEmpty else { return nil }
        let before = SpaceSolver.solve(original)
        guard let q = before[id]?.asPoint else { return nil }
        let p = CGPoint(view.project(q, in: viewSize).point.vec + delta)
        guard let a = attachment(to: Hit(id: target), at: p) else { return nil }
        let s = snapAttachment(a, at: p), g = geometry
        guard let dest = SpaceSolver.construct(s.definition, { g[$0] ?? .undefined }).asPoint else { return nil }
        show(Snap(point: dest, hint: s.hint, distance: s.definition == a ? nil : 0))
        var objects = original.objects
        for i in objects.indices where sources.contains(objects[i].id) {
            guard let from = before[objects[i].id]?.asPoint else { continue }
            let to = from + (dest - q)
            objects[i].definition = .point(x: Self.number(to.x), y: Self.number(to.y), z: Self.number(to.z))
        }
        return objects
    }

    /// 平移自由点时，让本来落在平面里的垂足、交点留在平面里
    func keepingFeet(_ shift: Vec3, moving: Set<UUID>, in original: SpaceScene) -> Vec3 {
        guard !snapPaused else { return shift }
        let feet = original.objects.filter { if case .foot = $0.definition { return true }; if case .intersectLinePlane = $0.definition { return true }; return false }
        guard !feet.isEmpty else { return shift }
        let g = SpaceSolver.solve(original)
        var shift = shift
        for f in feet {
            let target: UUID, along: Vec3
            switch f.definition {
            case .foot(let p, let t):
                guard moving.contains(p), case .plane(_, let n, _, _)? = g[t] else { continue }
                (target, along) = (t, n)
            case .intersectLinePlane(let l, let t):
                guard let line = original.objects.first(where: { $0.id == l }), !line.definition.dependencies.isEmpty,
                      line.definition.dependencies.allSatisfy(moving.contains), case .line(_, let d, _)? = g[l] else { continue }
                (target, along) = (t, d)
            default: continue
            }
            guard !moving.contains(target), let host = original.objects.first(where: { $0.id == target }), !host.hidden,
                  case .planePatch(let patch) = host.definition, case .plane(let c, let n, let u, let v)? = g[target],
                  let q = g[f.id]?.asPoint, abs(along.dot(n)) > 1e-9 else { continue }
            let a = (q - c).dot(u), b = (q - c).dot(v), w = patch.depth / 2, h = patch.width / 2
            guard abs(a) <= w + 1e-6, abs(b) <= h + 1e-6 else { continue }
            let d = shift - along * (shift.dot(n) / along.dot(n))
            let a1 = a + d.dot(u), b1 = b + d.dot(v)
            let fix = u * (min(w, max(-w, a1)) - a1) + v * (min(h, max(-h, b1)) - b1)
            // 只在允许动的方向上修：平常不动高度，按住 ⇧ 只动高度
            guard dragShift ? hypot(fix.x, fix.y) < 1e-9 : abs(fix.z) < 1e-9 else { continue }
            shift = shift + fix
        }
        return shift
    }

    // MARK: 坐标里有公式的点

    /// 只改写成数的坐标：剩一个方向就沿它走，剩两个就在那个面里走
    func movedAlongFreeAxes(_ o: SpaceObject, from q: Vec3, to p: CGPoint) -> SpaceDefinition? {
        guard case .point(let x, let y, let z) = o.definition else { return nil }
        var free = Self.numericAxes(o.definition)
        if dragShift, free.contains(2) { free = [2] }
        let axes = [Vec3.unitX, .unitY, .unitZ]
        var snap: Snap
        switch free.count {
        case 1:
            guard let t = view.nearestParameter(p, in: viewSize, p: q, d: axes[free[0]], kind: .line) else { return nil }
            snap = Snap(point: q + axes[free[0]] * t)
            if free == [2] {
                snap = snapHeight(snap.point, excluding: followers(of: [o.id]))
                snap.hint = snap.hint ?? "高度 \(AxesLayoutFormat.format(snap.point.z, decimals: 2))"
            }
        case 2:
            guard let k = (0..<3).first(where: { !free.contains($0) }),
                  let dest = view.unproject(p, in: viewSize, onPlane: q, normal: axes[k]) else { return nil }
            snap = free == [0, 1] ? snapFree(dest, excluding: followers(of: [o.id])) : Snap(point: dest)
        default: return nil
        }
        show(snap)
        let s = snap.point
        return .point(x: free.contains(0) ? Self.number(s.x) : x, y: free.contains(1) ? Self.number(s.y) : y, z: free.contains(2) ? Self.number(s.z) : z)
    }

    // MARK: 平面拖角改大小

    /// 鼠标在平面的哪个角上
    func patchCorner(_ id: UUID, at p: CGPoint) -> Int? {
        guard tool == .select, let o = object(id), !o.locked, case .planePatch(let s) = o.definition else { return nil }
        let d = s.corners.map { view.project($0, in: viewSize).point.distance(to: p) }
        guard let i = d.indices.min(by: { d[$0] < d[$1] }), d[i] <= 9 else { return nil }
        return i
    }

    /// 对角不动；平面里的点、垂足不会被甩到外面，它们的位置也不变
    func resizePatch(_ id: UUID, corner i: Int, to p: CGPoint, in original: SpaceScene) -> [SpaceObject]? {
        guard let k = original.objects.firstIndex(where: { $0.id == id }), case .planePatch(var s) = original.objects[k].definition,
              case .plane(let c, let n, let u, let v) = SpaceSolver.construct(.planePatch(s), { _ in .undefined }),
              let q = view.unproject(p, in: viewSize, onPlane: c, normal: n) else { return nil }
        let g = SpaceSolver.solve(original)
        var inside: [Vec2] = []
        for o in original.objects {
            switch o.definition {
            case .pointOnPlane(id, _, _), .foot(_, id), .intersectLinePlane(_, id):
                guard let x = g[o.id]?.asPoint else { continue }
                let r = Vec2((x - c).dot(u), (x - c).dot(v))
                if abs(r.x) <= s.depth / 2 + 1e-6, abs(r.y) <= s.width / 2 + 1e-6 { inside.append(r) }
            default: break
            }
        }
        func side(_ positive: Bool, _ half: Double, _ to: Double, _ kept: [Double]) -> (lo: Double, hi: Double) {
            let fixed = positive ? -half : half
            var size = max(0.5, positive ? to - fixed : fixed - to)
            for t in kept { size = max(size, abs(t - fixed)) }
            if !snapPaused { size = (size * 10).rounded(.up) / 10 }
            return positive ? (fixed, fixed + size) : (fixed - size, fixed)
        }
        let a = side(i == 1 || i == 2, s.depth / 2, (q - c).dot(u), inside.map(\.x))
        let b = side(i >= 2, s.width / 2, (q - c).dot(v), inside.map(\.y))
        let move = Vec2((a.lo + a.hi) / 2, (b.lo + b.hi) / 2)
        s.center = c + u * move.x + v * move.y
        s.depth = a.hi - a.lo
        s.width = b.hi - b.lo
        var objects = original.objects
        objects[k].definition = .planePatch(s)
        for j in objects.indices {
            if case .pointOnPlane(id, let x, let y) = objects[j].definition {
                objects[j].definition = .pointOnPlane(plane: id, u: x - move.x, v: y - move.y)
            }
        }
        status.smartHint = "长 \(AxesLayoutFormat.format(s.width, decimals: 1))，宽 \(AxesLayoutFormat.format(s.depth, decimals: 1))"
        return objects
    }
}
