import Foundation

/// 直线类几何：经过 p、q，方向 q - p；参数 t 表示 p + t (q - p)
public struct LineGeom: Equatable, Sendable {
    public var p: Vec2
    public var q: Vec2
    public var kind: LineKind
    public init(p: Vec2, q: Vec2, kind: LineKind) { self.p = p; self.q = q; self.kind = kind }

    public var direction: Vec2 { q - p }
    public func point(at t: Double) -> Vec2 { p + direction * t }

    /// 点在直线上的投影参数（未截断）
    public func parameter(of pt: Vec2) -> Double {
        let d = direction
        let l2 = d.lengthSquared
        return l2 > 0 ? (pt - p).dot(d) / l2 : 0
    }

    /// 参数是否落在对象范围内（线段 [0,1]，射线 [0,∞)）
    public func contains(parameter t: Double, tolerance: Double = 1e-9) -> Bool {
        switch kind {
        case .line: return true
        case .ray: return t >= -tolerance
        case .segment, .vector: return t >= -tolerance && t <= 1 + tolerance
        }
    }

    public func clamp(_ t: Double) -> Double {
        switch kind {
        case .line: return t
        case .ray: return max(0, t)
        case .segment, .vector: return min(1, max(0, t))
        }
    }

    /// 对象上离 pt 最近的点
    public func closestPoint(to pt: Vec2) -> Vec2 { point(at: clamp(parameter(of: pt))) }
    public func distance(to pt: Vec2) -> Double { closestPoint(to: pt).distance(to: pt) }

    /// 在矩形内可见的部分（Liang–Barsky 裁剪），返回端点
    public func clipped(to minP: Vec2, _ maxP: Vec2) -> (Vec2, Vec2)? {
        let d = direction
        guard d.lengthSquared > 0 else { return nil }
        var t0 = -Double.infinity, t1 = Double.infinity
        switch kind {
        case .segment, .vector: t0 = 0; t1 = 1
        case .ray: t0 = 0
        case .line: break
        }
        let checks: [(Double, Double)] = [
            (-d.x, p.x - minP.x), (d.x, maxP.x - p.x),
            (-d.y, p.y - minP.y), (d.y, maxP.y - p.y),
        ]
        for (pp, qq) in checks {
            if abs(pp) < 1e-15 {
                if qq < 0 { return nil }
            } else {
                let r = qq / pp
                if pp < 0 { t0 = max(t0, r) } else { t1 = min(t1, r) }
            }
        }
        guard t0 <= t1, t0.isFinite, t1.isFinite else { return nil }
        return (point(at: t0), point(at: t1))
    }
}

/// 函数图像：y = f(x)（可限定定义域）或参数方程 (x(t), y(t))
public struct FunctionGeom: Equatable, Sendable {
    public enum Form: Equatable, Sendable {
        case graph(Expr)
        case parametric(Expr, Expr)
    }
    public var form: Form { didSet { compiled = CompiledForm() } }
    public var tMin: Double?
    public var tMax: Double?
    /// 表达式中用到的滑块变量
    public var variables: [String: Double] { didSet { compiled = CompiledForm() } }
    private var compiled = CompiledForm()
    /// 变换（旋转、平移……）得到的像：先按 form 算，再作这个变换
    public var map: Similarity?

    public init(form: Form, tMin: Double?, tMax: Double?, variables: [String: Double] = [:]) {
        self.form = form; self.tMin = tMin; self.tMax = tMax; self.variables = variables
    }

    public static func == (a: FunctionGeom, b: FunctionGeom) -> Bool {
        a.form == b.form && a.tMin == b.tMin && a.tMax == b.tMax && a.variables == b.variables && a.map == b.map
    }

    /// 原来是 y = f(x) 的图像（可能经过变换）
    public var isBaseGraph: Bool { if case .graph = form { return true }; return false }
    public var isGraph: Bool { isBaseGraph && map == nil }

    /// 在矩形 [lo, hi] 里可能看得见的参数范围
    public func visibleRange(_ lo: Vec2, _ hi: Vec2) -> ClosedRange<Double>? {
        var a = tMin ?? -.infinity, b = tMax ?? .infinity
        if isBaseGraph {
            let inv = map?.inverse ?? .identity
            let xs = [lo, hi, Vec2(lo.x, hi.y), Vec2(hi.x, lo.y)].map { inv.apply($0).x }
            a = max(a, xs.min()!); b = min(b, xs.max()!)
        }
        return a.isFinite && b.isFinite && b > a ? a...b : nil
    }

