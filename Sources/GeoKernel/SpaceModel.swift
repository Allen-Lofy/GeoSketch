import Foundation

public struct SpaceBoard: Codable, Equatable, Sendable {
    public var scenes: [SpaceScene]
    public var current: Int

    public init(scenes: [SpaceScene] = [SpaceScene()],
                current: Int = 0) {
        self.scenes = scenes
        self.current = current
    }

    enum CodingKeys: String, CodingKey { case scenes, current }
    public init(from decoder: Decoder) throws {
        self.init()
        let c = try decoder.container(keyedBy: CodingKeys.self)
        scenes = try c.decodeIfPresent([SpaceScene].self, forKey: .scenes) ?? scenes
        current = try c.decodeIfPresent(Int.self, forKey: .current) ?? current
    }
}

public struct SpaceScene: Codable, Equatable, Sendable, Identifiable {
    public var id: UUID
    public var name: String
    public var objects: [SpaceObject]
    public var view: SpaceView
    public var axes: SpaceAxes
    /// 运动控制台里的东西
    public var motion: [SpaceTrack] = []

    public init(id: UUID = UUID(),
                name: String = "场景 1",
                objects: [SpaceObject] = [],
                view: SpaceView = SpaceView(),
                axes: SpaceAxes = SpaceAxes()) {
        self.id = id
        self.name = name
        self.objects = objects
        self.view = view
        self.axes = axes
    }

    enum CodingKeys: String, CodingKey { case id, name, objects, view, axes, motion }
    public init(from decoder: Decoder) throws {
        self.init()
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decodeIfPresent(UUID.self, forKey: .id) ?? id
        name = try c.decodeIfPresent(String.self, forKey: .name) ?? name
        objects = try c.decodeIfPresent([SpaceObject].self, forKey: .objects) ?? objects
        view = try c.decodeIfPresent(SpaceView.self, forKey: .view) ?? view
        axes = try c.decodeIfPresent(SpaceAxes.self, forKey: .axes) ?? axes
        motion = try c.decodeIfPresent([SpaceTrack].self, forKey: .motion) ?? motion
    }

    /// 点和线依次用 A…Z、a…z，下一轮加 _1；面（含截面）用 p1 起，立体用 c1 起。
    /// 滑块和线共用小写名字，优先用常见参数名。所有类别统一避重。
    public func nextName(for definition: SpaceDefinition, excluding reserved: Set<String> = []) -> String {
        let used = reserved.union(objects.map(\.name))
        let letters: [String]
        switch definition.kind {
        case .point where { if case .sphereCenter = definition { return true }; return false }(): letters = ["O"]
        case .point: letters = "ABCDEFGHIJKLMNOPQRSTUVWXYZ".map(String.init)
        case .line: letters = "abcdefghijklmnopqrstuvwxyz".map(String.init)
        case .slider: letters = "abkmnpqrsuvw".map(String.init)
        default:
            let prefix: String
            if case .net = definition { prefix = "n" }
            else if definition.kind == .function { prefix = "S" }
            else if definition.kind == .locus { prefix = "C" }
            else { prefix = definition.kind == .solid ? "c" : definition.kind == .text ? "text" : definition.kind == .angle ? "ang" : definition.kind == .axes ? "F" : "p" }
            var i = 1
            while used.contains(prefix + String(i)) { i += 1 }
            return prefix + String(i)
        }
        var round = 0
        while true {
            for letter in letters {
                let candidate = round == 0 ? letter : "\(letter)_\(round)"
                if !used.contains(candidate) { return candidate }
            }
            round += 1
        }
    }
}

public struct SpaceAxes: Codable, Equatable, Sendable {
    public var showAxes: Bool
    public var showGrid: Bool
    public var showTicks: Bool
    public var tickStep: Double
    /// 长度随图形自动调整：每条轴比图形略长一点
    public var auto: Bool
    /// 手动长度（auto 关闭时用）：三条正半轴的末端
    public var max: Vec3
    /// 也画负半轴（课本惯例是只画正半轴）
    public var negative: Bool
    public var dashHidden: Bool
    public var planeExtent: Double

    public init(showAxes: Bool = true,
                showGrid: Bool = false,
                showTicks: Bool = false,
                tickStep: Double = 1,
                auto: Bool = true,
                max: Vec3 = Vec3(4, 4, 4),
                negative: Bool = false,
                dashHidden: Bool = true,
                planeExtent: Double = 1) {
        self.showAxes = showAxes
        self.showGrid = showGrid
        self.showTicks = showTicks
        self.tickStep = tickStep
        self.auto = auto
        self.max = max
        self.negative = negative
        self.dashHidden = dashHidden
        self.planeExtent = planeExtent
    }

