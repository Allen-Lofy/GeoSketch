import Foundation
import GeoKernel

/// 建系、坐标、向量：Mac 和网页的属性栏共用
extension SpaceEditorModel {
    // MARK: 坐标系

    /// 坐标按哪个坐标系算：选中的、最后建的；都没有就是画板自己的坐标轴
    var activeFrame: (object: SpaceObject?, frame: SpaceFrame) {
        let g = geometry
        func frame(_ o: SpaceObject) -> SpaceFrame? { if case .frame(let f)? = g[o.id] { return f }; return nil }
        let all = scene.objects.filter { $0.definition.kind == .axes && frame($0) != nil }
        guard let o = all.first(where: { selection.contains($0.id) }) ?? all.last(where: { !$0.hidden }) ?? all.last, let f = frame(o) else { return (nil, .world) }
        return (o, f)
    }

    /// 连点两下原点：用立体在这个顶点上的三条两两垂直的棱建系（z 轴取最朝上的一条，x、y 按右手系排）
    func autoFrame(at origin: UUID, into added: inout [SpaceObject]) -> SpaceDefinition? {
        guard let o = geometryWith(added)[origin]?.asPoint else { return nil }
        for s in scene.objects where !s.hidden {
            guard case .solid(let m)? = geometry[s.id], m.surface == nil, let i = m.vertices.firstIndex(where: { $0.distance(to: o) < 1e-6 }) else { continue }
            let ends = m.edges.compactMap { $0.a == i ? $0.b : $0.b == i ? $0.a : nil }
            func dir(_ k: Int) -> Vec3 { (m.vertices[k] - o).normalized }
            for (a, b, c) in [(0, 1, 2), (0, 1, 3), (0, 2, 3), (1, 2, 3)] where c < ends.count {
                let t = [ends[a], ends[b], ends[c]]
                guard abs(dir(t[0]).dot(dir(t[1]))) < 1e-6, abs(dir(t[0]).dot(dir(t[2]))) < 1e-6, abs(dir(t[1]).dot(dir(t[2]))) < 1e-6 else { continue }
                let z = t.max { abs(dir($0).z) < abs(dir($1).z) }!
                var xy = t.filter { $0 != z }
                if dir(xy[0]).cross(dir(xy[1])).dot(dir(z)) < 0 { xy.reverse() }
                let ids = [xy[0], xy[1], z].map { hiddenObject(.solidVertex(solid: s.id, index: $0), into: &added) }
                return .frame(origin: origin, x: ids[0], y: ids[1], z: ids[2])
            }
        }
        return nil
    }

    /// 建好以后：收起画板自己的坐标轴，免得两套叠在一起
    func frameCreated(_ id: UUID) {
        if scene.axes.showAxes { updateScene { $0.axes.showAxes = false } }
        guard case .frame(let f)? = geometry[id] else { return }
        status.message = f.ez.z < -1e-6 ? "已建系，但 z 轴朝下；撤销后换一下 x、y 轴的先后就朝上"
            : "已建系；选中点、向量或平面，右侧有坐标、数量积和法向量"
    }

    // MARK: 属性栏里的几行

    /// latex 为 nil 时 text 是普通文字
    struct CoordinateRow: Equatable { var title: String, latex: String?, text = "" }

    private static func scalar(_ v: Double) -> String {
        let x = abs(v) < 1e-10 ? 0 : v
        return ExactValue.surd(x) ?? ExactValue.latex(x) ?? AxesLayoutFormat.format(x, decimals: 3)
    }
    private static func degrees(_ v: Double) -> String { AxesLayoutFormat.format(v, decimals: 2) + "^\\circ" }

    /// 向量的写法：两端是有名字的点就写 AB 上加箭头
    private func vectorName(_ o: SpaceObject) -> String {
        switch o.definition {
        case .vector(let a, let b), .segment(let a, let b):
            if let p = object(a), let q = object(b), !p.hidden, !q.hidden { return "\\overrightarrow{\(p.name)\(q.name)}" }
        default: break
        }
        if let t = o.label.text, t.hasPrefix("\\vec") { return t }
        return "\\vec{\(o.name)}"
    }

