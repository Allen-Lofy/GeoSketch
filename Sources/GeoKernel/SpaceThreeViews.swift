import Foundation

public struct SpaceThreeViews: Equatable, Sendable {
    public enum Side: Int, CaseIterable, Sendable { case front, left, top }
    public enum Shape: Equatable, Sendable {
        case segment(Vec2, Vec2)
        case circle(center: Vec2, radius: Double)
        case polyline([Vec2])
    }
    public struct Line: Equatable, Sendable {
        public let shape: Shape
        public let visible: Bool
    }
    public struct Point: Equatable, Sendable {
        public let names: [String]
        public let at: Vec2
    }
    public struct View: Equatable, Sendable {
        public let side: Side
        public let lines: [Line]
        public let lo, hi: Vec2
        /// 同一处的点按从前到后的顺序合写。
        public let points: [Point]
    }
    public let views: [View]
    public let width, depth, height: Double

    public static func make(_ scene: SpaceScene, _ geometry: [UUID: SpaceGeometry],
                            solids ids: Set<UUID> = [], gap: Double? = nil) -> SpaceThreeViews? {
        var dots: [(String, Vec3)] = []
        for o in scene.objects where !o.hidden {
            if case .point(let p) = geometry[o.id], !o.name.isEmpty { dots.append((o.name, p)) }
        }
        var bodies: [(UUID, SpaceMesh)] = []
        for o in scene.objects {
            guard ids.isEmpty ? !o.hidden && !o.definition.isAuxiliarySolid : ids.contains(o.id),
                  case .solid(let mesh) = geometry[o.id] else { continue }
            if let surface = mesh.surface, bodies.contains(where: { $0.1.surface == surface }) { continue }
            bodies.append((o.id, mesh))
        }
        guard !bodies.isEmpty else { return nil }

        // 圆周取解析极值，避免倾斜时网格的采样误差改变外框。
        func extent(_ axis: Vec3) -> (Double, Double) {
            var lo = Double.infinity, hi = -Double.infinity
            func add(_ p: Vec3, _ radius: Double) {
                lo = min(lo, p.dot(axis) - radius)
                hi = max(hi, p.dot(axis) + radius)
            }
            for (_, mesh) in bodies {
                switch mesh.surface {
                case .sphere(let c, let r): add(c, r)
                case .revolution(let o, let w, let h, let r, let t):
                    let k = w.cross(axis).length
                    add(o, k * r); add(o + w * h, k * t)
                case nil: for p in mesh.vertices { add(p, 0) }
                }
            }
            return (lo, hi - lo)
        }
        let (x, d) = extent(.unitX), (y, b) = extent(.unitY), (z, h) = extent(.unitZ)
        let span = max(b, d, h)
        guard span > 0, span.isFinite else { return nil }
        let space = gap ?? span * 0.25
        func view(_ side: Side, _ lo: Vec2, _ size: Vec2, _ eye: Vec3) -> View {
            let projection = Projection(side: side, origin: Vec3(x, y, z), eye: eye,
                                        offset: lo + (side == .top ? Vec2(0, d) : .zero), scale: 1000 / span)
            return projection.draw(bodies, dots, lo, lo + size)
        }
        let views = [view(.front, .zero, Vec2(b, h), .unitX),
                     view(.left, Vec2(b + space, 0), Vec2(d, h), Vec3(0, -1, 0)),
                     view(.top, Vec2(0, -space - d), Vec2(b, d), .unitZ)]
        return SpaceThreeViews(views: views, width: b, depth: d, height: h)
    }

    private struct Projection {
        let side: Side
        let origin, eye: Vec3
        let offset: Vec2
        let scale: Double

        func project(_ point: Vec3) -> Vec3 {
            let p = (point - origin) * scale
            switch side {
            case .front: return Vec3(p.y, p.z, p.x)
            case .left: return Vec3(p.x, p.z, -p.y)
            case .top: return Vec3(p.y, -p.x, p.z)
            }
        }

        func position(_ q: Vec2) -> Vec2 { q / scale + offset }

