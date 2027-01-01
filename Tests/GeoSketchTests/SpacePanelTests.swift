import Combine
import Foundation
import Testing
import GeoKernel
@testable import GeoSketch

/// 转动视角、缩放、平移、拖点和鼠标划过时只重画画布，停下或松手才刷新面板
@MainActor @Suite struct SpacePanelTests {
    private func editor() -> SpaceEditorModel {
        let e = SpaceEditorModel(document: SketchDocument())
        e.viewSize = CGSize(width: 1000, height: 800)
        return e
    }

    @Test("连续转动视角 20 次时面板刷新 0 次、画布不少于 20 次，停下 0.3 秒后刷新")
    func rotateThrottlesPanels() async throws {
        let e = editor()
        var panels = 0, canvas = 0, status = 0
        let subs = [
            e.objectWillChange.sink { _ in panels += 1 },
            e.canvasChanged.sink { _ in canvas += 1 },
            e.status.objectWillChange.sink { _ in status += 1 },
        ]
        defer { subs.forEach { $0.cancel() } }

        for _ in 1...20 { e.rotate(dx: 4, dy: 2) }
        #expect(panels == 0)
        #expect(canvas >= 20)
        #expect(status >= 20)

        try await Task.sleep(for: .milliseconds(300))
        #expect(panels > 0)
    }

    @Test("连续缩放 20 次时面板刷新 0 次、画布不少于 20 次，停下 0.3 秒后刷新")
    func zoomThrottlesPanels() async throws {
        let e = editor()
        var panels = 0, canvas = 0, status = 0
        let subs = [
            e.objectWillChange.sink { _ in panels += 1 },
            e.canvasChanged.sink { _ in canvas += 1 },
            e.status.objectWillChange.sink { _ in status += 1 },
        ]
        defer { subs.forEach { $0.cancel() } }

        let center = CGPoint(x: 500, y: 400)
        for _ in 1...20 { e.scroll(deltaY: 5, at: center) }
        #expect(panels == 0)
        #expect(canvas >= 20)
        #expect(status >= 20)

        try await Task.sleep(for: .milliseconds(300))
        #expect(panels > 0)
    }

    @Test("连续平移 20 次时面板刷新 0 次、画布不少于 20 次，停下 0.3 秒后刷新")
    func panThrottlesPanels() async throws {
        let e = editor()
        var panels = 0, canvas = 0, status = 0
        let subs = [
            e.objectWillChange.sink { _ in panels += 1 },
            e.canvasChanged.sink { _ in canvas += 1 },
            e.status.objectWillChange.sink { _ in status += 1 },
        ]
        defer { subs.forEach { $0.cancel() } }

        for _ in 1...20 { e.pan(byScreen: CGSize(width: 4, height: 3)) }
        #expect(panels == 0)
        #expect(canvas >= 20)
        #expect(status >= 20)

        try await Task.sleep(for: .milliseconds(300))
        #expect(panels > 0)
    }

    @Test("鼠标划过对象时面板刷新 0 次，只重画画布")
    func hoverDoesNotRebuildPanels() {
        let e = editor()
        let id = e.create(.point(x: "0", y: "0", z: "0"), action: "新建点")
        let p = e.view.project(.zero, in: e.viewSize).point
        var panels = 0, canvas = 0
        let subs = [
            e.objectWillChange.sink { _ in panels += 1 },
            e.canvasChanged.sink { _ in canvas += 1 },
        ]
        defer { subs.forEach { $0.cancel() } }

        e.mouseMoved(to: p)
        #expect(e.hover == id)
        #expect(panels == 0)
        #expect(canvas > 0)

        canvas = 0
        e.mouseMoved(to: CGPoint(x: 20, y: 20))
        #expect(e.hover == nil)
        #expect(panels == 0)
        #expect(canvas > 0)
    }

