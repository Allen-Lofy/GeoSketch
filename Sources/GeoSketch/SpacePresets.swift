import SwiftUI
import GeoKernel

/// 常用的线面图形：放进来就是普通对象，点可以拖，角和垂足跟着变
struct SpacePreset: Identifiable {
    let id: String
    let title: String
    let script: String

    private static let deg = #"[label="{{angle3(k)}}°", fontSize=14, labelColor=#d93833, autoLabel=true]"#
    private static let right = "[color=#292e3d, width=1.1, fill=0]"

    static let all: [SpacePreset] = [
        SpacePreset(id: "line-plane", title: "线面角", script: """
        p = planePatch(3, 4) [label="\\\\alpha", autoLabel=true]
        A = onPlane3(p, 0.5, -1.2)
        O = onPlane3(p, -0.2, 0.9)
        n = perp3(O, p) [hidden]
        P = onLine3(n, 2)
        a = segment3(P, A)
        b = segment3(P, O)
        c = segment3(A, O)
        k = angleMark3(a, p) \(deg)
        """),
        SpacePreset(id: "perpendicular", title: "线面垂直", script: """
        p = planePatch(3, 4) [label="\\\\alpha", autoLabel=true]
        O = onPlane3(p, 0, 0)
        n = perp3(O, p) [hidden]
        P = onLine3(n, 2)
        l = segment3(P, O) [label="l", autoLabel=true]
        A = onPlane3(p, 1, -0.6)
        B = onPlane3(p, 0.2, 1.5)
        a = segment3(O, A)
        b = segment3(O, B)
        r = angleMark3(l, a) \(right)
        s = angleMark3(l, b) \(right)
        """),
        SpacePreset(id: "three-perp", title: "三垂线定理", script: """
        p = planePatch(3.4, 4.4) [label="\\\\alpha", autoLabel=true]
        O = onPlane3(p, -0.5, -0.9)
        n = perp3(O, p) [hidden]
        P = onLine3(n, 2)
        A = onPlane3(p, 0, 0.9)
        a = segment3(P, O)
        b = segment3(O, A)
        c = segment3(P, A)
        q = planePerpendicular(A, b) [hidden]
        m = intersectPlanes(q, p) [hidden]
        B = onLine3(m, 1.3) [dot=false, showLabel=false]
        C = onLine3(m, -1.1) [dot=false, label="l", autoLabel=true]
        l = segment3(B, C)
        r = angleMark3(a, b) \(right)
        s = angleMark3(b, l) \(right)
        t = angleMark3(c, l) \(right)
        """),
        SpacePreset(id: "dihedral", title: "二面角", script: """
        p = planePatch(20, 20) [hidden]
        A = onPlane3(p, 1.3, 0)
        B = onPlane3(p, -1.3, 0)
        l = segment3(A, B) [label="l", autoLabel=true]
        q = planePerpendicular(B, l) [hidden]
        m = intersectPlanes(q, p) [hidden]
        n = perp3(B, p) [hidden]
        N = onLine3(n, 1) [hidden]
        r = planePointLine(N, m) [hidden]
        C = onLine3(m, 2.6) [dot=false, showLabel=false]
        D = point3("x(C)+x(A)-x(B)", "y(C)+y(A)-y(B)", "z(C)+z(A)-z(B)") [dot=false, showLabel=false]
        E = onPlane3(r, 0.8, 1.2) [dot=false, showLabel=false]
        F = point3("x(E)+x(A)-x(B)", "y(E)+y(A)-y(B)", "z(E)+z(A)-z(B)") [dot=false, showLabel=false]
        g = polygon3(A, B, C, D)
        h = polygon3(A, B, E, F)
        k = angleMark3(h, g) \(deg)
        """),
        SpacePreset(id: "skew", title: "异面直线", script: """
        p = planePatch(3, 4) [label="\\\\alpha", autoLabel=true]
        A = onPlane3(p, 1, -1.5) [dot=false, showLabel=false]
        B = onPlane3(p, 0.8, -0.1) [dot=false, showLabel=false]
        a = segment3(A, B) [label="a", autoLabel=true]
        O = onPlane3(p, -0.3, 0.75)
        C = point3(-0.9, 1.1, 1.8) [dot=false, label="b", autoLabel=true]
        D = point3("x(O)-0.7*(x(C)-x(O))", "y(O)-0.7*(y(C)-y(O))", "z(O)-0.7*(z(C)-z(O))") [dot=false, showLabel=false]
        b = segment3(C, D)
        n = parallel3(O, a) [hidden]
        E = onLine3(n, 0.8) [dot=false, label="a\'", autoLabel=true]
        c = segment3(O, E) [dash=dashed]
        k = angleMark3(C, O, E) \(deg)
        """),
        SpacePreset(id: "line-parallel", title: "线面平行", script: """
        p = planePatch(3, 4) [label="\\\\alpha", autoLabel=true]
        A = onPlane3(p, 0.2, -1.2)
        B = onPlane3(p, -0.2, 1.2)
        m = segment3(A, B) [label="m", autoLabel=true]
        q = perp3(A, p) [hidden]
        C = onLine3(q, 1.7)
        n = parallel3(C, m) [hidden]
        D = onLine3(n, 1)
        l = segment3(C, D) [label="l", autoLabel=true]
        g = polygon3(A, B, D, C) [fill=0.08]
        """),
        SpacePreset(id: "parallel-planes", title: "平行平面的性质", script: """
        p = planePatch(3, 4) [label="\\\\beta", autoLabel=true]
        q = planePatch(3, 4, oz=2) [label="\\\\alpha", autoLabel=true]
        A = onPlane3(p, 1.1, 0.3)
        B = onPlane3(p, -1.1, 0.3)
        C = onPlane3(q, -1.1, -0.5)
        n = parallel3(C, b) [hidden]
        D = onLine3(n, -1)
        b = segment3(A, B) [label="b", autoLabel=true]
        a = segment3(C, D) [label="a", autoLabel=true]
        g = polygon3(A, B, C, D) [fill=0.16]
        """),
        SpacePreset(id: "tetra", title: "PA ⊥ 底面的三棱锥", script: """
        A = point3(0, 0, 0)
        B = point3(1.9, 1.7, 0)
        C = point3(0, 2.6, 0)
        P = point3("x(A)", "y(A)", 2)
        g = polygon3(A, B, C) [fill=0, width=0]
        c = pyramidFrom(g, P)
        a = segment3(P, A) [hidden]
        b = segment3(A, B) [hidden]
        d = segment3(A, C) [hidden]
        s = angleMark3(a, b) \(right)
        t = angleMark3(a, d) \(right)
        """),
        SpacePreset(id: "quad", title: "PA ⊥ 底面的四棱锥", script: """
        A = point3(0, 0, 0)
        B = point3(2, 0, 0)
        C = point3(2, 2, 0)
        D = point3(0, 2, 0)
        P = point3("x(A)", "y(A)", 2)
        g = polygon3(A, B, C, D) [fill=0, width=0]
        c = pyramidFrom(g, P)
        a = segment3(P, A) [hidden]
        b = segment3(A, B) [hidden]
        d = segment3(A, D) [hidden]
        s = angleMark3(a, b) \(right)
        t = angleMark3(a, d) \(right)
        """),
        SpacePreset(id: "corner-sphere", title: "墙角模型的外接球", script: """
        P = point3(0, 0, 0)
        A = point3(1, 0, 0)
        B = point3(0, 2, 0)
        C = point3(0, 0, 2)
        g = polygon3(A, B, C) [fill=0, width=0]
        c = pyramidFrom(g, P)
        b = complete3(c)
        S = circumsphere3(c)
        O = center3(S)
        """),
        SpacePreset(id: "regular-sphere", title: "正四面体补成正方体", script: """
        A = point3(-1, -1, 0)
        B = point3(1, 1, 0)
        C = point3(-1, 1, 2)
        D = point3(1, -1, 2)
        g = polygon3(A, B, C) [fill=0, width=0]
        c = pyramidFrom(g, D)
        b = complete3(c)
        S = circumsphere3(c)
        O = center3(S)
        """),
    ]

