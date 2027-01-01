import AppKit
import Foundation
import Testing
import GeoKernel
@testable import GeoSketch

@MainActor
@Suite struct ButtonEditorTests {
    private func editorWithUndo(_ script: String = "") throws -> (EditorModel, UndoManager) {
        let e = try makeEditor(script)
        e.animationClock = { _ in }   // 测试中手动推进帧，不启动真实定时器
        let undo = UndoManager()
        undo.groupsByEvent = false
        e.undoManager = undo
        return (e, undo)
    }

    private func buttonCenter(_ e: EditorModel, _ id: UUID) -> CGPoint {
        let obj = e.sketch[id]!
        let r = SketchRenderer.buttonRect(obj, sketch: e.sketch, active: e.activeButtons.contains(id), viewport: e.viewport)
        return CGPoint(x: r.midX, y: r.midY)
    }

    @Test func toggleButtonClickAndUndoAndInteractionModes() throws {
        let (e, undo) = try editorWithUndo("""
        A = (0, 0)
        B = (3, 0)
        l1 = segment(A, B)
        b1 = button("辅助线", toggle, l1, x=-4, y=3)
        """)
        let l1 = e.id("l1"), b1 = e.id("b1")
        let center = buttonCenter(e, b1)

        // 普通单击：执行隐藏，且不选中按钮
        undo.beginUndoGrouping()
        e.mouseDown(at: center, clickCount: 1, shift: false, command: false, panning: false)
        #expect(e.pressedButton == b1)
        e.mouseUp(at: center)
        undo.endUndoGrouping()
        #expect(e.pressedButton == nil)
        #expect(e.selection.isEmpty)
        #expect(e.sketch[l1]?.hidden == true)

        // 再单击：显示 l1
        undo.beginUndoGrouping()
        e.mouseDown(at: center, clickCount: 1, shift: false, command: false, panning: false)
        e.mouseUp(at: center)
        undo.endUndoGrouping()
        #expect(e.sketch[l1]?.hidden == false)

        // 撤销两次：回到隐藏、再回到初始显示
        undo.undo()
        #expect(e.sketch[l1]?.hidden == true)
        undo.undo()
        #expect(e.sketch[l1]?.hidden == false)

        // ⌘ 单击：选中按钮，不执行动作
        e.mouseDown(at: center, clickCount: 1, shift: false, command: true, panning: false)
        e.mouseUp(at: center)
        #expect(e.selection == [b1])
        #expect(e.sketch[l1]?.hidden == false)

        // 框选：选中按钮
        e.selection = []
        let r = SketchRenderer.buttonRect(e.sketch[b1]!, sketch: e.sketch, active: false, viewport: e.viewport)
        e.mouseDown(at: CGPoint(x: r.minX - 10, y: r.minY - 10), clickCount: 1, shift: false, command: false, panning: false)
        e.mouseDragged(to: CGPoint(x: r.maxX + 10, y: r.maxY + 10))
        e.mouseUp(at: CGPoint(x: r.maxX + 10, y: r.maxY + 10))
        #expect(e.selection.contains(b1))

        // 拖动按钮：挪位置、不触发动作、且可撤销
        e.selection = []
        let startPt = buttonCenter(e, b1)
        let endPt = CGPoint(x: startPt.x + 100, y: startPt.y - 50)
        undo.beginUndoGrouping()
        e.mouseDown(at: startPt, clickCount: 1, shift: false, command: false, panning: false)
        e.mouseDragged(to: endPt)
        e.mouseUp(at: endPt)
        undo.endUndoGrouping()
        #expect(e.sketch[l1]?.hidden == false)
        guard case .button(let moved)? = e.sketch[b1]?.definition else { Issue.record(); return }
        #expect(abs(moved.x - (-4 + 2)) < 1e-6)
        #expect(abs(moved.y - (3 - 1)) < 1e-6)
        undo.undo()
        guard case .button(let restored)? = e.sketch[b1]?.definition else { Issue.record(); return }
        #expect(abs(restored.x - (-4)) < 1e-6 && abs(restored.y - 3) < 1e-6)
    }

