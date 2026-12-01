import Foundation

// MARK: - 函数图像的特殊点（零点、极值点）与区域

public enum FunctionPointKind: String, Codable, CaseIterable, Sendable {
    case zero, extremum

    public var title: String { self == .zero ? "零点" : "极值点" }
}

public enum FunctionFeatures {
    /// 搜索范围：定义域与 [-100, 100] 的交集
    static func range(_ f: FunctionGeom) -> ClosedRange<Double>? {
        let lo = max(f.tMin ?? -100, -100), hi = min(f.tMax ?? 100, 100)
        return hi > lo ? lo...hi : nil
    }

    /// 极值点（按 x 排序）：采样值的升降转折处，用黄金分割细化；能找到 |x| 这类尖点
    public static func extrema(_ f: FunctionGeom) -> [Vec2] {
        guard f.isGraph, let r = range(f) else { return [] }
        let n = 8000
        let xs = (0...n).map { r.lowerBound + (r.upperBound - r.lowerBound) * Double($0) / Double(n) }
        let ys = xs.map { f.point(at: $0)?.y }
        var out: [Vec2] = []
        var lastSign = 0
        for i in 1..<n {
            guard let y0 = ys[i - 1], let y1 = ys[i], let y2 = ys[i + 1] else { lastSign = 0; continue }
            let d1 = y1 - y0, d2 = y2 - y1
            let s1 = d1 > 0 ? 1 : (d1 < 0 ? -1 : lastSign)
            let s2 = d2 > 0 ? 1 : (d2 < 0 ? -1 : s1)
            lastSign = s2
            guard s1 != 0, s2 != 0, s1 != s2 else { continue }
            // 跳变（例如 tan 的渐近线附近）不算
            let span = max(abs(d1), abs(d2))
            if span > 10 * (r.upperBound - r.lowerBound) / Double(n) * max(1, abs(y1)) * 50 { continue }
            let isMax = s1 > 0
            // 黄金分割细化
            var a = xs[i - 1], b = xs[i + 1]
            let g = (5.0.squareRoot() - 1) / 2
            func val(_ x: Double) -> Double { (f.point(at: x)?.y ?? .nan) * (isMax ? -1 : 1) }
            var c = b - g * (b - a), d = a + g * (b - a)
            for _ in 0..<80 {
                if val(c) < val(d) { b = d } else { a = c }
                c = b - g * (b - a); d = a + g * (b - a)
            }
            let x = (a + b) / 2
            if let p = f.point(at: x), !out.contains(where: { abs($0.x - x) < 1e-7 }) { out.append(p) }
        }
        return out
    }

    /// 零点（按 x 排序）：变号处二分；不变号的（例如 x² 在 0 处）从极值点里找 |y| 很小的
    public static func zeros(_ f: FunctionGeom) -> [Vec2] {
        guard f.isGraph, let r = range(f) else { return [] }
        let n = 8000
        var out: [Double] = []
        var px = r.lowerBound
        var py = f.point(at: px)?.y
        if py == 0 { out.append(px) }
        for i in 1...n {
            let x = r.lowerBound + (r.upperBound - r.lowerBound) * Double(i) / Double(n)
            let y = f.point(at: x)?.y
            if let y, y == 0 { out.append(x) }
            if let a = py, let b = y, a * b < 0 {
                var lo = px, hi = x, flo = a
                for _ in 0..<80 {
                    let mid = (lo + hi) / 2
                    guard let fm = f.point(at: mid)?.y else { break }
                    if (fm < 0) == (flo < 0) { lo = mid; flo = fm } else { hi = mid }
                }
                let z = (lo + hi) / 2
                // 渐近线处的变号不算零点
                if let fz = f.point(at: z)?.y, abs(fz) < 1e-6 * max(1, abs(a), abs(b)) { out.append(z) }
            }
            px = x; py = y
        }
        for e in extrema(f) where abs(e.y) < 1e-9 { out.append(e.x) }
        out.sort()
        var uniq: [Double] = []
        for x in out where !uniq.contains(where: { abs($0 - x) < 1e-7 }) { uniq.append(x) }
        return uniq.map { Vec2($0, 0) }
    }

    public static func points(_ f: FunctionGeom, _ kind: FunctionPointKind) -> [Vec2] {
        kind == .zero ? zeros(f) : extrema(f)
    }

    /// 区域的上下边界：函数图像，或不竖直的直线
    public static func evaluator(_ g: Geometry) -> ((Double) -> Double?)? {
        switch g {
        case .function(let f) where f.isGraph:
            return { x in
                if let a = f.tMin, x < a - 1e-12 { return nil }
                if let b = f.tMax, x > b + 1e-12 { return nil }
                return f.point(at: x)?.y
            }
        case .line(let l) where abs(l.direction.x) > 1e-12:
            let k = l.direction.y / l.direction.x
            return { x in l.p.y + k * (x - l.p.x) }
        default:
            return nil
        }
    }

