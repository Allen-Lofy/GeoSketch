import AppKit
import GeoKernel

/// 曲面和空间曲线：常用例子、插入和修改、缩略图。Mac 和网页共用
struct SpaceSurfaceExample: Identifiable {
    let id: String, title: String, definition: SpaceDefinition

    /// 窗口上面的四种
    enum Form: Int, CaseIterable {
        case graph, parametric, revolution, curve
        var title: String { ["$z=f(x,\\,y)$", "参数曲面", "旋转曲面", "空间曲线"][rawValue] }
        init(_ d: SpaceDefinition) {
            switch d {
            case .surface(let s): self = s.form == .graph ? .graph : s.form == .parametric ? .parametric : .revolution
            default: self = .curve
            }
        }
        @MainActor var examples: [SpaceSurfaceExample] { SpaceSurfaceExample.all.filter { Form($0.definition) == self } }
        var help: String {
            switch self {
            case .graph: return "写 $x$、$y$ 的式子，再给出 $x$、$y$ 的范围。"
            case .parametric: return "$x$、$y$、$z$ 都写成 $u$、$v$ 的式子。"
            case .revolution: return "绕 $z$ 轴转：到 $z$ 轴的距离 $r$ 和高度 $z$ 写成 $t$ 的式子；角度不满 360° 时能看到里面。"
            case .curve: return "$x$、$y$、$z$ 都写成 $t$ 的式子。"
            }
        }
    }

    private static func graph(_ id: String, _ t: String, _ z: String, _ x: (String, String), _ y: (String, String)) -> Self {
        Self(id: id, title: t, definition: .surface(SpaceSurfaceSpec(z: z, u: x, v: y)))
    }
    private static func param(_ id: String, _ t: String, _ x: String, _ y: String, _ z: String, _ u: (String, String), _ v: (String, String), grid: Int = 12) -> Self {
        Self(id: id, title: t, definition: .surface(SpaceSurfaceSpec(form: .parametric, x: x, y: y, z: z, u: u, v: v, grid: grid)))
    }
    private static func turn(_ id: String, _ t: String, _ r: String, _ z: String, _ range: (String, String), _ angle: String = "360") -> Self {
        Self(id: id, title: t, definition: .surface(SpaceSurfaceSpec(form: .revolution, x: r, z: z, u: range, v: ("0", angle))))
    }
    private static func curve(_ id: String, _ t: String, _ x: String, _ y: String, _ z: String, _ range: (String, String)) -> Self {
        Self(id: id, title: t, definition: .curve(SpaceCurveSpec(x: x, y: y, z: z, t: range)))
    }

    static let all: [SpaceSurfaceExample] = [
        graph("saddle", "马鞍面", "(x^2-y^2)/2", ("-2", "2"), ("-2", "2")),
        graph("bowl", "抛物面", "(x^2+y^2)/2", ("-2", "2"), ("-2", "2")),
        graph("ripple", "水波", "sin(x^2+y^2)/2", ("-2.5", "2.5"), ("-2.5", "2.5")),
        graph("hill", "山峰", "3e^(-x^2-y^2)", ("-2.5", "2.5"), ("-2.5", "2.5")),
        param("ball", "球面", "2sin(u)cos(v)", "2sin(u)sin(v)", "2cos(u)", ("0", "pi"), ("0", "2pi")),
        param("torus", "环面", "(2+0.7cos(u))cos(v)", "(2+0.7cos(u))sin(v)", "0.7sin(u)", ("0", "2pi"), ("0", "2pi"), grid: 16),
        param("helicoid", "螺旋面", "u*cos(v)", "u*sin(v)", "v/3", ("-2", "2"), ("0", "2pi"), grid: 16),
        param("mobius", "莫比乌斯带", "(2+u*cos(v/2))cos(v)", "(2+u*cos(v/2))sin(v)", "u*sin(v/2)", ("-0.7", "0.7"), ("0", "2pi"), grid: 8),
        turn("paraboloid", "旋转抛物面", "sqrt(t)", "t", ("0", "4")),
        turn("cone", "圆锥面", "t", "2t", ("0", "2")),
        turn("hyperboloid", "单叶双曲面", "sqrt(1+t^2/2)", "t", ("-2", "2")),
        turn("vase", "花瓶（剖开）", "1+0.4sin(2t)", "t", ("0", "4"), "270"),
        curve("helix", "圆柱螺线", "2cos(t)", "2sin(t)", "t/4", ("0", "4pi")),
        curve("conic-helix", "圆锥螺线", "t/6*cos(t)", "t/6*sin(t)", "t/5", ("0", "6pi")),
        curve("viviani", "维维亚尼曲线", "1+cos(t)", "sin(t)", "2sin(t/2)", ("0", "4pi")),
        curve("trefoil", "三叶结", "sin(t)+2sin(2t)", "cos(t)-2cos(2t)", "-sin(3t)", ("0", "2pi")),
    ]
    static func find(_ id: String) -> SpaceSurfaceExample? { all.first { $0.id == id } }

