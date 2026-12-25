import Foundation

/// 智能吸附：作图时按住快捷键，把要放的点吸到有几何意义的位置，并按这个意义建立构造
/// （中点仍是中点、平行的仍平行）。这里只算位置和构造方法，不管按键和绘制。
public enum SmartSnap {
    public enum Recipe: Equatable, Sendable {
        case midpoint(UUID, UUID)
        /// 从 from 出发，作与 a→b 相等的向量（平行四边形的第四个顶点）
        case translate(from: UUID, a: UUID, b: UUID)
        /// 过 through 平行（垂直）于 line 的直线上的点
        case parallel(line: LineRef, through: UUID)
        case perpendicular(line: LineRef, through: UUID)
        /// 从 from 到 line 的垂足
        case foot(line: LineRef, from: UUID)
        /// 立体图形里（空间意义上）from 到 ab 的垂足
        case spaceFoot(a: UUID, b: UUID, from: UUID)
        case horizontal(through: UUID)
        case vertical(through: UUID)
        case center(TriangleCenterKind, UUID, UUID, UUID)

        /// 吸到的是方向，不是一个确定的点
        public var isDirection: Bool {
            switch self {
            case .parallel, .perpendicular, .horizontal, .vertical: return true
            default: return false
            }
        }
    }

    /// 一条线：画出来的线，或多边形、立体图形的一条边（没有单独的线对象）
    public enum LineRef: Equatable, Sendable {
        case object(UUID)
        case edge(UUID, UUID)
    }

    /// 画面上的一条线，和它的两个端点（由两点确定时）
    private struct Line {
        var ref: LineRef, l: LineGeom, name: String, source: UUID
        var ends: (UUID, UUID)?
        var ofSolid = false
        var ids: Set<UUID>
    }

    public struct Result: Equatable, Sendable {
        public var point: Vec2
        public var recipe: Recipe
        public var hint: String
        /// 预览用的虚线（世界坐标）
        public var guides: [LineGeom]
        /// 要高亮的对象
        public var sources: Set<UUID>
        /// 可选的其他位置（三角形的各个心），预览时标出来
        public var markers: [Marker] = []
        /// 方向（平行、垂直、水平、竖直）同时碰到的曲线：点落在它们的交点上
        public var curve: UUID?
    }

    public struct Marker: Equatable, Sendable {
        public var point: Vec2
        /// “外”“内”“重”“垂”；外层三角形的只画点，不写字
        public var label: String
    }

    /// 看得见的线（不含坐标轴的轴线）；多边形、立体图形的边没有单独画线的也算
    private static func lines(_ s: Sketch, _ g: [UUID: Geometry]) -> [Line] {
        var out: [Line] = [], drawn = Set<Set<UUID>>()
        for o in s.objects where !o.hidden && o.kind == .line {
            guard case .line(let l)? = g[o.id], l.direction.length > 1e-12 else { continue }
            if case .axisLine = o.definition { continue }
            var x = Line(ref: .object(o.id), l: l, name: lineName(s, o), source: o.id, ids: Set(o.parents))
            if case .lineThrough(let a, let b, _) = o.definition { x.ends = (a, b); drawn.insert([a, b]) }
            out.append(x)
        }
        for e in edges(s, g) where e.source != nil && !drawn.contains([e.a, e.b]) {
            out.append(Line(ref: .edge(e.a, e.b), l: LineGeom(p: e.p, q: e.q, kind: .segment), name: name(s, e.a) + name(s, e.b),
                            source: e.source!, ends: (e.a, e.b), ofSolid: s[e.source!]?.kind == .solid, ids: [e.a, e.b]))
        }
        return out
    }

    private struct Edge { var a: UUID, b: UUID, p: Vec2, q: Vec2, source: UUID? }

