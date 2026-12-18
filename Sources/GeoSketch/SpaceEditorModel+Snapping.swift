import AppKit
import GeoKernel

/// 三维画板的吸附。开关、范围、暂停键和二维画板共用同一份设置；距离都按屏幕像素算
extension SpaceEditorModel {
    struct Snap {
        var point: Vec3
        /// 状态栏的提示，例如“棱的中点”
        var hint: String?
        /// 与别的点对齐时的参考线
        var guides: [SpaceGeometry] = []
        /// 离鼠标的距离；nil 表示没有吸附
        var distance: Double?
    }

    var prefs: AppSettings { settings.value }
    var snapPaused: Bool { modifiers.contains(prefs.spacePauseKey.flag) }

    private func screen(_ q: Vec3) -> CGPoint { view.project(q, in: viewSize).point }
    private func gap(_ q: Vec3, _ p: CGPoint) -> Double { Double(screen(q).distance(to: p)) }
    static func guide(_ a: Vec3, _ b: Vec3) -> SpaceGeometry { .line(p: a, d: b - a, kind: .segment) }

    /// 能对齐的位置：看得见的点，和多面体的顶点
    private func anchors(excluding: Set<UUID>) -> [(name: String?, point: Vec3)] {
        let g = geometry
        var result: [(String?, Vec3)] = []
        for o in scene.objects where !o.hidden && !excluding.contains(o.id) {
            switch g[o.id] ?? .undefined {
            case .point(let q): result.append((o.name, q))
            case .solid(let m) where m.surface == nil: result += m.vertices.map { (nil, $0) }
            default: break
            }
        }
        return result
    }

    // MARK: 自由点（水平面上）

    /// q 在水平面 z = q.z 上。依次试：别的点的正上 / 正下方、网格交点、坐标轴和对齐（x、y 各自独立）
    func snapFree(_ q: Vec3, excluding: Set<UUID> = []) -> Snap {
        var r = Snap(point: q)
        guard !snapPaused else { return r }
        let p = screen(q), k = prefs.snapStrength
        let unitX = gap(q + .unitX, p), unitY = gap(q + .unitY, p)      // 一个单位在屏幕上多长
        guard unitX > 1, unitY > 1 else { return r }
        let others = prefs.snapAlign ? anchors(excluding: excluding) : []

        if let a = others.map({ ($0, gap(Vec3($0.point.x, $0.point.y, q.z), p)) }).filter({ $0.1 <= 8 * k }).min(by: { $0.1 < $1.1 }) {
            r.point = Vec3(a.0.point.x, a.0.point.y, q.z)
            r.distance = a.1
            let dz = q.z - a.0.point.z
            if abs(dz) > 1e-9 {
                r.guides = [Self.guide(a.0.point, r.point)]
                r.hint = "在\(a.0.name.map { " \($0) " } ?? "顶点")的正\(dz > 0 ? "上" : "下")方"
            }
            return r
        }
        let step = scene.axes.tickStep
        let grid = scene.axes.showGrid && prefs.snapGrid && step > 1e-6
        if grid {
            let node = Vec3((q.x / step).rounded() * step, (q.y / step).rounded() * step, q.z), d = gap(node, p)
            // 斜二测里纵深方向的格子很窄，范围不超过格子的三分之一，格子中间仍然放得下点
            if d <= min(12 * k, step * min(unitX, unitY) * 0.35) {
                r.point = node
                r.distance = d
                return r
            }
        }
        typealias Candidate = (value: Double, tolerance: Double, from: Vec3?)
        func best(_ v: Double, _ unit: Double, _ list: [Candidate]) -> Candidate? {
            list.filter { abs($0.value - v) * unit <= $0.tolerance * k }.min { abs($0.value - v) < abs($1.value - v) }
        }
        let axes = scene.axes.showAxes && prefs.snapAxes && abs(q.z) < 1e-9
        var xs: [Candidate] = others.map { ($0.point.x, 6, $0.point) }, ys: [Candidate] = others.map { ($0.point.y, 6, $0.point) }
        if axes { xs.append((0, 7, nil)); ys.append((0, 7, nil)) }
        if grid {
            let w = min(5, step * min(unitX, unitY) * 0.2)
            xs.append(((q.x / step).rounded() * step, w, nil))
            ys.append(((q.y / step).rounded() * step, w, nil))
        }
        let x = best(q.x, unitX, xs), y = best(q.y, unitY, ys)
        guard x != nil || y != nil else { return r }
        r.point = Vec3(x?.value ?? q.x, y?.value ?? q.y, q.z)
        r.distance = gap(r.point, p)
        for from in [x?.from, y?.from].compactMap({ $0 }) { r.guides.append(Self.guide(from, r.point)) }
        if axes, r.point.length > 1e-9 {
            if r.point.y == 0 { r.hint = "在 x 轴上" } else if r.point.x == 0 { r.hint = "在 y 轴上" }
        }
        return r
    }

