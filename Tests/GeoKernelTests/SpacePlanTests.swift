import Foundation
import Testing
@testable import GeoKernel

private let size = CGSize(width: 800, height: 600)

@Test func spaceProjectionAndInverse() throws {
    let p = Vec3(2, 3, 4)
    for preset in SpaceView.Preset.allCases {
        for projection in [SpaceView.Projection.parallel, .perspective(distance: 20)] {
            let view = SpaceView(preset: preset, scale: 40, center: Vec3(-1, 2, 0), projection: projection)
            let q = view.project(p, in: size)
            let normal = SpaceCamera(view, size).towardEye
            let back = try #require(view.unproject(q.point, in: size, onPlane: p, normal: normal))
            #expect(back.distance(to: p) < 1e-9)
        }
    }
    var view = SpaceView(preset: .oblique)
    let y = view.project(.unitX, in: size).point
    #expect(abs(y.x - 400 + 25 / sqrt(2.0)) < 1e-9)
    #expect(abs(y.y - 300 + 25 / sqrt(2.0)) < 1e-9)
    view.yaw += 1
    #expect(view.preset == nil)
    #expect(SpaceView(preset: .front).unproject(y, in: size) == nil)
}

@Test func spaceCubeHiddenEdges() throws {
    let cube = SpaceObject(name: "c", definition: .solid(.init(width: 2, depth: 2, height: 2)))
    let scene = SpaceScene(objects: [cube])
    let g = SpaceSolver.solve(scene)
    var spec = SolidSpec(kind: .cuboid)
    spec.width = 2; spec.height = 2; spec.depth = 2
    let vertices = SolidBuilder.vertices3D(spec)
    let project = SolidBuilder.projector(spec)
    for preset in [SpaceView.Preset.isometric, .oblique] {
        let view = SpaceView(preset: preset)
        let lines = SpacePlan.build(scene, g, view, size).lines.filter { $0.id == cube.id }
        #expect(lines.count == 12)
        var hidden: Set<SpaceMesh.Edge> = []
        for l in lines {
            guard case .edge(let e) = l.source else { Issue.record("缺少棱编号"); continue }
            #expect(l.segments.count == 1)
            let part = try #require(l.segments.first)
            if !part.visible { hidden.insert(e) }
            if preset == .oblique {
                let a = vertices[e.a], b = vertices[e.b]
                #expect(SolidBuilder.isVisible(spec, from: a, to: b) == part.visible)
                #expect(abs(part.a.x - 400 - 50 * project(a).x) < 1e-8)
                #expect(abs(part.a.y - 300 - 50 * project(a).y) < 1e-8)
            }
        }
        #expect(hidden == [.init(0, 3), .init(2, 3), .init(3, 7)])
    }
}

@Test func spacePlaneOcclusion() throws {
    let script = """
    view(preset=top)
    axes3(extent=1)
    A = point3(0,0,0)
    B = point3(1,0,0)
    C = point3(0,1,0)
    p = plane(A,B,C) [fill=0.99]
    D = point3(-2,0,-1)
    E = point3(2,0,-1)
    F = point3(2,0,1)
    X = point3(0,0,-1)
    s = segment3(D,E)
    t = segment3(D,F)
    """
    var scene = try ConstructionScript.parseSpace(script).scenes[0]
    let g = SpaceSolver.solve(scene)
    func parts(_ plan: SpacePlan, _ name: String) throws -> [SpacePlan.Segment] {
        let id = scene.objects.first { $0.name == name }?.id
        return try #require(plan.lines.first { $0.id == id }).segments
    }
    for projection in [SpaceView.Projection.parallel, .perspective(distance: 10)] {
        scene.view.projection = projection
        let plan = SpacePlan.build(scene, g, scene.view, size)
        let s = try parts(plan, "s"), t = try parts(plan, "t")
        #expect(s.map(\.visible) == [true, false, true])
        #expect(abs(s[1].a.x - 375) < 1e-7)
        #expect(abs(s[1].b.x - 475) < 1e-7)   // 平面片以 A、B、C 的中间为中心
        #expect(t.map(\.visible) == [true, false, true])
        #expect(abs(t[1].b.x - 400) < 1e-7)
        #expect(plan.points.last?.visible == false)
        #expect(plan.points.first?.visible == true)
    }
    scene.objects[3].style.fillOpacity = 0.98
    let plan = SpacePlan.build(scene, g, scene.view, size)
    #expect(try parts(plan, "s").map(\.visible) == [true])
    #expect(plan.points.last?.visible == true)
}

@Test func spaceRoundContours() throws {
    let scene = try ConstructionScript.parseSpace("s=sphere3(none,2); c=cylinder3(none,1,3,ox=4)").scenes[0]
    let g = SpaceSolver.solve(scene)
    let s = scene.objects[0].id, c = scene.objects[1].id
    let front = SpaceView(preset: .front)
    let sphere = SpacePlan.build(SpaceScene(objects: [scene.objects[0]]), g, front, size)
    let circle = sphere.lines.filter { $0.id == s && $0.source == .contour }
    #expect(circle.count == SpacePlan.roundSteps)
    for l in circle {
        let part = try #require(l.segments.first)
        #expect(part.visible)
        #expect(abs(hypot(part.a.x - 400, part.a.y - 300) - 100) < 1e-7)
    }
    let plan = SpacePlan.build(scene, g, front, size)
    let generators = plan.lines.filter { $0.id == c && $0.source == .contour }
    #expect(generators.count == 2)
    for l in generators {
        let part = try #require(l.segments.first)
        #expect(abs(abs(part.a.x - 400) - 50) < 1e-7)
        #expect(abs(part.b.y - part.a.y - 150) < 1e-7)
        #expect(part.visible)
    }
    #expect(plan.faces.map(\.depth) == plan.faces.map(\.depth).sorted())
    let view = SpaceView(preset: .top, projection: .perspective(distance: 10))
    guard case .solid(let mesh) = g[s],
          case .circle(let center, _, let radius) = mesh.surface?.contours(in: view).first else {
        Issue.record("缺少球轮廓"); return
    }
    #expect(abs(center.z - 0.4) < 1e-9)
    #expect(abs(radius * radius - 3.84) < 1e-9)
}

@Test func spacePlanTiming() throws {
    var lines = ["c=cube(none,2)", "A=point3(0,0,0)", "B=point3(1,0,0)", "C=point3(0,1,0)"]
    for i in 0..<30 {
        lines += ["P\(i)=point3(-4,\(Double(i)/5-3),-1)", "Q\(i)=point3(4,0,3)", "s\(i)=segment3(P\(i),Q\(i))"]
    }
    lines.append("p=plane(A,B,C) [fill=1]")
    for i in 1...4 { lines.append("p\(i)=parallelPlane(P\(i),p) [fill=1]") }
    let scene = try ConstructionScript.parseSpace(lines.joined(separator: "\n")).scenes[0]
    let g = SpaceSolver.solve(scene)
    let start = ContinuousClock.now
    var total = 0
    for _ in 0..<50 {
        total += SpacePlan.build(scene, g, scene.view, size).lines.count
    }
    let elapsed = start.duration(to: .now) / 50
    print("三维遮挡平均耗时 \(elapsed)")
    #expect(total >= 42 * 50)
    #expect(elapsed < .milliseconds(50))
}
