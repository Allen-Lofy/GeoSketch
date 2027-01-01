import Foundation

// MARK: - 文档

/// 一张画板：对象列表（始终保持拓扑序：父对象在子对象之前）+ 视图状态
public struct Sketch: Codable, Equatable, Sendable {
    public var formatVersion: Int = 1
    public var space: SpaceBoard? {
        didSet { formatVersion = space == nil ? 1 : 2 }
    }
    public var objects: [GeoObject] = []
    public var view: ViewState = ViewState()
    /// 画布底色。白色在导出时就是透明底
    public var background: RGBA = .white
    /// 正在编辑的用户模板（用模板编辑窗口打开时设置）
    public var templateID: UUID?
    /// 题目栏里的文字，公式写在 $…$ 里。没有题目是 nil
    public var problem: String?
    /// 整块画板用的样式；nil 是默认的“彩色”
    public var look: BoardStyle?

    public init(objects: [GeoObject] = [], view: ViewState = ViewState(), space: SpaceBoard? = nil) {
        self.space = space
        formatVersion = space == nil ? 1 : 2
        self.objects = objects
        self.view = view
    }
}

/// 视图：画布中心对应的世界坐标 + 缩放（每个数学单位对应多少屏幕点）
public struct ViewState: Codable, Equatable, Sendable {
    public var center: Vec2 = .zero
    public var scale: Double = 50
    public init(center: Vec2 = .zero, scale: Double = 50) {
        self.center = center
        self.scale = scale
    }
}

// MARK: - 对象

/// A′、A’、A' 是同一个名字：一律存成 A'，式子和脚本里写哪一种都找得到
public func plainPrimes(_ name: String) -> String {
    guard name.contains(where: { $0 == "′" || $0 == "’" || $0 == "ʹ" }) else { return name }
    return String(name.map { $0 == "′" || $0 == "’" || $0 == "ʹ" ? "'" : $0 })
}

public struct GeoObject: Codable, Equatable, Identifiable, Sendable {
    public var id: UUID
    public var name: String { didSet { name = plainPrimes(name) } }
    public var definition: Definition
    public var style: Style
    /// 换字得到的普通文本，可单独改，也可随图移动。
    public var imageOwner: UUID?
    public var polygonInfo: PolygonInfo?
    /// 输入区里写的原式（4x²+9y²=36）。只管显示，对不上现在的定义就不用
    public var typed: String?
    public var label: LabelSpec
    public var hidden: Bool = false
    /// 锁定：不能被拖动
    public var locked: Bool = false
    /// 动画设置（速度、方向……）。不为 nil 就是加进了运动控制台
    public var animation: AnimationSpec?
    /// 按条件显示；nil 是一直显示
    public var showWhen: ShowCondition?

    public init(id: UUID = UUID(), name: String, definition: Definition,
                style: Style? = nil, label: LabelSpec? = nil, hidden: Bool = false, locked: Bool = false) {
        self.id = id
        self.name = plainPrimes(name)
        self.definition = definition
        self.style = style ?? Style.default(for: definition)
        self.label = label ?? LabelSpec(visible: definition.kind == .point || definition.kind == .text)
        self.hidden = hidden
        self.locked = locked
    }

    public var kind: ObjectKind { definition.kind }
    public var parents: [UUID] { definition.dependencies }

    /// 实际显示的 LaTeX：自定义文本优先，否则用名字
    public var labelLatex: String {
        if let t = label.text, !t.isEmpty { return t }
        return name
    }
}

public enum ObjectKind: String, Codable, Sendable {
    case point, line, circle, polygon, axes, text
    case function, angle, solid
    case conic, arc, slider, locus
    case image, ink, button, iteration, sequence
    /// 放在画板上的网格、坐标轴（axes 是画板自己的坐标系）
    case grid
}

public enum TriangleCenterKind: String, Codable, CaseIterable, Sendable {
    case circumcenter, incenter, centroid, orthocenter
    public var title: String {
        switch self {
        case .circumcenter: return "外心"
        case .incenter: return "内心"
        case .centroid: return "重心"
        case .orthocenter: return "垂心"
        }
    }
    /// 习惯用的字母
    public var letter: String {
        switch self {
        case .circumcenter: return "O"
        case .incenter: return "I"
        case .centroid: return "G"
        case .orthocenter: return "H"
        }
    }
}

public enum LineKind: String, Codable, Sendable, CaseIterable {
    case segment, ray, line, vector
    /// 有两个端点（线段、向量）
    public var isFinite: Bool { self == .segment || self == .vector }
}

