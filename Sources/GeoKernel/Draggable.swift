import Foundation

/// AI 画的图常常把每个点都写成算好的坐标：正方形是四个自由点，一拖就散。
/// 这里在图形一点不变的前提下，把这样的点换成真正的构造；改完再随便拖一下，看画了记号的关系还在不在
extension Sketch {
    public struct DragReport: Equatable, Sendable {
        /// 改了哪些点
        public var changed: [String] = []
        /// 拖动后会不成立、又不知道怎么改的
        public var loose: [String] = []
        /// 三个点的顺序写反、标成了大角的角标记
        public var angles: [String] = []
        public init(changed: [String] = [], loose: [String] = [], angles: [String] = []) { self.changed = changed; self.loose = loose; self.angles = angles }
        public var isEmpty: Bool { changed.isEmpty && loose.isEmpty && angles.isEmpty }
        /// 告诉 AI 的话
        public var text: String {
            var out = ""
            if !changed.isEmpty { out += "\n已把凑坐标的点换成构造，图形不变，拖动时关系保持（改脚本时照这样写）：" + changed.joined(separator: "；") }
            if !angles.isEmpty { out += "\n标成大角的角标记改标小于 180° 的那个（angleMark(A,V,C) 从 VA 逆时针转到 VC；真要标大角，把度数写进 label）：" + angles.joined(separator: "、") }
            if !loose.isEmpty { out += "\n拖动后会散的：" + loose.joined(separator: "；") + "。让其中一个点由别的点作出来（垂足、交点、圆规 compass、旋转 rotate……），不要写坐标" }
            return out
        }
    }

    /// among：只改这些点（往现成的图里加东西时，用户原来的点不动）；nil 为全部
    public mutating func makeDraggable(among: Set<UUID>? = nil) -> DragReport {
        guard space == nil, objects.count <= 400 else { return DragReport() }
        let angles = smallerAngles(among: among)
        let stuck = attachNumbers(among: among)
        let f = DragFixer(self, among)
        f.run()
        self = f.s
        f.report.changed += stuck
        f.report.angles = angles
        return f.report
    }

    /// AI 常把角的两条边写反，标出来是 300° 而不是 60°：对调。标注或旁边的字写着大于 180° 的度数时照画
    private mutating func smallerAngles(among: Set<UUID>?) -> [String] {
        let g = Solver.solve(self).geometry
        func degrees(_ t: String?) -> Double {
            let digits = (t ?? "").filter { $0.isASCII && ($0.isNumber || $0 == ".") }
            return Double(digits) ?? 0
        }
        let written: [Double] = objects.filter { !$0.hidden && $0.kind == .text }.map { degrees($0.label.text) }
        var out: [String] = []
        for i in objects.indices where among?.contains(objects[i].id) != false {
            guard case .angleMark(let a, let v, let c, let r) = objects[i].definition, case .angle(let m)? = g[objects[i].id], m.sweep > .pi + 1e-6 else { continue }
            let now = m.sweep * 180 / .pi, own = degrees(objects[i].label.text)
            if abs(own - now) < 1 || written.contains(where: { abs($0 - now) < 1 }) { continue }
            objects[i].definition = .angleMark(a: c, vertex: v, c: a, radius: r)
            out.append(objects[i].name)
        }
        return out
    }