    /// 竖直移动时的高度：整格、别的点的高度
    func snapHeight(_ q: Vec3, excluding: Set<UUID> = []) -> Snap {
        var r = Snap(point: q)
        guard !snapPaused else { return r }
        let unit = gap(q + .unitZ, screen(q)), k = prefs.snapStrength, step = scene.axes.tickStep
        guard unit > 1 else { return r }
        var list: [(z: Double, from: Vec3?, name: String?)] = []
        if prefs.snapAlign { list += anchors(excluding: excluding).map { ($0.point.z, $0.point, $0.name) } }
        if prefs.snapGrid, step > 1e-6 { list.append(((q.z / step).rounded() * step, nil, nil)) }
        guard let best = list.filter({ abs($0.z - q.z) * unit <= 7 * k }).min(by: { abs($0.z - q.z) < abs($1.z - q.z) }) else { return r }
        r.point.z = best.z
        r.distance = abs(best.z - q.z) * unit
        if let from = best.from, abs(best.z) > 1e-9 {
            r.guides = [Self.guide(from, r.point)]
            r.hint = "和\(best.name.map { " \($0) " } ?? "顶点")一样高"
        }
        return r
    }

    /// 单击的位置在 z 轴上：放在轴上而不是它后面的 xOy 平面上
    func snapToZAxis(_ p: CGPoint) -> Snap? {
        guard !snapPaused, prefs.snapAxes, scene.axes.showAxes else { return nil }
        let range = scene.axesRange(geometry), k = prefs.snapStrength
        guard let t = view.nearestParameter(p, in: viewSize, p: .zero, d: .unitZ, kind: .line), t >= range.min.z, t <= range.max.z else { return nil }
        var q = Vec3.unitZ * t
        let d = gap(q, p)
        // 原点附近留给 xOy 平面上的点；z 轴正对屏幕（俯视）时也不吸
        guard d <= 6 * k, gap(q, screen(.zero)) > 10, gap(.unitZ, screen(.zero)) > 4 else { return nil }
        let step = scene.axes.tickStep
        if prefs.snapGrid, step > 1e-6 {
            let z = (t / step).rounded() * step
            if gap(.unitZ * z, p) <= 10 * k { q = .unitZ * z }
        }
        return Snap(point: q, hint: "在 z 轴上", distance: gap(q, p))
    }

    // MARK: 线上、面上的点

