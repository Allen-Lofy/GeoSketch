import Foundation

/// 曲面：z = f(x, y)、参数曲面、旋转曲面。各项都是表达式，可以用滑块的名字
public struct SpaceSurfaceSpec: Codable, Equatable, Sendable {
    public enum Form: String, Codable, CaseIterable, Sendable {
        case graph, parametric, revolution
        public var title: String { switch self { case .graph: return "z = f(x, y)"; case .parametric: return "参数曲面"; case .revolution: return "旋转曲面" } }
        /// 两个参数的名字
        public var names: [String] { switch self { case .graph: return ["x", "y"]; case .parametric: return ["u", "v"]; case .revolution: return ["t"] } }
    }
    public var form: Form
    /// graph 只用 z；revolution 用 x（到 z 轴的距离）和 z
    public var x, y, z: String
    /// 两个参数的范围。revolution 的第二个是转过的角度（度）
    public var u0, u1, v0, v1: String
    /// 每个方向画几条网格线（0 不画）
    public var grid: Int

    public init(form: Form = .graph, x: String = "", y: String = "", z: String = "x^2-y^2",
                u: (String, String) = ("-2", "2"), v: (String, String) = ("-2", "2"), grid: Int = 12) {
        self.form = form; self.x = x; self.y = y; self.z = z
        u0 = u.0; u1 = u.1; v0 = v.0; v1 = v.1
        self.grid = grid
    }

    /// 求值时用的全部式子：坐标在前三个（不用的是空的），后四个是范围
    var sources: [String] {
        switch form {
        case .graph: return ["x", "y", z, u0, u1, v0, v1]
        case .parametric: return [x, y, z, u0, u1, v0, v1]
        case .revolution: return [x, "0", z, u0, u1, v0, v1]
        }
    }
    /// 方程写成公式（标注、列表用）
    public var latex: String {
        func t(_ s: String) -> String { (try? ExprParser.parse(s)).map { $0.latex } ?? s }
        switch form {
        case .graph: return "z=" + t(z)
        case .parametric: return "\\left(" + [x, y, z].map(t).joined(separator: ",\\ ") + "\\right)"
        case .revolution: return "r=" + t(x) + ",\\ z=" + t(z)
        }
    }
}

public struct SpaceCurveSpec: Codable, Equatable, Sendable {
    public var x, y, z: String
    public var t0, t1: String
    public init(x: String = "2cos(t)", y: String = "2sin(t)", z: String = "t/3", t: (String, String) = ("0", "4pi")) {
        self.x = x; self.y = y; self.z = z; t0 = t.0; t1 = t.1
    }
    var sources: [String] { [x, y, z, t0, t1] }
    public var latex: String { "\\left(" + [x, y, z].map { s in (try? ExprParser.parse(s)).map { $0.latex } ?? s }.joined(separator: ",\\ ") + "\\right)" }
}

/// 算好的曲面：一格一格的小四边形
public struct SpaceSurface: Equatable, Sendable {
    /// 要画线的边：start 是起点的下标，rim 是曲面的边界（画得粗一些）
    public struct Edge: Equatable, Sendable { public var start: Int; public let rim: Bool }
    /// 一格：3–6 个点（跑到范围外的部分裁掉了）
    public struct Cell: Equatable, Sendable { public let points: [Vec3], lines: [Edge] }
    public let cells: [Cell]
    /// 每个方向分几份
    static let steps = 48
    /// 每格四个角（没有裁过），求交用
    let nodes: [Vec3?]
    let columns: Int
    let formula: SpaceFormula
    /// 参数范围
    public let u: ClosedRange<Double>, v: ClosedRange<Double>
    /// z 画到哪里为止（只有 z = f(x, y) 有）
    let limit: ClosedRange<Double>?
    /// 小四边形离真正的曲面最远多少：判断“在不在曲面后面”时的余量
    let sag: Double
    let grid: Int
    /// 大概有多大
    var size: Double {
        var lo = Vec3(.infinity, .infinity, .infinity), hi = lo * -1
        for p in nodes.lazy.compactMap({ $0 }) where limit?.contains(p.z) ?? true {
            lo = Vec3(min(lo.x, p.x), min(lo.y, p.y), min(lo.z, p.z)); hi = Vec3(max(hi.x, p.x), max(hi.y, p.y), max(hi.z, p.z))
        }
        return (hi - lo).length / 2
    }
    public static func == (a: Self, b: Self) -> Bool { a.nodes == b.nodes && a.cells == b.cells }

