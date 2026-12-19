import Foundation
import Testing
@testable import GeoKernel

@Suite struct SpaceSphereTests {
    private func near(_ a: Double?, _ b: Double, _ tol: Double = 1e-9) -> Bool { a.map { abs($0 - b) < tol * max(1, abs(b)) } ?? false }
    private func tetra(_ p: [Vec3]) -> SpaceMesh { SpaceMesh.tetrahedron(p)! }
    private func solid(_ s: SpaceSolidSpec) -> SpaceMesh { SpaceMesh.make(s, at: .zero)! }
    private func lengths(_ c: SpaceCompletion?) -> [Double] { c?.edges.map { [$0.x, $0.y, $0.z].sorted() } ?? [] }

    @Test func textbookRadii() {
        let cube = solid(.init(width: 2, depth: 2, height: 2))
        #expect(near(SpaceBall.circumscribed(cube)?.radius, 3.0.squareRoot()))
        #expect(near(SpaceBall.inscribed(cube)?.radius, 1))
        #expect(SpaceCompletion.of(cube) == nil)
        let box = solid(.init(width: 1, depth: 2, height: 3))
        #expect(near(SpaceBall.circumscribed(box)?.radius, 14.0.squareRoot() / 2))
        #expect(SpaceBall.inscribed(box) == nil)
        // 棱长 2√2 的正四面体
        let regular = tetra([Vec3(1, 1, 1), Vec3(1, -1, -1), Vec3(-1, 1, -1), Vec3(-1, -1, 1)]), a = 8.0.squareRoot()
        #expect(near(SpaceBall.circumscribed(regular)?.radius, 6.0.squareRoot() / 4 * a))
        #expect(near(SpaceBall.inscribed(regular)?.radius, 6.0.squareRoot() / 12 * a))
        let c = SpaceCompletion.of(regular)
        #expect(c?.reason == .opposite && c?.isCube == true && near(c?.edges?.x, 2))
    }

    @Test func revolutionSolids() {
        let s3 = 3.0.squareRoot()
        #expect(near(SpaceBall.circumscribed(solid(.init(kind: .cylinder, height: 2, radius: 1)))?.radius, 2.0.squareRoot()))
        #expect(near(SpaceBall.inscribed(solid(.init(kind: .cylinder, height: 2, radius: 1)))?.radius, 1))
        #expect(SpaceBall.inscribed(solid(.init(kind: .cylinder, height: 3, radius: 1))) == nil)
        let cone = solid(.init(kind: .cone, height: s3, radius: 1))
        #expect(near(SpaceBall.circumscribed(cone)?.radius, 2 / s3))
        #expect(near(SpaceBall.inscribed(cone)?.radius, s3 / 3))
        let frustum = solid(.init(kind: .frustum, height: 8.0.squareRoot(), radius: 2, topRadius: 1))
        #expect(near(SpaceBall.inscribed(frustum)?.radius, 2.0.squareRoot()))
        let out = SpaceBall.circumscribed(frustum)!
        #expect(near(out.center.distance(to: Vec3(2, 0, 0)), out.radius) && near(out.center.distance(to: Vec3(0, 1, 8.0.squareRoot())), out.radius))
        #expect(near(cone.surfaceArea, 3 * .pi))
        #expect(SpaceBall.circumscribed(solid(.init(kind: .sphere, radius: 1))) == nil)
    }

