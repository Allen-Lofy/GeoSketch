import Foundation

public enum SpaceGeometry: Equatable, Sendable {
    case point(Vec3)
    /// p + t·d；线段、向量取 0…1，射线取 t ≥ 0。
    case line(p: Vec3, d: Vec3, kind: LineKind)
    case polygon([Vec3])
    case plane(p: Vec3, n: Vec3, u: Vec3, v: Vec3)
    case solid(SpaceMesh)
    case net(SpaceNet)
    case angle(SpaceAngle)
    case frame(SpaceFrame)
    case surface(SpaceSurface)
    case curve(SpaceCurve)
    case undefined

    public var asPoint: Vec3? {
        if case .point(let p) = self { return p }
        return nil
    }

    static func plane(at p: Vec3, normal: Vec3, along: Vec3? = nil) -> SpaceGeometry {
        let n = normal.unit
        guard n.isFinite, n != .zero else { return .undefined }
        let u = along?.unit ?? n.perpendicular
        return .plane(p: p, n: n, u: u, v: n.cross(u))
    }

    public var supportingPlane: SpaceGeometry {
        if case .polygon(let points) = self, let p = points.first {
            return .plane(at: p, normal: spaceAreaVector(points))
        }
        if case .plane = self { return self }
        return .undefined
    }
}

public enum SpaceSolver {
    public static func variables(of scene: SpaceScene) -> [String: Double] {
        var vars: [String: Double] = [:]
        for o in scene.objects {
            if case .slider(let v, _, _, _, _, _) = o.definition { vars[o.name] = v }
        }
        return vars
    }

    /// 显式依赖和表达式里的对象名一起排队。剩下的环、缺失引用及其后代统一未定义。
    /// 滑块和文本是屏幕对象，不占用三维几何。
    public static func solve(_ scene: SpaceScene, variables: [String: Double] = [:]) -> [UUID: SpaceGeometry] {
        let sliders = self.variables(of: scene)
        let vars = sliders.merging(variables) { _, new in new }
        let names = Dictionary(scene.objects.map { ($0.name, $0.id) }, uniquingKeysWith: { a, _ in a })
        var pending: [UUID: Int] = [:], children: [UUID: [SpaceObject]] = [:]
        var expressions: [UUID: [Expr]] = [:], ready: [SpaceObject] = []
        var result: [UUID: SpaceGeometry] = [:]
        for o in scene.objects where pending[o.id] == nil {
            var parents = Set(o.definition.dependencies)
            let (sources, bound) = o.definition.expressions
            if !sources.isEmpty, let exprs = try? sources.map(ExprParser.parse) {
                expressions[o.id] = exprs
                for expr in exprs {
                    expr.collectSpaceParents(names, into: &parents)
                    for name in expr.variableLetters where sliders[name] != nil && !bound.contains(name) {
                        if let id = names[name] { parents.insert(id) }
                    }
                }
            }
            pending[o.id] = parents.count
            if parents.isEmpty { ready.append(o) }
            for id in parents { children[id, default: []].append(o) }
        }
        func release(_ o: SpaceObject) {
            for child in children[o.id] ?? [] {
                pending[child.id, default: 0] -= 1
                if pending[child.id] == 0 { ready.append(child) }
            }
        }
        while let o = ready.popLast() {
            let g: SpaceGeometry
            if let exprs = expressions[o.id] {
                var ctx = EvalContext(variables: vars)
                if case .surface(let s) = o.definition {
                    // 算好的曲面留着式子以后求点，只带上它用到的对象
                    let near = nearby(exprs, names, result)
                    ctx.spaceObject = { near[$0] }
                    result[o.id] = SpaceSurface.make(s, exprs, ctx).map(SpaceGeometry.surface) ?? .undefined
                    release(o)
                    continue
                }
                if case .curve = o.definition {
                    let near = nearby(exprs, names, result)
                    ctx.spaceObject = { near[$0] }
                    result[o.id] = SpaceCurve.make(exprs, ctx).map(SpaceGeometry.curve) ?? .undefined
                    release(o)
                    continue
                }
                ctx.spaceObject = { name in names[name].flatMap { result[$0] } }
                if let a = try? exprs.map({ try $0.evaluate(ctx) }), a.allSatisfy(\.isFinite) {
                    if case .net(let id, let pattern, _) = o.definition {
                        if case .solid(let mesh) = result[id], let net = SpaceNet.unfold(mesh, pattern: pattern, amount: a[0]) {
                            g = .net(net)
                        } else { g = .undefined }
                    } else { g = .point(Vec3(a[0], a[1], a[2])) }
                } else { g = .undefined }
            } else {
                g = construct(o.definition) { result[$0] ?? .undefined }
            }
            result[o.id] = g
            release(o)
        }
        for id in pending.keys where result[id] == nil { result[id] = .undefined }
        return result
    }

