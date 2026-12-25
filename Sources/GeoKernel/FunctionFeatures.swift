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
        return hi > lo || (f.isPiecewise && hi == lo) ? lo...hi : nil
    }

    /// 极值点（按 x 排序）：采样值的升降转折处，用 Brent 法细化；能找到 |x| 这类尖点
    public static func extrema(_ f: FunctionGeom) -> [Vec2] {
        guard f.isGraph, let r = range(f) else { return [] }
        if case .piecewise(let pw) = f.form {
            return piecewiseExtrema(f, pw, in: r)
        }
        return graphExtrema(f, in: r, samples: 8000)
    }

    private static func graphExtrema(_ f: FunctionGeom, in r: ClosedRange<Double>, samples n: Int) -> [Vec2] {
        // 导函数（符号求导）：极值点在导数的零点上，求零点能准到 1e-15；直接找最小值只能准到 1e-8 左右
        // （函数在极值附近很平），那样 √3/3 这类精确值就认不出来
        var deriv: FunctionGeom?
        if case .graph(let e) = f.form, let d = try? Symbolic.derivative(e, known: Set(f.variables.keys)) {
            deriv = FunctionGeom(form: .graph(d), tMin: f.tMin, tMax: f.tMax, variables: f.variables)
        }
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
            func val(_ x: Double) -> Double { (f.point(at: x)?.y).map { isMax ? -$0 : $0 } ?? .infinity }
            var x = brentMinimum(val, xs[i - 1], xs[i + 1])
            if let dg = deriv, let da = dg.point(at: xs[i - 1])?.y, let db = dg.point(at: xs[i + 1])?.y, da * db < 0,
               let z = brentRoot({ dg.point(at: $0)?.y }, xs[i - 1], xs[i + 1], da, db) {
                x = z   // 尖点（|x| 这类，导数不连续）找不到导数的零点，仍用 Brent 求最小值的结果
            }
            // 取整校正：0.4999999 → 0.5。有导函数时要求导数不变大（函数在极值附近太平，看函数值会误改）
            if let dg = deriv, let d0 = dg.point(at: x)?.y {
                x = snap(x) { r in (dg.point(at: r)?.y).map { abs($0) <= abs(d0) } ?? false }
            } else {
                x = snap(x) { val($0) <= val(x) + 1e-14 * max(1, abs(val(x))) }
            }
            if let p = f.point(at: x), !out.contains(where: { abs($0.x - x) < 1e-7 }) { out.append(p) }
        }
        return out
    }

    /// 搜索 200 个周期，另留两份检查搜索区间两端的分界点。
    private static let periodBudget = 200 + 2

    /// 分段函数（含周期延拓）的极值点：逐段在各自区间内找极值，再检查连续衔接点是否构成尖点极值
    private static func piecewiseExtrema(_ f: FunctionGeom, _ pw: PiecewiseGeom, in r: ClosedRange<Double>) -> [Vec2] {
        let segs = pw.visibleSegments(in: r, maxPeriods: periodBudget)
        var out: [Vec2] = []
        var joints: [Double] = []
        let perSegBudget = max(60, min(2000, 8000 / max(1, segs.count)))
        for seg in segs {
            if let l = seg.lo, l > r.lowerBound + 1e-9, l < r.upperBound - 1e-9 { joints.append(l) }
            if let h = seg.hi, h > r.lowerBound + 1e-9, h < r.upperBound - 1e-9 { joints.append(h) }
            let lo = max(seg.lo ?? r.lowerBound, r.lowerBound)
            let hi = min(seg.hi ?? r.upperBound, r.upperBound)
            guard hi - lo > 1e-12 else { continue }
            let uLo = lo - seg.shift, uHi = hi - seg.shift
            let sub = FunctionGeom(form: .graph(seg.expr), tMin: uLo, tMax: uHi, variables: f.variables)
            let n = max(40, min(perSegBudget, Int(((hi - lo) / max(1e-6, r.upperBound - r.lowerBound)) * 8000) + 40))
            for p in graphExtrema(sub, in: uLo...uHi, samples: n) {
                let x = p.x + seg.shift
                if let q = f.point(at: x), abs(q.y - p.y) < 1e-6 * max(1, abs(p.y)),
                   !out.contains(where: { abs($0.x - x) < 1e-7 }) {
                    out.append(q)
                }
            }
        }
        // 检查连续衔接点处的尖点极值（如 f(x) = -x (x < 0), x (x >= 0) 在 x = 0 处）
        joints.sort()
        var uniqJoints: [Double] = []
        for x in joints where !uniqJoints.contains(where: { abs($0 - x) < 1e-9 }) { uniqJoints.append(x) }
        for x0 in uniqJoints {
            guard let p0 = f.point(at: x0) else { continue }
            let h = 1e-5 * max(1, abs(x0))
            let hNear = 1e-8 * max(1, abs(x0))
            guard let ylNear = f.point(at: x0 - hNear)?.y, let yrNear = f.point(at: x0 + hNear)?.y,
                  abs(ylNear - p0.y) < 1e-3 * max(1, abs(p0.y)),
                  abs(yrNear - p0.y) < 1e-3 * max(1, abs(p0.y)),
                  let yl = f.point(at: x0 - h)?.y, let yr = f.point(at: x0 + h)?.y else { continue }
            let tol = 1e-12 * max(1, abs(p0.y))
            if (yl < p0.y - tol && yr < p0.y - tol) || (yl > p0.y + tol && yr > p0.y + tol) {
                if !out.contains(where: { abs($0.x - x0) < 1e-7 }) { out.append(p0) }
            }
        }
        out.sort { $0.x < $1.x }
        return out
    }

    /// 零点（按 x 排序）：变号处二分；不变号的（例如 x² 在 0 处）从极值点里找 |y| 很小的
    public static func zeros(_ f: FunctionGeom) -> [Vec2] {
        guard f.isGraph, let r = range(f) else { return [] }
        if case .piecewise(let pw) = f.form {
            return piecewiseZeros(f, pw, in: r)
        }
        return graphZeros(f, in: r, samples: 8000, includeExtrema: true)
    }

    private static func graphZeros(_ f: FunctionGeom, in r: ClosedRange<Double>, samples n: Int, includeExtrema: Bool) -> [Vec2] {
        var out: [Double] = []
        var px = r.lowerBound
        var py = f.point(at: px)?.y
        if py == 0 { out.append(px) }
        for i in 1...n {
            let x = r.lowerBound + (r.upperBound - r.lowerBound) * Double(i) / Double(n)
            let y = f.point(at: x)?.y
            if let y, y == 0 { out.append(x) }
            if let a = py, let b = y, a * b < 0, var z = brentRoot({ f.point(at: $0)?.y }, px, x, a, b) {
                // 取整校正：0.29999999 → 0.3、0.333… → 1/3、3.14159… → π，函数值不变差才用
                let fz0 = abs(f.point(at: z)?.y ?? .infinity)
                z = snap(z) { abs(f.point(at: $0)?.y ?? .infinity) <= fz0 }
                // 渐近线处的变号不算零点
                if let fz = f.point(at: z)?.y, abs(fz) < 1e-6 * max(1, abs(a), abs(b)) { out.append(z) }
            }
            px = x; py = y
        }
        if includeExtrema {
            for e in graphExtrema(f, in: r, samples: n) where abs(e.y) < 1e-9 { out.append(e.x) }
        }
        out.sort()
        var uniq: [Double] = []
        for x in out where !uniq.contains(where: { abs($0 - x) < 1e-7 }) { uniq.append(x) }
        return uniq.map { Vec2($0, 0) }
    }

    /// 分段函数（含周期延拓）的零点：逐段在各自区间内搜索，并用原函数校验开闭端点定义
    private static func piecewiseZeros(_ f: FunctionGeom, _ pw: PiecewiseGeom, in r: ClosedRange<Double>) -> [Vec2] {
        let segs = pw.visibleSegments(in: r, maxPeriods: periodBudget)
        var out: [Double] = []
        let perSegBudget = max(60, min(2000, 8000 / max(1, segs.count)))
        func accept(_ x: Double) {
            guard x >= r.lowerBound - 1e-9 && x <= r.upperBound + 1e-9 else { return }
            if let p = f.point(at: x), abs(p.y) < 1e-7 { out.append(x) }
        }
        for seg in segs {
            // 双闭分界点可能有两个值，逐个检查实心端点，避免单值查询漏掉右端零点。
            for x in [seg.loClosed ? seg.lo : nil, seg.hiClosed ? seg.hi : nil].compactMap({ $0 }) where r.contains(x) {
                if pw.period != nil && pw.periodLoClosed && pw.periodHiClosed,
                   let y = seg.evalRaw(x, variables: f.variables), abs(y) < 1e-7 {
                    out.append(x)
                } else {
                    accept(x)
                }
            }
            let lo = max(seg.lo ?? r.lowerBound, r.lowerBound)
            let hi = min(seg.hi ?? r.upperBound, r.upperBound)
            guard hi - lo > 1e-12 else { continue }
            let uLo = lo - seg.shift, uHi = hi - seg.shift
            let sub = FunctionGeom(form: .graph(seg.expr), tMin: uLo, tMax: uHi, variables: f.variables)
            let n = max(40, min(perSegBudget, Int(((hi - lo) / max(1e-6, r.upperBound - r.lowerBound)) * 8000) + 40))
            for z in graphZeros(sub, in: uLo...uHi, samples: n, includeExtrema: true) {
                accept(z.x + seg.shift)
            }
        }
        for e in piecewiseExtrema(f, pw, in: r) where abs(e.y) < 1e-9 { out.append(e.x) }
        out.sort()
        var uniq: [Double] = []
        for x in out where !uniq.contains(where: { abs($0 - x) < 1e-7 }) { uniq.append(x) }
        return uniq.map { Vec2($0, 0) }
    }

    // MARK: 数值方法（Brent 法；思路参考 GeoGebra 用的 Apache Commons Math 和它的 DoubleUtil.checkRoot）

    /// 求根：f(a)、f(b) 异号，反二次插值 + 割线 + 二分，比单纯二分快得多
    static func brentRoot(_ f: (Double) -> Double?, _ a0: Double, _ b0: Double, _ fa0: Double, _ fb0: Double) -> Double? {
        var a = a0, b = b0, fa = fa0, fb = fb0
        guard fa * fb <= 0 else { return nil }
        if fa == 0 { return a }
        if fb == 0 { return b }
        var c = a, fc = fa, d = b - a, e = d
        for _ in 0..<200 {
            if (fb > 0) == (fc > 0) { c = a; fc = fa; d = b - a; e = d }
            if abs(fc) < abs(fb) { a = b; b = c; c = a; fa = fb; fb = fc; fc = fa }
            let tol = 2 * Double.ulpOfOne * abs(b) + 1e-300
            let m = (c - b) / 2
            if abs(m) <= tol || fb == 0 { return b }
            if abs(e) >= tol, abs(fa) > abs(fb) {
                var p: Double, q: Double
                let s = fb / fa
                if a == c {
                    p = 2 * m * s; q = 1 - s
                } else {
                    let qa = fa / fc, r = fb / fc
                    p = s * (2 * m * qa * (qa - r) - (b - a) * (r - 1))
                    q = (qa - 1) * (r - 1) * (s - 1)
                }
                if p > 0 { q = -q } else { p = -p }
                if 2 * p < min(3 * m * q - abs(tol * q), abs(e * q)) { e = d; d = p / q } else { d = m; e = m }
            } else {
                d = m; e = m
            }
            a = b; fa = fb
            b += abs(d) > tol ? d : (m > 0 ? tol : -tol)
            guard let v = f(b), v.isFinite else { return nil }
            fb = v
        }
        return b
    }

    /// 求 [a, b] 里的极小值点：抛物线插值 + 黄金分割
    static func brentMinimum(_ f: (Double) -> Double, _ a0: Double, _ b0: Double) -> Double {
        let cg = 0.3819660112501051
        var a = min(a0, b0), b = max(a0, b0)
        var x = a + cg * (b - a), w = x, v = x
        var fx = f(x), fw = fx, fv = fx
        var d = 0.0, e = 0.0
        for _ in 0..<200 {
            let xm = (a + b) / 2
            let tol1 = 3e-9 * abs(x) + 1e-15, tol2 = 2 * tol1
            if abs(x - xm) <= tol2 - (b - a) / 2 { break }
            var golden = true
            if abs(e) > tol1 {
                let r = (x - w) * (fx - fv)
                var q = (x - v) * (fx - fw)
                var p = (x - v) * q - (x - w) * r
                q = 2 * (q - r)
                if q > 0 { p = -p } else { q = -q }
                let old = e
                e = d
                if abs(p) < abs(q * old / 2), p > q * (a - x), p < q * (b - x) {
                    d = p / q
                    let u = x + d
                    if u - a < tol2 || b - u < tol2 { d = xm >= x ? tol1 : -tol1 }
                    golden = false
                }
            }
            if golden { e = (x >= xm ? a : b) - x; d = cg * e }
            let u = abs(d) >= tol1 ? x + d : x + (d >= 0 ? tol1 : -tol1)
            let fu = f(u)
            if fu <= fx {
                if u >= x { a = x } else { b = x }
                v = w; fv = fw; w = x; fw = fx; x = u; fx = fu
            } else {
                if u < x { a = u } else { b = u }
                if fu <= fw || w == x { v = w; fv = fw; w = u; fw = fu } else if fu <= fv || v == x || v == w { v = u; fv = fu }
            }
        }
        return x
    }

    /// 取整校正：x 附近有“整齐”的数（小数位少的、分母不大的分数、π 的简单倍数），并且 ok 认为不比 x 差，就换成它
    static func snap(_ x: Double, _ ok: (Double) -> Bool) -> Double {
        guard x.isFinite else { return x }
        let near = 1e-7 * max(1, abs(x))
        var cands: [Double] = []
        var p10 = 1.0
        for _ in 0...8 {
            let r = (x * p10).rounded() / p10
            if abs(r - x) <= near { cands.append(r); break }
            p10 *= 10
        }
        for q in 2...24 {
            let r = (x * Double(q)).rounded() / Double(q)
            if abs(r - x) <= 1e-9 * max(1, abs(x)) { cands.append(r) }
        }
        for q in 1...12 {
            let k = (x / .pi * Double(q)).rounded()
            let r = k * .pi / Double(q)
            if k != 0, abs(r - x) <= 1e-9 * max(1, abs(x)) { cands.append(r) }
        }
        return cands.first { $0 != x && ok($0) } ?? x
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
        func raw(_ x: Double) -> Double? {
            guard let u = upper(x), let l = lower.map({ $0(x) }) ?? 0, u.isFinite, l.isFinite else { return nil }
            return u - l
        }
        // 可去间断点（例如 sin(x)/x 在 0 处）：这一点没有定义、两边却接得上，就用两边的平均
        func g(_ x: Double) -> Double? {
            if let v = raw(x) { return v }
            let h = 1e-7 * max(1, abs(x))
            guard let l = raw(x - h), let r = raw(x + h), abs(l - r) <= 1e-5 * max(1, abs(l), abs(r)) else { return nil }
            return (l + r) / 2
        }
        if let s = adaptive(g, a, b), let area = adaptive({ g($0).map(abs) }, a, b) {
            return (s, area)
        }
        return simpson(upper: upper, lower: lower, a: a, b: b)
    }

    /// 自适应辛普森积分：把区间分成 16 段，每段误差估计超出就继续细分（最多 50 层、40 万次求值）
    public static func adaptive(_ f: (Double) -> Double?, _ a: Double, _ b: Double, tol: Double = 1e-13, maxEvaluations: Int = 400_000) -> Double? {
        guard a.isFinite, b.isFinite else { return nil }
        if a == b { return 0 }
        var evals = 0
        func rec(_ a: Double, _ b: Double, _ fa: Double, _ fm: Double, _ fb: Double, _ whole: Double,
                 _ tol: Double, _ depth: Int) -> Double? {
            let m = (a + b) / 2, lm = (a + m) / 2, rm = (m + b) / 2
            guard evals + 2 <= maxEvaluations, let flm = f(lm), let frm = f(rm) else { return nil }
            evals += 2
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
            guard evals + 3 <= maxEvaluations, let f0 = f(x0), let fm = f(xm), let f1 = f(x1) else { return nil }
            evals += 3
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
