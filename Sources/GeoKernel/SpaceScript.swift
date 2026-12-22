import Foundation

extension ConstructionScript {
    /// 按场景隔离名字，读回时重新分配 UUID。
    public static func export(_ board: SpaceBoard) -> String {
        var lines: [String] = []
        for (i, scene) in board.scenes.enumerated() {
            let current = i == board.current && i > 0 ? ", current=true" : ""
            lines.append("scene(\(quote(scene.name))\(current))")
            let v = scene.view, a = scene.axes
            var opts = v.preset.map { ["preset=\($0.rawValue)"] } ?? ["yaw=\(num(v.yaw))", "pitch=\(num(v.pitch))"]
            if v.scale != 50 { opts.append("scale=\(num(v.scale))") }
            if v.center != .zero { opts += components(v.center, "c") }
            if case .perspective(let d) = v.projection { opts.append("distance=\(num(d))") }
            lines.append("view(\(opts.joined(separator: ", ")))")
            if a != SpaceAxes() {
                var args = ["show=\(a.showAxes)", "grid=\(a.showGrid)", "ticks=\(a.showTicks)", "step=\(num(a.tickStep))",
                            "dashHidden=\(a.dashHidden)", "extent=\(num(a.planeExtent))"]
                if a.negative { args.append("negative=true") }
                if !a.auto { args += components(a.max, "max") }
                lines.append("axes3(\(args.joined(separator: ", ")))")
            }
            var aliases: [UUID: String] = [:], used = Set<String>()
            for o in scene.objects {
                var name = o.name
                if name.isEmpty || name == "none" || name.contains("`") || name.contains(";") || used.contains(name) {
                    var j = 1
                    while used.contains("obj\(j)") { j += 1 }
                    name = "obj\(j)"
                }
                aliases[o.id] = name
                used.insert(name)
            }
            for o in scene.objects {
                let alias = aliases[o.id]!
                let (ctor, args) = spaceConstructor(o.definition) { token(aliases[$0] ?? "?") }
                let d = SpaceObject(definition: o.definition)
                var attrs = styleAttrs(o.style, default: d.style) + labelAttrs(o.label, default: d.label)
                if alias != o.name { attrs.append("name=\(quote(o.name))") }
                if o.hidden { attrs.append("hidden") }
                if o.locked { attrs.append("locked") }
                let suffix = attrs.isEmpty ? "" : " [\(attrs.joined(separator: ", "))]"
                lines.append("\(token(alias)) = \(ctor)(\(args.joined(separator: ", ")))\(suffix)")
            }
        }
        return lines.joined(separator: "\n")
    }

    private static func components(_ v: Vec3, _ k: String) -> [String] {
        ["\(k)x=\(num(v.x))", "\(k)y=\(num(v.y))", "\(k)z=\(num(v.z))"]
    }

