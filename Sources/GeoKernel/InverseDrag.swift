import Foundation

// MARK: - 反向拖动
//
// 拖动一个由别的对象决定的点（例如两条切线的交点）时，固定所有曲线，只调整它上游“曲线上的点”
// 在各自曲线上的位置，使被拖的点尽量落在鼠标处。数值求解：阻尼最小二乘（Levenberg–Marquardt），
// 雅可比用差分。从当前状态出发迭代，鼠标连续移动时解也连续。

public enum InverseDrag {
    /// 被拖的点上游可以调整的“曲线上的点”（未锁定），按画板顺序
    public static func handles(for point: UUID, in sketch: Sketch) -> [UUID] {
        let up = sketch.ancestors(of: [point])
        return sketch.objects.filter { up.contains($0.id) && !$0.locked && parameters(of: $0.definition) != nil }.map(\.id)
    }

    /// 曲线上的点的参数
    static func parameters(of d: Definition) -> [Double]? {
        switch d {
        case .pointOnLine(_, let t), .pointOnCurve(_, let t), .solidEdgePoint(_, _, _, let t): return [t]
        case .pointOnCircle(_, let a): return [a]
        case .solidSurfacePoint(_, let a, let t): return [a, t]
        default: return nil
        }
    }

    /// 换上新参数，并限制在载体的有效范围内（线段、圆弧、双曲线的一支……）
    static func with(_ d: Definition, _ p: [Double], start: [Double], geometry g: [UUID: Geometry]) -> Definition {
        switch d {
        case .pointOnLine(let l, _):
            let t = g[l]?.asLine?.clamp(p[0]) ?? p[0]
            return .pointOnLine(line: l, t: t)
        case .pointOnCircle(let c, _):
            if case .arc(let a)? = g[c] { return .pointOnCircle(circle: c, angle: a.clamp(angle: p[0])) }
            return .pointOnCircle(circle: c, angle: p[0])
        case .pointOnCurve(let c, _):
            var t = p[0]
            if let geo = g[c], !isClosed(geo), let doms = GeoMath.param(geo)?.domains, !doms.isEmpty {
                // 留在起始参数所在的那一段（双曲线不会跳到另一支）
                let home = doms.min { distance(start[0], $0) < distance(start[0], $1) }!
                t = min(max(t, home.lowerBound), home.upperBound)
            }
            return .pointOnCurve(curve: c, t: t)
        case .solidEdgePoint(let s, let i, let j, _):
            return .solidEdgePoint(solid: s, i: i, j: j, t: min(1, max(0, p[0])))
        case .solidSurfacePoint(let s, _, _):
            return .solidSurfacePoint(solid: s, angle: p[0], t: min(1, max(0, p[1])))
        default:
            return d
        }
    }

    private static func isClosed(_ g: Geometry) -> Bool {
        switch g {
        case .circle: return true
        case .conic(let k): return k.kind == .ellipse
        default: return false
        }
    }

    private static func distance(_ t: Double, _ r: ClosedRange<Double>) -> Double {
        t < r.lowerBound ? r.lowerBound - t : (t > r.upperBound ? t - r.upperBound : 0)
    }