    @Test("拖动对象时每帧只重画画布，松手后马上刷新面板")
    func dragObjectRefreshesOnMouseUp() {
        let e = editor()
        let id = e.create(.point(x: "0", y: "0", z: "0"), action: "新建点")
        e.selection = []
        let start = e.view.project(.zero, in: e.viewSize).point
        var panels = 0, canvas = 0
        let subs = [
            e.objectWillChange.sink { _ in panels += 1 },
            e.canvasChanged.sink { _ in canvas += 1 },
        ]
        defer { subs.forEach { $0.cancel() } }

        // 按下选中时不重建面板
        e.mouseDown(at: start)
        #expect(e.selection == [id])
        #expect(panels == 0)

        canvas = 0
        for i in 1...20 { e.mouseDragged(to: CGPoint(x: start.x + CGFloat(i * 4), y: start.y + CGFloat(i * 2))) }
        #expect(panels == 0)
        #expect(canvas >= 20)

        e.mouseUp(at: CGPoint(x: start.x + 80, y: start.y + 40))
        #expect(panels > 0)
    }

    @Test("鼠标拖动旋转后松手马上刷新面板")
    func dragRotateRefreshesOnMouseUp() {
        let e = editor()
        var panels = 0, canvas = 0
        let subs = [
            e.objectWillChange.sink { _ in panels += 1 },
            e.canvasChanged.sink { _ in canvas += 1 },
        ]
        defer { subs.forEach { $0.cancel() } }

        let start = CGPoint(x: 40, y: 40)
        e.mouseDown(at: start)
        for i in 1...20 { e.mouseDragged(to: CGPoint(x: start.x + CGFloat(i * 5), y: start.y + CGFloat(i * 2))) }
        #expect(panels == 0)
        #expect(canvas >= 20)

        e.mouseUp(at: CGPoint(x: start.x + 100, y: start.y + 40))
        #expect(panels > 0)
    }

    @Test("按着鼠标时改 selection、pending 不刷新面板，没按着鼠标时马上刷新")
    func selectionAndPendingWaitForMouseUp() {
        let e = editor()
        let a = e.create(.point(x: "0", y: "0", z: "0"), action: "新建点")
        let b = e.create(.point(x: "1", y: "0", z: "0"), action: "新建点")
        var panels = 0, canvas = 0
        let subs = [
            e.objectWillChange.sink { _ in panels += 1 },
            e.canvasChanged.sink { _ in canvas += 1 },
        ]
        defer { subs.forEach { $0.cancel() } }

        // 没按着鼠标：马上刷新面板
        e.selection = [a]
        #expect(panels == 1)
        panels = 0
        e.pending = [a]
        #expect(panels == 1)

        // 按着鼠标：先只重画画布，松手再刷新
        panels = 0; canvas = 0
        e.mouseDown(at: CGPoint(x: 40, y: 40))
        e.selection = [b]
        e.pending = [a, b]
        #expect(panels == 0)
        #expect(canvas >= 2)

        e.mouseUp(at: CGPoint(x: 40, y: 40))
        #expect(panels > 0)
    }

    @Test("面板里改对象的数值、撤销时马上刷新面板")
    func inspectorEditAndUndoRefreshImmediately() {
        let e = editor()
        let undo = UndoManager()
        e.undoManager = undo
        let id = e.create(.point(x: "0", y: "0", z: "0"), action: "新建点")
        var panels = 0
        let sub = e.objectWillChange.sink { _ in panels += 1 }
        defer { sub.cancel() }

        #expect(e.setPointCoordinates(id, x: "2", y: "3", z: "4"))
        #expect(panels > 0)

        panels = 0
        undo.undo()
        #expect(panels > 0)

        panels = 0
        var v = e.view
        v.yaw = 45
        e.setView(v)
        #expect(panels > 0)
    }

    @Test("SpaceContentView 按文档引用判断相等")
    func contentViewEquatable() {
        let d1 = SketchDocument.fresh3D()
        let d2 = SketchDocument.fresh3D()
        #expect(SpaceContentView(document: d1) == SpaceContentView(document: d1))
        #expect(SpaceContentView(document: d1) != SpaceContentView(document: d2))
    }
}
