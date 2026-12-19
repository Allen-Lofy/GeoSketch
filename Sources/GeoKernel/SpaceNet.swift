import Foundation

public struct SpaceNet: Equatable, Sendable {
    public struct Face: Equatable, Sendable {
        /// 原立体的面号，曲面的侧面用 −1。
        public let index: Int
        public let points: [Vec3]
    }

    public struct Edge: Equatable, Sendable {
        public let points: [Vec3]
        public let fold: Bool
    }

    public struct FlatEdge: Equatable, Sendable {
        public let points: [Vec2]
        public let fold: Bool
    }

    public struct Pattern: Equatable, Sendable {
        public let id: Int
        public let name: String
    }

    public let faces: [Face]
    public let edges: [Edge]
    public let flatFaces: [[Vec2]]
    public let flatEdges: [FlatEdge]

    // 每对面保留一条公共棱，父面先于子面。0、1 为两底，2…5 绕底面一周。
    private typealias Link = (parent: Int, child: Int)
    private static let boxes: [[Link]] = [
        [(0, 2), (0, 3), (0, 4), (0, 5), (2, 1)],
        [(0, 2), (0, 3), (0, 4), (2, 1), (2, 5)],
        [(0, 2), (0, 3), (0, 4), (2, 1), (4, 5)],
        [(0, 2), (0, 3), (0, 4), (2, 1), (1, 5)],
        [(0, 2), (0, 3), (0, 4), (3, 1), (1, 5)],
        [(0, 2), (0, 3), (2, 1), (1, 4), (4, 5)],
        [(0, 2), (0, 3), (0, 4), (2, 5), (3, 1)],
        [(0, 2), (0, 3), (0, 4), (2, 5), (5, 1)],
        [(0, 2), (0, 3), (2, 1), (3, 4), (1, 5)],
        [(0, 2), (0, 3), (2, 5), (3, 4), (5, 1)],
        [(0, 2), (0, 3), (2, 1), (3, 4), (4, 5)]
    ]

    private enum Kind {
        case box, prism(Int), pyramid(Int), round
    }

    private static func kind(_ mesh: SpaceMesh) -> Kind? {
        switch mesh.surface {
        case .sphere: return nil
        case .revolution: return .round
        case nil: break
        }
        guard let n = mesh.faces.first?.count, n >= 3 else { return nil }
        let p = mesh.vertices
        if p.count == n + 1, mesh.faces.count == n + 1 { return .pyramid(n) }
        guard p.count == 2 * n, mesh.faces.count == n + 2 else { return nil }
        if n == 4 {
            let a = (p[1] - p[0]).unit, b = (p[3] - p[0]).unit, c = (p[4] - p[0]).unit
            if abs(a.dot(b)) + abs(b.dot(c)) + abs(c.dot(a)) < geoEpsilon,
               (p[2] - p[1] - (p[3] - p[0])).length < geoEpsilon { return .box }
        }
        return .prism(n)
    }

    public static func patterns(for mesh: SpaceMesh) -> [Pattern] {
        let names: [String]
        switch kind(mesh) {
        case .box:
            names = (1...6).map { "一四一型 \($0)" } + (1...3).map { "二三一型 \($0)" } + ["二二二型", "三三型"]
        case .prism(let n): names = (1...n).map { "侧面连成一排，底面接在第 \($0) 个侧面上下" }
        case .pyramid: names = ["星形", "扇形"]
        case .round: names = ["沿母线剪开"]
        case nil: return []
        }
        let choices = names.enumerated().map { Pattern(id: $0.offset, name: $0.element) }
        guard needsCheck(mesh) else { return choices }
        return choices.filter { unfold(mesh, pattern: $0.id, amount: 1) != nil }
    }

    private struct Sheet {
        var faces: [Face] = []
        var edges: [Edge] = []
    }

