import Foundation

// 反演和任意二阶矩阵的变换：不是相似变换，圆不一定还是圆，所以和 Transform.swift 里的相似变换分开算

/// 关于圆的反演：OP·OP′ = power（半径的平方）
public struct Inversion: Equatable, Sendable {
    public var center: Vec2, power: Double
    public init(center: Vec2, power: Double) { self.center = center; self.power = power }

    public func apply(_ p: Vec2) -> Vec2? {
        let d = p - center, l = d.lengthSquared
        guard l > power * 1e-18, l.isFinite else { return nil }
        let q = center + d * (power / l)
        return q.x.isFinite && q.y.isFinite ? q : nil
    }

    var radius: Double { power.squareRoot() }

    /// 过三点、从 a 经 m 到 b 的圆弧；三点共线时为线段（m 不在 a、b 之间说明绕过了无穷远，画不出来）
    private func through(_ a: Vec2, _ m: Vec2, _ b: Vec2, sector: Bool = false) -> Geometry {
        let u = m - a, v = b - a, den = 2 * u.cross(v)
        let size = max(u.length, v.length)
        guard size > 0 else { return .undefined }
        if abs(den) < 1e-10 * size * size {
            let t = v.lengthSquared > 0 ? u.dot(v) / v.lengthSquared : -1
            return t > 0 && t < 1 ? .line(LineGeom(p: a, q: b, kind: .segment)) : .undefined
        }
        let c = a + Vec2(v.y * u.lengthSquared - u.y * v.lengthSquared, u.x * v.lengthSquared - v.x * u.lengthSquared) * (1 / den)
        func turn(_ from: Vec2, _ to: Vec2) -> Double {
            let t = (atan2(to.y - c.y, to.x - c.x) - atan2(from.y - c.y, from.x - c.x)).truncatingRemainder(dividingBy: 2 * .pi)
            return t < 0 ? t + 2 * .pi : t
        }
        // 圆弧总是逆时针：m 不在 a → b 这一段上就反过来
        let (s, e) = turn(a, m) <= turn(a, b) ? (a, b) : (b, a)
        return .arc(ArcGeom(center: c, radius: c.distance(to: a), start: atan2(s.y - c.y, s.x - c.x), sweep: turn(s, e), sector: sector))
    }

    func image(of l: LineGeom) -> Geometry {
        guard l.direction.length > geoEpsilon else { return .undefined }
        let u = l.direction.normalized, h = l.p + u * (center - l.p).dot(u), d = h.distance(to: center)
        if d <= radius * 1e-9 {
            // 过反演中心的直线变成自己
            switch l.kind {
            case .line: return .line(l)
            case .segment, .vector:
                guard let a = apply(l.p), let b = apply(l.q), (l.p - center).dot(l.q - center) > 0 else { return .undefined }
                return .line(LineGeom(p: a, q: b, kind: .segment))
            case .ray:
                guard let a = apply(l.p), (l.p - center).dot(u) > 0 else { return .undefined }
                return .line(LineGeom(p: a, q: center, kind: .segment))
            }
        }
        if l.kind == .line {
            let far = (h - center) * (power / (d * d))
            return .circle(center: center + far * 0.5, radius: far.length / 2)
        }
        guard let a = apply(l.p) else { return .undefined }
        if l.kind == .ray { return apply(l.p + u * max(d, radius)).map { through(a, $0, center) } ?? .undefined }
        guard let m = apply((l.p + l.q) * 0.5), let b = apply(l.q) else { return .undefined }
        return through(a, m, b)
    }

    func image(center c: Vec2, radius r: Double) -> Geometry {
        let v = c - center, s = v.lengthSquared - r * r
        // 过反演中心的圆变成直线
        if abs(s) <= 1e-9 * max(r * r, v.lengthSquared) {
            guard v.length > geoEpsilon else { return .undefined }
            let p = center + v.normalized * (power / (2 * r))
            return .line(LineGeom(p: p, q: p + v.normalized.perp * max(r, radius), kind: .line))
        }
        return .circle(center: center + v * (power / s), radius: r * power / abs(s))
    }

