import AppKit
import Foundation
import Testing
import GeoKernel
@testable import GeoSketch

/// 填充工具：点哪块填哪块
@MainActor struct FillToolTests {
    private func editor() throws -> EditorModel {
        let e = try makeEditor("""
            A = (0, 0)
            B = (1, 0)
            c = circleRadius(A, "1")
            d = circleRadius(B, "1")
            """)
        e.settings.value.snapAlign = false
        e.tool = .fill
        return e
    }
    private func click(_ e: EditorModel, _ x: Double, _ y: Double, shift: Bool = false) {
        e.modifiers = shift ? [.shift] : []
        e.undoManager?.beginUndoGrouping()
        e.mouseDown(at: e.point(x, y), clickCount: 1, shift: shift, panning: false)
        e.mouseUp(at: e.point(x, y))
        e.undoManager?.endUndoGrouping()
        e.modifiers = []
    }
    private func fills(_ e: EditorModel) -> [GeoObject] {
        e.sketch.objects.filter { if case .fillRegion = $0.definition { return true }; return false }
    }
    private func area(_ e: EditorModel, _ o: GeoObject) -> Double? {
        if case .fill(let f)? = e.geometry[o.id] { return f.area }
        return nil
    }
    private let lens = 2 * acos(0.5) - 0.5 * 3.0.squareRoot()

    @Test func previewAndClickFillTheLens() throws {
        let e = try editor()
        e.mouseMoved(to: e.point(0.5, 0))
        #expect(e.fillPreview?.count == 1)
        e.mouseMoved(to: e.point(5, 5))
        #expect(e.fillPreview == nil)   // 外面没有封闭区域
        click(e, 0.5, 0)
        let f = try #require(fills(e).first)
        #expect(abs(area(e, f)! - lens) < 2e-3)
        #expect(e.selection == [f.id] && e.tool == .fill)   // 留在填充工具里
        // 再点同一块：选中它，不重复填
        click(e, 0.5, 0.1)
        #expect(fills(e).count == 1)
    }

    @Test func clickingOutsideMakesNothing() throws {
        let e = try editor()
        click(e, 5, 5)
        #expect(fills(e).isEmpty)
        #expect(e.status.message?.contains("没有封闭的区域") == true)
    }

    @Test func shiftClickAddsAndRemovesPieces() throws {
        let e = try editor()
        click(e, -0.5, 0)
        let id = try #require(fills(e).first?.id)
        click(e, 1.5, 0, shift: true)              // 加上右边的月牙
        #expect(fills(e).count == 1)
        let both = try #require(area(e, e.sketch[id]!))
        #expect(abs(both - 2 * (.pi - lens)) < 4e-3)
        click(e, -0.5, 0.2, shift: true)           // 再点左边那块：去掉
        #expect(abs(area(e, e.sketch[id]!)! - (.pi - lens)) < 2e-3)
        #expect(e.geometry[id].map { if case .fill(let f) = $0 { return f.contains(Vec2(1.5, 0)) }; return false } == true)
        click(e, 1.5, 0.1, shift: true)            // 最后一块也去掉：填充删除
        #expect(fills(e).isEmpty)
    }

    @Test func followsWhenCircleMovesAndUndoes() throws {
        let e = try editor()
        let u = UndoManager(); u.groupsByEvent = false
        e.undoManager = u
        click(e, 0.5, 0)
        let f = try #require(fills(e).first)
        // 拖动 B
        e.tool = .select
        e.selection = []
        e.mouseDown(at: e.point(1, 0), clickCount: 1, shift: false, panning: false)
        e.mouseDragged(to: e.point(1.3, 0.2))
        e.mouseDragged(to: e.point(1.6, 0.3))
        u.beginUndoGrouping(); e.mouseUp(at: e.point(1.6, 0.3)); u.endUndoGrouping()
        let d2 = 1.6 * 1.6 + 0.3 * 0.3, d = d2.squareRoot()
        #expect(abs(area(e, e.sketch[f.id]!)! - (2 * acos(d / 2) - d / 2 * (4 - d2).squareRoot())) < 2e-3)
        u.undo()   // 撤销拖动
        u.undo()   // 撤销填充
        #expect(fills(e).isEmpty)
    }

    @Test func hiddenLinesAreNotBoundaries() throws {
        let e = try makeEditor("""
            A = (0, 0)
            B = (4, 0)
            C = (0, 3)
            t = polygon(A, B, C)
            M = (2, 1.5)
            m = segment(A, M) [hidden]
            """)
        e.tool = .fill
        click(e, 1, 0.5)
        let f = try #require(fills(e).first)
        #expect(abs(area(e, f)! - 6) < 1e-9)   // 整个三角形，隐藏的线段不分割
    }

    @Test func segmentAndArcMakeABow() throws {
        let e = try makeEditor("""
            O = (0, 0)
            k = circleRadius(O, "2")
            P = pointOnCircle(k, 0.5)
            Q = pointOnCircle(k, 2.5)
            s = segment(P, Q)
            """)
        e.tool = .fill
        click(e, 0, 1.9)
        let f = try #require(fills(e).first)
        #expect(abs(area(e, f)! - 2 * (2 - sin(2.0))) < 2e-3)
        // 拖动 Q 沿圆走：弓形跟着变
        e.document.sketch[e.id("Q")]?.definition = .pointOnCircle(circle: e.id("k"), angle: 3)
        let theta = 2.5
        #expect(abs(area(e, e.sketch[f.id]!)! - 2 * (theta - sin(theta))) < 2e-3)
    }
}