    /// 立体图形的棱：两端的顶点
    public static func solidEdges(_ s: Sketch, _ g: [UUID: Geometry]) -> [(a: UUID, b: UUID, solid: UUID)] {
        var verts: [UUID: [Int: UUID]] = [:]
        for o in s.objects { if case .solidVertex(let sid, let i) = o.definition { verts[sid, default: [:]][i] = o.id } }
        return s.objects.flatMap { o -> [(a: UUID, b: UUID, solid: UUID)] in
            guard !o.hidden, o.kind == .solid, let v = verts[o.id], case .solid(let sg)? = g[o.id] else { return [] }
            return sg.segments.compactMap { e in
                guard let i = e.ia, let j = e.ib, let a = v[i], let b = v[j] else { return nil }
                return (a, b, o.id)
            }
        }
    }

    /// 两端都是点的线：线段、向量、直线，没有单独画边的多边形的边，立体图形的棱
    private static func edges(_ s: Sketch, _ g: [UUID: Geometry]) -> [Edge] {
        var seen = Set<Set<UUID>>()
        var out: [Edge] = []
        func add(_ a: UUID, _ b: UUID, _ src: UUID) {
            guard let p = g[a]?.asPoint, let q = g[b]?.asPoint, p.distance(to: q) > 1e-12, seen.insert([a, b]).inserted else { return }
            out.append(Edge(a: a, b: b, p: p, q: q, source: src))
        }
        for o in s.objects where !o.hidden {
            switch o.definition {
            case .lineThrough(let a, let b, _): add(a, b, o.id)
            case .polygon(let pts): for i in pts.indices { add(pts[i], pts[(i + 1) % pts.count], o.id) }
            default: break
            }
        }
        for e in solidEdges(s, g) { add(e.a, e.b, e.solid) }
        return out
    }

    /// 同一个立体里的三维坐标
    private static func same(_ space: [UUID: SpacePoint], _ ids: [UUID]) -> [Vec3]? {
        let sp = ids.compactMap { space[$0] }
        return sp.count == ids.count && sp.allSatisfy({ $0.solid == sp[0].solid }) ? sp.map(\.p) : nil
    }

    private static func name(_ s: Sketch, _ id: UUID) -> String { s[id]?.name ?? "" }
    private static func lineName(_ s: Sketch, _ o: GeoObject) -> String {
        if case .lineThrough(let a, let b, _) = o.definition { return name(s, a) + name(s, b) }
        return o.name
    }

    // MARK: 中点、垂足、平行、平行四边形

    /// start：正在画的线的起点；r：吸附半径（世界单位）
    public static func relation(_ s: Sketch, _ g: [UUID: Geometry], space: [UUID: SpacePoint] = [:], start: UUID?, mouse: Vec2, radius r: Double) -> Result? {
        let es = edges(s, g)
        var best: (d: Double, result: Result)?
        func offer(_ d: Double, _ make: () -> Result) { if d <= r, best == nil || d < best!.d - 1e-12 { best = (d, make()) } }

        for e in es {
            let m = (e.p + e.q) / 2
            offer(m.distance(to: mouse)) {
                Result(point: m, recipe: .midpoint(e.a, e.b), hint: "\(name(s, e.a))\(name(s, e.b)) 的中点",
                       guides: [LineGeom(p: e.p, q: e.q, kind: .segment)], sources: e.source.map { [$0] } ?? [])
            }
        }
        // 垂足和中点一起比，谁近取谁；重合时算中点
        if let start, let p0 = g[start]?.asPoint {
            for f in feet(s, g, space, start: start, p0, mouse, r) { offer(f.point.distance(to: mouse) + 1e-9) { f } }
        }
        if let b = best { return b.result }
        guard let start, let p0 = g[start]?.asPoint else { return nil }

        for e in es where e.a != start && e.b != start {
            for (a, b, p, q) in [(e.a, e.b, e.p, e.q), (e.b, e.a, e.q, e.p)] {
                let t = p0 + (q - p)
                offer(t.distance(to: mouse)) {
                    Result(point: t, recipe: .translate(from: start, a: a, b: b),
                           hint: "与 \(name(s, a))\(name(s, b)) 平行且相等",
                           guides: [LineGeom(p: p, q: q, kind: .segment), LineGeom(p: p0, q: t, kind: .segment), LineGeom(p: q, q: t, kind: .segment)],
                           sources: e.source.map { [$0] } ?? [])
                }
            }
        }
        if let b = best { return b.result }

        for o in lines(s, g) where o.l.kind == .line ? o.l.distance(to: p0) > r * 0.05 : !o.ids.contains(start) {
            direction(p0, mouse, o.l.direction, r) { d, t in
                offer(d) {
                    Result(point: t, recipe: .parallel(line: o.ref, through: start), hint: "平行于 \(o.name)",
                           guides: [LineGeom(p: p0, q: p0 + o.l.direction, kind: .line)], sources: [o.source])
                }
            }
        }
        return best?.result
    }

