import AppKit
import AVFoundation
import Testing
import GeoKernel
@testable import GeoSketch

@MainActor
@Suite struct SpaceMotionTests {
    private func editor(_ script: String) throws -> SpaceEditorModel {
        let b = try ConstructionScript.parseSpace(script)
        let e = SpaceEditorModel(document: SketchDocument.space(b.scenes))
        e.settings = SettingsStore(defaults: scratchDefaults(), live: false)
        e.viewSize = CGSize(width: 400, height: 300)
        return e
    }
    private let cube = """
    O = point3(0, 0, 0)
    c = cube(O, 2)
    A = vertex3(c, 0)
    B = vertex3(c, 1)
    s = segment3(A, B)
    M = onLine3(s, 0.25)
    """

    @Test func phases() throws {
        let e = try editor(cube)
        let m = e.scene.objects.first { $0.name == "M" }!
        e.addTrack(nil); e.addTrack(m.id)
        #expect(e.tracks.count == 2 && e.movable.isEmpty)
        e.editTrack(e.tracks[1]) { $0.seconds = 2; $0.mode = .bounce }
        let s = e.scene, g = e.geometry
        func t(_ time: Double) -> Double { if case .pointOnLine(_, let t)? = s.moved(to: time, g).objects.first(where: { $0.id == m.id })?.definition { return t }; return -1 }
        #expect(abs(t(0) - 0.25) < 1e-9 && abs(t(1) - 0.75) < 1e-9 && abs(t(2) - 0.75) < 1e-9 && abs(t(4) - 0.25) < 1e-9)
        #expect(s.moved(to: 0, g).view == s.view)
        #expect(s.moved(to: 8, g).view == s.view)          // 整圈转回来还是斜二测
        #expect(abs(s.moved(to: 2, g).view.yaw - (s.view.yaw + 90)) < 1e-9)
        #expect(s.motionLength == 8)
        // 存盘再读回来
        let copy = try JSONDecoder().decode(SpaceScene.self, from: JSONEncoder().encode(s))
        #expect(copy == s)
    }

    @Test func sceneOrder() throws {
        let e = try editor(cube)
        let first = e.scene.id
        e.addScene(); e.addScene()
        e.moveScene(0, to: 2)
        #expect(e.board.scenes[2].id == first && e.currentSceneIndex == 1)
    }

    /// 场景改了，二维画板里的图跟着变：原点在画板上的位置、比例不变；转视角不影响它
    @Test func figureFollows() throws {
        let e = try editor(cube)
        let spec = try #require(SpaceFigure.spec(e, at: Vec2(1, 2)))
        var s = Sketch()
        let id = s.add(.image(spec))
        let flat = EditorModel(document: SketchDocument(sketch: s))
        func now() -> ImageSpec { if case .image(let i)? = flat.sketch[id]?.definition { return i }; return spec }
        func send() -> Bool { flat.follow(e.board.scenes.map { SpaceFigure.portable($0, size: e.viewSize) }) }
        #expect(!send())
        e.rotate(dx: 40, dy: 10); e.pan(byScreen: CGSize(width: 30, height: 9)); e.zoom(by: 1.7)
        #expect(!send())
        func origin(_ i: ImageSpec) -> Vec2 {
            let b = SpaceFigure.box(i.space!)!, u = i.width / b.width
            var v = i.space!.view; v.scale = 1
            let o = v.project(.zero, in: .zero).point
            return i.center + (Vec2(o.x, o.y) - Vec2(b.midX, b.midY)) * u
        }
        let before = origin(now())
        e.perform("加点") { $0.objects.append(SpaceObject(name: "Z", definition: .point(x: "0", y: "0", z: "9"))) }
        #expect(send())
        #expect(origin(now()).distance(to: before) < 1e-6)
        #expect(now().height > spec.height * 1.5 && now().space?.view.preset == spec.space?.view.preset)
        flat.setSpaceFollow(id, .all)
        #expect(send() && now().space?.view.preset == nil)
        flat.setSpaceFollow(id, nil)
        e.perform("删") { $0.objects.removeLast() }
        #expect(!send())
        // 旧文件里不跟随的图：打开以后开始跟随，编号换新的
        let opened = try #require(flat.sceneToEdit(id))
        #expect(opened.id != e.scene.id && now().follow == .figure && now().space?.id == opened.id)
    }

    @Test func solidToSpace() throws {
        var s = Sketch()
        let id = s.add(.solid(SolidSpec(kind: .cuboid)))
        let a = s.add(.solidVertex(solid: id, index: 0)), b = s.add(.solidVertex(solid: id, index: 5)), c = s.add(.solidVertex(solid: id, index: 2))
        let e = s.add(.solidEdgePoint(solid: id, i: 0, j: 1, t: 0.5))
        s.add(.lineThrough(a: e, b: c, kind: .segment)); s.add(.section(a: a, b: b, c: c))
        let scene = try #require(SpaceScene.from(id, in: s, view: SpaceEditorModel.defaultView))
        let g = SpaceSolver.solve(scene)
        let solid = try #require(scene.objects.first { $0.definition.kind == .solid })
        guard case .solid(let m)? = g[solid.id] else { Issue.record("没有立体"); return }
        #expect(abs(m.volume - 36) < 1e-9)
        #expect(scene.objects.contains { if case .segment = $0.definition, !$0.hidden, case .line? = g[$0.id] { return true }; return false })
        #expect(scene.objects.contains { if case .section = $0.definition, case .polygon(let p)? = g[$0.id] { return p.count >= 3 }; return false })
    }

    @Test func recordsClip() async throws {
        let e = try editor(cube)
        e.addTrack(nil)
        e.editTrack(e.tracks[0]) { $0.seconds = 0.5 }
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        var o = AnimationRecorder.Options()
        o.scale = 1; o.gif = true; o.fps = 20
        let gif = dir.appendingPathComponent("a.gif"), mp4 = dir.appendingPathComponent("a.mp4")
        let r = try await AnimationRecorder.record(SpaceClip(e), to: gif, options: o)
        #expect(r.frames == 10)
        let d = GIFTests.decode(try Data(contentsOf: gif))
        #expect(d.frames.count == 10 && d.size == (400, 300) && d.frames[0] != d.frames[5])
        o.gif = false; o.fps = 30
        let v = try await AnimationRecorder.record(SpaceClip(e), to: mp4, options: o)
        #expect(v.frames == 15)
        #expect(try await abs(AVURLAsset(url: mp4).load(.duration).seconds - 0.5) < 0.05)
    }

    @Test func playAndUndo() throws {
        let e = try editor(cube)
        let undo = UndoManager(); undo.groupsByEvent = false
        e.undoManager = undo
        let m = e.scene.objects.first { $0.name == "M" }!
        undo.beginUndoGrouping(); e.addTrack(m.id); undo.endUndoGrouping()
        e.playMotion()
        #expect(e.isPlaying)
        e.playing!.last = Date(timeIntervalSinceNow: -0.05)
        RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.15))
        let moved = e.object(m.id)?.definition
        #expect(moved != m.definition)
        undo.beginUndoGrouping(); e.stopMotion(); undo.endUndoGrouping()
        #expect(!e.isPlaying && e.object(m.id)?.definition == moved)
        undo.undo()
        #expect(e.object(m.id)?.definition == m.definition)
    }
}