    enum CodingKeys: String, CodingKey { case showAxes, showGrid, showTicks, tickStep, auto, max, negative, dashHidden, planeExtent }
    public init(from decoder: Decoder) throws {
        self.init()
        let c = try decoder.container(keyedBy: CodingKeys.self)
        showAxes = try c.decodeIfPresent(Bool.self, forKey: .showAxes) ?? showAxes
        showGrid = try c.decodeIfPresent(Bool.self, forKey: .showGrid) ?? showGrid
        showTicks = try c.decodeIfPresent(Bool.self, forKey: .showTicks) ?? showTicks
        tickStep = try c.decodeIfPresent(Double.self, forKey: .tickStep) ?? tickStep
        auto = try c.decodeIfPresent(Bool.self, forKey: .auto) ?? auto
        max = try c.decodeIfPresent(Vec3.self, forKey: .max) ?? max
        negative = try c.decodeIfPresent(Bool.self, forKey: .negative) ?? negative
        dashHidden = try c.decodeIfPresent(Bool.self, forKey: .dashHidden) ?? dashHidden
        planeExtent = try c.decodeIfPresent(Double.self, forKey: .planeExtent) ?? planeExtent
    }
}

/// 这一帧坐标轴和网格画到哪里
public struct SpaceAxesRange: Equatable, Sendable {
    /// 各轴的起点（只画正半轴时为 0）和末端
    public var min = Vec3(0, 0, 0)
    public var max = Vec3(0, 0, 0)
    /// xOy 网格从 −grid 到 grid
    public var grid = 0.0
}

extension SpaceScene {
    /// 面画出来的边界：多边形的顶点、平面 α 的四个角；过点作的平面以决定它的几个点为中心，并且盖住它们
    public func outline(of o: SpaceObject, _ geometry: [UUID: SpaceGeometry]) -> [Vec3] {
        if case .planePatch(let s) = o.definition { return s.corners }
        switch geometry[o.id] ?? .undefined {
        case .polygon(let pts): return pts
        case .plane(let p, _, let u, let v):
            var pts: [Vec3] = []
            for parent in o.definition.dependencies {
                switch geometry[parent] ?? .undefined {
                case .point(let q): pts.append(q)
                case .line(let q, let d, let kind) where kind.isFinite: pts += [q, q + d]
                default: break
                }
            }
            if pts.isEmpty { pts = [p] }
            func span(_ axis: Vec3) -> (Double, Double) {
                let t = pts.map { ($0 - p).dot(axis) }, lo = t.min()!, hi = t.max()!
                let half = Swift.max((hi - lo) / 2 + 0.5, axes.planeExtent)
                return ((lo + hi) / 2 - half, (lo + hi) / 2 + half)
            }
            let (a0, a1) = span(u), (b0, b1) = span(v)
            return [p + u * a0 + v * b0, p + u * a1 + v * b0, p + u * a1 + v * b1, p + u * a0 + v * b1]
        default: return []
        }
    }

    public func axesRange(_ geometry: [UUID: SpaceGeometry]) -> SpaceAxesRange {
        var lo = Vec3(0, 0, 0), hi = Vec3(0, 0, 0)
        func add(_ p: Vec3) {
            guard p.isFinite else { return }
            lo = Vec3(Swift.min(lo.x, p.x), Swift.min(lo.y, p.y), Swift.min(lo.z, p.z))
            hi = Vec3(Swift.max(hi.x, p.x), Swift.max(hi.y, p.y), Swift.max(hi.z, p.z))
        }
        for o in objects where !o.hidden {
            switch geometry[o.id] ?? .undefined {
            case .point(let p): add(p)
            case .line(let p, let d, let kind): add(p); if kind.isFinite { add(p + d) }
            case .polygon(let pts): pts.forEach(add)
            case .net:
                // 按原来的立体算：展开的过程中坐标轴不跟着伸缩
                if case .net(let id, _, _) = o.definition, case .solid(let m)? = geometry[id] { m.vertices.forEach(add) }
            case .solid(let m): if !o.definition.isAuxiliarySolid { m.vertices.forEach(add) }   // 加一个外接球，坐标轴不跟着变长
            case .plane: if case .planePatch(let s) = o.definition { s.corners.forEach(add) }
            case .frame(let f):
                add(f.origin)
                for i in 0..<3 { add(f.origin + f.axisVector(i) * f.axisLength(i)) }
            case .surface(let s): for c in s.cells { c.points.forEach(add) }
            case .curve(let c): c.runs.joined().forEach(add)
            case .angle, .undefined: break
            }
        }
        // 比图形多出一小段并取整：图形小改动时轴长不跟着抖
        func reach(_ v: Double) -> Double { v < 1e-9 ? 3 : Swift.max(3, (v + Swift.max(0.75, v * 0.1)).rounded(.up)) }
        var r = SpaceAxesRange()
        r.max = axes.auto ? Vec3(reach(hi.x), reach(hi.y), reach(hi.z)) : axes.max
        if axes.negative {
            r.min = axes.auto ? Vec3(-reach(-lo.x), -reach(-lo.y), -reach(-lo.z)) : axes.max * -1
        }
        r.grid = [r.max.x, r.max.y, -lo.x, -lo.y].max()!.rounded(.up)
        return r
    }
}