    @Test func animateButtonStartsStopsWithoutUndo() throws {
        let (e, undo) = try editorWithUndo("""
        k = slider(0, 0, 4, 0, 0, 3)
        b1 = button("动", animate, k, x=-4, y=3)
        """)
        let k = e.id("k"), b1 = e.id("b1")
        let center = buttonCenter(e, b1)

        // 点击开始播放（不进撤销栈；groupsByEvent = false 下若意外调用 registerUndo 会直接失败）
        e.mouseDown(at: center, clickCount: 1, shift: false, command: false, panning: false)
        e.mouseUp(at: center)
        #expect(e.animating == [k])
        #expect(e.activeButtons.contains(b1))
        #expect(!undo.canUndo)

        // 推进几帧：滑块值变化
        for _ in 0..<10 { e.advancePlayback(dt: 0.05) }
        guard case .slider(let v, _, _, _, _, _)? = e.sketch[k]?.definition else { Issue.record(); return }
        #expect(v > 0.2)

        // 再点一次停止，仍不进撤销栈
        e.mouseDown(at: center, clickCount: 1, shift: false, command: false, panning: false)
        e.mouseUp(at: center)
        #expect(e.animating.isEmpty)
        #expect(!e.activeButtons.contains(b1))
        #expect(!undo.canUndo)
    }

    @Test func moveButtonSmoothlyReachesTargetReturnsAndUndoes() throws {
        let (e, undo) = try editorWithUndo("""
        P = (0, 0)
        Q = (4, 2)
        b1 = button("", move, P, Q, duration=1, x=-4, y=3)
        """)
        let p = e.id("P"), b1 = e.id("b1")

        // 点击移动：平滑移动 1 秒
        undo.beginUndoGrouping()
        e.triggerButton(b1)
        #expect(e.activeMoves.count == 1)

        // 一半时在中间
        e.advancePlayback(dt: 0.5)
        let mid = try #require(e.geometry[p]?.asPoint)
        #expect(mid.distance(to: Vec2(2, 1)) < 1e-6)

        // 结束时精确到达 Q(4, 2)
        e.advancePlayback(dt: 0.5)
        undo.endUndoGrouping()
        #expect(e.activeMoves.isEmpty)
        let end = try #require(e.geometry[p]?.asPoint)
        #expect(end.distance(to: Vec2(4, 2)) < 1e-9)
        #expect(e.activeButtons.contains(b1))

        // 再点一次：平滑回到原位 (0, 0)
        undo.beginUndoGrouping()
        e.triggerButton(b1)
        for _ in 0..<10 { e.advancePlayback(dt: 0.1) }
        undo.endUndoGrouping()
        let back = try #require(e.geometry[p]?.asPoint)
        #expect(back.distance(to: Vec2(0, 0)) < 1e-9)
        #expect(!e.activeButtons.contains(b1))

        // 撤销两次：回到 Q(4, 2)，再回到初始 (0, 0)
        undo.undo()
        #expect(try #require(e.geometry[p]?.asPoint).distance(to: Vec2(4, 2)) < 1e-9)
        undo.undo()
        #expect(try #require(e.geometry[p]?.asPoint).distance(to: Vec2(0, 0)) < 1e-9)
    }

    @Test func seriesButtonSequentialOrderAndUndo() throws {
        let (e, undo) = try editorWithUndo("""
        A = (0, 0)
        B = (2, 0)
        C = (0, 2)
        D = (2, 2)
        l1 = segment(A, B)
        b1 = button("移A", move, A, B, duration=1, x=-5, y=4)
        b2 = button("隐线", toggle, l1, x=-5, y=3)
        b3 = button("移C", move, C, D, duration=1, x=-5, y=2)
        s1 = button("演示", series, b1, b2, b3, x=-5, y=1)
        """)
        let a = e.id("A"), c = e.id("C"), l1 = e.id("l1")
        let b1 = e.id("b1"), b2 = e.id("b2"), b3 = e.id("b3"), s1 = e.id("s1")

        undo.beginUndoGrouping()
        e.triggerButton(s1)
        // 刚触发：只有 b1 开始移动，b2 尚未切换、b3 尚未移动
        #expect(e.lastSeriesExecuted == [b1])
        #expect(e.sketch[l1]?.hidden == false)

        e.advancePlayback(dt: 0.5)
        #expect(try #require(e.geometry[a]?.asPoint).x > 0.5)
        #expect(e.sketch[l1]?.hidden == false)
        #expect(try #require(e.geometry[c]?.asPoint).distance(to: Vec2(0, 2)) < 1e-9)

        // b1 结束：立刻执行 b2（隐藏 l1）并启动 b3（移动 C）
        e.advancePlayback(dt: 0.5)
        #expect(try #require(e.geometry[a]?.asPoint).distance(to: Vec2(2, 0)) < 1e-9)
        #expect(e.sketch[l1]?.hidden == true)
        #expect(e.lastSeriesExecuted == [b1, b2, b3])
        #expect(e.activeMoves.count == 1 && e.activeMoves[0].buttonID == b3)

        // b3 结束：C 到达 D(2, 2)
        e.advancePlayback(dt: 1.0)
        undo.endUndoGrouping()
        #expect(e.activeSeries.isEmpty && e.activeMoves.isEmpty)
        #expect(try #require(e.geometry[c]?.asPoint).distance(to: Vec2(2, 2)) < 1e-9)
        #expect(e.lastSeriesExecuted == [b1, b2, b3])

        // 一步撤销：全部回到系列执行前
        undo.undo()
        #expect(try #require(e.geometry[a]?.asPoint).distance(to: Vec2(0, 0)) < 1e-9)
        #expect(try #require(e.geometry[c]?.asPoint).distance(to: Vec2(0, 2)) < 1e-9)
        #expect(e.sketch[l1]?.hidden == false)
    }

