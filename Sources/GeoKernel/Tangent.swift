import Foundation

// MARK: - 切线
//
// 所有曲线（圆、圆弧、圆锥曲线、函数图像、参数方程）都有参数表示 C(t)。
// · 点 P 在曲线上：切线过 P，方向为 C′(t₀)。
// · 点 P 在曲线外：切点满足 (C(t) − P) × C′(t) = 0，在参数区间上找变号点再二分。

public struct TangentSolution: Equatable, Sendable {
    /// 切点
    public var point: Vec2
    /// 切线方向（单位向量）
    public var direction: Vec2
    /// 切点在曲线上的参数
    public var parameter: Double

    public var line: LineGeom { LineGeom(p: point, q: point + direction, kind: .line) }
}

extension GeoMath {
    /// 曲线在参数 t 处的导数（中心差分，端点处退化为单侧差分）
    static func derivative(_ p: Param, at t: Double) -> Vec2? {
        let h = 1e-6 * max(1, abs(t))
        if let a = p.point(t - h), let b = p.point(t + h) { return (b - a) * (1 / (2 * h)) }
        if let c = p.point(t), let b = p.point(t + h) { return (b - c) * (1 / h) }
        if let a = p.point(t - h), let c = p.point(t) { return (c - a) * (1 / h) }
        return nil
    }

    /// 点的定义直接给出了它在这条曲线上的参数（线上的点、圆上的点）
    public static func knownParameter(of pointDefinition: Definition?, on curve: UUID) -> Double? {
        switch pointDefinition {
        case .pointOnCurve(let c, let t)? where c == curve: return t
        case .pointOnCircle(let c, let a)? where c == curve: return a
        default: return nil
        }
    }

    /// 点若在曲线上，返回它的参数（数值查找）
    static func parameterOnCurve(_ p: Param, _ w: Vec2) -> Double? {
        var best: (t: Double, d: Double)?
        for dom in p.domains {
            let n = max(200, min(p.samples, 4000))
            for i in 0...n {
                let t = dom.lowerBound + (dom.upperBound - dom.lowerBound) * Double(i) / Double(n)
                if let q = p.point(t) {
                    let d = q.distance(to: w)
                    if best == nil || d < best!.d { best = (t, d) }
                }
            }
            guard var b = best else { continue }
            // 局部细化
            var span = (dom.upperBound - dom.lowerBound) / Double(n)
            for _ in 0..<40 {
                for t in [b.t - span, b.t + span] where dom.contains(t) {
                    if let q = p.point(t), q.distance(to: w) < b.d { b = (t, q.distance(to: w)) }
                }
                span /= 2
            }
            best = b
        }
        guard let b = best, b.d < 1e-7 * max(1, w.length) else { return nil }
        return b.t
    }

    /// 过点 P 的切线。P 在曲线上时只有一条（在 P 处）；在曲线外时按切点参数排序，可能有多条或没有。
    public static func tangents(of curve: Geometry, through P: Vec2, knownParameter: Double? = nil) -> [TangentSolution] {
        guard let p = param(curve) else { return [] }
        func solution(_ t: Double) -> TangentSolution? {
            guard let c = p.point(t), let d = derivative(p, at: t), d.length > 1e-12 else { return nil }
            return TangentSolution(point: c, direction: d.normalized, parameter: t)
        }
        if let t = knownParameter ?? parameterOnCurve(p, P) {
            return solution(t).map { [$0] } ?? []
        }
        // (C(t) − P) × C′(t) 的零点
        func g(_ t: Double) -> Double? {
            guard let c = p.point(t), let d = derivative(p, at: t) else { return nil }
            let v = (c - P).cross(d.normalized)
            return v.isFinite ? v : nil
        }
        var out: [TangentSolution] = []
        for dom in p.domains {
            let n = p.samples
            var prevT = dom.lowerBound
            var prevV = g(prevT)
            for i in 1...n {
                let t = dom.lowerBound + (dom.upperBound - dom.lowerBound) * Double(i) / Double(n)
                let v = g(t)
                if let a = prevV, let b = v, a * b < 0 {
                    var lo = prevT, hi = t, flo = a
                    for _ in 0..<60 {
                        let mid = (lo + hi) / 2
                        guard let fm = g(mid) else { break }
                        if (fm < 0) == (flo < 0) { lo = mid; flo = fm } else { hi = mid }
                    }
                    let tm = (lo + hi) / 2
                    // 排除跳变（例如函数的间断点）：根附近的值应该很小
                    if let fm = g(tm), abs(fm) < 1e-6 * max(1, P.length, max(abs(a), abs(b))),
                       let s = solution(tm),
                       !out.contains(where: { $0.point.distance(to: s.point) < 1e-7 }) {
                        out.append(s)
                    }
                }
                prevT = t
                prevV = v
            }
        }
        return orderedFromPoint(out, P)
    }