    public static func unfold(_ mesh: SpaceMesh, pattern: Int, amount: Double) -> SpaceNet? {
        guard amount.isFinite, pattern >= 0, let kind = kind(mesh) else { return nil }
        let a = max(0, min(1, amount))
        let current, flat: Sheet
        let normal: Vec3
        if case .revolution(let o, let w, let h, let r, let t) = mesh.surface {
            guard pattern == 0 else { return nil }
            normal = w
            flat = round(o, w, h, r, t, 1)
            current = a == 1 ? flat : round(o, w, h, r, t, a)
        } else {
            var links: [Link] = []
            switch kind {
            case .box:
                guard boxes.indices.contains(pattern) else { return nil }
                links = boxes[pattern]
            case .prism(let n):
                guard pattern < n else { return nil }
                let root = 2 + pattern
                links = [(0, root), (root, 1)]
                for i in (2..<root).reversed() { links.append((i + 1, i)) }
                for i in (root + 1)..<(n + 2) { links.append((i - 1, i)) }
            case .pyramid(let n):
                guard pattern < 2 else { return nil }
                for i in 1...n { links.append((pattern == 0 ? 0 : i - 1, i)) }
            case .round: return nil
            }
            let normals = mesh.faces.map { f in spaceAreaVector(f.map { mesh.vertices[$0] }).unit }
            normal = normals[0] * -1
            flat = polyhedron(mesh, links, normals, 1)
            current = a == 1 ? flat : polyhedron(mesh, links, normals, a)
        }
        // 从底面上方看，竖直放置时与三视图的俯视方向一致。
        let down = normal.perpendicular, right = normal.cross(down)
        func xy(_ p: Vec3) -> Vec2 { Vec2(p.dot(right), -p.dot(down)) }
        let polygons = flat.faces.map { $0.points.map(xy) }
        if needsCheck(mesh), overlaps(polygons) { return nil }
        return SpaceNet(faces: current.faces, edges: current.edges, flatFaces: polygons,
                        flatEdges: flat.edges.map { FlatEdge(points: $0.points.map(xy), fold: $0.fold) })
    }

    /// 正棱锥、凸底直棱柱的上述剪法不会重叠。自选底面、斜棱和偏离中心的顶点要另查。
    private static func needsCheck(_ mesh: SpaceMesh) -> Bool {
        guard mesh.surface == nil, let f = mesh.faces.first else { return false }
        let p = f.map { mesh.vertices[$0] }, n = spaceAreaVector(p).unit
        for i in p.indices {
            let a = p[i], b = p[(i + 1) % p.count], c = p[(i + 2) % p.count]
            if (b - a).cross(c - b).dot(n) <= 0 { return true }
        }
        if mesh.vertices.count == 2 * p.count {
            return (mesh.vertices[p.count] - mesh.vertices[0]).unit.cross(n).length > geoEpsilon
        }
        let apex = mesh.vertices[p.count], side = (p[1] - p[0]).length, edge = (apex - p[0]).length
        return p.indices.contains { i in
            abs((p[i] - apex).length - edge) > geoEpsilon ||
            abs((p[i] - p[(i + 1) % p.count]).length - side) > geoEpsilon
        }
    }

    /// 展平后各面绕向一致。沿每条边检查另一面的内部，反向贴合的公共边不算重叠。
    private static func overlaps(_ faces: [[Vec2]]) -> Bool {
        func enters(_ a: [Vec2], _ b: [Vec2]) -> Bool {
            for i in a.indices {
                let p = a[i], d = a[(i + 1) % a.count] - p
                var cuts = [0.0, 1.0]
                for j in b.indices {
                    let q = b[j], e = b[(j + 1) % b.count] - q
                    let det = d.cross(e)
                    if abs(det) <= geoEpsilon * d.length * e.length {
                        if abs(d.cross(q - p)) > geoEpsilon * d.length { continue }
                        let s = (q - p).dot(d) / d.lengthSquared, t = (q + e - p).dot(d) / d.lengthSquared
                        if min(1, max(s, t)) - max(0, min(s, t)) > geoEpsilon {
                            if s < t { return true }
                            cuts += [max(0, t), min(1, s)]
                        }
                    } else {
                        let s = (q - p).cross(e) / det, t = (q - p).cross(d) / det
                        if s > 0 && s < 1 && t >= -geoEpsilon && t <= 1 + geoEpsilon { cuts.append(s) }
                    }
                }
                cuts.sort()
                for (s, t) in zip(cuts, cuts.dropFirst()) where t - s > geoEpsilon {
                    let x = p + d * ((s + t) / 2)
                    if GeoMath.polygonContains(b, x), !b.indices.contains(where: { j in
                        let u = b[j] - x, v = b[(j + 1) % b.count] - x
                        return abs(u.cross(v)) < geoEpsilon * (u - v).length && u.dot(v) <= geoEpsilon
                    }) { return true }
                }
            }
            return false
        }
        for (i, a) in faces.enumerated() {
            for b in faces.prefix(i) where enters(a, b) || enters(b, a) { return true }
        }
        return false
    }

