import Testing
import Foundation
import GeoKernel
@testable import GeoSketch

/// 换工具时不隐藏曲线、不丢输入；按类别显示图形
@MainActor
struct CurveParkTests {
    private func editor(_ script: String = "") throws -> EditorModel {
        let e = try makeEditor(script)
        e.viewSize = CGSize(width: 800, height: 600)
        return e
    }

    private func write(_ e: EditorModel, _ expr: String?) {
        let d = expr.map { Definition.function(expr: $0, xMin: nil, xMax: nil) }
        e.curvePreview = d
        e.curveDraft = d.map { .init(definition: $0, label: nil) }
    }
    private func click(_ e: EditorModel, _ w: Vec2) {
        let p = e.viewport.toScreen(w)
        e.mouseDown(at: p, clickCount: 1, shift: false, panning: false); e.mouseUp(at: p)
    }
    private func curve(_ e: EditorModel) -> GeoObject? { e.sketch.objects.first { $0.kind == .function } }

    /// 打开面板、换工具：面板、式子和当前工具互不影响
    @Test func panelIsNotATool() throws {
        let e = try editor()
        e.tool = .segment
        click(e, Vec2(-3, -2))
        e.tool = .function
        #expect(e.tool == .segment && e.pending.count == 1 && e.isOn(.function) && e.isOn(.segment) && !e.curveParked)
        write(e, "x^2-2x"); write(e, "x")
        let id = e.curveInput?.id
        e.tool = .point
        #expect(e.curveInput?.id == id && !e.curveParked && e.display.preview != nil)
        click(e, Vec2(1, -2))   // 离曲线远：曲线还没加入
        #expect(curve(e) == nil && e.curveInput?.id == id)
        // 点到曲线：先加入，点落在曲线上；面板留着，接着改这一条
        click(e, Vec2(1, 1))
        let f = try #require(curve(e)), p = try #require(e.sketch.objects.last { $0.kind == .point })
        #expect(p.parents == [f.id] && e.tool == .point && e.curveInput?.id == id && e.editingCurve == f.id && e.curveStage == .saved)
        write(e, "x+1")
        #expect(e.curveStage == .changed && abs((e.display.geometry[p.id]?.asPoint?.y ?? 0) - 2) < 1e-6)
        e.submitCurve()
        #expect(curve(e)?.definition == .function(expr: "x+1", xMin: nil, xMax: nil) && e.curveStage == .saved && e.curveInput?.id == id)
        // 没有要保存的，再按一次回车就关上
        e.submitCurve()
        #expect(e.curveInput == nil && e.tool == .point && e.sketch.objects.filter { $0.kind == .function }.count == 1)
    }

    @Test func toggleNeverLosesWork() throws {
        let e = try editor()
        e.tool = .function; write(e, "x^2-2x")
        e.tool = .function
        #expect(e.curveInput == nil)          // 没写过东西：直接关上
        e.tool = .function; write(e, "x^2-2x"); write(e, nil)
        e.tool = .function
        #expect(e.curveInput != nil && e.curveParked)   // 写到一半：收成一行
        e.tool = .function
        #expect(!e.curveParked)
        write(e, "x")
        e.curveMainAction()
        #expect(curve(e) != nil && e.curveStage == .saved && e.curveMainTitle == "新建下一条")
        e.curveParked = true
        e.curveMainAction()
        #expect(e.curveStage == .new && e.curveParked && e.curveInput?.focuses == true)
        e.cancelCurve()
        #expect(e.curveInput == nil && e.sketch.objects.filter { $0.kind == .function }.count == 1)
    }

    /// 改到一半点了画布：改动先用上；“放弃修改”回到打开时的样子
    @Test func abandoningRestoresTheCurve() throws {
        let e = try editor("f = function(\"x\")\nP = pointOnCurve(f, 1)")
        let f = try #require(curve(e))
        e.editCurve(f.id); write(e, "x"); write(e, "x+2")
        click(e, Vec2(-4, 3))
        #expect(curve(e)?.definition == .function(expr: "x+2", xMin: nil, xMax: nil) && e.curveStage == .changed)
        write(e, nil)
        e.cancelCurve()
        #expect(curve(e)?.definition == f.definition && e.curveInput == nil)
    }