    /// 一条参数曲线的像：先均匀取点，弯得厉害的地方加密，跑到无穷远（原曲线经过反演中心）时断开
    func image(_ f: (Double) -> Vec2?, from t0: Double, to t1: Double, pieces: Int = 160) -> [[Vec2]] {
        var runs: [[Vec2]] = [], run: [Vec2] = []
        let far = 1e4 * radius
        func at(_ t: Double) -> Vec2? { f(t).flatMap(apply).flatMap { $0.distance(to: center) < far ? $0 : nil } }
        func end() { if run.count > 1 { runs.append(run) }; run = [] }
        func fill(_ a: Double, _ pa: Vec2?, _ b: Double, _ pb: Vec2?, _ depth: Int) {
            let m = (a + b) / 2, pm = at(m)
            if depth > 0 {
                let split: Bool
                if let pa, let pb, let pm {
                    let u = pm - pa, v = pb - pm, gap = pa.distance(to: pb), away = max(radius, min(pa.distance(to: center), pb.distance(to: center)))
                    split = gap > away / 12 || abs(u.cross(v)) > 0.03 * u.length * v.length && gap > away * 1e-4 || u.dot(v) < 0 && gap > away * 1e-6
                } else { split = (pa == nil) != (pb == nil) || pm != nil }
                if split { fill(a, pa, m, pm, depth - 1); fill(m, pm, b, pb, depth - 1); return }
            }
            guard let pa, let pb, pa.distance(to: pb) < max(radius, pa.distance(to: center)) else { end(); return }
            if run.isEmpty { run = [pa] }
            run.append(pb)
        }
        var a = t0, pa = at(t0)
        for i in 1...pieces {
            let b = t0 + (t1 - t0) * Double(i) / Double(pieces), pb = at(b)
            fill(a, pa, b, pb, 12)
            a = b; pa = pb
        }
        end()
        return runs
    }

    func image(edges pts: [Vec2]) -> [Vec2] {
        guard pts.count > 1 else { return [] }
        return pts.indices.flatMap { i -> [Vec2] in
            let a = pts[i], b = pts[(i + 1) % pts.count]
            let run = image({ a + (b - a) * $0 }, from: 0, to: 1, pieces: 8).flatMap { $0 }
            return Array(run.dropLast())
        }
    }
}

private func unit(_ angle: Double) -> Vec2 { Vec2(cos(angle), sin(angle)) }

extension Similarity {
    /// 是不是真的相似变换（圆还是圆）。矩阵给出的变换不一定是
    public var keepsCircles: Bool {
        let a = m00 * m00 + m10 * m10, b = m01 * m01 + m11 * m11, c = m00 * m01 + m10 * m11
        return abs(a - b) <= 1e-9 * max(a, b) && abs(c) <= 1e-9 * max(a, b)
    }

    /// 椭圆的一对共轭半径 → 长短轴
    static func ellipse(center: Vec2, _ p: Vec2, _ q: Vec2) -> ConicGeom? {
        let t = atan2(2 * p.dot(q), p.lengthSquared - q.lengthSquared) / 2
        let u = p * cos(t) + q * sin(t), v = q * cos(t) - p * sin(t)
        let (long, short) = u.length >= v.length ? (u, v) : (v, u)
        guard short.length > 1e-12 * long.length, long.length > 0 else { return nil }
        return ConicGeom(kind: .ellipse, center: center, axis: long, a: long.length, b: short.length)
    }