    public func point(_ a: Double, _ b: Double) -> Vec3? { formula.point(a, b) }

    static func make(_ s: SpaceSurfaceSpec, _ e: [Expr], _ ctx: EvalContext) -> SpaceSurface? {
        guard e.count == 7, let r = try? e[3...].map({ try $0.evaluate(ctx) }), r.allSatisfy(\.isFinite), r[0] != r[1], r[2] != r[3] else { return nil }
        let (u0, u1, v0, v1) = (min(r[0], r[1]), max(r[0], r[1]), min(r[2], r[3]), max(r[2], r[3]))
        let f = SpaceFormula(form: s.form, exprs: Array(e[0..<3]), context: ctx), n = steps
        var nodes: [Vec3?] = []
        nodes.reserveCapacity((n + 1) * (n + 1))
        var c = ctx
        func at(_ i: Double, _ j: Double) -> Vec3? { f.point(u0 + (u1 - u0) * i / Double(n), v0 + (v1 - v0) * j / Double(n), &c) }
        for j in 0...n { for i in 0...n { nodes.append(at(Double(i), Double(j))) } }
        guard nodes.contains(where: { $0 != nil }) else { return nil }
        var limit: ClosedRange<Double>?
        if s.form == .graph {
            // 冲得很高的地方（1/x 之类）截掉，高度不超过底的边长
            let zs = nodes.compactMap { $0?.z }.sorted(), mid = zs[zs.count / 2], h = max(u1 - u0, v1 - v0, (zs[zs.count * 9 / 10] - zs[zs.count / 10]) * 1.6)
            if zs[zs.count - 1] - zs[0] > 2.4 * h { limit = (mid - h)...(mid + h) }
        }
        var sag = 0.0
        for j in stride(from: 0, to: n, by: 5) {
            for i in stride(from: 0, to: n, by: 5) {
                let k = j * (n + 1) + i
                if let a = nodes[k], let b = nodes[k + 1], let c = nodes[k + n + 2], let d = nodes[k + n + 1], let m = at(Double(i) + 0.5, Double(j) + 0.5),
                   limit?.contains(m.z) ?? true { sag = max(sag, (m - (a + b + c + d) * 0.25).length) }
            }
        }
        let cells = Self.cells(nodes, limit, grid: s.grid)
        return cells.isEmpty ? nil : SpaceSurface(cells: cells, nodes: nodes, columns: n + 1, formula: f, u: u0...u1, v: v0...v1, limit: limit, sag: sag, grid: s.grid)
    }

    /// 四格并一格：TikZ 用，代码短得多
    public func coarse() -> SpaceSurface {
        SpaceSurface(cells: Self.cells(nodes, limit, grid: grid, step: 2), nodes: nodes, columns: columns, formula: formula, u: u, v: v, limit: limit, sag: sag * 4, grid: grid)
    }

