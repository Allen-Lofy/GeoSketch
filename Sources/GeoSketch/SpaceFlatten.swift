import AppKit
import GeoKernel

/// 二维画板里的三维图 → 普通的平面图形（像 Photoshop 把智能对象栅格化，但结果仍是矢量）。Mac、网页、iPad 共用。
/// - 顶点是共用的点：拖一个顶点，连着的棱、面一起动；没有名字的顶点是隐藏的辅助点。
/// - 虚实分界、棱上的点挂在那条线上；圆柱、圆锥、球的圆变成椭圆（或圆）和它上面的弧。
/// - 变不成平面图形的（曲面、空间曲线……）留成一张只有它们的三维图，垫在下面。
@MainActor
struct SpaceFlattener {
    /// 正在改的画板
    private(set) var sketch: Sketch
    /// 新加的、看得见的对象
    private(set) var made: [UUID] = []
    /// 还留在三维图里的对象个数
    private(set) var left = 0

    private let r: SpaceRenderer
    private let world: (CGPoint) -> Vec2
    private let parallel: Bool
    private let objs: [UUID: SpaceObject]

    private struct Node { var p3: Vec3?, at: Vec2, id: UUID }
    private var nodes: [Node] = []
    /// 能挂点的直线段（空间里的两端）
    private var spans: [(a: Vec3, b: Vec3)] = []
    /// 正在求的点：不能挂到以它们为端点的线上，免得互相依赖
    private var making: [Vec3] = []
    private var hosts: [Set<UUID>: (id: UUID, from: UUID)] = [:]
    /// 能自由拖的点的位置（坐标给出的点、参数立体的顶点）
    private var bases: [Vec3] = []
    private var helperCount = 0
    private var names: Set<String>

    /// 线在最后按“先虚后实”加进去，实线盖在虚线上面
    private struct Stroke { var definition: Definition, style: Style, owner: UUID?, behind: Bool }
    private var strokes: [Stroke] = []

    /// 屏幕上差这么多以内算同一个地方（点）
    private static let near = 0.02

