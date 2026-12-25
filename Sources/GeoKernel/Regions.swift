import Foundation

// MARK: - 曲线围成的区域（填充工具）
//
// 像油漆桶一样“点哪块填哪块”，但算的是矢量的边界：
// 1. 每条曲线折成折线（圆 720 段，函数图像、圆锥曲线按参数取样，直线裁到一个大框里）；
// 2. 所有折线两两求交、在交点处切开，建成平面图，去掉伸出去的线头（只连着一条边的点）；
// 3. 沿边走一圈得到所有的环：逆时针的环围出一块面，顺时针的是一组连在一起的线的外轮廓（放在别的面里就是洞）；
// 4. 包含点击位置的最小的逆时针环就是那块面，落在它里面、又不在更小的面里的外轮廓是它的洞。
// 填充对象记下围成它的曲线、它在每条曲线的哪一侧、点击的位置；拖动后重新求，按“在哪一侧”认出原来那一块。

public struct RegionArrangement: Sendable {
    /// 一块面：第一个环是外边界（逆时针），其余是洞（顺时针）
    public struct Face: Equatable, Sendable {
        public var loops: [[Vec2]]
        /// 围成这块面的曲线（包括洞的边界）
        public var curves: Set<UUID>
        public var area: Double
        /// 面里面的一个点（不在边界、洞里）
        public var inner: Vec2
    }

    struct Cycle {
        var pts: [Vec2]
        var area: Double
        var curves: Set<UUID>
        var component: Int
        var lo: Vec2, hi: Vec2
    }

    let cycles: [Cycle]
    /// 各曲线的折线（判断“在哪一侧”用）
    let polylines: [UUID: [(pts: [Vec2], closed: Bool)]]

    /// curves：参与的曲线；lo、hi：直线、射线裁到这个框（面要完整落在框里才算）
    public init(curves: [(UUID, Geometry)], lo: Vec2, hi: Vec2) {
        var polys: [UUID: [(pts: [Vec2], closed: Bool)]] = [:]
        for (id, g) in curves {
            let p = Self.polylines(g, lo: lo, hi: hi)
            if !p.isEmpty { polys[id, default: []] += p }
        }
        polylines = polys
        cycles = Self.build(polys, simple: Set(curves.filter { Self.isSimple($0.1) }.map(\.0)), lo: lo, hi: hi)
    }

    // MARK: 折线