/// 对象的构造方式（持久化的部分）。几何位置由 Solver 根据它实时计算。
public enum Definition: Codable, Equatable, Sendable {
    // 点
    case freePoint(x: Double, y: Double)
    case pointOnLine(line: UUID, t: Double)
    case pointOnCircle(circle: UUID, angle: Double)
    case midpoint(a: UUID, b: UUID)
    case intersection(a: UUID, b: UUID, branch: Int)
    // 线
    case lineThrough(a: UUID, b: UUID, kind: LineKind)
    case perpendicular(line: UUID, point: UUID)
    case parallel(line: UUID, point: UUID)
    case perpendicularBisector(a: UUID, b: UUID)
    case angleBisector(a: UUID, vertex: UUID, c: UUID)
    /// 过点 point 的曲线 curve 的切线。点在曲线上时为该点处的切线；在曲线外时 branch 选第几条（按切点参数排序）
    case tangent(curve: UUID, point: UUID, branch: Int)
    /// 切线的切点
    case tangentPoint(tangent: UUID)
    // 圆
    case circle(center: UUID, through: UUID)
    case circle3(a: UUID, b: UUID, c: UUID)
    /// 圆心 + 半径（表达式，可用滑块变量）
    case circleRadius(center: UUID, radius: String)
    /// 以 AB 为一边、逆时针方向的正 n 边形的第 index 个顶点（A 为 0、B 为 1）
    case regularVertex(a: UUID, b: UUID, n: Int, index: Int)
    /// 线段 ab 的 n 等分点中的第 index 个（从 a 数起）
    /// 点 p 到直线 ab 的垂足；三点在同一个立体上时按空间里的垂直算
    case footPoint(p: UUID, a: UUID, b: UUID)
    case divisionPoint(a: UUID, b: UUID, n: Int, index: Int)
    /// 圆弧、圆的 n 等分点中的第 index 个；圆从 from 所在的方向（没有则为 x 轴正方向）开始
    case curveDivision(curve: UUID, n: Int, index: Int, from: UUID?)
    /// 几个封闭图形围出的填充区域
    case fillArea(op: FillOp, shapes: [UUID])
    /// 填充工具：curves 围成的若干块面。seeds 是各块里点过的位置，sides 是那块面在每条曲线的哪一侧（脚本里写的可以为空）
    case fillRegion(curves: [UUID], seeds: [Vec2], sides: [[Int]])
    /// 三角形的心（外心、内心、重心、垂心）
    case triangleCenter(a: UUID, b: UUID, c: UUID, kind: TriangleCenterKind)
    /// 三角形的内切圆
    case incircle(a: UUID, b: UUID, c: UUID)
    /// 圆规：以 center 为圆心、|AB| 为半径的圆
    case compassCircle(center: UUID, a: UUID, b: UUID)
    /// 函数图像的第 index 个零点 / 极值点（按 x 从小到大）
    case functionPoint(curve: UUID, kind: FunctionPointKind, index: Int)
    /// 曲线 upper 与 lower（省略时为 x 轴）之间、x ∈ [a, b] 的区域（a、b 为表达式）
    case region(upper: UUID, lower: UUID?, a: String, b: String)
    // 其他
    case polygon(points: [UUID])
    case axes(AxesSpec)
    case text(x: Double, y: Double)
    // 函数图像
    case function(expr: String, xMin: Double?, xMax: Double?)
    case piecewise(PiecewiseSpec)
    case parametric(x: String, y: String, tMin: Double, tMax: Double)
    case pointOnCurve(curve: UUID, t: Double)
    // 角标记（radius 为屏幕点）
    case angleMark(a: UUID, vertex: UUID, c: UUID, radius: Double)
    // 立体图形及其顶点
    case solid(SolidSpec)
    case solidVertex(solid: UUID, index: Int)
    /// 坐标轴对应的直线（axis 0 = x 轴，1 = y 轴），用于对坐标轴作垂线、求交点等
    case axisLine(axes: UUID, axis: Int)
    // 圆锥曲线
    case ellipse(f1: UUID, f2: UUID, through: UUID)
    case hyperbola(f1: UUID, f2: UUID, through: UUID)
    case parabola(focus: UUID, directrix: UUID)
    /// 标准方程：椭圆 / 双曲线 a、b；抛物线 a 为 p（y² = 2px）。h、k 为中心（顶点）；vertical 表示焦点在 y 轴方向
    case conicEquation(kind: ConicKind, a: String, b: String, h: String, k: String, vertical: Bool)
    /// 以 center 为圆心，从 start 逆时针到射线 center→end 的圆弧；sector 为扇形
    case arc(center: UUID, start: UUID, end: UUID, sector: Bool)
    /// 变换得到的像（kind 为原对象的类型）
    case transformed(source: UUID, transform: TransformSpec, kind: ObjectKind)
    /// 滑块：名字即变量名
    case slider(value: Double, min: Double, max: Double, step: Double, x: Double, y: Double)
    /// 轨迹：driver（线上的点或滑块）走遍取值范围时 tracer 的路径
    case locus(tracer: UUID, driver: UUID, samples: Int)
    /// 立体图形棱上的点：顶点 i、j 之间，比例 t
    case solidEdgePoint(solid: UUID, i: Int, j: Int, t: Double)
    /// 圆柱 / 圆锥 / 圆台表面上的点：方位角 angle 处的母线上，从下底（t = 0）到上底或顶点（t = 1）。
    /// t = 0 或 1 时在底面圆周上，拖动时沿圆周走；否则沿母线走。
    case solidSurfacePoint(solid: UUID, angle: Double, t: Double)
    /// 插入的图片
    case image(ImageSpec)
    /// 过三点的平面截多面体得到的截面
    case section(a: UUID, b: UUID, c: UUID)
    /// 极坐标给出的点：从 origin（nil 为坐标原点）出发，长 r、方向 angle 度（从 x 轴正方向逆时针）。r、angle 是表达式
    case polarPoint(origin: UUID?, r: String, angle: String)
    /// 坐标由式子决定的点：x、y 是表达式，可以用滑块、x(A)、dist(A,B)……
    case computedPoint(x: String, y: String)
    /// 隐函数曲线，省略等号时右边为 0
    case implicit(equation: String, polar: Bool)
    /// 极坐标方程 r = f(θ)，θ ∈ [tMin, tMax]（弧度）
    case polarCurve(expr: String, tMin: Double, tMax: Double)
    /// 调和点：直线 AB 上的 D，使 (A, B; C, D) = −1（C 不在 AB 上时取它在 AB 上的投影）
    case harmonicPoint(a: UUID, b: UUID, c: UUID)
    /// 调和线：共点直线 a、b、c 的第四调和线 d，(a, b; c, d) = −1
    case harmonicLine(a: UUID, b: UUID, c: UUID)
    /// 曲线（函数图像、参数曲线、极坐标曲线）从点 from 到点 to 的一段（修剪留下的部分）。nil 表示到曲线的端点；
    /// hintFrom、hintTo 是作的时候两点的参数，曲线自交、走好几圈时用来认出是哪一处
    case curvePiece(curve: UUID, from: UUID?, to: UUID?, hintFrom: Double, hintTo: Double)
    /// 手写批注（一笔的点列，世界坐标）
    case ink(InkSpec)
    /// 画布上的操作按钮
    case button(ButtonSpec)
    /// 迭代：把一段依赖原象点的构造按对应关系重复若干层
    case iteration(IterationSpec)
    /// 数列可视化（通项 / 递推、点列 / 折线 / 竖条 / 数轴 / 蛛网图、前 n 项和、极限带）
    case sequence(SequenceSpec)
    /// 放在画板上的网格、坐标轴
    case grid(GridSpec)

