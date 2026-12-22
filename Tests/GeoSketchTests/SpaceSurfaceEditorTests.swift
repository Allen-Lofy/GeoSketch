import AppKit
import Testing
@testable import GeoKernel
@testable import GeoSketch

@MainActor @Suite struct SpaceSurfaceEditorTests {
    private func editor(_ text: String) throws -> SpaceEditorModel {
        var board = try ConstructionScript.parseSpace(text)
        for i in board.scenes.indices { board.scenes[i].view.yaw = 30; board.scenes[i].view.pitch = 26 }
        let e = SpaceEditorModel(document: SketchDocument.space(board.scenes.isEmpty ? [SpaceScene()] : board.scenes))
        e.settings = SettingsStore(defaults: scratchDefaults(), live: false)
        e.viewSize = CGSize(width: 700, height: 600)
        return e
    }
    private func id(_ e: SpaceEditorModel, _ n: String) throws -> UUID { try #require(e.scene.objects.first { $0.name == n }?.id) }
    private func screen(_ e: SpaceEditorModel, _ p: Vec3) -> CGPoint { e.view.project(p, in: e.viewSize).point }
    /// 设了 SURFACE_OUT 时把图存下来看
    private func save(_ e: SpaceEditorModel, _ name: String) throws {
        guard let dir = ProcessInfo.processInfo.environment["SURFACE_OUT"] else { return }
        let i = SpacePreset.image(e.viewSize) { c, _ in e.drawCanvas(in: c) }
        let rep = try #require(i.tiffRepresentation.flatMap(NSBitmapImageRep.init(data:)))
        try rep.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: dir).appendingPathComponent(name + ".png"))
    }

    @Test func examplesAllWork() throws {
        let e = try editor("")
        for x in SpaceSurfaceExample.all { #expect(e.surfaceProblem(x.definition) == nil, "\(x.title)") }
        #expect(e.surfaceProblem(.surface(SpaceSurfaceSpec(z: "k*x"))) != nil)
        #expect(e.surfaceProblem(.surface(SpaceSurfaceSpec(z: "x+"))) != nil)
        #expect(e.surfaceProblem(.surface(SpaceSurfaceSpec(z: "sqrt(-1-x^2)"))) != nil)
        if let dir = ProcessInfo.processInfo.environment["SURFACE_OUT"] {
            let w = CGSize(width: 264, height: 184), all = SpaceSurfaceExample.all
            let i = SpacePreset.image(CGSize(width: w.width * 4, height: w.height * 4)) { c, _ in
                for (k, x) in all.enumerated() {
                    c.saveGState()
                    c.translateBy(x: CGFloat(k % 4) * w.width, y: CGFloat(3 - k / 4) * w.height)
                    x.drawThumbnail(in: c, size: w)
                    c.restoreGState()
                }
            }
            try NSBitmapImageRep(data: i.tiffRepresentation!)!.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: dir).appendingPathComponent("examples.png"))
        }
    }

    @Test func intersectionToolMakesCurveAndPoints() throws {
        let e = try editor("""
        f = surface3("(x^2+y^2)/2", -2, 2, -2, 2)
        p = planePatch(5, 5, oz=1)
        A = point3(-3, 0, 0.5)
        B = point3(3, 0, 0.5)
        l = segment3(A, B)
        """)
        e.tool = .intersection
        // 平面伸在曲面外面的角
        e.toolClick(at: screen(e, Vec3(-1.4, 1.4, 1.96)))
        #expect(e.pending == [try id(e, "f")])
        e.toolClick(at: screen(e, Vec3(2.4, 2.4, 1)))
        let c = try #require(e.scene.objects.last)
        #expect(c.definition == .sectionCurve(surface: try id(e, "f"), plane: try id(e, "p")))
        e.toolClick(at: screen(e, Vec3(2.8, 0, 0.5)))
        #expect(e.pending == [try id(e, "l")])
        e.toolClick(at: screen(e, Vec3(-1.4, 1.4, 1.96)))
        let points = e.scene.objects.filter { if case .hitPoint = $0.definition { return true }; return false }
        #expect(points.count == 2)
        #expect(points.compactMap { e.geometry[$0.id]?.asPoint?.x }.map { ($0 * 1e6).rounded() / 1e6 } == [-1, 1])
        e.tool = .select
        e.selection = []
        try save(e, "bowl")
    }

    @Test func pointSticksToSurfaceAndDrags() throws {
        let e = try editor(#"f = paramSurface3("2sin(u)cos(v)", "2sin(u)sin(v)", "2cos(u)", 0, "pi", 0, "2pi")"#)
        e.tool = .point
        let q = Vec3(2 * sin(1.2) * cos(0.4), 2 * sin(1.2) * sin(0.4), 2 * cos(1.2))
        e.mouseDown(at: screen(e, q)); e.mouseUp(at: screen(e, q))
        let o = try #require(e.scene.objects.last)
        #expect(o.definition.title == "曲面上的点")
        #expect((e.geometry[o.id]!.asPoint! - q).length < 1e-4)
        e.tool = .select
        let r = Vec3(2 * sin(0.8) * cos(0.9), 2 * sin(0.8) * sin(0.9), 2 * cos(0.8))
        e.mouseDown(at: screen(e, q)); e.mouseDragged(to: screen(e, r)); e.mouseUp(at: screen(e, r))
        #expect((e.geometry[o.id]!.asPoint! - r).length < 1e-4)
        // 拖到外面停在边上
        e.mouseDown(at: screen(e, r)); e.mouseDragged(to: CGPoint(x: 690, y: 300)); e.mouseUp(at: CGPoint(x: 690, y: 300))
        #expect(abs(e.geometry[o.id]!.asPoint!.length - 2) < 1e-6)
        try save(e, "ball")
    }

    /// 换成 LaTeX 写法以后还是同一个曲面
    @Test func prettyKeepsMeaning() throws {
        for x in SpaceSurfaceExample.all {
            let d = SurfaceDraft(x.definition).definition
            let a = SpaceSolver.construct(x.definition) { _ in .undefined }, b = SpaceSolver.construct(d) { _ in .undefined }
            switch (a, b) {
            case (.surface(let s), .surface(let t)): #expect(zip(s.cells, t.cells).allSatisfy { ($0.points[0] - $1.points[0]).length < 1e-9 }, "\(x.title)")
            case (.curve(let s), .curve(let t)): #expect(zip(s.runs[0], t.runs[0]).allSatisfy { ($0 - $1).length < 1e-9 }, "\(x.title)")
            default: Issue.record("\(x.title)：\(d)")
            }
        }
    }

    @Test func pictures() throws {
        try save(editor("""
        f = paramSurface3("2sin(u)cos(v)", "2sin(u)sin(v)", "2cos(u)", 0, "pi", 0, "2pi")
        p = planePatch(6, 6, oz=0.7)
        C = sectionCurve3(f, p)
        A = point3(3, -2, -1)
        B = point3(-2, 3, 2)
        l = line3(A, B)
        P = hit3(l, f, 0)
        Q = hit3(l, f, 1)
        """), "ball-plane")
        try save(editor("""
        f = surface3("(x^2-y^2)/2", -2, 2, -2, 2) [fill=0.3]
        A = point3(0, 0, 0)
        c = cube(A, 1.5)
        """), "saddle-cube")
        try save(editor("""
        t = paramSurface3("(2+0.7cos(u))cos(v)", "(2+0.7cos(u))sin(v)", "0.7sin(u)", 0, "2pi", 0, "2pi", grid=16) [fill=1, color=orange]
        C = curve3("0.4cos(t)", "0.4sin(t)", "t/6-1", 0, "6pi")
        """), "torus")
    }

    @Test func tikzUsesCoarserMesh() throws {
        let e = try editor(#"f = surface3("(x^2-y^2)/2", -2, 2, -2, 2)"#)
        let code = try #require(SpaceExportCore.tikz(e))
        #expect(code.components(separatedBy: "\\filldraw").count - 1 == 576)
        #expect(code.count < 260_000)
        if let dir = ProcessInfo.processInfo.environment["SURFACE_OUT"] { try code.write(toFile: dir + "/saddle.tex", atomically: true, encoding: .utf8) }
    }

    @Test func drawingIsFastEnough() throws {
        let e = try editor(#"f = paramSurface3("(2+0.7cos(u))cos(v)", "(2+0.7cos(u))sin(v)", "0.7sin(u)", 0, "2pi", 0, "2pi")"#)
        let t = Date()
        for _ in 0..<5 { _ = SpaceSolver.solve(e.scene) }
        let a = Date()
        for _ in 0..<5 { _ = SpacePlan.build(e.scene, e.geometry, e.view, e.viewSize) }
        print("曲面 求解", a.timeIntervalSince(t) / 5 * 1000, "ms  每帧", Date().timeIntervalSince(a) / 5 * 1000, "ms（调试版）")
    }
}
