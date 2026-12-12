import Foundation

/// 标签自动避让（屏幕坐标）。
///
/// 先找“最自然”的方向：从锚点出去的线之间最大的空隙。只有那里压到别的东西时，才换到附近的方向或更远一点的位置，
/// 所以拖动图形时标签大多数时候连续移动，不会乱跳。
public struct LabelLayout {
    public struct Box: Equatable, Sendable {
        public var x, y, w, h: Double
        public init(x: Double, y: Double, w: Double, h: Double) { self.x = x; self.y = y; self.w = w; self.h = h }
        public var center: Vec2 { Vec2(x + w / 2, y + h / 2) }

        func inset(_ d: Double) -> Box { Box(x: x + d, y: y + d, w: max(0, w - 2 * d), h: max(0, h - 2 * d)) }
        func overlap(_ o: Box) -> Double {
            max(0, min(x + w, o.x + o.w) - max(x, o.x)) * max(0, min(y + h, o.y + o.h) - max(y, o.y))
        }
        func distance(to p: Vec2) -> Double {
            Vec2(max(x - p.x, 0, p.x - x - w), max(y - p.y, 0, p.y - y - h)).length
        }
        /// 线段落在框里的长度
        public func length(of a: Vec2, _ b: Vec2) -> Double {
            let d = b - a
            var t0 = 0.0, t1 = 1.0
            for (p, q) in [(-d.x, a.x - x), (d.x, x + w - a.x), (-d.y, a.y - y), (d.y, y + h - a.y)] {
                if abs(p) < 1e-12 {
                    if q < 0 { return 0 }
                } else if p < 0 {
                    t0 = max(t0, q / p)
                } else {
                    t1 = min(t1, q / p)
                }
            }
            return t1 > t0 ? d.length * (t1 - t0) : 0
        }
    }

    public struct Segment: Sendable {
        public var a, b: Vec2
        /// 压到它有多要紧（坐标轴比图形的线轻）
        public var weight: Double
        public init(_ a: Vec2, _ b: Vec2, weight: Double = 1) { self.a = a; self.b = b; self.weight = weight }
    }

    public struct Request: Sendable {
        public var id: UUID
        public var anchor: Vec2
        public var size: Vec2
        /// 锚点到标签的间隔（点的半径等）
        public var gap: Double
        /// 指定方向（角标记沿角平分线）；nil 表示自己找空隙
        public var direction: Vec2?
        /// 先试的方向（立体图形的顶点按连着它的棱来定）；压到东西时可以换到任何方向
        public var prefer: Vec2?
        /// 在锚点的正上下左右时多让出这么多（斜着放时离点的是标签的角，本来就显得远）
        public var clearance = 0.0
        /// 尽量离别的线这么远
        public var margin = 0.0
        /// 上一帧的方向（拖动、动画时）：不碰到东西就继续用，标签不会每帧换边
        public var previous: Vec2?
        /// 点所在路径的法线（圆、曲线上的点）。有它时 previous 和返回的方向都是相对它的：
        /// 点绕圆走，标签跟着转，一直在圆外同一侧，不会转进圆里再被弹开
        public var frame: Vec2?
        public init(id: UUID, anchor: Vec2, size: Vec2, gap: Double, direction: Vec2? = nil) {
            self.id = id; self.anchor = anchor; self.size = size; self.gap = gap; self.direction = direction
        }
    }

    public struct Obstacles: Sendable {
        public var segments: [Segment] = []
        public var dots: [(center: Vec2, radius: Double)] = []
        public var boxes: [Box] = []
        public var view: Box
        public init(view: Box) { self.view = view }
    }

    /// 没有线经过时的方向（右上，和不避让时的位置一致）
    public static let defaultDirection = Vec2(1, 1).normalized
    private static let ring = 14.0

    /// 从锚点出去的线的方向：各线穿过锚点周围小圆的位置
    static func outgoing(from p: Vec2, _ segs: [Segment]) -> [Vec2] {
        var dirs: [Vec2] = []
        for s in segs {
            let a = s.a - p, d = s.b - s.a
            let l2 = d.lengthSquared
            guard l2 > 1e-12 else { continue }
            // |a + t d| = ring
            let k = a.dot(d) / l2, c = (a.lengthSquared - ring * ring) / l2
            let disc = k * k - c
            guard disc > 0 else { continue }
            // 只看真的经过锚点附近的线
            guard (a + d * min(1, max(0, -k))).length < 4 else { continue }
            for t in [-k - disc.squareRoot(), -k + disc.squareRoot()] where t >= 0 && t <= 1 { dirs.append((a + d * t).normalized) }
        }
        return dirs
    }