public struct SpaceObject: Codable, Equatable, Identifiable, Sendable {
    public var id: UUID
    public var name: String { didSet { name = plainPrimes(name) } }
    public var definition: SpaceDefinition
    public var style: Style
    public var label: LabelSpec
    public var hidden: Bool
    public var locked: Bool

    public init(id: UUID = UUID(), name: String = "A", definition: SpaceDefinition = .point(x: "0", y: "0", z: "0"),
                style: Style? = nil, label: LabelSpec? = nil, hidden: Bool = false, locked: Bool = false) {
        self.id = id
        self.name = plainPrimes(name)
        self.definition = definition
        self.style = style ?? definition.defaultStyle
        let text = definition.kind == .text
        self.label = label ?? LabelSpec(visible: text || definition.kind == .point, offset: text ? .zero : Vec2(6, 6),
                                          auto: !text && definition.kind != .slider)
        self.hidden = hidden
        self.locked = locked
    }

    enum CodingKeys: String, CodingKey { case id, name, definition, style, label, hidden, locked }
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.init(definition: try c.decodeIfPresent(SpaceDefinition.self, forKey: .definition) ?? .point(x: "0", y: "0", z: "0"))
        id = try c.decodeIfPresent(UUID.self, forKey: .id) ?? id
        name = plainPrimes(try c.decodeIfPresent(String.self, forKey: .name) ?? name)
        style = try c.decodeIfPresent(Style.self, forKey: .style) ?? style
        label = try c.decodeIfPresent(LabelSpec.self, forKey: .label) ?? label
        hidden = try c.decodeIfPresent(Bool.self, forKey: .hidden) ?? hidden
        locked = try c.decodeIfPresent(Bool.self, forKey: .locked) ?? locked
    }
}

/// center 引用底面中心（球心），省略时直接用 origin。axis 是局部 z 轴，尺寸均为世界单位。
public struct SpaceSolidSpec: Codable, Equatable, Sendable {
    public var kind: SolidKind
    public var center: UUID?
    public var origin: Vec3
    public var axis: Vec3
    public var width: Double
    public var depth: Double
    public var height: Double
    public var radius: Double
    public var topRadius: Double
    public var sides: Int

    public init(kind: SolidKind = .cuboid,
                center: UUID? = nil,
                origin: Vec3 = .zero,
                axis: Vec3 = .unitZ,
                width: Double = 4,
                depth: Double = 3,
                height: Double = 3,
                radius: Double = 2,
                topRadius: Double = 1,
                sides: Int = 4) {
        self.kind = kind
        self.center = center
        self.origin = origin
        self.axis = axis
        self.width = width
        self.depth = depth
        self.height = height
        self.radius = radius
        self.topRadius = topRadius
        self.sides = sides
    }

    enum CodingKeys: String, CodingKey { case kind, center, origin, axis, width, depth, height, radius, topRadius, sides }
    public init(from decoder: Decoder) throws {
        self.init()
        let c = try decoder.container(keyedBy: CodingKeys.self)
        kind = try c.decodeIfPresent(SolidKind.self, forKey: .kind) ?? kind
        center = try c.decodeIfPresent(UUID.self, forKey: .center)
        origin = try c.decodeIfPresent(Vec3.self, forKey: .origin) ?? origin
        axis = try c.decodeIfPresent(Vec3.self, forKey: .axis) ?? axis
        width = try c.decodeIfPresent(Double.self, forKey: .width) ?? width
        depth = try c.decodeIfPresent(Double.self, forKey: .depth) ?? depth
        height = try c.decodeIfPresent(Double.self, forKey: .height) ?? height
        radius = try c.decodeIfPresent(Double.self, forKey: .radius) ?? radius
        topRadius = try c.decodeIfPresent(Double.self, forKey: .topRadius) ?? topRadius
        sides = try c.decodeIfPresent(Int.self, forKey: .sides) ?? sides
    }
}

