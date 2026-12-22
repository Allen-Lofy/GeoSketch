import Foundation

// MARK: - 立体图形（斜二测等平行投影，自动区分可见 / 不可见的棱）

public enum SolidKind: String, Codable, CaseIterable, Sendable {
    case cuboid, prism, pyramid, cylinder, cone, frustum, sphere

    public var title: String {
        switch self {
        case .cuboid: return "长方体"
        case .prism: return "棱柱"
        case .pyramid: return "棱锥"
        case .cylinder: return "圆柱"
        case .cone: return "圆锥"
        case .frustum: return "圆台"
        case .sphere: return "球"
        }
    }

    public var isRound: Bool { [.cylinder, .cone, .frustum, .sphere].contains(self) }
}

public struct SolidSpec: Codable, Equatable, Sendable {
    public var kind: SolidKind
    /// 底面中心（球为球心）在画板上的位置
    public var origin: Vec2
    /// 长方体的长（左右）、宽（纵深）
    public var width: Double = 4
    public var depth: Double = 3
    public var height: Double = 3
    /// 棱柱 / 棱锥底面外接圆半径；旋转体的（下底）半径
    public var radius: Double = 2
    /// 圆台上底半径
    public var topRadius: Double = 1
    /// 棱柱 / 棱锥底面边数
    public var sides: Int = 4
    /// 长方体 / 棱柱 / 棱锥底面的顶点（相对 origin 的底面坐标，俯视逆时针）；nil 为矩形 / 正多边形。顶点数须等于 sides
    public var base: [Vec2]?
    /// 上底 / 顶点相对正上方的水平偏移（斜棱柱、斜圆柱、斜棱锥……）
    public var shift = Vec2.zero
    /// 保形：拖动只改大小，不改成斜的或不规则的
    public var keepShape = false
    /// 纵深方向与水平方向的夹角（度）。斜二测为 45°
    public var angle: Double = 45
    /// 纵深方向的缩短比例。斜二测为 0.5
    public var ratio: Double = 0.5
    /// 看不见的线：true 画虚线，false 不画
    public var dashHidden: Bool = true

    public init(kind: SolidKind, origin: Vec2 = .zero) {
        self.kind = kind
        self.origin = origin
        switch kind {
        case .cuboid: width = 4; depth = 3; height = 3
        case .prism: sides = 3; radius = 2; height = 3.5
        case .pyramid: sides = 4; radius = 2.2; height = 3.5
        case .cylinder: radius = 2; height = 3.5
        case .cone: radius = 2; height = 4
        case .frustum: radius = 2.2; topRadius = 1.2; height = 3
        case .sphere: radius = 2.5
        }
        // 旋转体用“正视略俯视”的椭圆底面，看起来和课本一致
        if kind.isRound { angle = 90; ratio = 0.35 }
    }

    enum CodingKeys: String, CodingKey {
        case kind, origin, width, depth, height, radius, topRadius, sides, base, shift, keepShape, angle, ratio, dashHidden
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let kind = try c.decode(SolidKind.self, forKey: .kind)
        self.init(kind: kind, origin: try c.decodeIfPresent(Vec2.self, forKey: .origin) ?? .zero)
        width = try c.decodeIfPresent(Double.self, forKey: .width) ?? width
        depth = try c.decodeIfPresent(Double.self, forKey: .depth) ?? depth
        height = try c.decodeIfPresent(Double.self, forKey: .height) ?? height
        radius = try c.decodeIfPresent(Double.self, forKey: .radius) ?? radius
        topRadius = try c.decodeIfPresent(Double.self, forKey: .topRadius) ?? topRadius
        sides = try c.decodeIfPresent(Int.self, forKey: .sides) ?? sides
        base = try c.decodeIfPresent([Vec2].self, forKey: .base)
        shift = try c.decodeIfPresent(Vec2.self, forKey: .shift) ?? .zero
        keepShape = try c.decodeIfPresent(Bool.self, forKey: .keepShape) ?? false
        angle = try c.decodeIfPresent(Double.self, forKey: .angle) ?? angle
        ratio = try c.decodeIfPresent(Double.self, forKey: .ratio) ?? ratio
        dashHidden = try c.decodeIfPresent(Bool.self, forKey: .dashHidden) ?? dashHidden
    }
}