    /// 线、棱：中点、三等分点、整格；面：中心、中线、整数坐标的格点
    func snapAttachment(_ def: SpaceDefinition, at p: CGPoint) -> (definition: SpaceDefinition, hint: String?) {
        guard !snapPaused, prefs.snapAttach else { return (def, nil) }
        let k = prefs.snapStrength
        func ratio(_ t: Double, _ a: Vec3, _ d: Vec3) -> (t: Double, hint: String?) {
            let marks: [(Double, Double, String?)] = [(0, 8, nil), (1, 8, nil), (0.5, 8, "中点"), (1.0 / 3, 6, "三等分点"), (2.0 / 3, 6, "三等分点")]
            // 线在屏幕上很短时，三等分点会把整条线占满
            let long = gap(a + d, screen(a)) > 60
            let best = marks.filter { (long || $0.2 != "三等分点") && gap(a + d * $0.0, p) <= $0.1 * k }
                .min { gap(a + d * $0.0, p) < gap(a + d * $1.0, p) }
            if let best { return (best.0, best.2) }
            // 整格：线上某个坐标是整格的位置
            let step = scene.axes.tickStep, q = a + d * t
            guard prefs.snapGrid, step > 1e-6, d.length > 1e-9 else { return (t, nil) }
            var nodes: [Double] = []
            for axis in [Vec3.unitX, .unitY, .unitZ] where abs(d.dot(axis)) > 1e-9 {
                let whole = (q.dot(axis) / step).rounded() * step
                let s = (whole - a.dot(axis)) / d.dot(axis)
                if s > 0, s < 1 { nodes.append(s) }
            }
            let node = nodes.min { gap(a + d * $0, p) < gap(a + d * $1, p) }
            if let node, gap(a + d * node, p) <= 5 * k { return (node, nil) }
            return (t, nil)
        }
        switch def {
        case .pointOnLine(let id, let t):
            guard case .line(let a, let d, let kind) = geometry[id], kind.isFinite else { return (def, nil) }
            let r = ratio(t, a, d)
            return (.pointOnLine(line: id, t: r.t), r.hint.map { "线段的" + $0 })
        case .pointOnSolid(let id, .edge(let i, let t)):
            guard case .solid(let m) = geometry[id], m.surface == nil, m.edges.indices.contains(i) else { return (def, nil) }
            let a = m.vertices[m.edges[i].a]
            let r = ratio(t, a, m.vertices[m.edges[i].b] - a)
            return (.pointOnSolid(solid: id, on: .edge(index: i, t: r.t)), r.hint.map { "棱的" + $0 })
        case .pointOnSolid(let id, .face(let i, let u, let v)):
            guard case .solid(let m) = geometry[id], m.faces.indices.contains(i) else { return (def, nil) }
            let f = m.faces[i].map { m.vertices[$0] }
            guard m.surface == nil || f.count > 4 else { return (def, nil) }     // 曲面的小片没有“中心”
            let a = f[0], e1 = f[1] - a, e2 = f[f.count - 1] - a, n = e1.cross(e2), nn = n.dot(n)
            guard nn > 0 else { return (def, nil) }
            func uv(_ q: Vec3) -> (Double, Double) { let d = q - a; return (d.cross(e2).dot(n) / nn, e1.cross(d).dot(n) / nn) }
            func made(_ q: Vec3, _ hint: String?) -> (SpaceDefinition, String?) {
                let c = uv(q)
                return (.pointOnSolid(solid: id, on: .face(index: i, u: c.0, v: c.1)), hint)
            }
            let q = a + e1 * u + e2 * v
            let center = f.reduce(.zero, +) * (1 / Double(f.count))
            if gap(center, p) <= 9 * k { return made(center, m.surface == nil ? "面的中心" : "底面圆心") }
            if let node = gridNode(q, on: a, n.unitOrZero, p) { return made(node, nil) }
            // 平行四边形的两条中线
            if f.count == 4, (f[2] - f[1] - e2).length < 1e-9 * max(1, e2.length) {
                let mu = a + e1 * 0.5 + e2 * v, mv = a + e1 * u + e2 * 0.5
                if gap(mu, p) <= 5 * k { return made(mu, "面的中线") }
                if gap(mv, p) <= 5 * k { return made(mv, "面的中线") }
            }
            return (def, nil)
        case .pointOnPlane(let id, _, _):
            guard let g = geometry[id], case .plane(let o, let n, let eu, let ev) = g.supportingPlane,
                  let q = SpaceSolver.construct(def, { self.geometry[$0] ?? .undefined }).asPoint else { return (def, nil) }
            func made(_ q: Vec3, _ hint: String?) -> (SpaceDefinition, String?) {
                (.pointOnPlane(plane: id, u: (q - o).dot(eu), v: (q - o).dot(ev)), hint)
            }
            if case .polygon(let pts) = g, pts.count > 2 {
                let center = pts.reduce(.zero, +) * (1 / Double(pts.count))
                if gap(center, p) <= 9 * k { return made(center, pts.count == 3 ? "三角形的重心" : "多边形的中心") }
            }
            if let node = gridNode(q, on: o, n, p) { return made(node, nil) }
            return (def, nil)
        default: return (def, nil)
        }
    }