    private static func cells(_ nodes: [Vec3?], _ limit: ClosedRange<Double>?, grid: Int, step: Int = 1) -> [Cell] {
        let n = steps, w = n + 1
        let every = grid > 0 ? max(step, Int((Double(n) / Double(grid)).rounded())) : 0
        // 首尾接上的一边（转满一圈）不算边界
        func same(_ a: Vec3?, _ b: Vec3?) -> Bool { if let a, let b { return (a - b).length < 1e-6 }; return a == nil && b == nil }
        let closedU = (0...n).allSatisfy { same(nodes[$0 * w], nodes[$0 * w + n]) }, closedV = (0...n).allSatisfy { same(nodes[$0], nodes[n * w + $0]) }
            || (0...n).allSatisfy { same(nodes[$0], nodes[n * w + n - $0]) }    // 莫比乌斯带翻过来接上
        var cells: [Cell] = []
        for j in stride(from: 0, to: n, by: step) {
            for i in stride(from: 0, to: n, by: step) {
                let k = j * w + i
                guard let a = nodes[k], let b = nodes[k + step], let c = nodes[k + step * w + step], let d = nodes[k + step * w] else { continue }
                func line(_ t: Int, closed: Bool) -> Bool? {
                    if t == 0 || t == n { return closed ? (every > 0 ? false : nil) : true }
                    return every > 0 && t % every < step ? false : nil
                }
                // 边 0 在 v 小的一侧，1 在 u 大的一侧……
                var lines = [line(j, closed: closedV), line(i + step, closed: closedU), line(j + step, closed: closedV), line(i, closed: closedU)]
                var points = [a, b, c, d]
                if let limit {
                    (points, lines) = cut(points, lines) { limit.upperBound - $0.z }
                    (points, lines) = cut(points, lines) { $0.z - limit.lowerBound }
                }
                // 旋转面的顶点、球的两极：重合的点并掉
                var keep: [Vec3] = [], edges: [Edge] = []
                for (m, p) in points.enumerated() {
                    if m == points.count - 1, let q = keep.first, (p - q).length < 1e-9 { continue }
                    if let q = keep.last, (p - q).length < 1e-9 { edges.removeAll { $0.start == keep.count - 1 } } else { keep.append(p) }
                    if let rim = lines[m] { edges.append(Edge(start: keep.count - 1, rim: rim)) }
                }
                if keep.count >= 3 { cells.append(Cell(points: keep, lines: edges)) }
            }
        }
        return cells
    }

    /// 留下 side ≥ 0 的一侧。marks[i] 是从第 i 个点出发的边怎么画，切出来的新边不画
    static func cut(_ points: [Vec3], _ marks: [Bool?], _ side: (Vec3) -> Double) -> ([Vec3], [Bool?]) {
        let s = points.map(side)
        if s.allSatisfy({ $0 >= 0 }) { return (points, marks) }
        var out: [Vec3] = [], mark: [Bool?] = []
        for i in points.indices {
            let j = (i + 1) % points.count
            if s[i] >= 0 { out.append(points[i]); mark.append(marks[i]) }
            if (s[i] >= 0) != (s[j] >= 0) { out.append(.lerp(points[i], points[j], s[i] / (s[i] - s[j]))); mark.append(s[i] < 0 ? marks[i] : nil) }
        }
        return (out, mark)
    }