    @Test func contextMenuAddButtonConditions() throws {
        let e = try makeEditor("""
        A = (0, 0)
        B = (3, 0)
        l1 = segment(A, B)
        P = pointOnLine(l1, 0.5)
        """)
        let a = e.id("A"), b = e.id("B"), p = e.id("P")

        func subTitles(at pt: CGPoint) -> [String] {
            let menu = e.contextMenu(at: pt)
            guard let sub = menu.flattened.first(where: { $0.title == "添加按钮" }),
                  case .submenu(let items) = sub.kind else { return [] }
            return items.map(\.title)
        }

        // 选中 A 再选 B：出现 显示/隐藏所选 + 移动 A 到 B（不出现 让所选动起来）
        e.selection = [a]
        e.selection.insert(b)
        let abTitles = subTitles(at: e.point(5, 5))
        #expect(abTitles.contains("显示 / 隐藏所选"))
        #expect(abTitles.contains("移动 A 到 B"))
        #expect(!abTitles.contains("让所选动起来"))

        // 选中可动点 P：出现 让所选动起来
        e.selection = [p]
        let pTitles = subTitles(at: e.point(5, 5))
        #expect(pTitles.contains("显示 / 隐藏所选"))
        #expect(pTitles.contains("让所选动起来"))

        // 创建两个按钮后同时选中：出现 合成系列按钮
        let btn1 = e.addButton(action: .toggle(targets: [e.id("l1")]), title: "线")
        let btn2 = e.addButton(action: .animate(targets: [p]), title: "动")
        e.selection = [btn1]
        e.selection.insert(btn2)
        let sTitles = subTitles(at: e.point(5, 5))
        #expect(sTitles.contains("合成系列按钮"))
    }

    @Test func exportExcludesButtonsByDefaultAndIncludesWhenEnabled() throws {
        let e = try makeEditor("""
        A = (0, 0)
        B = (2, 0)
        l1 = segment(A, B)
        b1 = button("辅助线", toggle, l1, x=-4, y=3)
        """)
        // 默认 exportButtons == false
        #expect(e.settings.value.exportButtons == false)

        // SVG 默认不含按钮文字，开启后包含
        let svgOff = String(decoding: try #require(Exporter.svgData(e)), as: UTF8.self)
        #expect(!svgOff.contains("隐藏辅助线"))
        #expect(!svgOff.contains("b1"))

        // TikZ / CeTZ 默认不含按钮
        let rOff = SketchRenderer(sketch: e.sketch, geometry: e.geometry, viewport: e.viewport, showButtons: false)
        let rectOff = try #require(TikZExporter.exportRect(rOff))
        let tikzOff = TikZExporter(sketch: e.sketch, geometry: e.geometry, viewport: e.viewport, rect: rectOff, showButtons: false).export()
        #expect(!tikzOff.code.contains("隐藏辅助线"))
        let cetzOff = CeTZExporter(sketch: e.sketch, geometry: e.geometry, viewport: e.viewport, rect: rectOff, showButtons: false).export()
        #expect(!cetzOff.code.contains("隐藏辅助线"))

        // 打开开关后：SVG / TikZ / CeTZ 都包含按钮
        let isolated = SettingsStore(defaults: UserDefaults(suiteName: "ButtonExportTest-\(UUID().uuidString)")!, live: false)
        isolated.value.exportButtons = true
        e.settings = isolated
        let svgOn = String(decoding: try #require(Exporter.svgData(e)), as: UTF8.self)
        #expect(svgOn.contains("隐藏辅助线"))
        let rOn = SketchRenderer(sketch: e.sketch, geometry: e.geometry, viewport: e.viewport, showButtons: true)
        let rectOn = try #require(TikZExporter.exportRect(rOn))
        let tikzOn = TikZExporter(sketch: e.sketch, geometry: e.geometry, viewport: e.viewport, rect: rectOn, showButtons: true).export()
        #expect(tikzOn.code.contains("隐藏辅助线"))
        let cetzOn = CeTZExporter(sketch: e.sketch, geometry: e.geometry, viewport: e.viewport, rect: rectOn, showButtons: true).export()
        #expect(cetzOn.code.contains("隐藏辅助线"))
    }
}