    /// 鼠标离“从 p0 出发、方向 d 的直线”够近、角度也差不多时，给出投影点
    private static func direction(_ p0: Vec2, _ mouse: Vec2, _ d: Vec2, _ r: Double, _ body: (Double, Vec2) -> Void) {
        let v = mouse - p0, u = d.normalized
        let along = v.dot(u)
        guard abs(along) > r else { return }
        let off = abs(v.cross(u))
        guard off <= r, off <= abs(along) * 0.18 else { return }   // 约 10°
        body(off, p0 + u * along)
    }

    /// 从 start 到各条线的垂足，离鼠标够近的。start 和线在同一个立体上时，按空间里的垂直算
    private static func feet(_ s: Sketch, _ g: [UUID: Geometry], _ space: [UUID: SpacePoint], start: UUID, _ p0: Vec2, _ mouse: Vec2, _ r: Double) -> [Result] {
        lines(s, g).compactMap { o in
            guard !o.ids.contains(start) else { return nil }
            let l = o.l
            if let (a, b) = o.ends, let v = same(space, [start, a, b]) {
                guard let pa = g[a]?.asPoint, let pb = g[b]?.asPoint, let t = GeoMath.footParameter(v[0], v[1], v[2]),
                      (Vec3.lerp(v[1], v[2], t) - v[0]).length > 1e-9 else { return nil }
                let f = Vec2.lerp(pa, pb, t)
                guard f.distance(to: mouse) <= r else { return nil }
                let inside = t > -1e-9 && t < 1 + 1e-9
                var guides = [LineGeom(p: p0, q: f, kind: .segment)]
                if !inside { guides.append(LineGeom(p: t < 0 ? pa : pb, q: f, kind: .segment)) }
                return Result(point: f, recipe: .spaceFoot(a: a, b: b, from: start), hint: "到 \(o.name) \(inside ? "" : "延长线")的垂足（空间）",
                              guides: guides, sources: [o.source])
            }
            // 棱的方向在图上是斜投影，平面外的点没法谈垂直
            guard !o.ofSolid, l.distance(to: p0) > r * 0.3 else { return nil }
            let t = l.parameter(of: p0), f = l.point(at: t)
            let inside = l.contains(parameter: t)
            var guides = [LineGeom(p: p0, q: f, kind: .segment)]
            if !inside {
                // 垂足在延长线上（钝角三角形的高）：只有两点确定的线能延长
                guard o.ends != nil else { return nil }
                guides.append(LineGeom(p: t < 0 ? l.p : l.q, q: f, kind: .segment))
            }
            guard f.distance(to: mouse) <= r else { return nil }
            return Result(point: f, recipe: .foot(line: o.ref, from: start), hint: "到 \(o.name) \(inside ? "" : "延长线")的垂足",
                          guides: guides, sources: [o.source])
        }
    }

    // MARK: 水平、竖直、垂直