    static func find(_ id: String) -> SpacePreset? { all.first { $0.id == id } }

    var scene: SpaceScene? {
        guard var s = try? ConstructionScript.parseSpace(script).scenes.first else { return nil }
        s.view = SpaceEditorModel.defaultView
        s.axes = SpaceAxes(showAxes: false)
        return s
    }

    /// 缩略图：图形放在 size 中间
    @MainActor
    func drawThumbnail(in ctx: some DrawingSurface, size small: CGSize) {
        // 按大一些的图画好再缩小，字和点不会显得太大、挤在一起
        let shrink = 1.5, size = CGSize(width: small.width * shrink, height: small.height * shrink)
        ctx.saveGState()
        ctx.scaleBy(x: 1 / shrink, y: 1 / shrink)
        defer { ctx.restoreGState() }
        guard let s = scene, let b = SpaceFigure.box(s), b.width > 0 else { return }
        let k = min((size.width - 48) / b.width, (size.height - 56) / b.height)
        let w = b.width * k, h = b.height * k
        let spec = ImageSpec(center: .zero, width: b.width, height: b.height, data: Data(), space: s)
        SpaceFigure.draw(spec, in: CGRect(x: (size.width - w) / 2, y: (size.height - h) / 2, width: w, height: h), ctx: ctx)
    }
}

