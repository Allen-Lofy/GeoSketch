import Foundation

/// 改空间的角：把线线角、线面角、二面角、∠ABC 改成给定的度数，动的是图形里能动的点。
/// 先试转动：一侧的自由点绕角的轴转过去，另一侧不动（长度不变）；
/// 斜线的上端在垂线上时，垂足和高一起变，斜线的长度不变；
/// 转不了再试只改一个量：点在线上的位置、坐标里写成数的一项、立体的高。
/// 每种改法都重新求一遍，角真的等于目标才算数。
public enum SpaceAngleEdit {
    public struct Failure: LocalizedError, CustomStringConvertible {
        public let description: String
    }

    /// 能改成多少度
    public static func limits(_ k: SpaceAngle) -> ClosedRange<Double> {
        switch k.kind {
        case .lines, .linePlane: return 1...90
        case .planes, .points: return 1...179
        }
    }

    /// 图形里有没有能动的东西。垂线之类作图时就定死的角这里看不出来，改的时候才知道
    public static func canEdit(_ scene: SpaceScene, _ id: UUID) -> Bool {
        guard let c = Context(scene, id) else { return false }
        return !c.sides.allSatisfy { c.movable($0.own).isEmpty && c.turning($0.own).isEmpty && c.parameters($0.own).isEmpty } || !c.parameters(c.shared).isEmpty
    }

    /// 改好后返回动了的对象
    @discardableResult
    public static func set(_ scene: inout SpaceScene, _ id: UUID, to degrees: Double) throws -> [UUID] {
        guard let c = Context(scene, id) else { throw Failure(description: "这个角现在画不出来，改不了") }
        let range = limits(c.angle)
        guard degrees.isFinite, range.contains(degrees) else {
            throw Failure(description: "这个角可以改成 \(Int(range.lowerBound))° 到 \(Int(range.upperBound))°")
        }
        if abs(c.angle.value - degrees) < 1e-10 { return [] }
        // 先找垂足、交点不跑出平面、长度变化不太大的改法，找不到再放宽
        for loose in [false, true] {
            for side in c.sides {
                if let (s, moved) = c.rotate(side, to: degrees) ?? c.lean(side, to: degrees), loose || c.keepsFeet(s) { scene = s; return moved }
            }
            for ids in c.sides.map(\.own) + [c.shared] {
                for p in c.parameters(ids) {
                    if let s = c.adjust(p, to: degrees, steps: loose ? 20 : 15), loose || c.keepsFeet(s) { scene = s; return [p.id] }
                }
            }
        }
        throw Failure(description: "这个角是由作图方式定的（例如垂线、正方体的棱），改不成 \(shown(degrees))°")
    }

    private static func shown(_ v: Double) -> String { v == v.rounded() && abs(v) < 1e15 ? String(Int64(v)) : String((v * 100).rounded() / 100) }

    private struct Side {
        /// 只影响这一侧的对象
        var own: Set<UUID>
        /// 转轴经过的点；转角的正负（朝着让角变大的方向）
        var pivot: Vec3
        var sign: Double
    }
    private struct Parameter {
        enum Slot { case x, y, z, t, height }
        var id: UUID
        var slot: Slot
        var value: Double
    }

    private struct Context {
        let scene: SpaceScene
        let id: UUID
        let geometry: [UUID: SpaceGeometry]
        let angle: SpaceAngle
        let axis: Vec3
        var sides: [Side] = []
        var shared: Set<UUID> = []
        private let index: [UUID: Int]

        init?(_ scene: SpaceScene, _ id: UUID) {
            self.scene = scene
            self.id = id
            index = Dictionary(uniqueKeysWithValues: scene.objects.indices.map { (scene.objects[$0].id, $0) })
            geometry = SpaceSolver.solve(scene)
            guard let i = index[id], case .angle(let k)? = geometry[id] else { return nil }
            angle = k
            let w = k.u.cross(k.v)
            guard w.length > 1e-9 else { return nil }
            axis = w.unit
            func side(_ mine: UUID, _ rest: [UUID], _ sign: Double) -> Side {
                let others = rest.reduce(into: Set<UUID>()) { $0.formUnion(ancestors($1)) }
                // 异面时两条线各绕自己的端点转，不离开原来的位置
                var pivot = k.vertex
                if k.kind == .lines(skew: true), case .line(let p, _, _)? = geometry[mine] { pivot = p }
                if case .angleAt = scene.objects[i].definition { return Side(own: ancestors(mine).subtracting(others), pivot: k.vertex, sign: sign) }
                return Side(own: ancestors(mine).subtracting(others), pivot: pivot, sign: sign)
            }
            func flat(_ o: UUID) -> Bool {
                if case .plane(_, let n, _, _)? = geometry[o]?.supportingPlane { return n.cross(.unitZ).length < 1e-6 * n.length }
                return false
            }
            switch scene.objects[i].definition {
            case .angle(let a, let b):
                // u 是第一个对象那一边（一线一面时总是直线），绕 axis 反着转角变大
                let lineFirst: Bool
                if case .line? = geometry[a] { lineFirst = true } else { lineFirst = false }
                let swapped = k.kind == .linePlane && !lineFirst
                let first = swapped ? b : a, second = swapped ? a : b
                sides = [side(first, [second], -1), side(second, [first], 1)]
                // 二面角：水平的那个面一般是底面，留着不动
                if k.kind == .planes, flat(first), !flat(second) { sides.reverse() }
                shared = ancestors(a).intersection(ancestors(b))
            case .angleAt(let a, let o, let c):
                sides = [side(a, [o, c], -1), side(c, [o, a], 1)]
                shared = ancestors(a).union(ancestors(c)).intersection(ancestors(o))
            default: return nil
            }
        }