    public static func axisOrPerpendicular(_ s: Sketch, _ g: [UUID: Geometry], space: [UUID: SpacePoint] = [:], start: UUID, mouse: Vec2, radius r: Double) -> Result? {
        guard let p0 = g[start]?.asPoint else { return nil }
        var best: (d: Double, result: Result)?
        func offer(_ d: Double, _ make: () -> Result) { if d <= r, best == nil || d < best!.d - 1e-12 { best = (d, make()) } }
        let ls = lines(s, g)
        // 点比方向优先：垂足（鼠标已经在那条线上了）、三角形的心（从顶点连到重心、垂心，就是中线、高）
        for f in feet(s, g, space, start: start, p0, mouse, r) { offer(f.point.distance(to: mouse)) { f } }
        if let c = center(s, g, space: space, mouse: mouse, radius: r, nearOnly: true), c.point.distance(to: p0) > r {
            offer(c.point.distance(to: mouse)) { c }
        }
        if let b = best { return b.result }
        for (d, recipe, hint) in [(Vec2(1, 0), Recipe.horizontal(through: start), "水平"), (Vec2(0, 1), .vertical(through: start), "竖直")] {
            direction(p0, mouse, d, r) { off, t in
                offer(off) { Result(point: t, recipe: recipe, hint: hint, guides: [LineGeom(p: p0, q: p0 + d, kind: .line)], sources: []) }
            }
        }
        let axial = best
        for o in ls where !o.ofSolid {
            // 立体上的线：图上的直角不是真的直角
            if let (a, b) = o.ends, same(space, [start, a, b]) != nil { continue }
            let l = o.l
            direction(p0, mouse, l.direction.perp, r) { off, t in
                // 和水平、竖直差不多时，取水平、竖直
                if let a = axial, off > a.d - r * 0.25 { return }
                offer(off) {
                    Result(point: t, recipe: .perpendicular(line: o.ref, through: start), hint: "垂直于 \(o.name)",
                           guides: [LineGeom(p: p0, q: p0 + l.direction.perp, kind: .line)], sources: [o.source])
                }
            }
        }
        return best?.result
    }

    // MARK: 方向和曲线的交点

    /// 吸到的方向旁边正好有曲线（圆、线、函数图像……）时，改吸到方向线和它的交点：
    /// 只对齐方向的话，点看着在圆上，放大了才发现差一点。curves 是鼠标附近的曲线
    public static func meeting(_ m: Result, _ curves: [UUID], _ s: Sketch, _ g: [UUID: Geometry], radius r: Double) -> Result {
        guard m.recipe.isDirection, let guide = m.guides.first else { return m }
        var best: (d: Double, id: UUID, at: Vec2)?
        for id in curves {
            guard let c = g[id] else { continue }
            for case let q? in GeoMath.intersections(c, .line(guide)) {
                let d = q.distance(to: m.point)
                // 起点自己也常在这些线上，不算
                if d <= r, q.distance(to: guide.p) > r, best == nil || d < best!.d - 1e-12 { best = (d, id, q) }
            }
        }
        guard let best, let o = s[best.id] else { return m }
        var out = m
        out.point = best.at
        out.curve = best.id
        out.hint += "，在 \(lineName(s, o)) 上"
        out.sources.insert(best.id)
        return out
    }

    // MARK: 三角形的心