    public var kind: ObjectKind {
        switch self {
        case .freePoint, .pointOnLine, .pointOnCircle, .midpoint, .intersection, .pointOnCurve, .solidVertex, .solidEdgePoint, .solidSurfacePoint, .regularVertex, .functionPoint, .triangleCenter, .divisionPoint, .curveDivision, .footPoint, .polarPoint, .computedPoint, .harmonicPoint: return .point
        case .lineThrough, .perpendicular, .parallel, .perpendicularBisector, .angleBisector, .axisLine, .tangent, .harmonicLine: return .line
        case .tangentPoint: return .point
        case .circle, .circle3, .circleRadius, .incircle, .compassCircle: return .circle
        case .polygon, .region, .fillArea, .fillRegion: return .polygon
        case .axes: return .axes
        case .text: return .text
        case .function, .piecewise, .parametric, .implicit, .polarCurve, .curvePiece: return .function
        case .angleMark: return .angle
        case .solid: return .solid
        case .ellipse, .hyperbola, .parabola, .conicEquation: return .conic
        case .arc: return .arc
        case .transformed(_, _, let k): return k
        case .slider: return .slider
        case .locus: return .locus
        case .section: return .polygon
        case .image: return .image
        case .ink: return .ink
        case .button: return .button
        case .iteration: return .iteration
        case .sequence: return .sequence
        case .grid: return .grid
        }
    }

    public var dependencies: [UUID] {
        switch self {
        case .freePoint, .computedPoint, .axes, .text, .function, .piecewise, .parametric, .solid, .conicEquation, .slider, .image, .implicit, .polarCurve, .ink, .sequence, .grid: return []
        case .polarPoint(let o, _, _): return o.map { [$0] } ?? []
        case .harmonicPoint(let a, let b, let c), .harmonicLine(let a, let b, let c): return [a, b, c]
        case .curvePiece(let c, let f, let t, _, _): return [c] + [f, t].compactMap { $0 }
        case .ellipse(let a, let b, let c), .hyperbola(let a, let b, let c), .arc(let a, let b, let c, _), .section(let a, let b, let c):
            return [a, b, c]
        case .parabola(let f, let d): return [f, d]
        case .transformed(let s, let t, _): return [s] + t.dependencies
        case .locus(let t, let d, _): return [t, d]
        case .solidEdgePoint(let s, _, _, _), .solidSurfacePoint(let s, _, _): return [s]
        case .pointOnCurve(let c, _): return [c]
        case .solidVertex(let s, _): return [s]
        case .axisLine(let a, _): return [a]
        case .angleMark(let a, let v, let c, _): return [a, v, c]
        case .pointOnLine(let l, _): return [l]
        case .pointOnCircle(let c, _): return [c]
        case .midpoint(let a, let b), .intersection(let a, let b, _),
             .lineThrough(let a, let b, _), .perpendicularBisector(let a, let b),
             .circle(let a, let b):
            return [a, b]
        case .perpendicular(let l, let p), .parallel(let l, let p): return [l, p]
        case .angleBisector(let a, let v, let c): return [a, v, c]
        case .tangent(let c, let p, _): return [c, p]
        case .tangentPoint(let t): return [t]
        case .circle3(let a, let b, let c): return [a, b, c]
        case .circleRadius(let c, _): return [c]
        case .regularVertex(let a, let b, _, _), .divisionPoint(let a, let b, _, _): return [a, b]
        case .curveDivision(let c, _, _, let f): return [c] + (f.map { [$0] } ?? [])
        case .fillArea(_, let s): return s
        case .fillRegion(let c, _, _): return c
        case .functionPoint(let c, _, _): return [c]
        case .footPoint(let p, let a, let b): return [p, a, b]
        case .triangleCenter(let a, let b, let c, _), .incircle(let a, let b, let c): return [a, b, c]
        case .compassCircle(let o, let a, let b): return [o, a, b]
        case .region(let u, let l, _, _): return [u] + (l.map { [$0] } ?? [])
        case .polygon(let pts): return pts
        case .button(let spec): return spec.dependencies
        case .iteration(let spec): return spec.dependencies
        }
    }

    /// 可以被直接拖动的“自由”对象
    public var isFree: Bool {
        switch self {
        case .freePoint, .text, .solid, .slider, .image, .ink, .button, .grid: return true
        default: return false
        }
    }

