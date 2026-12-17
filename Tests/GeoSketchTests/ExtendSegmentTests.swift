import Foundation
import Testing
import GeoKernel
@testable import GeoSketch

/// 选中线段后按住 ⌘（Windows 上 Ctrl）拖端点：拖出延长线
@MainActor struct ExtendSegmentTests {
    private func extend(_ e: EditorModel, _ path: [(Double, Double)], command: Bool = true) {
        e.mouseDown(at: e.point(path[0].0, path[0].1), clickCount: 1, shift: false, command: command, panning: false)
        for (x, y) in path.dropFirst() { e.mouseDragged(to: e.point(x, y)) }
        e.undoManager?.beginUndoGrouping()
        e.mouseUp(at: e.point(path.last!.0, path.last!.1))
        e.undoManager?.endUndoGrouping()
    }
    private func editor() throws -> EditorModel {
        let e = try makeEditor("""
        A = (0, 0)
        B = (2, 0)
        s = segment(A, B)
        """)
        e.settings.value.snapAlign = false
        e.selection = [e.id("s")]
        return e
    }

    @Test func dragsOutAnExtension() throws {
        let e = try editor()
        let u = UndoManager(); u.groupsByEvent = false
        e.undoManager = u
        let before = e.sketch.objects.count
        extend(e, [(2, 0), (2.5, 0.3), (3.5, 0.2), (5, 0.4)])
        #expect(e.sketch.objects.count == before + 3)   // 射线（隐藏）、点、延长部分
        let c = try #require(e.selection.first)
        let p = try #require(e.geometry[c]?.asPoint)
        #expect(abs(p.x - 5) < 1e-9 && abs(p.y) < 1e-9)   // 在直线 AB 上，按鼠标的投影
        let ext = try #require(e.sketch.objects.first { if case .lineThrough(e.id("B"), c, .segment) = $0.definition { return true }; return false })
        #expect(ext.style.dash == .dashed)
        #expect(e.sketch.objects.contains { if case .lineThrough(e.id("A"), e.id("B"), .ray) = $0.definition { return $0.hidden }; return false })
        // 原来的点、线段都没动
        #expect(e.geometry[e.id("B")]?.asPoint == Vec2(2, 0))
        // 一步撤销
        u.undo()
        #expect(e.sketch.objects.count == before)
    }

    @Test func snapsToDoubleLength() throws {
        let e = try editor()
        extend(e, [(2, 0), (3, 0.1), (4.03, 0.05)])
        let p = try #require(e.selection.first.flatMap { e.geometry[$0]?.asPoint })
        #expect(abs(p.x - 4) < 1e-9)   // BC = AB
    }

    @Test func extendsFromTheOtherEnd() throws {
        let e = try editor()
        extend(e, [(0, 0), (-1, 0.2), (-1.5, 0)])
        let p = try #require(e.selection.first.flatMap { e.geometry[$0]?.asPoint })
        #expect(abs(p.x + 1.5) < 1e-9 && abs(p.y) < 1e-9)
    }

    @Test func draggingInwardMakesNothing() throws {
        let e = try editor()
        let before = e.sketch
        extend(e, [(2, 0), (3, 0), (1.5, 0)])   // 拖出去又收回来
        #expect(e.sketch == before)
    }

    @Test func withoutSelectedSegmentCommandStillMultiSelects() throws {
        let e = try editor()
        e.selection = []
        let before = e.sketch.objects.count
        extend(e, [(2, 0), (2, 0)])
        #expect(e.sketch.objects.count == before)
        #expect(e.selection == [e.id("B")])
    }

    @Test func worksWithoutSelectingFirst() throws {
        let e = try editor()
        e.selection = []
        let before = e.sketch.objects.count
        extend(e, [(2, 0), (2.3, 0.05), (3, 0.1), (3.5, 0)])
        #expect(e.sketch.objects.count == before + 3)
        let p = try #require(e.selection.first.flatMap { e.geometry[$0]?.asPoint })
        #expect(abs(p.x - 3.5) < 1e-9 && abs(p.y) < 1e-9)
        #expect(e.geometry[e.id("B")]?.asPoint == Vec2(2, 0))          // B 没被拖走
    }

    @Test func picksTheSegmentAlongTheDrag() throws {
        // 三角形的顶点 B 连着 AB、BC 两条边：往哪条边的延长方向拖就延长哪条
        let e = try makeEditor("""
            A = (0, 0)
            B = (2, 0)
            C = (2, 2)
            s = segment(A, B)
            t = segment(C, B)
            """)
        e.settings.value.snapAlign = false
        extend(e, [(2, 0), (2.05, -0.3), (2.0, -1.2)])                  // 往下：CB 的延长线
        let p = try #require(e.selection.first.flatMap { e.geometry[$0]?.asPoint })
        #expect(abs(p.x - 2) < 1e-9 && abs(p.y + 1.2) < 1e-9)
    }

    @Test func sidewaysCommandDragIsNotAnExtension() throws {
        let e = try editor()
        e.selection = []
        let before = e.sketch.objects.count
        extend(e, [(2, 0), (2, 0.5), (2, 1)])                            // 垂直于线段拖：不是延长
        #expect(e.sketch.objects.count == before)
    }

    @Test func extensionLineStyleSetting() throws {
        let e = try editor()
        e.settings.value.extensionDash = .solid
        defer { e.settings.value.extensionDash = .dashed }
        extend(e, [(2, 0), (3, 0.1), (3.5, 0)])
        let c = try #require(e.selection.first)
        let ext = try #require(e.sketch.objects.first { if case .lineThrough(e.id("B"), c, .segment) = $0.definition { return true }; return false })
        #expect(ext.style.dash == .solid)
        #expect(AppSettings(merging: ["extensionDash": "dotted"]).extensionDash == .dotted)
    }
}