    /// 最大空隙的中线；几个空隙差不多大时取最靠近默认方向的（否则点在直线上时会左右跳）
    static func freeDirection(_ dirs: [Vec2]) -> Vec2 {
        let angles = dirs.map { atan2($0.y, $0.x) }.sorted()
        guard let first = angles.first else { return defaultDirection }
        var gaps: [(size: Double, mid: Double)] = []
        for i in angles.indices {
            let next = i + 1 < angles.count ? angles[i + 1] : first + 2 * .pi
            gaps.append((next - angles[i], (angles[i] + next) / 2))
        }
        let best = gaps.map(\.size).max()!
        let dir = { (m: Double) in Vec2(cos(m), sin(m)) }
        return gaps.filter { $0.size > best - 0.15 }.map { dir($0.mid) }
            .max { $0.dot(defaultDirection) < $1.dot(defaultDirection) }!
    }

    /// 依次安排；先安排的优先。返回各标签框的左下角
    public static func place(_ requests: [Request], around obstacles: Obstacles) -> [UUID: Vec2] {
        var dirs: [UUID: Vec2] = [:]
        return place(requests, around: obstacles, directions: &dirs)
    }

    /// 同上，另外给出每个标签用的方向（下一帧当作 Request.previous）
    public static func place(_ requests: [Request], around obstacles: Obstacles, directions: inout [UUID: Vec2]) -> [UUID: Vec2] {
        var placed: [UUID: Vec2] = [:]
        var boxes = obstacles.boxes
        for r in requests {
            let reach = r.size.length + r.gap + 50
            let near = obstacles.segments.filter { segmentDistance(r.anchor, $0) < reach }
            let dots = obstacles.dots.filter { $0.center.distance(to: r.anchor) < reach + $0.radius && $0.center.distance(to: r.anchor) > 0.5 }
            let others = boxes.filter { $0.distance(to: r.anchor) < reach }
            let carried = r.previous.map { pd in r.frame.map { Self.rotate(pd, by: $0) } ?? pd }
            // 圆上、曲线上的点：目标是法线外侧（被挡住就找附近的空位，两边差不多时选离上一帧近的一边）；
            // 拖动、动画时每帧只朝目标转一小步，标签绕着点平滑地转，不会一下跳到另一边
            if r.direction == nil, let f = r.frame, f.length > 1e-9 {
                let normal = f.normalized, na = atan2(normal.y, normal.x)
                var best: (cost: Double, dir: Vec2, extra: Double, hit: Double)?
                for extra in [0.0, 4, 9] {
                    for k in -24...24 {
                        let turn = Double(k) * .pi / 24
                        let dir = Vec2(cos(na + turn), sin(na + turn))
                        var cost = abs(turn) / .pi * 3 + extra * 0.4
                        if let c = carried { cost += abs(Self.angle(from: c, to: dir)) / .pi }
                        if let b = best, cost >= b.cost { continue }
                        let o = LabelPlacement.boxOrigin(at: r.anchor, dir: dir, size: (r.size.x, r.size.y), gap: r.gap + extra + r.clearance * Self.straightness(dir))
                        let hit = Self.cost(Box(x: o.x, y: o.y, w: r.size.x, h: r.size.y), near, dots, others, obstacles.view, r.anchor, r.margin)
                        cost += hit
                        if best == nil || cost < best!.cost - 1e-9 { best = (cost, dir, extra, hit) }
                    }
                    if let b = best, b.hit < 0.4 { break }   // 找到不碰东西的位置了，不用再放远
                }
                var dir = best!.dir
                if let c = carried {
                    let a = Self.angle(from: c, to: dir), step = max(-Self.maxTurn, min(Self.maxTurn, a))
                    dir = Self.rotate(c, by: Vec2(cos(step), sin(step)))
                }
                let o = LabelPlacement.boxOrigin(at: r.anchor, dir: dir, size: (r.size.x, r.size.y), gap: r.gap + best!.extra + r.clearance * Self.straightness(dir))
                placed[r.id] = o
                directions[r.id] = Self.rotate(dir, by: Vec2(normal.x, -normal.y))
                boxes.append(Box(x: o.x, y: o.y, w: r.size.x, h: r.size.y))
                continue
            }
            if r.direction == nil, let pd = carried {
                let o = LabelPlacement.boxOrigin(at: r.anchor, dir: pd, size: (r.size.x, r.size.y), gap: r.gap + r.clearance * Self.straightness(pd))
                if Self.cost(Box(x: o.x, y: o.y, w: r.size.x, h: r.size.y), near, dots, others, obstacles.view, r.anchor, r.margin) < 0.5 {
                    placed[r.id] = o
                    directions[r.id] = pd
                    boxes.append(Box(x: o.x, y: o.y, w: r.size.x, h: r.size.y))
                    continue
                }
            }
            let base = r.direction ?? r.prefer ?? freeDirection(outgoing(from: r.anchor, near))
            let baseAngle = atan2(base.y, base.x)
            let steps = r.direction == nil ? 12 : 3
            let extras: [Double] = r.direction == nil ? [0, 4, 9, 15] : [0, 5, 10, 16, 24, 34]
            var best: (cost: Double, origin: Vec2, dir: Vec2)?
            for extra in extras {
                for k in 0...(2 * steps) {
                    let turn = Double((k + 1) / 2) * (k % 2 == 0 ? -1 : 1) * .pi / 12
                    let dir = turn == 0 ? base : Vec2(cos(baseAngle + turn), sin(baseAngle + turn))
                    let o = LabelPlacement.boxOrigin(at: r.anchor, dir: dir, size: (r.size.x, r.size.y), gap: r.gap + extra + r.clearance * Self.straightness(dir))
                    var cost = abs(turn) / .pi * 6 + extra * 0.4
                    if let b = best, cost >= b.cost { continue }
                    cost += Self.cost(Box(x: o.x, y: o.y, w: r.size.x, h: r.size.y), near, dots, others, obstacles.view, r.anchor, r.margin)
                    if best == nil || cost < best!.cost - 1e-9 { best = (cost, o, dir) }
                }
                if let b = best, b.cost < extra * 0.4 + 0.4 { break }   // 已经没有碰撞，不用再放远
            }
            let o = best!.origin
            placed[r.id] = o
            directions[r.id] = best!.dir
            boxes.append(Box(x: o.x, y: o.y, w: r.size.x, h: r.size.y))
        }
        return placed
    }