    static func polylines(_ g: Geometry, lo: Vec2, hi: Vec2) -> [(pts: [Vec2], closed: Bool)] {
        let size = max(hi.x - lo.x, hi.y - lo.y)
        func inBox(_ p: Vec2) -> Bool { p.x >= lo.x - size && p.x <= hi.x + size && p.y >= lo.y - size && p.y <= hi.y + size }
        /// 按参数取样；出了框、取不到值、跳得太远时断开
        func sampled(_ point: (Double) -> Vec2?, _ dom: ClosedRange<Double>, _ n: Int, closed: Bool) -> [(pts: [Vec2], closed: Bool)] {
            var out: [(pts: [Vec2], closed: Bool)] = [], cur: [Vec2] = []
            let jump = size * 0.5
            for i in 0...n {
                let t = dom.lowerBound + (dom.upperBound - dom.lowerBound) * Double(i) / Double(n)
                guard let p = point(t), p.x.isFinite, p.y.isFinite, inBox(p) else {
                    if cur.count > 1 { out.append((cur, false)) }
                    cur = []
                    continue
                }
                if let last = cur.last, last.distance(to: p) > jump {
                    if cur.count > 1 { out.append((cur, false)) }
                    cur = []
                }
                cur.append(p)
            }
            if cur.count > 1 { out.append((cur, false)) }
            // 一整圈没断开：闭合
            if closed, out.count == 1, out[0].pts.count == n + 1 { return [(Array(out[0].pts.dropLast()), true)] }
            return out
        }
        switch g {
        case .line(let l):
            switch l.kind {
            case .segment, .vector: return l.p.distance(to: l.q) > 1e-12 ? [([l.p, l.q], false)] : []
            case .ray, .line:
                let d = l.direction.normalized
                guard d.length > 0.5 else { return [] }
                let far = (hi - lo).length * 4 + (l.p - (lo + hi) / 2).length
                let a = l.kind == .ray ? l.p : l.p - d * far
                return [([a, l.p + d * far], false)]
            }
        case .circle(let c, let r):
            guard r > 1e-12 else { return [] }
            return [((0..<720).map { c + Vec2(cos(2 * .pi * Double($0) / 720), sin(2 * .pi * Double($0) / 720)) * r }, true)]
        case .polygon(let pts):
            return pts.count >= 3 ? [(pts, true)] : []
        case .arc(let a):
            let n = max(8, Int(a.sweep / (2 * .pi) * 720))
            let arc = (0...n).map { a.point(at: a.start + a.sweep * Double($0) / Double(n)) }
            if a.sector { return [([a.center] + arc, true)] }
            return [(arc, false)]
        case .conic(let k):
            let closed = k.kind == .ellipse
            return k.domains().flatMap { sampled({ k.point(at: $0) }, $0, closed ? 720 : 3000, closed: closed) }
        case .function(let f):
            if f.isBaseGraph {
                let a = max(f.tMin ?? (lo.x - size), lo.x - size), b = min(f.tMax ?? (hi.x + size), hi.x + size)
                guard b > a else { return [] }
                return sampled({ f.point(at: $0) }, a...b, 3000, closed: false)
            }
            guard let a = f.tMin, let b = f.tMax, b > a else { return [] }
            let s = sampled({ f.point(at: $0) }, a...b, 3000, closed: false)
            // 首尾相接的参数曲线（圆、心形线……）
            if s.count == 1, let p = s[0].pts.first, let q = s[0].pts.last, p.distance(to: q) < 1e-9 * max(1, size) {
                return [(Array(s[0].pts.dropLast()), true)]
            }
            return s
        case .solid(let sg):
            var out: [(pts: [Vec2], closed: Bool)] = sg.segments.map { ([$0.a, $0.b], false) }
            for a in sg.arcs { out.append(((0...96).map { a.point(a.t0 + (a.t1 - a.t0) * Double($0) / 96) }, false)) }
            return out
        default:
            return []
        }
    }

    // MARK: 平面图

    private struct Seg { var a: Vec2, b: Vec2, id: UUID }

    /// 不会和自己相交的曲线：它的各小段之间不用求交（函数图像有几千段，占了绝大部分时间）
    static func isSimple(_ g: Geometry) -> Bool {
        switch g {
        case .line, .circle, .conic: return true
        case .arc(let a): return !a.sector && abs(a.sweep) < 2 * .pi
        case .function(let f): return f.isBaseGraph
        default: return false
        }
    }