    /// 单独放在角旁边的“45°”、边旁边的“3”：换成角标记、线段自己的标注，拖动时跟着走
    private mutating func attachNumbers(among: Set<UUID>?) -> [String] {
        let g = Solver.solve(self).geometry
        var out: [String] = [], gone = Set<UUID>()
        for t in objects where t.kind == .text && !t.hidden && t.animation == nil && among?.contains(t.id) != false {
            guard case .text(let at)? = g[t.id], let raw = t.label.text, !objects.contains(where: { $0.parents.contains(t.id) }) else { continue }
            let s = raw.filter { !" ${}\\,".contains($0) }
            if let r = s.range(of: "^circ") ?? s.range(of: "°"), r.upperBound == s.endIndex, let v = Double(s[..<r.lowerBound]) {
                let near = objects.indices.compactMap { i -> (Int, Double)? in
                    guard !objects[i].hidden, !objects[i].label.visible, case .angle(let a)? = g[objects[i].id], abs(abs(a.sweep) * 180 / .pi - v) < 0.6 else { return nil }
                    return (i, a.vertex.distance(to: at))
                }.min { $0.1 < $1.1 }
                guard let (i, d) = near, d < reach(g) * 0.35 else { continue }
                move(t, to: i); gone.insert(t.id)
                out.append("\(raw) 写在角标记 \(objects[i].name) 的标注里")
            } else if let v = Double(s), v > 0 {
                let near = objects.indices.compactMap { i -> (Int, Double)? in
                    guard !objects[i].hidden, !objects[i].label.visible, case .line(let l)? = g[objects[i].id], l.kind == .segment, abs(l.direction.length - v) < 0.01 * v else { return nil }
                    return (i, ((l.p + l.q) / 2).distance(to: at + Vec2(0.15, 0.15)))
                }.min { $0.1 < $1.1 }
                guard let (i, d) = near, d < min(0.8, v * 0.3) else { continue }
                move(t, to: i); gone.insert(t.id)
                out.append("\(raw) 写在线段 \(objects[i].name) 的标注里")
            }
        }
        objects.removeAll { gone.contains($0.id) }
        return out
    }
    private func reach(_ g: [UUID: Geometry]) -> Double {
        let ps = g.values.compactMap { $0.asPoint }
        guard let a = ps.map(\.x).min(), let b = ps.map(\.x).max(), let c = ps.map(\.y).min(), let d = ps.map(\.y).max() else { return 0 }
        return Vec2(b - a, d - c).length
    }
    private mutating func move(_ t: GeoObject, to i: Int) {
        objects[i].label.text = t.label.text
        objects[i].label.visible = true
        objects[i].label.auto = true
        objects[i].label.fontSize = t.label.fontSize
        if let c = t.label.color { objects[i].label.color = c } else if t.style.color != Style.default(for: t.definition).color { objects[i].label.color = t.style.color }
    }
}

private final class DragFixer {
    var s: Sketch
    var g: [UUID: Geometry]
    var report = Sketch.DragReport()
    /// 可以改的点：自由、没锁定，也不是迭代、按钮要用的
    private var open: Set<UUID>
    private let tol: Double

    init(_ sketch: Sketch, _ among: Set<UUID>?) {
        s = sketch
        g = Solver.solve(sketch).geometry
        let used = Set(sketch.objects.filter { $0.kind == .iteration || $0.kind == .button }.flatMap(\.parents))
        open = Set(sketch.objects.filter { o in
            guard case .freePoint = o.definition else { return false }
            return !o.locked && !used.contains(o.id) && among?.contains(o.id) != false
        }.map(\.id))
        var lo = Vec2(.infinity, .infinity), hi = Vec2(-.infinity, -.infinity)
        for case .point(let p) in g.values { lo = Vec2(min(lo.x, p.x), min(lo.y, p.y)); hi = Vec2(max(hi.x, p.x), max(hi.y, p.y)) }
        tol = max(1e-6, lo.x <= hi.x ? (hi - lo).length * 0.004 : 0)     // 写成两位小数的坐标也认得
    }

    func run() {
        guard !open.isEmpty else { return }
        incidence()
        quadrilaterals()
        marks()
    }

    // MARK: 小工具

    private func at(_ id: UUID) -> Vec2? { if case .point(let p)? = g[id] { return p }; return nil }
    private func name(_ id: UUID) -> String { s[id]?.name ?? "?" }
    private func free(_ id: UUID) -> Bool { if case .freePoint? = s[id]?.definition { return open.contains(id) }; return false }
    private func ends(_ o: GeoObject) -> (UUID, UUID)? { if case .lineThrough(let a, let b, _) = o.definition { return (a, b) }; return nil }
    private func index(_ id: UUID) -> Int { s.index(of: id) ?? 0 }