    /// 把引用的 id 按映射替换（插入模板时用）
    public func remapped(_ m: [UUID: UUID]) -> Definition {
        func r(_ id: UUID) -> UUID { m[id] ?? id }
        switch self {
        case .freePoint, .computedPoint, .axes, .text, .function, .piecewise, .parametric, .solid, .conicEquation, .slider, .image, .implicit, .polarCurve, .ink, .sequence, .grid: return self
        case .polarPoint(let o, let rr, let a): return .polarPoint(origin: o.map(r), r: rr, angle: a)
        case .harmonicPoint(let a, let b, let c): return .harmonicPoint(a: r(a), b: r(b), c: r(c))
        case .harmonicLine(let a, let b, let c): return .harmonicLine(a: r(a), b: r(b), c: r(c))
        case .curvePiece(let c, let f, let t, let h0, let h1): return .curvePiece(curve: r(c), from: f.map(r), to: t.map(r), hintFrom: h0, hintTo: h1)
        case .ellipse(let a, let b, let c): return .ellipse(f1: r(a), f2: r(b), through: r(c))
        case .hyperbola(let a, let b, let c): return .hyperbola(f1: r(a), f2: r(b), through: r(c))
        case .parabola(let f, let d): return .parabola(focus: r(f), directrix: r(d))
        case .arc(let a, let b, let c, let s): return .arc(center: r(a), start: r(b), end: r(c), sector: s)
        case .transformed(let s, let t, let k): return .transformed(source: r(s), transform: t.remapped(m), kind: k)
        case .locus(let t, let d, let n): return .locus(tracer: r(t), driver: r(d), samples: n)
        case .solidEdgePoint(let s, let i, let j, let t): return .solidEdgePoint(solid: r(s), i: i, j: j, t: t)
        case .solidSurfacePoint(let s, let a, let t): return .solidSurfacePoint(solid: r(s), angle: a, t: t)
        case .section(let a, let b, let c): return .section(a: r(a), b: r(b), c: r(c))
        case .pointOnCurve(let c, let t): return .pointOnCurve(curve: r(c), t: t)
        case .solidVertex(let sid, let i): return .solidVertex(solid: r(sid), index: i)
        case .axisLine(let a, let i): return .axisLine(axes: r(a), axis: i)
        case .angleMark(let a, let v, let c, let rad): return .angleMark(a: r(a), vertex: r(v), c: r(c), radius: rad)
        case .pointOnLine(let l, let t): return .pointOnLine(line: r(l), t: t)
        case .pointOnCircle(let c, let a): return .pointOnCircle(circle: r(c), angle: a)
        case .midpoint(let a, let b): return .midpoint(a: r(a), b: r(b))
        case .intersection(let a, let b, let br): return .intersection(a: r(a), b: r(b), branch: br)
        case .lineThrough(let a, let b, let k): return .lineThrough(a: r(a), b: r(b), kind: k)
        case .perpendicular(let l, let p): return .perpendicular(line: r(l), point: r(p))
        case .parallel(let l, let p): return .parallel(line: r(l), point: r(p))
        case .perpendicularBisector(let a, let b): return .perpendicularBisector(a: r(a), b: r(b))
        case .angleBisector(let a, let v, let c): return .angleBisector(a: r(a), vertex: r(v), c: r(c))
        case .tangent(let c, let p, let b): return .tangent(curve: r(c), point: r(p), branch: b)
        case .tangentPoint(let t): return .tangentPoint(tangent: r(t))
        case .circleRadius(let c, let rad): return .circleRadius(center: r(c), radius: rad)
        case .regularVertex(let a, let b, let n, let i): return .regularVertex(a: r(a), b: r(b), n: n, index: i)
        case .footPoint(let p, let a, let b): return .footPoint(p: r(p), a: r(a), b: r(b))
        case .divisionPoint(let a, let b, let n, let i): return .divisionPoint(a: r(a), b: r(b), n: n, index: i)
        case .curveDivision(let c, let n, let i, let f): return .curveDivision(curve: r(c), n: n, index: i, from: f.map(r))
        case .fillArea(let op, let s): return .fillArea(op: op, shapes: s.map(r))
        case .fillRegion(let c, let p, let sd): return .fillRegion(curves: c.map(r), seeds: p, sides: sd)
        case .functionPoint(let c, let k, let i): return .functionPoint(curve: r(c), kind: k, index: i)
        case .triangleCenter(let a, let b, let c, let k): return .triangleCenter(a: r(a), b: r(b), c: r(c), kind: k)
        case .incircle(let a, let b, let c): return .incircle(a: r(a), b: r(b), c: r(c))
        case .compassCircle(let o, let a, let b): return .compassCircle(center: r(o), a: r(a), b: r(b))
        case .region(let u, let l, let a, let b): return .region(upper: r(u), lower: l.map(r), a: a, b: b)
        case .circle(let c, let t): return .circle(center: r(c), through: r(t))
        case .circle3(let a, let b, let c): return .circle3(a: r(a), b: r(b), c: r(c))
        case .polygon(let pts): return .polygon(points: pts.map(r))
        case .button(let spec): return .button(spec.remapped(m))
        case .iteration(let spec): return .iteration(spec.remapped(m))
        }
    }

    /// 平移自由对象（拖动整体时用）
    public func translated(by d: Vec2) -> Definition {
        switch self {
        case .freePoint(let x, let y): return .freePoint(x: x + d.x, y: y + d.y)
        case .text(let x, let y): return .text(x: x + d.x, y: y + d.y)
        case .solid(var spec): spec.origin += d; return .solid(spec)
        case .image(var spec): spec.center += d; return .image(spec)
        case .ink(var spec): spec.points = spec.points.map { $0 + d }; return .ink(spec)
        case .slider(let v, let lo, let hi, let st, let x, let y):
            return .slider(value: v, min: lo, max: hi, step: st, x: x + d.x, y: y + d.y)
        case .grid(var spec): spec.origin += d; return .grid(spec)
        case .button(var spec):
            spec.x += d.x; spec.y += d.y; return .button(spec)
        default: return self
        }
    }
}

/// 原图左下角为 (0,0)，右上角为 (1,1)，与图片在画板上的位置、角度无关。
public struct ImageBox: Codable, Equatable, Sendable {
    public var lo, hi: Vec2
    public init(_ a: Vec2, _ b: Vec2) {
        lo = Vec2(min(a.x, b.x), min(a.y, b.y))
        hi = Vec2(max(a.x, b.x), max(a.y, b.y))
    }
    public static let full = Self(.zero, Vec2(1, 1))
    public var size: Vec2 { hi - lo }
    public var middle: Vec2 { (lo + hi) / 2 }
    public var valid: Bool { lo.x >= 0 && lo.y >= 0 && hi.x <= 1 && hi.y <= 1 && size.x > 1e-6 && size.y > 1e-6 }
    public func clamp(_ p: Vec2) -> Vec2 { Vec2(min(hi.x, max(lo.x, p.x)), min(hi.y, max(lo.y, p.y))) }
    public func corners() -> [Vec2] { [lo, Vec2(hi.x, lo.y), hi, Vec2(lo.x, hi.y)] }
}