    init?(_ id: UUID, in sketch: Sketch, viewport vp: Viewport) {
        guard case .image(let spec)? = sketch[id]?.definition, let scene = spec.space else { return nil }
        let rect = CGRect(from: vp.toScreen(spec.lo), to: vp.toScreen(spec.hi))
        guard let (r, shift) = SpaceFigure.renderer(spec, in: rect) else { return nil }
        self.r = r
        self.sketch = sketch
        world = { vp.toWorld(CGPoint(x: $0.x + shift.x, y: $0.y + shift.y)) }
        parallel = scene.view.projection == .parallel
        objs = Dictionary(r.scene.objects.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        names = Set(sketch.objects.map(\.name))
        _ = self.sketch.remove([id])
        run()
        if left > 0, let rest = remainder(spec) {
            let kept = self.sketch.add(.image(rest), label: LabelSpec(visible: false))
            made.append(kept)
        }
    }

    // MARK: 顺序

    /// 留在三维图里的对象
    private var kept = Set<UUID>()

    private mutating func run() {
        for o in r.scene.objects where !o.hidden {
            if o.definition.kind != .point, !canFlatten(o) { kept.insert(o.id) }
        }
        left = kept.count
        collectSpans()
        for p in r.plan.points { if let o = objs[p.id] { _ = named(o) } }
        fills()
        for o in r.scene.objects where !o.hidden && !kept.contains(o.id) {
            if case .angle(let k)? = r.geometry[o.id] { angle(o, k) }
        }
        straightLines()
        for s in strokes.filter(\.behind) + strokes.filter({ !$0.behind }) { add(s.definition, style: s.style, owner: s.owner) }
        texts()
        settle()
    }

    private func canFlatten(_ o: SpaceObject) -> Bool {
        switch r.geometry[o.id] ?? .undefined {
        case .surface, .curve: return false
        case .net(let n): return n.faces.allSatisfy { $0.points.count <= 12 }
        case .polygon(let pts): return pts.count <= 12 || Ellipse(screen(pts)) != nil
        case .solid(let m) where m.surface != nil: return rounds(o.id, m) != nil
        default: return true
        }
    }

    private func project(_ p: Vec3) -> CGPoint { r.scene.view.project(p, in: r.size).point }
    private func screen(_ pts: [Vec3]) -> [Vec2] { pts.map { project($0).vec } }

    // MARK: 加对象

    private mutating func helper(_ d: Definition) -> UUID {
        repeat { helperCount += 1 } while names.contains("\(SmartSnap.helperPrefix)\(helperCount)")
        let name = "\(SmartSnap.helperPrefix)\(helperCount)"
        names.insert(name)
        return sketch.add(d, name: name, label: LabelSpec(visible: false), hidden: true)
    }

    private var owners = Set<UUID>()
    /// 一个三维对象的第一件沿用它的名字
    @discardableResult
    private mutating func add(_ d: Definition, style: Style, label: LabelSpec = LabelSpec(visible: false), owner: UUID?) -> UUID {
        var name: String?
        if let owner, let o = objs[owner], !o.name.isEmpty, !names.contains(o.name), owners.insert(owner).inserted { name = o.name }
        let id = sketch.add(d, name: name, style: style, label: label)
        names.insert(sketch[id]?.name ?? "")
        made.append(id)
        return id
    }

    private static func clean(_ v: Double) -> Double { let r = (v * 1e9).rounded() / 1e9; return r == 0 ? 0 : r }
    private static func free(_ p: Vec2) -> Definition { .freePoint(x: clean(p.x), y: clean(p.y)) }
    private static func same(_ a: Vec3, _ b: Vec3) -> Bool { (a - b).length < 1e-6 }

    // MARK: 点

    private mutating func collectSpans() {
        func ring(_ pts: [Vec3]) { for i in pts.indices { spans.append((pts[i], pts[(i + 1) % pts.count])) } }
        for o in r.scene.objects {
            switch o.definition {
            case .point: if let p = r.geometry[o.id]?.asPoint { bases.append(p) }
            case .solid: if case .solid(let m)? = r.geometry[o.id], m.surface == nil { bases += m.vertices }
            default: break
            }
            guard !o.hidden else { continue }
            switch r.geometry[o.id] ?? .undefined {
            case .line(let p, let d, let k) where k.isFinite: spans.append((p, p + d))
            case .solid(let m) where m.surface == nil: spans += m.edges.map { (m.vertices[$0.a], m.vertices[$0.b]) }
            case .polygon(let pts) where pts.count <= 12: ring(pts)
            case .plane: ring(r.scene.outline(of: o, r.geometry))
            default: break
            }
        }
    }

    /// 空间里的一点对应的平面点：有名字的用它，没有的建一个隐藏的
    private mutating func node(_ p: Vec3) -> UUID {
        if let n = nodes.first(where: { $0.p3.map { Self.same($0, p) } == true }) { return n.id }
        for q in r.plan.points {
            if let o = objs[q.id], let at = r.geometry[q.id]?.asPoint, Self.same(at, p) { return named(o) }
        }
        let d = attached(p) ?? Self.free(world(project(p)))
        return register(helper(d), p)
    }
    private mutating func register(_ id: UUID, _ p: Vec3) -> UUID {
        nodes.append(Node(p3: p, at: world(project(p)), id: id))
        return id
    }
    /// 只知道画面上的位置（裁到边上的直线、展开图……）
    private mutating func node(at s: CGPoint) -> UUID {
        let w = world(s), tol = Self.near / unit
        if let n = nodes.first(where: { $0.at.distance(to: w) < tol }) { return n.id }
        let id = helper(Self.free(w))
        nodes.append(Node(p3: nil, at: w, id: id))
        return id
    }
    /// 一个数学单位是多少屏幕点
    private var unit: Double { let a = world(.zero), b = world(CGPoint(x: 100, y: 0)); return 100 / a.distance(to: b) }

    private var namedPoints: [UUID: UUID] = [:]
    private mutating func named(_ o: SpaceObject) -> UUID {
        if let id = namedPoints[o.id] { return id }
        guard let p = r.geometry[o.id]?.asPoint else { return helper(Self.free(.zero)) }
        var d: Definition?
        if parallel {
            making.append(p)
            func at(_ id: UUID) -> Vec3? { r.geometry[id]?.asPoint }
            switch o.definition {
            case .point, .solidVertex, .sphereCenter: break
            case .midpoint(let a, let b):
                if let a = at(a), let b = at(b), !making.contains(where: { Self.same($0, a) || Self.same($0, b) }) { d = .midpoint(a: node(a), b: node(b)) }
            case .division(let a, let b, let n, let k):
                if let a = at(a), let b = at(b), !making.contains(where: { Self.same($0, a) || Self.same($0, b) }) { d = .divisionPoint(a: node(a), b: node(b), n: n, index: k) }
            default: d = nil
            }
            making.removeLast()
            if d == nil { switch o.definition { case .point, .solidVertex, .sphereCenter: break; default: d = attached(p) } }
        }
        if let id = namedPoints[o.id] { return id }
        var label = o.label
        let text = Self.text(o, r.context)
        let id = add(d ?? Self.free(world(project(p))), style: o.style, owner: o.id)
        // 画板上已经有同名的点：名字换了，写出来的字母不换
        label.text = sketch[id]?.name == text ? nil : text
        sketch[id]?.label = label
        namedPoints[o.id] = id
        return register(id, p)
    }
    private static func text(_ o: SpaceObject, _ context: EvalContext) -> String {
        DynamicText.substitute(o.label.text.flatMap { $0.isEmpty ? nil : $0 } ?? o.name, context: context)
    }

    /// 在某条棱、线段的中间：做成那条线上的点（截面的顶点、垂足都跟着棱走）
    private mutating func attached(_ p: Vec3) -> Definition? {
        guard parallel, !bases.contains(where: { Self.same($0, p) }) else { return nil }
        making.append(p)
        defer { making.removeLast() }
        for (a, b) in spans {
            let d = b - a, l = d.length
            guard l > 1e-6 else { continue }
            let t = (p - a).dot(d) / (l * l)
            guard t * l > 1e-6, (1 - t) * l > 1e-6, (a + d * t - p).length < 1e-6 * max(1, l),
                  project(a).vec.distance(to: project(b).vec) > 1,
                  !making.contains(where: { Self.same($0, a) || Self.same($0, b) }) else { continue }
            let (host, from) = host(node(a), node(b))
            return .pointOnLine(line: host, t: Self.clean(from == nodes.first { $0.p3.map { Self.same($0, a) } == true }?.id ? t : 1 - t))
        }
        return nil
    }
    /// 过两点的隐藏直线，给线上的点用
    private mutating func host(_ a: UUID, _ b: UUID) -> (id: UUID, from: UUID) {
        if let h = hosts[[a, b]] { return h }
        let h = (id: helper(.lineThrough(a: a, b: b, kind: .line)), from: a)
        hosts[[a, b]] = h
        return h
    }

    // MARK: 直线

    private struct Run { var a: Vec2, b: Vec2, visible: Bool }
    /// 连在一起、虚实相同的并成一段；不到 1.5 个屏幕点的碎段并进旁边
    private static func runs(_ segments: [SpacePlan.Segment], closed: Bool = false) -> [(run: Run, points: [Vec2])] {
        var out: [(run: Run, points: [Vec2])] = []
        func length(_ p: [Vec2]) -> Double { zip(p, p.dropFirst()).reduce(0) { $0 + $1.0.distance(to: $1.1) } }
        func merged(_ list: [(run: Run, points: [Vec2])]) -> [(run: Run, points: [Vec2])] {
            var out: [(run: Run, points: [Vec2])] = []
            for x in list {
                if let l = out.last, l.run.visible == x.run.visible { out[out.count - 1].run.b = x.run.b; out[out.count - 1].points += x.points.dropFirst() }
                else { out.append(x) }
            }
            if closed, out.count > 1, let f = out.first, let l = out.last, f.run.visible == l.run.visible {
                out[0] = (Run(a: l.run.a, b: f.run.b, visible: f.run.visible), l.points + f.points.dropFirst())
                out.removeLast()
            }
            return out
        }
        out = merged(segments.map { (Run(a: $0.a.vec, b: $0.b.vec, visible: $0.visible), [$0.a.vec, $0.b.vec]) })
        while out.count > 1, let i = out.indices.min(by: { length(out[$0].points) < length(out[$1].points) }), length(out[i].points) < 1.5 {
            out[i].run.visible.toggle()
            out = merged(out)
        }
        return out
    }

    private func style(_ o: SpaceObject?, _ source: SpacePlan.Source) -> Style {
        guard let o else { return Style(color: SpaceRenderer.axisColor, lineWidth: SpaceRenderer.axisWidth) }
        var st = o.style
        st.fillOpacity = 0
        if case .boundary = source, o.definition.kind == .polygon { st.lineWidth = max(0.8, st.lineWidth * 0.8) }
        if source == .helper { st.lineWidth *= 0.8 }
        return st
    }
    private func behind(_ st: Style) -> Style {
        var st = st
        st.lineWidth = max(0.5, st.lineWidth * 0.85)
        st.dash = .dashed
        return st
    }
    private mutating func stroke(_ d: Definition, _ st: Style, visible: Bool, owner: UUID?) {
        if !visible && !r.scene.axes.dashHidden { return }
        strokes.append(Stroke(definition: d, style: visible ? st : behind(st), owner: owner, behind: !visible))
    }

    /// 对象里这条线在空间里的两端，按画面上的位置对上
    private func ends(_ line: SpacePlan.Line, _ a: Vec2, _ b: Vec2) -> (Vec3, Vec3)? {
        guard let id = line.id, let o = objs[id] else { return nil }
        var list: [(Vec3, Vec3)] = []
        switch r.geometry[id] ?? .undefined {
        case .line(let p, let d, _): list = [(p, p + d)]
        case .solid(let m):
            if case .edge(let e) = line.source { list = [(m.vertices[e.a], m.vertices[e.b])] }
            for case .generator(let p, let q) in m.surface?.contours(in: r.scene.view) ?? [] { list.append((p, q)) }
        case .polygon, .plane:
            let c = r.scene.outline(of: o, r.geometry)
            if case .boundary(let i) = line.source, i < c.count { list = [(c[i], c[(i + 1) % c.count])] }
        case .angle(let k): list = k.helpers.map { ($0.a, $0.b) }
        default: break
        }
        return list.first { project($0.0).vec.distance(to: a) < 0.05 && project($0.1).vec.distance(to: b) < 0.05 }
    }

    /// 已经连同描边一起画了的多边形
    private var outlined = Set<UUID>()

    private mutating func straightLines() {
        for line in r.plan.lines {
            guard let first = line.segments.first, let last = line.segments.last else { continue }
            if line.source == .mark { continue }
            let o = line.id.flatMap { objs[$0] }
            if let id = line.id {
                if kept.contains(id) || outlined.contains(id) { continue }
                if case .solid(let m)? = r.geometry[id], m.surface != nil {
                    guard case .contour = line.source, case .revolution? = m.surface else { continue }
                }
            }
            let st = style(o, line.source)
            guard st.lineWidth > 0 else { continue }
            let a = first.a.vec, b = last.b.vec
            guard a.distance(to: b) > 0.5 else { continue }
            var kind = LineKind.segment
            let tips = line.id == nil ? r.axisTips().filter { $0.dir != nil }.map(\.tip) : r.plan.arrows.filter { $0.id == line.id }.map(\.tip)
            if tips.contains(where: { $0.vec.distance(to: b) < 0.5 }) { kind = .vector }
            let p: UUID, q: UUID
            if let (x, y) = ends(line, a, b) { p = node(x); q = node(y) }
            else if case .line(let x, let d, let k)? = line.id.flatMap({ r.geometry[$0] }), !k.isFinite {
                // 直线、射线：只画图里这一段，两端是线上的点，拖定它的两个点时方向跟着变
                let u = project(x).vec, w = project(x + d).vec
                if u.distance(to: w) > 1 {
                    let (h, from) = host(node(x), node(x + d))
                    let flip = from != node(x)
                    func on(_ s: Vec2) -> Definition { let t = (s - u).dot(w - u) / (w - u).lengthSquared; return .pointOnLine(line: h, t: Self.clean(flip ? 1 - t : t)) }
                    p = u.distance(to: a) < 0.05 ? node(x) : helper(on(a)); q = helper(on(b))
                } else { p = node(at: first.a); q = node(at: last.b) }
            } else { p = node(at: first.a); q = node(at: last.b) }
            guard p != q else { continue }
            let runs = Self.runs(line.segments)
            if runs.count == 1 {
                stroke(.lineThrough(a: p, b: q, kind: kind), st, visible: runs[0].run.visible, owner: line.id)
                continue
            }
            let (h, from) = host(p, q)
            var x = p
            for (i, piece) in runs.enumerated() {
                let end: UUID
                if i == runs.count - 1 { end = q } else {
                    let t = (piece.run.b - a).dot(b - a) / (b - a).lengthSquared
                    end = helper(.pointOnLine(line: h, t: Self.clean(from == p ? t : 1 - t)))
                }
                stroke(.lineThrough(a: x, b: end, kind: i == runs.count - 1 ? kind : .segment), st, visible: piece.run.visible, owner: line.id)
                x = end
            }
        }
    }

    // MARK: 圆

    /// 一圈点拟合出的椭圆（屏幕坐标）；压成一条线时 b 为 0
    struct Ellipse {
        var center: Vec2, axis: Vec2, a: Double, b: Double

        init?(_ pts: [Vec2]) {
            guard pts.count >= 12 else { return nil }
            let n = Double(pts.count), c = pts.reduce(.zero, +) / n
            var xx = 0.0, xy = 0.0, yy = 0.0
            for p in pts { let d = p - c; xx += d.x * d.x / n; xy += d.x * d.y / n; yy += d.y * d.y / n }
            // 先按散布的方向和大小把它变得接近单位圆，再拟合，扁的椭圆也算得准
            let angle = atan2(2 * xy, xx - yy) / 2, u = Vec2(cos(angle), sin(angle)), v = u.perp
            func spread(_ w: Vec2) -> Double { max(0, w.x * w.x * xx + 2 * w.x * w.y * xy + w.y * w.y * yy).squareRoot() * 2.0.squareRoot() }
            let su = spread(u), sv = spread(v)
            guard su > 0.5 else { return nil }
            if sv < 0.3 {
                let t = pts.map { ($0 - c).dot(u) }, lo = t.min()!, hi = t.max()!
                center = c + u * ((lo + hi) / 2); axis = u; a = (hi - lo) / 2; b = 0
                return
            }
            // A x² + B xy + C y² + D x + E y = 1
            var m = [[Double]](repeating: [Double](repeating: 0, count: 6), count: 5)
            let q = pts.map { Vec2(($0 - c).dot(u) / su, ($0 - c).dot(v) / sv) }
            for p in q {
                let row = [p.x * p.x, p.x * p.y, p.y * p.y, p.x, p.y]
                for i in 0..<5 { for j in 0..<5 { m[i][j] += row[i] * row[j] }; m[i][5] += row[i] }
            }
            for i in 0..<5 {
                guard let k = (i..<5).max(by: { abs(m[$0][i]) < abs(m[$1][i]) }), abs(m[k][i]) > 1e-9 else { return nil }
                m.swapAt(i, k)
                for j in 0..<5 where j != i { let f = m[j][i] / m[i][i]; for l in i..<6 { m[j][l] -= f * m[i][l] } }
            }
            let s = (0..<5).map { m[$0][5] / m[$0][$0] }
            guard q.allSatisfy({ abs(s[0] * $0.x * $0.x + s[1] * $0.x * $0.y + s[2] * $0.y * $0.y + s[3] * $0.x + s[4] * $0.y - 1) < 0.02 }) else { return nil }
            // 换回屏幕坐标的二次型，求中心和两条半轴
            let A = s[0] / (su * su), B = s[1] / (su * sv), C = s[2] / (sv * sv), D = s[3] / su, E = s[4] / sv
            let det = 4 * A * C - B * B
            guard det > 0, A > 0 else { return nil }
            let x0 = (B * E - 2 * C * D) / det, y0 = (B * D - 2 * A * E) / det
            let k = 1 + A * x0 * x0 + B * x0 * y0 + C * y0 * y0
            let mean = (A + C) / 2, dev = hypot((A - C) / 2, B / 2)
            guard mean - dev > 0, k > 0 else { return nil }
            a = (k / (mean - dev)).squareRoot(); b = (k / (mean + dev)).squareRoot()
            let phi = atan2(B, A - C) / 2 + .pi / 2     // 系数小的方向是长轴
            axis = u * cos(phi) + v * sin(phi)
            center = c + u * x0 + v * y0
        }
    }

    /// 立体上的一圈
    private struct Round { var ellipse: Ellipse, lines: [SpacePlan.Line], ring: Int }
    /// 圆柱、圆锥、圆台的底面圆，球的轮廓和赤道；认不出椭圆时为 nil
    private func rounds(_ id: UUID, _ m: SpaceMesh) -> [Round]? {
        let lines = r.plan.lines.filter { $0.id == id && !$0.segments.isEmpty }
        var groups: [[SpacePlan.Line]] = [[], []]
        switch m.surface {
        case .sphere?: for l in lines { if case .contour = l.source { groups[0].append(l) } else { groups[1].append(l) } }
        case .revolution(_, _, _, _, let top)?:
            let n = top == 0 ? m.vertices.count - 1 : m.vertices.count / 2
            for l in lines { if case .edge(let e) = l.source { groups[e.a < n && e.b < n ? 0 : 1].append(l) } }
        case nil: return nil
        }
        var out: [Round] = []
        for (i, g) in groups.enumerated() where !g.isEmpty {
            guard let e = Ellipse(g.map { $0.segments[0].a.vec }) else { return nil }
            out.append(Round(ellipse: e, lines: g, ring: i))
        }
        return out
    }

    /// 椭圆上的弧：整圈一种线型就是一个椭圆，否则是藏起来的椭圆和它上面的几段弧。返回整个椭圆（压成线段时没有）
    private mutating func round(_ e: Ellipse, _ lines: [SpacePlan.Line], _ st: Style, owner: UUID, fill: Double) -> (id: UUID, filled: Bool)? {
        let runs = Self.runs(lines.flatMap(\.segments), closed: true)
        let draws = st.lineWidth > 0
        func at(_ v: Vec2) -> CGPoint { CGPoint(x: v.x, y: v.y) }
        if e.b < 0.3 {
            if draws {
                let p = node(at: at(e.center - e.axis * e.a)), q = node(at: at(e.center + e.axis * e.a))
                stroke(.lineThrough(a: p, b: q, kind: .segment), st, visible: runs.contains { $0.run.visible }, owner: owner)
            }
            return nil
        }
        let circle = e.a - e.b < 1e-3 * e.a
        let d: Definition
        if circle {
            d = .circle(center: node(at: at(e.center)), through: helper(Self.free(world(at(e.center + e.axis * e.a)))))
        } else {
            let c = (e.a * e.a - e.b * e.b).squareRoot()
            d = .ellipse(f1: helper(Self.free(world(at(e.center + e.axis * c)))), f2: helper(Self.free(world(at(e.center - e.axis * c)))),
                         through: helper(Self.free(world(at(e.center + e.axis.perp * e.b)))))
        }
        if runs.count == 1, draws || fill > 0 {
            var s = runs[0].run.visible ? st : behind(st)
            if !runs[0].run.visible && !r.scene.axes.dashHidden { s.lineWidth = 0 }
            s.fillOpacity = fill
            let id = add(d, style: s, owner: owner)
            return (id, true)
        }
        let host = helper(d)
        guard draws else { return (host, false) }
        // 参数从长轴（f1 那边）逆时针量，和 ConicGeom.ellipse 一致
        func angle(_ v: Vec2) -> Double {
            let d = v - e.center
            return circle ? atan2(d.y, d.x) : atan2(d.dot(e.axis.perp) / e.b, d.dot(e.axis) / e.a)
        }
        var cuts: [(Vec2, UUID)] = []
        func cut(_ v: Vec2) -> UUID {
            if let c = cuts.first(where: { $0.0.distance(to: v) < 0.01 }) { return c.1 }
            let t = Self.clean(angle(v)), id = helper(circle ? .pointOnCircle(circle: host, angle: t) : .pointOnCurve(curve: host, t: t))
            cuts.append((v, id))
            return id
        }
        for (run, pts) in runs {
            var turn = 0.0
            for (p, q) in zip(pts, pts.dropFirst()) { turn += (p - e.center).cross(q - e.center) }
            let (from, to) = turn >= 0 ? (run.a, run.b) : (run.b, run.a), x = cut(from), y = cut(to)
            if circle, case .circle(let c, _) = d { stroke(.arc(center: c, start: x, end: y, sector: false), st, visible: run.visible, owner: owner) }
            else { stroke(.curvePiece(curve: host, from: x, to: y, hintFrom: angle(from), hintTo: angle(to)), st, visible: run.visible, owner: owner) }
        }
        return (host, false)
    }

    // MARK: 面

    private mutating func fills() {
        var seen = Set<UUID>()
        // 看得见的边界完整的多边形连同描边做成一个对象
        for f in r.plan.faces {
            guard let o = objs[f.id], !kept.contains(o.id) else { continue }
            switch r.geometry[o.id] ?? .undefined {
            case .solid(let m) where m.surface != nil:
                if seen.insert(o.id).inserted { solid(o, m) }
            case .solid(let m):
                let alpha = o.style.fillOpacity * 0.55
                if alpha > 0.001, m.faces.indices.contains(f.index) { face(m.faces[f.index].map { node(m.vertices[$0]) }, alpha, o) }
            case .polygon, .plane:
                guard seen.insert(o.id).inserted else { continue }
                polygon(o)
            case .net:
                if o.style.fillOpacity > 0.001 { face(f.points.map { node(at: $0) }, o.style.fillOpacity, o) }
            default: break
            }
        }
        // 正对着看成一条线的多边形、没有面的立体：边照样画
        for o in r.scene.objects where !o.hidden && !kept.contains(o.id) && !seen.contains(o.id) {
            if case .solid(let m)? = r.geometry[o.id], m.surface != nil { solid(o, m) }
        }
    }
    private mutating func face(_ ids: [UUID], _ alpha: Double, _ o: SpaceObject) {
        var ids = ids
        ids = ids.indices.filter { ids[$0] != ids[($0 + 1) % ids.count] }.map { ids[$0] }
        guard ids.count >= 3 else { return }
        var st = Style(color: o.style.color, lineWidth: 0, fillOpacity: min(alpha, 0.9))
        st.pattern = o.style.pattern
        add(.polygon(points: ids), style: st, owner: o.id)
    }

    private mutating func polygon(_ o: SpaceObject) {
        let pts = r.scene.outline(of: o, r.geometry), lines = r.plan.lines.filter { $0.id == o.id }
        var st = style(o, .boundary(0))
        if pts.count > 12 {
            guard let e = Ellipse(screen(pts)) else { return }
            outlined.insert(o.id)
            guard let (id, filled) = round(e, lines, st, owner: o.id, fill: o.style.fillOpacity), !filled, o.style.fillOpacity > 0.001 else { return }
            region([id], o, o.style.fillOpacity)
            return
        }
        let whole = lines.allSatisfy { Self.runs($0.segments).allSatisfy { $0.run.visible } }
        let ids = pts.map { node($0) }
        if whole, Set(ids).count == ids.count {
            outlined.insert(o.id)
            st.fillOpacity = min(o.style.fillOpacity, 0.9)
            if st.fillOpacity > 0.001 || st.lineWidth > 0 { add(.polygon(points: ids), style: st, owner: o.id) }
        } else if o.style.fillOpacity > 0.001 { face(ids, o.style.fillOpacity, o) }
    }

    /// 圆柱、圆锥、圆台、球。凸的立体前后两层面叠起来，就是整个轮廓里填深一些的颜色
    private mutating func solid(_ o: SpaceObject, _ m: SpaceMesh) {
        guard let rounds = rounds(o.id, m) else { return }
        let one = min(o.style.fillOpacity * 0.55, 0.9), alpha = one > 0.001 ? 1 - (1 - one) * (1 - one) : 0
        let st = style(o, .line)
        if case .sphere? = m.surface {
            for x in rounds {
                guard let (id, filled) = round(x.ellipse, x.lines, st, owner: o.id, fill: x.ring == 0 ? alpha : 0) else { continue }
                if x.ring == 0, !filled, alpha > 0 { region([id], o, alpha) }
            }
            return
        }
        var curves: [UUID] = []
        for x in rounds { if let (id, _) = round(x.ellipse, x.lines, st, owner: o.id, fill: 0) { curves.append(id) } }
        guard alpha > 0 else { return }
        // 两条母线的端点围成的四边形（圆锥是三角形），加上两个底面，正好是整个轮廓。
        // 母线和椭圆只在一点相切，只用母线围会差一丝合不拢
        var sides: [(UUID, UUID)] = []
        for case .generator(let p, let q) in m.surface?.contours(in: r.scene.view) ?? [] { sides.append((node(p), node(q))) }
        guard sides.count == 2 else {
            // 正对着底面：大圆就是整个轮廓
            if let i = rounds.indices.max(by: { rounds[$0].ellipse.a < rounds[$1].ellipse.a }), curves.indices.contains(i) { region([curves[i]], o, alpha) }
            return
        }
        var ids = [sides[0].0, sides[0].1, sides[1].1, sides[1].0]
        ids = ids.indices.filter { ids[$0] != ids[($0 + 1) % 4] }.map { ids[$0] }
        guard ids.count >= 3 else { return }
        if curves.isEmpty { return face(ids, alpha, o) }     // 正对着侧面，底面都是线段
        curves.append(helper(.polygon(points: ids)))
        region(curves, o, alpha)
    }

    /// 这些线围成的所有地方
    private mutating func region(_ curves: [UUID], _ o: SpaceObject, _ alpha: Double) {
        let g = Solver.evaluate(sketch)
        let list = curves.compactMap { id in g[id].map { (id, $0) } }
        let (lo, hi) = RegionArrangement.box(for: list.map(\.1))
        let arr = RegionArrangement(curves: list, lo: lo, hi: hi)
        let least = 1 / (unit * unit)      // 不到一个屏幕点大的碎块不管
        let faces = arr.faces.filter { $0.area > least }
        guard !faces.isEmpty else { return }
        var st = Style(color: o.style.color, lineWidth: 0, fillOpacity: min(alpha, 0.9))
        st.pattern = o.style.pattern
        add(.fillRegion(curves: curves, seeds: faces.map(\.inner), sides: faces.map { arr.sides(of: $0.inner, curves) }), style: st, owner: o.id)
    }

    // MARK: 角

    private mutating func angle(_ o: SpaceObject, _ k: SpaceAngle) {
        let lines = r.plan.lines.filter { $0.id == o.id && $0.source == .mark }
        let count = k.value == 90 ? 2 : k.mark(radius: 1).count - 1
        var st = o.style
        st.fillOpacity = 0
        // 直角的小方块：三个点跟着角的顶点走
        func corner(_ p: Vec3, _ part: ArraySlice<SpacePlan.Line>) {
            let pts = part.compactMap { $0.segments.first?.a } + (part.last?.segments.last.map { [$0.b] } ?? [])
            guard pts.count == 3, st.lineWidth > 0 else { return }
            let c = node(p), at = world(project(p))
            let ids = pts.map { s -> UUID in
                let d = world(s) - at
                return helper(.polarPoint(origin: c, r: AxesLayoutFormat.format(d.length, decimals: 6), angle: AxesLayoutFormat.format(atan2(d.y, d.x) * 180 / .pi, decimals: 6)))
            }
            for (a, b) in zip(ids, ids.dropFirst()) { stroke(.lineThrough(a: a, b: b, kind: .segment), st, visible: true, owner: o.id) }
        }
        if k.value == 90 { corner(k.vertex, lines.prefix(2)) }
        else {
            let v = node(k.vertex)
            func arm(_ dir: Vec3) -> UUID {
                func on(_ p: Vec3) -> Bool { let d = p - k.vertex; return d.dot(dir) > 1e-4 && d.cross(dir).length < 1e-6 * max(1, d.length) }
                if let n = nodes.first(where: { $0.p3.map(on) == true }) { return n.id }
                for h in k.helpers { for p in [h.a, h.b] where on(p) { return node(p) } }
                return node(k.vertex + dir)
            }
            let c = project(k.vertex).vec
            let pts = lines.prefix(count).compactMap { $0.segments.first?.a.vec }
            guard let first = pts.first, let last = pts.last, pts.count > 1 else { return }
            let radius = pts.reduce(0) { $0 + $1.distance(to: c) } / Double(pts.count)
            let (a, b) = (first - c).cross(last - c) >= 0 ? (arm(k.u), arm(k.v)) : (arm(k.v), arm(k.u))
            guard radius > 1, a != b else { return }
            var s = o.style
            s.marks = 1
            s.rightAngle = false
            var label = o.label
            // 平面上量出来的不是空间里的角，度数写死
            label.text = Self.text(o, r.context)
            add(.angleMark(a: a, vertex: v, c: b, radius: (radius * 10).rounded() / 10), style: s, label: label, owner: o.id)
            labelled.insert(o.id)
        }
        if let right = k.right, lines.count >= count + 2 { corner(right.corner, lines.suffix(2)) }
    }

    // MARK: 文字

    /// 标注已经跟着对象走的
    private var labelled = Set<UUID>()

    private mutating func texts() {
        let at = r.labelOrigins()
        func put(_ s: String, _ p: CGPoint, _ size: Double, _ color: RGBA?) {
            let w = world(p)
            let id = sketch.add(.text(x: Self.clean(w.x), y: Self.clean(w.y)), label: LabelSpec(text: s, visible: true, offset: .zero, fontSize: size, color: color))
            made.append(id)
        }
        for o in r.scene.objects where o.label.visible && !o.hidden && !labelled.contains(o.id) && !kept.contains(o.id) && namedPoints[o.id] == nil {
            guard o.definition.kind != .point, let p = at[o.id] else { continue }
            put(Self.text(o, r.context), p, o.label.fontSize, o.label.color)
        }
        for a in r.plan.arrows {
            if let id = a.id, let name = a.label, let p = at[SpaceRenderer.arrowLabelID(id, name)] { put(name, p, SpaceRenderer.nameSize, objs[id]?.style.color ?? SpaceRenderer.axisColor) }
        }
        guard r.scene.axes.showAxes else { return }
        for (id, name) in zip(SpaceRenderer.axisLabels + [SpaceRenderer.originLabel], SpaceRenderer.axisNames + ["O"]) {
            if let p = at[id] { put(name, p, name == "O" ? 17 : SpaceRenderer.nameSize, SpaceRenderer.axisColor) }
        }
        for t in r.ticks() {
            let a = node(at: CGPoint(x: t.at.x - t.normal.x * 3, y: t.at.y - t.normal.y * 3)), b = node(at: CGPoint(x: t.at.x + t.normal.x * 3, y: t.at.y + t.normal.y * 3))
            add(.lineThrough(a: a, b: b, kind: .segment), style: Style(color: SpaceRenderer.axisColor, lineWidth: 1.3), owner: nil)
            put(t.text, t.origin, SpaceRenderer.tickSize, SpaceRenderer.axisColor)
        }
    }

    /// 核对每个点落在该在的地方；对不上的改成自由点
    private mutating func settle() {
        let g = Solver.evaluate(sketch), tol = 0.05 / unit
        for n in nodes where g[n.id]?.asPoint.map({ $0.distance(to: n.at) > tol }) ?? true { sketch[n.id]?.definition = Self.free(n.at) }
    }

    // MARK: 留下的三维图

    /// 只看得见 kept 的场景：别的立体变透明，仍然挡得住后面的曲线
    private func remainder(_ spec: ImageSpec) -> ImageSpec? {
        guard var s = spec.space, let old = SpaceFigure.box(s) else { return nil }
        s.axes.showAxes = false
        for i in s.objects.indices where !kept.contains(s.objects[i].id) {
            s.objects[i].label.visible = false
            switch s.objects[i].definition.kind {
            case .solid, .polygon:
                s.objects[i].style.lineWidth = 0
                s.objects[i].style.fillOpacity = 0
            default: s.objects[i].hidden = true
            }
        }
        guard let new = SpaceFigure.box(s), old.width > 0 else { return nil }
        let k = spec.width / old.width
        var out = spec
        out.space = s
        out.follow = nil
        out.space?.id = UUID()
        out.center = spec.center + Vec2(new.midX - old.midX, new.midY - old.midY) * k
        out.width = new.width * k
        out.height = new.height * k
        return out
    }
}

extension EditorModel {
    /// 三维图变成普通的平面图形，一步撤销
    @discardableResult
    func flattenSpaceFigure(_ id: UUID) -> Bool {
        guard let f = SpaceFlattener(id, in: sketch, viewport: viewport), !f.made.isEmpty else {
            status.message = "这张三维图里没有能变成平面图形的内容"
            return false
        }
        cancelSession()
        tool = .select
        performKeepingLabels("转为平面图形") { $0 = f.sketch }
        selection = Set(f.made)
        status.message = "已转为平面图形：点、线、面都能单独改" + (f.left > 0 ? "；曲面、空间曲线变不了，仍是一张三维图" : "")
        return true
    }
}