    public func clamp(_ t: Double) -> Double {
        var v = t
        if let a = tMin { v = max(a, v) }
        if let b = tMax { v = min(b, v) }
        return v
    }

    public func point(at t: Double) -> Vec2? {
        guard let p = basePoint(at: t) else { return nil }
        return map?.apply(p) ?? p
    }

    private func basePoint(at t: Double) -> Vec2? {
        if let (f, g) = compiled.get(form, variables) {
            let u = f(t)
            guard u.isFinite else { return nil }
            guard let g else { return Vec2(t, u) }
            let v = g(t)
            return v.isFinite ? Vec2(u, v) : nil
        }
        switch form {
        case .graph(let e):
            var v = variables; v["x"] = t
            guard let y = try? e.evaluate(EvalContext(variables: v)), y.isFinite else { return nil }
            return Vec2(t, y)
        case .parametric(let ex, let ey):
            var v = variables; v["t"] = t
            let ctx = EvalContext(variables: v)
            guard let x = try? ex.evaluate(ctx), let y = try? ey.evaluate(ctx), x.isFinite, y.isFinite else { return nil }
            return Vec2(x, y)
        }
    }

    /// 圆锥曲线写成参数曲线（修剪时用）：椭圆 t ∈ [0, 2π]；双曲线 branch 0 为右支、1 为左支；抛物线 t 为纵向坐标，取 ±200
    public static func conic(_ k: ConicGeom, branch: Int = 0) -> FunctionGeom {
        let t = Expr.variable("t")
        func n(_ v: Double) -> Expr { .number(v) }
        func mul(_ a: Expr, _ b: Expr) -> Expr { .binary("*", a, b) }
        func add(_ a: Expr, _ b: Expr) -> Expr { .binary("+", a, b) }
        // 世界坐标 = center + axis·X + normal·Y
        func world(_ X: Expr, _ Y: Expr) -> (Expr, Expr) {
            (add(n(k.center.x), add(mul(n(k.axis.x), X), mul(n(k.normal.x), Y))),
             add(n(k.center.y), add(mul(n(k.axis.y), X), mul(n(k.normal.y), Y))))
        }
        let (x, y): (Expr, Expr)
        let lo: Double, hi: Double
        switch k.kind {
        case .ellipse:
            (x, y) = world(mul(n(k.a), .call("cos", [t])), mul(n(k.b), .call("sin", [t])))
            (lo, hi) = (0, 2 * .pi)
        case .hyperbola:
            (x, y) = world(.binary("/", n(k.a), .call("cos", [t])), mul(n(k.b), .call("tan", [t])))
            let e = 1e-3
            (lo, hi) = branch == 0 ? (-Double.pi / 2 + e, Double.pi / 2 - e) : (Double.pi / 2 + e, 3 * Double.pi / 2 - e)
        case .parabola:
            (x, y) = world(.binary("/", mul(t, t), n(4 * k.a)), t)
            (lo, hi) = (-200, 200)
        }
        return FunctionGeom(form: .parametric(x, y), tMin: lo, tMax: hi)
    }

    /// 首尾相接的参数曲线的真正周期：ρ = 2cos θ 在 [0, 2π] 上走了两圈，周期是 π。不封闭（或是函数图像）时为 nil
    public func closedPeriod() -> Double? {
        guard !isBaseGraph, let a = tMin, let b = tMax, b > a, let p = point(at: a), let q = point(at: b) else { return nil }
        let L = b - a
        var size = 0.0
        for i in 0..<16 { if let r = point(at: a + L * Double(i) / 16) { size = max(size, r.distance(to: p)) } }
        let tol = 1e-7 * max(1, size)
        guard size > 0, p.distance(to: q) < tol else { return nil }
        // 走了 k 圈：每隔 L/k 回到同一点
        for k in stride(from: 6, through: 2, by: -1) {
            let per = L / Double(k)
            let same = (0..<12).allSatisfy { i in
                let t = a + per * (Double(i) + 0.37) / 12
                guard let u = point(at: t), let v = point(at: t + per) else { return false }
                return u.distance(to: v) < tol * 10
            }
            if same { return per }
        }
        return L
    }

