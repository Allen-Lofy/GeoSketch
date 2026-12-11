import Foundation

/// 动画设置（存在对象里，随文件保存）。能动的对象：滑块，线上、圆上、曲线上、棱上、立体表面上的点
public struct AnimationSpec: Codable, Equatable, Sendable {
    public enum Direction: String, Codable, CaseIterable, Sendable {
        /// 来回往返
        case bounce
        /// 正向：参数增大的方向（圆、椭圆是逆时针）；走到头从起点重来
        case forward
        /// 反向
        case backward

        public var title: String {
            switch self {
            case .bounce: return "往返"
            case .forward: return "正向"
            case .backward: return "反向"
            }
        }
    }

    /// nil：默认（闭合的路径正向绕圈，其他往返）
    public var direction: Direction?
    /// 速度倍数，1 为中速：路径上的点每秒走约 100 个屏幕点（长短路径看起来一样快），滑块 4 秒走完一趟
    public var speed: Double = 1
    /// 只播放一次：闭合的路径绕一圈、往返走一个来回、单向走到头就停
    public var once = false
    /// 滑块只在这一段里变化（nil：滑块的最小值 / 最大值）
    public var from: Double?
    public var to: Double?
    /// 打开文件时自动播放
    public var autoplay = false

    public init(direction: Direction? = nil, speed: Double = 1, once: Bool = false, from: Double? = nil, to: Double? = nil, autoplay: Bool = false) {
        self.direction = direction; self.speed = speed; self.once = once; self.from = from; self.to = to; self.autoplay = autoplay
    }

    enum CodingKeys: String, CodingKey { case direction, speed, once, from, to, autoplay }
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        direction = try? c.decodeIfPresent(Direction.self, forKey: .direction)
        speed = (try? c.decodeIfPresent(Double.self, forKey: .speed)) ?? 1
        once = (try? c.decodeIfPresent(Bool.self, forKey: .once)) ?? false
        from = try? c.decodeIfPresent(Double.self, forKey: .from)
        to = try? c.decodeIfPresent(Double.self, forKey: .to)
        autoplay = (try? c.decodeIfPresent(Bool.self, forKey: .autoplay)) ?? false
    }

    /// 都是默认值（不用写进文件、脚本）
    public var isDefault: Bool { self == AnimationSpec() }

    /// 慢 / 中 / 快
    public static let presets: [(title: String, speed: Double)] = [("慢", 0.4), ("中", 1), ("快", 2.5)]
}

/// 动画的一步怎么走（Mac、网页、Windows 共用）。
/// 路径上的点按屏幕上走过的距离匀速（几何画板的做法）：每帧量一下参数变化一点时点在屏幕上移动多远，换算成参数的步长
public enum Animator {
    /// 中速时路径上的点每秒走的屏幕点数
    public static let baseScreenSpeed = 100.0
    /// 中速时滑块走完一趟的秒数
    public static let sliderPeriod = 4.0

    /// 播放中的状态（不存文件）
    public struct State: Equatable, Sendable {
        /// +1 / −1
        public var direction = 1.0
        /// 开始播放时的参数（“只播放一次”时回到这里停）
        public var start: Double?
        /// 闭合路径上累计转过的参数；往返时掉头的次数
        public var travelled = 0.0
        public var turns = 0
        public init() {}
    }

    /// 可以动的参数范围
    public struct Range: Equatable, Sendable {
        public var lo: Double
        public var hi: Double
        /// 闭合的路径（圆、椭圆、立体底面圆周）：参数绕圈
        public var closed: Bool
        public init(lo: Double, hi: Double, closed: Bool) { self.lo = lo; self.hi = hi; self.closed = closed }
    }

    /// 画面：可见的世界坐标范围和缩放（直线、函数图像只在看得见的一段里动）
    public struct View: Sendable {
        public var lo: Vec2, hi: Vec2, scale: Double
        public init(lo: Vec2, hi: Vec2, scale: Double) { self.lo = lo; self.hi = hi; self.scale = scale }
    }

