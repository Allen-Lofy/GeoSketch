import Foundation
import Testing
@testable import GeoKernel

struct SpaceThreeViewsTests {
    private typealias View = SpaceThreeViews.View

    private func make(_ specs: [SpaceSolidSpec], _ extra: [SpaceObject] = []) throws -> SpaceThreeViews {
        let scene = SpaceScene(objects: specs.map { SpaceObject(definition: .solid($0)) } + extra)
        return try #require(SpaceThreeViews.make(scene, SpaceSolver.solve(scene), gap: 2))
    }

    private func edge(_ v: View, _ a: Vec2, _ b: Vec2, _ visible: Bool = true) -> Bool {
        v.lines.contains {
            guard case .segment(let start, let end) = $0.shape, $0.visible == visible else { return false }
            let p = start - v.lo, q = end - v.lo
            return min((p - a).length + (q - b).length, (q - a).length + (p - b).length) < 1e-7
        }
    }

    private func rectangle(_ v: View, _ w: Double, _ h: Double) {
        #expect(v.lines.count == 4)
        #expect(edge(v, .zero, Vec2(w, 0)))
        #expect(edge(v, .zero, Vec2(0, h)))
        #expect(edge(v, Vec2(w, h), Vec2(w, 0)))
        #expect(edge(v, Vec2(w, h), Vec2(0, h)))
    }

    private func circle(_ v: View, _ c: Vec2, _ r: Double) -> Bool {
        v.lines.contains {
            guard case .circle(let center, let radius) = $0.shape else { return false }
            return $0.visible && (center - v.lo - c).length < 1e-8 && abs(radius - r) < 1e-8
        }
    }

    @Test func boxes() throws {
        for (w, d, h) in [(3.0, 3.0, 3.0), (7.0, 2.0, 5.0)] {
            let s = try make([.init(origin: Vec3(-3, 4, 2), width: w, depth: d, height: h)])
            let f = s.views[0], l = s.views[1], t = s.views[2]
            #expect(s.views.map(\.side) == [.front, .left, .top])
            #expect(s.width == w && s.depth == d && s.height == h)
            #expect(f.lo.x == t.lo.x && f.hi.x == t.hi.x && f.lo.y == t.hi.y + 2)
            #expect(f.lo.y == l.lo.y && f.hi.y == l.hi.y && l.lo.x == f.hi.x + 2)
            rectangle(f, w, h); rectangle(l, d, h); rectangle(t, w, d)
        }
    }

    @Test func directions() throws {
        let a = SpaceObject(name: "A", definition: .point(x: "-1", y: "1", z: "3"))
        let b = SpaceObject(name: "B", definition: .point(x: "1", y: "1", z: "3"))
        var hidden = a
        hidden.id = UUID(); hidden.hidden = true
        let views = try make([.init(width: 4, depth: 2)], [a, b, hidden]).views
        #expect(views[0].points.map(\.names) == [["B", "A"]])
        #expect(views[1].points.first { $0.names == ["B"] }?.at == views[1].hi)
        #expect(views[2].points.first { $0.names == ["B"] }?.at == views[2].lo + Vec2(3, 0))
        #expect(views[2].points.first { $0.names == ["A"] }?.at == views[2].lo + Vec2(3, 2))
    }

    @Test func prismAndPyramid() throws {
        let p = try make([.init(kind: .prism, height: 4, radius: 2, sides: 3)]).views
        let s = sqrt(3.0)
        #expect(p.map { $0.lines.count } == [5, 4, 3])
        #expect(edge(p[0], Vec2(s, 0), Vec2(s, 4), false))
        rectangle(p[1], 3, 4)
        #expect(edge(p[2], .zero, Vec2(s, 3)))
        #expect(edge(p[2], .zero, Vec2(2 * s, 0)))
        let q = try make([.init(kind: .pyramid, height: 4, radius: sqrt(2.0))]).views
        #expect(q.map { $0.lines.count } == [3, 3, 6])
        for v in q.prefix(2) {
            #expect(edge(v, .zero, Vec2(2, 0)))
            #expect(edge(v, .zero, Vec2(1, 4)))
            #expect(edge(v, Vec2(2, 0), Vec2(1, 4)))
        }
        #expect(edge(q[2], .zero, Vec2(2, 2)))
    }