    /// 只有这一个对象的场景，缩略图用
    @MainActor
    static func scene(_ d: SpaceDefinition, axes: Bool, sliders: [SpaceObject] = []) -> SpaceScene {
        var o = SpaceObject(name: "S", definition: d)
        o.label.visible = false
        var s = SpaceScene(objects: sliders.map { var x = $0; x.label.visible = false; return x } + [o], view: SpaceView(preset: .isometric), axes: SpaceAxes(showAxes: axes))
        s.view.yaw = 30
        s.view.pitch = 26
        return s
    }
    @MainActor func drawThumbnail(in ctx: some DrawingSurface, size: CGSize) { SpacePreset.draw(Self.scene(definition, axes: false), in: ctx, size: size) }
}

extension SpaceEditorModel {
    private var sliders: [SpaceObject] { scene.objects.filter { $0.definition.kind == .slider } }

    /// 式子哪里不对；没有问题时返回 nil
    func surfaceProblem(_ d: SpaceDefinition) -> String? {
        let known = Set(sliders.map(\.name)).union(d.expressions.bound)
        for s in d.expressions.sources {
            if s.trimmingCharacters(in: .whitespaces).isEmpty { return "还有没填的" }
            do {
                let e = try ExprParser.parse(s)
                let extra = e.variableNames.subtracting(known).subtracting(["pi", "e", "π"])
                if let v = extra.sorted().first { return "“\(v)”不是自变量，也没有叫 \(v) 的滑块" }
            } catch { return "\(s)：\(error)" }
        }
        return surfaceGeometry(d) == .undefined ? "在这个范围里没有图形" : nil
    }
    private func surfaceGeometry(_ d: SpaceDefinition) -> SpaceGeometry {
        let o = SpaceObject(name: "", definition: d)
        return SpaceSolver.solve(SpaceScene(objects: sliders + [o]))[o.id] ?? .undefined
    }

    /// 窗口里的预览
    func drawSurfacePreview(_ d: SpaceDefinition, in ctx: some DrawingSurface, size: CGSize) {
        guard surfaceProblem(d) == nil else { return }
        SpacePreset.draw(SpaceSurfaceExample.scene(d, axes: true, sliders: sliders), in: ctx, size: size)
    }

    /// 新建，或者改掉 id 这个对象的式子
    func commitSurface(_ d: SpaceDefinition, replacing id: UUID?) {
        guard surfaceProblem(d) == nil else { return }
        if let id {
            edit([id], action: "修改式子") { $0.definition = d }
            return
        }
        let empty = scene.objects.isEmpty
        create(d, action: d.kind == .function ? "新建曲面" : "新建空间曲线")
        // 斜二测画曲面看不出起伏：空场景里换成从斜上方看
        if empty, view.preset == .oblique { var v = view; v.yaw = 30; v.pitch = 26; setView(v) }
        let bounds = CGRect(origin: .zero, size: viewSize)
        let points = plan.faces.flatMap(\.points) + plan.lines.flatMap { $0.segments.map(\.a) }
        if points.contains(where: { !bounds.contains($0) }) { resetView() }
        status.message = d.kind == .function ? "用“交点”工具依次点曲面和平面作交线，点直线和曲面作交点；双击曲面改式子" : "双击曲线改式子；“点”工具可以在曲线上取点"
    }