    private static func spaceConstructor(_ def: SpaceDefinition, _ r: (UUID) -> String) -> (String, [String]) {
        func expression(_ s: String) -> String { Double(s) == nil ? quote(s) : s }
        switch def {
        case .point(let x, let y, let z): return ("point3", [expression(x), expression(y), expression(z)])
        case .pointOnLine(let line, let t): return ("onLine3", [r(line), num(t)])
        case .pointOnPlane(let plane, let u, let v): return ("onPlane3", [r(plane), num(u), num(v)])
        case .solidVertex(let solid, let index): return ("vertex3", [r(solid), String(index)])
        case .midpoint(let a, let b): return ("midpoint3", [r(a), r(b)])
        case .division(let a, let b, let n, let k): return ("division3", [r(a), r(b), String(n), String(k)])
        case .intersectLines(let a, let b): return ("intersectLines", [r(a), r(b)])
        case .intersectLinePlane(let line, let plane): return ("intersectLinePlane", [r(line), r(plane)])
        case .foot(let point, let target): return ("foot3", [r(point), r(target)])
        case .segment(let a, let b): return ("segment3", [r(a), r(b)])
        case .line(let a, let b): return ("line3", [r(a), r(b)])
        case .ray(let a, let b): return ("ray3", [r(a), r(b)])
        case .vector(let a, let b): return ("vector3", [r(a), r(b)])
        case .normalVector(let plane, let at): return ("normalVector", at.map { [r(plane), r($0)] } ?? [r(plane)])
        case .perpendicularLine(let point, let line): return ("perpLine3", [r(point), r(line)])
        case .perpendicularToPlane(let point, let plane): return ("perp3", [r(point), r(plane)])
        case .parallelLine(let point, let line): return ("parallel3", [r(point), r(line)])
        case .intersectPlanes(let p, let q): return ("intersectPlanes", [r(p), r(q)])
        case .plane3(let a, let b, let c): return ("plane", [r(a), r(b), r(c)])
        case .planePointLine(let point, let line): return ("planePointLine", [r(point), r(line)])
        case .planePerpendicular(let point, let line): return ("planePerpendicular", [r(point), r(line)])
        case .parallelPlane(let point, let plane): return ("parallelPlane", [r(point), r(plane)])
        case .pyramidFrom(let polygon, let apex): return ("pyramidFrom", [r(polygon), r(apex)])
        case .net(let solid, let pattern, let amount):
            return ("net3", [r(solid), expression(amount)] + (pattern == 0 ? [] : ["pattern=\(pattern)"]))
        case .section(let solid, let plane): return ("section3", [r(solid), r(plane)])
        case .circumsphere(let ids): return ("circumsphere3", ids.map(r))
        case .insphere(let ids): return ("insphere3", ids.map(r))
        case .completion(let ids): return ("complete3", ids.map(r))
        case .sphereCenter(let s): return ("center3", [r(s)])
        case .angle(let a, let b): return ("angleMark3", [r(a), r(b)])
        case .angleAt(let a, let v, let c): return ("angleMark3", [r(a), r(v), r(c)])
        case .frame(let o, let x, let y, let z): return ("frame3", z.map { [r(o), r(x), r(y), r($0)] } ?? [r(o), r(x), r(y)])
        case .planePatch(let s):
            return ("planePatch", [num(s.depth), num(s.width)] + (s.center == .zero ? [] : components(s.center, "o"))
                    + (s.normal == .unitZ ? [] : components(s.normal, "a")))
        case .slider(let value, let min, let max, let step, let x, let y): return ("slider", [num(value), num(min), num(max), num(step), num(x), num(y)])
        case .surface(let s):
            let u = [expression(s.u0), expression(s.u1)], v = [expression(s.v0), expression(s.v1)], grid = s.grid == 12 ? [] : ["grid=\(s.grid)"]
            switch s.form {
            case .graph: return ("surface3", [quote(s.z)] + u + v + grid)
            case .parametric: return ("paramSurface3", [quote(s.x), quote(s.y), quote(s.z)] + u + v + grid)
            case .revolution: return ("revolve3", [quote(s.x), quote(s.z)] + u + v + grid)
            }
        case .curve(let c): return ("curve3", [quote(c.x), quote(c.y), quote(c.z), expression(c.t0), expression(c.t1)])
        case .sectionCurve(let s, let p): return ("sectionCurve3", [r(s), r(p)])
        case .hitPoint(let a, let b, let i): return ("hit3", [r(a), r(b), String(i)])
        case .pointOnSurface(let s, let u, let v): return ("onSurface3", [r(s), num(u), num(v)])
        case .pointOnCurve(let c, let t): return ("onCurve3", [r(c), num(t)])
        case .text(let x, let y): return ("text3", [num(x), num(y)])
        case .pointOnSolid(let s, .edge(let i, let t)): return ("onEdge3", [r(s), "\(i)", num(t)])
        case .pointOnSolid(let s, .face(let i, let u, let v)): return ("onFace3", [r(s), "\(i)", num(u), num(v)])
        case .polygon(let ids): return ("polygon3", ids.map(r))
        case .prismFrom(let p, .height(let h)): return ("prismFrom", [r(p), num(h)])
        case .prismFrom(let p, .vector(let v)): return ("prismFrom", [r(p), "vector=\(r(v))"])
        case .solid(let s):
            var args = [s.center.map(r) ?? "none"]
            let ctor: String
            var d = SpaceSolidSpec()
            switch s.kind {
            case .cuboid:
                if s.width == s.depth && s.width == s.height {
                    ctor = "cube"; args.append(num(s.width))
                } else {
                    ctor = "box"; args += [s.width, s.depth, s.height].map(num)
                }
                d.width = s.width; d.depth = s.depth; d.height = s.height
            case .prism, .pyramid:
                ctor = s.kind.rawValue + "3"
                args += ["\(s.sides)", num(s.radius), num(s.height)]
                d.sides = s.sides; d.radius = s.radius; d.height = s.height
            case .cylinder, .cone, .frustum, .sphere:
                ctor = s.kind.rawValue + "3"
                args.append(num(s.radius)); d.radius = s.radius
                if s.kind == .frustum { args.append(num(s.topRadius)); d.topRadius = s.topRadius }
                if s.kind != .sphere { args.append(num(s.height)); d.height = s.height }
            }
            // 保留切换立体种类时暂未使用的尺寸。
            if s.width != d.width { args.append("width=\(num(s.width))") }
            if s.depth != d.depth { args.append("depth=\(num(s.depth))") }
            if s.height != d.height { args.append("height=\(num(s.height))") }
            if s.radius != d.radius { args.append("radius=\(num(s.radius))") }
            if s.topRadius != d.topRadius { args.append("topRadius=\(num(s.topRadius))") }
            if s.sides != d.sides { args.append("sides=\(s.sides)") }
            if s.origin != .zero { args += components(s.origin, "o") }
            if s.axis != .unitZ { args += components(s.axis, "a") }
            return (ctor, args)
        }
    }