    /// 面上离 q 最近、三个坐标都是整格的点（这个面正好经过它时）
    private func gridNode(_ q: Vec3, on o: Vec3, _ n: Vec3, _ p: CGPoint) -> Vec3? {
        let step = scene.axes.tickStep
        guard prefs.snapGrid, step > 1e-6 else { return nil }
        let node = Vec3((q.x / step).rounded() * step, (q.y / step).rounded() * step, (q.z / step).rounded() * step)
        guard abs((node - o).dot(n)) < 1e-9 * max(1, node.length) else { return nil }
        return gap(node, p) <= 8 * prefs.snapStrength ? node : nil
    }

    /// 两条线真的在空间相交、交点就在鼠标下：直接取交点
    func snapCrossing(_ p: CGPoint) -> (definition: SpaceDefinition, hint: String)? {
        guard !snapPaused, prefs.snapAttach else { return nil }
        let g = geometry, k = prefs.snapStrength
        var near: [UUID] = []
        for line in plan.lines where line.source == .line {
            guard let id = line.id, !near.contains(id) else { continue }
            if line.segments.contains(where: { LineGeom(p: $0.a.vec, q: $0.b.vec, kind: .segment).distance(to: p.vec) <= 9 * k }) { near.append(id) }
        }
        var best: (Double, SpaceDefinition)?
        for (i, a) in near.enumerated() {
            for b in near[(i + 1)...] {
                let def = SpaceDefinition.intersectLines(a: a, b: b)
                guard let q = SpaceSolver.construct(def, { g[$0] ?? .undefined }).asPoint else { continue }
                let d = gap(q, p)
                if d <= 9 * k, d < best?.0 ?? .infinity { best = (d, def) }
            }
        }
        return best.map { ($0.1, "两线的交点") }
    }

    // MARK: 拖动

    /// 一起移动的对象：选中的控制点，以及依赖它们的一切（不能和自己对齐）
    func followers(of ids: Set<UUID>) -> Set<UUID> {
        var result = ids
        var changed = true
        while changed {
            changed = false
            for o in scene.objects where !result.contains(o.id) && !result.isDisjoint(with: o.definition.dependencies) {
                result.insert(o.id)
                changed = true
            }
        }
        return result
    }

    /// 立体：底面中心或某个底面顶点对上格点、别的点就吸附，取挪动最小的
    func snapSolid(_ spec: SpaceSolidSpec, to dest: Vec3, excluding: Set<UUID>) -> Snap {
        var anchors = [Vec3.zero]
        if case .solid(let m) = SpaceSolver.construct(.solid(spec), { _ in .undefined }), m.surface == nil {
            let low = m.vertices.map(\.z).min() ?? 0
            anchors += m.vertices.filter { abs($0.z - low) < 1e-9 }.map { $0 - spec.origin }
        }
        var best = Snap(point: dest)
        for a in anchors {
            let s = snapFree(dest + a, excluding: excluding)
            if let d = s.distance, d < (best.distance ?? .infinity) - 1e-6 { best = s; best.point = s.point - a }
        }
        return best
    }

    /// 吸附的提示、参考线，吸住时给触控板一个轻微的震动
    func show(_ snap: Snap?) {
        dragGuides = snap?.guides ?? []
        if status.smartHint != snap?.hint { status.smartHint = snap?.hint }
        feedback(key: snap?.distance == nil ? nil : "\(snap!.point)")
    }
    func feedback(key: String?) {
        if key != nil && key != lastSnapKey && prefs.haptics {
            NSHapticFeedbackManager.defaultPerformer.perform(.alignment, performanceTime: .now)
        }
        lastSnapKey = key
    }
}

private extension Vec3 {
    var unitOrZero: Vec3 { length > 1e-12 ? self * (1 / length) : self }
}

extension AppSettings {
    /// 三维画板的暂停吸附键。暂停键是 ⇧ 时（Windows 的默认）改用 Ctrl：三维画板里 ⇧ 是竖直移动
    var spacePauseKey: SmartKey { pauseKey == .shift ? .control : pauseKey }
}