    /// 曲线经过 p 的所有参数（函数图像只有一个）。参数曲线在 [tMin, tMax]（封闭时在一个周期）里找
    public func parameters(of p: Vec2) -> [Double] {
        if isBaseGraph {
            let x = (map?.inverse ?? .identity).apply(p).x
            if let a = tMin, x < a - 1e-9 { return [] }
            if let b = tMax, x > b + 1e-9 { return [] }
            return [x]
        }
        guard let a = tMin, let b0 = tMax, b0 > a else { return [] }
        let b = a + (closedPeriod() ?? (b0 - a))
        let n = 2000, h = (b - a) / Double(n)
        var d: [Double] = []
        var size = 1.0
        for i in 0...n {
            let q = point(at: a + h * Double(i))
            d.append(q.map { $0.distance(to: p) } ?? .infinity)
            if let q { size = max(size, q.length) }
        }
        var out: [Double] = []
        for i in 0...n where d[i].isFinite && (i == 0 || d[i] <= d[i - 1]) && (i == n || d[i] <= d[i + 1]) {
            // 三分法细化
            var lo = max(a, a + h * Double(i - 1)), hi = min(b, a + h * Double(i + 1))
            for _ in 0..<60 {
                let m1 = lo + (hi - lo) / 3, m2 = hi - (hi - lo) / 3
                let f1 = point(at: m1)?.distance(to: p) ?? .infinity, f2 = point(at: m2)?.distance(to: p) ?? .infinity
                if f1 < f2 { hi = m2 } else { lo = m1 }
            }
            let t = (lo + hi) / 2
            if let q = point(at: t), q.distance(to: p) < 1e-6 * size, !out.contains(where: { abs($0 - t) < h * 0.5 }) { out.append(t) }
        }
        return out
    }

    /// 曲线上离 w 最近的参数（screenTolerance 用世界单位）
    public func closestParameter(to w: Vec2, near range: ClosedRange<Double>, samples: Int = 200) -> (t: Double, distance: Double)? {
        var best: (Double, Double)?
        let lo = clamp(range.lowerBound), hi = clamp(range.upperBound)
        guard hi >= lo else { return nil }
        for i in 0...samples {
            let t = lo + (hi - lo) * Double(i) / Double(samples)
            if let p = point(at: t) {
                let d = p.distance(to: w)
                if best == nil || d < best!.1 { best = (t, d) }
            }
        }
        return best.map { (t: $0.0, distance: $0.1) }
    }
}

/// 角标记：从顶点出发，起始方向 start，转过 sweep（弧度，带方向）
public struct AngleGeom: Equatable, Sendable {
    public var vertex: Vec2
    public var start: Double
    public var sweep: Double
    public var radius: Double
    public var isRight: Bool
}

/// Solver 计算出的实际几何（不持久化）
public enum Geometry: Equatable, Sendable {
    case point(Vec2)
    case line(LineGeom)
    case circle(center: Vec2, radius: Double)
    case polygon([Vec2])
    case axes
    case text(Vec2)
    case function(FunctionGeom)
    case angle(AngleGeom)
    case solid(SolidGeometry)
    case conic(ConicGeom)
    case arc(ArcGeom)
    case slider(SliderGeom)
    /// 轨迹等折线（在未定义处断开）
    case polyline([[Vec2]])
    /// 挖空填充 / 公共部分
    case fill(FillGeom)
    /// 图片占的矩形
    case image(lo: Vec2, hi: Vec2)
    case undefined

    public var asPoint: Vec2? {
        if case .point(let p) = self { return p }
        return nil
    }
    public var asLine: LineGeom? {
        if case .line(let l) = self { return l }
        return nil
    }
    public var asCircle: (center: Vec2, radius: Double)? {
        if case .circle(let c, let r) = self { return (c, r) }
        return nil
    }
    public var isDefined: Bool { self != .undefined }
    /// 能否参与求交
    public var isCurve: Bool {
        switch self {
        case .line, .circle, .conic, .arc: return true
        // 参数曲线（含极坐标曲线）有参数范围：和直线、圆、圆锥曲线、函数图像都能数值求交（两条参数曲线之间不行）
        case .function(let f): return f.isBaseGraph || (f.tMin != nil && f.tMax != nil)
        default: return false
        }
    }
}

// MARK: - 几何计算

