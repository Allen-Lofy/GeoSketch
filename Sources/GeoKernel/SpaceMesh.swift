import Foundation

/// 平面多边形的有向面积向量。先平移，避免远离原点时大数相减。
func spaceAreaVector(_ points: [Vec3]) -> Vec3 {
    guard points.count >= 3 else { return .zero }
    var sum = Vec3.zero
    for i in 2..<points.count {
        sum = sum + (points[i - 1] - points[0]).cross(points[i] - points[0])
    }
    return sum * 0.5
}

func spaceContains(_ points: [Vec3], _ p: Vec3) -> Bool {
    let n = spaceAreaVector(points).unit, u = n.perpendicular, v = n.cross(u)
    let xy = points.map { Vec2(($0 - p).dot(u), ($0 - p).dot(v)) }
    for i in xy.indices {
        let a = xy[i], b = xy[(i + 1) % xy.count]
        if abs(a.cross(b)) < geoEpsilon && a.dot(b) <= geoEpsilon { return true }
    }
    return GeoMath.polygonContains(xy, .zero)
}

public struct SpaceMesh: Equatable, Sendable {
    public struct Edge: Hashable, Sendable {
        public let a, b: Int
        init(_ i: Int, _ j: Int) { a = min(i, j); b = max(i, j) }
    }

    public enum Surface: Equatable, Sendable {
        case sphere(center: Vec3, radius: Double)
        /// 两底同半径为圆柱，上底半径为零是圆锥。
        case revolution(base: Vec3, axis: Vec3, height: Double, radius: Double, topRadius: Double)
    }

    public let vertices: [Vec3]
    public let faces: [[Int]]
    /// 只收真正的棱和圆周折线，曲面细分线不画。
    public let edges: [Edge]
    public let surface: Surface?
    public let volume: Double
    static let steps = 48

    static func make(_ s: SpaceSolidSpec, at o: Vec3) -> SpaceMesh? {
        // 竖直放的立体：u 是左右（世界 y），v 是纵深（世界 x），和课本画法里“长、宽”的方向一致
        let w = s.axis.unit, v = w.perpendicular, u = w.cross(v)
        let h = s.height, r = s.radius, count = steps
        guard w != .zero, o.isFinite, s.kind == .sphere || h > geoEpsilon,
              s.kind == .cuboid || r > geoEpsilon else { return nil }
        func ring(_ center: Vec3, _ radius: Double, _ n: Int, _ phase: Double = 0) -> [Vec3] {
            (0..<n).map { i in
                let t = 2 * Double.pi * Double(i) / Double(n) + phase
                return center + (u * cos(t) + v * sin(t)) * radius
            }
        }
        switch s.kind {
        case .cuboid, .prism, .pyramid:
            // 沿用二维模板的编号，模板的纵深朝向局部 -y。
            let base: [Vec3]
            if s.kind == .cuboid {
                guard s.width > geoEpsilon, s.depth > geoEpsilon else { return nil }
                let a = u * (s.width / 2), b = v * (s.depth / 2)
                base = [o - a + b, o + a + b, o + a - b, o - a - b]
            } else {
                guard (3...4096).contains(s.sides) else { return nil }
                let phase = Double.pi / 2 + Double.pi / Double(s.sides)
                base = (0..<s.sides).map { i in
                    let t = phase - 2 * Double.pi * Double(i) / Double(s.sides)
                    return o + (u * cos(t) + v * sin(t)) * r
                }
            }
            return extrude(base, by: w * h, apex: s.kind == .pyramid ? o + w * h : nil)
        case .cylinder, .cone, .frustum:
            let t = s.kind == .cone ? 0 : s.kind == .cylinder ? r : s.topRadius
            guard s.kind == .cone || t > geoEpsilon else { return nil }
            let top = o + w * h
            let vertices = ring(o, r, count) + (t == 0 ? [top] : ring(top, t, count))
            var edges: [Edge] = []
            for i in 0..<count {
                let j = (i + 1) % count
                edges.append(Edge(i, j))
                if t > 0 { edges.append(Edge(i + count, j + count)) }
            }
            return SpaceMesh(vertices: vertices, faces: shell(count, pointed: t == 0), edges: edges,
                             surface: .revolution(base: o, axis: w, height: h, radius: r, topRadius: t),
                             volume: .pi * h * (r * r + r * t + t * t) / 3)
        case .sphere:
            var vertices = [o - w * r], faces: [[Int]] = []
            for j in 1..<(count / 2) {
                let angle = 2 * Double.pi * Double(j) / Double(count) - .pi / 2
                let start = vertices.count
                vertices += ring(o + w * (r * sin(angle)), r * cos(angle), count)
                for i in 0..<count {
                    let a = start + i, b = start + (i + 1) % count
                    faces.append(j == 1 ? [0, b, a] : [a - count, b - count, b, a])
                    if j == count / 2 - 1 { faces.append([a, b, vertices.count]) }
                }
            }
            vertices.append(o + w * r)
            return SpaceMesh(vertices: vertices, faces: faces, edges: [], surface: .sphere(center: o, radius: r),
                             volume: 4 * .pi * r * r * r / 3)
        }
    }