    static func build(_ polys: [UUID: [(pts: [Vec2], closed: Bool)]], simple: Set<UUID> = [], lo: Vec2, hi: Vec2) -> [Cycle] {
        var segs: [Seg] = [], owner: [Int] = []       // 属于哪条不自交的曲线；其他的各段都不同，照样两两比
        for (n, (id, list)) in polys.enumerated() {
            for (pts, closed) in list {
                for i in 0..<(closed ? pts.count : pts.count - 1) {
                    let a = pts[i], b = pts[(i + 1) % pts.count]
                    if a.distance(to: b) > 0 { owner.append(simple.contains(id) ? n : -1 - segs.count); segs.append(Seg(a: a, b: b, id: id)) }
                }
            }
        }
        guard segs.count >= 2 else { return [] }
        var bl = segs[0].a, bh = segs[0].a
        for s in segs { for p in [s.a, s.b] { bl = Vec2(min(bl.x, p.x), min(bl.y, p.y)); bh = Vec2(max(bh.x, p.x), max(bh.y, p.y)) } }
        let span = max(bh.x - bl.x, bh.y - bl.y, 1e-9)
        let eps = span * 1e-10

        // 1. 两两求交（按格子分组，只比较同一格里的）
        var splits = segs.map { _ in [0.0, 1.0] }
        let cells = max(1, min(400, Int(Double(segs.count).squareRoot())))
        let cw = span / Double(cells) + 1e-12
        var grid: [Int: [Int]] = [:]
        func cell(_ x: Double, _ y: Double) -> (Int, Int) { (min(cells - 1, max(0, Int(limited: (x - bl.x) / cw))), min(cells - 1, max(0, Int(limited: (y - bl.y) / cw)))) }
        for (i, s) in segs.enumerated() {
            let (x0, y0) = cell(min(s.a.x, s.b.x) - eps, min(s.a.y, s.b.y) - eps), (x1, y1) = cell(max(s.a.x, s.b.x) + eps, max(s.a.y, s.b.y) + eps)
            for x in x0...x1 { for y in y0...y1 { grid[x * cells + y, default: []].append(i) } }
        }
        var tested = Set<Int64>()
        for list in grid.values where list.count > 1 {
            for ii in 0..<list.count {
                for jj in (ii + 1)..<list.count {
                    let i = min(list[ii], list[jj]), j = max(list[ii], list[jj])
                    if owner[i] == owner[j] { continue }
                    guard tested.insert(Int64(i) * Int64(segs.count) + Int64(j)).inserted else { continue }
                    intersect(segs[i], segs[j], eps) { t, u in
                        splits[i].append(t)
                        splits[j].append(u)
                    }
                }
            }
        }

        // 2. 顶点（近到 eps 的算同一个）、边
        var verts: [Vec2] = []
        var index: [Int64: [Int]] = [:]
        let q = eps * 100
        func key(_ x: Int64, _ y: Int64) -> Int64 { x &* 73_856_093 ^ y &* 19_349_663 }
        func vertex(_ p: Vec2) -> Int {
            let kx = Int64(limited: (p.x / q).rounded()), ky = Int64(limited: (p.y / q).rounded())
            for dx in -1...1 { for dy in -1...1 {
                for v in index[key(kx + Int64(dx), ky + Int64(dy))] ?? [] where verts[v].distance(to: p) <= q { return v }
            } }
            verts.append(p)
            index[key(kx, ky), default: []].append(verts.count - 1)
            return verts.count - 1
        }
        var edges: [Int64: (u: Int, v: Int, ids: Set<UUID>)] = [:]
        for (i, s) in segs.enumerated() {
            let ts = Array(Set(splits[i].map { min(1, max(0, $0)) })).sorted()
            var prev = vertex(s.a)
            for t in ts.dropFirst() {
                let v = t >= 1 ? vertex(s.b) : vertex(s.a + (s.b - s.a) * t)
                if v != prev {
                    let (u, w) = (min(prev, v), max(prev, v))
                    let k = Int64(u) * Int64(Int32.max) + Int64(w)
                    edges[k, default: (u, w, [])].ids.insert(s.id)
                }
                prev = v
            }
        }

        // 3. 去掉线头
        var adj = Array(repeating: Set<Int>(), count: verts.count)
        var ids: [Int64: Set<UUID>] = [:]
        func ek(_ a: Int, _ b: Int) -> Int64 { Int64(min(a, b)) * Int64(Int32.max) + Int64(max(a, b)) }
        for e in edges.values { adj[e.u].insert(e.v); adj[e.v].insert(e.u); ids[ek(e.u, e.v)] = e.ids }
        var stack = adj.indices.filter { adj[$0].count == 1 }
        while let v = stack.popLast() {
            guard adj[v].count == 1, let w = adj[v].first else { continue }
            adj[v].removeAll(); adj[w].remove(v)
            if adj[w].count == 1 { stack.append(w) }
        }

        // 4. 连通分量
        var comp = Array(repeating: -1, count: verts.count), nc = 0
        for s in adj.indices where comp[s] < 0 && !adj[s].isEmpty {
            var st = [s]; comp[s] = nc
            while let v = st.popLast() { for w in adj[v] where comp[w] < 0 { comp[w] = nc; st.append(w) } }
            nc += 1
        }

        // 5. 绕点按角度排好，沿边走环（面在左手边）
        let around: [[Int]] = adj.indices.map { v in
            adj[v].sorted { atan2(verts[$0].y - verts[v].y, verts[$0].x - verts[v].x) < atan2(verts[$1].y - verts[v].y, verts[$1].x - verts[v].x) }
        }
        var pos: [Int64: Int] = [:]   // (v, w) → w 在 around[v] 里的位置
        for v in around.indices { for (k, w) in around[v].enumerated() { pos[Int64(v) * Int64(Int32.max) + Int64(w)] = k } }
        var used = Set<Int64>()
        var cycles: [Cycle] = []
        for u in around.indices {
            for v in around[u] {
                var a = u, b = v
                guard !used.contains(Int64(a) * Int64(Int32.max) + Int64(b)) else { continue }
                var loop: [Int] = [], curves = Set<UUID>()
                var guardCount = 0
                while used.insert(Int64(a) * Int64(Int32.max) + Int64(b)).inserted {
                    loop.append(a)
                    curves.formUnion(ids[ek(a, b)] ?? [])
                    // 到了 b：从来的方向顺时针转到的下一条边
                    let list = around[b], k = pos[Int64(b) * Int64(Int32.max) + Int64(a)] ?? 0
                    let c = list[(k - 1 + list.count) % list.count]
                    a = b; b = c
                    guardCount += 1
                    if guardCount > edges.count * 2 + 10 { break }
                }
                guard loop.count >= 3 else { continue }
                let pts = loop.map { verts[$0] }
                var area = 0.0
                for i in pts.indices { area += pts[i].cross(pts[(i + 1) % pts.count]) }
                var l = pts[0], h = pts[0]
                for p in pts { l = Vec2(min(l.x, p.x), min(l.y, p.y)); h = Vec2(max(h.x, p.x), max(h.y, p.y)) }
                cycles.append(Cycle(pts: pts, area: area / 2, curves: curves, component: comp[u], lo: l, hi: h))
            }
        }
        return cycles
    }

