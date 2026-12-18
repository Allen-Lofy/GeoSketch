import Foundation

/// 空间的角：把线线角、线面角、二面角落到一个具体的平面角上
public struct SpaceAngle: Equatable, Sendable {
    public enum Kind: Equatable, Sendable {
        /// 两条直线所成的角（异面时把第二条平移到第一条的端点）
        case lines(skew: Bool)
        /// 直线和平面所成的角（直线和它的射影的夹角）
        case linePlane
        /// 二面角的平面角
        case planes
        /// 三个点定的角 ∠AVC
        case points
    }
    public struct Helper: Equatable, Sendable {
        public let a, b: Vec3
    }
    public let kind: Kind
    public let vertex: Vec3
    /// 两条边的方向（单位向量）
    public let u, v: Vec3
    /// 度
    public let value: Double
    /// 为了作出这个角添的线：平移后的线、垂线、射影、平面角的两边
    public let helpers: [Helper]
    /// 垂足处的直角：顶点和两边的方向
    public let right: (corner: Vec3, u: Vec3, v: Vec3)?

    public static func == (a: SpaceAngle, b: SpaceAngle) -> Bool {
        a.kind == b.kind && a.vertex == b.vertex && a.u == b.u && a.v == b.v && a.value == b.value && a.helpers == b.helpers
    }

    private init(_ kind: Kind, _ vertex: Vec3, _ u: Vec3, _ v: Vec3, _ helpers: [Helper], right: (corner: Vec3, u: Vec3, v: Vec3)? = nil) {
        self.kind = kind
        self.vertex = vertex
        self.u = u
        self.v = v
        self.helpers = helpers.filter { ($0.b - $0.a).length > 1e-6 }
        self.right = right
        // atan2 在接近 0°、90° 时也准确
        let degrees = atan2(u.cross(v).length, u.dot(v)) * 180 / .pi
        value = abs(degrees - degrees.rounded()) < 1e-9 ? degrees.rounded() : degrees
    }

    /// 平行或重合时没有角可画，返回 nil
    static func make(_ a: SpaceGeometry, _ b: SpaceGeometry) -> SpaceAngle? {
        switch (a, b) {
        case (.line(let p, let d, let k), .line(let q, let e, let l)): return lines(p, d, k, q, e, l)
        case (.line(let p, let d, let k), _): return linePlane(p, d, k, b)
        case (_, .line(let p, let d, let k)): return linePlane(p, d, k, a)
        default: return planes(a, b)
        }
    }

    static func at(_ a: Vec3, _ o: Vec3, _ c: Vec3) -> SpaceAngle? {
        let u = a - o, v = c - o
        guard u.length > geoEpsilon, v.length > geoEpsilon, u.cross(v).length > geoEpsilon * u.length * v.length else { return nil }
        return SpaceAngle(.points, o, u.unit, v.unit, [Helper(a: o, b: a), Helper(a: o, b: c)])
    }

    private static func lines(_ p: Vec3, _ d: Vec3, _ k: LineKind, _ q: Vec3, _ e: Vec3, _ l: LineKind) -> SpaceAngle? {
        let n = d.cross(e), r = q - p
        guard n.length > geoEpsilon * d.length * e.length else { return nil }
        let t = r.cross(e).dot(n) / n.dot(n), s = r.cross(d).dot(n) / n.dot(n)     // 公垂线的两个垂足
        if abs(r.dot(n)) <= geoEpsilon * n.length * max(1, r.length) {
            // 相交：两边朝着各自较长的一侧，取锐角
            let x = p + d * t
            var u = (t > 0.5 ? d * -1 : d).unit, v = (s > 0.5 ? e * -1 : e).unit
            if u.dot(v) < -1e-12 {
                // 换一条能往反方向延伸的
                if k == .line || (t > 1e-6 && t < 1 - 1e-6) { u = u * -1 } else { v = v * -1 }
            }
            var helpers: [Helper] = []
            for (dir, o, w, at, kind) in [(u, p, d, t, k), (v, q, e, s, l)] where kind != .line {
                // 交点在线段外、或者这一侧没有线：补一段延长线
                let far = dir.dot(w) > 0 ? (kind.isFinite ? 1 - at : 1) : at
                if far < 1e-6 { helpers.append(Helper(a: x, b: x + dir * min(1.5, w.length / 2))) }
                if at < 0 { helpers.append(Helper(a: x, b: o)) }
                if kind.isFinite, at > 1 { helpers.append(Helper(a: x, b: o + w)) }
            }
            return SpaceAngle(.lines(skew: false), x, u, v, helpers)
        }
        // 异面：把第二条平移到第一条的端点上
        let length = l.isFinite ? e.length : max(2, min(4, e.length))
        var ends: [(Vec3, Vec3)]        // 顶点、第一条边的方向
        if k.isFinite { ends = [(p, d.unit), (p + d, d.unit * -1)] }
        else if k == .ray { ends = [(p, d.unit)] }
        else { ends = [(p + d * t, d.unit)] }
        // 取锐角；有几种作法时选平移后的线离图形最近的（正方体里就落在别的面对角线、棱上）
        let middle = (p + p + (k.isFinite ? d : .zero) + q + q + (l.isFinite ? e : .zero)) * 0.25
        var best: (cost: Double, vertex: Vec3, u: Vec3, v: Vec3)?
        for (vertex, u) in ends {
            for v in [e.unit, e.unit * -1] where u.dot(v) > -1e-9 {
                let cost = (vertex + v * length - middle).length
                if best == nil || cost < best!.cost - 1e-9 { best = (cost, vertex, u, v) }
            }
        }
        guard let best else { return nil }
        return SpaceAngle(.lines(skew: true), best.vertex, best.u, best.v, [Helper(a: best.vertex, b: best.vertex + best.v * length)])
    }

