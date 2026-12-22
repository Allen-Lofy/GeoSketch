import Foundation

/// 三维画板里会动的一样东西：视角绕竖直方向转，或者滑块、线上的点、展开图
public struct SpaceTrack: Codable, Equatable, Sendable, Identifiable {
    public enum Mode: String, Codable, CaseIterable, Sendable {
        case loop, bounce, once
        public var title: String { switch self { case .loop: return "循环"; case .bounce: return "来回"; case .once: return "一次" } }
    }
    /// nil 是视角
    public var target: UUID?
    /// 走一趟要几秒
    public var seconds: Double
    public var mode: Mode
    /// 视角转多少度；负数反着转
    public var sweep: Double
    public var id: String { target?.uuidString ?? "view" }

    public init(target: UUID? = nil, seconds: Double = 8, mode: Mode = .loop, sweep: Double = 360) {
        self.target = target; self.seconds = seconds; self.mode = mode; self.sweep = sweep
    }
    enum CodingKeys: String, CodingKey { case target, seconds, mode, sweep }
    public init(from decoder: Decoder) throws {
        self.init()
        let c = try decoder.container(keyedBy: CodingKeys.self)
        target = try c.decodeIfPresent(UUID.self, forKey: .target)
        seconds = try c.decodeIfPresent(Double.self, forKey: .seconds) ?? seconds
        mode = try c.decodeIfPresent(Mode.self, forKey: .mode) ?? mode
        sweep = try c.decodeIfPresent(Double.self, forKey: .sweep) ?? sweep
    }

    /// 走到哪了：0…1
    func phase(_ time: Double, from start: Double) -> Double {
        let u = start + Swift.max(0, time) / Swift.max(0.1, seconds)
        switch mode {
        case .once: return Swift.min(1, u)
        case .loop: return u - u.rounded(.down)
        case .bounce: let v = u.truncatingRemainder(dividingBy: 2); return v <= 1 ? v : 2 - v
        }
    }
    /// 播放一遍的长度
    public var length: Double { mode == .bounce ? 2 * seconds : seconds }
}

extension SpaceScene {
    /// 这个对象能不能放进运动控制台：滑块、线段上和棱上的点、展开图（展开程度写成滑块时动滑块）
    public func canMove(_ o: SpaceObject) -> Bool {
        switch o.definition {
        case .slider(_, let lo, let hi, _, _, _): return hi > lo
        case .pointOnLine, .pointOnSolid(_, .edge), .pointOnCurve: return true
        case .net(_, _, let amount): return Double(amount) != nil
        default: return false
        }
    }
    /// 还在场景里、动得了的
    public var tracks: [SpaceTrack] {
        motion.filter { t in t.target.map { id in objects.contains { $0.id == id && canMove($0) } } ?? true }
    }

    /// 能走的范围（参数 t）和现在的位置
    private func span(_ o: SpaceObject, _ geometry: [UUID: SpaceGeometry]) -> (lo: Double, hi: Double, now: Double)? {
        switch o.definition {
        case .slider(let v, let lo, let hi, _, _, _): return (lo, hi, v)
        case .pointOnSolid(_, .edge(_, let t)): return (0, 1, t)
        case .net(_, _, let a): return Double(a).map { (0, 1, $0) }
        case .pointOnCurve(let id, let t):
            guard case .curve(let c)? = geometry[id] else { return nil }
            return (c.bounds.lowerBound, c.bounds.upperBound, t)
        case .pointOnLine(let line, let t):
            guard case .line(_, let d, let kind)? = geometry[line] else { return nil }
            if kind.isFinite { return (0, 1, t) }
            // 直线、射线没有头：在现在的位置附近走 4 个单位
            let k = 2 / Swift.max(d.length, 1e-9)
            return kind == .ray ? (0, Swift.max(2 * k, t), t) : (t - k, t + k, t)
        default: return nil
        }
    }

    /// 从这个场景开始播放 time 秒以后的样子。视角从现在的角度转起，其余的从现在的位置接着走
    public func moved(to time: Double, _ geometry: [UUID: SpaceGeometry]) -> SpaceScene {
        var s = self
        for t in tracks {
            guard let id = t.target else {
                let u = t.phase(time, from: 0)
                // 正好转回原处时保留原来的视角（斜二测不会变成自由视角）
                if u > 0, !(t.mode == .once && u == 1 && abs(t.sweep) == 360) {
                    s.view.yaw = view.yaw + t.sweep * u
                    if s.view.yaw > 180 || s.view.yaw < -180 { s.view.yaw -= 360 * ((s.view.yaw + 180) / 360).rounded(.down) }
                }
                continue
            }
            guard let i = s.objects.firstIndex(where: { $0.id == id }), let r = span(objects[i], geometry), r.hi > r.lo else { continue }
            let start = Swift.min(1, Swift.max(0, (r.now - r.lo) / (r.hi - r.lo)))
            // 已经在终点的“一次”从头走
            let v = r.lo + (r.hi - r.lo) * t.phase(time, from: t.mode == .once && start > 1 - 1e-9 ? 0 : start)
            switch s.objects[i].definition {
            case .slider(_, let lo, let hi, let step, let x, let y): s.objects[i].definition = .slider(value: v, min: lo, max: hi, step: step, x: x, y: y)
            case .pointOnSolid(let solid, .edge(let e, _)): s.objects[i].definition = .pointOnSolid(solid: solid, on: .edge(index: e, t: v))
            case .pointOnLine(let line, _): s.objects[i].definition = .pointOnLine(line: line, t: v)
            case .pointOnCurve(let c, _): s.objects[i].definition = .pointOnCurve(curve: c, t: v)
            case .net(let solid, let p, _): s.objects[i].definition = .net(solid: solid, pattern: p, amount: String(v))
            default: break
            }
        }
        return s
    }

    /// 播放一遍：最慢的那个走完
    public var motionLength: Double { tracks.map(\.length).max() ?? 0 }
}
