import Foundation

// 自由变换（⌘T）：把一组对象整体缩放、拉伸、旋转、移动

extension Similarity {
    /// 以 anchor 为不动点，沿倾斜 angle（弧度）的两个方向分别缩放 sx、sy 倍
    public static func stretch(about anchor: Vec2, angle: Double, sx: Double, sy: Double) -> Similarity {
        let scale = Similarity(m00: sx, m01: 0, m10: 0, m11: sy, t: .zero)
        return Similarity.translation(-anchor)
            .then(.rotation(about: .zero, radians: -angle)).then(scale).then(.rotation(about: .zero, radians: angle))
            .then(.translation(anchor))
    }
    /// 横向、纵向各放大多少倍；转过的角
    public var widthFactor: Double { hypot(m00, m10) }
    public var heightFactor: Double { hypot(m01, m11) }
    public var angle: Double { atan2(m10, m00) }
}

extension Definition {
    /// 按坐标或方程定下来的图形：位置由方程决定，不能整体变形
    public var isBoundToCoordinates: Bool {
        switch self {
        case .computedPoint, .axes, .axisLine, .function, .piecewise, .parametric, .polarCurve, .conicEquation, .sequence: return true
        default: return false
        }
    }

    /// 变形时自己要改的对象（其余的跟着它们变）：自由对象，和长度写成数值的圆、极坐标点
    public var hasOwnSize: Bool {
        switch self {
        case .circleRadius, .polarPoint: return true
        default: return isFree
        }
    }

    /// 作 m 变换后的定义。由别的对象决定的保持原样；写成表达式的长度乘上倍数，仍然跟着滑块变
    public func mapped(by m: Similarity) -> Definition {
        let k = m.scale
        switch self {
        case .freePoint(let x, let y):
            let p = m.apply(Vec2(x, y))
            return .freePoint(x: p.x, y: p.y)
        case .text(let x, let y):
            let p = m.apply(Vec2(x, y))
            return .text(x: p.x, y: p.y)
        case .slider(let v, let lo, let hi, let st, let x, let y):
            let p = m.apply(Vec2(x, y))
            return .slider(value: v, min: lo, max: hi, step: st, x: p.x, y: p.y)
        case .button(var spec):
            let p = m.apply(Vec2(spec.x, spec.y))
            spec.x = p.x; spec.y = p.y
            return .button(spec)
        case .ink(var spec):
            spec.points = spec.points.map(m.apply)
            return .ink(spec)
        case .grid(var spec):
            spec.origin = m.apply(spec.origin)
            spec.cell = Vec2(spec.cell.x * m.widthFactor, spec.cell.y * m.heightFactor)
            return .grid(spec)
        case .image(var spec):
            // 单张图片沿自身的宽高拉伸；三维场景仍只移动和等比缩放。
            if spec.space == nil {
                let g = ImageGeom(spec).mapped(by: m)
                spec.width = 2 * g.u.length
                spec.height = 2 * g.v.length
                let angle = atan2(g.u.y, g.u.x) * 180 / .pi
                if abs(angle - (spec.angle ?? 0)) > 1e-10 { spec.angle = angle }
            } else {
                spec.width *= k
                spec.height *= k
            }
            spec.center = m.apply(spec.center)
            return .image(spec)
        case .solid(var spec):
            let w = m.widthFactor, h = m.heightFactor
            spec.origin = m.apply(spec.origin)
            spec.width *= w; spec.radius *= w; spec.topRadius *= w
            spec.height *= h
            spec.depth *= k
            spec.base = spec.base?.map { Vec2($0.x * w, $0.y * k) }
            spec.shift = Vec2(spec.shift.x * w, spec.shift.y * k)
            return .solid(spec)
        case .circleRadius(let c, let r):
            return .circleRadius(center: c, radius: Self.scaled(r, by: k))
        case .polarPoint(let o?, let r, let a):
            if let rv = Double(r), let deg = Double(a) {
                let t = deg * .pi / 180, v = m.linear(Vec2(cos(t), sin(t)) * rv)
                // 负的 r 表示反方向，保持原来的写法
                let d = rv < 0 ? -v : v
                var out = atan2(d.y, d.x) * 180 / .pi
                out += ((deg - out) / 360).rounded() * 360
                return .polarPoint(origin: o, r: Self.number(rv < 0 ? -v.length : v.length), angle: Self.number(out))
            }
            return .polarPoint(origin: o, r: Self.scaled(r, by: k), angle: Self.added(a, m.angle * 180 / .pi))
        default:
            return self
        }
    }

    private static func number(_ v: Double) -> String { AxesLayoutFormat.format(v, decimals: 6) }

    static func scaled(_ expr: String, by k: Double) -> String {
        if abs(k - 1) < 1e-9 { return expr }
        if let v = Double(expr.trimmingCharacters(in: .whitespaces)) { return number(v * k) }
        return "\(number(k))*(\(expr))"
    }

    private static func added(_ expr: String, _ d: Double) -> String {
        abs(d) < 1e-9 ? expr : "(\(expr))\(d < 0 ? "-" : "+")\(number(abs(d)))"
    }
}