    /// 现成的过 a、b 的线，没有就加一条隐藏的线段
    private func line(_ a: UUID, _ b: UUID, in t: inout Sketch) -> UUID {
        if let o = t.objects.first(where: { ends($0).map { ($0.0 == a && $0.1 == b) || ($0.0 == b && $0.1 == a) } ?? false }) { return o.id }
        return helper(.lineThrough(a: a, b: b, kind: .segment), in: &t)
    }
    private func helper(_ d: Definition, in t: inout Sketch) -> UUID {
        let used = Set(t.objects.map(\.name)); var i = 1
        while used.contains("\(SmartSnap.helperPrefix)\(i)") { i += 1 }
        let o = GeoObject(name: "\(SmartSnap.helperPrefix)\(i)", definition: d, label: LabelSpec(visible: false), hidden: true)
        t.objects.append(o)
        return o.id
    }
    private func redefine(_ id: UUID, _ d: Definition, in t: inout Sketch) {
        guard let i = t.index(of: id) else { return }
        if t.objects[i].style == Style.default(for: t.objects[i].definition) { t.objects[i].style = Style.default(for: d) }
        t.objects[i].definition = d
    }

    /// 试着改：引用关系对、所有点都还在原来的位置才算数
    private func attempt(_ body: (inout Sketch) -> Bool) -> Bool {
        var t = s
        guard body(&t) else { return false }
        t.sortTopologically()
        guard t.isWellFormed else { return false }
        let h = Solver.solve(t).geometry
        for o in s.objects where o.kind == .point {
            guard let p = at(o.id) else { continue }
            guard case .point(let q)? = h[o.id], p.distance(to: q) <= tol else { return false }
        }
        s = t; g = h
        return true
    }

    /// 让点 p 落在曲线 c 上：自由点变成线上、圆上的点；已经在一条线、圆上的变成交点
    private func pin(_ p: UUID, to c: UUID, in t: inout Sketch) -> Bool {
        guard !t.ancestors(of: [c]).contains(p), let q = at(p) else { return false }
        var base: UUID?
        switch t[p]?.definition {
        case .freePoint?: break
        case .pointOnLine(let l, _)?: base = l
        case .pointOnCircle(let k, _)?: base = k
        default: return false
        }
        t.sortTopologically()
        let h = Solver.solve(t).geometry
        if let base {
            for branch in 0..<2 {
                redefine(p, .intersection(a: base, b: c, branch: branch), in: &t)
                var u = t
                u.sortTopologically()
                if case .point(let r)? = Solver.solve(u).geometry[p], r.distance(to: q) <= tol { return true }
            }
            return false
        }
        if let l = h[c]?.asLine { redefine(p, .pointOnLine(line: c, t: tidy(l.parameter(of: q))), in: &t); return true }
        if case .circle(let o, _)? = h[c] { redefine(p, .pointOnCircle(circle: c, angle: atan2(q.y - o.y, q.x - o.x)), in: &t); return true }
        return false
    }
    private func tidy(_ t: Double) -> Double { let r = (t * 1e6).rounded() / 1e6; return abs(r - t) < 1e-7 ? r : t }

    // MARK: 点在线上、圆上

