import Foundation

/// 三维模板：内置的常用线面图形，以及场景在模板和画板之间来回时要做的换算
extension BuiltinTemplates {
    public static let spaceCategories = ["线面关系", "棱锥与外接球"]

    /// 放进来就是普通对象，点可以拖，角和垂足跟着变
    public static let space: [SketchTemplate] = spaceEntries.map(\.template)
    /// 按代号找内置的三维模板
    public static func space(_ key: String) -> SketchTemplate? { spaceEntries.first { $0.key == key }?.template }

    /// 分类：平面画板里三维的排在最后，三维画板里排在最前；自建分类按出现顺序
    public static func categories(with users: [SketchTemplate], space: Bool = false) -> [String] {
        var out = space ? spaceCategories + ["立体几何"] : categories
        for t in users where !out.contains(t.category) && !spaceCategories.contains(t.category) { out.append(t.category) }
        return space ? out : out + spaceCategories
    }

    private static let deg = #"[label="{{angle3(k)}}°", fontSize=14, labelColor=#d93833, autoLabel=true]"#
    private static let right = "[color=#292e3d, width=1.1, fill=0]"

    private static func make(_ n: Int, _ key: String, _ name: String, _ category: String, _ script: String) -> (key: String, template: SketchTemplate) {
        var s = (try? ConstructionScript.parseSpace(script).scenes.first) ?? SpaceScene()
        s.name = name
        s.view = .standard
        s.axes = SpaceAxes(showAxes: false)
        return (key, SketchTemplate(id: tid(n), name: name, category: category, space: s))
    }

    private static let spaceEntries: [(key: String, template: SketchTemplate)] = [
        make(40, "line-plane", "线面角", spaceCategories[0], """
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
        make(41, "perpendicular", "线面垂直", spaceCategories[0], """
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
        make(42, "three-perp", "三垂线定理", spaceCategories[0], """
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
        make(43, "dihedral", "二面角", spaceCategories[0], """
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
        make(44, "skew", "异面直线", spaceCategories[0], """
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
        make(45, "line-parallel", "线面平行", spaceCategories[0], """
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
        make(46, "parallel-planes", "平行平面的性质", spaceCategories[0], """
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
        make(47, "tetra", "PA ⊥ 底面的三棱锥", spaceCategories[1], """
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
        make(48, "quad", "PA ⊥ 底面的四棱锥", spaceCategories[1], """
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
        make(49, "corner-sphere", "墙角模型的外接球", spaceCategories[1], """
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
        make(50, "regular-sphere", "正四面体补成正方体", spaceCategories[1], """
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
}

extension SpaceView {
    /// 三维画板的标准视角：斜二测，一个单位 70 点，原点在画布中间偏下
    public static var standard: SpaceView { SpaceView(preset: .oblique, scale: 70, center: Vec3(0, 0, 1)) }
}

extension SpaceScene {
    /// 模板、二维画板里的场景没有自己的画布：文本记成“相对视角中心、以世界单位计”
    public func textRelative(to size: CGSize) -> SpaceScene {
        mapText { Vec2(($0.x - size.width / 2) / view.scale, ($0.y - size.height / 2) / view.scale) }
    }
    /// 反过来：放到这么大的画布上，文本换回屏幕坐标
    public func textPlaced(in size: CGSize) -> SpaceScene {
        mapText { Vec2(size.width / 2 + $0.x * view.scale, size.height / 2 + $0.y * view.scale) }
    }
    private func mapText(_ f: (Vec2) -> Vec2) -> SpaceScene {
        var s = self
        for i in s.objects.indices {
            if case .text(let x, let y) = s.objects[i].definition { let p = f(Vec2(x, y)); s.objects[i].definition = .text(x: p.x, y: p.y) }
        }
        return s
    }

    /// 换一套新编号（对象之间的引用、动画跟着换）：同一个模板放两次不会撞
    public func renewed() -> SpaceScene {
        guard let data = try? JSONEncoder().encode(self) else { return self }
        var text = String(decoding: data, as: UTF8.self)
        for id in objects.map(\.id) + [id] { text = text.replacingOccurrences(of: id.uuidString, with: UUID().uuidString) }
        return (try? JSONDecoder().decode(SpaceScene.self, from: Data(text.utf8))) ?? self
    }

    /// 整体往右（y 方向）挪。有曲面、写成式子的点这类挪不动的东西时返回 nil
    public func shifted(y dy: Double) -> SpaceScene? {
        var s = self
        for i in s.objects.indices {
            switch s.objects[i].definition {
            case .point(let x, let y, let z):
                if let v = Double(y) { s.objects[i].definition = .point(x: x, y: AxesLayoutFormat.format(v + dy, decimals: 6), z: z) }
                else if !y.contains("y(") { return nil }
            case .planePatch(var p): p.center.y += dy; s.objects[i].definition = .planePatch(p)
            case .solid(var p) where p.center == nil: p.origin.y += dy; s.objects[i].definition = .solid(p)
            case .surface, .curve: return nil
            default: break
            }
        }
        return s
    }
}