    public static func parameter(_ def: Definition) -> Double? { Solver.currentParameter(def) }
    public static func withParameter(_ def: Definition, _ t: Double) -> Definition { Solver.withParameter(def, t) }

    public static func isSlider(_ def: Definition) -> Bool { if case .slider = def { return true }; return false }

    /// 参数范围。spec 的 from / to 只用于滑块和线段上的点
    public static func range(_ def: Definition, spec: AnimationSpec, geometry: [UUID: Geometry], view: View) -> Range? {
        func sub(_ lo: Double, _ hi: Double) -> Range {
            var a = spec.from.map { min(max($0, lo), hi) } ?? lo, b = spec.to.map { min(max($0, lo), hi) } ?? hi
            if a > b { swap(&a, &b) }
            return Range(lo: a, hi: b > a ? b : hi, closed: false)
        }
        switch def {
        case .slider(_, let lo, let hi, _, _, _):
            return sub(min(lo, hi), max(lo, hi))
        case .pointOnCircle:
            return Range(lo: 0, hi: 2 * .pi, closed: true)
        case .pointOnLine(let l, let t):
            guard let line = geometry[l]?.asLine else { return nil }
            if line.kind.isFinite { return sub(0, 1) }
            // 直线、射线：在画面里看得见的一段来回走
            let d = line.direction
            guard d.length > 1e-12, let (a, b) = line.clipped(to: view.lo, view.hi) else {
                return line.kind == .ray ? Range(lo: 0, hi: 6, closed: false) : Range(lo: -4, hi: 4, closed: false)
            }
            var ta = line.parameter(of: a), tb = line.parameter(of: b)
            if ta > tb { swap(&ta, &tb) }
            if line.kind == .ray { ta = max(ta, 0) }
            guard tb - ta > 1e-9 else { return Range(lo: min(t, 0), hi: max(t, 1), closed: false) }
            return Range(lo: ta, hi: tb, closed: false)
        case .pointOnCurve(let c, let t):
            switch geometry[c] {
            case .function(let f)?:
                if f.isGraph {
                    let a = max(f.tMin ?? view.lo.x, view.lo.x), b = min(f.tMax ?? view.hi.x, view.hi.x)
                    return b > a ? Range(lo: a, hi: b, closed: false) : Range(lo: f.tMin ?? view.lo.x, hi: f.tMax ?? view.hi.x, closed: false)
                }
                if let v = f.visibleRange(view.lo, view.hi) { return Range(lo: v.lowerBound, hi: v.upperBound, closed: false) }
                if let a = f.tMin, let b = f.tMax { return Range(lo: a, hi: b, closed: false) }
                return Range(lo: -5, hi: 5, closed: false)
            case .conic(let k)?:
                switch k.kind {
                case .ellipse: return Range(lo: 0, hi: 2 * .pi, closed: true)
                case .parabola: return Range(lo: -4 * max(1, k.a), hi: 4 * max(1, k.a), closed: false)
                case .hyperbola:
                    let d = k.domains()[(t > .pi / 2 && t < 3 * .pi / 2) ? 1 : 0]
                    return Range(lo: d.lowerBound + 0.25, hi: d.upperBound - 0.25, closed: false)
                }
            case .arc(let a)?:
                return Range(lo: a.start, hi: a.start + a.sweep, closed: false)
            default:
                return nil
            }
        case .solidEdgePoint:
            return Range(lo: 0, hi: 1, closed: false)
        case .solidSurfacePoint(_, _, let u):
            return (u <= 0 || u >= 1) ? Range(lo: 0, hi: 2 * .pi, closed: true) : Range(lo: 0.001, hi: 0.999, closed: false)
        default:
            return nil
        }
    }

