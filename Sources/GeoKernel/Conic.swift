import Foundation

// MARK: - 圆锥曲线

public enum ConicKind: String, Codable, CaseIterable, Sendable {
    case ellipse, hyperbola, parabola

    public var title: String {
        switch self {
        case .ellipse: return "椭圆"
        case .hyperbola: return "双曲线"
        case .parabola: return "抛物线"
        }
    }
}

/// 圆锥曲线（局部坐标：X 沿 axis，Y 沿 axis 的左法向）
/// - 椭圆：X²/a² + Y²/b² = 1
/// - 双曲线：X²/a² − Y²/b² = 1
/// - 抛物线：顶点为 center，Y² = 4fX，其中 f = a 为焦距（顶点到焦点）
public struct ConicGeom: Equatable, Sendable {
    public var kind: ConicKind
    public var center: Vec2
    public var axis: Vec2
    public var a: Double
    public var b: Double

    public init(kind: ConicKind, center: Vec2, axis: Vec2, a: Double, b: Double) {
        self.kind = kind; self.center = center; self.axis = axis.normalized; self.a = a; self.b = b
    }

    public var normal: Vec2 { axis.perp }

    /// 半焦距 c（抛物线为焦距 f）
    public var c: Double {
        switch kind {
        case .ellipse: return max(0, a * a - b * b).squareRoot()
        case .hyperbola: return (a * a + b * b).squareRoot()
        case .parabola: return a
        }
    }

    public var eccentricity: Double {
        switch kind {
        case .ellipse, .hyperbola: return c / a
        case .parabola: return 1
        }
    }

    public var foci: [Vec2] {
        switch kind {
        case .ellipse, .hyperbola: return [center + axis * c, center - axis * c]
        case .parabola: return [center + axis * a]
        }
    }

    func local(_ p: Vec2) -> (X: Double, Y: Double) {
        let d = p - center
        return (d.dot(axis), d.dot(normal))
    }

    func world(_ X: Double, _ Y: Double) -> Vec2 { center + axis * X + normal * Y }

    /// 隐式方程的值（在曲线上为 0）
    public func implicit(_ p: Vec2) -> Double {
        let (X, Y) = local(p)
        switch kind {
        case .ellipse: return X * X / (a * a) + Y * Y / (b * b) - 1
        case .hyperbola: return X * X / (a * a) - Y * Y / (b * b) - 1
        case .parabola: return Y * Y - 4 * a * X
        }
    }

    /// 参数方程。椭圆 t∈[0,2π)；双曲线 t∈(−π/2,π/2) 为右支、(π/2,3π/2) 为左支；抛物线 t 为纵向坐标 Y
    public func point(at t: Double) -> Vec2? {
        switch kind {
        case .ellipse:
            return world(a * cos(t), b * sin(t))
        case .hyperbola:
            let ct = cos(t)
            guard abs(ct) > 1e-9 else { return nil }
            return world(a / ct, b * tan(t))
        case .parabola:
            return world(t * t / (4 * a), t)
        }
    }

    /// 点对应的参数（点不必恰好在曲线上）
    public func parameter(of p: Vec2) -> Double {
        let (X, Y) = local(p)
        switch kind {
        case .ellipse:
            return atan2(Y / b, X / a)
        case .hyperbola:
            let s = X == 0 ? 1e-9 : X
            return atan2(Y * a / (b * s), a / s)
        case .parabola:
            return Y
        }
    }

    /// 参数分段（抛物线取 ±range）
    public func domains(range: Double = 200) -> [ClosedRange<Double>] {
        switch kind {
        case .ellipse: return [0...(2 * .pi)]
        case .hyperbola:
            let e = 1e-3
            return [(-Double.pi / 2 + e)...(Double.pi / 2 - e), (Double.pi / 2 + e)...(3 * Double.pi / 2 - e)]
        case .parabola: return [(-range)...range]
        }
    }

    /// 曲线上离 w 最近的参数（先取近似参数，再局部细化）
    public func closestParameter(to w: Vec2) -> Double {
        var best = parameter(of: w)
        var bd = point(at: best)?.distance(to: w) ?? .infinity
        var span: Double = kind == .parabola ? max(1, abs(best)) : 0.6
        for _ in 0..<5 {
            for i in -20...20 {
                let t = best + span * Double(i) / 20
                if kind == .hyperbola, abs(cos(t)) < 1e-6 { continue }
                if let p = point(at: t) {
                    let d = p.distance(to: w)
                    if d < bd { bd = d; best = t }
                }
            }
            span /= 6
        }
        return best
    }

