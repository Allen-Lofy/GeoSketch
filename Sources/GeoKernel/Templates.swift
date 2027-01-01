import Foundation

/// 模板：一段可插入的对象片段 + 可选的推荐视图；或者一个三维场景
public struct SketchTemplate: Codable, Identifiable, Equatable, Sendable {
    public var id: UUID
    public var name: String
    public var category: String
    public var objects: [GeoObject]
    public var view: ViewState?
    /// 三维模板的场景（这时 objects 是空的）。文本是相对坐标，见 textRelative
    public var space: SpaceScene?
    public var createdAt: Date

    public init(id: UUID = UUID(), name: String, category: String = "其他",
                objects: [GeoObject] = [], view: ViewState? = nil, space: SpaceScene? = nil, createdAt: Date = Date()) {
        self.id = id; self.name = name; self.category = category
        self.objects = objects; self.view = view; self.space = space; self.createdAt = createdAt
    }

    public var isSpace: Bool { space != nil }
    public var count: Int { space?.objects.count ?? objects.count }

    /// 没有窗口时当成这么大的画布（和 MCP 出图的默认大小一样）
    public static let canvas = CGSize(width: 640, height: 460)

    /// 作为一个独立画板（用于预览、编辑、导出）
    public var asSketch: Sketch {
        var s = Sketch(objects: objects, view: view ?? ViewState())
        s.space = space.map { SpaceBoard(scenes: [$0.textPlaced(in: Self.canvas)]) }
        return s
    }

    /// 换成这个画板的内容；三维画板取当前场景
    public mutating func setContent(_ s: Sketch) {
        objects = s.objects
        space = s.space.flatMap { b in b.scenes.indices.contains(b.current) ? b.scenes[b.current] : b.scenes.first }?.textRelative(to: Self.canvas)
    }
}

public enum BuiltinTemplates {
    /// 平面图的内置分类（固定顺序）；三维的见 spaceCategories
    public static let categories = ["坐标系", "函数与三角", "平面几何", "立体几何"]

    public static let all: [SketchTemplate] = [
        axes(grid: true), axes(grid: false), gridOnly(), polarAxes(), numberLine(),
        unitCircle(), triangle(), circumcircle(), centroid(), parallelogram(),
    ] + solids() + space

    static func solids() -> [SketchTemplate] {
        func make(_ n: Int, _ name: String, _ kind: SolidKind, _ tweak: (inout SolidSpec) -> Void = { _ in }) -> SketchTemplate {
            var spec = SolidSpec(kind: kind)
            tweak(&spec)
            var s = Sketch()
            s.addSolid(spec)
            return SketchTemplate(id: tid(n), name: name, category: "立体几何", objects: s.objects)
        }
        return [
            make(20, "正方体", .cuboid) { $0.width = 3; $0.depth = 3; $0.height = 3 },
            make(21, "长方体", .cuboid),
            make(22, "三棱柱", .prism),
            make(23, "三棱锥", .pyramid) { $0.sides = 3 },
            make(24, "四棱锥", .pyramid),
            make(25, "圆柱", .cylinder),
            make(26, "圆锥", .cone),
            make(27, "圆台", .frustum),
            make(28, "球", .sphere),
        ]
    }

    // 固定 id，便于界面识别
    static func tid(_ n: Int) -> UUID {
        UUID(uuidString: String(format: "00000000-0000-0000-0000-%012d", n))!
    }

    static func axes(grid: Bool) -> SketchTemplate {
        var s = Sketch()
        s.add(.axes(AxesSpec(showGrid: grid)), label: LabelSpec(visible: false))
        return SketchTemplate(id: tid(grid ? 1 : 2), name: grid ? "坐标系（网格）" : "坐标系",
                              category: "坐标系", objects: s.objects)
    }

    /// 只有网格、没有坐标轴（画网格纸上的图形、格点题）
    static func gridOnly() -> SketchTemplate {
        var s = Sketch()
        var spec = AxesSpec(showGrid: true, showXAxis: false, showYAxis: false)
        (spec.tickStep, spec.yTickStep) = (1, 1)
        s.add(.axes(spec), label: LabelSpec(visible: false))
        return SketchTemplate(id: tid(9), name: "网格（无坐标轴）", category: "坐标系", objects: s.objects)
    }

    /// 极坐标系：同心圆网格 + 极轴
    static func polarAxes() -> SketchTemplate {
        var s = Sketch()
        var spec = AxesSpec(showGrid: true, showYAxis: false)
        spec.polar = true
        (spec.tickStep, spec.yTickStep) = (1, 1)
        spec.xMax = 4
        s.add(.axes(spec), label: LabelSpec(visible: false))
        return SketchTemplate(id: tid(10), name: "极坐标系", category: "坐标系", objects: s.objects)
    }

    static func numberLine() -> SketchTemplate {
        var s = Sketch()
        s.add(.axes(AxesSpec(showGrid: false, showYAxis: false)), label: LabelSpec(visible: false))
        return SketchTemplate(id: tid(3), name: "数轴", category: "坐标系", objects: s.objects)
    }