public struct SolidGeometry: Equatable, Sendable {
    public struct Segment: Equatable, Sendable {
        public var a: Vec2, b: Vec2
        public var visible: Bool
        /// 多面体的棱：两端顶点在 points 中的下标
        public var ia: Int? = nil
        public var ib: Int? = nil
    }
    /// 椭圆弧：center + u·cos t + v·sin t，t ∈ [t0, t1]
    public struct Arc: Equatable, Sendable {
        public var center: Vec2, u: Vec2, v: Vec2
        public var t0: Double, t1: Double
        public var visible: Bool
        public func point(_ t: Double) -> Vec2 { center + u * cos(t) + v * sin(t) }
    }

    /// 命名顶点（与 .solidVertex 的 index 对应）
    public var points: [Vec2] = []
    public var segments: [Segment] = []
    public var arcs: [Arc] = []
    /// 填充区域（截面用）
    public var fill: [Vec2] = []

    /// 用于包围盒和命中检测的采样点
    public var outlinePoints: [Vec2] {
        var pts = points
        for s in segments { pts += [s.a, s.b] }
        for a in arcs {
            for i in 0...16 { pts.append(a.point(a.t0 + (a.t1 - a.t0) * Double(i) / 16)) }
        }
        return pts
    }
}

/// 三维向量（立体图形内部坐标：x 向右，y 向纵深，z 向上）
public struct Vec3: Codable, Hashable, Sendable {
    public var x, y, z: Double
    public init(_ x: Double, _ y: Double, _ z: Double) { self.x = x; self.y = y; self.z = z }
    public static func - (a: Vec3, b: Vec3) -> Vec3 { Vec3(a.x - b.x, a.y - b.y, a.z - b.z) }
    public static func + (a: Vec3, b: Vec3) -> Vec3 { Vec3(a.x + b.x, a.y + b.y, a.z + b.z) }
    public static func * (a: Vec3, s: Double) -> Vec3 { Vec3(a.x * s, a.y * s, a.z * s) }
    public func dot(_ o: Vec3) -> Double { x * o.x + y * o.y + z * o.z }
    public func cross(_ o: Vec3) -> Vec3 { Vec3(y * o.z - z * o.y, z * o.x - x * o.z, x * o.y - y * o.x) }
    public var length: Double { dot(self).squareRoot() }
    public func distance(to o: Vec3) -> Double { (self - o).length }
    public static func lerp(_ a: Vec3, _ b: Vec3, _ t: Double) -> Vec3 { a + (b - a) * t }
}

typealias V3 = Vec3

public enum SolidBuilder {
    /// 顶点的默认名字
    public static func vertexNames(_ spec: SolidSpec) -> [String] {
        let letters = (65...90).map { String(UnicodeScalar($0)!) }.filter { $0 != "O" && $0 != "P" }
        switch spec.kind {
        case .cuboid:
            let base = Array(letters.prefix(4))
            return base + base.map { $0 + "_1" }
        case .prism:
            let base = Array(letters.prefix(spec.clampedSides))
            return base + base.map { $0 + "_1" }
        case .pyramid:
            return Array(letters.prefix(spec.clampedSides)) + ["P"]
        case .cylinder, .frustum:
            return ["O", "O_1"]
        case .cone:
            return ["P", "O"]
        case .sphere:
            return ["O"]
        }
    }

    /// 投影函数：立体内部坐标 → 画板坐标
    public static func projector(_ spec: SolidSpec) -> (Vec3) -> Vec2 {
        let th = spec.angle * .pi / 180, k = spec.ratio, o = spec.origin
        return { p in o + Vec2(p.x + k * p.y * cos(th), p.z + k * p.y * sin(th)) }
    }