    /// ids：这些名字沿用给定的编号
    public static func parseSpace(_ text: String, ids: [String: UUID] = [:]) throws -> SpaceBoard { try parseSpace(statements(text), ids: ids) }

    static func parseSpace(_ all: [Statement], ids: [String: UUID] = [:]) throws -> SpaceBoard {
        var groups: [[Statement]] = []
        for st in all {
            if groups.isEmpty || st.ctor == "scene" { groups.append([]) }
            groups[groups.count - 1].append(st)
        }
        var board = SpaceBoard(scenes: [])
        for group in groups {
            var scene = SpaceScene()
            var names: [String: UUID] = [:]
            // 先登记名字，允许导出尚未按拓扑序排列的场景。
            for st in group {
                if let name = st.name {
                    guard names[name] == nil else { throw ScriptError(line: st.line, message: "名字 \(name) 重复") }
                    names[name] = ids[name] ?? UUID()
                }
            }
            var builder = Builder(statements: [])
            for st in group {
                var a = Args(raw: st.args, line: st.line, names: names, sketch: Sketch())
                if ["scene", "view", "axes3"].contains(st.ctor), st.name != nil || !st.attrs.isEmpty {
                    throw a.fail("\(st.ctor) 不接受对象名或样式")
                }
                switch st.ctor {
                case "scene":
                    scene.name = try a.word(0)
                    if try a.bool("current", default: false) { board.current = board.scenes.count }
                case "view":
                    if let key = a.kw("preset") {
                        guard let preset = SpaceView.Preset(rawValue: unquote(key) ?? key) else { throw a.fail("未知预设 \(key)") }
                        scene.view.apply(preset)
                    }
                    if let y = try a.optionalNumber("yaw") { scene.view.yaw = y }
                    if let p = try a.optionalNumber("pitch") { scene.view.pitch = p }
                    scene.view.scale = try a.number("scale", default: scene.view.scale)
                    scene.view.center = try a.vector3("c", scene.view.center)
                    if let d = try a.optionalNumber("distance") {
                        guard d > 0 else { throw a.fail("透视距离必须大于零") }
                        scene.view.projection = .perspective(distance: d)
                    }
                case "axes3":
                    var axes = scene.axes
                    axes.showAxes = try a.bool("show", default: axes.showAxes)
                    axes.showGrid = try a.bool("grid", default: axes.showGrid)
                    axes.showTicks = try a.bool("ticks", default: axes.showTicks)
                    axes.dashHidden = try a.bool("dashHidden", default: axes.dashHidden)
                    axes.tickStep = try a.number("step", default: axes.tickStep)
                    axes.planeExtent = try a.number("extent", default: axes.planeExtent)
                    axes.negative = try a.bool("negative", default: axes.negative)
                    // 写了长度就是手动长度
                    if let x = try a.optionalNumber("maxx") { axes.max.x = x; axes.auto = false }
                    if let y = try a.optionalNumber("maxy") { axes.max.y = y; axes.auto = false }
                    if let z = try a.optionalNumber("maxz") { axes.max.z = z; axes.auto = false }
                    scene.axes = axes
                default:
                    let def = try a.spaceDefinition(st.ctor)
                    let alias = st.name ?? scene.nextName(for: def, excluding: Set(names.keys))
                    let id = names[alias] ?? UUID()
                    names[alias] = id
                    var o = SpaceObject(id: id, name: alias, definition: def)
                    if case .text = def, let t = a.pos(2) { o.label.text = unquote(t) ?? t }
                    builder.line = st.line
                    (o.name, o.style, o.label, o.hidden, o.locked) = try builder.attributes(st, baseName: alias, style: o.style, label: o.label)
                    scene.objects.append(o)
                }
                try a.finish(st.ctor)
            }
            board.scenes.append(scene)
        }
        return board
    }
}

