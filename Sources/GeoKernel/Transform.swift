import Foundation

/// 几何变换
public enum TransformSpec: Codable, Equatable, Sendable {
    /// 按向量 from→to 平移
    case translate(from: UUID, to: UUID)
    /// 绕 center 逆时针旋转 angle 度（表达式，可用滑块变量）
    case rotate(center: UUID, angle: String)
    /// 关于直线轴对称
    case reflectLine(line: UUID)
    /// 关于点中心对称
    case reflectPoint(center: UUID)
    /// 以 center 为位似中心、factor 为位似比（表达式）
    case dilate(center: UUID, factor: String)
    /// 绕 center 旋转 ∠a·vertex·c 那么大（0～180°，逆时针；clockwise 为顺时针）：作一个角等于已知角，原来的角变它跟着变
    case rotateByAngle(center: UUID, a: UUID, vertex: UUID, c: UUID, clockwise: Bool)

    /// 关于圆的反演
    case invert(circle: UUID)
    /// 二阶矩阵加平移：x′ = a·x + b·y + tx，y′ = c·x + d·y + ty（都是表达式）
    case matrix(MatrixSpec)

    public var dependencies: [UUID] {
        switch self {
        case .translate(let a, let b): return [a, b]
        case .rotate(let c, _), .reflectPoint(let c), .dilate(let c, _): return [c]
        case .reflectLine(let l): return [l]
        case .rotateByAngle(let o, let a, let v, let c, _): return [o, a, v, c]
        case .invert(let c): return [c]
        case .matrix: return []
        }
    }

    public func remapped(_ m: [UUID: UUID]) -> TransformSpec {
        func r(_ id: UUID) -> UUID { m[id] ?? id }
        switch self {
        case .translate(let a, let b): return .translate(from: r(a), to: r(b))
        case .rotate(let c, let s): return .rotate(center: r(c), angle: s)
        case .reflectLine(let l): return .reflectLine(line: r(l))
        case .reflectPoint(let c): return .reflectPoint(center: r(c))
        case .dilate(let c, let s): return .dilate(center: r(c), factor: s)
        case .rotateByAngle(let o, let a, let v, let c, let cw): return .rotateByAngle(center: r(o), a: r(a), vertex: r(v), c: r(c), clockwise: cw)
        case .invert(let c): return .invert(circle: r(c))
        case .matrix: return self
        }
    }

    public var title: String {
        switch self {
        case .translate: return "平移"
        case .rotate, .rotateByAngle: return "旋转"
        case .reflectLine: return "轴对称"
        case .reflectPoint: return "中心对称"
        case .dilate: return "位似"
        case .invert: return "反演"
        case .matrix: return "矩阵变换"
        }
    }
}

/// 二阶矩阵 (a b; c d) 和平移 (tx, ty)，每一项都是表达式，可以用滑块
public struct MatrixSpec: Codable, Equatable, Sendable {
    public var a, b, c, d, tx, ty: String
    public init(_ a: String, _ b: String, _ c: String, _ d: String, tx: String = "0", ty: String = "0") {
        self.a = a; self.b = b; self.c = c; self.d = d; self.tx = tx; self.ty = ty
    }
    public var entries: [String] { [a, b, c, d, tx, ty] }
    public func map(_ f: (String) -> String) -> MatrixSpec { MatrixSpec(f(a), f(b), f(c), f(d), tx: f(tx), ty: f(ty)) }
}

/// 常用的矩阵
extension MatrixSpec {
    public static let presets: [(name: String, spec: MatrixSpec)] = [
        ("旋转 60°", MatrixSpec("cos(pi/3)", "-sin(pi/3)", "sin(pi/3)", "cos(pi/3)")),
        ("横向拉伸", MatrixSpec("2", "0", "0", "1")),
        ("纵向压缩", MatrixSpec("1", "0", "0", "1/2")),
        ("横向切变", MatrixSpec("1", "1", "0", "1")),
        ("关于 y = x 对称", MatrixSpec("0", "1", "1", "0")),
    ]
}

/// 相似变换 x' = M·x + t
public struct Similarity: Equatable, Sendable {
    public var m00, m01, m10, m11: Double
    public var t: Vec2

    public static let identity = Similarity(m00: 1, m01: 0, m10: 0, m11: 1, t: .zero)

    public func linear(_ v: Vec2) -> Vec2 { Vec2(m00 * v.x + m01 * v.y, m10 * v.x + m11 * v.y) }
    public func apply(_ p: Vec2) -> Vec2 { linear(p) + t }
    public var det: Double { m00 * m11 - m01 * m10 }
    public var scale: Double { abs(det).squareRoot() }