    /// 在矩形 [lo, hi]（世界坐标）可见部分采样，返回若干段折线（世界坐标）
    public func samples(in lo: Vec2, _ hi: Vec2, count: Int = 360) -> [[Vec2]] {
        switch kind {
        case .ellipse:
            return [(0...count).compactMap { point(at: 2 * .pi * Double($0) / Double(count)) }]
        case .hyperbola, .parabola:
            // 可见部分的 Y（局部纵坐标）一定在四个角的 Y 范围内
            let corners = [lo, hi, Vec2(lo.x, hi.y), Vec2(hi.x, lo.y)].map { local($0).Y }
            let margin = (hi - lo).length * 0.1
            let y0 = (corners.min() ?? -1) - margin, y1 = (corners.max() ?? 1) + margin
            if kind == .parabola {
                return [(0...count).compactMap { point(at: y0 + (y1 - y0) * Double($0) / Double(count)) }]
            }
            let th0 = atan(y0 / b), th1 = atan(y1 / b)
            let right = (0...count).compactMap { point(at: th0 + (th1 - th0) * Double($0) / Double(count)) }
            let left = (0...count).compactMap { point(at: .pi - th0 - (th1 - th0) * Double($0) / Double(count)) }
            return [right, left]
        }
    }

    /// 双曲线的渐近线方向
    public var asymptotes: [Vec2] {
        guard kind == .hyperbola else { return [] }
        return [(axis * a + normal * b).normalized, (axis * a - normal * b).normalized]
    }

    /// 由两个焦点和曲线上一点确定椭圆
    public static func ellipse(f1: Vec2, f2: Vec2, through p: Vec2) -> ConicGeom? {
        let a = (p.distance(to: f1) + p.distance(to: f2)) / 2
        let c = f1.distance(to: f2) / 2
        guard a > c + 1e-12, c >= 0 else { return nil }
        let axis = c > 1e-12 ? (f1 - f2).normalized : Vec2(1, 0)
        return ConicGeom(kind: .ellipse, center: (f1 + f2) / 2, axis: axis, a: a, b: (a * a - c * c).squareRoot())
    }

    /// 由两个焦点和曲线上一点确定双曲线
    public static func hyperbola(f1: Vec2, f2: Vec2, through p: Vec2) -> ConicGeom? {
        let a = abs(p.distance(to: f1) - p.distance(to: f2)) / 2
        let c = f1.distance(to: f2) / 2
        guard c > 1e-12, a > 1e-12, a < c - 1e-12 else { return nil }
        return ConicGeom(kind: .hyperbola, center: (f1 + f2) / 2, axis: (f1 - f2).normalized, a: a, b: (c * c - a * a).squareRoot())
    }

    /// 由焦点和准线确定抛物线
    public static func parabola(focus: Vec2, directrix l: LineGeom) -> ConicGeom? {
        let full = LineGeom(p: l.p, q: l.q, kind: .line)
        let foot = full.closestPoint(to: focus)
        let d = focus.distance(to: foot)
        guard d > 1e-12 else { return nil }
        let axis = (focus - foot).normalized
        return ConicGeom(kind: .parabola, center: (focus + foot) / 2, axis: axis, a: d / 2, b: 0)
    }
}

// MARK: - 圆弧 / 扇形

public struct ArcGeom: Equatable, Sendable {
    public var center: Vec2
    public var radius: Double
    /// 起始角（弧度）与逆时针转过的角度（0, 2π]
    public var start: Double
    public var sweep: Double
    public var sector: Bool

    public init(center: Vec2, radius: Double, start: Double, sweep: Double, sector: Bool) {
        self.center = center; self.radius = radius; self.start = start; self.sweep = sweep; self.sector = sector
    }

    public func point(at angle: Double) -> Vec2 { center + Vec2(cos(angle), sin(angle)) * radius }
    public var startPoint: Vec2 { point(at: start) }
    public var endPoint: Vec2 { point(at: start + sweep) }