    /// 两条线段的交点（含端点、部分重合）：回调两条线段上的参数
    private static func intersect(_ s: Seg, _ t: Seg, _ eps: Double, _ hit: (Double, Double) -> Void) {
        let d = s.b - s.a, e = t.b - t.a, den = d.cross(e)
        let w = t.a - s.a
        let ld = d.length, le = e.length
        guard ld > 0, le > 0 else { return }
        if abs(den) <= 1e-12 * ld * le {
            // 平行：共线时把对方的端点加进来
            guard abs(w.cross(d)) <= eps * ld * 10 else { return }
            let l2 = d.lengthSquared, m2 = e.lengthSquared
            for (p, onT) in [(t.a, 0.0), (t.b, 1.0)] {
                let u = (p - s.a).dot(d) / l2
                if u > -1e-12, u < 1 + 1e-12 { hit(u, onT) }
            }
            for (p, onS) in [(s.a, 0.0), (s.b, 1.0)] {
                let u = (p - t.a).dot(e) / m2
                if u > -1e-12, u < 1 + 1e-12 { hit(onS, u) }
            }
            return
        }
        let a = w.cross(e) / den, b = w.cross(d) / den
        let ta = eps / ld, tb = eps / le
        if a >= -ta, a <= 1 + ta, b >= -tb, b <= 1 + tb { hit(min(1, max(0, a)), min(1, max(0, b))) }
    }

    // MARK: 找面

    static func contains(_ c: Cycle, _ p: Vec2) -> Bool {
        guard p.x >= c.lo.x, p.x <= c.hi.x, p.y >= c.lo.y, p.y <= c.hi.y else { return false }
        return GeoMath.polygonContains(c.pts, p)
    }

    /// 包含 p 的那块面；p 在所有面外面（或在线上）时为 nil
    public func face(at p: Vec2) -> Face? {
        guard let f = cycles.indices.filter({ cycles[$0].area > 0 && Self.contains(cycles[$0], p) }).min(by: { cycles[$0].area < cycles[$1].area }) else { return nil }
        return face(f)
    }

    /// 所有的面
    public var faces: [Face] { cycles.indices.filter { cycles[$0].area > 0 }.map { face($0) } }