/// 直接放的一块平面（课本里的平面 α）：中心、朝向和两个方向的大小
public struct SpacePlanePatch: Codable, Equatable, Sendable {
    public var center: Vec3
    public var normal: Vec3
    /// 沿 u、v 的边长。水平时 u 是 x 方向（纵深），v 是 y 方向（左右）
    public var depth, width: Double

    public init(center: Vec3 = Vec3(0, 0, 0), normal: Vec3 = Vec3(0, 0, 1), depth: Double = 3, width: Double = 4) {
        self.center = center; self.normal = normal; self.depth = depth; self.width = width
    }

    public var corners: [Vec3] {
        guard case .plane(let p, _, let u, let v) = SpaceGeometry.plane(at: center, normal: normal) else { return [] }
        let a = u * (depth / 2), b = v * (width / 2)
        return [p - a - b, p + a - b, p + a + b, p - a + b]
    }
}

public enum SpaceAttachment: Codable, Equatable, Sendable {
    case edge(index: Int, t: Double)
    /// 从面首顶点出发，以首条边和指向末顶点的边为基，参数是这两个向量的系数。
    case face(index: Int, u: Double, v: Double)
}

public enum SpaceExtrusion: Codable, Equatable, Sendable {
    case height(Double)
    case vector(UUID)
}

public enum SpaceDefinition: Codable, Equatable, Sendable {
    case point(x: String, y: String, z: String)
    case pointOnLine(line: UUID, t: Double)
    case pointOnPlane(plane: UUID, u: Double, v: Double)
    case pointOnSolid(solid: UUID, on: SpaceAttachment)
    case midpoint(a: UUID, b: UUID)
    case division(a: UUID, b: UUID, n: Int, k: Int)
    case intersectLines(a: UUID, b: UUID)
    case intersectLinePlane(line: UUID, plane: UUID)
    case foot(point: UUID, target: UUID)
    case solidVertex(solid: UUID, index: Int)
    /// 球心
    case sphereCenter(UUID)

    case segment(a: UUID, b: UUID)
    case line(a: UUID, b: UUID)
    case ray(a: UUID, b: UUID)
    case vector(a: UUID, b: UUID)
    case normalVector(plane: UUID, at: UUID?)
    case perpendicularLine(point: UUID, line: UUID)
    case perpendicularToPlane(point: UUID, plane: UUID)
    case parallelLine(point: UUID, line: UUID)
    case intersectPlanes(p: UUID, q: UUID)

    case polygon([UUID])
    case plane3(a: UUID, b: UUID, c: UUID)
    case planePointLine(point: UUID, line: UUID)
    case planePerpendicular(point: UUID, line: UUID)
    case parallelPlane(point: UUID, plane: UUID)

    case solid(SpaceSolidSpec)
    case net(solid: UUID, pattern: Int, amount: String)
    case prismFrom(polygon: UUID, extrusion: SpaceExtrusion)
    case pyramidFrom(polygon: UUID, apex: UUID)
    case section(solid: UUID, plane: UUID)
    /// 外接球、内切球、补形：引用一个立体，或者四个点（当成三棱锥）
    case circumsphere([UUID])
    case insphere([UUID])
    case completion([UUID])
    /// 线线、线面所成的角，二面角
    case angle(a: UUID, b: UUID)
    /// ∠AVC
    case angleAt(a: UUID, vertex: UUID, c: UUID)
    /// 空间直角坐标系：origin 为原点，指向 x、y、z 为轴正方向（z 省略时 ez = ex × ey）
    case frame(origin: UUID, x: UUID, y: UUID, z: UUID?)
    case planePatch(SpacePlanePatch)
    case slider(value: Double, min: Double, max: Double, step: Double, x: Double, y: Double)
    /// 屏幕坐标，内容保存在 label.text。
    case text(x: Double, y: Double)
    case surface(SpaceSurfaceSpec)
    case curve(SpaceCurveSpec)
    /// 曲面和平面的交线
    case sectionCurve(surface: UUID, plane: UUID)
    /// 直线和曲面、空间曲线和平面的第 index 个交点
    case hitPoint(a: UUID, b: UUID, index: Int)
    case pointOnSurface(surface: UUID, u: Double, v: Double)
    case pointOnCurve(curve: UUID, t: Double)