    /// 角度是否落在弧上
    public func contains(angle: Double, tolerance: Double = 1e-9) -> Bool {
        var d = (angle - start).truncatingRemainder(dividingBy: 2 * .pi)
        if d < 0 { d += 2 * .pi }
        return d <= sweep + tolerance || d >= 2 * .pi - tolerance
    }

    public func contains(point p: Vec2) -> Bool {
        let d = p - center
        return contains(angle: atan2(d.y, d.x), tolerance: 1e-7)
    }

    /// 把角度夹到弧的范围内（取较近的端点）
    public func clamp(angle: Double) -> Double {
        if contains(angle: angle) {
            var d = (angle - start).truncatingRemainder(dividingBy: 2 * .pi)
            if d < 0 { d += 2 * .pi }
            return start + min(d, sweep)
        }
        let p = point(at: angle)
        return p.distance(to: startPoint) < p.distance(to: endPoint) ? start : start + sweep
    }

    public var length: Double { radius * sweep }
    public var sectorArea: Double { radius * radius * sweep / 2 }
}

// MARK: - 一般曲线求交（数值）

extension GeoMath {
    /// 参数化表示：点函数 + 参数区间
    struct Param {
        var point: (Double) -> Vec2?
        var domains: [ClosedRange<Double>]
        var samples: Int
        var bounded: Bool
    }

    /// 隐式表示：值为 0 的点在曲线上；valid 判断交点是否在对象的有效范围内
    struct Implicit {
        var value: (Vec2) -> Double
        var valid: (Vec2) -> Bool
        var branches: [(Vec2) -> Double] = []
    }

    static func param(_ g: Geometry) -> Param? {
        switch g {
        case .line(let l):
            let dom: ClosedRange<Double>
            switch l.kind {
            case .segment, .vector: dom = 0...1
            case .ray: dom = 0...400
            case .line: dom = -400...400
            }
            return Param(point: { l.point(at: $0) }, domains: [dom], samples: l.kind.isFinite ? 200 : 4000, bounded: l.kind.isFinite)
        case .circle(let c, let r):
            return Param(point: { c + Vec2(cos($0), sin($0)) * r }, domains: [0...(2 * .pi)], samples: 720, bounded: true)
        case .arc(let a):
            return Param(point: { a.point(at: $0) }, domains: [a.start...(a.start + a.sweep)], samples: 360, bounded: true)
        case .conic(let k):
            let n = k.kind == .ellipse ? 720 : 3000
            return Param(point: { k.point(at: $0) }, domains: k.domains(), samples: n, bounded: k.kind == .ellipse)
        case .function(let f):
            if f.isBaseGraph {
                let lo = max(f.tMin ?? -60, -60), hi = min(f.tMax ?? 60, 60)
                guard hi > lo else { return nil }
                return Param(point: { f.point(at: $0) }, domains: [lo...hi], samples: 4000, bounded: false)
            }
            guard let a = f.tMin, let b = f.tMax else { return nil }
            return Param(point: { f.point(at: $0) }, domains: [a...b], samples: 3000, bounded: true)
        default:
            return nil
        }
    }

    static func implicit(_ g: Geometry) -> Implicit? {
        switch g {
        case .line(let l):
            let d = l.direction.normalized
            return Implicit(value: { ($0 - l.p).cross(d) }, valid: { l.contains(parameter: l.parameter(of: $0), tolerance: 1e-7) })
        case .circle(let c, let r):
            return Implicit(value: { ($0 - c).lengthSquared - r * r }, valid: { _ in true })
        case .arc(let a):
            return Implicit(value: { ($0 - a.center).lengthSquared - a.radius * a.radius }, valid: { a.contains(point: $0) })
        case .conic(let k):
            return Implicit(value: { k.implicit($0) }, valid: { _ in true })
        case .implicit(let f):
            return Implicit(value: f.value, valid: { _ in true }, branches: f.intersectionBranches)
        case .function(let f) where f.isBaseGraph:
            // 变换过的图像：先变回去
            let inv = f.map?.inverse ?? .identity
            var base = f
            base.map = nil
            let g = base
            return Implicit(value: { w in
                let p = inv.apply(w)
                guard let q = g.point(at: p.x) else { return .nan }
                return p.y - q.y
            }, valid: { w in
                let p = inv.apply(w)
                if let a = f.tMin, p.x < a - 1e-9 { return false }
                if let b = f.tMax, p.x > b + 1e-9 { return false }
                return true
            })
        default:
            return nil
        }
    }