    /// 走一步。rate：参数每变化 1，点在屏幕上移动多少个点（滑块不用）。返回新的定义、状态，以及是否播完（只播放一次时）
    public static func step(_ def: Definition, spec: AnimationSpec, state: State, range r: Range, rate: Double?, dt: Double, multiplier: Double = 1)
        -> (definition: Definition, state: State, finished: Bool) {
        guard var t = parameter(def), r.hi > r.lo else { return (def, state, true) }
        var st = state
        let span = r.hi - r.lo
        let speed = max(0, spec.speed) * max(0, multiplier)
        let dp: Double
        if isSlider(def) {
            dp = span / sliderPeriod * speed * dt
        } else {
            let k = max(rate ?? 0, 1e-9)
            // 速率太小（参数变了点几乎不动）时不至于一步跨过整段
            dp = min(baseScreenSpeed * speed * dt / k, span / 4)
        }
        let dir = spec.direction ?? (r.closed ? .forward : .bounce)
        if st.start == nil {
            st.start = t
            st.direction = dir == .backward ? -1 : 1
        }
        var finished = false
        if r.closed {
            if dir == .bounce {
                // 闭合路径上往返：以开始的位置为中心各走半圈
                let c = st.start ?? t
                var u = t + st.direction * dp
                if u > c + span / 2 { u = c + span / 2 - (u - c - span / 2); st.direction = -1; st.turns += 1 }
                if u < c - span / 2 { u = c - span / 2 + (c - span / 2 - u); st.direction = 1; st.turns += 1 }
                if spec.once, st.turns >= 2, (st.direction > 0 ? u >= c : u <= c) { u = c; finished = true }
                t = u
            } else {
                st.travelled += dp
                t += (dir == .backward ? -1 : 1) * dp
                if spec.once, st.travelled >= span { t = st.start ?? t; finished = true }
            }
            t = r.lo + (t - r.lo).truncatingRemainder(dividingBy: span)
            if t < r.lo { t += span }
        } else {
            t = min(max(t, r.lo), r.hi)
            switch dir {
            case .bounce:
                var u = t + st.direction * dp
                if u > r.hi { u = r.hi - (u - r.hi); st.direction = -1; st.turns += 1 }
                if u < r.lo { u = r.lo + (r.lo - u); st.direction = 1; st.turns += 1 }
                u = min(max(u, r.lo), r.hi)
                // 一个来回：掉头两次后回到开始的位置
                if spec.once, let s = st.start, st.turns >= 2 || (st.turns >= 1 && (s <= r.lo + 1e-12 || s >= r.hi - 1e-12)),
                   (st.direction > 0 ? u >= s : u <= s) { u = s; finished = true }
                t = u
            case .forward:
                t += dp
                if t >= r.hi { if spec.once { t = r.hi; finished = true } else { t = r.lo + (t - r.hi).truncatingRemainder(dividingBy: span) } }
            case .backward:
                t -= dp
                if t <= r.lo { if spec.once { t = r.lo; finished = true } else { t = r.hi - (r.lo - t).truncatingRemainder(dividingBy: span) } }
            }
        }
        return (withParameter(def, t), st, finished)
    }
}

/// 不重算整个画板，只求“这个对象换一个定义后在哪里”（动画量路径上的速率用）
public struct PositionProbe {
    private var ctx: SolverContext

    public init(sketch: Sketch, result: SolveResult) {
        ctx = SolverContext(sketch: sketch, variables: result.variables)
        ctx.geometry = result.geometry
        ctx.space = result.space
    }

    /// 定义 def（父对象都已算好）对应的点
    public mutating func point(_ def: Definition) -> Vec2? {
        let probe = GeoObject(name: "", definition: def)
        ctx.evaluate(probe, def)
        defer { ctx.geometry[probe.id] = nil; ctx.space[probe.id] = nil }
        return ctx.geometry[probe.id]?.asPoint
    }

    /// 参数在 t 附近每变化 1，点移动多远（世界坐标）
    public mutating func rate(_ def: Definition, at t: Double, span: Double) -> Double? {
        let h = max(span * 1e-4, 1e-7)
        guard let a = point(Animator.withParameter(def, t - h)), let b = point(Animator.withParameter(def, t + h)) else {
            // 端点附近一侧没有定义：用单侧差分
            guard let p = point(Animator.withParameter(def, t)), let q = point(Animator.withParameter(def, t + h)) ?? point(Animator.withParameter(def, t - h)) else { return nil }
            return p.distance(to: q) / h
        }
        return a.distance(to: b) / (2 * h)
    }
}