    func image(of k: ConicGeom) -> ConicGeom? {
        let c = apply(k.center), u = linear(k.axis), v = linear(k.normal)
        switch k.kind {
        case .ellipse: return Self.ellipse(center: c, u * k.a, v * k.b)
        case .hyperbola:
            // 共轭半径 p、q 上的双曲线 p·ch t + q·sh t，顶点在离中心最近处
            let p = u * k.a, q = v * k.b
            let r = -2 * p.dot(q) / (p.lengthSquared + q.lengthSquared)
            guard abs(r) < 1 else { return nil }
            let t = atanh(r) / 2, x = p * cosh(t) + q * sinh(t), y = p * sinh(t) + q * cosh(t)
            guard x.length > 0, y.length > 0 else { return nil }
            return ConicGeom(kind: .hyperbola, center: c, axis: x, a: x.length, b: y.length)
        case .parabola:
            // 顶点 + U s² + V s，顶点处切线和轴垂直
            let U = u * (1 / (4 * k.a)), V = v
            guard U.lengthSquared > 0 else { return nil }
            let s = -U.dot(V) / (2 * U.lengthSquared), w = V + U * (2 * s)
            guard w.length > 0 else { return nil }
            var n = k
            n.center = c + U * (s * s) + V * s
            n.axis = U.normalized
            n.a = w.lengthSquared / (4 * U.length)
            return n
        }
    }
}

extension Geometry {
    /// 任意二阶矩阵（加平移）的像
    func affineImage(by s: Similarity) -> Geometry {
        guard abs(s.det) > 1e-14 else { return .undefined }
        if s.keepsCircles { return transformed(by: s) }
        switch self {
        case .circle(let c, let r):
            return Similarity.ellipse(center: s.apply(c), s.linear(Vec2(r, 0)), s.linear(Vec2(0, r))).map { .conic($0) } ?? .undefined
        case .conic(let k): return s.image(of: k).map { .conic($0) } ?? .undefined
        case .arc(let a):
            if a.sector {
                let n = max(12, Int(abs(a.sweep) / 0.05))
                var pts = [s.apply(a.center)]
                for i in 0...n { pts.append(s.apply(a.center + unit(a.start + a.sweep * Double(i) / Double(n)) * a.radius)) }
                return .polygon(pts)
            }
            var f = FunctionGeom(form: .parametric(.call("cos", [.variable("t")]), .call("sin", [.variable("t")])), tMin: a.start, tMax: a.start + a.sweep)
            f.map = Similarity(m00: a.radius, m01: 0, m10: 0, m11: a.radius, t: a.center).then(s)
            return .function(f)
        case .angle(let a):
            // 斜着拉伸以后角度会变：按两条边的像重新量
            let u = s.linear(unit(a.start)), v = s.linear(unit(a.start + a.sweep))
            var sweep = atan2(u.cross(v), u.dot(v))
            let turn = a.sweep * (s.det > 0 ? 1 : -1)
            if abs(a.sweep) > .pi { sweep -= (sweep > 0 ? 2 : -2) * .pi }
            if sweep * turn < 0 { sweep = -sweep }
            return .angle(AngleGeom(vertex: s.apply(a.vertex), start: atan2(u.y, u.x), sweep: sweep, radius: a.radius,
                                    isRight: abs(abs(sweep) - .pi / 2) < 1e-9))
        case .implicit(let f) where f.inversion != nil: return .undefined
        default: return transformed(by: s)
        }
    }

