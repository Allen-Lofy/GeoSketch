import Foundation
import GeoKernel

/// 外接球、内切球、补形：Mac 和网页共用
extension SpaceEditorModel {
    static let sphereTools: Set<SpaceTool> = [.circumsphere, .insphere, .completion]

    func sphereDefinition(_ ids: [UUID]) -> SpaceDefinition? {
        guard ids.count == 1 || ids.count == 4 else { return nil }
        switch tool {
        case .circumsphere: return .circumsphere(ids)
        case .insphere: return .insphere(ids)
        case .completion: return .completion(ids)
        default: return nil
        }
    }

    /// 还没点第一个点时，鼠标下的立体（点在点上就是要选点）
    func sphereBody(at p: CGPoint) -> UUID? {
        guard pending.isEmpty, hitTest(p, kinds: [.point]) == nil, let id = hitTest(p, kinds: [.solid]),
              object(id)?.definition.isAuxiliarySolid == false else { return nil }
        return id
    }

    /// 作出来，或者在状态栏说明为什么没有
    @discardableResult
    func makeSphere(_ ids: [UUID]) -> Bool {
        guard let def = sphereDefinition(ids) else { return false }
        if let old = scene.objects.first(where: { $0.definition == def && !$0.hidden }) {
            selection = [old.id]
            status.message = "已经有了，选中了它"
            return true
        }
        let g = geometry
        guard case .solid(let m) = SpaceSolver.construct(def, { g[$0] ?? .undefined }) else {
            status.message = problem(def)
            return false
        }
        let o = SpaceObject(name: scene.nextName(for: def), definition: def)
        var added = [o]
        if let b = m.ball {
            var c = centerObject(of: o.id, excluding: [o.name])
            // 内切球、外接球同心：已经标着一个球心时不再叠一个
            c.hidden = visiblePoint(at: b.center) != nil
            added.append(c)
        }
        finish(o.id, adding: added, action: o.definition.title)
        if let b = m.ball {
            let (text, exact) = Self.plain(b.radius)
            status.message = "\(def.title)的半径 \(tool == .insphere ? "r" : "R") \(exact ? "=" : "≈") \(text)，右侧有算法、表面积和体积"
        } else if let c = completion(def) { status.message = Self.reason(c) }
        return true
    }

    private func centerObject(of id: UUID, excluding names: Set<String>) -> SpaceObject {
        // 画着坐标轴时原点已经写了 O
        let def = SpaceDefinition.sphereCenter(id)
        return SpaceObject(name: scene.nextName(for: def, excluding: scene.axes.showAxes ? names.union(["O"]) : names), definition: def)
    }

    private func visiblePoint(at p: Vec3) -> UUID? {
        let g = geometry
        return scene.objects.first { !$0.hidden && $0.definition.kind == .point && (g[$0.id]?.asPoint?.distance(to: p) ?? 1) < 1e-9 }?.id
    }

    private func completion(_ def: SpaceDefinition) -> SpaceCompletion? { SpaceBall.body(def.dependencies, geometry).flatMap(SpaceCompletion.of) }

    private static func reason(_ c: SpaceCompletion) -> String {
        let box = c.isCube ? "正方体" : "长方体"
        switch c.reason {
        case .corner: return "从一个顶点出发的三条棱两两垂直，补成\(box)"
        case .chain: return "四个面都是直角三角形，三条依次垂直的棱是\(box)的长、宽、高"
        case .opposite: return c.isCube ? "正四面体的棱是正方体的面对角线，补成正方体" : "对棱相等，六条棱都是长方体的面对角线"
        case .rectangle: return "底面是矩形，有一条侧棱垂直于底面，补成\(box)"
        case .prism: return "有一条侧棱垂直于底面，补成直棱柱"
        }
    }

    /// 作不出来的原因
    func problem(_ def: SpaceDefinition) -> String {
        let ids = def.dependencies
        guard let m = SpaceBall.body(ids, geometry) else { return ids.count == 4 ? "四个点在同一个平面上，连不成三棱锥" : "请选择一个立体" }
        if m.ball != nil { return "它本身就是球" }
        switch def {
        case .circumsphere: return "这个立体的顶点不在同一个球面上，没有外接球"
        case .insphere:
            if case .revolution(_, _, _, let r, let t)? = m.surface {
                return r == t ? "圆柱的高等于底面直径时才有内切球" : "圆台的高等于 2√(Rr)（R、r 是两底半径）时才有内切球"
            }
            return SpaceBall.route(m).map { if case .box = $0, m.vertices.count == 8 { return true }; return false } == true
                ? "只有正方体有内切球，长、宽、高不相等的长方体没有" : "没有和每个面都相切的球"
        default:
            return "补不成长方体或直棱柱。能补的有：三条棱两两垂直、四个面都是直角三角形、对棱相等、一条侧棱垂直于底面的棱锥"
        }
    }