    /// 画面上围成的三角形。两个点之间有线相连就算一条边：线段的端点之间、线上的点把线段分成的小段之间都算，
    /// 所以中线、高、分割线分出来的小三角形也能认出来
    public static func triangles(_ s: Sketch, _ g: [UUID: Geometry], space: [UUID: SpacePoint] = [:]) -> [[UUID]] {
        var lineList: [LineGeom] = []
        var ids = Set<UUID>(), order: [UUID] = []
        func point(_ id: UUID) { if g[id]?.asPoint != nil, ids.insert(id).inserted { order.append(id) } }
        for o in s.objects where !o.hidden {
            if case .axisLine = o.definition { continue }
            switch o.definition {
            case .polygon(let p):
                p.forEach(point)
                for i in p.indices {
                    if let a = g[p[i]]?.asPoint, let b = g[p[(i + 1) % p.count]]?.asPoint { lineList.append(LineGeom(p: a, q: b, kind: .segment)) }
                }
            case .lineThrough(let a, let b, _):
                point(a); point(b)
                if case .line(let l)? = g[o.id] { lineList.append(l) }
            default:
                if o.kind == .point { point(o.id) } else if case .line(let l)? = g[o.id] { lineList.append(l) }
            }
        }
        guard order.count >= 3, order.count <= 150, lineList.count <= 150 else { return [] }
        let pos = order.map { g[$0]!.asPoint! }
        var near = Array(repeating: Set<Int>(), count: order.count)
        for l in lineList where l.direction.length > 1e-12 {
            let eps = 1e-7 * max(1, l.direction.length)
            let on = pos.indices.filter { l.distance(to: pos[$0]) < eps }
            for i in on { for j in on where i != j && pos[i].distance(to: pos[j]) > eps { near[i].insert(j) } }
        }
        // 立体图形的棱：只连真正在这条棱上的点（投影碰巧重合的不算）
        let es = solidEdges(s, g)
        let index = Dictionary(uniqueKeysWithValues: order.enumerated().map { ($1, $0) })
        for e in es {
            guard let a = space[e.a], let b = space[e.b] else { continue }
            let on = order.filter { id in
                guard let p = space[id], p.solid == e.solid, let t = GeoMath.footParameter(p.p, a.p, b.p), t > -1e-9, t < 1 + 1e-9 else { return false }
                return Vec3.lerp(a.p, b.p, t).distance(to: p.p) < 1e-7 * max(1, a.p.distance(to: b.p))
            }.compactMap { index[$0] }
            for i in on { for j in on where i != j && pos[i].distance(to: pos[j]) > 1e-7 { near[i].insert(j) } }
        }
        var out: [[UUID]] = []
        for i in order.indices {
            for j in near[i].sorted() where j > i {
                for k in near[i].intersection(near[j]).sorted() where k > j {
                    let area = abs((pos[j] - pos[i]).cross(pos[k] - pos[i]))
                    let size = max(pos[i].distance(to: pos[j]), pos[j].distance(to: pos[k]), pos[k].distance(to: pos[i]))
                    if area > 1e-6 * size * size { out.append([order[i], order[j], order[k]]) }
                    if out.count >= 600 { return out }
                }
            }
        }
        return out
    }

    private static func mark(_ k: TriangleCenterKind) -> String {
        switch k {
        case .circumcenter: return "外"
        case .incenter: return "内"
        case .centroid: return "重"
        case .orthocenter: return "垂"
        }
    }