    private static func polyhedron(_ mesh: SpaceMesh, _ links: [Link], _ normals: [Vec3], _ amount: Double) -> Sheet {
        let fs = mesh.faces, p = mesh.vertices
        var sheet = Sheet()
        sheet.faces = fs.enumerated().map { i, f in Face(index: i, points: f.map { p[$0] }) }
        var folds = Set<SpaceMesh.Edge>()
        // 局部坐标系的第一轴沿铰链，第三轴为面法向。子面的法向绕已移动的铰链转剩余的折角。
        var moved = normals
        for (parent, child) in links {
            let f = fs[parent], g = fs[child]
            let common = g.filter { f.contains($0) }
            let i = common[0], j = common[1]
            folds.insert(.init(i, j))
            if amount == 0 { continue }
            let u = (p[j] - p[i]).unit, v = normals[child].cross(u)
            let angle = atan2(u.dot(normals[parent].cross(normals[child])), normals[parent].dot(normals[child]))
            let t = angle * (1 - amount)
            let q = sheet.faces[parent].points, start = q[f.firstIndex(of: i)!], end = q[f.firstIndex(of: j)!]
            let x = (end - start).unit
            moved[child] = moved[parent] * cos(t) + x.cross(moved[parent]) * sin(t)
            let y = moved[child].cross(x)
            let points = g.map { k -> Vec3 in
                if k == i { return start }
                if k == j { return end }
                let d = p[k] - p[i]
                return start + x * d.dot(u) + y * d.dot(v)
            }
            sheet.faces[child] = Face(index: child, points: points)
        }
        // 折痕只收一次，剪开的一条棱在两片纸上各留一条边。
        for (i, f) in fs.enumerated() {
            let points = sheet.faces[i].points
            for j in f.indices {
                let k = (j + 1) % f.count, fold = folds.contains(.init(f[j], f[k]))
                if fold && f[j] > f[k] { continue }
                sheet.edges.append(Edge(points: [points[j], points[k]], fold: fold))
            }
        }
        return sheet
    }

    /// 以未剪开的中间母线为基准，逐渐放倒并减小曲率。两底各在弧中点与侧面相切。
    private static func round(_ o: Vec3, _ w: Vec3, _ h: Double, _ r: Double, _ t: Double, _ a: Double) -> Sheet {
        let n = SpaceMesh.steps, v = w.perpendicular, u = w.cross(v)
        let l = hypot(h, t - r), angle = atan2(h, t - r) * (1 - a)
        let g = u * cos(angle) + w * sin(angle)
        let start = o + u * r, end = start + g * l
        // 弧的半径放大到原来的 1/k，圆心角缩为 k 倍。径向在母线上的投影
        // 为 (t-r)/(kl)，因而每一对同参数点的距离都是 l。
        let delta = t - r, rise = h * (1 - a), d = hypot(delta, rise), k = d / l
        let radial = d == 0 ? Vec3.zero : g * (delta / d) + g.cross(v) * (rise / d)
        func theta(_ i: Int) -> Double { 2 * .pi * Double(i - n / 2) / Double(n) }
        func arc(_ center: Vec3, _ radius: Double) -> [Vec3] {
            (0...n).map { i in
                let s = theta(i)
                if k == 0 { return center + v * (radius * s) }
                let half = sin(k * s / 2)
                return center + (v * sin(k * s) - radial * (2 * half * half)) * (radius / k)
            }
        }
        var sheet = Sheet()
        func cap(_ index: Int, _ contact: Vec3, _ radius: Double, _ direction: Vec3) {
            let points = (0..<n).map { i -> Vec3 in
                let s = 2 * Double.pi * Double(index == 0 ? n - 1 - i : i) / Double(n)
                return contact + (direction * (cos(s) - 1) + v * sin(s)) * radius
            }
            sheet.faces.append(Face(index: index, points: points))
            sheet.edges.append(Edge(points: points + [points[0]], fold: false))
        }
        cap(0, start, r, u)
        if t > 0 { cap(1, end, t, u * cos(.pi * a) - w * sin(.pi * a)) }
        let lower = arc(start, r), upper = t == 0 ? [end] : arc(end, t)
        sheet.faces.append(Face(index: -1, points: lower + upper.reversed()))
        sheet.edges.append(Edge(points: lower, fold: false))
        if t > 0 { sheet.edges.append(Edge(points: upper, fold: false)) }
        for i in [0, n] { sheet.edges.append(Edge(points: [lower[i], upper[t == 0 ? 0 : i]], fold: false)) }
        return sheet
    }
}