    static func unitCircle() -> SketchTemplate {
        var s = Sketch()
        s.add(.axes(AxesSpec(showGrid: false, tickStep: 1)), label: LabelSpec(visible: false))
        let o = s.add(.freePoint(x: 0, y: 0), name: "O", label: LabelSpec(offset: Vec2(-16, -18)), locked: true)
        let a = s.add(.freePoint(x: 1, y: 0), name: "A", label: LabelSpec(offset: Vec2(5, -20)), locked: true)
        let xAxis = s.add(.lineThrough(a: o, b: a, kind: .line), hidden: true)
        let c = s.add(.circle(center: o, through: a))
        let p = s.add(.pointOnCircle(circle: c, angle: .pi / 3), name: "P")
        s.add(.lineThrough(a: o, b: p, kind: .segment))
        let perp = s.add(.perpendicular(line: xAxis, point: p), hidden: true)
        let m = s.add(.intersection(a: perp, b: xAxis, branch: 0), name: "M", label: LabelSpec(offset: Vec2(4, -20)))
        var dashed = Style(color: .ink, lineWidth: 1.6, dash: .dashed)
        s.add(.lineThrough(a: p, b: m, kind: .segment), style: dashed)
        dashed.color = .red
        s.add(.lineThrough(a: o, b: m, kind: .segment), style: Style(color: .red, lineWidth: 2.6))
        return SketchTemplate(id: tid(4), name: "单位圆", category: "函数与三角",
                              objects: s.objects, view: ViewState(center: .zero, scale: 150))
    }

    private static func baseTriangle(_ s: inout Sketch) -> (UUID, UUID, UUID) {
        let a = s.add(.freePoint(x: -1, y: 2.5), name: "A", label: LabelSpec(offset: Vec2(-4, 8)))
        let b = s.add(.freePoint(x: -3, y: -1.5), name: "B", label: LabelSpec(offset: Vec2(-18, -16)))
        let c = s.add(.freePoint(x: 3.5, y: -1.5), name: "C", label: LabelSpec(offset: Vec2(6, -16)))
        s.add(.lineThrough(a: a, b: b, kind: .segment), name: "c")
        s.add(.lineThrough(a: b, b: c, kind: .segment), name: "a")
        s.add(.lineThrough(a: c, b: a, kind: .segment), name: "b")
        return (a, b, c)
    }

    static func triangle() -> SketchTemplate {
        var s = Sketch()
        _ = baseTriangle(&s)
        return SketchTemplate(id: tid(5), name: "三角形", category: "平面几何", objects: s.objects)
    }

    static func circumcircle() -> SketchTemplate {
        var s = Sketch()
        let (a, b, c) = baseTriangle(&s)
        let dashed = Style(color: .gray, lineWidth: 1.4, dash: .dashed)
        let m1 = s.add(.perpendicularBisector(a: a, b: b), style: dashed)
        let m2 = s.add(.perpendicularBisector(a: b, b: c), style: dashed)
        let o = s.add(.intersection(a: m1, b: m2, branch: 0), name: "O")
        s.add(.circle(center: o, through: a), style: Style(color: .blue, lineWidth: 2))
        return SketchTemplate(id: tid(6), name: "三角形外接圆", category: "平面几何", objects: s.objects)
    }

    static func centroid() -> SketchTemplate {
        var s = Sketch()
        let (a, b, c) = baseTriangle(&s)
        let d = s.add(.midpoint(a: b, b: c), name: "D", label: LabelSpec(offset: Vec2(2, -20)))
        let e = s.add(.midpoint(a: c, b: a), name: "E")
        let f = s.add(.midpoint(a: a, b: b), name: "F", label: LabelSpec(offset: Vec2(-18, 4)))
        let med = Style(color: .gray, lineWidth: 1.6, dash: .dashed)
        let ad = s.add(.lineThrough(a: a, b: d, kind: .segment), style: med)
        let be = s.add(.lineThrough(a: b, b: e, kind: .segment), style: med)
        s.add(.lineThrough(a: c, b: f, kind: .segment), style: med)
        s.add(.intersection(a: ad, b: be, branch: 0), name: "G", style: Style(color: .red, pointSize: 4))
        return SketchTemplate(id: tid(7), name: "三角形重心", category: "平面几何", objects: s.objects)
    }

    static func parallelogram() -> SketchTemplate {
        var s = Sketch()
        let a = s.add(.freePoint(x: -3, y: -1.5), name: "A", label: LabelSpec(offset: Vec2(-16, -18)))
        let b = s.add(.freePoint(x: 2, y: -1.5), name: "B", label: LabelSpec(offset: Vec2(4, -18)))
        let d = s.add(.freePoint(x: -1.5, y: 1.5), name: "D", label: LabelSpec(offset: Vec2(-14, 6)))
        let ab = s.add(.lineThrough(a: a, b: b, kind: .line), hidden: true)
        let ad = s.add(.lineThrough(a: a, b: d, kind: .line), hidden: true)
        let l1 = s.add(.parallel(line: ab, point: d), hidden: true)
        let l2 = s.add(.parallel(line: ad, point: b), hidden: true)
        let c = s.add(.intersection(a: l1, b: l2, branch: 0), name: "C")
        s.add(.polygon(points: [a, b, c, d]), label: LabelSpec(visible: false))
        return SketchTemplate(id: tid(8), name: "平行四边形", category: "平面几何", objects: s.objects)
    }
}