    /// 交点工具：曲面和直线、空间曲线和平面的交点一次全作出来
    func createHits(_ a: UUID, _ b: UUID, with added: [SpaceObject]) -> Bool {
        let g = geometryWith(added), points = SpaceSolver.crossings(g[a] ?? .undefined, g[b] ?? .undefined)
        guard !points.isEmpty else { status.message = "它们没有交点"; return false }
        var list: [SpaceObject] = []
        for i in points.indices.prefix(12) {
            let d = SpaceDefinition.hitPoint(a: a, b: b, index: i)
            list.append(SpaceObject(name: scene.nextName(for: d, excluding: Set(list.map(\.name))), definition: d))
        }
        finish(list[0].id, adding: list, action: tool.title)
        selection = Set(list.map(\.id))
        return true
    }

    /// 屏幕上这一点对应曲面上哪里：先看得见的那一层，鼠标在外面时取最近的
    func surfaceParameters(_ s: SpaceSurface, at p: CGPoint) -> (u: Double, v: Double)? {
        let ray = view.ray(p, in: viewSize)
        if let h = s.hits(ray.p, ray.d, .line).last(where: { view.project(ray.p + ray.d * $0.t, in: viewSize).depth.isFinite }) { return (h.u, h.v) }
        return s.nearest { q in Double(self.view.project(q, in: self.viewSize).point.distance(to: p)) }
    }
}

/// 窗口里正在填的式子。换种类时各填各的
@MainActor
struct SurfaceDraft {
    var form: SpaceSurfaceExample.Form
    var x = "", y = "", z = "", u0 = "", u1 = "", v0 = "", v1 = "", grid = 12

    init(_ d: SpaceDefinition?) {
        let d = d ?? SpaceSurfaceExample.all[0].definition
        form = SpaceSurfaceExample.Form(d)
        if case .surface(let s) = d { x = s.x; y = s.y; z = s.z; u0 = s.u0; u1 = s.u1; v0 = s.v0; v1 = s.v1; grid = s.grid }
        if case .curve(let c) = d { x = c.x; y = c.y; z = c.z; u0 = c.t0; u1 = c.t1 }
        if SettingsStore.shared.value.visualFormula { for r in rows { self[keyPath: r.key] = Self.pretty(self[keyPath: r.key]) } }
    }

    /// 可视化公式框里 sqrt(t) 会显示成一串字母：换成 LaTeX 写法，意思不变
    static func pretty(_ s: String) -> String {
        guard !s.contains("\\"), s.contains("*") || zip(s, s.dropFirst()).contains(where: { $0.isLetter && $1.isLetter }),
              let e = try? ExprParser.parse(s), let back = try? ExprParser.parse(e.latex), back.variableNames == e.variableNames else { return s }
        return e.latex
    }

    var definition: SpaceDefinition {
        switch form {
        case .graph: return .surface(SpaceSurfaceSpec(z: z, u: (u0, u1), v: (v0, v1), grid: grid))
        case .parametric: return .surface(SpaceSurfaceSpec(form: .parametric, x: x, y: y, z: z, u: (u0, u1), v: (v0, v1), grid: grid))
        case .revolution: return .surface(SpaceSurfaceSpec(form: .revolution, x: x, z: z, u: (u0, u1), v: (v0, v1), grid: grid))
        case .curve: return .curve(SpaceCurveSpec(x: x, y: y, z: z, t: (u0, u1)))
        }
    }

    typealias Key = WritableKeyPath<SurfaceDraft, String>
    /// 要填的式子
    var rows: [(name: String, key: Key)] {
        switch form {
        case .graph: return [("z", \.z)]
        case .parametric, .curve: return [("x", \.x), ("y", \.y), ("z", \.z)]
        case .revolution: return [("r", \.x), ("z", \.z)]
        }
    }
    /// 要填的范围
    var ranges: [(name: String, from: Key, to: Key)] {
        switch form {
        case .graph: return [("x", \.u0, \.u1), ("y", \.v0, \.v1)]
        case .parametric: return [("u", \.u0, \.u1), ("v", \.v0, \.v1)]
        case .revolution: return [("t", \.u0, \.u1), ("转角（度）", \.v0, \.v1)]
        case .curve: return [("t", \.u0, \.u1)]
        }
    }
}