    /// 轮廓：法向和视线垂直的地方。eye 是从这一点指向眼睛的方向
    func contour(_ eye: (Vec3) -> Vec3) -> [(Vec3, Vec3)] {
        let n = columns - 1
        var side = [Double?](repeating: nil, count: nodes.count)
        for j in 0...n { for i in 0...n {
            let k = j * columns + i
            guard let p = nodes[k], limit?.contains(p.z) ?? true,
                  let a = nodes[i > 0 ? k - 1 : k], let b = nodes[i < n ? k + 1 : k], let c = nodes[j > 0 ? k - columns : k], let d = nodes[j < n ? k + columns : k] else { continue }
            let normal = (b - a).cross(d - c)
            // 极点没有法向
            if normal.length > 1e-12 { let s = normal.unit.dot(eye(p)); side[k] = s == 0 ? 1e-12 : s }
        } }
        var ctx = formula.context, known: [Int: Vec3] = [:]
        let du = (u.upperBound - u.lowerBound) / Double(n), dv = (v.upperBound - v.lowerBound) / Double(n)
        /// 网格的一条边上法向和视线垂直的点。线性估计再修正两次：只用估计值轮廓会成锯齿
        func hit(_ x: Int, _ y: Int, _ a: Double, _ b: Double) -> Vec3 {
            if x > y { return hit(y, x, b, a) }
            let key = x * nodes.count + y
            if let p = known[key] { return p }
            func param(_ t: Double) -> (Double, Double) {
                let i = Double(x % columns) + Double(y % columns - x % columns) * t, j = Double(x / columns) + Double(y / columns - x / columns) * t
                return (u.lowerBound + du * i, v.lowerBound + dv * j)
            }
            var lo = 0.0, hi = 1.0, fa = a, fb = b, best = Vec3.lerp(nodes[x]!, nodes[y]!, a / (a - b))
            for _ in 0..<2 {
                let t = min(0.95, max(0.05, fa / (fa - fb))) * (hi - lo) + lo, (pu, pv) = param(t)
                guard let p = formula.point(pu, pv, &ctx), let q = formula.point(pu + du * 1e-3, pv, &ctx), let r = formula.point(pu, pv + dv * 1e-3, &ctx) else { break }
                let f = (q - p).cross(r - p).unit.dot(eye(p))
                best = p
                if (f > 0) == (fa > 0) { lo = t; fa = f } else { hi = t; fb = f }
            }
            known[key] = best
            return best
        }
        var out: [(Vec3, Vec3)] = []
        for j in 0..<n { for i in 0..<n {
            let k = j * columns + i
            for t in [(k, k + 1, k + columns + 1), (k, k + columns + 1, k + columns)] {
                guard let a = side[t.0], let b = side[t.1], let c = side[t.2], (a > 0) != (b > 0) || (b > 0) != (c > 0) else { continue }
                var hits: [Vec3] = []
                if (a > 0) != (b > 0) { hits.append(hit(t.0, t.1, a, b)) }
                if (b > 0) != (c > 0) { hits.append(hit(t.1, t.2, b, c)) }
                if (c > 0) != (a > 0) { hits.append(hit(t.2, t.0, c, a)) }
                if hits.count == 2 { out.append((hits[0], hits[1])) }
            }
        } }
        return out
    }

    // MARK: 求交

    /// 每格两个三角形；角上的参数一起给出
    private func triangles(_ body: ((Vec3, Double, Double), (Vec3, Double, Double), (Vec3, Double, Double)) -> Void) {
        let n = columns - 1
        func node(_ i: Int, _ j: Int) -> (Vec3, Double, Double)? {
            guard let p = nodes[j * columns + i], limit?.contains(p.z) ?? true else { return nil }
            return (p, u.lowerBound + (u.upperBound - u.lowerBound) * Double(i) / Double(n), v.lowerBound + (v.upperBound - v.lowerBound) * Double(j) / Double(n))
        }
        for j in 0..<n { for i in 0..<n {
            guard let a = node(i, j), let b = node(i + 1, j), let c = node(i + 1, j + 1), let d = node(i, j + 1) else { continue }
            body(a, b, c); body(a, c, d)
        } }
    }

    /// 和平面的交线：几条折线，点都落在真正的曲面上
    func section(at p: Vec3, normal: Vec3) -> [[Vec3]] {
        var segments: [(Vec3, Vec3)] = []
        func side(_ q: Vec3) -> Double { let d = (q - p).dot(normal); return abs(d) < 1e-9 ? 0 : d }
        func cross(_ a: (Vec3, Double, Double), _ b: (Vec3, Double, Double)) -> Vec3 {
            // 沿参数空间里的这条边二分：三角形边上的点再收到曲面上
            var lo = 0.0, hi = 1.0
            let sa = side(a.0)
            for _ in 0..<24 {
                let m = (lo + hi) / 2
                guard let q = point(a.1 + (b.1 - a.1) * m, a.2 + (b.2 - a.2) * m) else { break }
                if (side(q) > 0) == (sa > 0) { lo = m } else { hi = m }
            }
            let m = (lo + hi) / 2
            return point(a.1 + (b.1 - a.1) * m, a.2 + (b.2 - a.2) * m) ?? .lerp(a.0, b.0, sa / (sa - side(b.0)))
        }
        triangles { a, b, c in
            let s = [side(a.0), side(b.0), side(c.0)]
            // 正好在平面上的角直接用（平面常常经过网格线，比如环面的接缝）；整个三角形都在平面里时不算
            var hits = zip(s, [a.0, b.0, c.0]).filter { $0.0 == 0 }.map(\.1)
            guard hits.count < 3 else { return }
            for (x, y, m, n) in [(a, b, 0, 1), (b, c, 1, 2), (c, a, 2, 0)] where s[m] * s[n] < 0 {
                // 两边的三角形按同一个方向二分，端点才完全重合
                hits.append((x.1, x.2) < (y.1, y.2) ? cross(x, y) : cross(y, x))
            }
            if hits.count == 2 { segments.append((hits[0], hits[1])) }
        }
        return SpaceSurface.join(segments)
    }