    private func incidence() {
        for p in s.objects.map(\.id) where free(p) {
            guard let q = at(p) else { continue }
            let below = s.descendants(of: [p]).union([p])
            var hits: [(id: UUID?, a: UUID, b: UUID, dir: Vec2)] = [], round: UUID?
            // 隐藏的辅助直线可能穿过别的小图，不据此推断两图的自由点存在依赖。
            for o in s.objects where !o.hidden && !below.contains(o.id) {
                if let (a, b) = ends(o), let l = g[o.id]?.asLine, l.direction.length > tol {
                    let t = l.parameter(of: q)
                    if l.point(at: t).distance(to: q) <= tol, l.kind == .line || (t > 0.01 && (l.kind == .ray || t < 0.99)), !hits.contains(where: { parallel($0.dir, l.direction) }) { hits.append((o.id, a, b, l.direction)) }
                } else if case .circle(let c, let r)? = g[o.id], r > tol, abs(q.distance(to: c) - r) <= tol, round == nil { round = o.id }
            }
            // 边断成两截画：E 在 AB 上，画的是 AE 和 EB
            let near = s.objects.compactMap { o -> UUID? in o.hidden ? nil : ends(o).flatMap { $0.0 == p ? $0.1 : $0.1 == p ? $0.0 : nil } }.filter { !below.contains($0) }
            for (i, a) in near.enumerated() {
                for b in near[(i + 1)...] {
                    guard let u = at(a), let v = at(b), u.distance(to: q) > tol * 3, v.distance(to: q) > tol * 3, (u - q).dot(v - q) < 0 else { continue }
                    let l = LineGeom(p: u, q: v, kind: .segment)
                    if l.point(at: l.parameter(of: q)).distance(to: q) <= tol, !hits.contains(where: { parallel($0.dir, l.direction) }) { hits.append((nil, a, b, l.direction)) }
                }
            }
            guard !hits.isEmpty || round != nil else { continue }
            var said = ""
            let done = attempt { t in
                let on = hits.prefix(2).map { h in h.id ?? line(h.a, h.b, in: &t) }
                guard let first = on.first else { said = "圆 \(name(round!)) 上的点"; return pin(p, to: round!, in: &t) }
                let side = "\(name(hits[0].a))\(name(hits[0].b))"
                guard pin(p, to: first, in: &t) else { return false }
                if on.count > 1 { said = "\(side) 和 \(name(hits[1].a))\(name(hits[1].b)) 的交点"; return pin(p, to: on[1], in: &t) }
                if let k = round { said = "\(side) 和圆 \(name(k)) 的交点"; return pin(p, to: k, in: &t) }
                said = "\(side) 上的点"
                return true
            }
            if done { report.changed.append("\(name(p)) 是 \(said)") }
        }
    }
    private func parallel(_ a: Vec2, _ b: Vec2) -> Bool { abs(a.cross(b)) <= 0.004 * a.length * b.length }

    // MARK: 四边形

    private func sides() -> [UUID: Set<UUID>] {
        var near: [UUID: Set<UUID>] = [:]
        func join(_ a: UUID, _ b: UUID) { near[a, default: []].insert(b); near[b, default: []].insert(a) }
        for o in s.objects {
            if let (a, b) = ends(o) { join(a, b) }
            if case .polygon(let ps) = o.definition { for i in ps.indices { join(ps[i], ps[(i + 1) % ps.count]) } }
        }
        return near
    }

    private func quadrilaterals() {
        var again = true
        while again {
            again = false
            let near = sides(), points = s.objects.map(\.id).filter(free)
            guard points.count >= 4, points.count <= 60 else { return }
            let order = Dictionary(uniqueKeysWithValues: points.enumerated().map { ($1, $0) })
            func next(_ x: UUID) -> [UUID] { (near[x] ?? []).filter { order[$0] != nil }.sorted { order[$0]! < order[$1]! } }
            search: for a in points {
                for b in next(a) where order[b]! > order[a]! {
                    for c in next(b) where c != a && order[c]! > order[a]! {
                        for d in next(c) where d != a && d != b && order[d]! > order[a]! && near[d]!.contains(a) {
                            if quadrilateral(a, b, c, d) { again = true; break search }
                        }
                    }
                }
            }
        }
    }

