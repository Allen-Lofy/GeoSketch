import Foundation

extension Vec3 {
    var xy: Vec2 { Vec2(x, y) }
    var screen: CGPoint { CGPoint(x: x, y: y) }
}

extension SpaceCamera {
    /// 在透视除法前用五个半空间裁剪。直线和射线无需猜测延长多少。
    func clipped(_ p: Vec3, _ d: Vec3, _ kind: LineKind) -> (Vec3, Vec3)? {
        var lo = kind == .line ? -Double.infinity : 0
        var hi = kind.isFinite ? 1 : Double.infinity
        func clip(_ a: Double, _ b: Double) -> Bool {
            if abs(b) < 1e-14 { return a >= 0 }
            if b > 0 { lo = max(lo, -a / b) } else { hi = min(hi, -a / b) }
            return hi > lo
        }
        let w = weight(p), dw = -depth.dot(d) * inverseDistance
        guard clip(w - 1e-6, dw) else { return nil }
        for (axis, half) in [(right, size.width / 2), (up, size.height / 2)] {
            let a = axis.dot(p - view.center) * view.scale, b = axis.dot(d) * view.scale
            guard clip(half * w + a, half * dw + b), clip(half * w - a, half * dw - b) else { return nil }
        }
        // 无穷远端点投影为灭点。
        func endpoint(_ t: Double) -> Vec3 {
            if t.isFinite { return project(p + d * t) }
            return Vec3(size.width / 2 + view.scale * right.dot(d) / dw,
                        size.height / 2 + view.scale * up.dot(d) / dw, depth.dot(d) / dw)
        }
        let a = endpoint(lo), b = endpoint(hi)
        guard a.isFinite, b.isFinite, a.xy.distance(to: b.xy) > 1e-7 else { return nil }
        return (a, b)
    }

    func projectedFace(_ points: [Vec3]) -> [Vec3] {
        guard inverseDistance > 0, var last = points.last else { return points.map(project) }
        var out: [Vec3] = []
        for p in points {
            let a = weight(last) - 1e-6, b = weight(p) - 1e-6
            if (a < 0) != (b < 0) { out.append(project(.lerp(last, p, a / (a - b)))) }
            if b >= 0 { out.append(project(p)) }
            last = p
        }
        return out
    }
}

/// 除法后的 (屏幕 x, 屏幕 y, 深度) 仍保持共面，面深度是屏幕坐标的仿射函数。
struct SpaceOccluder {
    let id: UUID
    let indices: [Int]
    let polygon: [Vec2]
    let origin: Vec3
    let gradient: Vec2
    let left, right, bottom, top: Double

    /// margin 是世界单位的余量：曲面用小四边形代替，贴在曲面上的线、点不能被它自己挡住
    init?(id: UUID, indices: [Int], points: [Vec3], margin: Double = 0, scale: Double = 1) {
        let n = spaceAreaVector(points)
        guard abs(n.z) > 1e-8, let p = points.first else { return nil }
        self.id = id
        self.indices = indices
        gradient = Vec2(-n.x / n.z, -n.y / n.z)
        let slope = gradient.length * scale
        origin = margin > 0 ? Vec3(p.x, p.y, p.z - margin * (1 + slope * slope).squareRoot()) : p
        polygon = points.map(\.xy)
        var l = p.x, r = p.x, b = p.y, t = p.y
        for q in points {
            l = min(l, q.x); r = max(r, q.x)
            b = min(b, q.y); t = max(t, q.y)
        }
        left = l; right = r; bottom = b; top = t
    }

    private func gap(_ p: Vec3) -> Double {
        origin.z - p.z + gradient.dot(p.xy - origin.xy)
    }

    private func contains(_ p: Vec2) -> Bool {
        // 边界也算面内，正视时背面的棱与前面的棱可能重合。
        var inside = false
        var a = polygon[polygon.count - 1]
        for b in polygon {
            let cross = (b - a).cross(p - a)
            if abs(cross) < 1e-7 && (p - a).dot(p - b) <= 1e-7 { return true }
            if (a.y > p.y) != (b.y > p.y), (cross > 0) == (b.y > a.y) { inside.toggle() }
            a = b
        }
        return inside
    }

    func hides(_ p: Vec3) -> Bool {
        p.x >= left && p.x <= right && p.y >= bottom && p.y <= top && gap(p) > 1e-8 && contains(p.xy)
    }

    func intervals(from a: Vec3, to b: Vec3, into result: inout [(Double, Double)]) {
        guard max(a.x, b.x) >= left, min(a.x, b.x) <= right,
              max(a.y, b.y) >= bottom, min(a.y, b.y) <= top else { return }
        let ga = gap(a), gb = gap(b)
        guard max(ga, gb) > 1e-8 else { return }
        let lo = ga < 0 ? ga / (ga - gb) : 0
        let hi = gb < 0 ? ga / (ga - gb) : 1
        let d = b.xy - a.xy
        // 加入每个边界交点；相邻参数之间内外关系恒定，凹多边形可得到多个区间。
        var cuts = [lo, hi]
        var p = polygon[polygon.count - 1]
        for q in polygon {
            let edge = q - p, delta = p - a.xy, det = d.cross(edge)
            if abs(det) > 1e-10 {
                let t = delta.cross(edge) / det, s = delta.cross(d) / det
                if t > lo && t < hi && s >= -geoEpsilon && s <= 1 + geoEpsilon { cuts.append(t) }
            }
            p = q
        }
        cuts.sort()
        for (s, t) in zip(cuts, cuts.dropFirst()) where t - s > geoEpsilon {
            if contains(a.xy + d * ((s + t) / 2)) { result.append((s, t)) }
        }
    }
}