    private static func shell(_ n: Int, pointed: Bool) -> [[Int]] {
        var faces = [Array((0..<n).reversed())]
        if !pointed { faces.append(Array(n..<(2 * n))) }
        for i in 0..<n {
            let j = (i + 1) % n
            faces.append(pointed ? [i, j, n] : [i, j, j + n, i + n])
        }
        return faces
    }

    static func extrude(_ base: [Vec3], by offset: Vec3, apex: Vec3? = nil) -> SpaceMesh? {
        guard let p = base.first else { return nil }
        let signed = spaceAreaVector(base).dot(apex.map { $0 - p } ?? offset)
        guard signed.isFinite, abs(signed) > geoEpsilon else { return nil }
        let n = base.count
        let vertices = base + (apex.map { [$0] } ?? base.map { $0 + offset })
        var faces = shell(n, pointed: apex != nil)
        if signed < 0 { faces = faces.map { $0.reversed() } }
        var edges: [Edge] = []
        for i in base.indices {
            let j = (i + 1) % n
            edges.append(Edge(i, j))
            if apex == nil { edges.append(Edge(n + i, n + j)) }
            edges.append(Edge(i, apex == nil ? n + i : n))
        }
        return SpaceMesh(vertices: vertices, faces: faces, edges: edges, surface: nil,
                         volume: abs(signed) / (apex == nil ? 1 : 3))
    }

    func point(on attachment: SpaceAttachment) -> Vec3? {
        // 圆周及曲面上的附着点要回到解析表面，不能落在内接折线或网格面内部。
        func onSurface(_ p: Vec3) -> Vec3 {
            switch surface {
            case .sphere(let center, let r): return center + (p - center).unit * r
            case .revolution(let o, let w, let h, let r, let t):
                let z = (p - o).dot(w), center = o + w * z
                return center + (p - center).unit * (r + (t - r) * z / h)
            case nil: return p
            }
        }
        switch attachment {
        case .edge(let i, let t):
            guard edges.indices.contains(i), (0...1).contains(t) else { return nil }
            return onSurface(.lerp(vertices[edges[i].a], vertices[edges[i].b], t))
        case .face(let i, let u, let v):
            guard faces.indices.contains(i) else { return nil }
            let f = faces[i].map { vertices[$0] }
            let p = f[0] + (f[1] - f[0]) * u + (f[f.count - 1] - f[0]) * v
            guard spaceContains(f, p) else { return nil }
            if case .revolution = surface, f.count == Self.steps { return p }
            return onSurface(p)
        }
    }

    /// 同一棱上的交点用有序下标对作键，恰过顶点时用 (i,i)。逐面连线，保留凹截面的顺序。
    func section(at p: Vec3, normal: Vec3) -> [Vec3]? {
        if case .sphere(let o, let r) = surface {
            let d = (p - o).dot(normal)
            guard abs(d) < r else { return nil }
            let c = o + normal * d, radius = sqrt(r * r - d * d)
            let u = normal.perpendicular, v = normal.cross(u)
            return (0..<Self.steps).map { i in
                let t = 2 * Double.pi * Double(i) / Double(Self.steps)
                return c + (u * cos(t) + v * sin(t)) * radius
            }
        }
        let side = vertices.map { vertex -> Double in
            let d = (vertex - p).dot(normal)
            return abs(d) < geoEpsilon ? 0 : d
        }
        var hits: [Edge: Vec3] = [:], links: [Edge: [Edge]] = [:]
        var start: Edge?
        for face in faces {
            if face.allSatisfy({ side[$0] == 0 }) { return face.map { vertices[$0] } }
            var keys: [Edge] = []
            for i in face.indices {
                let a = face[i], b = face[(i + 1) % face.count]
                if side[a] == 0 {
                    let key = Edge(a, a)
                    hits[key] = vertices[a]
                    keys.append(key)
                } else if side[a] * side[b] < 0 {
                    let key = Edge(a, b)
                    hits[key] = .lerp(vertices[a], vertices[b], side[a] / (side[a] - side[b]))
                    keys.append(key)
                }
            }
            guard keys.count >= 2 else { continue }
            if keys.count > 2 {
                let dir = hits[keys[1]]! - hits[keys[0]]!
                keys.sort { hits[$0]!.dot(dir) < hits[$1]!.dot(dir) }
            }
            for (a, b) in zip(keys, keys.dropFirst()) {
                if keys.count > 2 && !spaceContains(face.map { vertices[$0] }, .lerp(hits[a]!, hits[b]!, 0.5)) { continue }
                if links[a]?.contains(b) == true { continue }
                links[a, default: []].append(b)
                links[b, default: []].append(a)
                if start == nil { start = a }
            }
        }
        guard let first = start, links.count >= 3, links.values.allSatisfy({ $0.count == 2 }) else { return nil }
        var previous: Edge?, current = first, points: [Vec3] = []
        repeat {
            points.append(hits[current]!)
            guard let next = links[current]?.first(where: { $0 != previous }) else { return nil }
            previous = current
            current = next
        } while current != first && points.count < links.count
        // 单个 polygon 无法表示多个不相连的截口。
        return points.count == links.count && spaceAreaVector(points).length > geoEpsilon ? points : nil
    }
}