        func draw(_ bodies: [(UUID, SpaceMesh)], _ dots: [(String, Vec3)], _ lo: Vec2, _ hi: Vec2) -> View {
            var masks: [SpaceOccluder] = [], curved: [(UUID, RoundMask)] = []
            for (id, mesh) in bodies {
                if let surface = mesh.surface {
                    curved.append((id, RoundMask(surface, eye)))
                } else {
                    for f in mesh.faces {
                        if let mask = SpaceOccluder(id: id, indices: f, points: f.map { project(mesh.vertices[$0]) }) {
                            masks.append(mask)
                        }
                    }
                }
            }
            var groups: [Straight] = [], rings: [Ring] = []
            func segment(_ a: Vec3, _ b: Vec3, _ id: UUID, _ edge: SpaceMesh.Edge? = nil) {
                let p = project(a), q = project(b), delta = q.xy - p.xy
                guard delta.length > 1e-7 else { return }
                var hidden: [(Double, Double)] = []
                for m in masks {
                    if m.id == id, let edge, m.indices.contains(edge.a), m.indices.contains(edge.b) { continue }
                    m.intervals(from: p, to: q, into: &hidden)
                }
                for (other, m) in curved where other != id { m.intervals(a, b, &hidden) }
                let i = groups.firstIndex { $0.contains(p.xy, q.xy) } ?? groups.count
                if i == groups.count { groups.append(Straight(origin: p.xy, axis: delta.normalized)) }
                groups[i].add(p.xy, q.xy, hidden)
            }
            func ring(_ c: Vec3, _ normal: Vec3, _ r: Double, _ id: UUID, _ cap: Bool) {
                guard r > 0 else { return }
                let k = normal.dot(eye)
                if abs(k) < 1e-12 {
                    let v = eye.cross(normal).unit * r
                    segment(c - v, c + v, id)
                    return
                }
                let circle = normal.cross(eye).length < 1e-12
                let n = circle ? eye : (k > 0 ? normal : normal * -1)
                let center = project(c).xy, radius = r * scale
                let index = rings.firstIndex {
                    ($0.center - center).length < 1e-7 && abs($0.radius - radius) < 1e-7 && ($0.normal - n).length < 1e-10
                } ?? rings.count
                if index == rings.count {
                    rings.append(Ring(center: center, radius: radius, normal: n, circle: circle))
                }
                rings[index].sources.append((id, c, cap))
            }
            let view = SpaceView(preset: side == .front ? .front : side == .left ? .side : .top)
            for (id, mesh) in bodies {
                switch mesh.surface {
                case nil:
                    for e in mesh.edges { segment(mesh.vertices[e.a], mesh.vertices[e.b], id, e) }
                case .sphere(let c, let r): ring(c, eye, r, id, false)
                case .revolution(let o, let w, let h, let r, let t):
                    ring(o, w, r, id, true)
                    ring(o + w * h, w, t, id, true)
                    for case .generator(let a, let b) in mesh.surface!.contours(in: view) { segment(a, b, id) }
                }
            }
            var lines: [Line] = []
            for group in groups { group.emit(position, &lines) }
            for ring in rings {
                ring.emit(self, &lines) { id, p, cap in
                    let q = project(p)
                    return !masks.contains { $0.hides(q) } &&
                           !curved.contains { ($0.0 != id || cap) && $0.1.hides(p) }
                }
            }
            var points: [Point] = []
            for (name, p) in dots.sorted(by: { $0.1.dot(eye) > $1.1.dot(eye) }) {
                let q = position(project(p).xy)
                if let i = points.firstIndex(where: { ($0.at - q).length * scale < 1e-7 }) {
                    points[i] = Point(names: points[i].names + [name], at: points[i].at)
                } else { points.append(Point(names: [name], at: q)) }
            }
            return View(side: side, lines: lines, lo: lo, hi: hi, points: points)
        }
    }

    /// 同一直线上的所有端点一起扫描，实线覆盖虚线，虚实不变时不截断。
    private struct Straight {
        let origin, axis: Vec2
        var events: [(at: Double, total: Int, shown: Int)] = []

        func contains(_ p: Vec2, _ q: Vec2) -> Bool {
            abs((p - origin).cross(axis)) < 1e-7 && abs((q - origin).cross(axis)) < 1e-7
        }

        mutating func add(_ p: Vec2, _ q: Vec2, _ hidden: [(Double, Double)]) {
            let a = (p - origin).dot(axis), b = (q - origin).dot(axis)
            events += [(min(a, b), 1, 1), (max(a, b), -1, -1)]
            var end = 0.0
            for (s, t) in hidden.sorted(by: { $0.0 < $1.0 }) where t > end {
                let x = a + (b - a) * max(end, s), y = a + (b - a) * t
                events += [(min(x, y), 0, -1), (max(x, y), 0, 1)]
                end = t
            }
        }

        func emit(_ position: (Vec2) -> Vec2, _ lines: inout [Line]) {
            let sorted = events.sorted { $0.at < $1.at }
            var total = 0, shown = 0, i = 0
            var start = 0.0
            while i < sorted.count {
                let x = sorted[i].at, old = total > 0, visible = shown > 0
                repeat {
                    total += sorted[i].total
                    shown += sorted[i].shown
                    i += 1
                } while i < sorted.count && sorted[i].at - x < 1e-7
                if old != (total > 0) || visible != (shown > 0) {
                    if old {
                        let a = position(origin + axis * start), b = position(origin + axis * x)
                        lines.append(Line(shape: .segment(a, b), visible: visible))
                    }
                    start = x
                }
            }
        }
    }

    private struct Ring {
        let center: Vec2
        let radius: Double
        let normal: Vec3
        let circle: Bool
        var sources: [(id: UUID, center: Vec3, cap: Bool)] = []

