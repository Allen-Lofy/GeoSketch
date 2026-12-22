import Foundation
import Testing
@testable import GeoKernel

@Suite struct SpaceSurfaceTests {
    private func scene(_ t: String) throws -> (SpaceScene, (String) -> SpaceGeometry) {
        let s = try #require(try ConstructionScript.parseSpace(t).scenes.first), g = SpaceSolver.solve(s)
        return (s, { n in s.objects.first { $0.name == n }.flatMap { g[$0.id] } ?? .undefined })
    }
    private func close(_ a: Vec3?, _ b: Vec3, _ eps: Double = 1e-7) -> Bool { a.map { ($0 - b).length < eps } ?? false }

    @Test func graphUsesSlidersAndClipsPoles() throws {
        let (_, g) = try scene("""
        k = slider(2, 0, 5, 0.1, 0, 0)
        u = slider(9, 0, 10, 0.1, 0, 0)
        f = surface3("k*x*y", "-k", 1, -1, 1)
        P = onSurface3(f, 0.5, -0.5)
        h = surface3("1/x", -1, 1, -1, 1)
        m = paramSurface3("u", "v", "0", 0, 1, 0, 1)
        """)
        guard case .surface(let s) = g("f"), case .surface(let h) = g("h"), case .surface(let m) = g("m") else { Issue.record("没有曲面"); return }
        #expect(s.u == -2...1)
        #expect(close(g("P").asPoint, Vec3(0.5, -0.5, -0.5)))
        // 冲到无穷的地方截掉，不会把画面撑爆
        #expect(h.cells.allSatisfy { $0.points.allSatisfy { abs($0.z) < 20 } })
        // 自变量 u 不会被同名滑块换掉
        #expect(close(m.point(0.25, 0.5), Vec3(0.25, 0.5, 0)))
    }

    @Test func lineMeetsSurfaceExactly() throws {
        let (_, g) = try scene("""
        A = point3(-3, 0.3, 0.2)
        B = point3(3, 0.3, 0.2)
        l = line3(A, B)
        s = segment3(A, B)
        f = paramSurface3("2sin(u)cos(v)", "2sin(u)sin(v)", "2cos(u)", 0, "pi", 0, "2pi")
        P = hit3(l, f, 0)
        Q = hit3(f, s, 1)
        N = hit3(l, f, 2)
        c = revolve3("t", "t^2", 0, 2)
        R = hit3(l, c, 0)
        """)
        let x = sqrt(4 - 0.09 - 0.04)
        #expect(close(g("P").asPoint, Vec3(-x, 0.3, 0.2)))
        #expect(close(g("Q").asPoint, Vec3(x, 0.3, 0.2)))
        #expect(g("N") == .undefined)
        #expect(close(g("R").asPoint, Vec3(-sqrt(0.2 - 0.09), 0.3, 0.2)))
    }

    @Test func planeSectionLiesOnBoth() throws {
        let (_, g) = try scene("""
        f = surface3("x^2+y^2", -2, 2, -2, 2)
        p = planePatch(4, 4, oz=1)
        C = sectionCurve3(f, p)
        q = planePatch(4, 4, oz=-1)
        D = sectionCurve3(f, q)
        t = paramSurface3("(2+0.5cos(u))cos(v)", "(2+0.5cos(u))sin(v)", "0.5sin(u)", 0, "2pi", 0, "2pi")
        r = planePatch(8, 8)
        E = sectionCurve3(t, r)
        """)
        guard case .curve(let c) = g("C"), case .curve(let e) = g("E") else { Issue.record("没有交线"); return }
        #expect(c.runs.count == 1)
        #expect(c.runs[0].allSatisfy { abs($0.z - 1) < 1e-6 && abs($0.x * $0.x + $0.y * $0.y - 1) < 1e-5 })
        #expect(abs(c.length - 2 * .pi) < 0.01)
        #expect(g("D") == .undefined)
        // 环面和中间的平面：里外两个圆
        #expect(e.runs.count == 2)
        #expect(abs(e.length - 8 * .pi) < 0.05)
    }

    @Test func curveMeetsPlaneAndCarriesPoints() throws {
        let (s, g) = try scene("""
        C = curve3("2cos(t)", "2sin(t)", "t", 0, "4pi")
        p = planePatch(6, 6, oz=3)
        P = hit3(C, p, 0)
        Q = onCurve3(C, 1.5)
        """)
        #expect(close(g("P").asPoint, Vec3(2 * cos(3), 2 * sin(3), 3)))
        #expect(close(g("Q").asPoint, Vec3(2 * cos(1.5), 2 * sin(1.5), 1.5)))
        guard case .curve(let c) = g("C") else { return }
        #expect(abs(c.length - 4 * .pi * sqrt(5)) < 0.01)
        #expect(s.canMove(s.objects[3]))
    }

    @Test func scriptAndRenameRoundTrip() throws {
        let text = """
        k = slider(1, 0, 5, 0.1, 0, 0)
        f = surface3("k*x^2", -2, "k+1", -2, 2, grid=8)
        c = curve3("k*cos(t)", "sin(t)", "t", 0, "2pi")
        r = revolve3("t", "2t", 0, 1, 0, 270)
        """
        let board = try ConstructionScript.parseSpace(text), again = try ConstructionScript.parseSpace(ConstructionScript.export(board))
        #expect(again.scenes[0].objects.map(\.definition) == board.scenes[0].objects.map(\.definition))
        let data = try JSONEncoder().encode(board)
        #expect(try JSONDecoder().decode(SpaceBoard.self, from: data) == board)
        var o = board.scenes[0].objects[1]
        o.renameReferences(["k": "m", "x": "z9"])
        guard case .surface(let s) = o.definition else { return }
        #expect(s.z.filter { $0 != " " } == "m*x^2" && s.u1.filter { $0 != " " } == "m+1")
    }

    /// 平面从曲面中间穿过：平面前面的格子排在平面后面画
    @Test func planeSplitsSurfaceInPaintingOrder() throws {
        let (s, _) = try scene("""
        f = paramSurface3("2sin(u)cos(v)", "2sin(u)sin(v)", "2cos(u)", 0, "pi", 0, "2pi")
        p = planePatch(6, 6)
        """)
        let g = SpaceSolver.solve(s), plan = SpacePlan.build(s, g, s.view, CGSize(width: 600, height: 600))
        let i = try #require(plan.faces.firstIndex { $0.shade == nil })
        // 从上往下看：平面下面的半个球先画，上面的后画
        let middle = CGFloat(300)
        #expect(plan.faces[..<i].count > 300 && plan.faces[(i + 1)...].count > 300)
        #expect(plan.faces[(i + 1)...].map { $0.points[0].y }.max()! > middle + 80)
        #expect(plan.faces[..<i].map { $0.points[0].y }.min()! < middle - 80)
    }

    @Test func surfaceHidesWhatIsBehind() throws {
        let (s, _) = try scene("""
        f = paramSurface3("2sin(u)cos(v)", "2sin(u)sin(v)", "2cos(u)", 0, "pi", 0, "2pi")
        O = point3(0, 0, 0)
        A = onSurface3(f, 0.6, 0.7)
        B = onSurface3(f, 2.4, 3.9)
        """)
        let g = SpaceSolver.solve(s), plan = SpacePlan.build(s, g, s.view, CGSize(width: 600, height: 600))
        // 球心看不见；朝着人的一面上的点看得见，背面的看不见
        #expect(plan.points.map(\.visible) == [false, true, false])
    }
}
