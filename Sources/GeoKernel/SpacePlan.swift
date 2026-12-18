import Foundation

/// 一帧的屏幕几何。保留隐藏段供命中使用，显示时由 axes.dashHidden 决定虚线或省略。
public struct SpacePlan: Sendable {
    public enum Source: Equatable, Sendable {
        case line
        case edge(SpaceMesh.Edge)
        case boundary(Int)
        case contour
        /// 球的赤道：课本画法，朝前的半圈实线、背后的半圈虚线。back 为 true 的是背后那半圈的一小段
        case equator(back: Bool)
        case axis(Int)
        /// 空间的角：作角添的辅助线、角标记（标记总是实线）
        case helper
        case mark
    }
    public struct Segment: Sendable {
        public let a, b: CGPoint
        public let visible: Bool
    }
    public struct Line: Sendable {
        /// 坐标轴没有对象编号。
        public let id: UUID?
        public let source: Source
        public let segments: [Segment]
    }
    public struct Face: Sendable {
        public let id: UUID
        public let index: Int
        public let points: [CGPoint]
        public let depth: Double
    }
    public struct Point: Sendable {
        public let id: UUID
        public let position: CGPoint
        public let depth: Double
        public let visible: Bool
    }
    /// 向量或自定义坐标系的箭头（含可选轴名 x / y / z）
    public struct Arrow: Sendable {
        public let id: UUID?
        public let tip: CGPoint
        public let direction: Vec2
        public let label: String?
    }
    public private(set) var lines: [Line] = []
    public private(set) var faces: [Face] = []
    public private(set) var points: [Point] = []
    public private(set) var arrows: [Arrow] = []
    /// 手动位置的标注已计入 label.offset；自动避让的是锚点，由 SpaceRenderer.labelOrigins 安排。
    public private(set) var labels: [UUID: CGPoint] = [:]
    public private(set) var axes = SpaceAxesRange()

    /// 把这些对象的线裁到 lo、hi 为对角的框里（直线、射线放进二维画板时只画到图的边上）
    public mutating func clip(_ ids: Set<UUID>, lo: Vec2, hi: Vec2) {
        lines = lines.map { line in
            guard let id = line.id, ids.contains(id) else { return line }
            return Line(id: line.id, source: line.source, segments: line.segments.compactMap { s in
                var t0 = 0.0, t1 = 1.0
                let dx = s.b.x - s.a.x, dy = s.b.y - s.a.y
                for (p, q) in [(-dx, s.a.x - lo.x), (dx, hi.x - s.a.x), (-dy, s.a.y - lo.y), (dy, hi.y - s.a.y)] {
                    if abs(p) < 1e-12 { if q < 0 { return nil } }
                    else if p < 0 { t0 = Swift.max(t0, q / p) } else { t1 = Swift.min(t1, q / p) }
                }
                guard t1 > t0 else { return nil }
                func at(_ t: Double) -> CGPoint { CGPoint(x: s.a.x + dx * t, y: s.a.y + dy * t) }
                return Segment(a: at(t0), b: at(t1), visible: s.visible)
            })
        }
    }

