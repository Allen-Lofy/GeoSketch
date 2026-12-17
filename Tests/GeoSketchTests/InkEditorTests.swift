import AppKit
import Foundation
import Testing
import GeoKernel
@testable import GeoSketch

@MainActor
@Suite struct InkEditorTests {
    private func editorWithUndo(_ script: String = "") throws -> (EditorModel, UndoManager) {
        let e = try makeEditor(script)
        let undo = UndoManager()
        undo.groupsByEvent = false
        e.undoManager = undo
        return (e, undo)
    }

    private func stroke(_ e: EditorModel, _ pts: [Vec2]) {
        guard let first = pts.first, let last = pts.last else { return }
        e.mouseDown(at: e.point(first.x, first.y), clickCount: 1, shift: false, panning: false)
        for p in pts.dropFirst() {
            e.mouseDragged(to: e.point(p.x, p.y))
        }
        e.mouseUp(at: e.point(last.x, last.y))
    }

    @Test func drawStrokeSimplifyAndUndo() throws {
        let (e, undo) = try editorWithUndo()
        e.tool = .ink
        e.settings.value.inkMode = .pen
        e.settings.value.inkColor = .blue
        e.settings.value.inkWidth = .thick

        // 画一条含很多共线中间点的横线：松手后 RDP 化简
        undo.beginUndoGrouping()
        let pts = (0...30).map { Vec2(Double($0) * 0.1, 0) }
        stroke(e, pts)
        undo.endUndoGrouping()

        let inks = e.sketch.objects.filter { $0.kind == .ink }
        #expect(inks.count == 1)
        guard case .ink(let spec) = inks[0].definition else { Issue.record(); return }
        #expect(!spec.highlighter)
        #expect(spec.points.count == 2)
        #expect(inks[0].style.color == .blue)
        #expect(inks[0].style.lineWidth == InkWidth.thick.lineWidth)

        // 轻点一下：生成单点笔迹（小圆点）
        undo.beginUndoGrouping()
        stroke(e, [Vec2(1, 2)])
        undo.endUndoGrouping()
        #expect(e.sketch.objects.filter { $0.kind == .ink }.count == 2)
        if case .ink(let dot)? = e.sketch.objects.last?.definition {
            #expect(dot.points.count == 1)
        } else {
            Issue.record()
        }

        // 撤销两次：依次撤掉圆点和横线
        undo.undo()
        #expect(e.sketch.objects.filter { $0.kind == .ink }.count == 1)
        undo.undo()
        #expect(e.sketch.objects.filter { $0.kind == .ink }.isEmpty)
        undo.redo()
        #expect(e.sketch.objects.filter { $0.kind == .ink }.count == 1)
    }

    @Test func eraserDeletesWholeStrokesInSingleUndoStep() throws {
        let (e, undo) = try editorWithUndo("""
        ink1 = ink(-2, 0, 2, 0)
        ink2 = ink(-2, 1, 2, 1)
        ink3 = ink(-2, 4, 2, 4)
        """)
        e.tool = .ink
        e.settings.value.inkMode = .eraser

        // 一次拖动穿过 ink1 和 ink2，不碰 ink3
        undo.beginUndoGrouping()
        stroke(e, [Vec2(0, -1), Vec2(0, 0.5), Vec2(0, 2)])
        undo.endUndoGrouping()

        let remaining = e.sketch.objects.filter { $0.kind == .ink }.map(\.name)
        #expect(remaining == ["ink3"])

        // 一次撤销恢复被擦掉的两笔
        undo.undo()
        let restored = Set(e.sketch.objects.filter { $0.kind == .ink }.map(\.name))
        #expect(restored == ["ink1", "ink2", "ink3"])
    }

    @Test func selectMoveAndShowInkToggle() throws {
        let (e, undo) = try editorWithUndo("ink1 = ink(0, 0, 2, 0)")
        let id = e.id("ink1")

        // 命中测试：靠近折线命中，远离不命中
        #expect(e.hitTest(e.point(1, 0.05)) == id)
        #expect(e.hitTest(e.point(1, 2)) == nil)

        // 关掉显示手写批注后：不能选中、全选不包含
        e.run(.toggleShowInk)
        #expect(!e.showInk)
        #expect(e.hitTest(e.point(1, 0)) == nil)
        e.selectAll()
        #expect(e.selection.isEmpty)

        // 重新打开后拖动平移整笔
        e.run(.toggleShowInk)
        #expect(e.showInk)
        e.tool = .select
        undo.beginUndoGrouping()
        e.mouseDown(at: e.point(1, 0), clickCount: 1, shift: false, panning: false)
        e.mouseDragged(to: e.point(2, 1.5))
        e.mouseUp(at: e.point(2, 1.5))
        undo.endUndoGrouping()

        guard case .ink(let moved)? = e.sketch[id]?.definition else { Issue.record(); return }
        #expect(moved.points[0].distance(to: Vec2(1, 1.5)) < 1e-6)
        #expect(moved.points[1].distance(to: Vec2(3, 1.5)) < 1e-6)

        // 撤销移动
        undo.undo()
        guard case .ink(let back)? = e.sketch[id]?.definition else { Issue.record(); return }
        #expect(back.points[0].distance(to: Vec2(0, 0)) < 1e-6)

        // 清除所有手写批注可撤销
        undo.beginUndoGrouping()
        e.run(.clearInk)
        undo.endUndoGrouping()
        #expect(!e.hasInk)
        undo.undo()
        #expect(e.hasInk)
    }

    @Test func tikzCetzAndSvgExport() throws {
        let e = try makeEditor("""
        A = (0, 0)
        ink1 = ink(0, 0, 1, 1, 2, 0) [color=red, width=2.5]
        ink2 = ink(-1, 2, 2, 2, highlighter=true) [color=#f2bf1a, width=2.5]
        """)
        let r = SketchRenderer(sketch: e.sketch, geometry: e.geometry, viewport: e.viewport, showInk: true)
        let rect = try #require(TikZExporter.exportRect(r))

        let tikz = TikZExporter(sketch: e.sketch, geometry: e.geometry, viewport: e.viewport, rect: rect, showInk: true).export()
        #expect(tikz.code.contains("plot[smooth] coordinates"))
        #expect(tikz.code.contains("draw opacity=0.35"))

        // 关掉 showInk 时，TikZ / CeTZ 不包含笔迹
        let tikzHidden = TikZExporter(sketch: e.sketch, geometry: e.geometry, viewport: e.viewport, rect: rect, showInk: false).export()
        #expect(!tikzHidden.code.contains("plot[smooth]"))

        let cetz = CeTZExporter(sketch: e.sketch, geometry: e.geometry, viewport: e.viewport, rect: rect, showInk: true).export()
        #expect(cetz.code.contains("line("))

        let svgData = try #require(Exporter.svgData(e))
        let svg = String(decoding: svgData, as: UTF8.self)
        #expect(svg.contains("<path d=\"M") && svg.contains("Q"))
    }

    @Test func oldSettingsDecodeWithInkDefaults() {
        let old: [String: Any] = ["snapGrid": false]
        let s = AppSettings(merging: old)
        #expect(!s.snapGrid)
        #expect(s.inkMode == .pen)
        #expect(s.inkColor == .red)
        #expect(s.inkWidth == .medium)
    }
}
