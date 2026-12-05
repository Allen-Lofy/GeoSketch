import Foundation

/// 拖动立体图形上的点来改形状
public enum SolidHandle: Hashable, Sendable {
    /// 命名顶点（与 SolidBuilder.points 的下标一致）
    case vertex(Int)
    /// 圆周的左、右端：改半径
    case rim(top: Bool, right: Bool)
}

extension SolidBuilder {
    /// 能拖的位置（画板坐标）。圆柱、圆台的下底圆心和球心不改形状，不在其中
    public static func handles(_ spec: SolidSpec) -> [(handle: SolidHandle, at: Vec2)] {
        let project = projector(spec)
        let v = vertices3D(spec)
        switch spec.kind {
        case .cuboid, .prism, .pyramid:
            return v.indices.map { (.vertex($0), project(v[$0])) }
        case .sphere:
            return [false, true].map { (.rim(top: false, right: $0), spec.origin + Vec2($0 ? spec.radius : -spec.radius, 0)) }
        case .cylinder, .cone, .frustum:
            var out: [(SolidHandle, Vec2)] = [(.vertex(spec.kind == .cone ? 0 : 1), project(Vec3(spec.shift.x, spec.shift.y, spec.height)))]
            for right in [false, true] {
                let k = right ? 1.0 : -1.0
                out.append((.rim(top: false, right: right), project(Vec3(k * spec.radius, 0, 0))))
                if spec.kind != .cone {
                    let r = spec.kind == .frustum ? spec.topRadius : spec.radius
                    out.append((.rim(top: true, right: right), project(Vec3(spec.shift.x + k * r, spec.shift.y, spec.height))))
                }
            }
            return out.map { ($0.0, $0.1) }
        }
    }

    public static func isDraggable(_ spec: SolidSpec, vertex i: Int) -> Bool {
        handles(spec).contains { $0.handle == .vertex(i) }
    }

    /// 画板上的点在底面（z = 0）里对应的 (x, y)；从正侧面看时纵深看不出来，保持 fallback
    static func ground(_ spec: SolidSpec, _ p: Vec2, fallbackY: Double) -> Vec2 {
        let th = spec.angle * .pi / 180, k = spec.ratio
        let d = p - spec.origin
        let y = abs(k * sin(th)) < 0.02 ? fallbackY : d.y / (k * sin(th))
        return Vec2(d.x - k * y * cos(th), y)
    }

