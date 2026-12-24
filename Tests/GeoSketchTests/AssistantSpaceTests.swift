import AppKit
import Testing
import Foundation
import GeoKernel
@testable import GeoSketch

/// AI 助手在三维画板上作图
@MainActor
@Suite struct AssistantSpaceTests {
    private func editor(_ script: String = "", grouped: Bool = true) throws -> SpaceEditorModel {
        let doc = SketchDocument.fresh3D()
        if !script.isEmpty { doc.sketch.space = try ConstructionScript.parseSpace(script) }
        let e = SpaceEditorModel(document: doc)
        e.viewSize = CGSize(width: 800, height: 600)
        e.undoManager = UndoManager()
        e.undoManager?.groupsByEvent = grouped
        return e
    }

    private func step(_ e: SpaceEditorModel, _ body: () throws -> Void) rethrows {
        e.undoManager!.beginUndoGrouping()
        defer { e.undoManager!.endUndoGrouping() }
        try body()
    }

    private static let pyramid = """
    A = point3(0, 0, 0)
    B = point3(2, 0, 0)
    C = point3(2, 2, 0)
    D = point3(0, 2, 0)
    P = point3("x(A)", "y(A)", 2)
    g = polygon3(A, B, C, D) [fill=0, width=0]
    c = pyramidFrom(g, P)
    """

    @Test func drawsThroughTheChatAndUndoesAsOneStep() async throws {
        let store = AIConfigStore(url: FileManager.default.temporaryDirectory.appendingPathComponent("geosketch-ai-\(UUID().uuidString)/AI.json"))
        store.value.entry.key = "k"
        store.value.entry.vision = false
        func call(_ name: String, _ args: [String: Any]) -> [String: Any] {
            ["id": "c\(UUID())", "type": "function", "function": ["name": name, "arguments": String(decoding: try! JSONSerialization.data(withJSONObject: args), as: UTF8.self)]]
        }
        let f = AssistantTests.Fake([.init(calls: [call("canvas_edit", ["set": Self.pyramid])]),
                                     .init(calls: [call("canvas_edit", ["set": "a = segment3(P, C) [color=#d93a33]"]), call("canvas_edit", ["set": "x = segment(A, B)"]),
                                                   call("canvas_measure", ["expressions": ["volume(c)", "dist(P,C)"]])]),
                                     .init(text: "画好了")])
        let e = try editor(grouped: false)
        let a = Assistant(store: store, mcp: nil) { m, t, _ in await f.next(m, t) }
        a.draft = "PA 垂直底面的四棱锥"
        e.undoManager!.beginUndoGrouping()
        a.send(e)
        for _ in 0..<12000 where a.busy { try await Task.sleep(nanoseconds: 5_000_000) }
        try #require(!a.busy)
        e.undoManager!.endUndoGrouping()
        #expect(e.scene.objects.map(\.name) == ["A", "B", "C", "D", "P", "g", "c", "a"])
        #expect(f.tools.contains("canvas_motion") && f.tools.contains("canvas_record") && !f.tools.contains("canvas_look"))
        let system = try #require(f.seen[0].first?["content"] as? String), asked = try #require(f.seen[0].last?["content"] as? String)
        #expect(system.contains("pyramidFrom") && !system.contains("triangleCenter"))      // 只给三维的说明
        #expect(asked.contains("[当前画板] 三维") && asked.contains("空的") && asked.contains("view(") && !asked.contains("scene("))
        let results = f.seen.last!.filter { $0["role"] as? String == "tool" }.compactMap { $0["content"] as? String }
        #expect(results.count == 4 && results[2].hasPrefix("失败："))
        #expect(results[3].contains("volume(c) = ") && results[3].contains("8/3") || results[3].contains("2.66"))
        let item = try #require(a.items.last)
        #expect(a.canUndo(item, e))
        // 转视角不影响撤销，撤销也不改视角
        e.rotate(dx: 20, dy: 0)
        let view = e.view
        #expect(a.canUndo(item, e))
        a.undo(item, e)
        #expect(e.scene.objects.isEmpty && e.view == view)
        #expect(!a.canUndo(item, e))
    }

    @Test func fitsNewFiguresButKeepsTheUsersView() throws {
        let e = try editor(), a = AssistantSpace(e)
        _ = a.begin("画大一点")
        #expect(a.execute("canvas_edit", ["set": Self.pyramid.replacingOccurrences(of: "2", with: "9")])?.failed == false)
        a.end()
        let r = try #require(SpaceExportCore.contentRect(e.plan, size: e.viewSize))
        #expect(CGRect(origin: .zero, size: e.viewSize).contains(r))
        #expect(e.view.preset == .oblique)
        // 已有的图：看得全就不动视角
        let view = e.view
        _ = a.begin("连线")
        _ = a.execute("canvas_edit", ["set": "s = segment3(A, C)"])
        a.end()
        #expect(e.view == view)
        // 写了 view 就换角度，不算一步撤销
        let can = e.undoManager!.canUndo
        _ = a.begin("换个角度")
        #expect(a.execute("canvas_edit", ["set": "view(yaw=35, pitch=20)"])?.failed == false)
        #expect(!a.end())
        #expect(e.view.yaw == 35 && e.view.pitch == 20 && e.undoManager!.canUndo == can)
    }