    /// 数值求交：在 P 的参数上找 F(P(t)) 的变号点，再二分细化；不变号的相切点（|F| 的局部极小几乎为 0）
    /// 用 Brent 法找出来（变号法会漏掉相切，思路来自 GeoGebra 解四次方程能得到重根）。
    /// 返回按参数排序的交点（最多 8 个，不足补 nil）
    static func numericIntersections(_ p: Param, _ f: Implicit, selfValid: (Vec2) -> Bool = { _ in true }) -> [Vec2?] {
        if !f.branches.isEmpty {
            var out = [Vec2?]()
            for branch in f.branches {
                // 分支切口和极点也可能变号。真根处残差比两侧小，不能只看一侧的差分。
                let part = Implicit(value: branch, valid: { q in
                    let v = abs(branch(q))
                    if v == 0 { return true }
                    let h = 1e-5 * max(1, q.length)
                    for d in [Vec2(h, 0), Vec2(0, h)] {
                        let a = abs(branch(q - d)), b = abs(branch(q + d))
                        if a.isFinite && b.isFinite && v < min(a, b) * 0.01 { return true }
                    }
                    return false
                })
                for q in numericIntersections(p, part, selfValid: selfValid).compactMap({ $0 }) {
                    if !out.contains(where: { $0.map { $0.distance(to: q) < 1e-7 } ?? false }) { out.append(q) }
                    if out.count == 8 { return out }
                }
            }
            while out.count < 8 { out.append(nil) }
            return out
        }
        var found: [Vec2] = []
        /// q 到 F = 0 的距离（|F| / |∇F|，梯度用差分）
        func gap(_ q: Vec2) -> Double {
            let v = f.value(q)
            guard v.isFinite else { return .infinity }
            let h = 1e-6 * max(1, abs(q.x), abs(q.y))
            let gx = (f.value(q + Vec2(h, 0)) - f.value(q - Vec2(h, 0))) / (2 * h)
            let gy = (f.value(q + Vec2(0, h)) - f.value(q - Vec2(0, h))) / (2 * h)
            let g = (gx * gx + gy * gy).squareRoot()
            return g.isFinite && g > 1e-300 ? abs(v) / g : (v == 0 ? 0 : .infinity)
        }
        for dom in p.domains {
            // 有界曲线的两个端点正好在另一条线上（例如修剪剩下的一段，端点就是交点）：两边没有变号，要单独看
            if p.bounded {
                for t in [dom.lowerBound, dom.upperBound] {
                    if let q = p.point(t), gap(q) < 1e-9 * max(1, q.length) { found.append(q) }
                }
            }
            let n = p.samples
            var prevT = dom.lowerBound
            var prevV: Double? = p.point(prevT).map(f.value)
            var beforeT = prevT, beforeV: Double? = nil
            for i in 1...n {
                let t = dom.lowerBound + (dom.upperBound - dom.lowerBound) * Double(i) / Double(n)
                let v: Double? = p.point(t).map(f.value)
                // 相切：前一个点的 |F| 比两边都小，三个点同号
                if let a = beforeV, let m = prevV, let b = v, a.isFinite, m.isFinite, b.isFinite, m != 0,
                   (a > 0) == (m > 0), (m > 0) == (b > 0), abs(m) < abs(a), abs(m) <= abs(b) {
                    let tm = FunctionFeatures.brentMinimum({ s in p.point(s).map { abs(f.value($0)) } ?? .infinity }, beforeT, t)
                    if let q = p.point(tm), gap(q) < 1e-7 * max(1, q.length) { found.append(q) }
                }
                beforeT = prevT; beforeV = prevV
                if let a = prevV, let b = v, a.isFinite, b.isFinite {
                    if a == 0 {
                        if let q = p.point(prevT) { found.append(q) }
                    } else if a * b < 0,
                              let tm = FunctionFeatures.brentRoot({ s in p.point(s).map(f.value) }, prevT, t, a, b) {
                        // 排除渐近线等不连续处：根附近的值应该很小
                        if let q = p.point(tm), abs(f.value(q)) < max(abs(a), abs(b)) {
                            found.append(q)
                        }
                    }
                }
                prevT = t
                prevV = v
            }
        }
        var out: [Vec2?] = []
        for q in found where f.valid(q) && selfValid(q) {
            if !out.contains(where: { $0.map { $0.distance(to: q) < 1e-7 } ?? false }) { out.append(q) }
        }
        out = Array(out.prefix(8))
        while out.count < 8 { out.append(nil) }
        return out
    }