    /// 平面里两个不共线的方向，尽量用决定它的点，写得出名字
    private func spanning(_ o: SpaceObject) -> [(name: String, v: Vec3)] {
        let g = geometry
        let ids = o.definition.dependencies.filter { g[$0]?.asPoint != nil }
        func pair(_ i: Int, _ j: Int) -> (String, Vec3)? {
            guard let a = object(ids[i]), let b = object(ids[j]), let p = g[ids[i]]?.asPoint, let q = g[ids[j]]?.asPoint else { return nil }
            return ("\\overrightarrow{\(a.name)\(b.name)}", q - p)
        }
        guard ids.count >= 3, let u = pair(0, 1), let v = (2..<ids.count).lazy.compactMap({ pair(0, $0) }).first(where: { $0.1.cross(u.1).length > 1e-9 }) else { return [] }
        return [(u.0, u.1), (v.0, v.1)]
    }

    private func normal(_ o: SpaceObject, _ f: SpaceFrame) -> Vec3? {
        guard case .plane(_, let n, _, _)? = geometry[o.id]?.supportingPlane else { return nil }
        let v = f.components(of: n)
        return neatDirection(v) ?? v
    }

    /// 选中的对象在当前坐标系里的坐标、数量积、法向量、角
    func coordinateRows() -> [CoordinateRow] {
        let g = geometry, (frameObject, f) = activeFrame
        let objs = selectedObjects.filter { $0.definition.kind != .axes }
        func text(_ v: Vec3) -> String { SpaceVectors.coordinateText(v, latex: true).replacingOccurrences(of: ", ", with: ",\\,") }
        func vector(_ o: SpaceObject) -> Vec3? {
            if case .line(_, let d, let k)? = g[o.id] { return f.components(of: k.isFinite ? d : neatDirection(f.components(of: d)).map { f.ex * $0.x + f.ey * $0.y + f.ez * $0.z } ?? d) }
            return nil
        }
        if objs.isEmpty {
            // 只选了坐标系：列出看得见的点
            guard let frameObject, selection == [frameObject.id] else { return [] }
            return scene.objects.filter { !$0.hidden && $0.definition.kind == .point }.prefix(16).compactMap { o in
                g[o.id]?.asPoint.map { .init(title: "", latex: o.name + text(f.coordinates(of: $0))) }
            }
        }
        if objs.count == 1, let o = objs.first {
            if let p = g[o.id]?.asPoint { return frameObject == nil ? [] : [.init(title: "坐标", latex: o.name + text(f.coordinates(of: p)))] }
            if let v = vector(o) {
                let finite: Bool = { if case .line(_, _, let k)? = g[o.id] { return k.isFinite }; return false }()
                var rows = [CoordinateRow(title: finite ? "坐标" : "方向向量", latex: vectorName(o) + "=" + text(v))]
                if finite { rows.append(.init(title: "模", latex: "|\(vectorName(o))|=" + Self.scalar(v.length))) }
                return rows
            }
            guard let n = normal(o, f) else { return [] }
            var rows: [CoordinateRow] = []
            let s = spanning(o).map { (name: $0.name, v: f.components(of: $0.v)) }
            if s.count == 2, let steps = SpaceVectors.normalSteps(s[0].v, s[1].v) {
                rows += s.map { .init(title: "", latex: $0.name + "=" + text($0.v)) }
                rows.append(.init(title: "设法向量 $\\vec{n}=(x,\\,y,\\,z)$", latex: steps.equations))
            }
            rows.append(.init(title: rows.isEmpty ? "法向量" : "取", latex: "\\vec{n}=" + text(n)))
            return rows
        }
        guard objs.count == 2 else { return [] }
        let a = objs[0], b = objs[1]
        if let u = vector(a), let v = vector(b) { return product(vectorName(a), u, vectorName(b), v) }
        // 一线一面、两个面：用法向量算
        let lines = objs.filter { vector($0) != nil }, planes = objs.filter { normal($0, f) != nil }
        if let l = lines.first, let p = planes.first, let u = vector(l), let n = normal(p, f), let c = SpaceVectors.cosine(u, n) {
            let name = vectorName(l)
            return [.init(title: "", latex: name + "=" + text(u)), .init(title: "平面 \(p.label.text == nil ? p.name : "") 的法向量", latex: "\\vec{n}=" + text(n)),
                    .init(title: "线面角 $\\theta$", latex: "\\sin\\theta=\\left|\\cos\\langle\(name),\\vec{n}\\rangle\\right|=" + Self.scalar(abs(c))),
                    .init(title: "", latex: "\\theta=" + Self.degrees(asin(min(1, abs(c))) * 180 / .pi))]
        }
        if planes.count == 2, let m = normal(a, f), let n = normal(b, f), let c = SpaceVectors.cosine(m, n) {
            return [.init(title: "法向量", latex: "\\vec{n_1}=" + text(m)), .init(title: "", latex: "\\vec{n_2}=" + text(n)),
                    .init(title: "夹角的余弦", latex: "\\cos\\langle\\vec{n_1},\\vec{n_2}\\rangle=" + Self.scalar(c)),
                    .init(title: "", latex: nil, text: abs(c) < 1e-9 ? "两个平面垂直" : "二面角是 " + AxesLayoutFormat.format(acos(min(1, abs(c))) * 180 / .pi, decimals: 2) + "° 或它的补角，看图确定")]
        }
        return []
    }