    /// 跟着路径走的标签每帧最多转这么多（弧度）
    static let maxTurn = 0.09
    /// 从 a 转到 b 的角度（−π…π）
    static func angle(from a: Vec2, to b: Vec2) -> Double { atan2(a.cross(b), a.dot(b)) }

    /// 把 d 转过 f 的角度（f 为单位向量）
    static func rotate(_ d: Vec2, by f: Vec2) -> Vec2 {
        let l = f.length
        guard l > 1e-12 else { return d }
        let c = f.x / l, s = f.y / l
        return Vec2(d.x * c - d.y * s, d.x * s + d.y * c)
    }

    /// 正上下左右为 1，斜 45° 为 0
    static func straightness(_ d: Vec2) -> Double {
        let k = 0.5.squareRoot()
        return max(0, (max(abs(d.x), abs(d.y)) - k) / (1 - k))
    }

    private static func cost(_ box: Box, _ segs: [Segment], _ dots: [(center: Vec2, radius: Double)], _ boxes: [Box],
                             _ view: Box, _ anchor: Vec2, _ margin: Double) -> Double {
        var c = 0.0
        let body = box.inset(0.5)
        for s in segs {
            let l = body.length(of: s.a, s.b)
            if l > 0.3 { c += (8 + l) * s.weight } else if margin > 0, box.inset(-margin).length(of: s.a, s.b) > 0.3 { c += 1.5 * s.weight }
        }
        for d in dots where box.distance(to: d.center) < d.radius + 1 { c += 25 }
        for b in boxes {
            let a = box.overlap(b)
            if a > 0.5 { c += 20 + a * 0.3 }
        }
        // 锚点在画面里时，标签尽量也在画面里
        if view.distance(to: anchor) == 0 {
            c += 2 * (max(0, view.x - box.x) + max(0, box.x + box.w - view.x - view.w)
                      + max(0, view.y - box.y) + max(0, box.y + box.h - view.y - view.h))
        }
        return c
    }

    private static func segmentDistance(_ p: Vec2, _ s: Segment) -> Double {
        let d = s.b - s.a, l2 = d.lengthSquared
        let t = l2 > 0 ? min(1, max(0, (p - s.a).dot(d) / l2)) : 0
        return p.distance(to: s.a + d * t)
    }
}