    /// 鼠标靠近某个三角形的某个心就取它；否则取鼠标所在的最小的三角形里最近的心。
    /// nearOnly：只取鼠标附近的心（已经有起点时用，免得在三角形里随便一动都被吸走）
    public static func center(_ s: Sketch, _ g: [UUID: Geometry], space: [UUID: SpacePoint] = [:], mouse: Vec2, radius r: Double,
                              nearOnly: Bool = false) -> Result? {
        struct Tri { var ids: [UUID], p: [Vec2], area: Double, inside: Bool, centers: [(kind: TriangleCenterKind, at: Vec2)] }
        let tris = triangles(s, g, space: space).map { t -> Tri in
            let ids = t.sorted { name(s, $0) < name(s, $1) }   // 按名字排，提示和类型里写成 △ABC
            let p = ids.map { g[$0]!.asPoint! }
            return Tri(ids: ids, p: p, area: abs((p[1] - p[0]).cross(p[2] - p[0])), inside: GeoMath.polygonContains(p, mouse),
                       centers: [TriangleCenterKind.circumcenter, .incenter, .centroid, .orthocenter].compactMap { k in
                           if let v = same(space, ids), let w = GeoMath.centerWeights(v[0], v[1], v[2], k) {
                               return (k, p[0] * w.0 + p[1] * w.1 + p[2] * w.2)
                           }
                           return GeoMath.triangleCenter(p[0], p[1], p[2], k).map { (k, $0) }
                       })
        }.sorted { $0.area < $1.area }
        let containing = tris.filter(\.inside)

        var pick: (tri: Tri, kind: TriangleCenterKind, at: Vec2, d: Double)?
        func offer(_ t: Tri, limit: Double) {
            for c in t.centers {
                let d = c.at.distance(to: mouse)
                if d <= limit, pick == nil || d < pick!.d - 1e-9 { pick = (t, c.kind, c.at, d) }
            }
        }
        // 先看鼠标所在的三角形，再看别的（外心、垂心可能在三角形外面）
        for t in containing { offer(t, limit: r) }
        if pick == nil { for t in tris where !t.inside { offer(t, limit: r) } }
        if pick == nil, !nearOnly, let t = containing.first { offer(t, limit: .infinity) }
        guard let pick else { return nil }

        var markers: [Marker] = []
        func show(_ t: Tri, labelled: Bool) {
            for c in t.centers {
                if let i = markers.firstIndex(where: { $0.point.distance(to: c.at) < 1e-9 * max(1, c.at.length) }) {
                    if labelled { markers[i].label += mark(c.kind) }   // 等腰、等边三角形的心会重合
                } else {
                    markers.append(Marker(point: c.at, label: labelled ? mark(c.kind) : ""))
                }
            }
        }
        show(pick.tri, labelled: true)
        for t in containing.prefix(4) where t.ids != pick.tri.ids { show(t, labelled: false) }
        return Result(point: pick.at, recipe: .center(pick.kind, pick.tri.ids[0], pick.tri.ids[1], pick.tri.ids[2]),
                      hint: "△\(pick.tri.ids.map { name(s, $0) }.joined()) 的\(pick.kind.title)",
                      guides: (0..<3).map { LineGeom(p: pick.tri.p[$0], q: pick.tri.p[($0 + 1) % 3], kind: .segment) },
                      sources: Set(pick.tri.ids), markers: markers)
    }

    // MARK: 建立构造