    private func quadrilateral(_ a: UUID, _ b: UUID, _ c: UUID, _ d: UUID) -> Bool {
        guard let A = at(a), let B = at(b), let C = at(c), let D = at(d) else { return false }
        let u = B - A, v = D - A
        guard abs(u.cross(v)) > 0.02 * u.length * v.length, u.length > tol * 5, v.length > tol * 5 else { return false }
        var kind = ""
        let title = [a, b, c, d].map(name).joined()
        let done: Bool
        if (A + C).distance(to: B + D) <= tol * 2 {
            let square = abs(u.dot(v)) <= 0.004 * u.length * v.length, same = abs(u.length - v.length) <= tol
            done = attempt { t in
                if square, same {
                    kind = "正方形"
                    // 顶点按逆时针数
                    let (p, q, r, w) = u.cross(v) > 0 ? (a, b, c, d) : (b, a, d, c)
                    redefine(r, .regularVertex(a: p, b: q, n: 4, index: 2), in: &t)
                    redefine(w, .regularVertex(a: p, b: q, n: 4, index: 3), in: &t)
                    return true
                }
                kind = square ? "长方形" : same ? "菱形" : "平行四边形"
                if square {
                    let h = helper(.perpendicular(line: line(a, b, in: &t), point: a), in: &t)
                    guard pin(d, to: h, in: &t) else { return false }
                } else if same {
                    guard pin(d, to: helper(.circle(center: a, through: b), in: &t), in: &t) else { return false }
                }
                redefine(c, .transformed(source: b, transform: .translate(from: a, to: d), kind: .point), in: &t)
                return true
            }
        } else {
            // 梯形：一组对边平行，另一组不平行
            let one = parallel(u, C - D), two = parallel(v, C - B)
            guard one != two else { return false }
            kind = "梯形"
            done = attempt { t in
                // 平行于 AB 过 D，C 在上面；或平行于 AD 过 B，C 在上面
                let base = one ? line(a, b, in: &t) : line(a, d, in: &t)
                return pin(c, to: helper(.parallel(line: base, point: one ? d : b), in: &t), in: &t)
            }
        }
        if done { report.changed.append("\(kind) \(title) 拖动时保持是\(kind)") }
        return done
    }

    // MARK: 画了直角、相等记号的

    /// 随便拖一下所有能拖的点，relation 还成立吗。作不出来时不算
    private func survives(_ relation: ([UUID: Geometry]) -> Bool?) -> Bool {
        for round in 1...3 {
            var t = s, k = Double(round) * 0.7
            func jitter() -> Double { k += 2.399; return sin(k * 1.7) * 0.5 + (sin(k * 1.7) < 0 ? -0.3 : 0.3) }
            for i in t.objects.indices where !t.objects[i].locked {
                switch t.objects[i].definition {
                case .freePoint(let x, let y): t.objects[i].definition = .freePoint(x: x + jitter() * tol * 25, y: y + jitter() * tol * 25)
                case .pointOnLine(let l, let v): t.objects[i].definition = .pointOnLine(line: l, t: v + jitter() * 0.1)
                case .pointOnCircle(let c, let v): t.objects[i].definition = .pointOnCircle(circle: c, angle: v + jitter() * 0.2)
                default: break
                }
            }
            if relation(Solver.solve(t).geometry) == false { return false }
        }
        return true
    }

    private func marks() {
        for o in s.objects { if case .angleMark(let a, let v, let c, _) = o.definition { rightAngle(a, v, c) } }
        var groups: [Int: [(UUID, UUID)]] = [:]
        for o in s.objects where o.style.marks > 0 && !o.hidden { if let e = ends(o) { groups[o.style.marks, default: []].append(e) } }
        for (_, list) in groups.sorted(by: { $0.key < $1.key }) {
            for (i, e) in list.enumerated().dropFirst() { for f in list[..<i] where equal(f, e) { break } }
        }
    }