        /// 自己和它依赖的全部对象
        private func ancestors(_ id: UUID) -> Set<UUID> {
            var out: Set<UUID> = [id], work = [id]
            while let x = work.popLast() {
                guard let i = index[x] else { continue }
                for p in scene.objects[i].parents(in: scene, includeLabel: false) where out.insert(p).inserted { work.append(p) }
            }
            return out
        }

        /// 三个坐标都是数、没有锁定的点
        func movable(_ ids: Set<UUID>) -> [Int] {
            scene.objects.indices.filter { i in
                let o = scene.objects[i]
                guard ids.contains(o.id), !o.locked, case .point(let x, let y, let z) = o.definition else { return false }
                return [x, y, z].allSatisfy { Double($0) != nil }
            }
        }

        func parameters(_ ids: Set<UUID>) -> [Parameter] {
            var out: [Parameter] = []
            for o in scene.objects.reversed() where ids.contains(o.id) && !o.locked {
                switch o.definition {
                case .pointOnLine(_, let t): out.append(.init(id: o.id, slot: .t, value: t))
                case .point(let x, let y, let z):
                    // 先试高度
                    for (s, slot) in [(z, Parameter.Slot.z), (y, .y), (x, .x)] { if let v = Double(s) { out.append(.init(id: o.id, slot: slot, value: v)) } }
                case .solid(let s) where s.kind != .sphere && !(s.kind == .cuboid && s.width == s.depth && s.depth == s.height):
                    out.append(.init(id: o.id, slot: .height, value: s.height))
                default: break
                }
            }
            return out
        }

        private func value(_ s: SpaceScene) -> Double? {
            if case .angle(let k)? = SpaceSolver.solve(s)[id] { return k.value }
            return nil
        }

        /// 原来落在平面里的点、垂足、交点还在平面里
        func keepsFeet(_ s: SpaceScene) -> Bool {
            let after = SpaceSolver.solve(s)
            func inside(_ g: [UUID: SpaceGeometry], _ f: UUID, _ t: UUID) -> Bool? {
                guard let i = index[t], !s.objects[i].hidden, case .planePatch(let patch) = s.objects[i].definition,
                      case .plane(let c, _, let u, let v)? = g[t], let q = g[f]?.asPoint else { return nil }
                return abs((q - c).dot(u)) <= patch.depth / 2 + 1e-6 && abs((q - c).dot(v)) <= patch.width / 2 + 1e-6
            }
            return s.objects.allSatisfy { o in
                switch o.definition {
                case .pointOnPlane(let t, _, _), .foot(_, let t), .intersectLinePlane(_, let t):
                    return inside(geometry, o.id, t) != true || inside(after, o.id, t) != false
                default: return true
                }
            }
        }

        /// 线面角：斜线上端 P 在过垂足 O 的垂线上。O 朝斜足移动、P 降低或升高，斜线长度不变
        func lean(_ side: Side, to degrees: Double) -> (SpaceScene, [UUID])? {
            guard angle.kind == .linePlane, degrees < 90 else { return nil }
            for id in side.own {
                guard let i = index[id], !scene.objects[i].locked, case .pointOnLine(let l, let t) = scene.objects[i].definition,
                      let j = index[l], case .perpendicularToPlane(let foot, let plane) = scene.objects[j].definition,
                      let k = index[foot], !scene.objects[k].locked, case .pointOnPlane(plane, _, _) = scene.objects[k].definition,
                      case .plane(let c, _, let u, let v)? = geometry[plane],
                      let p = geometry[id]?.asPoint, let o = geometry[foot]?.asPoint else { continue }
                let length = p.distance(to: angle.vertex), height = p.distance(to: o), a = degrees * .pi / 180
                guard height > 1e-9, length > 1e-9 else { continue }
                let to = angle.vertex + angle.v * (length * cos(a))
                var s = scene
                s.objects[k].definition = .pointOnPlane(plane: plane, u: (to - c).dot(u), v: (to - c).dot(v))
                s.objects[i].definition = .pointOnLine(line: l, t: t * length * sin(a) / height)
                if let x = value(s), abs(x - degrees) < 1e-7 { return (s, [id, foot]) }
            }
            return nil
        }