    /// 按吸附的意义新建一个点，返回它的 id。需要的辅助线都隐藏；已有同样的就直接用
    /// curve：方向同时碰到的曲线，建成两者的交点
    public static func apply(_ r: Recipe, at p: Vec2, curve: UUID? = nil, to s: inout Sketch) -> UUID {
        func find(_ d: Definition) -> UUID? { s.objects.first { $0.definition == d }?.id }
        func helper(_ d: Definition) -> UUID {
            if let id = find(d) { return id }
            return addHelper(d, to: &s)
        }
        func onLine(_ line: UUID) -> UUID {
            let g = Solver.evaluate(s)
            guard case .line(let l)? = g[line] else { return s.add(.freePoint(x: p.x, y: p.y)) }
            if let curve, let c = g[curve] {
                // 那里已经有点（比如圆上的点正好和圆心一样高）：直接用
                if let old = s.objects.first(where: { !$0.hidden && $0.kind == .point && (g[$0.id]?.asPoint?.distance(to: p) ?? .infinity) < 1e-9 * max(1, p.length) }) { return old.id }
                let hits = GeoMath.intersections(c, .line(l)).enumerated().compactMap { i, q in q.map { (i, $0.distance(to: p)) } }
                if let k = hits.min(by: { $0.1 < $1.1 })?.0 {
                    return find(.intersection(a: curve, b: line, branch: k)) ?? s.add(.intersection(a: curve, b: line, branch: k))
                }
            }
            return s.add(.pointOnLine(line: line, t: l.parameter(of: p)))
        }
        /// x 轴（y 轴）方向的线：有坐标轴就用坐标轴，没有就用一条隐藏的基准线
        func baseline(_ axis: Int) -> UUID {
            for o in s.objects {
                if case .axisLine(_, let i) = o.definition, i == axis { return o.id }
            }
            return fixedBaseline(axis, in: &s)
        }
        func line(_ r: LineRef) -> UUID {
            switch r {
            case .object(let id): return id
            case .edge(let a, let b):
                return find(.lineThrough(a: a, b: b, kind: .line)) ?? find(.lineThrough(a: b, b: a, kind: .line)) ?? helper(.lineThrough(a: a, b: b, kind: .line))
            }
        }
        switch r {
        case .midpoint(let a, let b):
            return find(.midpoint(a: a, b: b)) ?? find(.midpoint(a: b, b: a)) ?? s.add(.midpoint(a: a, b: b))
        case .translate(let from, let a, let b):
            return s.add(.transformed(source: from, transform: .translate(from: a, to: b), kind: .point))
        case .parallel(let l, let q): return onLine(helper(.parallel(line: line(l), point: q)))
        case .perpendicular(let l, let q): return onLine(helper(.perpendicular(line: line(l), point: q)))
        case .spaceFoot(let a, let b, let q):
            return find(.footPoint(p: q, a: a, b: b)) ?? find(.footPoint(p: q, a: b, b: a)) ?? s.add(.footPoint(p: q, a: a, b: b))
        case .foot(let ref, let q):
            // 和整条直线求交：拖动后垂足跑到延长线上也不会消失
            let l = line(ref)
            var base = l
            if case .lineThrough(let a, let b, let k)? = s[l]?.definition, k != .line {
                base = find(.lineThrough(a: a, b: b, kind: .line)) ?? find(.lineThrough(a: b, b: a, kind: .line))
                    ?? helper(.lineThrough(a: a, b: b, kind: .line))
            }
            let h = helper(.perpendicular(line: base, point: q))
            return find(.intersection(a: h, b: base, branch: 0)) ?? s.add(.intersection(a: h, b: base, branch: 0))
        case .horizontal(let q): return onLine(helper(.parallel(line: baseline(0), point: q)))
        case .vertical(let q): return onLine(helper(.parallel(line: baseline(1), point: q)))
        case .center(let k, let a, let b, let c):
            return find(.triangleCenter(a: a, b: b, c: c, kind: k)) ?? s.add(.triangleCenter(a: a, b: b, c: c, kind: k))
        }
    }

    /// x 轴（y 轴）方向的隐藏基准线，由两个锁定的点确定。
    /// 只认自己建的：用户的点碰巧也在 (0, 0) 时拿来用，一拖它水平、竖直就歪了
    public static func fixedBaseline(_ axis: Int, in s: inout Sketch) -> UUID {
        func own(_ d: Definition, locked: Bool) -> UUID {
            s.objects.first { $0.definition == d && $0.locked == locked && isHelper($0) }?.id ?? addHelper(d, locked: locked, to: &s)
        }
        let a = own(.freePoint(x: 0, y: 0), locked: true)
        let b = own(axis == 0 ? .freePoint(x: 1, y: 0) : .freePoint(x: 0, y: 1), locked: true)
        return own(.lineThrough(a: a, b: b, kind: .line), locked: false)
    }

    public static func nextHelperName(_ s: Sketch) -> String {
        let used = Set(s.objects.map(\.name))
        var i = 1
        while used.contains("\(helperPrefix)\(i)") { i += 1 }
        return "\(helperPrefix)\(i)"
    }
    private static func addHelper(_ d: Definition, locked: Bool = false, to s: inout Sketch) -> UUID {
        s.add(d, name: nextHelperName(s), label: LabelSpec(visible: false), hidden: true, locked: locked)
    }

    /// 自动生成的隐藏辅助对象的名字前缀
    public static let helperPrefix = "辅助"
    public static func isHelper(_ o: GeoObject) -> Bool { o.hidden && o.name.hasPrefix(helperPrefix) }
}