public struct ImagePatch: Codable, Equatable, Sendable {
    public enum Shape: Codable, Equatable, Sendable {
        case box(ImageBox)
        case stroke(points: [Vec2], radius: Vec2)
    }
    public var shape: Shape
    public var color: RGBA
    public init(_ shape: Shape, color: RGBA) { self.shape = shape; self.color = color }
}

/// 图片：中心和大小用数学单位，随画面一起缩放
public struct ImageSpec: Codable, Equatable, Sendable {
    public var center: Vec2
    public var width: Double
    public var height: Double
    public var opacity: Double
    /// 逆时针角度（度）。旧图片没有这个字段，三维场景只用自己的视角。
    public var angle: Double?
    public var radians: Double { space == nil ? (angle ?? 0).truncatingRemainder(dividingBy: 360) * .pi / 180 : 0 }
    /// 中心和尺寸描述可见部分。原图数据始终保留。
    public var crop: ImageBox?
    public var patches: [ImagePatch]?
    public var visibleBox: ImageBox { if let crop, crop.valid { return crop }; return .full }
    public var edited: Bool { crop != nil || patches?.isEmpty == false }

    public func world(_ p: Vec2) -> Vec2 {
        let box = visibleBox, d = p - box.middle
        let axis = Vec2(cos(radians), sin(radians))
        return center + axis * (width * d.x / box.size.x) + axis.perp * (height * d.y / box.size.y)
    }

    public func local(_ p: Vec2) -> Vec2 {
        let box = visibleBox, d = p - center
        let axis = Vec2(cos(radians), sin(radians))
        return box.middle + Vec2(d.dot(axis) * box.size.x / width, d.dot(axis.perp) * box.size.y / height)
    }

    public mutating func setCrop(_ box: ImageBox) {
        guard box.valid, space == nil else { return }
        let old = visibleBox
        center = world(box.middle)
        width *= box.size.x / old.size.x
        height *= box.size.y / old.size.y
        crop = box == .full ? nil : box
    }

    /// PNG 或 JPEG
    public var data: Data
    /// 三维场景：不是图片，而是从三维画板放进来的图（data 为空），按这个场景和它的视角画
    public var space: SpaceScene?
    /// 三维画板里改了同一个场景（编号相同）时要不要跟着变
    public enum Follow: String, Codable, CaseIterable, Sendable {
        /// 图形跟着变，视角用自己的；图形和视角都跟着变
        case figure, all
    }
    public var follow: Follow?
    public init(center: Vec2, width: Double, height: Double, opacity: Double = 1, data: Data, space: SpaceScene? = nil, angle: Double? = nil) {
        self.angle = space == nil ? angle : nil
        self.center = center; self.width = width; self.height = height; self.opacity = opacity; self.data = data; self.space = space
    }
    public var lo: Vec2 { center - Vec2(width, height) / 2 }
    public var hi: Vec2 { center + Vec2(width, height) / 2 }
}

/// 手写批注的一笔：世界坐标点列 + 是否为荧光笔（半透明、更粗、画在几何图形下面）
public struct InkSpec: Codable, Equatable, Sendable {
    public var points: [Vec2]
    public var highlighter: Bool = false

    public init(points: [Vec2], highlighter: Bool = false) {
        self.points = points
        self.highlighter = highlighter
    }

    private enum CodingKeys: String, CodingKey { case points, highlighter }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        points = try c.decode([Vec2].self, forKey: .points)
        highlighter = try c.decodeIfPresent(Bool.self, forKey: .highlighter) ?? false
    }

    /// Ramer–Douglas–Peucker 折线化简（tolerance 为世界坐标容差）
    public static func simplify(_ pts: [Vec2], tolerance: Double) -> [Vec2] {
        guard pts.count > 2, tolerance > 0 else { return pts }
        var keep = [Bool](repeating: false, count: pts.count)
        keep[0] = true
        keep[pts.count - 1] = true
        var stack = [(0, pts.count - 1)]
        while let (a, b) = stack.popLast() {
            guard b > a + 1 else { continue }
            let p = pts[a], q = pts[b]
            let d = q - p
            let len2 = d.lengthSquared
            var best = -1.0
            var idx = a
            for i in (a + 1)..<b {
                let dist: Double
                if len2 < 1e-24 {
                    dist = pts[i].distance(to: p)
                } else {
                    let t = max(0, min(1, (pts[i] - p).dot(d) / len2))
                    dist = pts[i].distance(to: p + d * t)
                }
                if dist > best {
                    best = dist
                    idx = i
                }
            }
            if best > tolerance {
                keep[idx] = true
                stack.append((a, idx))
                stack.append((idx, b))
            }
        }
        return pts.indices.filter { keep[$0] }.map { pts[$0] }
    }
}

/// 坐标轴上能拖动、改字的文字：原点、两个轴名
public enum AxisText: String, CaseIterable, Sendable { case origin, x, y }

/// 这些文字相对默认位置挪了多少（屏幕点，y 向上）、字号（0 为默认）
public struct AxisTextStyle: Codable, Equatable, Sendable {
    public var offset: Vec2 = .zero
    public var size: Double = 0
    public init(offset: Vec2 = .zero, size: Double = 0) { self.offset = offset; self.size = size }
}