    public static func build(_ scene: SpaceScene, _ geometry: [UUID: SpaceGeometry],
                             _ view: SpaceView, _ size: CGSize, axes: SpaceAxesRange? = nil) -> SpacePlan {
        let camera = SpaceCamera(view, size)
        var plan = SpacePlan()
        plan.axes = axes ?? scene.axesRange(geometry)
        var masks: [SpaceOccluder] = []
        var strokes: [(UUID?, Source, Vec3, Vec3)] = []
        var dots: [(UUID, Vec3)] = []

        var onAxes: [[(Double, Double)]] = [[], [], []]
        func stroke(_ id: UUID?, _ source: Source, _ p: Vec3, _ d: Vec3, _ kind: LineKind = .segment) {
            if id != nil, kind.isFinite, source != .contour, source != .mark, d.length > geoEpsilon {
                for (i, u) in [Vec3.unitX, .unitY, .unitZ].enumerated()
                where p.cross(u).length < 1e-9 && d.cross(u).length < 1e-9 * d.length {
                    let s = p.dot(u), t = s + d.dot(u)
                    onAxes[i].append((Swift.min(s, t), Swift.max(s, t)))
                }
            }
            if let (a, b) = camera.clipped(p, d, kind) { strokes.append((id, source, a, b)) }
        }
        func face(_ id: UUID, _ index: Int, _ indices: [Int], _ points: [Vec3], opaque: Bool) {
            let projected = camera.projectedFace(points)
            guard projected.count >= 3, abs(spaceAreaVector(projected).z) > 1e-8 else { return }
            let depth = projected.reduce(0.0) { $0 + $1.z } / Double(projected.count)
            plan.faces.append(Face(id: id, index: index, points: projected.map(\.screen), depth: depth))
            if opaque, let mask = SpaceOccluder(id: id, indices: indices, points: projected) { masks.append(mask) }
        }
        func patch(_ o: SpaceObject, _ pts: [Vec3], opaque: Bool = false) {
            face(o.id, 0, [], pts, opaque: opaque || o.style.fillOpacity >= 0.99)
            for i in pts.indices {
                stroke(o.id, .boundary(i), pts[i], pts[(i + 1) % pts.count] - pts[i])
            }
        }
        func label(_ o: SpaceObject, _ q: CGPoint) {
            if o.label.visible {
                plan.labels[o.id] = o.label.auto ? q : CGPoint(x: q.x + o.label.offset.x, y: q.y + o.label.offset.y)
            }
        }
        func onSegment(_ p: Vec3, _ s: (Vec3, Vec3)) -> Bool {
            abs((p - s.0).length + (p - s.1).length - (s.1 - s.0).length) < 1e-6
        }
        // 图里已有的线段：作角的辅助线和坐标系的轴与它们重合时不重复画
        var drawn: [(Vec3, Vec3)] = [], rights: [Vec3] = []
        if scene.objects.contains(where: { $0.definition.kind == .angle || $0.definition.kind == .axes }) {
            for o in scene.objects where !o.hidden {
                switch geometry[o.id] ?? .undefined {
                case .line(let p, let d, let k) where k.isFinite:
                    drawn.append((p, p + d))
                case .angle(let k) where k.value == 90:
                    rights.append(k.vertex)
                case .solid(let m):
                    drawn += m.edges.map { (m.vertices[$0.a], m.vertices[$0.b]) }
                case .polygon(let pts) where pts.count >= 2:
                    for i in pts.indices { drawn.append((pts[i], pts[(i + 1) % pts.count])) }
                case .plane:
                    if case .planePatch(let s) = o.definition {
                        let c = s.corners
                        for i in c.indices { drawn.append((c[i], c[(i + 1) % c.count])) }
                    }
                default: break
                }
            }
        }
        for o in scene.objects where !o.hidden {
            let id = o.id, anchor: Vec3
            if case .text(let x, let y) = o.definition { label(o, CGPoint(x: x, y: y)); continue }
            if case .slider(_, _, _, _, let x, let y) = o.definition { label(o, CGPoint(x: x, y: y)); continue }
            switch geometry[id] ?? .undefined {
            case .undefined: continue
            case .point(let p):
                guard camera.weight(p) >= 1e-6 else { continue }
                dots.append((id, camera.project(p)))
                anchor = p
            case .line(let p, let d, let kind):
                stroke(id, .line, p, d, kind)
                if kind == .vector {
                    let tip3 = p + d
                    if camera.weight(tip3) >= 1e-6 {
                        let tip = camera.project(tip3).screen
                        let back3 = p + d * 0.9
                        let ref = camera.weight(back3) >= 1e-6 ? camera.project(back3).screen : camera.project(p).screen
                        let dir = Vec2(tip.x - ref.x, tip.y - ref.y)
                        if dir.length > 1e-3 {
                            plan.arrows.append(Arrow(id: id, tip: tip, direction: dir.normalized, label: nil))
                        }
                    }
                }
                anchor = p + d * 0.5
            case .plane(let p, _, _, _):
                if case .planePatch(let s) = o.definition {
                    // 课本画法：直线穿过平面 α，被平面挡住的一段画虚线
                    patch(o, s.corners, opaque: true)
                    // 名字写在屏幕左下的那个角里面
                    anchor = s.corners.min { a, b in
                        let x = camera.project(a), y = camera.project(b)
                        return x.x + x.y * 1.5 < y.x + y.y * 1.5
                    } ?? p
                    if o.label.visible, camera.weight(anchor) >= 1e-6 { label(o, camera.project(anchor).screen) }
                    continue
                }
                let c = scene.outline(of: o, geometry)
                patch(o, c)
                anchor = c.reduce(.zero, +) * (1 / Double(c.count))
            case .polygon(let pts):
                guard !pts.isEmpty else { continue }
                patch(o, pts)
                anchor = pts.reduce(.zero, +) * (1 / Double(pts.count))
            case .angle(let k):
                // 标记大小按屏幕算，但不超过辅助线的一半
                let arm = k.helpers.map { ($0.b - $0.a).length }.min() ?? .infinity
                let unit = camera.weight(k.vertex) / view.scale
                let mark = k.mark(radius: Swift.min((k.value < 25 ? 38 : 26) * unit, arm * 0.6))
                if k.value != 90 { face(id, 0, [], [k.vertex] + mark, opaque: false) }
                for h in k.helpers where !drawn.contains(where: { onSegment(h.a, $0) && onSegment(h.b, $0) }) {
                    stroke(id, .helper, h.a, h.b - h.a)
                }
                for (a, b) in zip(mark, mark.dropFirst()) { stroke(id, .mark, a, b - a) }
                // 垂足处已经标过直角就不再标
                if let r = k.right, !rights.contains(where: { ($0 - r.corner).length < 1e-6 }) {
                    let s = 9 * unit, c = [r.corner + r.u * s, r.corner + (r.u + r.v) * s, r.corner + r.v * s]
                    stroke(id, .mark, c[0], c[1] - c[0])
                    stroke(id, .mark, c[1], c[2] - c[1])
                }
                anchor = k.vertex + k.bisector * ((mark.first.map { ($0 - k.vertex).length } ?? 0) * (k.value == 90 ? 1.5 : 1))
            case .frame(let f):
                let axisNames = ["x", "y", "z"]
                for i in 0..<3 {
                    let u = f.axisVector(i), len = f.axisLength(i)
                    // 与图形的棱、线段重合的那一段不重复画两遍
                    var covered: [(Double, Double)] = []
                    for (p, q) in drawn {
                        if (p - f.origin).cross(u).length < 1e-6 && (q - f.origin).cross(u).length < 1e-6 {
                            let s = (p - f.origin).dot(u), t = (q - f.origin).dot(u)
                            covered.append((Swift.min(s, t), Swift.max(s, t)))
                        }
                    }
                    covered.sort { $0.0 < $1.0 }
                    var from = 0.0
                    for (lo, hi) in covered where hi > from && lo < len {
                        if lo > from + geoEpsilon { stroke(id, .axis(i), f.origin + u * from, u * (lo - from)) }
                        from = Swift.max(from, hi)
                    }
                    if len > from + geoEpsilon { stroke(id, .axis(i), f.origin + u * from, u * (len - from)) }
                    let tip3 = f.origin + u * len
                    if camera.weight(tip3) >= 1e-6 {
                        let tip = camera.project(tip3).screen
                        let back3 = f.origin + u * (len - Swift.min(len * 0.1, 0.2))
                        let ref = camera.weight(back3) >= 1e-6 ? camera.project(back3).screen : camera.project(f.origin).screen
                        let dir = Vec2(tip.x - ref.x, tip.y - ref.y)
                        if dir.length > 1e-3 {
                            plan.arrows.append(Arrow(id: id, tip: tip, direction: dir.normalized, label: axisNames[i]))
                        }
                    }
                }
                anchor = f.origin
            case .solid(let mesh):
                for (i, f) in mesh.faces.enumerated() {
                    face(id, i, f, f.map { mesh.vertices[$0] }, opaque: true)
                }
                for edge in mesh.edges {
                    let p = mesh.vertices[edge.a]
                    stroke(id, .edge(edge), p, mesh.vertices[edge.b] - p)
                }
                for contour in mesh.surface?.contours(in: view) ?? [] {
                    switch contour {
                    case .generator(let a, let b): stroke(id, .contour, a, b - a)
                    case .circle(let c, let n, let r):
                        let u = n.perpendicular, v = n.cross(u)
                        var p = c + u * r
                        for i in 1...SpaceMesh.steps {
                            let a = 2 * Double.pi * Double(i) / Double(SpaceMesh.steps)
                            let q = c + (u * cos(a) + v * sin(a)) * r
                            stroke(id, .contour, p, q - p)
                            p = q
                        }
                    }
                }
                if case .sphere(let c, let r)? = mesh.surface {
                    // 赤道：水平大圆。按这一小段的中点在球心前面还是后面分成前后两半
                    let cd = camera.project(c).z
                    var p = c + Vec3(r, 0, 0)
                    for i in 1...SpaceMesh.steps {
                        let a = 2 * Double.pi * Double(i) / Double(SpaceMesh.steps)
                        let q = c + Vec3(cos(a) * r, sin(a) * r, 0)
                        let mid = camera.project((p + q) * 0.5).z
                        stroke(id, .equator(back: mid < cd - 1e-9), p, q - p)
                        p = q
                    }
                }
                anchor = mesh.vertices.reduce(.zero, +) * (1 / Double(mesh.vertices.count))
            }
            if o.label.visible, camera.weight(anchor) >= 1e-6 { label(o, camera.project(anchor).screen) }
        }
        if scene.axes.showAxes {
            let a = plan.axes.min, b = plan.axes.max
            for (i, u) in [Vec3.unitX, .unitY, .unitZ].enumerated() {
                // 棱、线段正好在轴上时那一段只画棱：两条虚线叠在一起会像实线
                let covered = onAxes[i].sorted { $0.0 < $1.0 }
                var from = a.dot(u)
                let end = b.dot(u)
                for (lo, hi) in covered where hi > from && lo < end {
                    if lo > from + geoEpsilon { stroke(nil, .axis(i), u * from, u * (lo - from)) }
                    from = Swift.max(from, hi)
                }
                if end > from + geoEpsilon { stroke(nil, .axis(i), u * from, u * (end - from)) }
            }
        }
        plan.faces.sort { $0.depth < $1.depth }
        for (id, p) in dots {
            plan.points.append(Point(id: id, position: p.screen, depth: p.z, visible: !masks.contains { $0.hides(p) }))
        }
        var intervals: [(Double, Double)] = []
        for (id, source, a, b) in strokes {
            intervals.removeAll(keepingCapacity: true)
            for mask in masks {
                if mask.id == id {
                    // 解析轮廓与自身相切；普通棱仍可能被同一立体的其他面遮住。
                    switch source {
                    case .contour, .boundary, .equator: continue
                    case .edge(let e) where mask.indices.contains(e.a) && mask.indices.contains(e.b): continue
                    default: break
                    }
                }
                mask.intervals(from: a, to: b, into: &intervals)
            }
            if case .equator(back: true) = source { intervals = [(0, 1)] }
            if source == .mark { intervals = [] }
            intervals.sort { $0.0 < $1.0 }
            var parts: [Segment] = []
            func append(_ s: Double, _ t: Double, _ visible: Bool) {
                guard t - s > geoEpsilon else { return }
                parts.append(Segment(a: Vec3.lerp(a, b, s).screen, b: Vec3.lerp(a, b, t).screen, visible: visible))
            }
            var end = 0.0
            var i = 0
            while i < intervals.count {
                let start = intervals[i].0
                append(end, start, true)
                end = intervals[i].1
                i += 1
                while i < intervals.count && intervals[i].0 <= end + geoEpsilon {
                    end = max(end, intervals[i].1)
                    i += 1
                }
                append(start, end, false)
            }
            append(end, 1, true)
            plan.lines.append(Line(id: id, source: source, segments: parts))
        }
        return plan
    }
}