    /// 命名顶点的三维坐标（与 vertexNames / points 一一对应）
    public static func vertices3D(_ spec: SolidSpec) -> [Vec3] {
        switch spec.kind {
        case .cuboid, .prism:
            let base = polygonBase(spec)
            return base + base.map { V3($0.x + spec.shift.x, $0.y + spec.shift.y, spec.height) }
        case .pyramid:
            return polygonBase(spec) + [V3(spec.shift.x, spec.shift.y, spec.height)]
        case .cylinder, .frustum:
            return [V3(0, 0, 0), V3(spec.shift.x, spec.shift.y, spec.height)]
        case .cone:
            return [V3(spec.shift.x, spec.shift.y, spec.height), V3(0, 0, 0)]
        case .sphere:
            return [V3(0, 0, 0)]
        }
    }

    /// 多面体的面（顶点下标，外法向逆时针）及可见性；旋转体返回 nil
    public static func polyhedronFaces(_ spec: SolidSpec) -> (faces: [[Int]], visible: [Bool])? {
        let verts = vertices3D(spec)
        let n: Int
        var faces: [[Int]] = []
        switch spec.kind {
        case .cuboid, .prism:
            n = verts.count / 2
            faces = [Array((0..<n).reversed()), Array(n..<(2 * n))]
            for i in 0..<n { faces.append([i, (i + 1) % n, (i + 1) % n + n, i + n]) }
        case .pyramid:
            n = verts.count - 1
            faces = [Array((0..<n).reversed())]
            for i in 0..<n { faces.append([i, (i + 1) % n, n]) }
        default:
            return nil
        }
        let th = spec.angle * .pi / 180, k = spec.ratio
        let view = V3(-k * cos(th), 1, -k * sin(th))
        let c = verts.reduce(V3(0, 0, 0), +) * (1 / Double(verts.count))
        let vis = faces.map { f -> Bool in
            var nrm = V3(0, 0, 0)
            for i in f.indices {
                let a = verts[f[i]], b = verts[f[(i + 1) % f.count]]
                nrm = nrm + V3((a.y - b.y) * (a.z + b.z), (a.z - b.z) * (a.x + b.x), (a.x - b.x) * (a.y + b.y))
            }
            let fc = f.reduce(V3(0, 0, 0)) { $0 + verts[$1] } * (1 / Double(f.count))
            if nrm.dot(fc - c) < 0 { nrm = nrm * -1 }
            return nrm.length > 0 && nrm.dot(view) / nrm.length < 1e-9
        }
        return (faces, vis)
    }

    /// 多面体上（或里面）两点的连线看不看得见：在某个看得见的面上才看得见。旋转体返回 nil
    public static func isVisible(_ spec: SolidSpec, from p: Vec3, to q: Vec3) -> Bool? {
        guard let (faces, vis) = polyhedronFaces(spec) else { return roundVisible(spec, p, q) }
        let v = vertices3D(spec)
        let scale = max(1, v.map(\.length).max() ?? 1)
        return zip(faces, vis).contains { f, seen in
            guard seen else { return false }
            let n = (v[f[1]] - v[f[0]]).cross(v[f[2]] - v[f[0]])
            return n.length > 1e-12 && [p, q].allSatisfy { abs(n.dot($0 - v[f[0]])) < 1e-9 * scale * n.length }
        }
    }

    /// 圆柱、圆锥、圆台、球上两点的连线：只有母线和上底面里的线在表面上，别的都穿过里面，看不见
    private static func roundVisible(_ spec: SolidSpec, _ p: Vec3, _ q: Vec3) -> Bool? {
        guard isRevolution(spec) else { return spec.kind == .sphere ? false : nil }
        let (r1, r2) = radii(spec), h = spec.height, eps = 1e-6 * max(1, r1, r2, abs(h))
        guard h > 0 else { return nil }
        if r2 > eps, abs(p.z - h) < eps, abs(q.z - h) < eps { return true }
        /// 侧面上的方位角；不在侧面上时为 nil。顶点（半径 0）算任意方位
        func side(_ v: Vec3) -> (angle: Double, any: Bool)? {
            let t = v.z / h, x = v.x - spec.shift.x * t, y = v.y - spec.shift.y * t, r = r1 + (r2 - r1) * t
            guard abs(hypot(x, y) - r) < eps else { return nil }
            return (atan2(y, x), r < eps)
        }
        guard let a = side(p), let b = side(q) else { return false }
        let angle = a.any ? b.angle : a.angle
        guard a.any || b.any || abs(sin((a.angle - b.angle) / 2)) < 1e-6 else { return false }
        return sin(angle) < 1e-6      // 前面的半边（左右两条轮廓线也看得见）
    }