    private func isRight(_ a: UUID, _ v: UUID, _ c: UUID, _ h: [UUID: Geometry], _ slack: Double) -> Bool? {
        guard case .point(let A)? = h[a], case .point(let V)? = h[v], case .point(let C)? = h[c] else { return nil }
        let l = (A - V).length * (C - V).length
        return l < 1e-12 ? nil : abs((A - V).dot(C - V)) <= slack * l
    }

    private func rightAngle(_ a: UUID, _ v: UUID, _ c: UUID) {
        guard isRight(a, v, c, g, 0.006) == true, !survives({ isRight(a, v, c, $0, 0.006) }) else { return }
        // 垂足：V 在过 C（或 A）的线上，用 foot
        for (o, on) in [(a, c), (c, a)] {
            guard case .pointOnLine(let l, _)? = s[v]?.definition, open.contains(v), let e = s[l].flatMap(ends), let line = g[l]?.asLine, let q = at(on),
                  line.point(at: line.parameter(of: q)).distance(to: q) <= tol, !s.descendants(of: [v]).contains(o) else { continue }
            if attempt({ redefine(v, .footPoint(p: o, a: e.0, b: e.1), in: &$0); return true }) {
                report.changed.append("\(name(v)) 是从 \(name(o)) 作 \(name(e.0))\(name(e.1)) 的垂足")
                return
            }
        }
        for (x, o) in [(c, a), (a, c)].sorted(by: { index($0.0) > index($1.0) }) where open.contains(x) {
            let up = s.ancestors(of: [v, o])
            guard !up.contains(x) else { continue }
            if attempt({ t in pin(x, to: helper(.perpendicular(line: line(v, o, in: &t), point: v), in: &t), in: &t) }) {
                report.changed.append("∠\(name(a))\(name(v))\(name(c)) 拖动时保持直角")
                return
            }
        }
        report.loose.append("∠\(name(a))\(name(v))\(name(c)) 标了直角，拖动后不再是直角")
    }

    /// 两条画了同样记号的线段。返回真：处理过了，不用再和别的比
    private func equal(_ f: (UUID, UUID), _ e: (UUID, UUID)) -> Bool {
        func same(_ h: [UUID: Geometry], _ slack: Double) -> Bool? {
            guard case .point(let a)? = h[f.0], case .point(let b)? = h[f.1], case .point(let c)? = h[e.0], case .point(let d)? = h[e.1] else { return nil }
            return abs(a.distance(to: b) - c.distance(to: d)) <= slack
        }
        guard same(g, tol) == true, !survives({ same($0, tol * 0.5) }) else { return same(g, tol) == true }
        let title = "\(name(f.0))\(name(f.1)) = \(name(e.0))\(name(e.1))"
        // 中点
        for (m, a, b) in [(f.0, f.1, e), (f.1, f.0, e)].compactMap({ m, a, e in m == e.0 ? (m, a, e.1) : m == e.1 ? (m, a, e.0) : nil }) {
            guard open.contains(m), case .pointOnLine(let l, _)? = s[m]?.definition, let x = s[l].flatMap(ends), Set([x.0, x.1]) == Set([a, b]) else { continue }
            if attempt({ redefine(m, .midpoint(a: x.0, b: x.1), in: &$0); return true }) { report.changed.append("\(name(m)) 是 \(name(x.0))\(name(x.1)) 的中点"); return true }
        }
        // 一个端点用圆规截：到另一端的距离等于另一条
        for (x, center, other) in [(e.1, e.0, f), (e.0, e.1, f), (f.1, f.0, e), (f.0, f.1, e)].sorted(by: { index($0.0) > index($1.0) }) where open.contains(x) {
            guard !s.ancestors(of: [center, other.0, other.1]).union([center, other.0, other.1]).contains(x) else { continue }
            if attempt({ t in pin(x, to: helper(.compassCircle(center: center, a: other.0, b: other.1), in: &t), in: &t) }) { report.changed.append("拖动时保持 \(title)"); return true }
        }
        report.loose.append("\(title) 画了相等的记号，拖动后不再相等")
        return true
    }
}