        func emit(_ projection: Projection, _ lines: inout [Line], _ shown: (UUID, Vec3, Bool) -> Bool) {
            let u = normal.perpendicular, v = normal.cross(u), n = SpacePlan.roundSteps
            func radial(_ i: Double) -> Vec3 {
                let t = i * 2 * .pi / Double(n)
                return (u * cos(t) + v * sin(t)) * (radius / projection.scale)
            }
            func visible(_ i: Double) -> Bool {
                let d = radial(i)
                return sources.contains { shown($0.id, $0.center + d, $0.cap) }
            }
            let flags = (0..<n).map { visible(Double($0) + 0.5) }
            let split = flags.indices.first { flags[$0] != flags[($0 + n - 1) % n] }
            if split == nil && circle {
                let shape = Shape.circle(center: projection.position(center), radius: radius / projection.scale)
                lines.append(Line(shape: shape, visible: flags[0]))
                return
            }
            // 交界点在圆周上二分，避免虚实分界与遮挡物的边缘错开。
            let points = flags.indices.map { i -> Vec2 in
                var t = Double(i)
                if flags[i] != flags[(i + n - 1) % n] {
                    var lo = t - 0.5, hi = t + 0.5
                    for _ in 0..<30 {
                        if visible(t) == flags[i] { hi = t } else { lo = t }
                        t = (lo + hi) / 2
                    }
                }
                return projection.position(projection.project(sources[0].center + radial(t)).xy)
            }
            let start = split ?? 0
            var part = [points[start]]
            for i in start..<(start + n) {
                let j = (i + 1) % n
                part.append(points[j])
                if flags[i % n] != flags[j] || j == start {
                    lines.append(Line(shape: .polyline(part), visible: flags[i % n]))
                    part = [points[j]]
                }
            }
        }
    }

    /// 从棱上的点向观察者发射射线。球和旋转体都可写成 a·s² + 2b·s + c ≤ 0，
    /// 旋转体再用两底限制射线参数 s。这样遮挡端点不受内接多边形影响。
    private struct RoundMask {
        let o, w, eye: Vec3
        let h, r, slope, axial, a: Double

        init(_ surface: SpaceMesh.Surface, _ eye: Vec3) {
            self.eye = eye
            switch surface {
            case .sphere(let center, let radius):
                o = center; w = .zero; h = 0; r = radius; slope = 0
            case .revolution(let base, let axis, let height, let radius, let top):
                o = base; w = axis; h = height; r = radius; slope = (top - radius) / height
            }
            axial = eye.dot(w)
            a = 1 - axial * axial * (1 + slope * slope)
        }

        func coefficients(_ p: Vec3) -> (b: Double, c: Double) {
            let d = p - o, z = d.dot(w), radius = r + z * slope
            let v = d - w * z
            return (v.dot(eye) - radius * slope * axial, v.dot(v) - radius * radius)
        }

        func hides(_ p: Vec3) -> Bool {
            let z = (p - o).dot(w), eps = max(r, h) * 1e-9
            var lo = eps, hi = Double.infinity
            if abs(axial) > 1e-12 {
                let s = -z / axial, t = (h - z) / axial
                lo = max(lo, min(s, t)); hi = max(s, t)
                if hi < lo { return false }
            } else if z < -eps || z > h + eps { return false }
            let (b, c) = coefficients(p)
            // 射线从轮廓切点向外走，舍入误差不能让切点被自身遮住。
            if a > 0, b >= -eps, c >= -eps * max(r, h) * 1e-4 { return false }
            func value(_ s: Double) -> Double { (a * s + 2 * b) * s + c }
            if a > 0 { return value(min(hi, max(lo, -b / a))) <= eps * eps }
            return min(value(lo), value(hi)) <= eps * eps
        }

        func intervals(_ p: Vec3, _ q: Vec3, _ result: inout [(Double, Double)]) {
            var cuts = [0.0, 1.0]
            func add(_ t: Double) { if t > 0 && t < 1 { cuts.append(t) } }
            // 沿棱的二次式由两端和中点还原。虚实只会在穿过曲面、轮廓或底面时改变。
            func roots(_ f: (Vec3) -> Double) {
                let c = f(p), end = f(q), a = 2 * (end + c - 2 * f((p + q) * 0.5))
                let b = end - c - a
                if abs(a) <= 1e-13 * abs(b) { if b != 0 { add(-c / b) }; return }
                let disc = b * b - 4 * a * c
                if disc >= 0 {
                    add((-b + sqrt(disc)) / (2 * a))
                    add((-b - sqrt(disc)) / (2 * a))
                }
            }
            roots { coefficients($0).c }
            roots { let (b, c) = coefficients($0); return b * b - a * c }
            if h > 0 {
                for z in [0.0, h] {
                    roots { ($0 - o).dot(w) - z }
                    if abs(axial) > 1e-12 {
                        roots { coefficients($0 + eye * ((z - ($0 - o).dot(w)) / axial)).c }
                    }
                }
            }
            cuts.sort()
            for (s, t) in zip(cuts, cuts.dropFirst()) where t > s {
                if hides(.lerp(p, q, (s + t) / 2)) { result.append((s, t)) }
            }
        }
    }
}