    private func product(_ an: String, _ a: Vec3, _ bn: String, _ b: Vec3) -> [CoordinateRow] {
        func text(_ v: Vec3) -> String { SpaceVectors.coordinateText(v, latex: true).replacingOccurrences(of: ", ", with: ",\\,") }
        var rows = [CoordinateRow(title: "", latex: an + "=" + text(a)), .init(title: "", latex: bn + "=" + text(b)),
                    .init(title: "数量积", latex: "\(an)\\cdot\(bn)=" + SpaceVectors.dotSteps(a, b))]
        if let c = SpaceVectors.cosine(a, b) {
            rows.append(.init(title: "夹角", latex: "\\cos\\theta=\\frac{\(Self.scalar(a.dot(b)))}{\(Self.scalar(a.length))\\cdot \(Self.scalar(b.length))}=" + Self.scalar(c)))
            rows.append(.init(title: "", latex: "\\theta=" + Self.degrees(acos(c) * 180 / .pi)))
            if abs(c) < 1e-9 { rows.append(.init(title: "", latex: nil, text: "数量积为 0，两个向量垂直")) }
            if abs(abs(c) - 1) < 1e-9 { rows.append(.init(title: "", latex: nil, text: c > 0 ? "两个向量同向" : "两个向量反向")) }
        }
        return rows
    }

    // MARK: 在图上标坐标

    private func coordinateLabel(_ o: SpaceObject, _ frame: SpaceObject?) -> String {
        let args = o.name + (frame.map { ", " + $0.name } ?? "")
        return o.name + "(" + ["x", "y", "z"].map { "{{\($0)(\(args)):exact}}" }.joined(separator: ",") + ")"
    }
    private var labelPoints: [SpaceObject] {
        scene.objects.filter { o in
            guard !o.hidden, o.definition.kind == .point, geometry[o.id]?.asPoint != nil else { return false }
            guard let t = o.label.text, !t.isEmpty else { return true }
            return t == o.name || t.hasPrefix(o.name + "({{x(")
        }
    }
    /// 看得见的点都标着坐标
    var showsCoordinates: Bool {
        let ps = labelPoints
        return !ps.isEmpty && ps.allSatisfy { $0.label.text?.contains("{{x(") == true }
    }
    /// 给看得见的点标上当前坐标系里的坐标，或者改回只标名字。自己写过别的文字的点不动
    func setShowsCoordinates(_ on: Bool) {
        let frame = activeFrame.object
        let texts = Dictionary(uniqueKeysWithValues: labelPoints.map { ($0.id, on ? coordinateLabel($0, frame) : nil) })
        edit(Set(texts.keys), action: on ? "标出坐标" : "只标名字") { o in
            o.label.text = texts[o.id] ?? nil
            if on { o.label.visible = true }
        }
    }
}

private extension Vec3 {
    var normalized: Vec3 { length > 1e-12 ? self * (1 / length) : self }
}