    /// 调整 handles 的参数，使 point 尽量落在 target。返回新画板（只改了 handles 的定义）。
    public static func solve(_ sketch: Sketch, point: UUID, to target: Vec2, handles: [UUID]) -> Sketch {
        guard !handles.isEmpty else { return sketch }
        // 只计算被拖点的上游（和滑块变量），快
        let keep = sketch.ancestors(of: [point]).union([point])
        var sub = sketch
        sub.objects = sketch.objects.filter { keep.contains($0.id) || $0.kind == .slider }

        let defs = handles.map { sub[$0]!.definition }
        let start = defs.flatMap { parameters(of: $0)! }
        let sizes = defs.map { parameters(of: $0)!.count }
        let n = start.count

        func apply(_ x: [Double], to s: inout Sketch, geometry g: [UUID: Geometry]) {
            var k = 0
            for (i, id) in handles.enumerated() {
                let p = Array(x[k..<(k + sizes[i])]), p0 = Array(start[k..<(k + sizes[i])])
                s[id]?.definition = with(defs[i], p, start: p0, geometry: g)
                k += sizes[i]
            }
        }
        /// 读回实际（限制范围后的）参数
        func read(_ s: Sketch) -> [Double] { handles.flatMap { parameters(of: s[$0]!.definition)! } }

        let g0 = Solver.evaluate(sub)
        func residual(_ x: [Double]) -> (Vec2, [Double], Sketch)? {
            var s = sub
            apply(x, to: &s, geometry: g0)
            guard let p = Solver.evaluate(s)[point]?.asPoint, p.x.isFinite, p.y.isFinite else { return nil }
            return (p - target, read(s), s)
        }

        guard var cur = residual(start) else { return sketch }
        var x = cur.1
        var lambda = 1e-3
        let scale = max(1, target.length)
        for _ in 0..<30 {
            let f = cur.0
            if f.length < 1e-10 * scale { break }
            // 差分雅可比 J（2 × n）
            var J = [[Double]](repeating: [Double](repeating: 0, count: n), count: 2)
            for j in 0..<n {
                let h = 1e-6 * max(1, abs(x[j]))
                var xp = x; xp[j] += h
                var xm = x; xm[j] -= h
                if let a = residual(xp), let b = residual(xm), a.1[j] != b.1[j] {
                    let dt = a.1[j] - b.1[j]
                    J[0][j] = (a.0.x - b.0.x) / dt
                    J[1][j] = (a.0.y - b.0.y) / dt
                } else if let a = residual(xp), a.1[j] != x[j] {
                    let dt = a.1[j] - x[j]
                    J[0][j] = (a.0.x - f.x) / dt
                    J[1][j] = (a.0.y - f.y) / dt
                } else if let b = residual(xm), b.1[j] != x[j] {
                    let dt = b.1[j] - x[j]
                    J[0][j] = (b.0.x - f.x) / dt
                    J[1][j] = (b.0.y - f.y) / dt
                }
            }
            // (JᵀJ + λ·diag) δ = −Jᵀf
            var improved = false
            for _ in 0..<8 {
                var A = [[Double]](repeating: [Double](repeating: 0, count: n), count: n)
                var rhs = [Double](repeating: 0, count: n)
                for r in 0..<n {
                    for c in 0..<n { A[r][c] = J[0][r] * J[0][c] + J[1][r] * J[1][c] }
                    rhs[r] = -(J[0][r] * f.x + J[1][r] * f.y)
                }
                for r in 0..<n { A[r][r] += lambda * max(A[r][r], 1e-9) + 1e-12 }
                guard let delta = solveLinear(A, rhs) else { lambda *= 10; continue }
                let xn = zip(x, delta).map { $0 + $1 }
                if let next = residual(xn), next.0.length < f.length {
                    cur = next; x = next.1
                    lambda = max(lambda / 4, 1e-9)
                    improved = true
                    break
                }
                lambda *= 10
            }
            if !improved { break }
        }
        var out = sketch
        for id in handles { out[id]?.definition = cur.2[id]!.definition }
        return out
    }

    /// 高斯消元（列主元）
    static func solveLinear(_ A: [[Double]], _ b: [Double]) -> [Double]? {
        let n = b.count
        var m = A, v = b
        for c in 0..<n {
            guard let p = (c..<n).max(by: { abs(m[$0][c]) < abs(m[$1][c]) }), abs(m[p][c]) > 1e-300 else { return nil }
            m.swapAt(c, p); v.swapAt(c, p)
            for r in (c + 1)..<n where m[r][c] != 0 {
                let k = m[r][c] / m[c][c]
                for j in c..<n { m[r][j] -= k * m[c][j] }
                v[r] -= k * v[c]
            }
        }
        var x = [Double](repeating: 0, count: n)
        for r in stride(from: n - 1, through: 0, by: -1) {
            var s = v[r]
            for j in (r + 1)..<n { s -= m[r][j] * x[j] }
            x[r] = s / m[r][r]
        }
        return x.allSatisfy(\.isFinite) ? x : nil
    }
}
