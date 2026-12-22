import Foundation
import Testing
import GeoKernel
@testable import GeoSketch

/// 选中线段后按住 ⌘（Windows 上 Ctrl）拖端点：端点本身移动（往外延长、往里缩短）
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

    @Test func dragsTheEndpointOut() throws {
        let e = try editor()
        let u = UndoManager(); u.groupsByEvent = false
        e.undoManager = u
        let before = e.sketch.objects.count
        extend(e, [(2, 0), (2.5, 0.3), (3.5, 0.2), (5, 0.4)])
        #expect(e.sketch.objects.count == before)   // 端点本身移动，不新建点和线段
        let p = try #require(e.geometry[e.id("B")]?.asPoint)
        #expect(abs(p.x - 5) < 1e-9 && abs(p.y) < 1e-9)   // 在直线 AB 上，按鼠标的投影
        #expect(e.geometry[e.id("A")]?.asPoint == Vec2(0, 0))
        // 一步撤销
        u.undo()
        #expect(e.geometry[e.id("B")]?.asPoint == Vec2(2, 0))
    }

    @Test func snapsToDoubleLength() throws {
        let e = try editor()
        extend(e, [(2, 0), (3, 0.1), (4.03, 0.05)])
        let p = try #require(e.geometry[e.id("B")]?.asPoint)
        #expect(abs(p.x - 4) < 1e-9)   // 长度加倍
    }

    @Test func extendsFromTheOtherEnd() throws {
        let e = try editor()
        extend(e, [(0, 0), (-1, 0.2), (-1.5, 0)])
        let p = try #require(e.geometry[e.id("A")]?.asPoint)
        #expect(abs(p.x + 1.5) < 1e-9 && abs(p.y) < 1e-9)
    }

    @Test func draggingInwardShortens() throws {
        let e = try editor()
        extend(e, [(2, 0), (1.7, 0), (1.5, 0)])   // 往里拖：缩短
        let p = try #require(e.geometry[e.id("B")]?.asPoint)
        #expect(abs(p.x - 1.5) < 1e-9 && abs(p.y) < 1e-9)
    }

    @Test func neverCollapsesToAPoint() throws {
        let e = try editor()
        extend(e, [(2, 0), (1, 0), (-3, 0)])   // 拖过另一端：至少留几个像素
        let p = try #require(e.geometry[e.id("B")]?.asPoint)
        #expect(p.x > 0)
    }

    @Test func polygonEdgesAreNotExtended() throws {
        let e = try makeEditor("""
            A = (0, 0)
            B = (2, 0)
            C = (2, 2)
            poly = polygon(A, B, C)
            s = segment(A, B)
            """)
        e.settings.value.snapAlign = false
        e.selection = [e.id("s")]
        e.mouseDown(at: e.point(2, 0), clickCount: 1, shift: false, command: true, panning: false)
        e.mouseDragged(to: e.point(3, 0))
        if case .extend = e.drag { Issue.record("多边形的边不该进入延长") }
        e.mouseUp(at: e.point(3, 0))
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
        #expect(e.sketch.objects.count == before)
        let p = try #require(e.geometry[e.id("B")]?.asPoint)
        #expect(abs(p.x - 3.5) < 1e-9 && abs(p.y) < 1e-9)
    }

    @Test func picksTheSegmentAlongTheDrag() throws {
        // 三角形的顶点 B 连着 AB、BC 两条边：往哪条边的方向拖就改哪条
        let e = try makeEditor("""
            A = (0, 0)
            B = (2, 0)
            C = (2, 2)
            s = segment(A, B)
            t = segment(C, B)
            """)
        e.settings.value.snapAlign = false
        extend(e, [(2, 0), (2.05, -0.3), (2.0, -1.2)])                  // 往下：沿 CB 方向
        let p = try #require(e.geometry[e.id("B")]?.asPoint)
        #expect(abs(p.x - 2) < 1e-9 && abs(p.y + 1.2) < 1e-9)
    }

    @Test func sidewaysCommandDragIsNotAnExtension() throws {
        let e = try editor()
        e.selection = []
        let before = e.sketch.objects.count
        extend(e, [(2, 0), (2, 0.5), (2, 1)])                            // 垂直于线段拖：不是延长
        #expect(e.sketch.objects.count == before)
    }

    @Test func extensionLineStyleSetting() {
        #expect(AppSettings(merging: ["extensionDash": "dotted"]).extensionDash == .dotted)
    }
}