    /// 任意两条曲线（直线、圆、圆弧、圆锥曲线、函数图像）的交点
    static func generalIntersections(_ a: Geometry, _ b: Geometry) -> [Vec2?] {
        // 选择“有界的参数曲线 + 另一条的隐式方程”
        let pa = param(a), pb = param(b), fa = implicit(a), fb = implicit(b)
        if let pa, let fb, pa.bounded || pb == nil || fa == nil {
            return numericIntersections(pa, fb, selfValid: fa?.valid ?? { _ in true })
        }
        if let pb, let fa {
            return numericIntersections(pb, fa, selfValid: fb?.valid ?? { _ in true })
        }
        if let pa, let fb {
            return numericIntersections(pa, fb)
        }
        // 两条参数曲线（含极坐标曲线）：折线求交，再用牛顿法在两个参数上修正
        if let pa, let pb, pa.bounded, pb.bounded {
            return paramParamIntersections(pa, pb)
        }
        return []
    }

    static func paramParamIntersections(_ a: Param, _ b: Param) -> [Vec2?] {
        struct Pt { var t: Double, p: Vec2 }
        func runs(_ c: Param) -> [[Pt]] {
            var out: [[Pt]] = []
            for dom in c.domains {
                let n = min(c.samples, 1200)
                var cur: [Pt] = []
                for i in 0...n {
                    let t = dom.lowerBound + (dom.upperBound - dom.lowerBound) * Double(i) / Double(n)
                    if let p = c.point(t), p.x.isFinite, p.y.isFinite { cur.append(Pt(t: t, p: p)) } else if cur.count > 1 { out.append(cur); cur = [] } else { cur = [] }
                }
                if cur.count > 1 { out.append(cur) }
            }
            return out
        }
        let ra = runs(a), rb = runs(b)
        guard !ra.isEmpty, !rb.isEmpty else { return Array(repeating: nil, count: 8) }
        // b 的线段放进网格
        var lo = Vec2(.infinity, .infinity), hi = Vec2(-.infinity, -.infinity)
        for r in ra + rb { for q in r { lo = Vec2(min(lo.x, q.p.x), min(lo.y, q.p.y)); hi = Vec2(max(hi.x, q.p.x), max(hi.y, q.p.y)) } }
        let span = max(hi.x - lo.x, hi.y - lo.y, 1e-9), cells = 64, cw = span / Double(cells) + 1e-12
        func cell(_ v: Double, _ o: Double) -> Int { min(cells - 1, max(0, Int((v - o) / cw))) }
        var grid: [Int: [(Pt, Pt)]] = [:]
        for r in rb {
            for i in 0..<(r.count - 1) {
                let s = r[i], e = r[i + 1]
                // 跳过断开处（渐近线）
                if s.p.distance(to: e.p) > span * 0.25 { continue }
                for x in cell(min(s.p.x, e.p.x), lo.x)...cell(max(s.p.x, e.p.x), lo.x) {
                    for y in cell(min(s.p.y, e.p.y), lo.y)...cell(max(s.p.y, e.p.y), lo.y) { grid[x * cells + y, default: []].append((s, e)) }
                }
            }
        }
        var found: [Vec2] = []
        /// 牛顿法：解 a(t) = b(u)。每步 da·dt − db·du = −f，f = a(t) − b(u)
        func refine(_ t0: Double, _ u0: Double) -> Vec2? {
            var t = t0, u = u0
            for _ in 0..<30 {
                guard let pa = a.point(t), let pb = b.point(u) else { return nil }
                let f = pa - pb
                if f.length < 1e-13 * max(1, pa.length) { return pa }
                let h = 1e-7 * max(1, abs(t)), k = 1e-7 * max(1, abs(u))
                guard let ta = a.point(t + h), let ub = b.point(u + k) else { return nil }
                let da = (ta - pa) / h, db = (ub - pb) / k
                let det = da.cross(db * -1)
                guard abs(det) > 1e-14 else { return nil }
                let r = f * -1
                t += r.cross(db * -1) / det
                u += da.cross(r) / det
            }
            guard let pa = a.point(t), let pb = b.point(u), pa.distance(to: pb) < 1e-8 * max(1, pa.length) else { return nil }
            return pa
        }
        for r in ra {
            for i in 0..<(r.count - 1) {
                let s = r[i], e = r[i + 1]
                if s.p.distance(to: e.p) > span * 0.25 { continue }
                var seen = Set<Int>()
                for x in cell(min(s.p.x, e.p.x), lo.x)...cell(max(s.p.x, e.p.x), lo.x) {
                    for y in cell(min(s.p.y, e.p.y), lo.y)...cell(max(s.p.y, e.p.y), lo.y) {
                        for (k, seg) in (grid[x * cells + y] ?? []).enumerated() {
                            guard seen.insert((x * cells + y) &* 100_003 &+ k).inserted else { continue }
                            let (c, d) = seg
                            let p = e.p - s.p, q = d.p - c.p, den = p.cross(q)
                            guard abs(den) > 1e-300 else { continue }
                            let w = c.p - s.p
                            let ta = w.cross(q) / den, tb = w.cross(p) / den
                            guard ta >= -1e-9, ta <= 1 + 1e-9, tb >= -1e-9, tb <= 1 + 1e-9 else { continue }
                            let guess = s.p + p * ta
                            let q2 = refine(s.t + (e.t - s.t) * ta, c.t + (d.t - c.t) * tb).flatMap { $0.distance(to: guess) < span * 0.01 ? $0 : nil } ?? guess
                            if !found.contains(where: { $0.distance(to: q2) < 1e-7 * max(1, span) }) { found.append(q2) }
                        }
                    }
                }
            }
        }
        var out: [Vec2?] = Array(found.prefix(8))
        while out.count < 8 { out.append(nil) }
        return out
    }