    /// 区域多边形：上边界从左到右，下边界从右到左
    public static func regionPolygon(upper: (Double) -> Double?, lower: ((Double) -> Double?)?, a: Double, b: Double) -> [Vec2] {
        let (lo, hi) = a < b ? (a, b) : (b, a)
        guard hi - lo > 1e-12 else { return [] }
        let n = 300
        var top: [Vec2] = [], bottom: [Vec2] = []
        for i in 0...n {
            let x = lo + (hi - lo) * Double(i) / Double(n)
            guard let y1 = upper(x), y1.isFinite else { continue }
            let y2 = lower.map { $0(x) } ?? 0
            guard let y2, y2.isFinite else { continue }
            top.append(Vec2(x, y1))
            bottom.append(Vec2(x, y2))
        }
        guard top.count >= 2 else { return [] }
        return top + bottom.reversed()
    }

    /// ∫ₐᵇ (upper − lower) dx 与 ∫ₐᵇ |upper − lower| dx。
    /// 先用自适应辛普森法算到约 1e-13 的精度（精确值识别要用），算不动时退回固定 2000 段的辛普森法。
    public static func integrals(upper: (Double) -> Double?, lower: ((Double) -> Double?)?, a: Double, b: Double) -> (signed: Double, area: Double)? {
        func g(_ x: Double) -> Double? {
            guard let u = upper(x), let l = lower.map({ $0(x) }) ?? 0, u.isFinite, l.isFinite else { return nil }
            return u - l
        }
        if let s = adaptive(g, a, b), let area = adaptive({ g($0).map(abs) }, a, b) {
            return (s, area)
        }
        return simpson(upper: upper, lower: lower, a: a, b: b)
    }

    /// 自适应辛普森积分：把区间分成 16 段，每段误差估计超出就继续细分（最多 50 层、40 万次求值）
    public static func adaptive(_ f: (Double) -> Double?, _ a: Double, _ b: Double, tol: Double = 1e-13) -> Double? {
        guard a.isFinite, b.isFinite else { return nil }
        if a == b { return 0 }
        var evals = 0
        func rec(_ a: Double, _ b: Double, _ fa: Double, _ fm: Double, _ fb: Double, _ whole: Double,
                 _ tol: Double, _ depth: Int) -> Double? {
            let m = (a + b) / 2, lm = (a + m) / 2, rm = (m + b) / 2
            guard let flm = f(lm), let frm = f(rm) else { return nil }
            evals += 2
            if evals > 400_000 { return nil }
            let left = (m - a) / 6 * (fa + 4 * flm + fm)
            let right = (b - m) / 6 * (fm + 4 * frm + fb)
            let delta = left + right - whole
            if depth <= 0 || abs(delta) <= 15 * tol { return left + right + delta / 15 }
            guard let l = rec(a, m, fa, flm, fm, left, tol / 2, depth - 1),
                  let r = rec(m, b, fm, frm, fb, right, tol / 2, depth - 1) else { return nil }
            return l + r
        }
        let panels = 16
        var total = 0.0
        let scale = max(1, abs(b - a))
        for i in 0..<panels {
            let x0 = a + (b - a) * Double(i) / Double(panels)
            let x1 = a + (b - a) * Double(i + 1) / Double(panels)
            let xm = (x0 + x1) / 2
            guard let f0 = f(x0), let fm = f(xm), let f1 = f(x1) else { return nil }
            let whole = (x1 - x0) / 6 * (f0 + 4 * fm + f1)
            guard let v = rec(x0, x1, f0, fm, f1, whole, tol * scale / Double(panels), 50) else { return nil }
            total += v
        }
        return total.isFinite ? total : nil
    }

    /// 固定 2000 段的辛普森法（自适应算不动时的后备）
    static func simpson(upper: (Double) -> Double?, lower: ((Double) -> Double?)?, a: Double, b: Double) -> (signed: Double, area: Double)? {
        let n = 2000
        let h = (b - a) / Double(n)
        var s = 0.0, area = 0.0
        for i in 0...n {
            let x = a + h * Double(i)
            guard let u = upper(x), let l = lower.map({ $0(x) }) ?? 0, u.isFinite, l.isFinite else { return nil }
            let w = (i == 0 || i == n) ? 1.0 : (i % 2 == 1 ? 4.0 : 2.0)
            s += w * (u - l)
            area += w * abs(u - l)
        }
        return (s * h / 3, area * abs(h) / 3)
    }
}