    /// 平面截立体：平面过三点（立体内部坐标）。返回截面边界的三维点（按顺序）及每条边是否可见。
    /// 多面体得到多边形；圆柱 / 圆锥 / 圆台得到曲线截口（密集采样）。
    public static func section(_ spec: SolidSpec, plane p: Vec3, _ q: Vec3, _ r: Vec3) -> (points: [Vec3], visible: [Bool])? {
        if isRevolution(spec) { return roundSection(spec, plane: p, q, r) }
        guard let (faces, faceVisible) = polyhedronFaces(spec) else { return nil }
        let verts = vertices3D(spec)
        let nrm = (q - p).cross(r - p)
        guard nrm.length > 1e-12 else { return nil }
        let scale = max(1, verts.map { $0.length }.max() ?? 1)
        let eps = 1e-9 * scale * nrm.length
        func side(_ v: Vec3) -> Double { let s = nrm.dot(v - p); return abs(s) < eps ? 0 : s }
        // 每个面与平面的交线段 → 拼成多边形。
        // 交点按“顶点”或“棱（两端顶点编号，小号在前）”标识：同一条棱在相邻两个面里方向相反，
        // 按固定方向插值，两边得到的点完全一致，拼接不会因舍入误差断开。
        struct Hit { var point: Vec3; var key: Int }
        let n = verts.count
        var segs: [(Hit, Hit, Bool)] = []
        for (fi, f) in faces.enumerated() {
            // 整个面都在平面内：截面就是这个面
            if f.allSatisfy({ side(verts[$0]) == 0 }) {
                return (f.map { verts[$0] }, f.map { _ in faceVisible[fi] })
            }
            var hits: [Hit] = []
            for i in f.indices {
                let ia = f[i], ib = f[(i + 1) % f.count]
                let sa = side(verts[ia]), sb = side(verts[ib])
                if sa == 0 { hits.append(Hit(point: verts[ia], key: ia)) }
                if sa * sb < 0 {
                    let (lo, hi) = ia < ib ? (ia, ib) : (ib, ia)
                    let sl = side(verts[lo]), sh = side(verts[hi])
                    let x = Vec3.lerp(verts[lo], verts[hi], sl / (sl - sh))
                    hits.append(Hit(point: x, key: n + lo * n + hi))
                }
            }
            var uniq: [Hit] = []
            for h in hits where !uniq.contains(where: { $0.key == h.key }) { uniq.append(h) }
            if uniq.count == 2 { segs.append((uniq[0], uniq[1], faceVisible[fi])) }
        }
        guard segs.count >= 3 else { return nil }
        // 首尾相接
        var chain = [segs[0].0, segs[0].1]
        var vis = [segs[0].2]
        var used = Set([0])
        while used.count < segs.count {
            guard let last = chain.last,
                  let i = segs.indices.first(where: { !used.contains($0) && (segs[$0].0.key == last.key || segs[$0].1.key == last.key) })
            else { break }
            used.insert(i)
            let next = segs[i].0.key == last.key ? segs[i].1 : segs[i].0
            vis.append(segs[i].2)
            if next.key == chain[0].key { break }
            chain.append(next)
        }
        guard chain.count >= 3 else { return nil }
        return (chain.map(\.point), vis)
    }

    // MARK: 旋转体表面

    /// 圆柱、圆锥、圆台（可以在表面取点、作截面）
    public static func isRevolution(_ spec: SolidSpec) -> Bool {
        [.cylinder, .cone, .frustum].contains(spec.kind)
    }

    /// 下底、上底半径（圆锥上底半径为 0）
    public static func radii(_ spec: SolidSpec) -> (Double, Double) {
        switch spec.kind {
        case .cylinder: return (spec.radius, spec.radius)
        case .cone: return (spec.radius, 0)
        case .frustum: return (spec.radius, spec.topRadius)
        default: return (spec.radius, spec.radius)
        }
    }

