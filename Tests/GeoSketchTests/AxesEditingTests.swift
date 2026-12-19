import AppKit
import Testing
import Foundation
@testable import GeoKernel
@testable import GeoSketch

/// 坐标轴：原点和轴名能拖、能改字，两根轴分开定刻度，数列自带的坐标轴能变成可编辑的
@MainActor
struct AxesEditingTests {
    private func axes(_ e: EditorModel) throws -> (id: UUID, spec: AxesSpec) {
        let o = try #require(e.sketch.objects.first { $0.kind == .axes })
        guard case .axes(let s) = o.definition else { throw ExprError("没有坐标轴") }
        return (o.id, s)
    }
    private func box(_ e: EditorModel, _ part: AxisText) throws -> CGRect {
        let (id, s) = try axes(e)
        let plan = try #require(AxesPlan.make(s, style: e.sketch[id]!.style, viewport: e.viewport))
        let t = try #require(plan.texts.first { $0.part == part })
        return CGRect(origin: t.origin, size: t.box)
    }

    @Test(arguments: AxisText.allCases)
    func draggingMovesOnlyThatText(_ part: AxisText) throws {
        let e = try makeEditor("ax = axes()"), u = UndoManager()
        u.groupsByEvent = false
        e.undoManager = u
        u.beginUndoGrouping()
        let before = try box(e, part), p = CGPoint(x: before.midX, y: before.midY)
        e.mouseDown(at: p, clickCount: 1, shift: false, command: false, panning: false)
        #expect(e.selection == [try axes(e).id])
        e.mouseDragged(to: CGPoint(x: p.x - 20, y: p.y + 15))
        e.mouseUp(at: CGPoint(x: p.x - 20, y: p.y + 15))
        u.endUndoGrouping()
        let after = try box(e, part)
        #expect(abs(after.minX - before.minX + 20) < 1 && abs(after.minY - before.minY - 15) < 1)
        for o in AxisText.allCases where o != part { #expect(try axes(e).spec[style: o].offset == .zero) }
        e.undoManager?.undo()
        #expect(try box(e, part) == before)
        e.undoManager?.redo()
        e.undoManager = nil
        e.resetAxisTexts(try axes(e).id)
        #expect(try box(e, part) == before)
    }

    @Test func doubleClickEditsTheText() throws {
        let e = try makeEditor("ax = axes()")
        let b = try box(e, .origin), p = CGPoint(x: b.midX, y: b.midY)
        e.mouseDown(at: p, clickCount: 1, shift: false, command: false, panning: false); e.mouseUp(at: p)
        e.mouseDown(at: p, clickCount: 2, shift: false, command: false, panning: false); e.mouseUp(at: p)
        let req = try #require(e.editRequest)
        guard case .axisText(_, .origin) = req.target else { Issue.record("应打开原点的编辑窗口"); return }
        e.commitLabelEdit(req, text: "A(0,0)", fontSize: 18)
        #expect(try axes(e).spec.originLabel == "A(0,0)")
        #expect(try axes(e).spec.originStyle.size == 18)
        e.commitLabelEdit(req, text: " ", fontSize: 18)
        #expect(try !axes(e).spec.showOrigin)
    }

    /// 点在原点上时仍然先选点
    @Test func pointsStillWin() throws {
        let e = try makeEditor("ax = axes()\nP = point(-0.1, -0.1)")
        let p = e.viewport.toScreen(Vec2(-0.1, -0.1))
        e.mouseDown(at: p, clickCount: 1, shift: false, command: false, panning: false); e.mouseUp(at: p)
        #expect(e.selectedObjects.first?.name == "P")
    }

    @Test func axesHaveSeparateSteps() throws {
        let e = try makeEditor("ax = axes()"), id = try axes(e).id
        #expect(e.setAxisStep(id, axis: 0, "2"))
        #expect(e.setAxisStep(id, axis: 1, "1/2"))
        #expect(!e.setAxisStep(id, axis: 1, "abc") && !e.setAxisStep(id, axis: 1, "-1"))
        let s = try axes(e).spec
        #expect(s.tickStep == 2 && s.yTickStep == 0.5)
        let texts = try #require(AxesPlan.make(s, style: SequencePlan.axesStyle, viewport: e.viewport)).texts.map(\.latex)
        #expect(texts.contains("4") && texts.contains("0.5") && texts.contains("1.5"))
        #expect(e.setAxisStep(id, axis: 1, ""))
        #expect(AxesLayout.yStep(try axes(e).spec, scale: e.viewport.scale) == 2)
    }

    @Test func scriptAndFileKeepEverything() throws {
        var s = AxesSpec()
        s.yTickStep = 0.5; s.originLabel = "O'"; s.originStyle = .init(offset: Vec2(-4, 9), size: 18); s.yLabelStyle.offset = Vec2(3, 0)
        var k = Sketch(); _ = k.add(.axes(s), label: LabelSpec(visible: false))
        let back = try ConstructionScript.parse(ConstructionScript.export(k.objects))
        #expect(back.contains { $0.definition == .axes(s) })
        #expect(try JSONDecoder().decode(AxesSpec.self, from: try JSONEncoder().encode(s)) == s)
        #expect(try JSONDecoder().decode(AxesSpec.self, from: Data("{}".utf8)) == AxesSpec())
    }

    /// 蛛网图自带的坐标轴 → 可编辑的坐标系：范围、轴名不变，图形不跑出去；能撤销
    @Test func sequenceAxesBecomeEditable() throws {
        let e = try makeEditor(#"a = sequence(recursive="a_n/2+1", first="1", N=20, style=cobweb)"#)
        let o = try #require(e.sketch.objects.first { $0.kind == .sequence }), u = UndoManager()
        u.groupsByEvent = false
        e.undoManager = u
        u.beginUndoGrouping()
        func plan() -> SequencePlan? {
            guard case .sequence(let g)? = e.geometry[o.id] else { return nil }
            return SequencePlan.make(g, object: o, sketch: e.sketch, geometry: e.geometry, viewport: e.viewport)
        }
        let own = try #require(plan()?.axes), clip = try #require(plan()?.clip)
        e.selection = [o.id]
        e.editAxes()
        u.endUndoGrouping()
        let (id, s) = try axes(e)
        #expect(e.selection == [id])
        #expect(s.xFinite && s.yFinite && s.xMax == own.xMax && s.yLabel == own.yLabel)
        #expect(plan()?.axes == nil)
        #expect(plan()?.clip?.hi == clip.hi && plan()?.clip?.lo == clip.lo)
        e.editAxes()      // 已经有了：只是选中
        #expect(e.sketch.objects.filter { $0.kind == .axes }.count == 1)
        e.undoManager?.undo()
        #expect(plan()?.axes != nil)
    }
}