    public var kind: ObjectKind {
        switch self {
        case .point, .pointOnLine, .pointOnPlane, .pointOnSolid, .midpoint, .division,
             .intersectLines, .intersectLinePlane, .foot, .solidVertex, .sphereCenter,
             .hitPoint, .pointOnSurface, .pointOnCurve: return .point
        case .surface: return .function
        case .curve, .sectionCurve: return .locus
        case .segment, .line, .ray, .vector, .normalVector, .perpendicularLine, .perpendicularToPlane,
             .parallelLine, .intersectPlanes: return .line
        case .polygon, .plane3, .planePointLine, .planePerpendicular, .parallelPlane, .section, .planePatch: return .polygon
        case .net, .solid, .prismFrom, .pyramidFrom, .circumsphere, .insphere, .completion: return .solid
        case .angle, .angleAt: return .angle
        case .frame: return .axes
        case .slider: return .slider
        case .text: return .text
        }
    }

    var defaultStyle: Style {
        switch self {
        case .net: return Style(color: .blue, fillOpacity: 0.12)
        case .circumsphere, .insphere: return Style(color: .blue, lineWidth: 1.6, fillOpacity: 0)
        case .completion: return Style(color: .blue, lineWidth: 1.4, fillOpacity: 0)
        case .surface: return Style(color: .blue, lineWidth: 1.8, fillOpacity: 1)
        case .curve, .sectionCurve: return Style(color: .red, lineWidth: 2.4)
        default: break
        }
        switch kind {
        case .point: return Style(color: .blue)
        case .polygon: return Style(color: .blue, fillOpacity: 0.12)
        case .solid: return Style(color: .ink, fillOpacity: 0.12)
        case .angle: return Style(color: .red, lineWidth: 1.8, fillOpacity: 0.15)
        case .axes: return Style(color: .ink, lineWidth: 1.4)
        case .slider: return Style(color: .blue, lineWidth: 2)
        case .text: return Style(color: .black)
        default: return Style(color: .ink)
        }
    }

    public var dependencies: [UUID] {
        switch self {
        case .point, .text, .slider, .planePatch, .surface, .curve: return []
        case .pointOnSurface(let a, _, _), .pointOnCurve(let a, _): return [a]
        case .sectionCurve(let a, let b), .hitPoint(let a, let b, _): return [a, b]
        case .net(let a, _, _), .pointOnLine(let a, _), .pointOnPlane(let a, _, _), .pointOnSolid(let a, _),
             .solidVertex(let a, _), .sphereCenter(let a), .prismFrom(let a, .height): return [a]
        case .normalVector(let plane, let at): return at.map { [plane, $0] } ?? [plane]
        case .midpoint(let a, let b), .division(let a, let b, _, _), .intersectLines(let a, let b),
             .intersectLinePlane(let a, let b), .foot(let a, let b), .segment(let a, let b),
             .line(let a, let b), .ray(let a, let b), .vector(let a, let b),
             .perpendicularLine(let a, let b), .perpendicularToPlane(let a, let b),
             .parallelLine(let a, let b), .intersectPlanes(let a, let b), .planePointLine(let a, let b),
             .planePerpendicular(let a, let b), .parallelPlane(let a, let b), .pyramidFrom(let a, let b),
             .prismFrom(let a, .vector(let b)), .section(let a, let b), .angle(let a, let b): return [a, b]
        case .polygon(let ids), .circumsphere(let ids), .insphere(let ids), .completion(let ids): return ids
        case .plane3(let a, let b, let c), .angleAt(let a, let b, let c): return [a, b, c]
        case .frame(let o, let x, let y, let z): return z.map { [o, x, y, $0] } ?? [o, x, y]
        case .solid(let spec): return spec.center.map { [$0] } ?? []
        }
    }
}

extension SpaceDefinition {
    /// 写成式子的参数，以及其中代表自变量、不是对象名的字母
    public var expressions: (sources: [String], bound: Set<String>) {
        switch self {
        case .point(let x, let y, let z): return ([x, y, z], [])
        case .net(_, _, let amount): return ([amount], [])
        case .surface(let s): return (s.sources, Set(s.form.names))
        case .curve(let c): return (c.sources, ["t"])
        default: return ([], [])
        }
    }
}