    /// 反演的像
    func inverted(by i: Inversion) -> Geometry {
        guard i.power > 0 else { return .undefined }
        func lines(_ r: [[Vec2]]) -> Geometry { r.isEmpty ? .undefined : .polyline(r) }
        switch self {
        case .point(let p): return i.apply(p).map { .point($0) } ?? .undefined
        case .line(let l): return i.image(of: l)
        case .circle(let c, let r): return i.image(center: c, radius: r)
        case .arc(let a):
            guard let s = i.apply(a.startPoint), let e = i.apply(a.endPoint) else { return .undefined }
            // 中点恰好是反演中心时换一点
            for k in [0.5, 0.4] {
                if let m = i.apply(a.center + unit(a.start + a.sweep * k) * a.radius) {
                    guard case .arc(let b) = Inversion.arc(i, s, m, e) else { return Inversion.arc(i, s, m, e) }
                    return .arc(b)
                }
            }
            return .undefined
        case .polygon(let pts):
            let out = i.image(edges: pts)
            return out.count > 2 ? .polygon(out) : .undefined
        case .fill(let f):
            return .fill(FillGeom(op: f.op, loops: f.loops.map { i.image(edges: $0) }))
        case .polyline(let runs):
            return lines(runs.flatMap { run in
                run.count < 2 ? [] : i.image({ t in
                    let k = min(run.count - 2, max(0, Int(t))), u = t - Double(k)
                    return run[k] + (run[k + 1] - run[k]) * u
                }, from: 0, to: Double(run.count - 1), pieces: run.count - 1)
            })
        case .conic(let k):
            switch k.kind {
            case .ellipse: return lines(i.image(k.point, from: 0, to: 2 * .pi))
            case .hyperbola:
                let e = 1e-7
                return lines(i.image(k.point, from: -.pi / 2 + e, to: .pi / 2 - e) + i.image(k.point, from: .pi / 2 + e, to: 1.5 * .pi - e))
            case .parabola:
                let w = 4 * k.a + i.radius
                return lines(i.image({ k.point(at: w * $0 / (1 - $0 * $0)) }, from: -0.99999, to: 0.99999))
            }
        case .function(let f):
            // 定义域无限时换元，把无穷远收进有限的一段
            let near = (f.map?.inverse ?? .identity).apply(i.center).x, w = i.radius / max(f.map?.scale ?? 1, 1e-12)
            switch (f.tMin, f.tMax) {
            case (let a?, let b?): return lines(i.image(f.point, from: a, to: b, pieces: 400))
            case (let a?, nil): return lines(i.image({ f.point(at: a + w * $0 / (1 - $0)) }, from: 0, to: 0.9999, pieces: 400))
            case (nil, let b?): return lines(i.image({ f.point(at: b - w * $0 / (1 - $0)) }, from: 0, to: 0.9999, pieces: 400))
            default: return lines(i.image({ f.point(at: near + w * $0 / (1 - $0 * $0)) }, from: -0.9999, to: 0.9999, pieces: 600))
            }
        case .implicit(var f):
            guard f.inversion == nil else { return .undefined }
            f.inversion = i
            return .implicit(f)
        case .text, .axes, .angle, .solid, .slider, .image, .ink, .button, .iterationCopies, .sequence, .grid, .undefined:
            return .undefined
        }
    }

    /// 像该当作哪一类对象（反演、矩阵变换的像不一定和原来同类）
    var imageKind: ObjectKind? {
        switch self {
        case .point: return .point
        case .line: return .line
        case .circle: return .circle
        case .polygon, .fill: return .polygon
        case .conic: return .conic
        case .arc: return .arc
        case .function, .implicit: return .function
        case .polyline: return .locus
        case .angle: return .angle
        case .solid: return .solid
        default: return nil
        }
    }
}

extension Inversion {
    fileprivate static func arc(_ i: Inversion, _ a: Vec2, _ m: Vec2, _ b: Vec2) -> Geometry { i.through(a, m, b) }
}

extension TransformSpec {
    /// 不看位置时的默认类型（脚本里没写 kind 时用）
    func defaultKind(for o: GeoObject) -> ObjectKind {
        switch self {
        case .invert:
            switch o.kind {
            case .line: if case .lineThrough(_, _, let k) = o.definition, k != .line { return .arc }; return .circle
            case .conic: return .locus
            case .function: if case .implicit = o.definition { return .function }; return .locus
            default: return o.kind
            }
        case .matrix:
            switch o.kind {
            case .circle: return .conic
            case .arc: return .function
            default: return o.kind
            }
        default: return o.kind
        }
    }

    /// 像的类型要看结果
    var changesKind: Bool {
        switch self {
        case .invert, .matrix: return true
        default: return false
        }
    }
}