    @Test func completions() {
        let corner = SpaceCompletion.of(tetra([Vec3(0, 0, 0), Vec3(1, 0, 0), Vec3(0, 2, 0), Vec3(0, 0, 3)]))
        #expect(corner?.reason == .corner && lengths(corner) == [1, 2, 3])
        // PA⊥AB、AB⊥BC、PA⊥BC
        let chain = SpaceCompletion.of(tetra([Vec3(0, 0, 3), Vec3(0, 0, 0), Vec3(1, 0, 0), Vec3(1, 2, 0)]))
        #expect(chain?.reason == .chain && lengths(chain) == [1, 2, 3])
        let opposite = SpaceCompletion.of(tetra([Vec3(0, 0, 0), Vec3(1, 2, 0), Vec3(1, 0, 3), Vec3(0, 2, 3)]))
        #expect(opposite?.reason == .opposite)
        #expect(zip(lengths(opposite), [1, 2, 3]).allSatisfy { abs($0 - $1) < 1e-9 })
        // 底面是矩形、PA⊥底面
        let base = [Vec3(0, 0, 0), Vec3(2, 0, 0), Vec3(2, 1, 0), Vec3(0, 1, 0)]
        let rect = SpaceCompletion.of(SpaceMesh.extrude(base, by: .zero, apex: Vec3(0, 0, 4))!)
        #expect(rect?.reason == .rectangle && lengths(rect) == [1, 2, 4])
        let prism = SpaceCompletion.of(tetra([Vec3(0, 0, 0), Vec3(3, 0, 0), Vec3(1, 2, 0), Vec3(0, 0, 2)]))
        #expect(prism?.reason == .prism && prism?.mesh.faces.count == 5)
        #expect(SpaceCompletion.of(solid(.init(kind: .pyramid, height: 3, radius: 1, sides: 4))) == nil)
        #expect(SpaceCompletion.of(tetra([Vec3(0, 0, 0), Vec3(3, 0.3, 0), Vec3(1, 2, 0), Vec3(1, 0.5, 2)])) == nil)
    }

    /// 补形以后外接球不变，原来的顶点都还在；顶点的先后不影响
    @Test func completionKeepsVerticesAndSphere() {
        let cases = [[Vec3(0, 0, 0), Vec3(1, 0, 0), Vec3(0, 2, 0), Vec3(0, 0, 3)], [Vec3(0, 0, 3), Vec3(0, 0, 0), Vec3(1, 0, 0), Vec3(1, 2, 0)],
                     [Vec3(0, 0, 0), Vec3(1, 2, 0), Vec3(1, 0, 3), Vec3(0, 2, 3)], [Vec3(0, 0, 0), Vec3(3, 0, 0), Vec3(1, 2, 0), Vec3(0, 0, 2)]]
        for p in cases { for k in 0..<4 {
            let q = (0..<4).map { p[($0 * 3 + k) % 4] }
            guard let c = SpaceCompletion.of(tetra(q)), let a = SpaceBall.through(q), let b = SpaceBall.circumscribed(c.mesh) else { Issue.record("补不出来 \(q)"); continue }
            #expect(a.center.distance(to: b.center) < 1e-9 && abs(a.radius - b.radius) < 1e-9)
            #expect(q.allSatisfy { v in c.mesh.vertices.contains { $0.distance(to: v) < 1e-9 } })
        } }
    }

    @Test func randomTetrahedra() {
        var seed: UInt64 = 7
        func r() -> Double { seed = seed &* 6364136223846793005 &+ 1442695040888963407; return Double(seed >> 33) / Double(1 << 31) * 6 - 3 }
        var tested = 0
        while tested < 200 {
            let p = (0..<4).map { _ in Vec3(r(), r(), r()) }
            guard let m = SpaceMesh.tetrahedron(p), m.volume > 0.5 else { continue }
            tested += 1
            guard let out = SpaceBall.circumscribed(m), let ball = SpaceBall.inscribed(m) else { Issue.record("任何三棱锥都有外接球和内切球"); continue }
            #expect(p.allSatisfy { abs($0.distance(to: out.center) - out.radius) < 1e-7 * out.radius })
            #expect(near(ball.radius, 3 * m.volume / m.surfaceArea, 1e-7))
        }
    }

    @Test func degenerateInput() {
        #expect(SpaceBall.through([Vec3(0, 0, 0), Vec3(1, 0, 0), Vec3(0, 1, 0), Vec3(1, 1, 0)]) == nil)
        #expect(SpaceBall.through([Vec3(0, 0, 0), Vec3(1, 0, 0), Vec3(2, 0, 0), Vec3(3, 0, 0)]) == nil)
        #expect(SpaceBall.through([Vec3](repeating: Vec3(1, 1, 1), count: 4)) == nil)
    }