    /// 把小段首尾相连
    static func join(_ segments: [(Vec3, Vec3)]) -> [[Vec3]] {
        struct Key: Hashable { let x, y, z: Int64 }
        func key(_ p: Vec3) -> Key { Key(x: Int64(limited: (p.x * 1e6).rounded()), y: Int64(limited: (p.y * 1e6).rounded()), z: Int64(limited: (p.z * 1e6).rounded())) }
        var at: [Key: [Int]] = [:], used = [Bool](repeating: false, count: segments.count)
        var seen = Set<[Key]>()
        for (i, s) in segments.enumerated() {
            let a = key(s.0), b = key(s.1)
            // 平面正好经过网格线时两边的三角形各报一次
            if a == b || seen.contains([b, a]) || !seen.insert([a, b]).inserted { used[i] = true; continue }
            at[key(s.0), default: []].append(i); at[key(s.1), default: []].append(i)
        }
        var out: [[Vec3]] = []
        for i in segments.indices where !used[i] {
            used[i] = true
            var chain = [segments[i].0, segments[i].1]
            for _ in 0..<2 {
                while let end = chain.last, let j = at[key(end)]?.first(where: { !used[$0] }) {
                    used[j] = true
                    chain.append(key(segments[j].0) == key(end) ? segments[j].1 : segments[j].0)
                }
                chain.reverse()
            }
            out.append(chain)
        }
        return out.sorted { $0.count > $1.count }
    }

    /// 和直线的交点，按直线上的参数从小到大
    public func hits(_ p: Vec3, _ d: Vec3, _ kind: LineKind) -> [(t: Double, u: Double, v: Double)] {
        var found: [(t: Double, u: Double, v: Double)] = []
        let size = d.length
        guard size > geoEpsilon else { return [] }
        triangles { a, b, c in
            let e1 = b.0 - a.0, e2 = c.0 - a.0, h = d.cross(e2), det = e1.dot(h)
            guard abs(det) > 1e-14 else { return }
            let s = p - a.0, x = s.dot(h) / det, q = s.cross(e1), y = d.dot(q) / det
            // 稍微放宽：交点正好在两格的边上时不会漏，重复的后面去掉
            guard x > -0.02, y > -0.02, x + y < 1.02 else { return }
            var t = e2.dot(q) / det, uu = a.1 + (b.1 - a.1) * x + (c.1 - a.1) * y, vv = a.2 + (b.2 - a.2) * x + (c.2 - a.2) * y
            // 牛顿法收到真正的曲面上：S(u, v) = p + t d
            let hu = (u.upperBound - u.lowerBound) * 1e-6, hv = (v.upperBound - v.lowerBound) * 1e-6
            var exact = false
            for _ in 0..<12 {
                guard let f = point(uu, vv) else { return }
                let r = f - (p + d * t)
                if r.length < 1e-10 { exact = true; break }
                guard let fu = point(uu + hu, vv), let fv = point(uu, vv + hv) else { return }
                let su = (fu - f) * (1 / hu), sv = (fv - f) * (1 / hv), m = su.dot(sv.cross(d * -1))
                guard abs(m) > 1e-14 else { return }
                uu -= r.dot(sv.cross(d * -1)) / m
                vv -= su.dot(r.cross(d * -1)) / m
                t -= su.dot(sv.cross(r)) / m
            }
            let pad = (u.upperBound - u.lowerBound) * 1e-6
            guard exact, uu >= u.lowerBound - pad, uu <= u.upperBound + pad, vv >= v.lowerBound - pad, vv <= v.upperBound + pad else { return }
            guard kind == .line || (t >= -1e-9 && (!kind.isFinite || t <= 1 + 1e-9)) else { return }
            if !found.contains(where: { abs($0.t - t) * size < 1e-6 }) {
                found.append((t, min(u.upperBound, max(u.lowerBound, uu)), min(v.upperBound, max(v.lowerBound, vv))))
            }
        }
        return found.sorted { $0.t < $1.t }
    }