    func face(_ f: Int) -> Face {
        let outer = cycles[f]
        var loops = [outer.pts], curves = outer.curves, area = outer.area
        for (i, c) in cycles.enumerated() where c.area < 0 && c.component != outer.component {
            guard c.lo.x >= outer.lo.x, c.hi.x <= outer.hi.x, c.lo.y >= outer.lo.y, c.hi.y <= outer.hi.y,
                  let q = c.pts.first, Self.contains(outer, q) else { continue }
            // 中间隔着别的面：不是这块面的洞
            let between = cycles.indices.contains { j in
                j != f && j != i && cycles[j].area > 0 && cycles[j].area < outer.area && cycles[j].component != c.component && Self.contains(cycles[j], q)
            }
            if between { continue }
            loops.append(c.pts)
            curves.formUnion(c.curves)
            area += c.area
        }
        return Face(loops: loops, curves: curves, area: area, inner: Self.innerPoint(loops) ?? outer.pts[0])
    }

    /// 面里面的一个点：几条水平线和面相交的最宽的一段的中点
    static func innerPoint(_ loops: [[Vec2]]) -> Vec2? {
        guard let first = loops.first, !first.isEmpty else { return nil }
        let ys = first.map(\.y), lo = ys.min()!, hi = ys.max()!
        var best: (w: Double, p: Vec2)?
        for k in 1...9 {
            let y = lo + (hi - lo) * (Double(k) - 0.5 + 0.137) / 9.5
            var xs: [Double] = []
            for l in loops {
                for i in l.indices {
                    let a = l[i], b = l[(i + 1) % l.count]
                    if (a.y > y) != (b.y > y) { xs.append(a.x + (b.x - a.x) * (y - a.y) / (b.y - a.y)) }
                }
            }
            xs.sort()
            var i = 0
            while i + 1 < xs.count {
                let w = xs[i + 1] - xs[i]
                if best == nil || w > best!.w { best = (w, Vec2((xs[i] + xs[i + 1]) / 2, y)) }
                i += 2
            }
        }
        return best?.p
    }

    // MARK: 在曲线的哪一侧

    /// 点 p 在曲线 id 的哪一侧：封闭曲线里面为 1、外面为 -1；不封闭的按最近的一段在左（1）还是右（-1）
    public func side(of p: Vec2, _ id: UUID) -> Int {
        guard let list = polylines[id] else { return 0 }
        if let closed = list.first(where: { $0.closed }) { return GeoMath.polygonContains(closed.pts, p) ? 1 : -1 }
        var best: (d: Double, s: Int)?
        for (pts, _) in list {
            for i in 0..<(pts.count - 1) {
                let a = pts[i], b = pts[i + 1], d = b - a, l2 = d.lengthSquared
                guard l2 > 0 else { continue }
                let t = min(1, max(0, (p - a).dot(d) / l2)), dist = p.distance(to: a + d * t)
                if best == nil || dist < best!.d { best = (dist, d.cross(p - a) >= 0 ? 1 : -1) }
            }
        }
        return best?.s ?? 0
    }

    public func sides(of p: Vec2, _ ids: [UUID]) -> [Int] { ids.map { side(of: p, $0) } }
}

extension RegionArrangement {
    /// 按存下的“在每条曲线的哪一侧”找回原来那一块面；sides 为空（脚本里写的）时取包含 seed 的那块
    public func match(curves ids: [UUID], seed: Vec2, sides: [Int]) -> Face? {
        if sides.isEmpty || sides.count != ids.count { return face(at: seed) }
        let all = faces.filter { self.sides(of: $0.inner, ids) == sides }
        if all.count <= 1 { return all.first }
        if let f = all.first(where: { GeoMath.polygonContains($0.loops[0], seed) }) { return f }
        return all.min { $0.inner.distance(to: seed) < $1.inner.distance(to: seed) }
    }

    /// 填充对象的几何：每个 seed 找回一块面（同一块只算一次），按奇偶规则合在一起
    public static func fill(curves: [(UUID, Geometry)], seeds: [Vec2], sides: [[Int]]) -> FillGeom? {
        guard !seeds.isEmpty else { return nil }
        var (lo, hi) = box(for: curves.map(\.1))
        for s in seeds { lo = Vec2(min(lo.x, s.x), min(lo.y, s.y)); hi = Vec2(max(hi.x, s.x), max(hi.y, s.y)) }
        let arr = RegionArrangement(curves: curves, lo: lo, hi: hi)
        let ids = curves.map(\.0)
        var loops: [[Vec2]] = [], seen: [Face] = []
        for (i, seed) in seeds.enumerated() {
            guard let f = arr.match(curves: ids, seed: seed, sides: i < sides.count ? sides[i] : []), !seen.contains(f) else { continue }
            seen.append(f)
            loops += f.loops
        }
        guard !loops.isEmpty else { return nil }
        var g = FillGeom(op: .region, loops: loops)
        let used = seen.reduce(into: Set<UUID>()) { $0.formUnion($1.curves) }
        g.exactArea = exactArea(loops, curves: curves.filter { used.contains($0.0) }.map(\.1))
        return g
    }