    @Test func surds() {
        #expect(ExactValue.surd(14.0.squareRoot()) == "\\sqrt{14}")
        #expect(ExactValue.surd(6.0.squareRoot() / 4) == "\\frac{\\sqrt{6}}{4}")
        #expect(ExactValue.surd(7 * 14.0.squareRoot() / 3) == "\\frac{7\\sqrt{14}}{3}")
        #expect(ExactValue.surd(-1.5) == "-\\frac{3}{2}" || ExactValue.surd(-1.5) == "\\frac{-3}{2}" || ExactValue.surd(-1.5) == "-\\frac{3}{2}")
        #expect(ExactValue.surd(1.2345678) == nil)
    }

    private let script = """
    scene("a")
    A = point3(0, 0, 0)
    B = point3(1, 0, 0)
    C = point3(0, 2, 0)
    P = point3(0, 0, 3)
    g = polygon3(A, B, C)
    c = pyramidFrom(g, P)
    S = circumsphere3(c)
    T = circumsphere3(A, B, C, P)
    i = insphere3(c)
    b = complete3(c)
    O = center3(S)
    """

    @Test func scriptSolveAndMeasure() throws {
        let board = try ConstructionScript.parseSpace(script), scene = board.scenes[0]
        let text = ConstructionScript.export(board)
        for s in ["circumsphere3(c)", "circumsphere3(A, B, C, P)", "insphere3(c)", "complete3(c)", "center3(S)"] { #expect(text.contains(s)) }
        #expect(ConstructionScript.export(try ConstructionScript.parseSpace(text)) == text)
        #expect(throws: (any Error).self) { try ConstructionScript.parseSpace("A = point3(0,0,0)\nS = circumsphere3(A, A)") }
        let g = SpaceSolver.solve(scene), ctx = EvalContext.of(scene, geometry: g)
        func v(_ s: String) throws -> Double { try ExprParser.parse(s).evaluate(ctx) }
        let r = 14.0.squareRoot() / 2
        for (e, want) in [("radius(S)", r), ("radius(T)", r), ("surface(S)", 14 * .pi), ("volume(b)", 6), ("surface(b)", 22), ("dist(O, P)", r)] {
            let got = try v(e)
            #expect(near(got, want), "\(e)")
        }
        // 存进文件再读回来
        let back = try JSONDecoder().decode(SpaceScene.self, from: JSONEncoder().encode(scene))
        #expect(back == scene)
        #expect(scene.nextName(for: .sphereCenter(UUID())) == "O_1")
    }

    /// 球和补成的长方体透明：原图的虚实不变，坐标轴不变长；补形和原图重合的棱不画两遍
    @Test func auxiliarySolidsAreClear() throws {
        var scene = try ConstructionScript.parseSpace(script).scenes[0]
        let full = scene
        let added = Set(scene.objects.filter { $0.definition.isAuxiliarySolid || $0.name == "O" }.map(\.id))
        scene.objects.removeAll { added.contains($0.id) }
        let size = CGSize(width: 800, height: 600)
        func plan(_ s: SpaceScene) -> SpacePlan { .build(s, SpaceSolver.solve(s), s.view, size) }
        func lines(_ p: SpacePlan) -> [String] { p.lines.filter { $0.id.map { !added.contains($0) } ?? true }.map { "\($0.source) \($0.segments.map { "\($0.a) \($0.b) \($0.visible)" })" } }
        let before = plan(scene), after = plan(full)
        #expect(lines(before) == lines(after))
        #expect(before.axes == after.axes)
        #expect(before.points.map(\.visible) == after.points.prefix(before.points.count).map(\.visible))
        let box = full.objects.first { $0.name == "b" }!.id
        #expect(after.lines.filter { $0.id == box }.count == 12 - 3)
        // 看不见的三条正好是 PA、PB、PC，归原图画成虚线；其余九条都看得见
        #expect(after.lines.filter { $0.id == box }.allSatisfy { $0.segments.allSatisfy(\.visible) })
    }
}