public struct AxesSpec: Codable, Equatable, Sendable {
    public var showGrid: Bool = true
    public var showTicks: Bool = true
    public var showNumbers: Bool = true
    public var showArrows: Bool = true
    /// 刻度间距（数学单位），0 表示根据缩放自动选择
    public var tickStep: Double = 0
    /// 纵轴的刻度间距，0 同样表示自动，和横轴无关
    public var yTickStep: Double = 0
    /// 输入间距时写的式子（113/335、1+\sqrt{2}），刻度照它精确地标；直接写的小数为空
    public var tickText: String = ""
    public var yTickText: String = ""
    /// 存进文件的记号：没有它的是旧文件，那时纵轴空着表示和横轴一样（读入时换算，见 Compat）
    private(set) var ownSteps = true
    public var xLabel: String = "x"
    public var yLabel: String = "y"
    public var showOrigin: Bool = true
    /// 原点的字（LaTeX）
    public var originLabel: String = "O"
    public var originStyle = AxisTextStyle()
    public var xLabelStyle = AxisTextStyle()
    public var yLabelStyle = AxisTextStyle()
    /// 坐标轴上的字的大小（倍数）。旧文件是 1
    public var textScale = 1.25
    /// 极坐标系：网格画成同心圆和每 15° 一条的射线，圆周外标角度；只打开 x 轴时画正向极轴
    public var polar: Bool = false
    public var showXAxis: Bool = true
    public var showYAxis: Bool = true
    /// 有限延伸：轴只画到 [min, max]（数学单位），端点可以拖动；否则一直画到画面边缘
    public var xFinite: Bool = false
    public var yFinite: Bool = false
    public var xMin: Double = -5
    public var xMax: Double = 5
    public var yMin: Double = -4
    public var yMax: Double = 4
    public init(showGrid: Bool = true, showTicks: Bool = true, showNumbers: Bool = true,
                showArrows: Bool = true, tickStep: Double = 0,
                xLabel: String = "x", yLabel: String = "y", showOrigin: Bool = true,
                showXAxis: Bool = true, showYAxis: Bool = true) {
        self.showGrid = showGrid; self.showTicks = showTicks; self.showNumbers = showNumbers
        self.showArrows = showArrows; self.tickStep = tickStep
        implyY()
        self.xLabel = xLabel; self.yLabel = yLabel; self.showOrigin = showOrigin
        self.showXAxis = showXAxis; self.showYAxis = showYAxis
    }

    public subscript(style t: AxisText) -> AxisTextStyle {
        get { switch t { case .origin: return originStyle; case .x: return xLabelStyle; case .y: return yLabelStyle } }
        set { switch t { case .origin: originStyle = newValue; case .x: xLabelStyle = newValue; case .y: yLabelStyle = newValue } }
    }
    public subscript(text t: AxisText) -> String {
        get { switch t { case .origin: return originLabel; case .x: return xLabel; case .y: return yLabel } }
        set { switch t { case .origin: originLabel = newValue; case .x: xLabel = newValue; case .y: yLabel = newValue } }
    }
}

// MARK: - 分段函数与周期延拓

/// 分段函数的单段定义：表达式 expr 及其定义域区间（lo / hi 为空表示 −∞ / +∞）
public struct PiecewisePiece: Codable, Equatable, Sendable {
    public var expr: String
    public var lo: String
    public var hi: String
    public var loClosed: Bool
    public var hiClosed: Bool

    public init(expr: String, lo: String = "", hi: String = "", loClosed: Bool = true, hiClosed: Bool = false) {
        self.expr = expr
        self.lo = lo
        self.hi = hi
        self.loClosed = loClosed
        self.hiClosed = hiClosed
    }
}

/// 旧版周期延拓方向，仅供迁移
public enum PeriodicExtend: String, Codable, Equatable, CaseIterable, Sendable {
    /// 左右两边延拓（所有整数周期）
    case both
    /// 只向右延拓（从基准起点开始，k ≥ 0）
    case right
}

/// 分段函数定义（含可选周期延拓与端点圆点开关）
public struct PiecewiseSpec: Codable, Equatable, Sendable {
    public var pieces: [PiecewisePiece]
    public var periodLo, periodHi: String
    public var periodLoClosed, periodHiClosed: Bool
    public var rangeLo, rangeHi: String
    public var showEndpoints: Bool

    public init(pieces: [PiecewisePiece], periodLo: String = "", periodHi: String = "",
                periodLoClosed: Bool = true, periodHiClosed: Bool = false,
                rangeLo: String = "", rangeHi: String = "", showEndpoints: Bool = true) {
        self.pieces = pieces
        self.periodLo = periodLo.trimmingCharacters(in: .whitespacesAndNewlines)
        self.periodHi = periodHi.trimmingCharacters(in: .whitespacesAndNewlines)
        self.periodLoClosed = periodLoClosed
        self.periodHiClosed = periodHiClosed
        self.rangeLo = rangeLo.trimmingCharacters(in: .whitespacesAndNewlines)
        self.rangeHi = rangeHi.trimmingCharacters(in: .whitespacesAndNewlines)
        self.showEndpoints = showEndpoints
    }

    /// 旧文件和脚本共用迁移逻辑。保留含滑块的最小值表达式，滑块交叉时起点仍会跟随。
    public init(pieces: [PiecewisePiece], period: String, extend: PeriodicExtend = .both, showEndpoints: Bool = true) {
        self.init(pieces: pieces, showEndpoints: showEndpoints)
        let t = period.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !t.isEmpty else { return }
        let starts = pieces.map { $0.lo.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }
        let values = starts.compactMap(Double.init)
        if values.count == starts.count {
            periodLo = values.indices.min { values[$0] < values[$1] }.map { starts[$0] } ?? "0"
        } else {
            periodLo = starts.count == 1 ? starts[0] : "min(\(starts.joined(separator: ",")))"
        }
        if let a = Double(periodLo), let length = Double(t), let end = Int64(exactly: a + length) {
            periodHi = String(end)
        } else {
            periodHi = periodLo == "0" ? t : "(\(periodLo))+(\(t))"
        }
        if extend == .right { rangeLo = periodLo }
    }

    public var hasPeriodInput: Bool { !periodLo.isEmpty || !periodHi.isEmpty }

    public var periodInterval: String {
        guard hasPeriodInput else { return "" }
        return (periodLoClosed ? "[" : "(") + periodLo + "," + periodHi + (periodHiClosed ? "]" : ")")
    }