    private static func nearby(_ exprs: [Expr], _ names: [String: UUID], _ result: [UUID: SpaceGeometry]) -> [String: SpaceGeometry] {
        var ids = Set<UUID>()
        for e in exprs { e.collectSpaceParents(names, into: &ids) }
        return names.filter { ids.contains($0.value) }.compactMapValues { result[$0] }
    }

    /// 已有父对象几何时单独求一个构造，供交互预览使用。表达式点由 solve 统一求值。
    public static func construct(_ def: SpaceDefinition, _ get: (UUID) -> SpaceGeometry) -> SpaceGeometry {
        func point(_ p: Vec3) -> SpaceGeometry { p.isFinite ? .point(p) : .undefined }
        func line(_ p: Vec3, _ d: Vec3, _ kind: LineKind = .line) -> SpaceGeometry {
            p.isFinite && d.isFinite && d.length > geoEpsilon ? .line(p: p, d: d, kind: kind) : .undefined
        }
        func contains(_ k: LineKind, _ t: Double) -> Bool {
            k == .line || (t >= -geoEpsilon && (!k.isFinite || t <= 1 + geoEpsilon))
        }
        func solid(_ mesh: SpaceMesh?) -> SpaceGeometry { mesh.map(SpaceGeometry.solid) ?? .undefined }
        /// 一个立体，或者四个点连成的三棱锥
        func body(_ ids: [UUID]) -> SpaceMesh? {
            if ids.count == 1, case .solid(let m) = get(ids[0]) { return m }
            return .tetrahedron(ids.compactMap { get($0).asPoint })
        }
        switch def {
        case .point, .net, .slider, .text: return .undefined
        case .surface(let s):
            guard let e = try? s.sources.map(ExprParser.parse) else { return .undefined }
            return SpaceSurface.make(s, e, EvalContext()).map(SpaceGeometry.surface) ?? .undefined
        case .curve(let c):
            guard let e = try? c.sources.map(ExprParser.parse) else { return .undefined }
            return SpaceCurve.make(e, EvalContext()).map(SpaceGeometry.curve) ?? .undefined
        case .sectionCurve(let a, let b):
            guard case .surface(let s) = get(a), case .plane(let p, let n, _, _) = get(b).supportingPlane else { return .undefined }
            let runs = s.section(at: p, normal: n)
            return runs.isEmpty ? .undefined : .curve(SpaceCurve(runs: runs))
        case .hitPoint(let a, let b, let i):
            let hits = crossings(get(a), get(b))
            return hits.indices.contains(i) ? point(hits[i]) : .undefined
        case .pointOnSurface(let id, let u, let v):
            guard case .surface(let s) = get(id), s.u.contains(u), s.v.contains(v), let p = s.point(u, v) else { return .undefined }
            return point(p)
        case .pointOnCurve(let id, let t):
            guard case .curve(let c) = get(id), let p = c.point(t) else { return .undefined }
            return point(p)
        case .circumsphere(let ids): return solid(body(ids).flatMap(SpaceBall.circumscribed)?.mesh)
        case .insphere(let ids): return solid(body(ids).flatMap(SpaceBall.inscribed)?.mesh)
        case .completion(let ids): return solid(body(ids).flatMap(SpaceCompletion.of)?.mesh)
        case .sphereCenter(let id):
            guard case .solid(let m) = get(id), let b = m.ball else { return .undefined }
            return point(b.center)
        case .pointOnLine(let id, let t):
            guard case .line(let p, let d, let k) = get(id), contains(k, t) else { return .undefined }
            return point(p + d * t)
        case .pointOnPlane(let id, let a, let b):
            guard case .plane(let p, _, let u, let v) = get(id).supportingPlane else { return .undefined }
            return point(p + u * a + v * b)
        case .pointOnSolid(let id, let on):
            guard case .solid(let mesh) = get(id), let p = mesh.point(on: on) else { return .undefined }
            return point(p)
        case .solidVertex(let id, let i):
            guard case .solid(let mesh) = get(id), mesh.vertices.indices.contains(i) else { return .undefined }
            return point(mesh.vertices[i])
        case .midpoint(let a, let b), .division(let a, let b, _, _),
             .segment(let a, let b), .line(let a, let b), .ray(let a, let b), .vector(let a, let b):
            guard let p = get(a).asPoint, let q = get(b).asPoint else { return .undefined }
            switch def {
            case .midpoint: return point(.lerp(p, q, 0.5))
            case .division(_, _, let n, let k):
                guard n > 0, (0...n).contains(k) else { return .undefined }
                return point(.lerp(p, q, Double(k) / Double(n)))
            case .segment: return line(p, q - p, .segment)
            case .ray: return line(p, q - p, .ray)
            case .vector: return line(p, q - p, .vector)
            default: return line(p, q - p)
            }
        case .intersectLines(let a, let b):
            guard case .line(let p, let d, let k) = get(a), case .line(let q, let e, let l) = get(b) else { return .undefined }
            let n = d.cross(e), r = q - p
            guard n.length > geoEpsilon * d.length * e.length, abs(r.dot(n)) <= geoEpsilon * n.length else { return .undefined }
            let t = r.cross(e).dot(n) / n.dot(n), s = r.cross(d).dot(n) / n.dot(n)
            return contains(k, t) && contains(l, s) ? point(p + d * t) : .undefined
        case .intersectLinePlane(let a, let b):
            guard case .line(let p, let d, let k) = get(a),
                  case .plane(let q, let n, _, _) = get(b).supportingPlane,
                  abs(n.dot(d)) > geoEpsilon * d.length else { return .undefined }
            let t = n.dot(q - p) / n.dot(d)
            return contains(k, t) ? point(p + d * t) : .undefined
        case .foot(let a, let b):
            guard let p = get(a).asPoint else { return .undefined }
            if case .line(let q, let d, _) = get(b) { return point(q + d.unit * (p - q).dot(d.unit)) }
            guard case .plane(let q, let n, _, _) = get(b).supportingPlane else { return .undefined }
            return point(p - n * (p - q).dot(n))
        case .parallelLine(let a, let b), .perpendicularLine(let a, let b),
             .planePointLine(let a, let b), .planePerpendicular(let a, let b):
            guard let p = get(a).asPoint, case .line(let q, let d, _) = get(b) else { return .undefined }
            switch def {
            case .parallelLine: return line(p, d)
            case .planePointLine: return .plane(at: p, normal: d.cross(p - q), along: d)
            case .planePerpendicular: return .plane(at: p, normal: d)
            default:
                // 点就在直线上时垂线不唯一。
                return line(p, q + d.unit * (p - q).dot(d.unit) - p)
            }
        case .perpendicularToPlane(let a, let b), .parallelPlane(let a, let b):
            guard let p = get(a).asPoint, case .plane(_, let n, let u, let v) = get(b).supportingPlane else { return .undefined }
            if case .parallelPlane = def { return .plane(p: p, n: n, u: u, v: v) }
            return line(p, n)
        case .intersectPlanes(let a, let b):
            guard case .plane(let p, let n, _, _) = get(a).supportingPlane,
                  case .plane(let q, let m, _, _) = get(b).supportingPlane else { return .undefined }
            let d = n.cross(m)
            guard d.length > geoEpsilon else { return .undefined }
            return line(p + d.cross(n) * ((q - p).dot(m) / d.dot(d)), d.unit)
        case .plane3(let a, let b, let c):
            guard let p = get(a).asPoint, let q = get(b).asPoint, let r = get(c).asPoint else { return .undefined }
            // 参考点取三角形的中间：平面片、二面角都朝着它
            return .plane(at: (p + q + r) * (1.0 / 3), normal: (q - p).cross(r - p), along: q - p)
        case .polygon(let ids):
            let pts = ids.compactMap { get($0).asPoint }
            let n = spaceAreaVector(pts).unit
            guard pts.count == ids.count, n != .zero, let p = pts.first,
                  pts.allSatisfy({ abs(($0 - p).dot(n)) < geoEpsilon }) else { return .undefined }
            return .polygon(pts)
        case .solid(let spec):
            if let id = spec.center {
                guard let p = get(id).asPoint else { return .undefined }
                return solid(.make(spec, at: p))
            }
            return solid(.make(spec, at: spec.origin))
        case .prismFrom(let a, let extrusion):
            guard case .polygon(let base) = get(a) else { return .undefined }
            switch extrusion {
            case .height(let h): return solid(.extrude(base, by: spaceAreaVector(base).unit * h))
            case .vector(let b):
                guard case .line(_, let d, .vector) = get(b) else { return .undefined }
                return solid(.extrude(base, by: d))
            }
        case .pyramidFrom(let a, let b):
            guard case .polygon(let base) = get(a), let p = get(b).asPoint else { return .undefined }
            return solid(.extrude(base, by: .zero, apex: p))
        case .planePatch(let s): return .plane(at: s.center, normal: s.normal)
        case .angleAt(let a, let v, let c):
            guard let p = get(a).asPoint, let o = get(v).asPoint, let q = get(c).asPoint else { return .undefined }
            return SpaceAngle.at(p, o, q).map(SpaceGeometry.angle) ?? .undefined
        case .angle(let a, let b):
            return SpaceAngle.make(get(a), get(b)).map(SpaceGeometry.angle) ?? .undefined
        case .frame(let o, let x, let y, let z):
            guard let po = get(o).asPoint, let px = get(x).asPoint, let py = get(y).asPoint else { return .undefined }
            let pz: Vec3?
            if let z {
                guard let q = get(z).asPoint else { return .undefined }
                pz = q
            } else { pz = nil }
            return SpaceFrame.make(origin: po, x: px, y: py, z: pz).map(SpaceGeometry.frame) ?? .undefined
        case .normalVector(let planeID, let at):
            let planeGeom = get(planeID)
            guard case .plane(let ref, let n, _, _) = planeGeom.supportingPlane else { return .undefined }
            let origin: Vec3
            if let at {
                guard let q = get(at).asPoint else { return .undefined }
                origin = q
            } else if case .polygon(let pts) = planeGeom, !pts.isEmpty {
                origin = pts.reduce(.zero, +) * (1 / Double(pts.count))
            } else {
                origin = ref
            }
            let dir: Vec3
            if let neat = neatDirection(n) {
                dir = neat.length <= 4 + 1e-9 ? neat : neat.unit * 2
            } else {
                var u = n.unit
                let eps = 1e-9
                let flip = abs(u.z) > eps ? u.z < 0 : (abs(u.y) > eps ? u.y < 0 : u.x < 0)
                if flip { u = u * -1 }
                dir = u * 2
            }
            return line(origin, dir, .vector)
        case .section(let a, let b):
            guard case .solid(let mesh) = get(a), case .plane(let p, let n, _, _) = get(b).supportingPlane,
                  let pts = mesh.section(at: p, normal: n) else { return .undefined }
            return .polygon(pts)
        }
    }

    /// 直线和曲面、空间曲线和平面的交点，两个对象的先后不限
    public static func crossings(_ a: SpaceGeometry, _ b: SpaceGeometry) -> [Vec3] {
        for (x, y) in [(a, b), (b, a)] {
            if case .line(let p, let d, let k) = x, case .surface(let s) = y { return s.hits(p, d, k).map { p + d * $0.t } }
            if case .curve(let c) = x, case .plane(let p, let n, _, _) = y.supportingPlane { return c.hits(p, n) }
        }
        return []
    }
}