    /// 旋转体表面上的点：母线所在方位角 angle，沿母线从下底（t = 0）到上底 / 顶点（t = 1）
    public static func surfacePoint(_ spec: SolidSpec, angle: Double, t: Double) -> Vec3 {
        let (r1, r2) = radii(spec)
        let tt = min(1, max(0, t))
        let r = r1 + (r2 - r1) * tt
        return V3(spec.shift.x * tt + r * cos(angle), spec.shift.y * tt + r * sin(angle), tt * spec.height)
    }

    /// 投影方向（从观察者看向画面深处）
    public static func viewDirection(_ spec: SolidSpec) -> Vec3 {
        let th = spec.angle * .pi / 180, k = spec.ratio
        return V3(-k * cos(th), 1, -k * sin(th))
    }

    /// 两条轮廓母线的方位角（画出来的那两条母线）
    public static func silhouetteAngles(_ spec: SolidSpec) -> [Double] {
        guard isRevolution(spec), spec.height > 0 else { return [] }
        let (alpha, q) = silhouette(spec)
        guard q > -1 && q < 1 else { return [] }
        return [alpha + asin(q), alpha + .pi - asin(q)]
    }

    /// 侧面在方位角 a 处朝向观察者，当且仅当 sin(a − alpha) < q。
    /// 外法向 ∝ (h cos a, h sin a, r1 − r2 − shift·(cos a, sin a))
    static func silhouette(_ spec: SolidSpec) -> (alpha: Double, q: Double) {
        let (r1, r2) = radii(spec)
        let th = spec.angle * .pi / 180, k = spec.ratio
        let up = k * sin(th)
        let P = spec.height + up * spec.shift.y, Q = spec.height * k * cos(th) - up * spec.shift.x
        let A = (P * P + Q * Q).squareRoot()
        return (atan2(Q, P), A > 1e-12 ? (r1 - r2) * up / A : (r1 >= r2 ? 1 : -1))
    }

    /// 旋转体表面某点处（按所在的面）是否朝向观察者
    static func roundSurfaceVisible(_ spec: SolidSpec, at m: Vec3) -> Bool {
        let (r1, r2) = radii(spec)
        let h = spec.height
        let tol = 1e-7 * max(1, h, r1)
        let n: Vec3
        if abs(m.z) < tol {
            n = V3(0, 0, -1)
        } else if abs(m.z - h) < tol && r2 > 0 {
            n = V3(0, 0, 1)
        } else {
            let t = m.z / h
            let a = atan2(m.y - spec.shift.y * t, m.x - spec.shift.x * t)
            n = V3(h * cos(a), h * sin(a), r1 - r2 - spec.shift.x * cos(a) - spec.shift.y * sin(a))
        }
        return n.dot(viewDirection(spec)) < 1e-9
    }