    private enum LegacyKeys: String, CodingKey { case period, extend }
    private enum CodingKeys: String, CodingKey {
        case pieces, periodLo, periodHi, periodLoClosed, periodHiClosed, rangeLo, rangeHi, showEndpoints
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let pieces = try c.decode([PiecewisePiece].self, forKey: .pieces)
        let show = try c.decodeIfPresent(Bool.self, forKey: .showEndpoints) ?? true
        let old = try decoder.container(keyedBy: LegacyKeys.self)
        if !c.contains(.periodLo), !c.contains(.periodHi), let t = try old.decodeIfPresent(String.self, forKey: .period) {
            try self.init(pieces: pieces, period: t, extend: old.decodeIfPresent(PeriodicExtend.self, forKey: .extend) ?? .both,
                          showEndpoints: show)
        } else {
            try self.init(pieces: pieces, periodLo: c.decodeIfPresent(String.self, forKey: .periodLo) ?? "",
                          periodHi: c.decodeIfPresent(String.self, forKey: .periodHi) ?? "",
                          periodLoClosed: c.decodeIfPresent(Bool.self, forKey: .periodLoClosed) ?? true,
                          periodHiClosed: c.decodeIfPresent(Bool.self, forKey: .periodHiClosed) ?? false,
                          rangeLo: c.decodeIfPresent(String.self, forKey: .rangeLo) ?? "",
                          rangeHi: c.decodeIfPresent(String.self, forKey: .rangeHi) ?? "", showEndpoints: show)
        }
    }

    /// 默认两段：x² (x < 0)，2x + 1 (x ≥ 0)
    public static let defaultPieces: [PiecewisePiece] = [
        PiecewisePiece(expr: "x^2", lo: "", hi: "0", loClosed: false, hiClosed: false),
        PiecewisePiece(expr: "2x+1", lo: "0", hi: "", loClosed: true, hiClosed: false),
    ]