    @Test func userEditInBetweenIsItsOwnUndoStep() throws {
        let e = try editor(grouped: false), a = AssistantSpace(e)
        _ = a.begin("画")
        step(e) { _ = a.execute("canvas_edit", ["set": "A = point3(0,0,0)"]) }
        step(e) { e.perform("用户改") { $0.objects[0].hidden = true } }
        step(e) { _ = a.execute("canvas_edit", ["set": "B = point3(1,0,0)"]) }
        step(e) { _ = a.execute("canvas_edit", ["set": "C = point3(1,1,0)"]) }
        a.end()
        e.undoManager!.undo()      // C 和 B 是一步（C 的那组是空的）
        if e.scene.objects.count == 3 { e.undoManager!.undo() }
        #expect(e.scene.objects.map(\.name) == ["A"] && e.scene.objects[0].hidden)
        e.undoManager!.undo()
        #expect(!e.scene.objects[0].hidden)
        e.undoManager!.undo()
        #expect(e.scene.objects.isEmpty)
    }

    /// 只改提问时的那个场景，中途切走也不会画到别处
    @Test func staysInItsScene() throws {
        let e = try editor(), a = AssistantSpace(e)
        e.addScene(name: "另一个")
        e.selectScene(0)
        _ = a.begin("画")
        e.selectScene(1)
        let view = e.view
        #expect(a.execute("canvas_edit", ["set": "c = cube(none, 2)"])?.failed == false)
        #expect(e.board.scenes[0].objects.count == 1 && e.board.scenes[1].objects.isEmpty && e.view == view)
        e.deleteScene(0)
        #expect(a.execute("canvas_edit", ["set": "d = cube(none, 2)"])?.failed == true)
        #expect(e.scene.objects.isEmpty)
        #expect(!a.end())
        #expect(a.execute("canvas_edit", ["set": "scene(\"x\")\nc = cube(none, 2)"])?.failed == true)
    }

    @Test func motionPictureAndSelection() throws {
        let e = try editor("scene(\"图\")\na = slider(1, 0, 3, 0.1)\nc = cube(none, 2)\nA = vertex3(c, 0)"), a = AssistantSpace(e)
        _ = a.begin("动起来")
        #expect(a.execute("canvas_motion", ["objects": [["name": "视角", "seconds": 5], ["name": "a"]]])?.failed == false)
        #expect(e.scene.motion.count == 2 && e.showMotion && e.tracks.first?.seconds == 5)
        #expect(a.execute("canvas_motion", ["objects": [["name": "A"]]])?.failed == true)      // 顶点不能动
        #expect(a.end())
        #expect(a.execute("canvas_select", ["names": ["c"]])?.failed == false && e.selectedNames == ["c"])
        let png = try #require(a.execute("canvas_look", [:])?.png), rep = try #require(NSBitmapImageRep(data: png))
        #expect(rep.pixelsWide > 100 && rep.colorAt(x: 1, y: 1)?.alphaComponent == 1)      // 白底，不透明
        #expect(a.execute("canvas_edit", ["set": "P = point3(0,0,0)\nl = line3(P, A)\nm = line3(P, A)\nX = intersectLines(l, m)"])?.text.contains("作不出来：X") == true)
    }

    /// 提示词里的例子都能画
    @Test func examplesInTheGuideWork() throws {
        let e = try editor(), a = AssistantSpace(e)
        _ = a.begin("画")
        let r = try #require(a.execute("canvas_edit", ["set": """
        axes3(show=false, grid=false)
        \(Self.pyramid)
        s = section3(c, q) [color=#d93a33, fill=0.2]
        q = plane(B, C, M) [hidden]
        M = midpoint3(P, D)
        k = angleMark3(p1, p2) [label="{{angle3(k)}}°", autoLabel=true]
        p1 = plane(P, C, D) [hidden]
        p2 = plane(A, C, D) [hidden]
        d = prismFrom(g, 2)
        A_1 = vertex3(d, 4)
        """]))
        #expect(!r.failed && !r.text.contains("作不出来"), "\(r.text)")
        let ctx = EvalContext.of(e.scene, geometry: e.geometry)
        #expect(abs(try ExprParser.parse("angle3(p1,p2)").evaluate(ctx) - 45) < 1e-6)
        #expect(e.geometry[e.scene.objects.first { $0.name == "A_1" }!.id]?.asPoint == Vec3(0, 0, 2))
        #expect(!e.scene.axes.showAxes)
        #expect(AssistantSpace.instructions(others: "", custom: "用英文回答").contains("只能用三维的构造"))
    }
}