    // MARK: 属性栏

    private static func plain(_ v: Double) -> (String, Bool) {
        if let s = SpaceAngle.surd(v) { return (s, true) }
        return (AxesLayoutFormat.format(v, decimals: 3), false)
    }
    /// “= 精确值”或“≈ 小数”
    private static func equals(_ v: Double, pi: Bool = false) -> String {
        if let s = ExactValue.surd(pi ? v / .pi : v) { return "=" + (pi ? (s == "1" ? "" : s) + "\\pi" : s) }
        return "\\approx " + AxesLayoutFormat.format(v, decimals: 3)
    }
    private static func value(_ v: Double) -> String { ExactValue.surd(v) ?? AxesLayoutFormat.format(v, decimals: 3) }
    private static func square(_ v: Double) -> String { let s = value(v); return s.contains("\\") ? "\\left(\(s)\\right)^2" : s + "^2" }

    /// 只选中一个球、补形时的算法和结果
    func sphereRows() -> [CoordinateRow] {
        let objs = selectedObjects
        guard objs.count == 1, let o = objs.first, o.definition.isAuxiliarySolid else { return [] }
        guard case .solid(let m)? = geometry[o.id] else { return [.init(title: "", latex: nil, text: "现在画不出来：" + problem(o.definition))] }
        let body = SpaceBall.body(o.definition.dependencies, geometry)
        var rows: [CoordinateRow] = []
        if case .completion = o.definition {
            guard let c = completion(o.definition) else { return [] }
            rows.append(.init(title: "", latex: nil, text: Self.reason(c)))
            if let e = c.edges {
                rows.append(.init(title: "长、宽、高", latex: [e.x, e.y, e.z].map(Self.value).joined(separator: ",\\ ")))
                rows.append(.init(title: "体对角线（外接球的直径）", latex: Self.diagonal(e)))
            } else { rows.append(.init(title: "", latex: nil, text: "补形以后外接球不变，按直棱柱算更方便")) }
            return rows
        }
        guard let b = m.ball, let body else { return rows }
        if case .insphere = o.definition {
            rows.append(.init(title: "半径：3 × 体积 ÷ 表面积", latex: "r=\\frac{3V}{S}" + Self.equals(b.radius)))
            rows.append(.init(title: "球的表面积", latex: "4\\pi r^2" + Self.equals(m.surfaceArea, pi: true)))
            rows.append(.init(title: "球的体积", latex: "\\frac{4}{3}\\pi r^3" + Self.equals(m.volume, pi: true)))
            return rows
        }
        if let c = SpaceCompletion.of(body) { rows.append(.init(title: "", latex: nil, text: Self.reason(c))) }
        switch SpaceBall.route(body) {
        case .box(let e): rows.append(.init(title: "体对角线是直径", latex: "2R=" + Self.diagonal(e)))
        case .prism(let r, let h):
            rows.append(.init(title: "底面外接圆半径 $r$、高 $h$", latex: "r" + Self.equals(r) + ",\\ h" + Self.equals(h)))
            rows.append(.init(title: "球心在两底外心连线的中点", latex: "R^2=r^2+\\left(\\frac{h}{2}\\right)^2" + Self.equals(b.radius * b.radius)))
        case .cone(let r, let h):
            rows.append(.init(title: "底面外接圆半径 $r$、高 $h$", latex: "r" + Self.equals(r) + ",\\ h" + Self.equals(h)))
            rows.append(.init(title: "球心在高上", latex: "R^2=(h-R)^2+r^2"))
        case nil: break
        }
        rows.append(.init(title: "半径", latex: "R" + Self.equals(b.radius)))
        rows.append(.init(title: "球的表面积", latex: "4\\pi R^2" + Self.equals(m.surfaceArea, pi: true)))
        rows.append(.init(title: "球的体积", latex: "\\frac{4}{3}\\pi R^3" + Self.equals(m.volume, pi: true)))
        return rows
    }
    private static func diagonal(_ e: Vec3) -> String {
        "\\sqrt{" + [e.x, e.y, e.z].map(square).joined(separator: "+") + "}" + equals(e.length)
    }

    // MARK: 画出半径

