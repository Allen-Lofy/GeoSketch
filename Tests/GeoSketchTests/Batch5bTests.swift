import AppKit
import Testing
import GeoKernel
@testable import GeoSketch

@MainActor
@Suite struct StatusMessages {
    @Test func stepBackMessageGoesAway() async throws {
        let e = try makeEditor("A = (0, 0)")
        let u = UndoManager()
        e.undoManager = u
        e.tool = .segment
        e.click(3.3, 2.2)
        e.stepBack()
        #expect(e.status.message == "已退回上一步")
        e.mouseMoved(to: e.point(1, 1))
        e.click(2.2, 1.1)
        #expect(e.status.message == nil && e.hint.contains("第二个"))   // 继续使用工具
        e.stepBack()
        e.tool = .circle
        #expect(e.status.message == nil)                                 // 切换工具
        e.click(2.2, 1.1)
        e.stepBack()
        try await Task.sleep(nanoseconds: UInt64((StatusModel.lifetime + 0.4) * 1e9))
        #expect(e.status.message == nil)                                 // 什么都不做，过一会儿也会回到操作提示
    }
}

@MainActor
@Suite struct TriangleCenterMenu {
    let script = "A = (-3.6, 1.2)\nB = (3.8, 1.7)\nC = (0.5, -1.8)\na = segment(B, C)\nb = segment(A, C)\nc = segment(A, B)\npoly = polygon(A, B, C)\nD = midpoint(A, C)\nd = segment(B, D)"
    func sub(_ e: EditorModel) -> [MenuEntry]? {
        let m = e.contextMenu(at: e.point(3.8, 1.7))
        if case .submenu(let s)? = m.flattened.first(where: { $0.title.hasSuffix("的心") })?.kind { return s }
        return nil
    }
    func fire(_ m: [MenuEntry], _ t: String) { if case .action(let f)? = m.first(where: { $0.title.hasPrefix(t) })?.kind { f() } else { Issue.record("没有 \(t)") } }

    @Test func threePoints() throws {
        let e = try makeEditor(script)
        e.selection = [e.id("A"), e.id("B"), e.id("D")]
        let m = try #require(sub(e))
        let before = e.sketch.objects.count
        fire(m, "四心都标")
        #expect(e.sketch.objects.count == before + 4)                  // 只有四个点，不补边
        #expect(e.names(e.selection) == ["O", "I", "G", "H"])
        let p = ["A", "B", "D"].map { e.geometry[e.id($0)]!.asPoint! }
        #expect(e.geometry[e.id("G")]!.asPoint!.distance(to: (p[0] + p[1] + p[2]) / 3) < 1e-9)
        e.selection = [e.id("A"), e.id("B"), e.id("D")]
        fire(sub(e)!, "外心")
        #expect(e.sketch.objects.count == before + 4 && e.names(e.selection) == ["O"])   // 已有的不重复作
        e.selection = [e.id("B"), e.id("C"), e.id("D")]
        fire(sub(e)!, "重心")
        #expect(e.sketch.objects.count == before + 5 && !e.names(e.selection).contains("G"))   // 名字被占，另取
    }

    @Test func circlesAndUndo() throws {
        let e = try makeEditor(script)
        let u = UndoManager(); u.groupsByEvent = false
        e.undoManager = u
        e.selection = [e.id("A"), e.id("B"), e.id("D")]
        let n = e.sketch.objects.count
        u.beginUndoGrouping(); fire(sub(e)!, "内切圆"); u.endUndoGrouping()
        let (c, r) = e.geometry[e.sketch.objects.last!.id]!.asCircle!
        #expect(c == e.geometry[e.id("I")]!.asPoint! && r > 0)
        u.undo()
        #expect(e.sketch.objects.count == n)
        e.undoManager = nil
        e.selection = [e.id("A"), e.id("B"), e.id("D")]
        fire(sub(e)!, "带辅助线")
        #expect(e.activeSheet != nil)
    }

    @Test func onlyWhenItIsATriangle() throws {
        let e = try makeEditor(script)
        e.selection = [e.id("A"), e.id("D"), e.id("C"), e.id("B")]
        #expect(sub(e) == nil)
        e.selection = [e.id("A"), e.id("D"), e.id("C")]                // 共线
        #expect(e.selectedTriangle == nil)
        e.run(EditorCommand.markCenters)
        #expect(e.status.message!.contains("不共线") && e.sketch.objects.count == 9)
        e.selection = [e.id("poly")]                                   // 三角形本身也行
        e.run(EditorCommand.markCenters)
        #expect(e.sketch.objects.count == 13)
    }

    @Test func circleToolUsesCentroidAsCenterOnly() throws {
        let e = try makeEditor(script)
        e.tool = .circle
        e.modifiers = .command
        let p = ["A", "B", "D"].map { e.geometry[e.id($0)]!.asPoint! }, g = (p[0] + p[1] + p[2]) / 3
        e.mouseMoved(to: e.point(g.x, g.y))
        #expect(e.smart?.hint == "△ABD 的重心")
        e.click(g.x, g.y)
        #expect(e.pending.count == 1 && !e.sketch.objects.contains { $0.kind == .circle })
        e.modifiers = []
        e.click(g.x + 2.1, g.y + 3.3)
        #expect(e.sketch.objects.last!.kind == .circle)
    }

    @Test func footWithControlThroughTheTool() throws {
        let e = try makeEditor(script)
        e.tool = .segment
        e.click(3.8, 1.7)
        let l = e.geometry[e.id("b")]!.asLine!, f = l.point(at: l.parameter(of: Vec2(3.8, 1.7)))
        e.modifiers = .control
        e.mouseMoved(to: e.point(f.x + 0.05, f.y))
        #expect(e.smart?.hint == "到 AC 延长线的垂足")
        e.click(f.x + 0.05, f.y)
        let s = e.geometry[e.sketch.objects.last { $0.kind == .line && !$0.hidden }!.id]!.asLine!
        #expect(abs(s.direction.dot(l.direction)) < 1e-9)
    }
}