public enum GeoMath {
    /// 两个曲线的交点候选。数组长度固定（直线-直线 1 个，其余 2 个），
    /// 每个下标就是 branch，不存在时为 nil。分支顺序是确定且连续的：
    /// - 直线-圆：按直线参数 t 从小到大
    /// - 圆-圆：先“圆心连线左侧”，后右侧
    public static func intersections(_ a: Geometry, _ b: Geometry) -> [Vec2?] {
        switch (a, b) {
        case (.line(let l1), .line(let l2)):
            return [lineLine(l1, l2)]
        case (.line(let l), .circle(let c, let r)), (.circle(let c, let r), .line(let l)):
            return lineCircle(l, c, r)
        case (.circle(let c1, let r1), .circle(let c2, let r2)):
            return circleCircle(c1, r1, c2, r2)
        case (.line(let l), .conic(let k)), (.conic(let k), .line(let l)):
            return lineConic(l, k)
        case (.line(let l), .arc(let ar)), (.arc(let ar), .line(let l)):
            return lineCircle(l, ar.center, ar.radius).map { p in p.flatMap { ar.contains(point: $0) ? $0 : nil } }
        case (.circle(let c, let r), .arc(let ar)), (.arc(let ar), .circle(let c, let r)):
            return circleCircle(c, r, ar.center, ar.radius).map { p in p.flatMap { ar.contains(point: $0) ? $0 : nil } }
        case (.arc(let a1), .arc(let a2)):
            return circleCircle(a1.center, a1.radius, a2.center, a2.radius)
                .map { p in p.flatMap { a1.contains(point: $0) && a2.contains(point: $0) ? $0 : nil } }
        default:
            guard a.isCurve, b.isCurve else { return [] }
            return generalIntersections(a, b)
        }
    }

    public static func lineLine(_ l1: LineGeom, _ l2: LineGeom) -> Vec2? {
        let d1 = l1.direction, d2 = l2.direction
        let den = d1.cross(d2)
        let scale = d1.length * d2.length
        guard scale > 0, abs(den) > 1e-12 * scale else { return nil }
        let w = l2.p - l1.p
        let t = w.cross(d2) / den
        let u = w.cross(d1) / den
        guard l1.contains(parameter: t), l2.contains(parameter: u) else { return nil }
        return l1.point(at: t)
    }

    public static func lineCircle(_ l: LineGeom, _ c: Vec2, _ r: Double) -> [Vec2?] {
        let d = l.direction
        let f = l.p - c
        let A = d.lengthSquared
        guard A > 0 else { return [nil, nil] }
        let B = 2 * f.dot(d)
        let C = f.lengthSquared - r * r
        var disc = B * B - 4 * A * C
        // 相切时允许微小的数值误差
        if disc < 0 && disc > -1e-9 * max(1, B * B) { disc = 0 }
        guard disc >= 0 else { return [nil, nil] }
        let s = disc.squareRoot()
        let t1 = (-B - s) / (2 * A), t2 = (-B + s) / (2 * A)
        return [t1, t2].map { l.contains(parameter: $0) ? l.point(at: $0) : nil }
    }

    public static func circleCircle(_ c1: Vec2, _ r1: Double, _ c2: Vec2, _ r2: Double) -> [Vec2?] {
        let d = c2 - c1
        let dist = d.length
        guard dist > geoEpsilon else { return [nil, nil] }
        let tol = 1e-9 * max(1, r1 + r2)
        guard dist <= r1 + r2 + tol, dist >= abs(r1 - r2) - tol else { return [nil, nil] }
        let a = (r1 * r1 - r2 * r2 + dist * dist) / (2 * dist)
        let h = max(0, r1 * r1 - a * a).squareRoot()
        let m = c1 + d * (a / dist)
        let n = d.perp / dist
        return [m + n * h, m - n * h]
    }

    /// 三点外接圆
    /// 三角形的心；三点共线时为 nil
    public static func triangleCenter(_ a: Vec2, _ b: Vec2, _ c: Vec2, _ kind: TriangleCenterKind) -> Vec2? {
        guard let (o, _) = circumcircle(a, b, c) else { return nil }
        switch kind {
        case .circumcenter: return o
        case .centroid: return (a + b + c) / 3
        case .orthocenter: return a + b + c - o * 2
        case .incenter:
            let la = b.distance(to: c), lb = c.distance(to: a), lc = a.distance(to: b)
            let p = la + lb + lc
            return (a * la + b * lb + c * lc) / p
        }
    }

    /// 空间三角形的心用三个顶点的加权平均表示（平行投影下不变）
    public static func centerWeights(_ a: Vec3, _ b: Vec3, _ c: Vec3, _ kind: TriangleCenterKind) -> (Double, Double, Double)? {
        let x = (b - c).length, y = (c - a).length, z = (a - b).length
        guard (b - a).cross(c - a).length > 1e-9 * max(x, y, z) * max(x, y, z) else { return nil }
        let x2 = x * x, y2 = y * y, z2 = z * z
        let w: (Double, Double, Double)
        switch kind {
        case .centroid: w = (1, 1, 1)
        case .incenter: w = (x, y, z)
        case .circumcenter: w = (x2 * (y2 + z2 - x2), y2 * (z2 + x2 - y2), z2 * (x2 + y2 - z2))
        case .orthocenter:
            let p = y2 + z2 - x2, q = z2 + x2 - y2, r = x2 + y2 - z2
            w = (q * r, r * p, p * q)
        }
        let s = w.0 + w.1 + w.2
        return s == 0 ? nil : (w.0 / s, w.1 / s, w.2 / s)
    }