    /// 拖到 p 之后的样子。snap：吸附半径（画板单位，0 为不吸附）；keep：保形，只改大小。
    /// 不合理的位置（底面不再是凸多边形）返回 nil
    public static func drag(_ spec: SolidSpec, _ handle: SolidHandle, to p: Vec2, snap: Double, keep: Bool = false) -> (spec: SolidSpec?, hint: String) {
        var s = spec
        func size(_ v: Double, min m: Double = 0.2) -> Double {
            let near = (v * 2).rounded() / 2
            return max(m, snap > 0 && abs(near - v) <= snap ? near : v)
        }
        func f(_ v: Double) -> String { String(format: "%g", (v * 100).rounded() / 100) }
        let th = spec.angle * .pi / 180, k = spec.ratio
        let verts = vertices3D(spec)
        let project = projector(spec)
        func floor(_ q: Vec2) -> Vec2 { project(Vec3(q.x, q.y, 0)) }

        /// 上面的点：上下改高，左右移动它的垂足（保形时圆柱、圆锥、棱锥的顶只改高）
        func top(ref: Vec2, feet: [(at: Vec2, name: String)]) -> (SolidSpec?, String) {
            let cur = ref + spec.shift
            if keep {
                s.height = size(p.y - floor(cur).y)
                return (s, "高 \(f(s.height))（保形）")
            }
            let pick = snap <= 0 ? nil : feet.enumerated()
                .filter { abs(floor($0.element.at).x - p.x) <= snap }
                .min { a, b in
                    // 几个垂足在同一条竖线上时，优先原来的，再按先后
                    let da = abs(floor(a.element.at).x - p.x) - (a.element.at.distance(to: cur) < 1e-9 ? snap / 2 : 0)
                    let db = abs(floor(b.element.at).x - p.x) - (b.element.at.distance(to: cur) < 1e-9 ? snap / 2 : 0)
                    return abs(da - db) < 1e-9 ? a.offset < b.offset : da < db
                }?.element
            let foot = pick?.at ?? Vec2(p.x - spec.origin.x - k * cur.y * cos(th), cur.y)
            s.shift = foot - ref
            s.height = size(p.y - floor(foot).y)
            return (s, "高 \(f(s.height))，" + (pick.map { $0.name } ?? "斜的"))
        }

        switch (spec.kind, handle) {
        case (_, .rim(let isTop, _)):
            let c = isTop ? spec.origin.x + spec.shift.x + k * spec.shift.y * cos(th) : spec.origin.x
            let r = size(abs(p.x - c), min: 0.1)
            if spec.kind == .frustum, isTop { s.topRadius = r; return (s, "上底半径 \(f(r))") }
            s.radius = r
            return (s, spec.kind == .frustum ? "下底半径 \(f(r))" : "半径 \(f(r))")

        case (.cylinder, .vertex(1)), (.frustum, .vertex(1)), (.cone, .vertex(0)):
            return top(ref: .zero, feet: [(.zero, "直的")])

        case (.cuboid, .vertex(let i)) where i < 4 && keep && spec.base == nil:
            // 对角的顶点不动
            let c = verts[i], o = verts[(i + 2) % 4]
            let g = ground(spec, p, fallbackY: c.y)
            let sx = c.x > o.x ? 1.0 : -1.0, sy = c.y > o.y ? 1.0 : -1.0
            s.width = size(sx * (g.x - o.x))
            s.depth = size(sy * (g.y - o.y))
            s.origin = project(Vec3(o.x + sx * s.width / 2, o.y + sy * s.depth / 2, 0))
            return (s, "长 \(f(s.width))，宽 \(f(s.depth))（保形）")

        case (.cuboid, .vertex(let i)), (.prism, .vertex(let i)), (.pyramid, .vertex(let i)):
            let base = basePoints(spec), n = base.count
            guard i >= 0, i < verts.count else { return (nil, "") }
            if i >= n, keep, spec.kind != .pyramid {
                // 保形：上面的点在它所在的竖直面里动，上下改高，左右改大小（纵深不变）
                let y3 = verts[i].y
                let x = p.x - spec.origin.x - k * y3 * cos(th) - spec.shift.x
                s.height = size(p.y - spec.origin.y - k * y3 * sin(th))
                if spec.kind == .cuboid, spec.base == nil {
                    // 同一侧的另一条竖棱不动
                    let c = verts[i - n].x, o = -c
                    let sx = c > o ? 1.0 : -1.0
                    s.width = size(sx * (x - o))
                    s.origin = project(Vec3(o + sx * s.width / 2, 0, 0))
                    return (s, "长 \(f(s.width))，高 \(f(s.height))（保形）")
                }
                // 其余的绕底面中心等比放缩；正前方、正后方的点左右拖不动，只改高
                let c = base.reduce(.zero, +) / Double(n), old = base[i - n].x - c.x
                guard abs(old) > 0.05 * (base.map { $0.distance(to: c) }.max() ?? 1) else {
                    return (s, "高 \(f(s.height))（保形）")
                }
                let scale = max(0.1, (x - c.x) / old)
                if let b = spec.base { s.base = b.map { c + ($0 - c) * scale } } else { s.radius = size(spec.radius * scale) }
                return (s, "放缩 \(f(scale)) 倍，高 \(f(s.height))（保形）")
            }
            if i >= n {
                let isApex = spec.kind == .pyramid
                let list = isApex ? feet(spec).map { ($0.at, "顶点在\($0.name)正上方") } : [(base[i - n], "直的")]
                return top(ref: isApex ? .zero : base[i - n], feet: list)
            }
            let g = ground(spec, p, fallbackY: base[i].y)
            if keep {
                guard let b = spec.base else {
                    s.radius = size(g.length)
                    s.shift = refoot(spec, s)
                    return (s, "底面半径 \(f(s.radius))（保形）")
                }
                // 不规则的底面：绕中心等比放缩
                let c = b.reduce(.zero, +) / Double(n)
                let scale = max(0.1, (g - c).dot((b[i] - c).normalized) / (b[i] - c).length)
                s.base = b.map { c + ($0 - c) * scale }
                s.shift = refoot(spec, s)
                return (s, "放缩 \(f(scale)) 倍（保形）")
            }
            var b = base, hint = "按住 ⇧ 保形"
            b[i] = g
            if n == 4 {
                let q = base[(i + 3) % 4] + base[(i + 1) % 4] - base[(i + 2) % 4]
                if snap > 0, floor(q).distance(to: p) <= snap { b[i] = q; hint = "底面是平行四边形" }
            }
            guard isConvex(b) else { return (nil, "底面要是凸多边形") }
            s.base = b
            // 顶点在某个底面顶点、边中点正上方的，跟着走（PA⊥底面不会被拖坏）
            if spec.kind == .pyramid, let k = feet(spec).firstIndex(where: { $0.at.distance(to: spec.shift) < 1e-9 }), k > 0 { s.shift = feet(s)[k].at }
            return (s, hint)

        default:
            return (nil, "")
        }
    }

