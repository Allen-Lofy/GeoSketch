import Foundation

extension EvalContext {
    public static func of(_ scene: SpaceScene, geometry: [UUID: SpaceGeometry],
                          variables: [String: Double] = [:]) -> EvalContext {
        let names = Dictionary(scene.objects.map { ($0.name, $0.id) }, uniquingKeysWith: { a, _ in a })
        var ctx = EvalContext(variables: SpaceSolver.variables(of: scene).merging(variables) { _, v in v })
        ctx.spaceObject = { names[$0].flatMap { geometry[$0] } }
        return ctx
    }
}

extension Expr {
    /// 只取度量参数里的名字。普通变量 e 表示自然常数，但 dist(A,e) 中的 e 可能是第五条线。
    func collectSpaceParents(_ names: [String: UUID], into parents: inout Set<UUID>) {
        switch self {
        case .number, .variable: break
        case .negate(let e): e.collectSpaceParents(names, into: &parents)
        case .binary(_, let a, let b):
            a.collectSpaceParents(names, into: &parents)
            b.collectSpaceParents(names, into: &parents)
        case .integral(_, let a, let b, let body):
            for e in [a, b, body] { e.collectSpaceParents(names, into: &parents) }
        case .call(let fn, let args):
            for arg in args {
                if ExprParser.spaceMeasures.contains(fn), case .variable(let key) = arg, let id = names[key] {
                    parents.insert(id)
                } else {
                    arg.collectSpaceParents(names, into: &parents)
                }
            }
        }
    }

    static func spaceMeasure(_ name: String, _ args: [Expr], _ lookup: (String) -> SpaceGeometry?) throws -> Double? {
        func object(_ i: Int) throws -> SpaceGeometry {
            guard case .variable(let key) = args[i], let g = lookup(key) else {
                throw ExprError("\(name) 的第 \(i + 1) 个参数应为三维对象名")
            }
            return g
        }
        func vectorOf(_ g: SpaceGeometry) -> Vec3? {
            if case .line(_, let d, let k) = g, k.isFinite { return d }
            return nil
        }
        func component(_ v: Vec3) -> Double {
            name == "x" ? v.x : name == "y" ? v.y : v.z
        }
        switch name {
        case "x", "y", "z":
            if args.count == 1 {
                guard case .variable(let key) = args[0], let g = lookup(key) else { return nil }
                if let p = g.asPoint { return component(p) }
                if let d = vectorOf(g) { return component(d) }
                return nil
            }
            guard args.count == 2, case .frame(let f) = try object(1) else { break }
            let target = try object(0)
            if let p = target.asPoint { return component(f.coordinates(of: p)) }
            if let d = vectorOf(target) { return component(f.components(of: d)) }
        case "dot3":
            guard args.count == 2 || args.count == 3 else { break }
            guard let u = vectorOf(try object(0)), let v = vectorOf(try object(1)) else { break }
            if args.count == 3 {
                guard case .frame(let f) = try object(2) else { break }
                return f.components(of: u).dot(f.components(of: v))
            }
            return u.dot(v)
        case "angleVec":
            guard args.count == 2 else { break }
            guard let u = vectorOf(try object(0)), let v = vectorOf(try object(1)),
                  let c = SpaceVectors.cosine(u, v) else { break }
            return acos(c) * 180 / .pi
        case "norm3":
            guard args.count == 1, let u = vectorOf(try object(0)) else { break }
            return u.length
        case "volume":
            if args.count == 1, case .solid(let mesh) = try object(0) { return mesh.volume }
        case "surface":
            if args.count == 1, case .solid(let mesh) = try object(0) { return mesh.surfaceArea }
        case "radius":
            if args.count == 1, case .solid(let mesh) = try object(0) {
                if let b = mesh.ball { return b.radius }
                if case .revolution(_, _, _, let r, _)? = mesh.surface { return r }
            }
        case "area":
            if args.count == 1, case .polygon(let pts) = try object(0) { return spaceAreaVector(pts).length }
        case "dist":
            guard args.count == 2 else { break }
            let a = try object(0), b = try object(1)
            if case .line(let p, let d, _) = a, case .line(let q, let e, _) = b {
                let n = d.unit.cross(e.unit)
                return n.length < geoEpsilon ? (q - p).cross(d.unit).length : abs((q - p).dot(n.unit))
            }
            guard let p = a.asPoint ?? b.asPoint else { break }
            let other = a.asPoint == nil ? a : b
            if let q = other.asPoint { return p.distance(to: q) }
            if case .line(let q, let d, _) = other { return (p - q).cross(d.unit).length }
            if case .plane(let q, let n, _, _) = other.supportingPlane { return abs((p - q).dot(n)) }
        case "angle3":
            // 无向直线、平面取锐角或直角，单位与二维 angle 一样为度。
            func direction(_ g: SpaceGeometry) throws -> (Vec3, Bool) {
                if case .line(_, let d, _) = g { return (d.unit, false) }
                if case .plane(_, let n, _, _) = g.supportingPlane { return (n, true) }
                throw ExprError("angle3 需要直线或平面")
            }
            // 空间的角对象：就是它标出来的角
            if args.count == 1, case .angle(let k) = try object(0) { return k.value }
            guard args.count == 2 else { break }
            let (u, a) = try direction(object(0)), (v, b) = try direction(object(1))
            let cosine = min(1, abs(u.dot(v)))
            return (a == b ? acos(cosine) : asin(cosine)) * 180 / .pi
        default: return nil
        }
        throw ExprError("\(name) 的三维对象类型或数量不对")
    }
}