    // MARK: 精确面积

    /// 直线或圆：边界只由这两种组成时，面积可以精确算出来
    enum Prim {
        case line(Vec2, Vec2)          // 点、单位方向
        case circle(Vec2, Double)

        func same(_ o: Prim, _ tol: Double) -> Bool {
            switch (self, o) {
            case (.line(let p, let d), .line(let q, let e)): return abs(d.cross(e)) < 1e-12 && abs((q - p).cross(d)) < tol
            case (.circle(let c, let r), .circle(let k, let s)): return c.distance(to: k) < tol && abs(r - s) < tol
            default: return false
            }
        }
    }

    static func prims(_ g: Geometry) -> [Prim]? {
        func line(_ a: Vec2, _ b: Vec2) -> Prim? { let d = b - a; return d.length > 0 ? .line(a, d.normalized) : nil }
        switch g {
        case .line(let l): return line(l.p, l.q).map { [$0] } ?? []
        case .polygon(let p): return p.indices.compactMap { line(p[$0], p[($0 + 1) % p.count]) }
        case .circle(let c, let r): return r > 0 ? [.circle(c, r)] : []
        case .arc(let a):
            var out: [Prim] = [.circle(a.center, a.radius)]
            if a.sector { out += [line(a.center, a.startPoint), line(a.center, a.point(at: a.start + a.sweep))].compactMap { $0 } }
            return out
        case .solid(let sg): return sg.arcs.isEmpty ? sg.segments.compactMap { line($0.a, $0.b) } : nil
        default: return nil
        }
    }

    /// 两条直线 / 圆的交点里离 near 最近的
    static func meet(_ a: Prim, _ b: Prim, near v: Vec2) -> Vec2? {
        var cands: [Vec2] = []
        func lineCircle(_ p: Vec2, _ d: Vec2, _ c: Vec2, _ r: Double) {
            let f = p - c, t0 = -f.dot(d), h = r * r - (f.lengthSquared - t0 * t0)
            guard h > -1e-9 * r * r else { return }
            let s = max(0, h).squareRoot()
            cands += [p + d * (t0 - s), p + d * (t0 + s)]
        }
        switch (a, b) {
        case (.line(let p, let d), .line(let q, let e)):
            let den = d.cross(e)
            guard abs(den) > 1e-14 else { return nil }
            cands = [p + d * ((q - p).cross(e) / den)]
        case (.line(let p, let d), .circle(let c, let r)), (.circle(let c, let r), .line(let p, let d)):
            lineCircle(p, d, c, r)
        case (.circle(let c, let r), .circle(let k, let s)):
            let w = k - c, L = w.length
            guard L > 0 else { return nil }
            let x = (L * L + r * r - s * s) / (2 * L), h2 = r * r - x * x
            guard h2 > -1e-9 * r * r else { return nil }
            let u = w / L, n = Vec2(-u.y, u.x), h = max(0, h2).squareRoot()
            cands = [c + u * x + n * h, c + u * x - n * h]
        }
        return cands.min { $0.distance(to: v) < $1.distance(to: v) }
    }