    private static func linePlane(_ p: Vec3, _ d: Vec3, _ k: LineKind, _ plane: SpaceGeometry) -> SpaceAngle? {
        guard case .plane(let q, let n, let pu, _) = plane.supportingPlane, abs(d.unit.dot(n)) > 1e-9 else { return nil }
        let t = n.dot(q - p) / n.dot(d), x = p + d * t
        // 线上离平面较远的一端，从它向平面作垂线
        let far: Vec3
        if k.isFinite { far = abs(t) > abs(1 - t) ? p : p + d }
        else if k == .ray, t < 0 { far = p + d }
        else { far = x + d.unit * 2.5 }
        let foot = far - n * (far - q).dot(n), u = (far - x).unit
        let drop = Helper(a: far, b: foot)
        var helpers = [drop]
        if k != .line, t < 0 { helpers.append(Helper(a: x, b: p)) }
        if k.isFinite, t > 1 { helpers.append(Helper(a: x, b: p + d)) }
        if k == .line { helpers = [drop] }
        let shadow = foot - x
        guard shadow.length > 1e-9 * max(1, (far - x).length) else { return SpaceAngle(.linePlane, x, u, pu, []) }    // 线垂直于面
        helpers.append(Helper(a: x, b: foot))
        return SpaceAngle(.linePlane, x, u, shadow.unit, helpers,
                          right: (foot, (far - foot).unit, (x - foot).unit))
    }

    private static func planes(_ a: SpaceGeometry, _ b: SpaceGeometry) -> SpaceAngle? {
        guard case .plane(let p, let n, _, _) = a.supportingPlane, case .plane(let q, let m, _, _) = b.supportingPlane else { return nil }
        let d = n.cross(m)
        guard d.length > geoEpsilon else { return nil }
        let l = d.unit, base = p + d.cross(n) * ((q - p).dot(m) / d.dot(d))
        func foot(_ x: Vec3) -> Vec3 { base + l * (x - base).dot(l) }
        let ca = a.middle ?? p, cb = b.middle ?? q
        let wa = ca - foot(ca), wb = cb - foot(cb)
        // 图形正好对称地跨在棱的两侧时朝哪边都行
        let u = wa.length > 1e-6 ? wa.unit : l.cross(n).unit
        var v = wb.length > 1e-6 ? wb.unit : l.cross(m).unit
        if wb.length <= 1e-6, u.dot(v) < 0 { v = v * -1 }
        let o = foot(ca)
        // 两边画到多边形的边上；平面没有边，按参考点估计
        func reach(_ g: SpaceGeometry, _ dir: Vec3, _ w: Vec3) -> Double {
            if case .polygon(let pts) = g { return max(0.5, pts.map { ($0 - o).dot(dir) }.max() ?? 0) }
            return max(1, w.length * 1.5)
        }
        return SpaceAngle(.planes, o, u, v, [Helper(a: o, b: o + u * reach(a, u, wa)), Helper(a: o, b: o + v * reach(b, v, wb))])
    }

    /// 角标记的弧（半径 r）；直角时是小方块的三个点
    public func mark(radius r: Double) -> [Vec3] {
        if value == 90 { let s = r * 0.55; return [vertex + u * s, vertex + (u + v) * s, vertex + v * s] }
        return Self.arc(vertex, u, v, value, r)
    }
    private static func arc(_ o: Vec3, _ u: Vec3, _ v: Vec3, _ degrees: Double, _ r: Double) -> [Vec3] {
        let w = (v - u * u.dot(v)).unit, sweep = degrees * .pi / 180, n = max(6, Int(degrees / 6))
        return (0...n).map { let t = sweep * Double($0) / Double(n); return o + (u * cos(t) + w * sin(t)) * r }
    }
    /// 角平分线方向
    public var bisector: Vec3 { (u + v).length > 1e-9 ? (u + v).unit : u }
}

extension SpaceGeometry {
    /// 面的中间（多边形取顶点平均），二面角的两边朝着它
    var middle: Vec3? {
        switch self {
        case .polygon(let pts) where !pts.isEmpty: return pts.reduce(.zero, +) * (1 / Double(pts.count))
        case .plane(let p, _, _, _): return p
        default: return nil
        }
    }
}
