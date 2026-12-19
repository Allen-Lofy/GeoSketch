import Foundation
import Testing
@testable import GeoKernel

struct SpaceNetTests {
    private func mesh(_ s: SpaceSolidSpec) throws -> SpaceMesh {
        try #require(SpaceMesh.make(s, at: s.origin))
    }

    private func net(_ m: SpaceMesh, _ pattern: Int = 0, _ amount: Double = 1) throws -> SpaceNet {
        try #require(SpaceNet.unfold(m, pattern: pattern, amount: amount))
    }

    private func area(_ p: [Vec2]) -> Double {
        var sum = 0.0
        for i in p.indices { sum += p[i].cross(p[(i + 1) % p.count]) }
        return abs(sum) / 2
    }

    // 凸多边形有一条边的法线能把两者投影分开，允许边界相接。
    private func separated(_ a: [Vec2], _ b: [Vec2]) -> Bool {
        for p in [a, b] {
            for i in p.indices {
                let d = p[(i + 1) % p.count] - p[i]
                let x = a.map { d.cross($0) }, y = b.map { d.cross($0) }
                if x.max()! <= y.min()! + 1e-8 || y.max()! <= x.min()! + 1e-8 { return true }
            }
        }
        return false
    }

    private func checkFlat(_ m: SpaceMesh, _ pattern: Int, _ expected: Double) throws -> SpaceNet {
        let n = try net(m, pattern)
        #expect(n.flatEdges.filter(\.fold).count == m.faces.count - 1)
        #expect(n.flatEdges.count == 2 * m.edges.count - m.faces.count + 1)
        #expect(abs(n.flatFaces.map(area).reduce(0, +) - expected) < 1e-7)
        for (i, f) in n.flatFaces.enumerated() {
            for g in n.flatFaces.prefix(i) { #expect(separated(f, g)) }
        }
        let base = m.vertices[0], normal = spaceAreaVector(m.faces[0].map { m.vertices[$0] }).unit
        for f in n.faces {
            #expect(f.points.allSatisfy { abs(($0 - base).dot(normal)) < 1e-8 })
        }
        return n
    }

    // 正方形的中心在单位格点上。遍历正方形的八个对称变换，平移后取同一个代表。
    private func key(_ faces: [[Vec2]]) -> String {
        let centers = faces.map { $0.reduce(.zero, +) / 4 }
        var keys: [String] = []
        for d in [Vec2(0, 1), Vec2(1, 0), Vec2(-1, 0), Vec2(0, -1)] {
            for sign in [-1.0, 1.0] {
                let x = centers.map { $0.dot(d) }, y = centers.map { $0.cross(d) * sign }
                let left = x.min()!, bottom = y.min()!
                var grid: [Int] = []
                for i in x.indices {
                    grid.append(10 * Int((x[i] - left).rounded()) + Int((y[i] - bottom).rounded()))
                }
                keys.append(grid.sorted().description)
            }
        }
        return keys.min()!
    }

    @Test func elevenNets() throws {
        let c = try mesh(.init(width: 1, depth: 1, height: 1))
        let b = try mesh(.init(axis: Vec3(1, -3, 2), width: 2, depth: 3, height: 7))
        let patterns = SpaceNet.patterns(for: c)
        #expect(patterns.count == 11 && patterns == SpaceNet.patterns(for: b))
        var unique = Set<String>()
        for p in patterns {
            let n = try checkFlat(c, p.id, 6)
            unique.insert(key(n.flatFaces))
            _ = try checkFlat(b, p.id, 2 * (6 + 14 + 21))
        }
        #expect(unique.count == 11)
    }

    @Test func prismAndPyramid() throws {
        let prism = try mesh(.init(kind: .prism, height: 5, radius: 2, sides: 3))
        let pyramid = try mesh(.init(kind: .pyramid, height: 3, radius: sqrt(2.0), sides: 4))
        #expect(SpaceNet.patterns(for: prism).count == 3)
        #expect(SpaceNet.patterns(for: pyramid).count == 2)
        for i in 0..<3 { _ = try checkFlat(prism, i, 36 * sqrt(3.0)) }
        for i in 0..<2 { _ = try checkFlat(pyramid, i, 4 + 4 * sqrt(10.0)) }
        let sphere = try mesh(.init(kind: .sphere))
        #expect(SpaceNet.patterns(for: sphere).isEmpty)
        #expect(SpaceNet.unfold(sphere, pattern: 0, amount: 0) == nil)
    }

    @Test func hinges() throws {
        let m = try mesh(.init(width: 2, depth: 3, height: 4))
        for p in SpaceNet.patterns(for: m) {
            let closed = try net(m, p.id, 0)
            #expect(closed.faces.map(\.points) == m.faces.map { f in f.map { m.vertices[$0] } })
            for a in [0.1, 0.5, 0.91, 0.99] {
                let n = try net(m, p.id, a), next = try net(m, p.id, a + 0.01)
                #expect(n.flatFaces == closed.flatFaces && n.flatEdges == closed.flatEdges)
                #expect(n.faces[0] == closed.faces[0])
                for f in n.faces {
                    let q = closed.faces[f.index].points
                    for (i, x) in f.points.enumerated() {
                        #expect(x.distance(to: next.faces[f.index].points[i]) < 0.6)
                        for j in 0..<i {
                            #expect(abs(x.distance(to: f.points[j]) - q[i].distance(to: q[j])) < 1e-8)
                        }
                    }
                }
                for edge in n.edges where edge.fold {
                    let adjacent = n.faces.filter { f in
                        edge.points.allSatisfy { x in f.points.contains { $0.distance(to: x) < 1e-8 } }
                    }
                    try #require(adjacent.count == 2)
                    let normals = adjacent.map { spaceAreaVector($0.points).unit }
                    #expect(abs(normals[0].dot(normals[1]) - cos((1 - a) * .pi / 2)) < 1e-8)
                }
            }
        }
    }

    @Test func curved() throws {
        let count = SpaceMesh.steps
        for t in [2.0, 0, 1, 4] {
            let kind: SolidKind = t == 2 ? .cylinder : t == 0 ? .cone : .frustum
            let m = try mesh(.init(kind: kind, height: 3, radius: 2, topRadius: t))
            let n = try net(m), l = hypot(3, t - 2)
            let side = try #require(n.flatFaces.last)
            let lower = Array(side.prefix(count + 1)), upper = Array(side.dropFirst(count + 1).reversed())
            if t == 2 {
                #expect(abs((lower[0] - lower[count]).length - 4 * .pi) < 1e-8)
                #expect(abs(area(side) - 12 * .pi) < 1e-8)
            } else {
                let k = abs(t - 2) / l
                let center = lower[0] + (upper[0] - lower[0]) * (2 / (2 - t))
                #expect(lower.allSatisfy { abs(($0 - center).length - 2 / k) < 1e-8 })
                #expect(upper.allSatisfy { abs(($0 - center).length - t / k) < 1e-8 })
                var angle = 0.0
                for (a, b) in zip(lower, lower.dropFirst()) {
                    let u = a - center, v = b - center
                    angle += atan2(abs(u.cross(v)), u.dot(v))
                }
                #expect(abs(angle - 2 * .pi * k) < 1e-8)
            }
            for i in 0..<count {
                let strip = [lower[i], lower[i + 1]] + (t == 0 ? upper : [upper[i + 1], upper[i]])
                for cap in n.flatFaces.dropLast() { #expect(separated(strip, cap)) }
            }
            for a in [0.0, 0.39, 0.9, 0.99] {
                let frame = try net(m, 0, a), next = try net(m, 0, a + 0.01)
                #expect(frame.flatFaces == n.flatFaces)
                #expect(frame.faces[0] == n.faces[0])
                for (f, g) in zip(frame.faces, next.faces) {
                    #expect(zip(f.points, g.points).allSatisfy { $0.distance(to: $1) < 0.5 })
                }
                let q = try #require(frame.faces.last?.points)
                // 每段弦对应的弧长都是下底周长的 1/count。
                let k = hypot(t - 2, 3 * (1 - a)) / l
                let chord = k == 0 ? 4 * .pi / Double(count) : 4 / k * sin(.pi * k / Double(count))
                for i in 0..<count { #expect(abs(q[i].distance(to: q[i + 1]) - chord) < 1e-8) }
                for cap in frame.faces.dropLast() {
                    let center = cap.points.reduce(.zero, +) * (1 / Double(count))
                    let i = cap.index == 0 ? count / 2 : 2 * count + 1 - count / 2
                    let radius = cap.index == 0 ? 2 : t
                    #expect(abs((q[i] - center).length - radius) < 1e-8)
                    #expect(abs((q[i] - center).dot(q[i + 1] - q[i - 1])) < 1e-8)
                    #expect(cap.points.contains { $0.distance(to: q[i]) < 1e-8 })
                }
                for i in 0...count {
                    let end = t == 0 ? q[count + 1] : q[2 * count + 1 - i]
                    #expect(abs(q[i].distance(to: end) - l) < 1e-8)
                }
                if a == 0 {
                    #expect(q.allSatisfy { x in m.vertices.contains { $0.distance(to: x) < 1e-8 } })
                }
            }
        }
    }

    @Test func scriptAndSlider() throws {
        let source = """
        n = net3(c, "t+x(A)", pattern=3)
        c = cube(none, 2)
        A = point3(0.25, 0, 0)
        t = slider(0.25, 0, 1, 0.01)
        m = net3(c, 0.5)
        """
        let board = try ConstructionScript.parseSpace(source)
        let script = ConstructionScript.export(board)
        let copy = try ConstructionScript.parseSpace(script)
        #expect(ConstructionScript.export(copy) == script)
        let s = copy.scenes[0], o = s.objects
        #expect(o[0].parents(in: s) == Set(o[1...3].map(\.id)))
        let g = SpaceSolver.solve(s)
        let c = try mesh(.init(width: 2, depth: 2, height: 2))
        let half = try net(c, 3, 0.5), full = try net(c, 3, 1), other = try net(c, 0, 0.5)
        #expect(g[o[0].id] == .net(half))
        #expect(g[o[4].id] == .net(other))
        #expect(SpaceSolver.solve(s, variables: ["t": 0.75])[o[0].id] == .net(full))
        var renamed = o[0]
        renamed.renameReferences(["t": "b", "A": "P"])
        #expect(renamed.definition == .net(solid: o[1].id, pattern: 3, amount: "b+x(P)"))
        let expr = try ExprParser.parse("volume(n)")
        #expect(throws: ExprError.self) { try expr.evaluate(.of(s, geometry: g)) }
    }

    @Test func concaveBase() throws {
        let base = [Vec3(0, 0, 0), Vec3(3, 0, 0), Vec3(3, 1, 0),
                    Vec3(1, 1, 0), Vec3(1, 3, 0), Vec3(0, 3, 0)]
        let body = try #require(SpaceMesh.extrude(base, by: Vec3(0, 0, 2)))
        // 把 L 形底面接在凹口处会压住相邻的侧面。
        #expect(SpaceNet.unfold(body, pattern: 2, amount: 1) == nil)
        let choices = SpaceNet.patterns(for: body)
        #expect(choices.contains { $0.id == 0 })
        #expect(!choices.contains { $0.id == 2 })
        let flat = try net(body)
        #expect(abs(flat.flatFaces.map(area).reduce(0, +) - 34) < 1e-8)
    }

    @Test func plan() throws {
        let board = try ConstructionScript.parseSpace("""
        c = cube(none, 2) [hidden]
        n = net3(c, 1)
        A = point3(0, 0, -1)
        B = point3(0, 0, 1)
        """)
        let scene = board.scenes[0], objects = scene.objects, g = SpaceSolver.solve(scene)
        let plan = SpacePlan.build(scene, g, SpaceView(preset: .top), CGSize(width: 900, height: 900))
        let id = objects[1].id
        #expect(scene.nextName(for: objects[1].definition) == "n1")
        #expect(objects[1].style.color == .blue && objects[1].style.fillOpacity == 0.12)
        #expect(plan.faces.filter { $0.id == id }.count == 6)
        #expect(plan.lines.filter { $0.id == id && $0.source == .helper }.count == 5)
        #expect(plan.points.first { $0.id == objects[2].id }?.visible == false)
        #expect(plan.points.first { $0.id == objects[3].id }?.visible == true)
        // 坐标轴按原来的立体算，展开时不伸缩
        var closed = scene
        closed.objects.removeAll { if case .net = $0.definition { return true }; return false }
        #expect(plan.axes == SpacePlan.build(closed, SpaceSolver.solve(closed), closed.view, CGSize(width: 800, height: 600)).axes)
    }
}