    /// 棱锥顶点的垂足可以在的位置：底面中心、各顶点、各边中点
    public static func feet(_ spec: SolidSpec) -> [(at: Vec2, name: String)] {
        guard spec.kind == .pyramid else { return [] }
        let b = basePoints(spec), names = vertexNames(spec), n = b.count
        // 正多边形的中心就是原点，别留下 1e-16 这样的零头
        let c = b.reduce(.zero, +) / Double(n)
        return [(c.length < 1e-12 ? .zero : c, "底面中心")]
            + b.indices.map { (b[$0], names[$0]) }
            + b.indices.map { ((b[$0] + b[($0 + 1) % n]) / 2, "\(names[$0])\(names[($0 + 1) % n]) 的中点") }
    }

    /// 底面换了之后，棱锥的顶点仍在原来那个垂足（中心、顶点、边中点）的正上方
    public static func refoot(_ old: SolidSpec, _ new: SolidSpec) -> Vec2 {
        guard old.kind == .pyramid else { return new.shift }
        let a = feet(old), b = feet(new)
        guard a.count == b.count else { return b[0].at }      // 边数变了：回到底面中心
        guard let i = a.firstIndex(where: { $0.at.distance(to: old.shift) < 1e-6 }) else { return new.shift }
        return b[i].at
    }

    // MARK: 快速变形

    public enum Reshape: Hashable, Sendable {
        /// 正棱柱 / 正棱锥的底面，长方体的矩形底面
        case original
        /// 移动第 i 个顶点，使底面成平行四边形
        case parallelogram(Int)
        /// 保留 AB 边
        case rectangle, square
        /// 上底（顶点）移到正上方
        case upright
    }

    /// 变不成（例如会变凹）时返回 nil
    public static func reshaped(_ spec: SolidSpec, _ r: Reshape) -> SolidSpec? {
        var s = spec
        if r == .upright {
            s.shift = spec.kind == .pyramid ? feet(spec)[0].at : .zero
            return s
        }
        guard [.cuboid, .prism, .pyramid].contains(spec.kind) else { return nil }
        let b = basePoints(spec)
        switch r {
        case .original: s.base = nil
        case .upright: break
        case .parallelogram(let i):
            guard b.count == 4, (0..<4).contains(i) else { return nil }
            var q = b
            q[i] = b[(i + 3) % 4] + b[(i + 1) % 4] - b[(i + 2) % 4]
            s.base = q
        case .rectangle, .square:
            guard b.count == 4 else { return nil }
            let u = b[1] - b[0], n = Vec2(-u.y, u.x).normalized
            let h = r == .square ? u.length : max(0.2, (b[3] - b[0]).dot(n))
            s.base = [b[0], b[1], b[1] + n * h, b[0] + n * h]
        }
        if let q = s.base, !isConvex(q) { return nil }
        s.shift = refoot(spec, s)
        return s
    }

    /// 俯视逆时针的凸多边形，且没有重合、共线的顶点
    static func isConvex(_ b: [Vec2]) -> Bool {
        guard b.count >= 3 else { return false }
        let size = b.map { $0.distance(to: b[0]) }.max() ?? 0
        guard size > 0.1 else { return false }
        var turn = 0.0
        for i in b.indices {
            let p = b[i], q = b[(i + 1) % b.count], r = b[(i + 2) % b.count]
            let u = q - p, v = r - q
            guard u.length > 0.05, u.cross(v) > 1e-3 * u.length * v.length else { return false }
            turn += atan2(u.cross(v), u.dot(v))
        }
        return abs(turn - 2 * .pi) < 1e-6       // 只转一圈，排除五角星那样的
    }
}
