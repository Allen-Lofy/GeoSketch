import Foundation

/// 外接球、内切球
public struct SpaceBall: Equatable, Sendable {
    public var center: Vec3
    public var radius: Double

    /// 过这些点的球。点多于四个时要真的共球
    public static func through(_ pts: [Vec3]) -> SpaceBall? {
        guard pts.count >= 4, pts.allSatisfy(\.isFinite), let p = pts.first else { return nil }
        // 取张得最开的四个点来算，避免挑到几乎共面的
        guard let q = pts.max(by: { $0.distance(to: p) < $1.distance(to: p) }) else { return nil }
        let size = q.distance(to: p)
        guard size > geoEpsilon else { return nil }
        let a = q - p
        let b = pts.map { $0 - p }.max { a.cross($0).length < a.cross($1).length }!
        let n = a.cross(b)
        let c = pts.map { $0 - p }.max { abs(n.dot($0)) < abs(n.dot($1)) }!
        let det = a.cross(b).dot(c)
        guard n.length > 1e-9 * size * size, abs(det) > 1e-9 * size * size * size else { return nil }
        let x = (b.cross(c) * a.dot(a) + c.cross(a) * b.dot(b) + a.cross(b) * c.dot(c)) * (1 / (2 * det))
        let ball = SpaceBall(center: p + x, radius: x.length)
        guard ball.radius.isFinite, pts.allSatisfy({ abs($0.distance(to: ball.center) - ball.radius) < 1e-6 * size }) else { return nil }
        return ball
    }

    /// 立体的外接球。圆柱、圆锥、圆台的两个底面圆周（或顶点）都在球面上
    public static func circumscribed(_ m: SpaceMesh) -> SpaceBall? {
        switch m.surface {
        case .sphere: return nil
        case .revolution(let o, let w, let h, let r, let t):
            let z = (h * h + t * t - r * r) / (2 * h)
            return SpaceBall(center: o + w * z, radius: (z * z + r * r).squareRoot())
        case nil: return through(m.vertices)
        }
    }

    /// 和每个面都相切的球
    public static func inscribed(_ m: SpaceMesh) -> SpaceBall? {
        switch m.surface {
        case .sphere: return nil
        case .revolution(let o, let w, let h, let r, let t):
            if t == 0 {
                let x = r * h / (r + (r * r + h * h).squareRoot())
                return SpaceBall(center: o + w * x, radius: x)
            }
            // 轴截面是等腰梯形，有内切圆当且仅当 h = 2√(rt)
            guard abs(h * h - 4 * r * t) < 1e-6 * h * h else { return nil }
            return SpaceBall(center: o + w * (h / 2), radius: h / 2)
        case nil: break
        }
        let faces = m.faces.map { $0.map { m.vertices[$0] } }
        guard let p = m.vertices.first, let size = m.vertices.map({ $0.distance(to: p) }).max(), size > geoEpsilon else { return nil }
        // 球心到每个面的距离都是 r：n·c + r = n·q（n 朝外）。面多于四个时解最小二乘，再检查是否真的都相切
        var rows: [(n: Vec3, d: Double)] = []
        for f in faces {
            let n = spaceAreaVector(f).unit
            guard n != .zero else { return nil }
            rows.append((n, n.dot(f[0] - p)))
        }
        var a = [[Double]](repeating: [Double](repeating: 0, count: 5), count: 4)
        for row in rows {
            let v = [row.n.x, row.n.y, row.n.z, 1, row.d]
            for i in 0..<4 { for j in 0..<5 { a[i][j] += v[i] * v[j] } }
        }
        for i in 0..<4 {
            let k = (i..<4).max { abs(a[$0][i]) < abs(a[$1][i]) }!
            guard abs(a[k][i]) > 1e-10 else { return nil }
            a.swapAt(i, k)
            for j in 0..<4 where j != i {
                let f = a[j][i] / a[i][i]
                for c in i..<5 { a[j][c] -= f * a[i][c] }
            }
        }
        let x = (0..<4).map { a[$0][4] / a[$0][$0] }
        let ball = SpaceBall(center: p + Vec3(x[0], x[1], x[2]), radius: x[3])
        guard ball.radius > 1e-9 * size, ball.center.isFinite else { return nil }
        for (f, row) in zip(faces, rows) {
            // 距离相等，而且切点在这个面里（凹的立体可能切在面的外面）
            guard abs(row.n.dot(ball.center - p) + ball.radius - row.d) < 1e-6 * size, spaceContains(f, ball.center + row.n * ball.radius) else { return nil }
        }
        return ball
    }

    var mesh: SpaceMesh? { .make(SpaceSolidSpec(kind: .sphere, radius: radius), at: center) }
}

