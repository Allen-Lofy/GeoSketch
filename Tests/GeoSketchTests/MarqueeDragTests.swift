import Combine
import Foundation
import Testing
import GeoKernel
@testable import GeoSketch

/// 拖框选时只重画画布，面板松手后才刷新（每次移动都重建界面会让选框一顿一顿的）
@MainActor struct MarqueeDragTests {
    @Test func panelsWaitForMouseUp() throws {
        let e = try makeEditor("A = (0,0)\nB = (1,1)\nC = (2,0)\ns = segment(A,B)")
        var panels = 0, canvas = 0
        let subs = [e.objectWillChange.sink { _ in panels += 1 }, e.canvasChanged.sink { _ in canvas += 1 }]
        defer { subs.forEach { $0.cancel() } }
        e.mouseDown(at: CGPoint(x: 2, y: 2), clickCount: 1, shift: false, panning: false)
        panels = 0; canvas = 0
        for i in 1...20 { e.mouseDragged(to: CGPoint(x: 2 + i * 39, y: 2 + i * 29)) }
        #expect(panels == 0)
        #expect(canvas == 20)
        #expect(e.selection == Set(e.sketch.objects.map(\.id)))   // 选中的随框实时变
        e.mouseUp(at: CGPoint(x: 782, y: 582))
        #expect(panels > 0 && e.marquee == nil)
        #expect(e.selection.count == e.sketch.objects.count)
        panels = 0
        e.selection = []
        #expect(panels == 1)
    }
}
