import Foundation

extension SpaceScene {
    /// 二维画板的立体图形 → 三维场景：立体、它的顶点和棱上的点、连接这些点的线段和多边形、截面。
    /// 二维的“左右、纵深”对应三维的 y、−x（同一种斜二测，画出来朝向不变）
    public static func from(_ solid: UUID, in sketch: Sketch, view: SpaceView) -> SpaceScene? {
        guard let source = sketch[solid], case .solid(let spec) = source.definition else { return nil }
        let corners = SolidBuilder.vertices3D(spec)
        func p3(_ v: Vec3) -> Vec3 { Vec3(-v.y, v.x, v.z) }
        var scene = SpaceScene(name: source.name, view: view), map: [UUID: UUID] = [:]
        func add(_ name: String, _ d: SpaceDefinition, like o: GeoObject?, hidden: Bool = false) -> UUID {
            let used = Set(scene.objects.map(\.name))
            var n = SpaceObject(name: name.isEmpty || used.contains(name) ? scene.nextName(for: d) : name, definition: d, hidden: hidden)
            if let o {
                n.style = o.style; n.hidden = o.hidden
                n.label.visible = o.label.visible; n.label.text = o.label.text; n.label.fontSize = o.label.fontSize
            }
            scene.objects.append(n)
            return n.id
        }
        func num(_ v: Double) -> String { let r = (v * 1e9).rounded() / 1e9; return r == r.rounded() && abs(r) < 1e15 ? String(Int64(r)) : String(r) }
        func point(_ v: Vec3) -> SpaceDefinition { let q = p3(v); return .point(x: num(q.x), y: num(q.y), z: num(q.z)) }

        // 顶点：题目里有名字的用它的名字，其余的隐藏
        var corner: [Int: UUID] = [:]
        for o in sketch.objects { if case .solidVertex(solid, let i) = o.definition, corners.indices.contains(i), corner[i] == nil {
            corner[i] = add(o.name, point(corners[i]), like: o); map[o.id] = corner[i]
        } }
        func vertex(_ i: Int) -> UUID {
            if let id = corner[i] { return id }
            let id = add("", point(corners[i]), like: nil, hidden: true)
            corner[i] = id
            return id
        }
        let style = source.style
        var made: UUID?
        switch spec.kind {
        case .cuboid, .prism, .pyramid:
            let n = spec.kind == .cuboid ? 4 : spec.clampedSides
            let base = add("", .polygon((0..<n).map(vertex)), like: nil, hidden: true)
            if spec.kind == .pyramid { made = add(source.name, .pyramidFrom(polygon: base, apex: vertex(n)), like: nil) }
            else {
                let v = add("", .vector(a: vertex(0), b: vertex(n)), like: nil, hidden: true)
                made = add(source.name, .prismFrom(polygon: base, extrusion: .vector(v)), like: nil)
            }
        case .cylinder, .cone, .frustum, .sphere:
            var s = SpaceSolidSpec(kind: spec.kind, origin: .zero, height: spec.height, radius: spec.radius, topRadius: spec.topRadius)
            s.axis = .unitZ
            made = add(source.name, .solid(s), like: nil)
        }
        guard let made, let k = scene.objects.firstIndex(where: { $0.id == made }) else { return nil }
        scene.objects[k].style.color = style.color
        scene.objects[k].style.lineWidth = style.lineWidth
        if style.fillOpacity > 0 { scene.objects[k].style.fillOpacity = style.fillOpacity }
        map[solid] = made

        // 棱上的点、线段、多边形、中点、截面：能对上的都带过来
        for o in sketch.objects where map[o.id] == nil {
            func m(_ id: UUID) -> UUID? { map[id] }
            var d: SpaceDefinition?
            switch o.definition {
            case .solidEdgePoint(solid, let i, let j, let t):
                guard corners.indices.contains(i), corners.indices.contains(j) else { continue }
                let seg = add("", .segment(a: vertex(i), b: vertex(j)), like: nil, hidden: true)
                d = .pointOnLine(line: seg, t: t)
            case .midpoint(let a, let b): if let a = m(a), let b = m(b) { d = .midpoint(a: a, b: b) }
            case .lineThrough(let a, let b, let kind):
                if let a = m(a), let b = m(b) {
                    switch kind { case .segment: d = .segment(a: a, b: b); case .line: d = .line(a: a, b: b); case .ray: d = .ray(a: a, b: b); case .vector: d = .vector(a: a, b: b) }
                }
            case .polygon(let ids): let r = ids.compactMap(m); if r.count == ids.count, r.count >= 3 { d = .polygon(r) }
            case .section(let a, let b, let c):
                if let a = m(a), let b = m(b), let c = m(c) {
                    d = .section(solid: made, plane: add("", .plane3(a: a, b: b, c: c), like: nil, hidden: true))
                }
            default: break
            }
            if let d { map[o.id] = add(o.name, d, like: o) }
        }
        return scene
    }
}