    /// 先作 self 再作 o
    public func then(_ o: Similarity) -> Similarity {
        Similarity(m00: o.m00 * m00 + o.m01 * m10, m01: o.m00 * m01 + o.m01 * m11,
                   m10: o.m10 * m00 + o.m11 * m10, m11: o.m10 * m01 + o.m11 * m11, t: o.apply(t))
    }
    public var inverse: Similarity {
        let d = det
        guard abs(d) > 1e-300 else { return .identity }
        let m = Similarity(m00: m11 / d, m01: -m01 / d, m10: -m10 / d, m11: m00 / d, t: .zero)
        return Similarity(m00: m.m00, m01: m.m01, m10: m.m10, m11: m.m11, t: -m.linear(t))
    }

    public static func translation(_ d: Vec2) -> Similarity { Similarity(m00: 1, m01: 0, m10: 0, m11: 1, t: d) }

    public static func rotation(about c: Vec2, radians a: Double) -> Similarity {
        let co = cos(a), si = sin(a)
        let m = Similarity(m00: co, m01: -si, m10: si, m11: co, t: .zero)
        return Similarity(m00: co, m01: -si, m10: si, m11: co, t: c - m.linear(c))
    }

    public static func reflection(across l: LineGeom) -> Similarity {
        let d = l.direction.normalized
        let m = Similarity(m00: 2 * d.x * d.x - 1, m01: 2 * d.x * d.y, m10: 2 * d.x * d.y, m11: 2 * d.y * d.y - 1, t: .zero)
        return Similarity(m00: m.m00, m01: m.m01, m10: m.m10, m11: m.m11, t: l.p - m.linear(l.p))
    }

    public static func homothety(center c: Vec2, factor k: Double) -> Similarity {
        Similarity(m00: k, m01: 0, m10: 0, m11: k, t: c - c * k)
    }
}

extension Geometry {
    /// 变换后的几何
    public func transformed(by s: Similarity) -> Geometry {
        func angle(_ v: Vec2) -> Double { atan2(v.y, v.x) }
        switch self {
        case .point(let p): return .point(s.apply(p))
        case .text(let p): return .text(s.apply(p))
        case .line(let l): return .line(LineGeom(p: s.apply(l.p), q: s.apply(l.q), kind: l.kind))
        case .circle(let c, let r): return .circle(center: s.apply(c), radius: r * s.scale)
        case .polygon(let pts): return .polygon(pts.map(s.apply))
        case .polyline(let runs): return .polyline(runs.map { $0.map(s.apply) })
        case .conic(let k):
            var n = k
            n.center = s.apply(k.center)
            n.axis = s.linear(k.axis).normalized
            n.a = k.a * s.scale
            n.b = k.b * s.scale
            return .conic(n)
        case .arc(let a):
            let c = s.apply(a.center)
            let sp = s.apply(a.startPoint), ep = s.apply(a.endPoint)
            // 镜像会反转方向：从终点逆时针转到起点
            let start = s.det > 0 ? angle(sp - c) : angle(ep - c)
            return .arc(ArcGeom(center: c, radius: a.radius * s.scale, start: start, sweep: a.sweep, sector: a.sector))
        case .angle(let a):
            let v = s.apply(a.vertex)
            let u = s.linear(Vec2(cos(a.start), sin(a.start)))
            return .angle(AngleGeom(vertex: v, start: angle(u), sweep: s.det > 0 ? a.sweep : -a.sweep,
                                    radius: a.radius, isRight: a.isRight))
        case .solid(let g):
            var n = g
            n.points = g.points.map(s.apply)
            n.segments = g.segments.map { var x = $0; x.a = s.apply($0.a); x.b = s.apply($0.b); return x }
            n.arcs = g.arcs.map { var x = $0; x.center = s.apply($0.center); x.u = s.linear($0.u); x.v = s.linear($0.v); return x }
            n.fill = g.fill.map(s.apply)
            return .solid(n)
        case .implicit(var f):
            f.map = f.map?.then(s) ?? s
            // 先反演再作相似变换 = 先作相似变换，再关于变过去的圆反演
            if let i = f.inversion { f.inversion = Inversion(center: s.apply(i.center), power: i.power * s.scale * s.scale) }
            return .implicit(f)
        case .function(let f):
            var n = f
            n.map = f.map?.then(s) ?? s
            return .function(n)
        case .fill(let f):
            return .fill(FillGeom(op: f.op, loops: f.loops.map { $0.map(s.apply) }))
        case .iterationCopies(var ig):
            ig.copies = ig.copies.map { copy in
                IterationCopy(level: copy.level, items: copy.items.map {
                    IterationItem(sourceID: $0.sourceID, geometry: $0.geometry.transformed(by: s))
                })
            }
            return .iterationCopies(ig)
        case .image(let g): return .image(g.mapped(by: s))
        case .axes, .slider, .ink, .button, .sequence, .grid, .undefined:
            return .undefined
        }
    }
}