    /// distance 最小的点的参数（拖曲面上的点时用）：先找最近的节点，再细分几次
    public func nearest(_ distance: (Vec3) -> Double) -> (u: Double, v: Double)? {
        let n = columns - 1
        var best: (u: Double, v: Double, d: Double)?
        for (k, p) in nodes.enumerated() {
            guard let p else { continue }
            let d = distance(p)
            if d < best?.d ?? .infinity {
                best = (u.lowerBound + (u.upperBound - u.lowerBound) * Double(k % columns) / Double(n), v.lowerBound + (v.upperBound - v.lowerBound) * Double(k / columns) / Double(n), d)
            }
        }
        guard var b = best else { return nil }
        var hu = (u.upperBound - u.lowerBound) / Double(n), hv = (v.upperBound - v.lowerBound) / Double(n)
        for _ in 0..<30 {
            for (i, j) in [(-1.0, 0.0), (1, 0), (0, -1), (0, 1), (-1, -1), (1, 1), (-1, 1), (1, -1)] {
                let x = min(u.upperBound, max(u.lowerBound, b.u + i * hu)), y = min(v.upperBound, max(v.lowerBound, b.v + j * hv))
                if let p = point(x, y) { let d = distance(p); if d < b.d { b = (x, y, d) } }
            }
            hu /= 1.6; hv /= 1.6
        }
        return (b.u, b.v)
    }
}

/// 三个坐标的式子，代入参数求点
struct SpaceFormula: @unchecked Sendable {
    let form: SpaceSurfaceSpec.Form
    let exprs: [Expr]
    let context: EvalContext

    func point(_ a: Double, _ b: Double) -> Vec3? { var c = context; return point(a, b, &c) }
    /// c 由调用的人留着反复用，不用每个点都复制一份变量表
    func point(_ a: Double, _ b: Double, _ c: inout EvalContext) -> Vec3? {
        switch form {
        case .graph:
            c.variables["x"] = a; c.variables["y"] = b
            guard let z = try? exprs[2].evaluate(c), z.isFinite else { return nil }
            return Vec3(a, b, z)
        case .parametric:
            c.variables["u"] = a; c.variables["v"] = b
        case .revolution:
            c.variables["t"] = a
            guard let r = try? exprs[0].evaluate(c), let z = try? exprs[2].evaluate(c), r.isFinite, z.isFinite else { return nil }
            let g = b * .pi / 180
            return Vec3(r * cos(g), r * sin(g), z)
        }
        guard let p = try? exprs.map({ try $0.evaluate(c) }), p.allSatisfy(\.isFinite) else { return nil }
        return Vec3(p[0], p[1], p[2])
    }
}

/// 空间曲线：几条折线（断开的地方分开）
public struct SpaceCurve: Equatable, Sendable {
    public let runs: [[Vec3]]
    /// 参数曲线的参数范围和式子；曲面和平面的交线没有
    public let range: ClosedRange<Double>?
    private struct Formula: @unchecked Sendable {
        let exprs: [Expr], context: EvalContext
        func callAsFunction(_ t: Double) -> Vec3? {
            var c = context
            c.variables["t"] = t
            guard let p = try? exprs.map({ try $0.evaluate(c) }), p.allSatisfy(\.isFinite) else { return nil }
            return Vec3(p[0], p[1], p[2])
        }
    }
    private let formula: Formula?
    public static func == (a: Self, b: Self) -> Bool { a.runs == b.runs && a.range == b.range }

    init(runs: [[Vec3]]) { self.runs = runs; range = nil; formula = nil }

    public var length: Double { runs.reduce(0) { $0 + zip($1, $1.dropFirst()).reduce(0) { $0 + ($1.1 - $1.0).length } } }