/// 补形：三棱锥、四棱锥补成长方体，或者直棱柱。外接球不变，体对角线就是直径
public struct SpaceCompletion: Equatable, Sendable {
    public enum Reason: Equatable, Sendable {
        /// 一个顶点出发的三条棱两两垂直（墙角）
        case corner
        /// 依次垂直的三条棱，四个面都是直角三角形（鳖臑）
        case chain
        /// 对棱相等，六条棱都是长方体的面对角线
        case opposite
        /// 底面是矩形，一条侧棱垂直于底面（阳马）
        case rectangle
        /// 只有一条侧棱垂直于底面：补成直棱柱
        case prism
    }
    public let reason: Reason
    public let mesh: SpaceMesh
    /// 长方体的三条棱长；直棱柱是 nil
    public let edges: Vec3?

    public var isCube: Bool {
        guard let e = edges else { return false }
        return abs(e.x - e.y) < 1e-6 * e.x && abs(e.x - e.z) < 1e-6 * e.x
    }

    public static func of(_ m: SpaceMesh) -> SpaceCompletion? {
        // 只认棱锥：顶点是最后一个，其余是底面
        guard m.surface == nil, m.vertices.count >= 4, m.faces.count == m.vertices.count else { return nil }
        let v = m.vertices
        func perp(_ a: Vec3, _ b: Vec3) -> Bool { abs(a.dot(b)) < 1e-6 * a.length * b.length }
        func same(_ a: Double, _ b: Double) -> Bool { abs(a - b) < 1e-6 * max(a, b) }
        /// p 处的三条棱。最竖直的一条当高，看起来自然
        func box(_ why: Reason, _ p: Vec3, _ e: [Vec3]) -> SpaceCompletion? {
            let up = e.indices.max { abs(e[$0].unit.z) < abs(e[$1].unit.z) - 1e-9 }!
            let w = e[up], a = e[(up + 1) % 3], b = e[(up + 2) % 3]
            guard let mesh = SpaceMesh.extrude([p, p + a, p + a + b, p + b], by: w) else { return nil }
            return SpaceCompletion(reason: why, mesh: mesh, edges: Vec3(a.length, b.length, w.length))
        }
        if v.count == 4 {
            for i in 0..<4 {
                let e = (0..<4).filter { $0 != i }.map { v[$0] - v[i] }
                if perp(e[0], e[1]), perp(e[1], e[2]), perp(e[0], e[2]) { return box(.corner, v[i], e) }
            }
            for i in 0..<4 { for j in 0..<4 where j != i { for k in 0..<4 where k != i && k != j {
                let l = 6 - i - j - k
                guard i < l else { continue }
                let e = [v[j] - v[i], v[k] - v[j], v[l] - v[k]]
                if perp(e[0], e[1]), perp(e[1], e[2]), perp(e[0], e[2]) { return box(.chain, v[i], e) }
            } } }
            if same(v[0].distance(to: v[1]), v[2].distance(to: v[3])), same(v[0].distance(to: v[2]), v[1].distance(to: v[3])),
               same(v[0].distance(to: v[3]), v[1].distance(to: v[2])) {
                // 关于中心对称的四个点是长方体的另外四个顶点
                let sum = (v[0] + v[1] + v[2] + v[3]) * 0.5
                return box(.opposite, v[0], (1...3).map { sum - v[$0] - v[0] })
            }
        }
        // 一条侧棱垂直于底面。三棱锥的四个面都可以当底面
        let n = v.count - 1
        let bases = n == 3 ? (0..<4).map { top in (Array((0..<4).filter { $0 != top }), top) } : [(Array(0..<n), n)]
        for (base, top) in bases {
            for i in base.indices {
                let p = v[base[i]], w = v[top] - p, a = v[base[(i + 1) % n]] - p, b = v[base[(i + n - 1) % n]] - p
                guard perp(w, a), perp(w, b) else { continue }
                if n == 4, perp(a, b), (p + a + b).distance(to: v[base[(i + 2) % 4]]) < 1e-6 * a.length { return box(.rectangle, p, [a, b, w]) }
                if let mesh = SpaceMesh.extrude(base.map { v[$0] }, by: w) { return SpaceCompletion(reason: .prism, mesh: mesh, edges: nil) }
            }
        }
        return nil
    }
}

extension SpaceMesh {
    public var ball: SpaceBall? {
        if case .sphere(let c, let r)? = surface { return SpaceBall(center: c, radius: r) }
        return nil
    }

    /// 以四个点为顶点的三棱锥
    static func tetrahedron(_ p: [Vec3]) -> SpaceMesh? { p.count == 4 ? extrude([p[0], p[1], p[2]], by: .zero, apex: p[3]) : nil }

    /// 表面积（含底面）
    public var surfaceArea: Double {
        switch surface {
        case .sphere(_, let r): return 4 * .pi * r * r
        case .revolution(_, _, let h, let r, let t):
            return .pi * (r * r + t * t + (r + t) * (h * h + (r - t) * (r - t)).squareRoot())
        case nil: return faces.reduce(0) { $0 + spaceAreaVector($1.map { vertices[$0] }).length }
        }
    }
}