    /// 平面截圆柱 / 圆锥 / 圆台。截面是凸区域，边界由侧面上的截口曲线和上下底面上的弦组成。
    static func roundSection(_ spec: SolidSpec, plane p: Vec3, _ q: Vec3, _ r: Vec3) -> (points: [Vec3], visible: [Bool])? {
        let (r1, r2) = radii(spec)
        let h = spec.height
        guard h > 0, r1 > 0 else { return nil }
        var n = (q - p).cross(r - p)
        let nl = n.length
        let scale = max(1, r1, r2, h)
        guard nl > 1e-12 * scale * scale else { return nil }
        n = n * (1 / nl)
        let eps = 1e-9 * scale
        func f(_ v: Vec3) -> Double { n.dot(v - p) }

        var cands: [Vec3] = []
        // 1. 每条母线与平面的交点（侧面上的截口曲线）
        let N = 720
        for i in 0..<N {
            let a = 2 * Double.pi * Double(i) / Double(N)
            let g0 = V3(r1 * cos(a), r1 * sin(a), 0), g1 = V3(spec.shift.x + r2 * cos(a), spec.shift.y + r2 * sin(a), h)
            let f0 = f(g0), f1 = f(g1)
            if abs(f0) < eps && abs(f1) < eps {
                cands += [g0, g1]           // 母线整条在平面内
            } else if (f0 <= eps && f1 >= -eps) || (f0 >= -eps && f1 <= eps) {
                let s = min(1, max(0, f0 / (f0 - f1)))
                cands.append(Vec3.lerp(g0, g1, s))
            }
        }
        // 2. 上下底面圆周与平面的交点（弦的端点，截口曲线在这里与弦相接，必须精确）
        for (z0, rho) in [(0.0, r1), (h, r2)] where rho > 0 {
            let c = z0 == 0 ? V3(0, 0, 0) : V3(spec.shift.x, spec.shift.y, h)
            let A = n.x * rho, B = n.y * rho, C = n.dot(p) - n.dot(c)
            let R = (A * A + B * B).squareRoot()
            guard R > 1e-9, abs(C) <= R * (1 + 1e-12) else { continue }
            let base = atan2(B, A), d = acos(min(1, max(-1, C / R)))
            for a in [base + d, base - d] { cands.append(V3(c.x + rho * cos(a), c.y + rho * sin(a), z0)) }
        }
        // 3. 圆锥顶点
        if r2 == 0, abs(f(V3(spec.shift.x, spec.shift.y, h))) < eps { cands.append(V3(spec.shift.x, spec.shift.y, h)) }
        guard cands.count >= 3 else { return nil }

        // 按平面内绕重心的角度排序（凸区域边界上的点，角度顺序即边界顺序）
        let helper = abs(n.x) < 0.9 ? V3(1, 0, 0) : V3(0, 1, 0)
        var e1 = n.cross(helper)
        e1 = e1 * (1 / e1.length)
        let e2 = n.cross(e1)
        let c = cands.reduce(V3(0, 0, 0), +) * (1 / Double(cands.count))
        let sorted = cands.map { v -> (Double, Vec3) in
            let d = v - c
            return (atan2(d.dot(e2), d.dot(e1)), v)
        }.sorted { $0.0 < $1.0 }.map(\.1)
        var pts: [Vec3] = []
        let merge = 1e-7 * scale
        for v in sorted where pts.last.map({ $0.distance(to: v) > merge }) ?? true { pts.append(v) }
        while pts.count > 1, pts[0].distance(to: pts[pts.count - 1]) <= merge { pts.removeLast() }
        guard pts.count >= 3 else { return nil }
        // 面积太小（平面只擦过表面）
        var cr = V3(0, 0, 0)
        for i in pts.indices { cr = cr + pts[i].cross(pts[(i + 1) % pts.count]) }
        guard cr.length / 2 > 1e-6 * scale * scale else { return nil }

        let vis = pts.indices.map { i in
            roundSurfaceVisible(spec, at: Vec3.lerp(pts[i], pts[(i + 1) % pts.count], 0.5))
        }
        return (pts, vis)
    }

    /// 截面形状的文字说明（例如“椭圆”“抛物线弓形”“三角形”）
    public static func sectionShape(_ spec: SolidSpec, plane p: Vec3, _ q: Vec3, _ r: Vec3) -> String? {
        guard let sec = section(spec, plane: p, q, r) else { return nil }
        guard isRevolution(spec) else {
            let names = [3: "三角形", 4: "四边形", 5: "五边形", 6: "六边形", 7: "七边形", 8: "八边形"]
            return names[sec.points.count] ?? "\(sec.points.count) 边形"
        }
        let (r1, r2) = radii(spec)
        let h = spec.height
        var n = (q - p).cross(r - p)
        n = n * (1 / n.length)
        let tol = 1e-6
        let scale = max(1, r1, h)
        let onBottom = sec.points.contains { abs($0.z) < 1e-7 * scale }
        let onTop = sec.points.contains { abs($0.z - h) < 1e-7 * scale }
        let horizontal = abs(abs(n.z) - 1) < tol
        if horizontal { return "圆" }
        if spec.shift != .zero {
            // 斜的旋转体：只说得准过顶点的三角形，其余不判断类型
            if spec.kind == .cone, abs(n.dot(V3(spec.shift.x, spec.shift.y, h) - p)) < 1e-7 * scale { return "三角形（过顶点）" }
            return nil
        }
        let containsAxis = abs(n.z) < tol && abs(n.dot(p)) < 1e-7 * scale
        if spec.kind == .cylinder {
            if abs(n.z) < tol { return "矩形" }
            return (onBottom || onTop) ? "椭圆的一部分（被底面截去）" : "椭圆"
        }
        // 圆锥、圆台：比较截面与底面的夹角 γ 和母线与底面的夹角 φ
        if containsAxis { return spec.kind == .cone ? "等腰三角形（轴截面）" : "等腰梯形（轴截面）" }
        if spec.kind == .cone, abs(n.dot(V3(0, 0, h) - p)) < 1e-7 * scale { return "三角形（过顶点）" }
        let tanGamma = (1 - n.z * n.z).squareRoot() / abs(n.z == 0 ? 1e-300 : n.z)
        let tanPhi = abs(r1 - r2) < 1e-12 ? Double.infinity : h / abs(r1 - r2)
        let curve: String
        if abs(tanGamma - tanPhi) < 1e-6 * max(1, tanPhi) {
            curve = "抛物线"
        } else if tanGamma < tanPhi {
            curve = "椭圆"
        } else {
            curve = "双曲线"
        }
        if curve == "椭圆" && !onBottom && !onTop { return "椭圆" }
        if curve == "椭圆" { return "椭圆的一部分（被底面截去）" }
        return curve == "抛物线" ? "抛物线与底面的弦围成" : "双曲线的一支与底面的弦围成"
    }