    static func make(_ e: [Expr], _ ctx: EvalContext) -> SpaceCurve? {
        guard e.count == 5, let a = try? e[3].evaluate(ctx), let b = try? e[4].evaluate(ctx), a.isFinite, b.isFinite, a != b else { return nil }
        let xyz = Array(e[0..<3]), lo = min(a, b), hi = max(a, b)
        let f = Formula(exprs: xyz, context: ctx)
        var runs: [[Vec3]] = [[]]
        let n = 360
        for i in 0...n {
            if let p = f(lo + (hi - lo) * Double(i) / Double(n)) { runs[runs.count - 1].append(p) }
            else if !runs[runs.count - 1].isEmpty { runs.append([]) }
        }
        runs.removeAll { $0.count < 2 }
        return runs.isEmpty ? nil : SpaceCurve(runs: runs, range: lo...hi, formula: f)
    }
    private init(runs: [[Vec3]], range: ClosedRange<Double>, formula: Formula) { self.runs = runs; self.range = range; self.formula = formula }

    /// 参数曲线用参数，交线用走过的长度占全长的比例
    public func point(_ t: Double) -> Vec3? {
        if let formula, let range { return range.contains(t) || abs(t - range.lowerBound) < 1e-9 || abs(t - range.upperBound) < 1e-9 ? formula(t) : nil }
        let pairs = runs.flatMap { zip($0, $0.dropFirst()) }, total = pairs.reduce(0) { $0 + ($1.1 - $1.0).length }
        guard total > 0, (0...1).contains(t) else { return nil }
        var left = t * total
        for (a, b) in pairs {
            let l = (b - a).length
            if left <= l { return .lerp(a, b, l > 0 ? left / l : 0) }
            left -= l
        }
        return pairs.last?.1
    }
    public var bounds: ClosedRange<Double> { range ?? 0...1 }

    public func nearest(_ distance: (Vec3) -> Double) -> Double? {
        let r = bounds, n = 400
        var best: (t: Double, d: Double)?
        for i in 0...n {
            let t = r.lowerBound + (r.upperBound - r.lowerBound) * Double(i) / Double(n)
            if let p = point(t) { let d = distance(p); if d < best?.d ?? .infinity { best = (t, d) } }
        }
        guard var b = best else { return nil }
        var h = (r.upperBound - r.lowerBound) / Double(n)
        for _ in 0..<25 {
            for s in [-h, h] { let t = min(r.upperBound, max(r.lowerBound, b.t + s)); if let p = point(t) { let d = distance(p); if d < b.d { b = (t, d) } } }
            h /= 1.7
        }
        return b.t
    }

    /// 和平面的交点
    func hits(_ p: Vec3, _ normal: Vec3) -> [Vec3] {
        var out: [Vec3] = []
        func side(_ q: Vec3) -> Double { (q - p).dot(normal) }
        func add(_ q: Vec3) { if !out.contains(where: { ($0 - q).length < 1e-6 }) { out.append(q) } }
        if let formula, let r = range {
            let n = 720
            func at(_ i: Int) -> Double { r.lowerBound + (r.upperBound - r.lowerBound) * Double(i) / Double(n) }
            for i in 0..<n {
                var a = at(i), b = at(i + 1)
                guard let pa = formula(a), let pb = formula(b) else { continue }
                if abs(side(pa)) < 1e-10 { add(pa); continue }
                guard side(pa) * side(pb) < 0 else { if i == n - 1, abs(side(pb)) < 1e-10 { add(pb) }; continue }
                let s = side(pa) > 0
                for _ in 0..<50 { let m = (a + b) / 2; guard let q = formula(m) else { break }; if (side(q) > 0) == s { a = m } else { b = m } }
                if let q = formula((a + b) / 2) { add(q) }
            }
            return out
        }
        for run in runs { for (a, b) in zip(run, run.dropFirst()) {
            let x = side(a), y = side(b)
            if x * y < 0 { add(.lerp(a, b, x / (x - y))) } else if abs(x) < 1e-10 { add(a) }
        } }
        return out
    }
}
