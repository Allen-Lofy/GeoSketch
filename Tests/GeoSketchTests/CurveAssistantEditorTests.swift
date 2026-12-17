import AppKit
import Testing
import GeoKernel
@testable import GeoSketch

@MainActor
@Suite struct CurveAssistantEditorTests {
    /// 批量创建参数滑块：范围 -5~5、初值 1、位于画布可见区域左上角一列且不重叠、保持面板打开、单步可撤销
    @Test func insertParameterSlidersLayoutUndoAndPreview() throws {
        let editor = try makeEditor("")
        let undo = UndoManager()
        undo.groupsByEvent = false
        editor.undoManager = undo

        // 打开新建曲线面板（函数工具）
        editor.tool = .function
        #expect(editor.curveInput != nil)

        undo.beginUndoGrouping()
        let ids = editor.insertParameterSliders(["a", "b", "c"])
        undo.endUndoGrouping()
        #expect(ids.count == 3)
        // 不应切走工具或关闭曲线输入面板
        #expect(editor.tool == .function)
        #expect(editor.curveInput != nil)

        // 校验滑块属性和屏幕排布（可见区域左上角一列且不重叠）
        let vp = editor.viewport
        var rects: [CGRect] = []
        for (idx, name) in ["a", "b", "c"].enumerated() {
            let obj = try #require(editor.sketch[ids[idx]])
            #expect(obj.name == name)
            guard case .slider(let val, let lo, let hi, _, let px, let py) = obj.definition else {
                Issue.record("对象 \(name) 不是滑块")
                continue
            }
            #expect(val == 1)
            #expect(lo == -5 && hi == 5)
            let sp = vp.toScreen(Vec2(px, py))
            #expect(sp.x >= 0 && sp.x < vp.size.width / 2)
            #expect(sp.y > 0 && sp.y < vp.size.height)
            let r = CGRect(x: sp.x - 10, y: sp.y - 14, width: CGFloat(SliderGeom.screenLength) + 20, height: 44)
            #expect(!rects.contains(where: { $0.intersects(r) }))
            rects.append(r)
        }

        // 创建后表达式预览立刻能求解出函数图像
        editor.curvePreview = .function(expr: "a x^{2}+b x+c", xMin: nil, xMax: nil)
        let disp = editor.display
        let pid = try #require(disp.preview)
        if case .function(let fn) = disp.geometry[pid] {
            let p = try #require(fn.point(at: 2))
            #expect(abs(p.y - 7) < 1e-9) // 1*4 + 1*2 + 1 = 7
        } else {
            Issue.record("创建滑块后曲线预览未正确求解")
        }

        // 再次创建新滑块时避开已有滑块，不重叠
        undo.beginUndoGrouping()
        let extraIds = editor.insertParameterSliders(["k"])
        undo.endUndoGrouping()
        #expect(extraIds.count == 1)
        if case .slider(_, _, _, _, let px, let py)? = editor.sketch[extraIds[0]]?.definition {
            let sp = vp.toScreen(Vec2(px, py))
            let r = CGRect(x: sp.x - 10, y: sp.y - 14, width: CGFloat(SliderGeom.screenLength) + 20, height: 44)
            #expect(!rects.contains(where: { $0.intersects(r) }))
        }

        // 撤销两次回到空画板
        undo.undo()
        #expect(editor.solved.variables["k"] == nil)
        #expect(editor.solved.variables.keys.sorted() == ["a", "b", "c"])
        undo.undo()
        #expect(editor.solved.variables.isEmpty)
        undo.redo()
        #expect(editor.solved.variables.keys.sorted() == ["a", "b", "c"])
    }
}