    public static func build(_ spec: SolidSpec) -> SolidGeometry {
        let th = spec.angle * .pi / 180
        let k = spec.ratio
        let o = spec.origin
        func project(_ p: V3) -> Vec2 { o + Vec2(p.x + k * p.y * cos(th), p.z + k * p.y * sin(th)) }
        // 投影方向（从观察者看向画面深处）
        let view = V3(-k * cos(th), 1, -k * sin(th))

        switch spec.kind {
        case .cuboid, .prism, .pyramid:
            return polyhedron(vertices3D(spec), faces: polyhedronFaces(spec)?.faces ?? [], view: view, project: project)
        case .cylinder:
            return frustum(spec, r1: spec.radius, r2: spec.radius, names: .twoCenters, th: th, k: k, project: project)
        case .cone:
            return frustum(spec, r1: spec.radius, r2: 0, names: .apexFirst, th: th, k: k, project: project)
        case .frustum:
            return frustum(spec, r1: spec.radius, r2: spec.topRadius, names: .twoCenters, th: th, k: k, project: project)
        case .sphere:
            let r = spec.radius
            var g = SolidGeometry()
            g.points = [o]
            g.arcs.append(.init(center: o, u: Vec2(r, 0), v: Vec2(0, r), t0: 0, t1: 2 * .pi, visible: true))
            // 赤道：前半（y < 0，即 sin t < 0）可见
            let v = Vec2(k * r * cos(th), k * r * sin(th))
            g.arcs.append(.init(center: o, u: Vec2(r, 0), v: v, t0: 0, t1: .pi, visible: false))
            g.arcs.append(.init(center: o, u: Vec2(r, 0), v: v, t0: .pi, t1: 2 * .pi, visible: true))
            return g
        }
    }

    // MARK: 多面体

    /// 底面顶点在底面里的坐标
    public static func basePoints(_ spec: SolidSpec) -> [Vec2] {
        let n = spec.clampedSides
        if let b = spec.base, b.count == n { return b }
        if spec.kind == .cuboid {
            let w = spec.width / 2, d = spec.depth / 2
            return [Vec2(-w, -d), Vec2(w, -d), Vec2(w, d), Vec2(-w, d)]
        }
        // 前面一条边保持水平：顶点依次为 左前、右前、……（俯视逆时针）
        return (0..<n).map { i in
            let a = -Double.pi / 2 - .pi / Double(n) + 2 * .pi * Double(i) / Double(n)
            return Vec2(spec.radius * cos(a), spec.radius * sin(a))
        }
    }

    private static func polygonBase(_ spec: SolidSpec) -> [V3] { basePoints(spec).map { V3($0.x, $0.y, 0) } }