private extension ConstructionScript.Args {
    mutating func vector3(_ key: String, _ d: Vec3) throws -> Vec3 {
        try Vec3(number(key + "x", default: d.x), number(key + "y", default: d.y), number(key + "z", default: d.z))
    }

    mutating func spaceDefinition(_ ctor: String) throws -> SpaceDefinition {
        switch ctor {
        case "point3": return try .point(x: expression(0), y: expression(1), z: expression(2))
        case "onLine3": return try .pointOnLine(line: ref(0), t: number(1))
        case "onPlane3": return try .pointOnPlane(plane: ref(0), u: number(1), v: number(2))
        case "vertex3": return try .solidVertex(solid: ref(0), index: int(1))
        case "midpoint3": return try .midpoint(a: ref(0), b: ref(1))
        case "division3": return try .division(a: ref(0), b: ref(1), n: int(2), k: int(3))
        case "intersectLines": return try .intersectLines(a: ref(0), b: ref(1))
        case "intersectLinePlane": return try .intersectLinePlane(line: ref(0), plane: ref(1))
        case "foot3": return try .foot(point: ref(0), target: ref(1))
        case "segment3": return try .segment(a: ref(0), b: ref(1))
        case "line3": return try .line(a: ref(0), b: ref(1))
        case "ray3": return try .ray(a: ref(0), b: ref(1))
        case "vector3": return try .vector(a: ref(0), b: ref(1))
        case "normalVector":
            guard positionalCount == 1 || positionalCount == 2 else { throw fail("normalVector 需要 1 或 2 个参数") }
            return try .normalVector(plane: ref(0), at: positionalCount == 2 ? ref(1) : nil)
        case "perpLine3": return try .perpendicularLine(point: ref(0), line: ref(1))
        case "perp3": return try .perpendicularToPlane(point: ref(0), plane: ref(1))
        case "parallel3": return try .parallelLine(point: ref(0), line: ref(1))
        case "intersectPlanes": return try .intersectPlanes(p: ref(0), q: ref(1))
        case "plane": return try .plane3(a: ref(0), b: ref(1), c: ref(2))
        case "planePointLine": return try .planePointLine(point: ref(0), line: ref(1))
        case "planePerpendicular": return try .planePerpendicular(point: ref(0), line: ref(1))
        case "parallelPlane": return try .parallelPlane(point: ref(0), plane: ref(1))
        case "pyramidFrom": return try .pyramidFrom(polygon: ref(0), apex: ref(1))
        case "angleMark3":
            if positionalCount == 3 { return try .angleAt(a: ref(0), vertex: ref(1), c: ref(2)) }
            return try .angle(a: ref(0), b: ref(1))
        case "frame3":
            guard positionalCount == 3 || positionalCount == 4 else { throw fail("frame3 需要 3 或 4 个点") }
            return try .frame(origin: ref(0), x: ref(1), y: ref(2), z: positionalCount == 4 ? ref(3) : nil)
        case "planePatch":
            var s = SpacePlanePatch()
            s.depth = try number(0, default: s.depth); s.width = try number(1, default: s.width)
            s.center = try vector3("o", s.center); s.normal = try vector3("a", s.normal)
            guard s.depth > 0, s.width > 0, s.normal.length > geoEpsilon else { throw fail("平面的边长要大于零，法向不能是零向量") }
            return .planePatch(s)
        case "net3": return try .net(solid: ref(0), pattern: int("pattern", default: 0), amount: expression(1))
        case "section3": return try .section(solid: ref(0), plane: ref(1))
        case "circumsphere3", "insphere3", "complete3":
            guard positionalCount == 1 || positionalCount == 4 else { throw fail("\(ctor) 需要一个立体，或者四个点") }
            let ids = try (0..<positionalCount).map { try ref($0) }
            return ctor == "circumsphere3" ? .circumsphere(ids) : ctor == "insphere3" ? .insphere(ids) : .completion(ids)
        case "center3": return try .sphereCenter(ref(0))
        case "slider": return try .slider(value: number(0), min: number(1), max: number(2), step: number(3), x: number(4, default: 0), y: number(5, default: 0))
        case "surface3":
            return try .surface(SpaceSurfaceSpec(z: expression(0), u: (expression(1), expression(2)), v: (expression(3), expression(4)), grid: int("grid", default: 12)))
        case "paramSurface3":
            return try .surface(SpaceSurfaceSpec(form: .parametric, x: expression(0), y: expression(1), z: expression(2), u: (expression(3), expression(4)), v: (expression(5), expression(6)), grid: int("grid", default: 12)))
        case "revolve3":
            let turn = try positionalCount > 4 ? (expression(4), expression(5)) : ("0", "360")
            return try .surface(SpaceSurfaceSpec(form: .revolution, x: expression(0), z: expression(1), u: (expression(2), expression(3)), v: turn, grid: int("grid", default: 12)))
        case "curve3": return try .curve(SpaceCurveSpec(x: expression(0), y: expression(1), z: expression(2), t: (expression(3), expression(4))))
        case "sectionCurve3": return try .sectionCurve(surface: ref(0), plane: ref(1))
        case "hit3": return try .hitPoint(a: ref(0), b: ref(1), index: positionalCount > 2 ? int(2) : 0)
        case "onSurface3": return try .pointOnSurface(surface: ref(0), u: number(1), v: number(2))
        case "onCurve3": return try .pointOnCurve(curve: ref(0), t: number(1))
        case "text3": return try .text(x: number(0), y: number(1))
        case "onEdge3": return try .pointOnSolid(solid: ref(0), on: .edge(index: int(1), t: number(2)))
        case "onFace3": return try .pointOnSolid(solid: ref(0), on: .face(index: int(1), u: number(2), v: number(3)))
        case "polygon3":
            guard positionalCount >= 3 else { throw fail("多边形至少需要三个点") }
            return .polygon(try (0..<positionalCount).map { try ref($0) })
        case "prismFrom":
            let base = try ref(0)
            if let v = kw("vector") { return try .prismFrom(polygon: base, extrusion: .vector(refText(v))) }
            return try .prismFrom(polygon: base, extrusion: .height(number(1)))
        case "cube", "box", "prism3", "pyramid3", "cylinder3", "cone3", "frustum3", "sphere3":
            var s = SpaceSolidSpec()
            if pos(0) != "none" { s.center = try ref(0) }
            switch ctor {
            case "cube": s.width = try number(1); s.depth = s.width; s.height = s.width
            case "box": s.width = try number(1); s.depth = try number(2); s.height = try number(3)
            case "prism3", "pyramid3":
                s.kind = ctor == "prism3" ? .prism : .pyramid
                s.sides = try int(1); s.radius = try number(2); s.height = try number(3)
            case "cylinder3", "cone3":
                s.kind = ctor == "cylinder3" ? .cylinder : .cone
                s.radius = try number(1); s.height = try number(2)
            case "frustum3":
                s.kind = .frustum
                s.radius = try number(1); s.topRadius = try number(2); s.height = try number(3)
            default: s.kind = .sphere; s.radius = try number(1)
            }
            s.origin = try vector3("o", s.origin)
            s.axis = try vector3("a", s.axis)
            s.width = try number("width", default: s.width)
            s.depth = try number("depth", default: s.depth)
            s.height = try number("height", default: s.height)
            s.radius = try number("radius", default: s.radius)
            s.topRadius = try number("topRadius", default: s.topRadius)
            s.sides = try int("sides", default: s.sides)
            return .solid(s)
        default: throw fail("未知三维构造 \(ctor)")
        }
    }
}
