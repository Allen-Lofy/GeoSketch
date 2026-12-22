import Foundation

/// GeoGebra 文件里的三维图形 → 三维画板的场景。数值、滑块、表达式借用平面导入的翻译
final class GGBSpaceBuilder {
    var scene = SpaceScene(name: "场景 1")
    var report = GeoGebraImport.Report()
    private let flat = GGBBuilder(files: [:])
    private var ids: [String: UUID] = [:]
    private var elements: [String: MiniXMLNode] = [:]
    private var approximated = Set<String>()
    private var helperCount = 0, textCount = 0
    private var geometry: [UUID: SpaceGeometry] { SpaceSolver.solve(scene) }

    static func isSpatial(_ type: String) -> Bool {
        type.hasSuffix("3d") || ["polyhedron", "quadric", "quadricpart", "quadriclimited", "net", "functionnvar", "surfacecartesian"].contains(type)
    }

    // MARK: 主流程

    func run(root: MiniXMLNode, construction cons: MiniXMLNode) {
        readView(root)
        for el in cons.all("element") { if let l = el["label"] { elements[l] = el } }
        flat.elements = elements
        flat.spatialCall = { [unowned self] name, a in self.measure(name, a) }
        var produced = Set<String>()
        for c in cons.children {
            if c.name == "command" { produced.formUnion(flat.args(c.first("output"))) }
            if c.name == "expression", let l = c["label"] { produced.insert(l) }
        }
        for node in cons.children {
            switch node.name {
            case "element":
                guard let l = node["label"], !produced.contains(l), ids[l] == nil else { continue }
                independent(l, node)
            case "expression": if let l = node["label"], let e = node["exp"] { expression(l, e) }
            case "command": command(node)
            default: continue
            }
        }
        let g = geometry
        let loose = scene.objects.contains { switch $0.definition { case .pointOnCurve, .pointOnSurface, .hitPoint: true; default: false } }
        for o in scene.objects where !approximated.contains(o.name) && !o.hidden {
            guard let p = g[o.id]?.asPoint, let q = elements[o.name].flatMap(cached) else { continue }
            // 曲面和截线是一段段折线，上面的点差一点点是正常的
            if p.distance(to: q) > (loose ? 0.02 : 1e-6) * max(1, q.length) { report.mismatched.append(o.name) }
        }
        if elements.values.contains(where: { $0.first("condition") != nil }) {
            report.notes.append("原文件里有“满足条件才显示”的对象，导入后都按当时的显示状态处理。")
        }
    }

    private func readView(_ root: MiniXMLNode) {
        guard let v = root.first("euclidianView3D") else { return }
        if let c = v.first("coordSystem") {
            // 默认 zAngle = -60、xAngle = 20：x 轴朝左下、y 轴朝右
            scene.view.yaw = (ggbNumber(c["zAngle"]) ?? -60) + 90
            scene.view.pitch = min(89, max(-89, ggbNumber(c["xAngle"]) ?? 20))
            scene.view.scale = min(400, max(5, ggbNumber(c["scale"]) ?? 50))
            scene.view.center = Vec3(0, 0, -(ggbNumber(c["zZero"]) ?? 0))
        }
        if v.first("projection")?["type"] == "1" { scene.view.projection = .perspective(distance: 16) }
        let set = v.first("evSettings")
        scene.axes.showAxes = set?["axes"] != "false"
        scene.axes.showGrid = set?["grid"] == "true"
    }

    private func independent(_ l: String, _ el: MiniXMLNode) {
        switch el["type"] ?? "" {
        case "numeric", "angle": slider(l, el)
        case "point", "point3d":
            guard let p = cached(el) else { report.skipped.append("\(l)（没有坐标的点）"); return }
            put(l, fixed(p))
            report.converted += 1
        case "boolean", "button", "textfield": report.skipped.append("\(l)（按钮、复选框）")
        default: approximate(l, why: "自由的对象")
        }
    }

    private func slider(_ l: String, _ el: MiniXMLNode) {
        flat.slider(l, el)
        guard let id = flat.ids[l], case .slider(let v, let lo, let hi, let step, _, _)? = flat.s[id]?.definition else { return }
        // 三维的滑块放在画面左下角，一个摞一个
        let n = Double(scene.objects.filter { $0.definition.kind == .slider && !$0.hidden }.count)
        let id3 = put(l, .slider(value: v, min: lo, max: hi, step: step, x: 24, y: 28 + 34 * n))
        if el.first("slider") == nil { edit(id3) { $0.hidden = true } }
        report.converted += 1
    }