    /// 由直线和圆围成的几圈边的面积（带符号相加：外圈为正、洞为负）。
    /// 每条边认出它在哪条直线或哪个圆上，交接处的顶点换成两条曲线的精确交点，
    /// 再用格林公式：直线段贡献 ½ P×Q，圆弧贡献 ½[c×(Q−P) + r²φ]。有别的曲线（圆锥曲线、函数）时返回 nil。
    static func exactArea(_ loops: [[Vec2]], curves: [Geometry]) -> Double? {
        var all: [Prim] = []
        for g in curves { guard let p = prims(g) else { return nil }; all += p }
        guard !all.isEmpty else { return nil }
        var lo = loops[0][0], hi = lo
        for l in loops { for p in l { lo = Vec2(min(lo.x, p.x), min(lo.y, p.y)); hi = Vec2(max(hi.x, p.x), max(hi.y, p.y)) } }
        let scale = max(1, (hi - lo).length)
        let lt = 1e-8 * scale
        func on(_ p: Prim, _ v: Vec2) -> Bool {
            switch p {
            case .line(let q, let d): return abs((v - q).cross(d)) <= lt
            case .circle(let c, let r): return abs(v.distance(to: c) - r) <= 2e-5 * r + lt
            }
        }
        var total = 0.0, approx = 0.0
        for loop in loops {
            let n = loop.count
            guard n >= 3 else { return nil }
            // 1. 每条边在哪条直线 / 哪个圆上（两者都像时取直线：圆上的弦和直线重合）
            var edge: [Prim] = []
            for i in 0..<n {
                let a = loop[i], b = loop[(i + 1) % n]
                if let l = all.first(where: { if case .line = $0 { return on($0, a) && on($0, b) }; return false }) {
                    edge.append(l)
                } else if let c = all.first(where: { p in
                    if case .circle(_, let r) = p { return a.distance(to: b) <= 0.1 * r && on(p, a) && on(p, b) }
                    return false
                }) {
                    edge.append(c)
                } else { return nil }
            }
            // 2. 顶点：两边在同一条曲线上时只把圆上的点拉回圆上；否则换成精确交点
            var v = loop
            for i in 0..<n {
                let a = edge[(i - 1 + n) % n], b = edge[i]
                if a.same(b, lt) {
                    if case .circle(let c, let r) = b, v[i] != c { v[i] = c + (v[i] - c).normalized * r }
                } else {
                    guard let p = meet(a, b, near: v[i]), p.distance(to: v[i]) <= 1e-3 * scale else { return nil }
                    v[i] = p
                }
            }
            // 3. 格林公式
            for i in 0..<n {
                let p = v[i], q = v[(i + 1) % n]
                approx += loop[i].cross(loop[(i + 1) % n]) / 2
                switch edge[i] {
                case .line: total += p.cross(q) / 2
                case .circle(let c, let r):
                    let u = p - c, w = q - c
                    let phi = atan2(u.cross(w), u.dot(w))
                    total += (c.cross(q - p) + r * r * phi) / 2
                }
            }
        }
        // 和折线面积差得太多：说明认错了边，不用
        guard abs(total - approx) <= 1e-3 * max(abs(approx), 1e-9) + 1e-9 else { return nil }
        return total
    }

    /// 求解时用的框：有界的曲线和直线上的定点都放得下，再放大一圈
    public static func box(for geometries: [Geometry]) -> (Vec2, Vec2) {
        var lo = Vec2(.infinity, .infinity), hi = Vec2(-.infinity, -.infinity)
        func add(_ p: Vec2) { guard p.x.isFinite, p.y.isFinite else { return }; lo = Vec2(min(lo.x, p.x), min(lo.y, p.y)); hi = Vec2(max(hi.x, p.x), max(hi.y, p.y)) }
        for g in geometries {
            switch g {
            case .line(let l): add(l.p); add(l.q)
            case .circle(let c, let r): add(c - Vec2(r, r)); add(c + Vec2(r, r))
            case .polygon(let p): p.forEach(add)
            case .arc(let a): add(a.center - Vec2(a.radius, a.radius)); add(a.center + Vec2(a.radius, a.radius))
            case .conic(let k): add(k.center)
                if k.kind == .ellipse { add(k.center - Vec2(k.a, k.a)); add(k.center + Vec2(k.a, k.a)) }
            case .solid(let sg): sg.points.forEach(add)
            default: break
            }
        }
        if !lo.x.isFinite { return (Vec2(-20, -20), Vec2(20, 20)) }
        let m = max(10, (hi - lo).length)
        return (lo - Vec2(m, m), hi + Vec2(m, m))
    }
}