    /// 过曲线外一点的多条切线按“从 P 看过去”的方位排序（以切点的平均位置为正前方，从右到左）。
    /// 不按切点参数排：P 移动时切点会越过参数的起点（例如椭圆最右端），编号随之对调，切点名字就跳到另一边。
    static func orderedFromPoint(_ sols: [TangentSolution], _ P: Vec2) -> [TangentSolution] {
        guard sols.count > 1 else { return sols }
        let mean = sols.reduce(Vec2(0, 0)) { $0 + $1.point } * (1 / Double(sols.count))
        let ahead = mean - P
        guard ahead.length > 1e-12 else { return sols }
        func bearing(_ s: TangentSolution) -> Double {
            let v = s.point - P
            return atan2(ahead.cross(v), ahead.dot(v))
        }
        return sols.sorted { bearing($0) < bearing($1) }
    }
}

extension GeoMath {
    /// 曲线上横坐标（axis = 0）或纵坐标（axis = 1）等于 value 的点的参数，取离 near 最近的一个。
    /// 用于在属性栏里直接输入曲线上的点的 x 或 y。没有这样的点时返回 nil。
    public static func curveParameter(_ curve: Geometry, axis: Int, value: Double, near: Double) -> Double? {
        guard let p = param(curve) else { return nil }
        func g(_ t: Double) -> Double? {
            guard let q = p.point(t) else { return nil }
            let v = (axis == 0 ? q.x : q.y) - value
            return v.isFinite ? v : nil
        }
        var roots: [Double] = []
        for dom in p.domains {
            let n = max(400, min(p.samples, 4000))
            var prevT = dom.lowerBound, prevV = g(prevT)
            if let v = prevV, abs(v) < 1e-12 { roots.append(prevT) }
            for i in 1...n {
                let t = dom.lowerBound + (dom.upperBound - dom.lowerBound) * Double(i) / Double(n)
                let v = g(t)
                if let a = prevV, let b = v {
                    if abs(b) < 1e-12 {
                        roots.append(t)
                    } else if a * b < 0 {
                        var lo = prevT, hi = t, flo = a
                        for _ in 0..<60 {
                            let mid = (lo + hi) / 2
                            guard let fm = g(mid) else { break }
                            if (fm < 0) == (flo < 0) { lo = mid; flo = fm } else { hi = mid }
                        }
                        let tm = (lo + hi) / 2
                        // 排除跳变（函数的间断点）
                        if let fm = g(tm), abs(fm) < 1e-6 * max(1, abs(value)) { roots.append(tm) }
                    }
                }
                prevT = t; prevV = v
            }
        }
        // 闭合曲线（椭圆、圆）按周期比较距离
        let period: Double? = {
            if case .conic(let k) = curve, k.kind == .ellipse { return 2 * .pi }
            if case .circle = curve { return 2 * .pi }
            return nil
        }()
        func dist(_ t: Double) -> Double {
            guard let period else { return abs(t - near) }
            let d = (t - near).truncatingRemainder(dividingBy: period)
            return min(abs(d), period - abs(d))
        }
        return roots.min { dist($0) < dist($1) }
    }
}