    private func expression(_ l: String, _ exp: String) {
        let el = elements[l], type = el?["type"] ?? ""
        switch type {
        case "numeric", "angle":
            if el?.first("slider") != nil || Double(exp.trimmingCharacters(in: .whitespaces)) != nil { if let el { slider(l, el) } }
            else if number(l, exp) { report.converted += 1 } else { approximate(l, why: exp) }
        case "point", "point3d":
            if let d = pointDefinition(exp) { put(l, d); report.converted += 1 } else { approximate(l, why: exp) }
        case "vector", "vector3d":
            if let d = pointDefinition(exp) { put(l, .vector(a: origin(), b: hidden(d))); report.converted += 1 } else { approximate(l, why: exp) }
        case "function", "functionnvar":
            guard let eq = exp.firstIndex(of: "="), let open = exp.firstIndex(of: "("), let close = exp[..<eq].lastIndex(of: ")"), open < close else { approximate(l, why: exp); return }
            let vars = exp[exp.index(after: open)..<close].split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }
            var rhs = String(exp[exp.index(after: eq)...])
            if vars.count == 1 {
                if let e = flat.construction(rhs, variable: vars[0], as: "x") { flat.functions[l] = e; report.converted += 1 } else { report.skipped.append("\(l)（\(exp)）") }
                return
            }
            guard vars.count == 2 else { approximate(l, why: exp); return }
            if vars != ["x", "y"] { rhs = rename(rhs, [(vars[0], "x"), (vars[1], "y")]) }
            guard let z = expr(rhs, ["x", "y"]) else { approximate(l, why: exp); return }
            put(l, .surface(SpaceSurfaceSpec(z: z, u: ("-3", "3"), v: ("-3", "3"))))
            report.converted += 1
            report.notes.append("曲面 \(l) 在 GeoGebra 里画满整个视图，这里先画 x、y 从 -3 到 3，可以在属性栏里改范围。")
        case "text":
            guard let t = flat.textContent(exp, latex: el?.first("isLaTeX")?["val"] == "true") else { report.skipped.append("\(l)（文本）"); return }
            textCount += 1
            let id = put(l, .text(x: 24, y: 300 + 28 * Double(textCount)))
            edit(id) { $0.label = LabelSpec(text: t, visible: true, offset: .zero, fontSize: 16, color: $0.style.color) }
            report.converted += 1
        case "list":
            if flat.items(exp) != nil { flat.lists[l] = flat.items(exp); report.converted += 1 } else { report.skipped.append("\(l)（列表）") }
        default:
            if let q = quadric(el) { put(l, q); report.converted += 1 }
            else if approximate(l, why: exp, quiet: GGBBuilder.isPlainEquation(exp.replacingOccurrences(of: "z", with: "x"))) { report.converted += 1 }
        }
    }

    private func command(_ node: MiniXMLNode) {
        let name = node["name"] ?? ""
        let inp = flat.args(node.first("input")).map { $0.trimmingCharacters(in: .whitespaces) }, out = flat.args(node.first("output"))
        let ok = handle(name, inp, out)
        for l in out where !l.isEmpty {
            if ids[l] != nil || flat.numbers[l] != nil || flat.lists[l] != nil { if ok, !approximated.contains(l) { report.converted += 1 } }
            // 立体的棱和面、截面的边跟着立体画，不用另外作；别的命令用到时再说
            else if ok, ["segment3d", "polygon3d", "segment", "polygon", "conic3d", "quadricpart"].contains(elements[l]?["type"] ?? "") { report.converted += 1 }
            else { approximate(l, why: name) }
        }
    }

    // MARK: 命令

    // swiftlint:disable:next cyclomatic_complexity function_body_length
    private func handle(_ name: String, _ inp: [String], _ out: [String]) -> Bool {
        guard let first = out.first(where: { !$0.isEmpty }) else { return false }
        let a = inp.first ?? "", b = inp.count > 1 ? inp[1] : ""
        switch name {
        case "Midpoint", "Center", "Centre":
            if inp.count == 2, let p = point(a), let q = point(b) { put(first, .midpoint(a: p, b: q)); return true }
            if let (p, q) = endpoints(a) { put(first, .midpoint(a: p, b: q)); return true }
            if let s = solid(a), case .solid(let spec)? = object(s)?.definition, spec.kind == .sphere { put(first, .sphereCenter(s)); return true }
            return false
        case "Point":
            guard let host = ids[a], let p = elements[first].flatMap(cached), let g = geometry[host] else { return false }
            switch g {
            case .line(let q, let d, let k):
                let t = (p - q).dot(d) / d.dot(d)
                put(first, .pointOnLine(line: host, t: k == .line ? t : max(0, k.isFinite ? min(1, t) : t)))
            case .plane, .polygon:
                guard case .plane(let q, _, let u, let v) = g.supportingPlane else { return false }
                put(first, .pointOnPlane(plane: host, u: (p - q).dot(u), v: (p - q).dot(v)))
            case .surface(let s): guard let q = s.nearest({ $0.distance(to: p) }) else { return false }; put(first, .pointOnSurface(surface: host, u: q.u, v: q.v))
            case .curve(let c): guard let t = c.nearest({ $0.distance(to: p) }) else { return false }; put(first, .pointOnCurve(curve: host, t: t))
            default: return false
            }
            return true
        case "PointIn": return false
        case "Segment", "Line", "Ray", "Vector":
            if inp.count == 1, name == "Vector", let p = point(a) { put(first, .vector(a: origin(), b: p)); return true }
            guard inp.count == 2, let p = point(a) else { return false }
            if let q = point(b) {
                put(first, name == "Segment" ? .segment(a: p, b: q) : name == "Line" ? .line(a: p, b: q) : name == "Ray" ? .ray(a: p, b: q) : .vector(a: p, b: q))
            } else if name == "Line", let l = line(b) { put(first, .parallelLine(point: p, line: l)) } else { return false }
            return true
        case "OrthogonalLine", "PerpendicularLine":
            guard inp.count >= 2, let p = point(a) else { return false }
            if let q = plane(b) { put(first, .perpendicularToPlane(point: p, plane: q)); return true }
            if inp.count == 2 || inp.last == "space", let l = line(b) { put(first, .perpendicularLine(point: p, line: l)); return true }
            return false
        case "Plane":
            if inp.count == 3, let p = point(a), let q = point(b), let r = point(inp[2]) { put(first, .plane3(a: p, b: q, c: r)); return true }
            if inp.count == 1, let g = ids[a], case .polygon(let v)? = object(g)?.definition { put(first, .plane3(a: v[0], b: v[1], c: v[2])); return true }
            guard inp.count == 2 else { return false }
            if let p = point(a) {
                if let l = line(b) { put(first, .planePointLine(point: p, line: l)); return true }
                if let q = plane(b) { put(first, .parallelPlane(point: p, plane: q)); return true }
            } else if let l = line(a), let m = line(b), let p = object(m)?.definition.dependencies.first, object(p)?.definition.kind == .point {
                put(first, .planePointLine(point: p, line: l)); return true
            }
            return false
        case "OrthogonalPlane", "PerpendicularPlane":
            guard inp.count == 2, let p = point(a), let l = line(b) else { return false }
            put(first, .planePerpendicular(point: p, line: l)); return true
        case "Polygon":
            var v = (inp.count == 1 ? flat.items(a) ?? inp : inp).map(point)
            if v.contains(where: { $0 == nil }), v.count >= 3, v[0] != nil, v[1] != nil {
                // 正多边形：其余顶点按文件里存的位置
                v = [v[0], v[1]] + out.dropFirst().filter { elements[$0]?["type"]?.hasPrefix("point") == true }.map { l in elements[l].flatMap(cached).map { put(l, fixed($0), approximate: true) } }
            }
            guard v.count >= 3, v.allSatisfy({ $0 != nil }) else { return false }
            put(first, .polygon(v.map { $0! }))
            edges(out, v.map { $0! })
            return true
        case "Prism", "Pyramid":
            if inp.count == 2, let base = ids[a], case .polygon(let v)? = object(base)?.definition {
                if name == "Pyramid", let p = point(b) { put(first, .pyramidFrom(polygon: base, apex: p)) }
                else if name == "Prism", let p = point(b) { put(first, .prismFrom(polygon: base, extrusion: .vector(hidden(.vector(a: v[0], b: p))))) }
                else if name == "Prism", let h = number(b) { put(first, .prismFrom(polygon: base, extrusion: .height(h))) } else { return false }
                vertices(first, out); return true
            }
            let p = inp.map(point)
            guard p.count >= 4, p.allSatisfy({ $0 != nil }) else { return false }
            let base = hidden(.polygon(p.dropLast().map { $0! }))
            put(first, name == "Pyramid" ? .pyramidFrom(polygon: base, apex: p.last!!) : .prismFrom(polygon: base, extrusion: .vector(hidden(.vector(a: p[0]!, b: p.last!!)))))
            vertices(first, out)
            return true
        case "Cube", "Tetrahedron":
            guard inp.count >= 2, let p = point(a), let q = point(b) else { return false }
            let points = out.filter { elements[$0]?["type"]?.hasPrefix("point") == true }
            guard let r = inp.count > 2 ? point(inp[2]) : points.first.flatMap({ l in elements[l].flatMap(cached).map { put(l, fixed($0), approximate: true) } }) else { return false }
            let n = [p, q, r].map { object($0)!.name }
            /// (B−A)×(C−B) 的一个分量
            func normal(_ i: Int) -> String {
                let (j, k) = (["y", "z", "x"][i], ["z", "x", "y"][i])
                return "((\(j)(\(n[1]))-\(j)(\(n[0])))*(\(k)(\(n[2]))-\(k)(\(n[1])))-(\(k)(\(n[1]))-\(k)(\(n[0])))*(\(j)(\(n[2]))-\(j)(\(n[1]))))"
            }
            let axes = ["x", "y", "z"], side = "dist(\(n[0]),\(n[1]))"
            func made(_ f: (Int) -> String) -> UUID { hidden(.point(x: f(0), y: f(1), z: f(2))) }
            if name == "Cube" {
                let d = made { "\(axes[$0])(\(n[0]))+\(axes[$0])(\(n[2]))-\(axes[$0])(\(n[1]))" }
                let e = made { "\(axes[$0])(\(n[0]))+\(normal($0))/\(side)" }
                put(first, .prismFrom(polygon: hidden(.polygon([p, q, r, d])), extrusion: .vector(hidden(.vector(a: p, b: e)))))
            } else {
                // 顶点在底面中心正上方 √6/3·a；叉积的长度是 √3/2·a²
                let e = made { "(\(axes[$0])(\(n[0]))+\(axes[$0])(\(n[1]))+\(axes[$0])(\(n[2])))/3+\(normal($0))*2*sqrt(2)/3/\(side)" }
                put(first, .pyramidFrom(polygon: hidden(.polygon([p, q, r])), apex: e))
            }
            vertices(first, out)
            return true
        case "Sphere", "Cone", "Cylinder":
            guard let c = point(a), let g = geometry[c]?.asPoint else { return false }
            // 半径现在是固定的数；原来跟着滑块、点变的，报告里说明
            if (inp.last.map { flat.value($0, sliders: false) == nil }) ?? true { approximated.insert(first); report.approximated.append("\(first)（半径固定成现在的大小）") }
            var spec = SpaceSolidSpec(kind: name == "Sphere" ? .sphere : name == "Cone" ? .cone : .cylinder, center: c)
            if name == "Sphere" {
                guard let r = number(b) ?? point(b).flatMap({ geometry[$0]?.asPoint?.distance(to: g) }) else { return false }
                spec.radius = r
            } else {
                guard inp.count == 3, let t = point(b).flatMap({ geometry[$0]?.asPoint }), let r = number(inp[2]) else { return false }
                spec.axis = t - g; spec.height = (t - g).length; spec.radius = r
            }
            put(first, .solid(spec))
            return true
        case "Circle":
            return circle(first, inp)
        case "Intersect", "IntersectPath", "IntersectConic", "IntersectRegion", "IntersectCurve":
            guard inp.count >= 2 else { return false }
            return intersect(inp, out, first)
        case "Angle":
            if inp.count >= 3, let p = point(a), let q = point(b), let r = point(inp[2]) { mark(first, .angleAt(a: p, vertex: q, c: r)); return true }
            guard inp.count == 2, let x = line(a) ?? plane(a), let y = line(b) ?? plane(b) else { return false }
            mark(first, .angle(a: x, b: y)); return true
        case "Net":
            guard inp.count == 2, let s = solid(a), let t = expr(b, []) else { return false }
            put(first, .net(solid: s, pattern: 0, amount: t))
            edit(s) { $0.hidden = true }
            return true
        case "Surface", "SurfaceCartesian":
            guard inp.count == 9 || inp.count == 7 else { return false }
            guard inp.count == 9 else { return false }
            let v = [inp[3], inp[6]]
            func e(_ i: Int) -> String? { expr(rename(inp[i], [(v[0], "u"), (v[1], "v")]), ["u", "v"]) }
            guard let x = e(0), let y = e(1), let z = e(2), let u0 = expr(inp[4], []), let u1 = expr(inp[5], []), let v0 = expr(inp[7], []), let v1 = expr(inp[8], []) else { return false }
            put(first, .surface(SpaceSurfaceSpec(form: .parametric, x: x, y: y, z: z, u: (u0, u1), v: (v0, v1))))
            return true
        case "Curve", "CurveCartesian":
            guard inp.count == 6 || inp.count == 5 else { return false }
            let k = inp.count - 3
            let c = (0..<k).map { expr(rename(inp[$0], [(inp[k], "t")]), ["t"]) }
            guard c.allSatisfy({ $0 != nil }), let t0 = expr(inp[k + 1], []), let t1 = expr(inp[k + 2], []) else { return false }
            put(first, .curve(SpaceCurveSpec(x: c[0]!, y: c[1]!, z: k == 3 ? c[2]! : "0", t: (t0, t1))))
            return true
        case "Rotate":
            // 点在水平面里绕另一个点（或 z 轴）转
            guard inp.count == 3, let p = point(a).flatMap(object)?.name, let t = expr(b, []),
                  let c = inp[2] == "zAxis" ? object(origin())?.name : point(inp[2]).flatMap(object)?.name else { return false }
            let (dx, dy) = ("(x(\(p))-x(\(c)))", "(y(\(p))-y(\(c)))")
            put(first, .point(x: "x(\(c))+\(dx)*cos(\(t))-\(dy)*sin(\(t))", y: "y(\(c))+\(dx)*sin(\(t))+\(dy)*cos(\(t))", z: "z(\(p))"))
            return true
        case "Translate", "Mirror", "Reflect", "Dilate":
            // 只管点：写成坐标的式子，拖动时照样跟着变
            guard let p = point(a).flatMap({ object($0)?.name }) else { return false }
            let q = b.isEmpty ? nil : point(b).flatMap { object($0)?.name }
            func made(_ f: (String) -> String) -> Bool { put(first, .point(x: f("x"), y: f("y"), z: f("z"))); return true }
            if name == "Translate", let v = q ?? ids[b].flatMap({ object($0)?.name }) { return made { "\($0)(\(p))+\($0)(\(v))" } }
            if name == "Mirror" || name == "Reflect", let q { return made { "2*\($0)(\(q))-\($0)(\(p))" } }
            if name == "Dilate", let k = expr(b, []) {
                let c = object(inp.count > 2 ? point(inp[2]) ?? origin() : origin())!.name
                return made { "\($0)(\(c))+(\(k))*(\($0)(\(p))-\($0)(\(c)))" }
            }
            return false
        default:
            if let l = out.first, elements[l]?["type"] == "list", let all = flat.items("\(name)(\(inp.joined(separator: ",")))") { flat.lists[l] = all; return true }
            guard let e = measure(name, inp) ?? flat.listNumber(name, inp) else { return false }
            flat.numbers[first] = e
            flat.numbersWithObjects.insert(first)
            return true
        }
    }

    private func intersect(_ inp: [String], _ out: [String], _ first: String) -> Bool {
        let l = [line(inp[0]), line(inp[1])], p = [plane(inp[0]), plane(inp[1])]
        if let x = l[0], let y = l[1] { put(first, .intersectLines(a: x, b: y)); return true }
        for (i, j) in [(0, 1), (1, 0)] {
            if let x = l[i] {
                if let y = p[j] { put(first, .intersectLinePlane(line: x, plane: y)); return true }
                if let y = ids[inp[j]], object(y)?.definition.kind == .function { for (k, n) in out.enumerated() where !n.isEmpty { put(n, .hitPoint(a: x, b: y, index: k)) }; return true }
            }
            if let x = p[i], let y = ids[inp[j]], let o = object(y) {
                if o.definition.kind == .function { put(first, .sectionCurve(surface: y, plane: x)); return true }
                if o.definition.kind == .locus { for (k, n) in out.enumerated() where !n.isEmpty { put(n, .hitPoint(a: y, b: x, index: k)) }; return true }
                if o.definition.kind == .solid {
                    // GeoGebra 把截面的顶点也算作结果：它们是棱和平面的交点
                    put(first, .section(solid: y, plane: x))
                    sectionPoints(out, solid: y, plane: x)
                    return true
                }
            }
        }
        if let x = p[0], let y = p[1] { put(first, .intersectPlanes(p: x, q: y)); return true }
        return false
    }

    private func sectionPoints(_ out: [String], solid: UUID, plane: UUID) {
        let g = geometry
        guard case .solid(let m)? = g[solid], case .plane(let q, let n, _, _)? = g[plane]?.supportingPlane else { return }
        for l in out where elements[l]?["type"]?.hasPrefix("point") == true {
            guard let p = elements[l].flatMap(cached) else { continue }
            for e in m.edges {
                let a = m.vertices[e.a], b = m.vertices[e.b], x = (a - q).dot(n), y = (b - q).dot(n)
                guard abs(x - y) > 1e-9, case let t = x / (x - y), t > -1e-6, t < 1 + 1e-6, Vec3.lerp(a, b, t).distance(to: p) < 1e-6 else { continue }
                let edge = hidden(.segment(a: hidden(.solidVertex(solid: solid, index: e.a)), b: hidden(.solidVertex(solid: solid, index: e.b))))
                put(l, .intersectLinePlane(line: edge, plane: plane))
                break
            }
        }
    }

    /// 圆：按圆心、半径和朝向写成空间曲线
    private func circle(_ l: String, _ inp: [String]) -> Bool {
        let g = geometry
        func at(_ s: String) -> Vec3? { point(s).flatMap { geometry[$0]?.asPoint } }
        guard let c0 = at(inp[0]) else { return false }
        // 水平的圆：圆心、半径写成式子，跟着动
        if inp.count == 2 || inp.count == 3 && ["zAxis", "xOyPlane", "xOy"].contains(inp[2]), let c = point(inp[0]).flatMap(object)?.name {
            let r = expr(inp[1], []) ?? point(inp[1]).flatMap(object).map { "dist(\(c),\($0.name))" }
            guard let r else { return false }
            put(l, .curve(SpaceCurveSpec(x: "x(\(c))+(\(r))*cos(t)", y: "y(\(c))+(\(r))*sin(t)", z: "z(\(c))", t: ("0", "2pi"))))
            return true
        }
        var center = c0, radius = 0.0, normal = Vec3.unitZ
        if inp.count == 3, let b = at(inp[1]), let c = at(inp[2]) {
            let n = (b - c0).cross(c - c0), u = b - c0, v = c - c0
            guard n.length > 1e-9 else { return false }
            center = c0 + (n.cross(u) * v.dot(v) + v.cross(n) * u.dot(u)) * (1 / (2 * n.dot(n)))
            radius = center.distance(to: c0); normal = n
        } else if inp.count >= 2, let r = number(inp[1]) ?? at(inp[1])?.distance(to: c0) {
            radius = r
            if inp.count == 3 {
                if let d = line(inp[2]), case .line(_, let v, _)? = g[d] { normal = v }
                else if let p = plane(inp[2]), case .plane(_, let n, _, _)? = g[p]?.supportingPlane { normal = n } else { return false }
            }
        } else { return false }
        guard case .plane(_, _, let u, let v) = SpaceGeometry.plane(at: center, normal: normal) else { return false }
        func e(_ c: Double, _ x: Double, _ y: Double) -> String { "\(ggbFormat(c))+(\(ggbFormat(x * radius)))*cos(t)+(\(ggbFormat(y * radius)))*sin(t)" }
        put(l, .curve(SpaceCurveSpec(x: e(center.x, u.x, v.x), y: e(center.y, u.y, v.y), z: e(center.z, u.z, v.z), t: ("0", "2pi"))), approximate: true)
        report.approximated.append("\(l)（斜放的圆固定在现在的位置）")
        return true
    }

    private func mark(_ l: String, _ d: SpaceDefinition) {
        let id = put(l, d), name = object(id)!.name
        flat.numbers[l] = "(angle3(\(name))*pi/180)"
        flat.angleDegrees[l] = "angle3(\(name))"
        if elements[l]?.first("show")?["label"] == "true" { edit(id) { $0.label.text = "{{angle3(\(name)):1}}°" } }
    }

    // MARK: 立体的顶点、棱

    private func vertices(_ body: String, _ out: [String]) {
        guard let id = ids[body], case .solid(let m)? = geometry[id] else { return }
        for l in out where ids[l] == nil && elements[l]?["type"]?.hasPrefix("point") == true {
            guard let p = elements[l].flatMap(cached), let i = m.vertices.indices.min(by: { m.vertices[$0].distance(to: p) < m.vertices[$1].distance(to: p) }),
                  m.vertices[i].distance(to: p) < 1e-6 * max(1, p.length) else { continue }
            put(l, .solidVertex(solid: id, index: i))
        }
    }
    private func edges(_ out: [String], _ v: [UUID]) {
        for (i, l) in out.dropFirst().filter({ elements[$0]?["type"]?.hasPrefix("segment") == true }).enumerated() where i < v.count {
            put(l, .segment(a: v[i], b: v[(i + 1) % v.count]))
        }
    }

    // MARK: 输入

    private func object(_ id: UUID) -> SpaceObject? { scene.objects.first { $0.id == id } }
    private func edit(_ id: UUID, _ body: (inout SpaceObject) -> Void) {
        if let i = scene.objects.firstIndex(where: { $0.id == id }) { body(&scene.objects[i]) }
    }
    private func kind(_ l: String, _ k: ObjectKind) -> UUID? { ids[l].flatMap { object($0)?.definition.kind == k ? $0 : nil } }

    private func point(_ l: String) -> UUID? {
        if let id = kind(l, .point) { return id }
        if let (name, a) = GGBBuilder.call(l), let t = flat.listElement(name, a) { return point(t) }
        if l.hasPrefix("("), let d = pointDefinition(l) { return hidden(d) }
        return inline(l, .point)
    }
    private func line(_ l: String) -> UUID? {
        if let id = kind(l, .line) { return id }
        if let i = ["xAxis", "yAxis", "zAxis"].firstIndex(of: l) {
            let e = [Vec3.unitX, .unitY, .unitZ][i]
            return hidden(.line(a: origin(), b: hidden(fixed(e))))
        }
        if let ends = labelEnds(l, "edge") { return hidden(.segment(a: ends[0], b: ends[1])) }
        return inline(l, .line)
    }
    private func plane(_ l: String) -> UUID? {
        if let id = kind(l, .polygon) { return id }
        if l == "xOyPlane" || l == "xOy" { return hidden(.plane3(a: origin(), b: hidden(fixed(.unitX)), c: hidden(fixed(.unitY)))) }
        if let v = labelEnds(l, "face") { return hidden(.plane3(a: v[0], b: v[1], c: v[2])) }
        return inline(l, .polygon)
    }
    private func solid(_ l: String) -> UUID? { kind(l, .solid) }

    /// 自动起的名字 edgeAB、faceABCD：从名字认出是哪几个点
    private func labelEnds(_ l: String, _ prefix: String) -> [UUID]? {
        guard elements[l] != nil, l.hasPrefix(prefix) else { return nil }
        var v: [UUID] = [], rest = String(l.dropFirst(prefix.count))
        while !rest.isEmpty {
            guard let n = ids.keys.filter({ rest.hasPrefix($0) && kind($0, .point) != nil }).max(by: { $0.count < $1.count }) else { return nil }
            v.append(ids[n]!)
            rest.removeFirst(n.count)
        }
        return v.count >= (prefix == "edge" ? 2 : 3) ? v : nil
    }

    private func endpoints(_ l: String) -> (UUID, UUID)? {
        guard let id = line(l) else { return nil }
        switch object(id)?.definition { case .segment(let a, let b)?, .vector(let a, let b)?: return (a, b); default: return nil }
    }

    /// 写在输入里的命令：作成隐藏的辅助对象
    private func inline(_ src: String, _ want: ObjectKind) -> UUID? {
        guard let (name, a) = GGBBuilder.call(src), name.first?.isUppercase == true else { return nil }
        helperCount += 1
        let label = "h_\(helperCount)"
        guard handle(name, a, [label]), let id = kind(label, want) else { return nil }
        edit(id) { $0.hidden = true; $0.label.visible = false }
        return id
    }

    // MARK: 式子

    private func rename(_ s: String, _ map: [(String, String)]) -> String {
        // 先换成不会撞名的，再换回来
        var t = s
        for (i, m) in map.enumerated() { t = GGBBuilder.replaceWord(t, m.0, with: "\u{1}\(i)\u{1}") }
        for (i, m) in map.enumerated() { t = t.replacingOccurrences(of: "\u{1}\(i)\u{1}", with: "(\(m.1))") }
        return t
    }

    /// 数的式子；free 是自变量
    private func expr(_ src: String, _ free: [String]) -> String? {
        // 平面的翻译一次只认一个自变量：别的先当成数
        let old = flat.numbers
        for v in free.dropFirst() { flat.numbers[v] = v }
        defer { flat.numbers = old }
        return flat.expr(src, variable: free.first ?? "\u{1}", as: free.first)
    }

    /// 现在的数值，可以用到滑块、长度
    private func number(_ src: String) -> Double? {
        guard let e = expr(src, []), let p = try? ExprParser.parse(e), let v = try? p.evaluate(EvalContext.of(scene, geometry: geometry)), v.isFinite else { return nil }
        return v
    }

    private func number(_ l: String, _ exp: String) -> Bool {
        guard let e = expr(exp, []) else { return false }
        flat.numbers[l] = "(\(e))"
        return true
    }

    /// (1, 2, 3)、A + (1, 0, 0)、(A + B) / 2 → 三个坐标各写一个式子
    private func pointDefinition(_ src: String) -> SpaceDefinition? {
        let c = (0..<3).map { component(GGBBuilder.normalize(src), $0) }
        guard let x = c[0].flatMap({ expr($0, []) }), let y = c[1].flatMap({ expr($0, []) }), let z = c[2].flatMap({ expr($0, []) }) else { return nil }
        return .point(x: x, y: y, z: z)
    }

    /// 向量式子的第 axis 个分量：坐标组取其中一个，点的名字换成 x(A)
    private func component(_ src: String, _ axis: Int) -> String? {
        let c = Array(src)
        var out = "", i = 0
        while i < c.count {
            if c[i] == "(" {
                var depth = 0, k = i
                while k < c.count { if c[k] == "(" { depth += 1 } else if c[k] == ")" { depth -= 1; if depth == 0 { break } }; k += 1 }
                guard k < c.count else { return nil }
                let inner = String(c[(i + 1)..<k]), parts = GGBBuilder.splitTopLevel(inner, by: ",")
                if parts.count == 2 || parts.count == 3 { out += "(" + (axis < parts.count ? parts[axis] : "0") + ")" }
                else { guard let e = component(inner, axis) else { return nil }; out += "(\(e))" }
                i = k + 1
            } else if c[i].isLetter {
                var j = i
                while j < c.count, c[j].isLetter || c[j].isNumber || c[j] == "_" || c[j] == "'" { j += 1 }
                let name = String(c[i..<j])
                if j < c.count, c[j] == "(" {      // 函数调用：原样留着
                    var depth = 0, k = j
                    while k < c.count { if c[k] == "(" { depth += 1 } else if c[k] == ")" { depth -= 1; if depth == 0 { break } }; k += 1 }
                    guard k < c.count else { return nil }
                    out += String(c[i...k]); i = k + 1
                    continue
                }
                if let id = ids[name], let k = object(id)?.definition.kind, k == .point || k == .line { out += "\(["x", "y", "z"][axis])(\(name))" } else { out += name }
                i = j
            } else { out.append(c[i]); i += 1 }
        }
        return out
    }

    /// 度量和坐标 → 我们的表达式
    private func measure(_ name: String, _ a: [String]) -> String? {
        func n(_ l: String) -> String? { ids[l].flatMap { object($0)?.name } }
        switch (name, a.count) {
        case ("x", 1), ("y", 1), ("z", 1):
            if let k = n(a[0]) { return "\(name)(\(k))" }
            return component(a[0], ["x", "y", "z"].firstIndex(of: name)!).flatMap { expr($0, []) }.map { "(\($0))" }
        case ("Segment", 2): return measure("Distance", a)
        case ("Angle", 3), ("Angle", 4):
            let p = a.prefix(3).map(n)
            guard p.allSatisfy({ $0 != nil }) else { return nil }
            let d = p.map { $0! }
            func dot() -> String { ["x", "y", "z"].map { "(\($0)(\(d[0]))-\($0)(\(d[1])))*(\($0)(\(d[2]))-\($0)(\(d[1])))" }.joined(separator: "+") }
            return "acos((\(dot()))/(dist(\(d[0]),\(d[1]))*dist(\(d[2]),\(d[1]))))"
        case ("Distance", 2): if let p = n(a[0]) ?? line(a[0]).flatMap(object)?.name, let q = n(a[1]) ?? line(a[1]).flatMap(object)?.name { return "dist(\(p),\(q))" }; return nil
        case ("Length", 1): return line(a[0]).flatMap { object($0) }.map { "norm3(\($0.name))" }
        case ("Volume", 1): return solid(a[0]).flatMap { object($0) }.map { "volume(\($0.name))" }
        case ("Area", 1): return kind(a[0], .polygon).flatMap { object($0) }.map { "area(\($0.name))" }
        case ("Radius", 1): return solid(a[0]).flatMap { object($0) }.map { "radius(\($0.name))" }
        default: return nil
        }
    }

    // MARK: 按结果导入

    private func fixed(_ p: Vec3) -> SpaceDefinition { .point(x: ggbFormat(p.x), y: ggbFormat(p.y), z: ggbFormat(p.z)) }

    private func cached(_ el: MiniXMLNode) -> Vec3? {
        guard el["type"]?.hasPrefix("point") == true, let c = el.first("coords"), let x = ggbNumber(c["x"]), let y = ggbNumber(c["y"]), let z = ggbNumber(c["z"]) else { return nil }
        // 平面点的 z 是齐次坐标的那一位
        if el["type"] == "point" { return abs(z) > 1e-12 ? Vec3(x / z, y / z, 0) : nil }
        let w = ggbNumber(c["w"]) ?? 1
        return abs(w) > 1e-12 ? Vec3(x / w, y / w, z / w) : nil
    }

    /// 二次曲面（写方程的、无限长的圆柱圆锥）：按矩阵转到主轴，写成参数曲面。双叶、抛物柱面等画不出来，为 nil
    private func quadric(_ el: MiniXMLNode?) -> SpaceDefinition? {
        guard el?["type"] == "quadric", let m = el?.first("matrix") else { return nil }
        let a = (0..<10).map { ggbNumber(m["A\($0)"]) ?? 0 }       // 对角四个，再是 xy xz yz xw yw zw
        var (w, e) = Self.eigen([[a[0], a[4], a[5]], [a[4], a[1], a[6]], [a[5], a[6], a[2]]])
        let size = w.map(abs).max() ?? 0
        guard size > 1e-12 else { return nil }
        let b = Vec3(a[7], a[8], a[9])
        // 0 的放在最后；三个都不是 0 时，和另外两个异号的放在最后
        func swap(_ i: Int) { if i != 2 { w.swapAt(i, 2); e.swapAt(i, 2) } }
        let zero = w.map { abs($0) < 1e-9 * size }
        guard zero.filter({ $0 }).count <= 1 else { return nil }
        if let i = zero.firstIndex(of: true) { swap(i) } else if let i = [0, 1, 2].first(where: { i in [0, 1, 2].allSatisfy { $0 == i || w[$0] * w[i] < 0 } }) { swap(i) }
        // λ₁p² + λ₂q² + λ₃r² + 2Lr = k，中心（顶点）在 o
        var o = Vec3(0, 0, 0)
        for i in 0..<3 where !(i == 2 && zero.contains(true)) { o = o + e[i] * (-b.dot(e[i]) / w[i]) }
        let q = Vec3(a[0] * o.x + a[4] * o.y + a[5] * o.z, a[4] * o.x + a[1] * o.y + a[6] * o.z, a[5] * o.x + a[6] * o.y + a[2] * o.z)
        var k = -(q.dot(o) + 2 * b.dot(o) + a[3])
        let flat = zero.contains(true), l = flat ? b.dot(e[2]) : 0
        func surface(_ p: String, _ q: String, _ r: String, u: (String, String), v: (String, String)) -> SpaceDefinition {
            func f(_ c: (Vec3) -> Double) -> String {
                var t = ggbFormat(Self.clean(c(o)))
                for (axis, s) in zip(e, [p, q, r]) where abs(c(axis)) > 1e-12 { t += "+(\(ggbFormat(Self.clean(c(axis)))))*\(s)" }
                return t
            }
            return .surface(SpaceSurfaceSpec(form: .parametric, x: f { $0.x }, y: f { $0.y }, z: f { $0.z }, u: u, v: v))
        }
        func n(_ v: Double) -> String { ggbFormat(Self.clean(v)) }
        let round = ("0", "2pi")
        if flat, abs(l) > 1e-9 * size {
            // 抛物面、马鞍面：r = (k − λ₁p² − λ₂q²) / 2L，顶点挪到 k = 0 处
            o = o + e[2] * (k / (2 * l)); k = 0
            let r = "(-(\(n(w[0] / (2 * l))))*u^2-(\(n(w[1] / (2 * l))))*v^2)"
            return surface("u", "v", r, u: ("-2", "2"), v: ("-2", "2"))
        }
        if flat {
            guard w[0] * k > 0, w[1] * k > 0 else { return nil }
            return surface("\(n(sqrt(k / w[0])))*cos(u)", "\(n(sqrt(k / w[1])))*sin(u)", "v", u: round, v: ("-3", "3"))
        }
        if w[0] * w[2] > 0 {
            guard w[0] * k > 0 else { return nil }
            let r = w.map { sqrt(k / $0) }
            if abs(r[0] - r[1]) + abs(r[1] - r[2]) < 1e-9 * r[0] { return .solid(SpaceSolidSpec(kind: .sphere, origin: o, radius: r[0])) }
            return surface("\(n(r[0]))*cos(u)*cos(v)", "\(n(r[1]))*sin(u)*cos(v)", "\(n(r[2]))*sin(v)", u: round, v: ("-pi/2", "pi/2"))
        }
        let s = w.map { 1 / sqrt(abs($0)) }
        if abs(k) < 1e-9 * size {        // 圆锥面：画到高 3
            return surface("\(n(s[0] / s[2]))*v*cos(u)", "\(n(s[1] / s[2]))*v*sin(u)", "v", u: round, v: ("-3", "3"))
        }
        guard w[0] * k > 0 else { return nil }     // 双叶双曲面分成两块
        let c = sqrt(abs(k))
        return surface("\(n(s[0] * c))*cosh(v)*cos(u)", "\(n(s[1] * c))*cosh(v)*sin(u)", "\(n(s[2] * c))*sinh(v)", u: round, v: ("-1.5", "1.5"))
    }

    private static func clean(_ v: Double) -> Double { let r = (v * 1e9).rounded() / 1e9; return abs(v - r) < 1e-12 ? r + 0 : v }

    /// 对称矩阵的特征值和特征向量（雅可比旋转）
    private static func eigen(_ m: [[Double]]) -> ([Double], [Vec3]) {
        var a = m, v: [[Double]] = [[1, 0, 0], [0, 1, 0], [0, 0, 1]]
        for _ in 0..<50 {
            let (p, q) = [(0, 1), (0, 2), (1, 2)].max { abs(a[$0.0][$0.1]) < abs(a[$1.0][$1.1]) }!
            guard abs(a[p][q]) > 1e-14 else { break }
            let t = 0.5 * atan2(2 * a[p][q], a[q][q] - a[p][p]), c = cos(t), s = sin(t)
            for k in 0..<3 { let (x, y) = (a[k][p], a[k][q]); a[k][p] = c * x - s * y; a[k][q] = s * x + c * y }
            for k in 0..<3 { let (x, y) = (a[p][k], a[q][k]); a[p][k] = c * x - s * y; a[q][k] = s * x + c * y }
            for k in 0..<3 { let (x, y) = (v[k][p], v[k][q]); v[k][p] = c * x - s * y; v[k][q] = s * x + c * y }
        }
        return ((0..<3).map { a[$0][$0] }, (0..<3).map { i in Vec3(v[0][i], v[1][i], v[2][i]) })
    }

    @discardableResult
    private func approximate(_ l: String, why: String, quiet: Bool = false) -> Bool {
        let el = elements[l]
        if let p = el.flatMap(cached) { put(l, fixed(p), approximate: true) }
        else if let q = quadric(el) { put(l, q, approximate: true) }
        else if el?["type"] == "plane3d", let c = el?.first("coords"), let a = ggbNumber(c["x"]), let b = ggbNumber(c["y"]), let z = ggbNumber(c["z"]), let d = ggbNumber(c["w"]),
                case let n = Vec3(a, b, z), n.length > 1e-9 {
            put(l, .planePatch(SpacePlanePatch(center: n * (-d / n.dot(n)), normal: n, depth: 5, width: 5)), approximate: true)
        } else if let v = ggbNumber(el?.first("value")?["val"]) {
            flat.numbers[l] = "(\(ggbFormat(v)))"
        } else {
            // 本来就看不见的不用提
            if el?.first("show")?["object"] != "false" { report.skipped.append("\(l)（\(why)）") }
            return false
        }
        if !quiet { report.approximated.append("\(l)（\(why)）") }
        return true
    }

    // MARK: 对象

    private func origin() -> UUID { hidden(.point(x: "0", y: "0", z: "0")) }

    private func hidden(_ d: SpaceDefinition) -> UUID {
        if let o = scene.objects.first(where: { $0.definition == d }) { return o.id }
        helperCount += 1
        while scene.objects.contains(where: { $0.name == "h_\(helperCount)" }) || elements["h_\(helperCount)"] != nil { helperCount += 1 }
        var o = SpaceObject(name: "h_\(helperCount)", definition: d, hidden: true)
        o.label.visible = false
        scene.objects.append(o)
        return o.id
    }

    @discardableResult
    private func put(_ l: String, _ d: SpaceDefinition, approximate: Bool = false) -> UUID {
        if approximate { approximated.insert(l) }
        if let id = ids[l] { edit(id) { $0.definition = d }; return id }
        var o = SpaceObject(name: l, definition: d)
        o.label.visible = false
        if let el = elements[l] { style(&o, el) }
        if o.label.text == nil, let t = GGBBuilder.labelLatex(l) { o.label.text = t }
        scene.objects.append(o)
        ids[l] = o.id
        return o.id
    }

    private func style(_ o: inout SpaceObject, _ el: MiniXMLNode) {
        let kind = o.definition.kind
        if let c = el.first("objColor"), let col = flat.rgb(c) {
            o.style.color = col
            if let a = ggbNumber(c["alpha"]), [.polygon, .solid, .angle].contains(kind) { o.style.fillOpacity = a }
        }
        if let ls = el.first("lineStyle") {
            if let t = ggbNumber(ls["thickness"]) { o.style.lineWidth = max(0.5, t * 0.3) }
            switch Int(ls["type"] ?? "0") ?? 0 { case 0: o.style.dash = .solid; case 20: o.style.dash = .dotted; default: o.style.dash = .dashed }
        }
        if let p = ggbNumber(el.first("pointSize")?["val"]) { o.style.pointSize = max(1.5, p * 0.8) }
        if let show = el.first("show") {
            o.hidden = show["object"] == "false"
            o.label.visible = show["label"] == "true"
        }
        if let mode = el.first("labelMode")?["val"], mode == "3" || mode == "9", let cap = el.first("caption")?["val"], !cap.isEmpty {
            o.label.text = cap.replacingOccurrences(of: "%n", with: o.name).replacingOccurrences(of: "%v", with: "")
        }
    }
}