extension SpaceEditorModel {
    /// 放进当前场景。空场景里放在原点，并收起坐标轴和网格；已经有图形时放到右边
    func insertPreset(_ preset: SpacePreset) {
        guard var objects = preset.scene?.objects else { return }
        let empty = scene.objects.isEmpty
        if !empty {
            let used = extent(scene, geometry), new = extent(preset.scene!, SpaceSolver.solve(preset.scene!))
            let dy = ((used.upperBound - new.lowerBound + 1) * 2).rounded(.up) / 2
            for i in objects.indices {
                switch objects[i].definition {
                case .point(let x, let y, let z) where Double(y) != nil: objects[i].definition = .point(x: x, y: Self.number(Double(y)! + dy), z: z)
                case .planePatch(var s): s.center.y += dy; objects[i].definition = .planePatch(s)
                default: break
                }
            }
        }
        activeSheet = nil
        tool = .select
        insert(objects, action: "放入" + preset.title)
        selection = []
        if empty {
            updateScene { $0.axes.showAxes = false; $0.axes.showGrid = false }
            // 带度数的角：告诉人度数在哪改
            let angle = scene.objects.contains { o in
                if case .angle? = geometry[o.id] { return o.label.visible } else { return false }
            }
            status.message = angle ? "单击红色的角，右侧可以改度数；点、线的端点、平面的角都能拖" : "点、线的端点、平面的角都能拖；坐标轴已收起，顶栏可以再打开"
        }
        // 新图形在画面外时把图放回画面
        let size = viewSize
        let bounds = CGRect(origin: .zero, size: size).insetBy(dx: -1, dy: -1)
        let points = plan.points.map(\.position) + plan.faces.flatMap(\.points)
        if points.contains(where: { !bounds.contains($0) }) { resetView() }
    }

    /// 图形在左右方向（y）上占的范围
    private func extent(_ s: SpaceScene, _ g: [UUID: SpaceGeometry]) -> ClosedRange<Double> {
        var ys: [Double] = []
        for o in s.objects where !o.hidden {
            if case .planePatch(let p) = o.definition { ys += p.corners.map(\.y); continue }
            switch g[o.id] ?? .undefined {
            case .point(let p): ys.append(p.y)
            case .solid(let m): ys += m.vertices.map(\.y)
            case .polygon(let pts): ys += pts.map(\.y)
            default: break
            }
        }
        return (ys.min() ?? 0)...(ys.max() ?? 0)
    }
}