    /// 选中的是有球心的球，还没画过半径
    var canDrawRadius: Bool {
        guard let o = selectedObjects.first, selection.count == 1, o.definition.isAuxiliarySolid, case .solid(let m)? = geometry[o.id], m.ball != nil else { return false }
        guard let c = scene.objects.first(where: { $0.definition == .sphereCenter(o.id) }) else { return true }
        return !scene.objects.contains { if case .segment(c.id, _) = $0.definition { return $0.label.text?.lowercased() == "r" }; return false }
    }

    /// 外接球连到一个顶点；内切球连到底面上的切点，带直角标记
    func drawRadius() {
        guard canDrawRadius, let o = selectedObjects.first else { return }
        let ids = o.definition.dependencies, g = geometry
        guard let body = SpaceBall.body(ids, g), case .solid(let m)? = g[o.id], let ball = m.ball else { return }
        var added: [SpaceObject] = []
        let center: UUID
        if let c = scene.objects.first(where: { $0.definition == .sphereCenter(o.id) }) {
            center = c.id
            if c.hidden, visiblePoint(at: ball.center) == nil { updateScene { s in for i in s.objects.indices where s.objects[i].id == c.id { s.objects[i].hidden = false } } }
        } else {
            let c = centerObject(of: o.id, excluding: [])
            added.append(c); center = c.id
        }
        func vertex(_ i: Int) -> UUID {
            let p = body.vertices[i]
            if let q = visiblePoint(at: p) { return q }
            return ids.count == 4 ? ids[i] : hiddenObject(.solidVertex(solid: ids[0], index: i), into: &added)
        }
        let end: UUID
        var touching: UUID?
        if case .insphere = o.definition {
            // 切点最低的面，一般就是底面
            let face = body.faces.min { Self.touch($0, body, ball).z < Self.touch($1, body, ball).z - 1e-9 } ?? body.faces[0]
            let n = face.count, v = [0, n / 3, 2 * n / 3].map { vertex(face[$0]) }
            let plane = hiddenObject(.plane3(a: v[0], b: v[1], c: v[2]), into: &added)
            let foot = SpaceObject(name: scene.nextName(for: .foot(point: center, target: plane), excluding: Set(added.map(\.name))),
                                   definition: .foot(point: center, target: plane), label: LabelSpec(visible: false, auto: true))
            added.append(foot)
            end = foot.id
            touching = plane
        } else { end = vertex(clearestVertex(body, from: ball.center)) }
        let line = SpaceDefinition.segment(a: center, b: end)
        let segment = SpaceObject(name: scene.nextName(for: line, excluding: Set(added.map(\.name))), definition: line, style: Style(color: .red, lineWidth: Style.standardWidth),
                                  label: LabelSpec(text: touching == nil ? "R" : "r", visible: true, auto: true))
        added.append(segment)
        if let touching { added.append(rightMark(segment.id, touching)) }
        perform("画出半径") { $0.objects += added }
    }
    private static func touch(_ f: [Int], _ m: SpaceMesh, _ b: SpaceBall) -> Vec3 {
        let a = m.vertices[f[0]], n = (m.vertices[f[f.count / 3]] - a).cross(m.vertices[f[2 * f.count / 3]] - a)
        let u = n.length > 0 ? n * (1 / n.length) : n
        return b.center - u * (b.center - a).dot(u)
    }

    /// 半径画到哪个顶点：在屏幕上离各条棱最开、自己也够长的那个
    private func clearestVertex(_ m: SpaceMesh, from o: Vec3) -> Int {
        func screen(_ p: Vec3) -> Vec2 { view.project(p, in: viewSize).point.vec }
        let c = screen(o)
        // 圆锥、圆台在底面圆周上挑，四分之一圈一个
        let all = m.surface == nil ? Array(m.vertices.indices) : Array(stride(from: 0, to: min(48, m.vertices.count), by: 6))
        func score(_ i: Int) -> Double {
            let v = screen(m.vertices[i]), d = c - v
            guard d.length > 1 else { return 0 }
            var open = 90.0
            for e in m.edges where m.surface == nil && (e.a == i || e.b == i) {
                let w = screen(m.vertices[e.a == i ? e.b : e.a]) - v
                guard w.length > 1 else { continue }
                open = min(open, acos(max(-1, min(1, d.normalized.dot(w.normalized)))) * 180 / .pi)
            }
            return min(open, 25) * d.length
        }
        return all.max { score($0) < score($1) - 1e-6 } ?? 0
    }
}
