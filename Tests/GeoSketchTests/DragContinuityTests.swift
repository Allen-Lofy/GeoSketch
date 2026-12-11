import Foundation
import Testing
import GeoKernel
@testable import GeoSketch

/// 拖动时交点、切线的记忆：松手后也保留
@MainActor struct DragContinuityTests {
    private func drag(_ e: EditorModel, _ path: [(Double, Double)]) {
        e.mouseDown(at: e.point(path[0].0, path[0].1), clickCount: 1, shift: false, panning: false)
        for (x, y) in path.dropFirst() { e.mouseDragged(to: e.point(x, y)) }
        e.mouseUp(at: e.point(path.last!.0, path.last!.1))
    }

    /// 点正好落在圆上那一刻只有一条切线，给哪一条取决于对象的随机编号，所以多试几次
    @Test(arguments: [-1.5, -0.8, 0, 0.8, 1.5]) func tangentsKeepTheirSidesWhenReleasedInsideTheCircle(_ exitY: Double) throws {
        let e = try makeEditor("""
        O = (0, 0)
        c = circleRadius(O, "2")
        P = (5, 0)
        a = tangent(c, P, 0)
        b = tangent(c, P, 1)
        """)
        e.settings.value.snapAlign = false
        let up = e.geometry[e.id("a")]!.asLine!.p.y > 0 ? "a" : "b"
        let down = up == "a" ? "b" : "a"
        // 拖进圆里松手（经过正好在圆上的位置），再从圆里拖到对面
        drag(e, [5, 4, 3, 2.5, 2.05, 2, 1.5, 1].map { ($0, 0) })
        #expect(e.geometry[e.id(up)]?.asLine == nil)
        // 从圆里出来的路线有高有低
        drag(e, [1, 0, -0.5, -1, -1.5, -2, -2.5, -3, -4, -5].map { x in (x, x < 0 ? exitY * min(1, -x / 3) : 0) })
        #expect(e.geometry[e.id(up)]?.asLine.map { $0.p.y > 0 } == true)
        #expect(e.geometry[e.id(down)]?.asLine.map { $0.p.y < 0 } == true)
    }
}

/// 打开 GeoGebra 文件后：有东西在画面外就缩放到全部看得见（有坐标轴时也要判断）
@MainActor struct FitIfOffscreenTests {
    @Test func slidersAboveTheScreenTriggerAFit() throws {
        let e = try makeEditor("""
        ax = axes()
        f = function("x^2")
        a = slider(1, 0.5, 1.5, 0.1, -9, 9.5)
        """)
        _ = e.document.sketch.ensureAxisLines()
        let before = e.sketch.view
        e.zoomToFitIfOffscreen()
        #expect(e.sketch.view != before)   // 滑块在画面上方外面：缩放了
        let after = e.sketch.view
        e.zoomToFitIfOffscreen()
        #expect(e.sketch.view == after)    // 都看得见以后不再变
    }
}