    @Test func undoKeepsPanelAndBoardTogether() throws {
        let e = try editor("f = function(\"x\")")
        let undo = UndoManager(); undo.groupsByEvent = false; e.undoManager = undo
        let f = try #require(curve(e)?.id)
        e.editCurve(f); write(e, "x"); write(e, "x+2")
        let id = e.curveInput?.id
        undo.beginUndoGrouping(); e.submitCurve(); undo.endUndoGrouping()
        undo.undo()
        // 面板重新读一遍式子，也不抢画布的焦点
        #expect(e.editingCurve == f && e.curveInput?.id != id && e.curveInput?.focuses == false && e.curvePreview == nil)
        // 新加的曲线被撤销后，面板里的又算没加入
        e.closeCurveInput()
        e.tool = .function; write(e, "3")
        undo.beginUndoGrouping(); e.submitCurve(); undo.endUndoGrouping()
        #expect(e.curveStage == .saved)
        undo.undo()
        #expect(e.curveStage == .new && e.display.preview != nil)
        undo.beginUndoGrouping(); e.submitCurve(); undo.endUndoGrouping()
        #expect(e.sketch.objects.filter { $0.kind == .function }.count == 2)
    }

    /// 线段作到一半时点到曲线：线段照常作完，曲线单独一步撤销
    @Test func addingWhileDrawingASegment() throws {
        let e = try editor()
        let undo = UndoManager(); undo.groupsByEvent = false; e.undoManager = undo
        func step(_ f: () -> Void) { undo.beginUndoGrouping(); f(); undo.endUndoGrouping() }
        e.tool = .function; write(e, "x")
        e.tool = .segment
        step { click(e, Vec2(-3, 2)) }
        step { e.useDraftCurve(at: e.viewport.toScreen(Vec2(2, 2))) }
        #expect(e.pending.count == 1)
        step { click(e, Vec2(2, 2)) }
        #expect(e.sketch.objects.filter { $0.kind == .line }.count == 1 && e.tool == .segment)
        undo.undo()
        #expect(e.sketch.objects.map(\.kind) == [.point, .function])
        undo.undo()
        #expect(e.sketch.objects.map(\.kind) == [.point] && e.curveStage == .new)
    }

    /// “方程作为标注”在加入以后也能开关
    @Test func labelCanBeSwitchedAfterAdding() throws {
        let e = try editor()
        e.tool = .function; write(e, "x"); e.submitCurve()
        #expect(curve(e)?.label.visible == false)
        e.curveDraft?.label = "y=x"; e.submitCurve()
        #expect(curve(e)?.label.visible == true && curve(e)?.label.text == "y=x")
        e.curveDraft?.label = nil; e.submitCurve()
        #expect(curve(e)?.label.visible == false)
    }

    @Test func layersHideAndRestoreOnlyWhatTheyHid() throws {
        let e = try editor("A = (0, 0)\nB = (2, 0)\nC = (1, 1)\ns = segment(A, B)")
        let c = try #require(e.sketch.objects.first { $0.name == "C" }?.id)
        e.edit([c], action: "隐藏") { $0.hidden = true }
        #expect(e.figureLayers.map(\.layer) == [.points, .lines])
        e.toggleLayer(.points)
        #expect(e.sketch.objects.filter { $0.kind == .point }.allSatisfy(\.hidden) && e.figureLayers.map(\.shown) == [false, true])
        e.toggleLayer(.points)
        #expect(e.sketch.objects.filter(\.hidden).map(\.name) == ["C"])
        e.toggleLayer(.points); e.toggleLayer(.lines); e.showAllLayers()
        #expect(e.sketch.objects.filter(\.hidden).map(\.name) == ["C"])
    }
}