        /// 附着在平面上、绕轴转过去仍在这个平面里的点
        func turning(_ ids: Set<UUID>) -> [Int] {
            scene.objects.indices.filter { i in
                let o = scene.objects[i]
                guard ids.contains(o.id), !o.locked, case .pointOnPlane(let h, _, _) = o.definition,
                      case .plane(_, let n, _, _)? = geometry[h]?.supportingPlane else { return false }
                return n.cross(axis).length < 1e-9
            }
        }

        func rotate(_ side: Side, to degrees: Double) -> (SpaceScene, [UUID])? {
            let points = movable(side.own) + turning(side.own)
            guard !points.isEmpty else { return nil }
            let a = side.sign * (degrees - angle.value) * .pi / 180
            var s = scene, moved: [UUID] = []
            for i in points {
                guard case .point(let p)? = geometry[s.objects[i].id] else { continue }
                let r = p - side.pivot, along = axis * r.dot(axis), across = r - along
                let q = side.pivot + along + across * cos(a) + axis.cross(across) * sin(a)
                guard q.distance(to: p) > 1e-12 else { continue }
                if case .pointOnPlane(let h, _, _) = s.objects[i].definition {
                    guard case .plane(let c, _, let u, let v)? = geometry[h]?.supportingPlane else { continue }
                    s.objects[i].definition = .pointOnPlane(plane: h, u: (q - c).dot(u), v: (q - c).dot(v))
                } else {
                    s.objects[i].definition = .point(x: number(q.x), y: number(q.y), z: number(q.z))
                }
                moved.append(s.objects[i].id)
            }
            guard !moved.isEmpty, let v = value(s), abs(v - degrees) < 1e-7 else { return nil }
            return (s, moved)
        }

        /// 只改一个量：从现在的大小向两边找，取最近的解
        func adjust(_ p: Parameter, to degrees: Double, steps: Int) -> SpaceScene? {
            guard let i = index[p.id], abs(p.value) > 1e-9 else { return nil }
            func made(_ v: Double) -> SpaceScene {
                var s = scene
                switch s.objects[i].definition {
                case .pointOnLine(let l, _): s.objects[i].definition = .pointOnLine(line: l, t: v)
                case .point(var x, var y, var z):
                    switch p.slot { case .x: x = number(v); case .y: y = number(v); default: z = number(v) }
                    s.objects[i].definition = .point(x: x, y: y, z: z)
                case .solid(var spec): spec.height = v; s.objects[i].definition = .solid(spec)
                default: break
                }
                return s
            }
            // 按倍数变，正负号不变：图形不会翻到另一边
            func off(_ k: Double) -> Double? { value(made(p.value * exp(k))).map { $0 - degrees } }
            guard let start = off(0) else { return nil }
            var up: (Double, Double)? = (0, start), down: (Double, Double)? = (0, start)
            for n in 1...steps {
                let k = 0.2 * Double(n)
                for dir in [1.0, -1.0] {
                    guard let from = dir > 0 ? up : down else { continue }
                    let now = off(dir * k).map { (dir * k, $0) }
                    if let now, now.1 * from.1 <= 0 {
                        var a = from, b = now
                        for _ in 0..<60 {
                            let m = (a.0 + b.0) / 2
                            guard let f = off(m) else { return nil }
                            if f * a.1 <= 0 { b = (m, f) } else { a = (m, f) }
                        }
                        let s = made(p.value * exp(abs(a.1) < abs(b.1) ? a.0 : b.0))
                        guard let v = value(s), abs(v - degrees) < 1e-6 else { return nil }
                        return s
                    }
                    if dir > 0 { up = now } else { down = now }
                }
            }
            return nil
        }

        /// 坐标写成数：接近整数的取整，其余保留全部精度，角的正弦、余弦才认得出根式
        private func number(_ v: Double) -> String {
            let r = v.rounded()
            if abs(v - r) < 1e-12, abs(r) < 1e15 { return String(Int64(r)) }
            return abs(v) < 1e-4 ? String(format: "%.17f", v) : String(v)
        }
    }
}