    /// p 在直线 ab 上的垂足：a + t(b − a)
    public static func footParameter(_ p: Vec3, _ a: Vec3, _ b: Vec3) -> Double? {
        let d = b - a, l = d.dot(d)
        return l > 1e-18 ? (p - a).dot(d) / l : nil
    }

    /// 内切圆：内心与半径 r = 2S / 周长
    public static func incircle(_ a: Vec2, _ b: Vec2, _ c: Vec2) -> (Vec2, Double)? {
        guard let i = triangleCenter(a, b, c, .incenter) else { return nil }
        let area = abs((b - a).cross(c - a)) / 2
        let p = a.distance(to: b) + b.distance(to: c) + c.distance(to: a)
        return (i, 2 * area / p)
    }

    public static func circumcircle(_ a: Vec2, _ b: Vec2, _ c: Vec2) -> (Vec2, Double)? {
        let d = 2 * (a.x * (b.y - c.y) + b.x * (c.y - a.y) + c.x * (a.y - b.y))
        let scale = max(1, (b - a).lengthSquared, (c - a).lengthSquared)
        guard abs(d) > 1e-12 * scale else { return nil }
        let a2 = a.lengthSquared, b2 = b.lengthSquared, c2 = c.lengthSquared
        let ux = (a2 * (b.y - c.y) + b2 * (c.y - a.y) + c2 * (a.y - b.y)) / d
        let uy = (a2 * (c.x - b.x) + b2 * (a.x - c.x) + c2 * (b.x - a.x)) / d
        let center = Vec2(ux, uy)
        return (center, center.distance(to: a))
    }

    /// 点到圆周的距离
    public static func distanceToCircle(_ p: Vec2, _ c: Vec2, _ r: Double) -> Double {
        abs(p.distance(to: c) - r)
    }

    /// 点是否在多边形内（射线法）
    public static func polygonContains(_ pts: [Vec2], _ p: Vec2) -> Bool {
        guard pts.count >= 3 else { return false }
        var inside = false
        var j = pts.count - 1
        for i in 0..<pts.count {
            let a = pts[i], b = pts[j]
            if (a.y > p.y) != (b.y > p.y) {
                let x = (b.x - a.x) * (p.y - a.y) / (b.y - a.y) + a.x
                if p.x < x { inside.toggle() }
            }
            j = i
        }
        return inside
    }
}


// MARK: - 标注自动避让

public enum LabelPlacement {
    /// 给定从点出发的若干线的方向，返回最大空隙的角平分方向（单位向量）。
    /// 没有任何线时返回 fallback。
    public static func freeDirection(_ dirs: [Vec2], fallback: Vec2 = Vec2(1, -1).normalized) -> Vec2 {
        let angles = dirs.filter { $0.length > 1e-12 }.map { atan2($0.y, $0.x) }.sorted()
        guard !angles.isEmpty else { return fallback }
        if angles.count == 1 { return Vec2(-cos(angles[0]), -sin(angles[0])) }
        var bestGap = -1.0, bestMid = 0.0
        for i in angles.indices {
            let a = angles[i]
            let b = i + 1 < angles.count ? angles[i + 1] : angles[0] + 2 * .pi
            if b - a > bestGap + 1e-9 { bestGap = b - a; bestMid = (a + b) / 2 }
        }
        return Vec2(cos(bestMid), sin(bestMid))
    }

    /// 把尺寸为 size 的标注框放在点 p（屏幕坐标）沿 dir 方向、间隔 gap 处，返回框的左下角
    public static func boxOrigin(at p: Vec2, dir: Vec2, size: (w: Double, h: Double), gap: Double) -> Vec2 {
        let extent = abs(dir.x) * size.w / 2 + abs(dir.y) * size.h / 2
        let center = p + dir * (gap + extent)
        return center - Vec2(size.w / 2, size.h / 2)
    }
}


// MARK: - 滑块

public struct SliderGeom: Equatable, Sendable {
    /// 滑块左端在画板上的位置（世界坐标）；长度固定为屏幕上的 160 点
    public var position: Vec2
    public var value: Double
    public var min: Double
    public var max: Double
    public var step: Double

    public var fraction: Double { max > min ? (value - min) / (max - min) : 0 }
    public static let screenLength: Double = 160
}