    /// 生成 LaTeX 预览 / 标注文本（\begin{cases}...\end{cases}；有周期时在下方加一行“周期为 T”）
    public func previewLatex(name: String = "f") -> String {
        func tex(_ s: String) -> String {
            let trimmed = s.trimmingCharacters(in: .whitespacesAndNewlines)
            return (try? ExprParser.parse(trimmed).latex) ?? trimmed
        }
        let rows: [String] = pieces.map { p in
            let exprTex = tex(p.expr)
            let lo = p.lo.trimmingCharacters(in: .whitespacesAndNewlines)
            let hi = p.hi.trimmingCharacters(in: .whitespacesAndNewlines)
            let cond: String
            switch (lo.isEmpty, hi.isEmpty) {
            case (true, true):
                cond = #"x\in\mathbb{R}"#
            case (true, false):
                cond = (p.hiClosed ? #"x\le "# : "x<") + tex(hi)
            case (false, true):
                cond = (p.loClosed ? #"x\ge "# : "x>") + tex(lo)
            case (false, false):
                if lo == hi && p.loClosed && p.hiClosed {
                    cond = "x=" + tex(lo)
                } else {
                    let lOp = p.loClosed ? #"\le "# : "<"
                    let rOp = p.hiClosed ? #"\le "# : "<"
                    cond = "\(tex(lo))\(lOp)x\(rOp)\(tex(hi))"
                }
            }
            return "\(exprTex), & \(cond)"
        }
        let body = "\(name)(x)=\\begin{cases} \(rows.joined(separator: " \\\\ ")) \\end{cases}"
        guard !periodLo.isEmpty, !periodHi.isEmpty else { return body }
        let span = (periodLoClosed ? "[" : "(") + tex(periodLo) + ", " + tex(periodHi) + (periodHiClosed ? "]" : ")")
        // 标注中保留滑块表达式，避免滑块变化后显示过期的数值。
        let length: String
        if let a = Double(periodLo), let b = Double(periodHi) {
            let value = AxesLayoutFormat.format(b - a, decimals: 10)
            length = value == "0" && b != a ? "(\(tex(periodHi)))-(\(tex(periodLo)))" : value
        } else {
            length = periodLo == "0" ? tex(periodHi) : "(\(tex(periodHi)))-(\(tex(periodLo)))"
        }
        // 用外层花括号包住第二行，避免中英分段器把公式拆断。
        return #"\begin{gathered} "# + body + #" \\ {\text{周期为 } "# + length
            + #"\text{（以 } "# + span + #" \text{ 为一个周期）}} \end{gathered}"#
    }
}

// MARK: - 样式与标注

public struct RGBA: Codable, Equatable, Hashable, Sendable {
    public var r, g, b, a: Double
    public init(_ r: Double, _ g: Double, _ b: Double, _ a: Double = 1) {
        self.r = r; self.g = g; self.b = b; self.a = a
    }
    public static let white = RGBA(1, 1, 1)
    /// 黑就是纯黑。以前用深灰、深蓝灰，打印机要靠网点去凑，细线和小字会发虚
    public static let black = RGBA(0, 0, 0)
    public static let ink = RGBA(0, 0, 0)
    /// 旧文件里的那两种深灰，读进来换成纯黑
    var printable: RGBA { self == RGBA(0.1, 0.1, 0.12, a) || self == RGBA(0.16, 0.18, 0.24, a) ? RGBA(0, 0, 0, a) : self }
    public static let blue = RGBA(0.13, 0.40, 0.85)
    public static let gray = RGBA(0.35, 0.35, 0.38)
    public static let red = RGBA(0.85, 0.22, 0.2)
    public static let brown = RGBA(0.72, 0.45, 0.15)
}

public enum DashStyle: String, Codable, Sendable, CaseIterable {
    case solid, dashed, dotted
}

/// 填充样式：纯色，或黑白讲义常用的线条图案。图案时“填充”透明度控制线的深浅
public enum FillPattern: String, Codable, Sendable, CaseIterable {
    case solid, hatch, backHatch, crossHatch, horizontal, vertical, dots

    public var title: String {
        switch self {
        case .solid: return "纯色"
        case .hatch: return "斜线 ／"
        case .backHatch: return "斜线 ＼"
        case .crossHatch: return "交叉线"
        case .horizontal: return "横线"
        case .vertical: return "竖线"
        case .dots: return "点"
        }
    }
}

public struct Style: Codable, Equatable, Sendable {
    public var color: RGBA
    /// 新画的线、点的默认粗细。图放进 Word 常常要缩到一半，太细了打印不清楚
    public static let standardWidth = 2.0, standardPoint = 4.5
    public var lineWidth: Double = standardWidth
    public var dash: DashStyle = .solid
    /// 点的半径（屏幕点）
    public var pointSize: Double = standardPoint
    /// 多边形 / 圆的填充不透明度（0 = 不填充）
    public var fillOpacity: Double = 0
    /// 标记数：线段上的等长短线、角标记的弧数（0 = 无）
    public var marks: Int = 0
    /// 点：是否画圆点。不画时点仍然存在，可以拖动（和“隐藏”不同）
    public var showDot: Bool = true
    public var hollow = false
    public var pointOutline = RGBA.black

    /// 空心点遮住下方线条，画布和导出共用相同的底色。
    public func pointFill(on background: RGBA) -> RGBA { hollow ? background : color }
    /// 向量箭头的大小（倍数）
    public var arrowSize: Double = 1
    /// 填充样式（纯色、斜线、交叉线……）
    public var pattern: FillPattern = .solid
    /// 角标记：90° 时画不画直角符号；nil 为跟随设置
    public var rightAngle: Bool? = nil

    public init(color: RGBA, lineWidth: Double = standardWidth, dash: DashStyle = .solid,
                pointSize: Double = standardPoint, fillOpacity: Double = 0, marks: Int = 0,
                showDot: Bool = true, arrowSize: Double = 1, pattern: FillPattern = .solid) {
        self.color = color; self.lineWidth = lineWidth; self.dash = dash
        self.pointSize = pointSize; self.fillOpacity = fillOpacity; self.marks = marks
        self.showDot = showDot; self.arrowSize = arrowSize; self.pattern = pattern
    }

    public static func `default`(for def: Definition) -> Style {
        switch def {
        case .freePoint, .pointOnLine, .pointOnCircle:
            return Style(color: .blue, pointSize: standardPoint)
        case .midpoint, .intersection, .tangentPoint, .regularVertex, .divisionPoint, .curveDivision, .footPoint, .harmonicPoint, .polarPoint, .computedPoint:
            return Style(color: .gray, pointSize: 4)
        case .functionPoint:
            return Style(color: .red, pointSize: 4)
        case .triangleCenter:
            return Style(color: .red, pointSize: standardPoint)
        case .region, .fillArea, .fillRegion:
            return Style(color: .blue, lineWidth: 0, fillOpacity: 0.25)
        case .polygon:
            return Style(color: .brown, lineWidth: standardWidth, fillOpacity: 0.15)
        case .axes:
            return Style(color: .ink, lineWidth: 1.4)
        case .grid(let s):
            return s.hasAxes ? Style(color: .ink, lineWidth: 1.6) : Style(color: RGBA(0.6, 0.64, 0.7), lineWidth: 1)
        case .text:
            return Style(color: .black)
        case .function, .piecewise, .parametric, .implicit, .polarCurve, .curvePiece:
            return Style(color: .blue, lineWidth: 2.6)
        case .pointOnCurve:
            return Style(color: .blue, pointSize: standardPoint)
        case .angleMark:
            return Style(color: .red, lineWidth: 1.6, fillOpacity: 0, marks: 1)   // [改动] 角标记默认不填充
        case .solid:
            return Style(color: .ink, lineWidth: standardWidth)
        case .solidVertex:
            return Style(color: .ink, pointSize: 3)
        case .solidEdgePoint, .solidSurfacePoint:
            return Style(color: .blue, pointSize: 4)
        case .ellipse, .hyperbola, .parabola, .conicEquation:
            return Style(color: RGBA(0.55, 0.25, 0.75), lineWidth: 2.6)
        case .arc(_, _, _, let sector):
            return Style(color: .ink, lineWidth: standardWidth, fillOpacity: sector ? 0.15 : 0)
        case .slider:
            return Style(color: .blue, lineWidth: 2)
        case .locus:
            return Style(color: RGBA(0.9, 0.45, 0.1), lineWidth: 2.6)
        case .section:
            return Style(color: .red, lineWidth: standardWidth, fillOpacity: 0.18)
        case .ink(let spec):
            return Style(color: spec.highlighter ? RGBA(0.95, 0.75, 0.1) : .red, lineWidth: 2.5)
        case .button:
            return Style(color: .ink, lineWidth: 1)
        case .iteration:
            return Style(color: .ink, lineWidth: standardWidth)
        case .sequence:
            return Style(color: .blue, lineWidth: standardWidth, pointSize: 4)
        default:
            return Style(color: .ink, lineWidth: standardWidth)
        }
    }
}

public struct LabelSpec: Codable, Equatable, Sendable {
    /// 标签、角标注的默认字号
    public static let standardSize = 20.0, angleSize = 17.0
    /// LaTeX 文本；nil 或空表示使用对象名字
    public var text: String?
    public var visible: Bool
    /// 相对锚点的偏移（屏幕点，y 向上）
    public var offset: Vec2
    public var fontSize: Double
    /// 标注颜色；nil 表示默认（墨黑色）
    public var color: RGBA?
    /// 自动避让：根据连到这个点的线自动选择标注位置（offset 不再使用）。手动拖动标注后关闭。
    public var auto: Bool = false

    public init(text: String? = nil, visible: Bool = true, offset: Vec2 = Vec2(6, 6),
                fontSize: Double = standardSize, color: RGBA? = nil, auto: Bool = false) {
        self.text = text; self.visible = visible; self.offset = offset
        self.fontSize = fontSize; self.color = color; self.auto = auto
    }
}