    private static func polyhedron(_ verts: [V3], faces: [[Int]], view: V3, project: (V3) -> Vec2) -> SolidGeometry {
        let center = verts.reduce(V3(0, 0, 0), +)
        let c = V3(center.x / Double(verts.count), center.y / Double(verts.count), center.z / Double(verts.count))
        var faceVisible: [Bool] = []
        for f in faces {
            // Newell 法向量，并保证朝外
            var n = V3(0, 0, 0)
            for i in f.indices {
                let a = verts[f[i]], b = verts[f[(i + 1) % f.count]]
                n = n + V3((a.y - b.y) * (a.z + b.z), (a.z - b.z) * (a.x + b.x), (a.x - b.x) * (a.y + b.y))
            }
            let fc = f.reduce(V3(0, 0, 0)) { $0 + verts[$1] }
            let fcen = V3(fc.x / Double(f.count), fc.y / Double(f.count), fc.z / Double(f.count))
            if n.dot(fcen - c) < 0 { n = V3(-n.x, -n.y, -n.z) }
            let len = sqrt(n.dot(n))
            faceVisible.append(len > 0 && n.dot(view) / len < 1e-9)
        }
        // 棱：相邻面中只要有一个可见，这条棱就可见
        var edgeFaces: [[Int]: [Int]] = [:]
        var order: [[Int]] = []
        for (fi, f) in faces.enumerated() {
            for i in f.indices {
                let key = [min(f[i], f[(i + 1) % f.count]), max(f[i], f[(i + 1) % f.count])]
                if edgeFaces[key] == nil { order.append(key) }
                edgeFaces[key, default: []].append(fi)
            }
        }
        var g = SolidGeometry()
        g.points = verts.map(project)
        g.segments = order.map { key in
            let vis = edgeFaces[key]!.contains { faceVisible[$0] }
            return .init(a: g.points[key[0]], b: g.points[key[1]], visible: vis, ia: key[0], ib: key[1])
        }
        return g
    }

    // MARK: 旋转体（圆柱 / 圆锥 / 圆台）

    private enum CenterNames { case twoCenters, apexFirst }

    private static func frustum(_ spec: SolidSpec, r1: Double, r2: Double, names: CenterNames,
                                th: Double, k: Double, project: (V3) -> Vec2) -> SolidGeometry {
        let h = spec.height
        let bottomC = project(V3(0, 0, 0)), topC = project(V3(spec.shift.x, spec.shift.y, h))
        func ellipse(_ c: Vec2, _ r: Double) -> (Vec2, Vec2) { (Vec2(r, 0), Vec2(k * r * cos(th), k * r * sin(th))) }
        let (u1, v1) = ellipse(bottomC, r1)
        let (u2, v2) = ellipse(topC, r2)
        func bottom(_ t: Double) -> Vec2 { bottomC + u1 * cos(t) + v1 * sin(t) }
        func top(_ t: Double) -> Vec2 { topC + u2 * cos(t) + v2 * sin(t) }

        var g = SolidGeometry()
        g.points = names == .apexFirst ? [topC, bottomC] : [bottomC, topC]

        let (alpha, q) = silhouette(spec)

        if q > -1 && q < 1 && h > 0 {
            let t1 = alpha + asin(q)
            let t2 = alpha + .pi - asin(q)
            // 底面：前侧（侧面可见）为实线，后侧为虚线
            g.arcs.append(.init(center: bottomC, u: u1, v: v1, t0: t2, t1: t1 + 2 * .pi, visible: true))
            g.arcs.append(.init(center: bottomC, u: u1, v: v1, t0: t1, t1: t2, visible: false))
            // 两条轮廓母线
            g.segments.append(.init(a: bottom(t1), b: top(t1), visible: true))
            g.segments.append(.init(a: bottom(t2), b: top(t2), visible: true))
        } else {
            // 从很高处俯视扁圆锥（q ≥ 1）：底面全部可见；否则全部被挡住
            g.arcs.append(.init(center: bottomC, u: u1, v: v1, t0: 0, t1: 2 * .pi, visible: q >= 1))
        }
        if r2 > 0 {
            g.arcs.append(.init(center: topC, u: u2, v: v2, t0: 0, t1: 2 * .pi, visible: true))
        }
        return g
    }
}

extension SolidSpec {
    public var clampedSides: Int { kind == .cuboid ? 4 : min(12, max(3, sides)) }
}
