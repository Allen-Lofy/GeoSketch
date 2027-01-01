import Combine
import Foundation
import Testing
import GeoKernel
@testable import GeoSketch

/// 重建一次面板要几十毫秒：缩放、平移、拖动、鼠标划过时只重画画布，停下或松手才刷新面板
@MainActor @Suite struct PanelRefreshTests {
    @MainActor private final class Counts {
        var panels = 0, canvas = 0, status = 0
        private var subs = Set<AnyCancellable>()
        init(_ e: EditorModel) {
            e.objectWillChange.sink { [unowned self] _ in panels += 1 }.store(in: &subs)
            e.canvasChanged.sink { [unowned self] _ in canvas += 1 }.store(in: &subs)
            e.status.objectWillChange.sink { [unowned self] _ in status += 1 }.store(in: &subs)
        }
        func reset() { panels = 0; canvas = 0; status = 0 }
    }
    private func circle() throws -> EditorModel {
        let e = try makeEditor("O = (0,0)\nP = (2,0)\nc = circle(O,P)\nA = pointOnCircle(c, 1.5)\nB = (-3,-1)")
        e.selection = [e.id("c")]
        return e
    }
    private func settle() async throws { try await Task.sleep(for: .milliseconds(400)) }

    @Test func zoomAndPan() async throws {
        let e = try circle(), n = Counts(e), solved = e.document.content, before = e.geometry
        for i in 0..<20 { e.zoom(by: 1.03, around: CGPoint(x: 100 + i, y: 100)); e.pan(byScreen: CGSize(width: 2, height: 1)) }
        #expect(n.panels == 0 && n.canvas == 40 && n.status >= 40)   // 状态栏的百分比马上跟着变
        #expect(e.document.content == solved && e.geometry == before)   // 图形不用重算
        try await settle()
        #expect(n.panels == 1)
        // 图形改了照常重算，马上刷新面板
        n.reset()
        e.edit([e.id("P")], action: "移动") { $0.definition = .freePoint(x: 3, y: 0) }
        #expect(n.panels > 0 && e.geometry[e.id("c")]?.asCircle?.1 == 3)
    }

    @Test func hoverOnlyRedraws() throws {
        let e = try circle(), n = Counts(e), at = e.viewport.toScreen(Vec2(-3, -1))
        for _ in 0..<5 { e.mouseMoved(to: at); #expect(e.hover == e.id("B")); e.mouseMoved(to: CGPoint(x: 5, y: 5)); #expect(e.hover == nil) }
        #expect(n.panels == 0 && n.canvas >= 10)
    }

    /// 按下只重画画布，松手刷新一次；一直按着不动，过一会儿也刷新
    @Test func pressAndDrag() async throws {
        let e = try circle(), n = Counts(e), at = e.viewport.toScreen(Vec2(-3, -1))
        e.mouseDown(at: at, clickCount: 1, shift: true, panning: false)
        #expect(e.selection.count == 2 && n.panels == 0 && n.canvas > 0)
        e.mouseUp(at: at)
        #expect(n.panels > 0)
        n.reset()
        e.mouseDown(at: at, clickCount: 1, shift: false, panning: false)
        for i in 1...20 { e.mouseDragged(to: CGPoint(x: at.x + CGFloat(i), y: at.y)) }
        #expect(n.panels == 0 && n.canvas >= 20)
        try await settle()
        #expect(n.panels > 0)
        n.reset()
        e.mouseUp(at: CGPoint(x: at.x + 20, y: at.y))
        #expect(n.panels > 0)
        #expect(e.geometry[e.id("B")]!.asPoint!.x > -3)
    }

    @Test func arrowKeysAndRotation() async throws {
        let e = try circle(), n = Counts(e)
        e.selection = [e.id("B")]; n.reset()
        for _ in 0..<20 { e.nudge(by: CGSize(width: 1, height: 0)) }
        #expect(n.panels == 0 && n.canvas >= 20)
        #expect(abs(e.geometry[e.id("B")]!.asPoint!.x - (-3 + 20 / e.sketch.view.scale)) < 1e-9)
        try await settle()
        #expect(n.panels == 1)
    }
}