extension SpaceDefinition {
    /// 由别的图形算出来的球、补成的长方体：透明，不挡住原来的图，也不被原图挡住
    public var isAuxiliarySolid: Bool {
        switch self {
        case .circumsphere, .insphere, .completion: return true
        default: return false
        }
    }
}

extension ExactValue {
    /// 平方是简单分数的数写成根式：√14、\frac{\sqrt{6}}{4}、3
    public static func surd(_ x: Double) -> String? {
        let y = x * x
        guard x.isFinite, y < 1e7 else { return nil }
        if y < 1e-18 { return "0" }
        // 本身就是分数（213/25 的平方分母太大，单独认）
        if let q = (1...200).first(where: { let t = abs(x) * Double($0); return abs(t - t.rounded()) < 1e-11 * max(1, t) }) {
            let p = Int((abs(x) * Double(q)).rounded()), n = q == 1 ? "\(p)" : "\\frac{\(p)}{\(q)}"
            return (x < 0 ? "-" : "") + n
        }
        guard let q = (1...144).first(where: { let t = y * Double($0); return abs(t - t.rounded()) < 1e-10 * max(1, t) }) else { return nil }
        var r = Int((y * Double(q)).rounded()) * q, m = 1, f = 2
        while f * f <= r { while r % (f * f) == 0 { r /= f * f; m *= f }; f += 1 }
        func gcd(_ a: Int, _ b: Int) -> Int { b == 0 ? a : gcd(b, a % b) }
        let g = gcd(m, q), top = m / g, bottom = q / g
        guard r < 5000 else { return nil }
        let num = r == 1 ? "\(top)" : (top == 1 ? "" : "\(top)") + "\\sqrt{\(r)}"
        return (x < 0 ? "-" : "") + (bottom == 1 ? num : "\\frac{\(num)}{\(bottom)}")
    }
}

extension SpaceBall {
    /// 外接球半径的课本算法
    public enum Route: Equatable, Sendable {
        /// 长方体（或能补成长方体）：2R = √(a² + b² + c²)
        case box(Vec3)
        /// 直棱柱、圆柱：R² = r² + (h/2)²，r 是底面外接圆半径
        case prism(r: Double, h: Double)
        /// 顶点在底面的射影是底面外接圆圆心：R² = (h − R)² + r²
        case cone(r: Double, h: Double)
    }

    public static func route(_ m: SpaceMesh) -> Route? {
        if case .revolution(_, _, let h, let r, let t)? = m.surface { return t == 0 ? .cone(r: r, h: h) : t == r ? .prism(r: r, h: h) : nil }
        if let c = SpaceCompletion.of(m) { return c.edges.map(Route.box) ?? route(c.mesh) }
        guard m.surface == nil, let face = m.faces.first else { return nil }
        let v = m.vertices, n = face.count, base = Array(v.prefix(n))
        guard let o = circumcenter(base) else { return nil }
        let r = o.distance(to: base[0]), normal = spaceAreaVector(base).unit
        if v.count == 2 * n, m.faces.count == n + 2 {
            let w = v[n] - v[0]
            guard w.cross(normal).length < 1e-6 * w.length else { return nil }
            let a = v[1] - v[0], b = v[n - 1] - v[0]
            if n == 4, abs(a.dot(b)) < 1e-6 * a.length * b.length, (v[0] + a + b).distance(to: v[2]) < 1e-6 * a.length { return .box(Vec3(a.length, b.length, w.length)) }
            return .prism(r: r, h: w.length)
        }
        if v.count == n + 1 {
            let w = v[n] - o
            if w.cross(normal).length < 1e-6 * w.length { return .cone(r: r, h: w.length) }
        }
        return nil
    }

    /// 平面多边形的外接圆圆心（各顶点共圆时）
    private static func circumcenter(_ p: [Vec3]) -> Vec3? {
        guard p.count >= 3 else { return nil }
        let a = p[1] - p[0], b = p[2] - p[0], n = a.cross(b), d = 2 * n.dot(n)
        guard d > 1e-18 else { return nil }
        let o = p[0] + (n.cross(a) * b.dot(b) + b.cross(n) * a.dot(a)) * (1 / d), r = o.distance(to: p[0])
        return p.allSatisfy { abs($0.distance(to: o) - r) < 1e-6 * r } ? o : nil
    }

    /// 一个立体，或者四个点连成的三棱锥
    public static func body(_ ids: [UUID], _ g: [UUID: SpaceGeometry]) -> SpaceMesh? {
        if ids.count == 1, case .solid(let m)? = g[ids[0]] { return m }
        return .tetrahedron(ids.compactMap { g[$0]?.asPoint })
    }
}