    /// 直线与圆锥曲线：代入得到关于 t 的二次方程（精确）
    public static func lineConic(_ l: LineGeom, _ k: ConicGeom) -> [Vec2?] {
        // 在局部坐标中：P(t) = P0 + t·D
        let (X0, Y0) = k.local(l.p)
        let d = l.direction
        let DX = d.dot(k.axis), DY = d.dot(k.normal)
        var A = 0.0, B = 0.0, C = 0.0
        switch k.kind {
        case .ellipse:
            let ia = 1 / (k.a * k.a), ib = 1 / (k.b * k.b)
            A = DX * DX * ia + DY * DY * ib
            B = 2 * (X0 * DX * ia + Y0 * DY * ib)
            C = X0 * X0 * ia + Y0 * Y0 * ib - 1
        case .hyperbola:
            let ia = 1 / (k.a * k.a), ib = 1 / (k.b * k.b)
            A = DX * DX * ia - DY * DY * ib
            B = 2 * (X0 * DX * ia - Y0 * DY * ib)
            C = X0 * X0 * ia - Y0 * Y0 * ib - 1
        case .parabola:
            A = DY * DY
            B = 2 * Y0 * DY - 4 * k.a * DX
            C = Y0 * Y0 - 4 * k.a * X0
        }
        var ts: [Double] = []
        let scale = max(abs(A), abs(B), abs(C), 1e-300)
        if abs(A) < 1e-12 * scale {
            // 与渐近线 / 抛物线轴平行：只有一个交点
            if abs(B) > 1e-12 * scale { ts = [-C / B] }
        } else {
            var disc = B * B - 4 * A * C
            if disc < 0 && disc > -1e-9 * max(1, B * B) { disc = 0 }
            if disc >= 0 {
                let s = disc.squareRoot()
                ts = [(-B - s) / (2 * A), (-B + s) / (2 * A)].sorted()
            }
        }
        var out: [Vec2?] = ts.map { l.contains(parameter: $0) ? l.point(at: $0) : nil }
        while out.count < 2 { out.append(nil) }
        return out
    }
}