    @Test func roundBodies() throws {
        let cylinder = try make([.init(kind: .cylinder)]).views
        rectangle(cylinder[0], 4, 3); rectangle(cylinder[1], 4, 3)
        #expect(cylinder[2].lines.count == 1 && circle(cylinder[2], Vec2(2, 2), 2))
        let cone = try make([.init(kind: .cone)]).views
        #expect(cone.map { $0.lines.count } == [3, 3, 1])
        #expect(edge(cone[0], .zero, Vec2(2, 3)))
        #expect(circle(cone[2], Vec2(2, 2), 2))
        let frustum = try make([.init(kind: .frustum)]).views
        #expect(frustum.map { $0.lines.count } == [4, 4, 2])
        #expect(edge(frustum[1], Vec2(1, 3), Vec2(3, 3)))
        #expect(edge(frustum[0], Vec2(4, 0), Vec2(3, 3)))
        #expect(circle(frustum[2], Vec2(2, 2), 1) && circle(frustum[2], Vec2(2, 2), 2))
        for v in try make([.init(kind: .sphere)]).views {
            #expect(v.lines.count == 1 && circle(v, Vec2(2, 2), 2))
        }
    }

    @Test func stackingAndOcclusion() throws {
        let box = SpaceSolidSpec(width: 6, depth: 4, height: 4)
        let top = SpaceSolidSpec(kind: .cylinder, origin: Vec3(0, 0, 4), height: 2, radius: 1)
        let stack = try make([box, top]).views
        #expect(stack.map { $0.lines.count } == [7, 7, 5])
        #expect(edge(stack[0], Vec2(0, 4), Vec2(6, 4)))
        #expect(edge(stack[0], Vec2(2, 4), Vec2(2, 6)))
        #expect(circle(stack[2], Vec2(3, 2), 1))
        let back = SpaceSolidSpec(origin: Vec3(-4, 0, 1), width: 2, depth: 1, height: 2)
        let f = try make([back, box]).views[0]
        #expect(f.lines.count == 8 && f.lines.filter(\.visible).count == 4)
        #expect(edge(f, Vec2(2, 1), Vec2(4, 1), false))
        let ball = SpaceSolidSpec(kind: .sphere, origin: Vec3(5, 0, 0), radius: 2)
        let v = try make([box, ball]).views[0]
        #expect(edge(v, Vec2(1, 2), Vec2(5, 2), false))
        #expect(edge(v, Vec2(0, 2), Vec2(1, 2)))
        #expect(edge(v, Vec2(5, 2), Vec2(6, 2)))
    }

    @Test func partialCircle() throws {
        let block = SpaceSolidSpec(origin: Vec3(4, 1.5, -3), width: 2, depth: 1, height: 6)
        let v = try make([block, .init(kind: .sphere)]).views[0]
        let arcs = v.lines.filter { if case .polyline = $0.shape { return true }; return false }
        #expect(arcs.count == 2 && arcs.filter(\.visible).count == 1)
        for arc in arcs {
            guard case .polyline(let points) = arc.shape else { continue }
            for p in [points[0], points[points.count - 1]] {
                #expect(abs(p.x - v.lo.x - 2.5) < 1e-7)
                #expect(abs(abs(p.y - v.lo.y - 3) - sqrt(3.75)) < 1e-7)
            }
        }
    }

    @Test func selection() throws {
        let board = try ConstructionScript.parseSpace("""
        c = cube(none, 2)
        b = circumsphere3(c)
        d = cube(none, 8) [hidden]
        p = planePatch(4, 4, oz=1)
        s = section3(c, p) [hidden]
        """)
        var scene = board.scenes[0]
        let g = SpaceSolver.solve(scene)
        #expect(SpaceThreeViews.make(scene, g)?.width == 2)
        #expect(SpaceThreeViews.make(scene, g, solids: [scene.objects[1].id])?.width == 2 * sqrt(3.0))
        scene.objects[4].hidden = false                  // 作了截面，立体照样画
        #expect(SpaceThreeViews.make(scene, g)?.width == 2)
    }

    @Test func coincidentContours() throws {
        let ball = SpaceSolidSpec(kind: .sphere, origin: Vec3(-1, 0, 2), radius: 3)
        for v in try make([ball, ball]).views {
            #expect(v.lines.count == 1 && circle(v, Vec2(3, 3), 3))
        }
        let tilted = SpaceSolidSpec(kind: .cylinder, axis: Vec3(1, 0, 1))
        let front = try make([tilted]).views[0]
        let arcs = front.lines.compactMap { line -> [Vec2]? in
            if case .polyline(let p) = line.shape { return p }
            return nil
        }
        #expect(arcs.count == 3)
        #expect(arcs.filter { $0.first == $0.last }.count == 1)
        #expect(front.lines.filter { !$0.visible }.count == 1)
        #expect(abs(front.hi.y - front.lo.y - 7 / sqrt(2.0)) < 1e-8)
    }
}
