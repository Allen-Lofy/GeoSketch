import AppKit
import SwiftUI
import Testing
import GeoKernel
@testable import GeoSketch

@MainActor
func makeEditor(_ text: String) throws -> EditorModel {
    let e = EditorModel(document: SketchDocument(sketch: Sketch(objects: try ConstructionScript.parse(text))))
    e.settings = SettingsStore(defaults: scratchDefaults())
    e.viewSize = CGSize(width: 1000, height: 800)
    e.document.sketch.view = ViewState(center: .zero, scale: 50)
    return e
}
/// 只放在内存里的偏好，测完不留下文件
final class MemoryDefaults: UserDefaults, @unchecked Sendable {
    private var store: [String: Any] = [:]
    override func object(forKey k: String) -> Any? { store[k] }
    override func set(_ v: Any?, forKey k: String) { store[k] = v }
    override func removeObject(forKey k: String) { store[k] = nil }
    override func data(forKey k: String) -> Data? { store[k] as? Data }
    override func string(forKey k: String) -> String? { store[k] as? String }
    override func dictionary(forKey k: String) -> [String: Any]? { store[k] as? [String: Any] }
    override func bool(forKey k: String) -> Bool { store[k] as? Bool ?? false }
    override func synchronize() -> Bool { true }
}
func scratchDefaults() -> UserDefaults { MemoryDefaults(suiteName: "geosketch.test.memory")! }

@MainActor extension EditorModel {
    func id(_ name: String) -> UUID { sketch.objects.first { $0.name == name }!.id }
    func names(_ ids: Set<UUID>) -> Set<String> { Set(ids.compactMap { sketch[$0]?.name }) }
    func box(_ x0: Double, _ y0: Double, _ x1: Double, _ y1: Double) -> CGRect {
        CGRect(from: viewport.toScreen(Vec2(x0, y0)), to: viewport.toScreen(Vec2(x1, y1)))
    }
    func point(_ x: Double, _ y: Double) -> CGPoint { viewport.toScreen(Vec2(x, y)) }
    /// 像用户那样拖出选框
    func marqueeSelect(_ x0: Double, _ y0: Double, _ x1: Double, _ y1: Double) {
        mouseDown(at: point(x0, y0), clickCount: 1, shift: false, panning: false)
        mouseDragged(to: point(x1, y1))
        mouseUp(at: point(x1, y1))
    }
}

@MainActor
@Suite struct MarqueeAndDelete {
    @Test func parametricIsSelectedAndDeleted() throws {
        let e = try makeEditor("A = (-1, -3)\nB = (1, -3)\ns = segment(A, B)\nk = parametric(\"2*cos(t)\", \"sin(t)\", 0, 6.2832)\nC = (8, 6)")
        e.marqueeSelect(-4, -4, 4, 4)
        #expect(e.names(e.selection) == ["A", "B", "s", "k"])
        e.deleteSelection()
        #expect(e.sketch.objects.map(\.name) == ["C"])
    }

    @Test func partOfParametricIsNotSelected() throws {
        let e = try makeEditor("A = (0, 0)\nk = parametric(\"2*cos(t)\", \"sin(t)\", 0, 6.2832)")
        e.marqueeSelect(-0.5, -0.5, 0.5, 0.5)
        #expect(e.names(e.selection) == ["A"])
    }

    @Test func smallMarqueeLeavesFunctionBehind() throws {
        let e = try makeEditor("A = (-1, 1)\nB = (1, 1)\nC = (0, 2)\npoly = polygon(A, B, C)\nf = function(\"x^2\")")
        e.marqueeSelect(-1.5, -0.5, 1.5, 2.5)
        #expect(e.names(e.selection) == ["A", "B", "C", "poly"])
        e.marqueeSelect(-9.5, -7.5, 9.5, 7.5)
        #expect(e.names(e.selection).contains("f"))
    }

    @Test func segmentWithHiddenEndpoints() throws {
        let e = try makeEditor("A = (-1, 0) [hidden]\nB = (1, 0) [hidden]\ns = segment(A, B)")
        e.marqueeSelect(-2, -1, 2, 1)
        #expect(e.names(e.selection) == ["s"])
    }

    @Test func sliderAndSolid() throws {
        let e = try makeEditor("A = (9, 7)")
        e.insertSlider(at: Vec2(-4, 0), name: "a", min: 0, max: 5, step: 0.1, value: 1)
        e.insertSolid(.cuboid, at: Vec2(3, -2))
        e.selection = []
        e.marqueeSelect(-9, -7.5, 8.5, 6)
        let kinds = Set(e.selectedObjects.map(\.kind))
        #expect(kinds.contains(.slider) && kinds.contains(.solid))
        #expect(!e.names(e.selection).contains("A"))
    }

    @Test func marqueeSelectsAxes() throws {
        let e = try makeEditor("ax = axes()\nA = (1, 1)")
        e.marqueeSelect(-9.9, -7.9, 9.9, 7.9)
        #expect(e.names(e.selection) == ["ax", "A"])          // 几乎框住整个画面
        e.marqueeSelect(-6, -5, 6, 5)
        #expect(e.names(e.selection) == ["ax", "A"])          // 看得见的轴有一半以上在框里
        e.marqueeSelect(0.5, 0.5, 3, 3)
        #expect(e.names(e.selection) == ["A"])                // 只框了个点
        e.marqueeSelect(-2, -2, 2, 2)
        #expect(e.names(e.selection) == ["A"])                // 原点附近一小块
        e.marqueeSelect(-9.9, 1, 9.9, 7.9)
        #expect(e.names(e.selection) == ["A"])                // 没框到原点，只有半条 y 轴
        let f = try makeEditor("ax = axes(xMin=-3, xMax=3, yMin=-2, yMax=2)\nA = (1, 1)")
        f.marqueeSelect(-5, -4, 5, 4)                        // 有限的整个框住就选中
        #expect(f.names(f.selection) == ["ax", "A"])
        f.marqueeSelect(-2, -4, 5, 4)
        #expect(f.names(f.selection) == ["A"])
    }

    @Test func selectAllIncludesAxes() throws {
        let e = try makeEditor("ax = axes()\nA = (1, 1)\nB = (2, 2) [hidden]")
        e.selectAll()
        #expect(e.names(e.selection) == ["ax", "A"])         // 不含隐藏的，也不含内部的轴线
        e.run(EditorCommand.invertSelection)
        #expect(e.selection.isEmpty)
        e.selectAll()
        let before = e.sketch.view
        e.mouseDown(at: e.point(1, 1), clickCount: 1, shift: false, panning: false)   // 一起拖动：坐标轴不动，点跟着走
        e.mouseDragged(to: e.point(2, 3)); e.mouseUp(at: e.point(2, 3))
        #expect(e.geometry[e.id("A")]!.asPoint!.distance(to: Vec2(2, 3)) < 0.01 && e.sketch.view == before)
        e.selectAll()
        for c in [EditorCommand.toggleLabels, .resetLabels, .toggleLock, .hideSelection, .showAllHidden] { e.selectAll(); e.run(c) }
        e.selectAll()
        e.deleteSelection()
        #expect(e.sketch.objects.map(\.name).filter { $0 != "B" }.isEmpty)
    }
}

@MainActor
@Suite struct Commands {
    @Test func hideTogglesAndUndoes() throws {
        let e = try makeEditor("A = (0, 0)\nB = (1, 0)\ns = segment(A, B)")
        let undo = UndoManager(); undo.groupsByEvent = false
        e.undoManager = undo
        e.selection = [e.id("A"), e.id("s")]
        undo.beginUndoGrouping(); e.run(EditorCommand.hideSelection); undo.endUndoGrouping()
        #expect(e.sketch.objects.filter(\.hidden).map(\.name) == ["A", "s"])
        #expect(e.selection.isEmpty)
        undo.undo()
        #expect(e.sketch.objects.allSatisfy { !$0.hidden })
        e.undoManager = nil
        // “显示隐藏对象”时再按一次是恢复
        e.selection = [e.id("A")]; e.run(EditorCommand.hideSelection)
        e.showHidden = true
        e.selection = [e.id("A")]; e.run(EditorCommand.hideSelection)
        #expect(!e.sketch[e.id("A")]!.hidden)
    }

    @Test func hideWithoutSelectionHidesPoints() throws {
        let e = try makeEditor("A = (0, 0)\nB = (1, 0)\ns = segment(A, B)")
        e.run(EditorCommand.hideSelection)
        #expect(e.sketch.objects.filter(\.hidden).map(\.name) == ["A", "B"])
        e.run(EditorCommand.showAllHidden)
        #expect(e.sketch.objects.allSatisfy { !$0.hidden })
    }

    @Test func labels() throws {
        let e = try makeEditor("A = (0, 0)\nB = (1, 0)\nC = (0, 1)\ns = segment(A, B)\np = polygon(A, B, C)\nang = angleMark(B, A, C)")
        func visible() -> Set<String> { Set(e.sketch.objects.filter(\.label.visible).map(\.name)) }
        e.run(EditorCommand.hideAllLabels)
        #expect(visible().isEmpty)
        e.selection = Set(e.sketch.objects.map(\.id))
        e.run(EditorCommand.toggleLabels)
        #expect(visible() == ["A", "B", "C", "s", "ang"])     // 多边形的名字不显示
        #expect(e.sketch[e.id("ang")]!.labelLatex.contains("angle("))
        e.run(EditorCommand.toggleLabels)
        #expect(visible().isEmpty)
        e.run(EditorCommand.showPointLabels)
        #expect(visible() == ["A", "B", "C"])
    }

    @Test func toggleShowsFirstWhenMixed() throws {
        let e = try makeEditor("A = (0, 0)\nB = (1, 0) [showLabel=false]")
        e.selection = [e.id("A"), e.id("B")]
        e.run(EditorCommand.toggleLabels)
        #expect(e.sketch.objects.allSatisfy { $0.label.visible })
    }

    @Test func relativesAndSelections() throws {
        let e = try makeEditor("A = (0, 0)\nB = (1, 0)\ns = segment(A, B)\nM = midpoint(A, B)\nD = (5, 5)")
        e.selection = [e.id("s")]
        e.run(EditorCommand.selectParents)
        #expect(e.names(e.selection) == ["A", "B"])
        e.run(EditorCommand.selectChildren)
        #expect(e.names(e.selection) == ["s", "M"])
        e.run(EditorCommand.invertSelection)
        #expect(e.names(e.selection) == ["A", "B", "D"])
        e.selection = [e.id("D")]
        e.run(EditorCommand.selectChildren)
        #expect(e.names(e.selection) == ["D"])                // 没有子对象：选择不变
        e.run(EditorCommand.selectSameKind)
        #expect(e.names(e.selection) == ["A", "B", "M", "D"])
    }

    @Test func lockOnlyFreeObjects() throws {
        let e = try makeEditor("A = (0, 0)\nB = (1, 0)\nM = midpoint(A, B)")
        e.selection = Set(e.sketch.objects.map(\.id))
        e.run(EditorCommand.toggleLock)
        #expect(e.sketch.objects.filter(\.locked).map(\.name) == ["A", "B"])
        e.run(EditorCommand.toggleLock)
        #expect(e.sketch.objects.allSatisfy { !$0.locked })
    }

    @Test func emptySketchIsSafe() throws {
        let e = try makeEditor("")
        // 会弹出存储窗口、会碰系统剪贴板的不跑；“坐标系”本来就是在空白画板上插入坐标系
        for c in EditorCommand.allCases where ![.insertImage, .exportPDF, .exportPNG, .exportSVG, .exportWSD, .copyPDF, .copySVG, .toggleAxes].contains(c) { e.run(c) }
        #expect(e.sketch.objects.isEmpty)
    }
}

@MainActor
@Suite struct SettingsBehaviour {
    @Test func returnToSelect() throws {
        for on in [false, true] {
            let e = try makeEditor("")
            e.settings.value.returnToSelect = on
            e.tool = .segment
            e.mouseDown(at: e.point(0, 0), clickCount: 1, shift: false, panning: false)
            e.mouseUp(at: e.point(0, 0))
            #expect(e.tool == .segment && e.pending.count == 1)   // 才点了一个端点
            e.mouseDown(at: e.point(3.2, 1.3), clickCount: 1, shift: false, panning: false)
            e.mouseUp(at: e.point(3.2, 1.3))
            #expect(e.tool == (on ? .select : .segment))
            #expect(e.sketch.objects.map(\.kind) == [.point, .point, .line])
        }
    }

    @Test func snapSettings() throws {
        func drag(_ body: (inout AppSettings) -> Void) throws -> Vec2 {
            let e = try makeEditor("ax = axes()\nA = (2.3, 2.4)\nB = (-4, -3)")
            body(&e.settings.value)
            e.mouseDown(at: e.point(2.3, 2.4), clickCount: 1, shift: false, panning: false)
            e.mouseDragged(to: e.point(3.08, 3.06))
            e.mouseUp(at: e.point(3.08, 3.06))
            return e.geometry[e.id("A")]!.asPoint!
        }
        let on = try drag { _ in }
        #expect(on.distance(to: Vec2(3, 3)) < 1e-6)
        let off = try drag { $0.snapGrid = false; $0.snapAxes = false; $0.snapAlign = false; $0.snapAttach = false }
        #expect(off.distance(to: Vec2(3.08, 3.06)) < 1e-6)
        let weak = try drag { $0.snapStrength = 0.25 }
        #expect(weak.distance(to: Vec2(3, 3)) > 0.01)
    }

    @Test func attachSetting() throws {
        for on in [true, false] {
            let e = try makeEditor("A = (-2, 0)\nB = (2, 0)\nl = line(A, B)\nP = (0.7, 2)")
            e.settings.value.snapAttach = on
            e.settings.value.snapAlign = false
            e.mouseDown(at: e.point(0.7, 2), clickCount: 1, shift: false, panning: false)
            e.mouseDragged(to: e.point(0.7, 0.08))
            e.mouseUp(at: e.point(0.7, 0.08))
            #expect(e.sketch[e.id("P")]!.definition.isFree == !on)
        }
    }

    @Test func storedSettingsSurviveBadData() {
        let s = AppSettings(merging: ["returnToSelect": true, "snapStrength": "坏的", "没有这一项": 1])
        #expect(s.returnToSelect && s.snapStrength == 1)
        #expect(AppSettings(merging: ["snapStrength": 99.0]).snapStrength == 3)
        let d = scratchDefaults()
        SettingsStore(defaults: d).value.haptics = false
        #expect(SettingsStore(defaults: d).value.haptics == false)
    }
}

@MainActor extension EditorModel {
    func click(_ x: Double, _ y: Double, shift: Bool = false, command: Bool = false) {
        mouseDown(at: point(x, y), clickCount: 1, shift: shift, command: command, panning: false)
        mouseUp(at: point(x, y))
    }
    /// 像 App 里一样，每次操作是一个撤销组
    func grouped(_ body: () -> Void) {
        undoManager!.beginUndoGrouping(); body(); undoManager!.endUndoGrouping()
    }
}

@MainActor
@Suite struct MultiSelect {
    let script = "A = (0, 0)\nB = (2, 0)\nC = (4, 0)\nD = (4, 3)"

    @Test func commandAndShiftToggle() throws {
        for useCommand in [true, false] {
            let e = try makeEditor(script)
            func c(_ x: Double) { e.click(x, 0, shift: !useCommand, command: useCommand) }
            e.click(0, 0); c(2); c(4)
            #expect(e.names(e.selection) == ["A", "B", "C"])
            c(2)
            #expect(e.names(e.selection) == ["A", "C"])
            e.click(0, 0)                                   // 不按键点其中一个：只剩它
            #expect(e.names(e.selection) == ["A"])
            e.click(-5, -5, shift: !useCommand, command: useCommand)
            #expect(!e.selection.isEmpty)                   // 按着键点空白不清空
            e.click(-5, -5)
            #expect(e.selection.isEmpty)
        }
    }

    @Test func jitterIsNotADrag() throws {
        let e = try makeEditor(script)
        e.click(0, 0)
        let p = e.point(2, 0)
        e.mouseDown(at: p, clickCount: 1, shift: false, command: true, panning: false)
        e.mouseDragged(to: CGPoint(x: p.x + 2, y: p.y + 1))
        e.mouseUp(at: CGPoint(x: p.x + 2, y: p.y + 1))
        #expect(e.names(e.selection) == ["A", "B"])
        #expect(e.geometry[e.id("B")]!.asPoint! == Vec2(2, 0))
    }

    @Test func commandDragMovesSelectionWithoutToggling() throws {
        let e = try makeEditor(script)
        e.settings.value.snapAlign = false
        e.click(0, 0); e.click(2, 0, command: true)
        e.mouseDown(at: e.point(2, 0), clickCount: 1, shift: false, command: true, panning: false)
        e.mouseDragged(to: e.point(2.5, 1.5))
        e.mouseUp(at: e.point(2.5, 1.5))
        #expect(e.names(e.selection) == ["A", "B"])
        #expect(e.geometry[e.id("A")]!.asPoint!.distance(to: Vec2(0.5, 1.5)) < 0.05)
        #expect(e.geometry[e.id("C")]!.asPoint! == Vec2(4, 0))
    }

    @Test func commandMarqueeInverts() throws {
        let e = try makeEditor(script)
        e.click(2, 0)
        func box(command: Bool) {
            e.mouseDown(at: e.point(1, -1), clickCount: 1, shift: !command, command: command, panning: false)
            e.mouseDragged(to: e.point(5, 1)); e.mouseUp(at: e.point(5, 1))
        }
        box(command: true)
        #expect(e.names(e.selection) == ["C"])
        box(command: false)
        #expect(e.names(e.selection) == ["B", "C"])
    }

    @Test func doubleClickMustBeInOnePlace() throws {
        let e = try makeEditor(script)
        e.click(-5, -5)
        e.mouseDown(at: e.point(0, 0), clickCount: 2, shift: false, panning: false)   // 快速点两个不同的地方
        e.mouseUp(at: e.point(0, 0))
        #expect(e.editRequest == nil && e.names(e.selection) == ["A"])
        e.mouseDown(at: e.point(0, 0), clickCount: 2, shift: false, panning: false)
        e.mouseUp(at: e.point(0, 0))
        #expect(e.editRequest != nil)
    }

    @Test func doubleCommandClickDoesNotOpenEditor() throws {
        let e = try makeEditor(script)
        e.mouseDown(at: e.point(0, 0), clickCount: 2, shift: false, command: true, panning: false)
        e.mouseUp(at: e.point(0, 0))
        #expect(e.editRequest == nil)
    }
}

@MainActor
@Suite struct StepBack {
    @Test func removesTheWrongPoint() throws {
        let e = try makeEditor("A = (0, 0)")
        e.tool = .segment
        e.click(3.3, 2.2)
        #expect(e.pending.count == 1 && e.sketch.objects.count == 2)
        #expect(e.stepBack())
        #expect(e.pending.isEmpty && e.sketch.objects.map(\.name) == ["A"] && e.tool == .segment)
        #expect(!e.stepBack())
        e.click(0, 0)                                        // 点的是已有的点：退回时不能删掉它
        #expect(e.stepBack())
        #expect(e.pending.isEmpty && e.sketch.objects.map(\.name) == ["A"])
    }

    @Test func polygonStepByStep() throws {
        let e = try makeEditor("")
        e.tool = .polygon
        e.click(0.3, 0.4); e.click(3.2, 0.3); e.click(3.1, 2.7)
        e.stepBack()
        #expect(e.pending.count == 2 && e.sketch.objects.count == 2)
        e.click(1.1, 3.3); e.click(0.3, 0.4)                 // 换个位置，闭合
        #expect(e.sketch.objects.filter { $0.kind == .polygon }.count == 1 && e.pending.isEmpty)
        #expect(!e.stepBack())                               // 画完了就不再退
    }

    @Test func withUndoManagerLeavesNoLeftovers() throws {
        let e = try makeEditor("A = (0, 0)")
        let u = UndoManager(); u.groupsByEvent = false
        e.undoManager = u
        e.tool = .segment
        e.grouped { e.click(3.3, 2.2) }
        e.stepBack()
        #expect(e.sketch.objects.map(\.name) == ["A"] && e.pending.isEmpty && !u.canUndo)
        // 中途 ⌘Z，再右键
        e.tool = .polygon
        e.grouped { e.click(3.3, 2.2) }
        e.grouped { e.click(5.3, 2.2) }
        u.undo()
        #expect(e.pending.count == 1)
        e.stepBack()
        #expect(e.pending.isEmpty && e.sketch.objects.map(\.name) == ["A"])
    }

    @Test func editsInBetweenSurvive() throws {
        let e = try makeEditor("A = (0, 0)")
        e.tool = .segment
        e.click(3.3, 2.2)
        e.edit([e.id("A")], action: "颜色") { $0.style.color = .red }
        e.stepBack()
        #expect(e.sketch.objects.map(\.name) == ["A"] && e.sketch.objects[0].style.color == .red)
    }

    @Test func transformSources() throws {
        let e = try makeEditor("A = (0, 0)\nB = (2, 0)")
        e.tool = .rotate
        e.click(0, 0)
        #expect(!e.transformSources.isEmpty)
        #expect(e.stepBack() && e.transformSources.isEmpty && e.sketch.objects.count == 2)
    }

    @Test func nothingToDoInSelectTool() throws {
        let e = try makeEditor("A = (0, 0)")
        e.click(0, 0)
        #expect(!e.stepBack() && e.selection.count == 1)
    }

    /// 右键事件：没动是退回，拖动是平移
    @Test func rightClickVersusRightDrag() throws {
        _ = NSApplication.shared
        let e = try makeEditor("A = (0, 0)")
        let canvas = CanvasNSView(editor: e)
        canvas.frame = NSRect(x: 0, y: 0, width: 1000, height: 800)
        let window = NSWindow(contentRect: canvas.frame, styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = canvas
        func ev(_ t: NSEvent.EventType, _ x: CGFloat, _ y: CGFloat) -> NSEvent {
            NSEvent.mouseEvent(with: t, location: NSPoint(x: x, y: y), modifierFlags: [], timestamp: 0, windowNumber: window.windowNumber,
                               context: nil, eventNumber: 0, clickCount: 1, pressure: 1)!
        }
        e.tool = .segment
        e.click(3.3, 2.2)
        let center = e.sketch.view.center
        canvas.rightMouseDown(with: ev(.rightMouseDown, 300, 300))
        canvas.rightMouseDragged(with: ev(.rightMouseDragged, 380, 340))
        canvas.rightMouseUp(with: ev(.rightMouseUp, 380, 340))
        #expect(e.pending.count == 1 && e.sketch.view.center != center)
        let moved = e.sketch.view.center
        canvas.rightMouseDown(with: ev(.rightMouseDown, 300, 300))
        canvas.rightMouseDragged(with: ev(.rightMouseDragged, 301, 301))
        canvas.rightMouseUp(with: ev(.rightMouseUp, 301, 301))
        #expect(e.pending.isEmpty && e.sketch.objects.count == 1 && e.sketch.view.center == moved)
    }
}

/// 真的窗口、真的输入框：改完名字点画布或按回车都要生效
@MainActor
@Suite(.serialized) struct RenameInInspector {
    struct Host: View {
        @ObservedObject var editor: EditorModel
        var body: some View {
            VStack {
                if let o = editor.selectedObjects.first, editor.selection.count == 1 {
                    NameField(editor: editor, object: .init(id: o.id, name: o.name)).id(o.id)
                }
            }
            .frame(width: 200, height: 60)
        }
    }

    func run(_ script: String, select: String, type text: String, then finish: (EditorModel, NSWindow) -> Void) async throws -> EditorModel {
        _ = NSApplication.shared
        let e = try makeEditor(script)
        e.selection = [e.id(select)]
        let window = NSWindow(contentRect: NSRect(x: -3000, y: -3000, width: 200, height: 60), styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        let host = NSHostingView(rootView: Host(editor: e))
        window.contentView = host
        window.makeKeyAndOrderFront(nil)
        // 分几次等：别的测试占着主线程时，窗口也轮得到处理事件
        func settle() async { for _ in 0..<6 { try? await Task.sleep(nanoseconds: 40_000_000) } }
        await settle()
        func find(_ v: NSView) -> NSTextField? { (v as? NSTextField) ?? v.subviews.lazy.compactMap(find).first }
        let field = try #require(find(host))
        window.makeFirstResponder(field)
        await settle()
        let ed = try #require(window.firstResponder as? NSTextView)
        ed.selectAll(nil)
        ed.insertText(text, replacementRange: ed.selectedRange())
        await settle()
        finish(e, window)
        await settle()
        window.orderOut(nil)
        return e
    }

    @Test func clickOnCanvasCommits() async throws {
        let e = try await run("A = (0, 0)\nD = (2, 0)", select: "D", type: "P") { e, _ in e.click(-5, -5) }
        #expect(e.sketch.objects.map(\.name) == ["A", "P"] && e.selection.isEmpty)
    }

    @Test func clickOnAnotherObjectCommits() async throws {
        let e = try await run("A = (0, 0)\nD = (2, 0)", select: "D", type: "P") { e, _ in
            // 直接拖另一个点：改名不能被拖动的旧快照盖掉
            e.mouseDown(at: e.point(0, 0), clickCount: 1, shift: false, panning: false)
            e.mouseDragged(to: e.point(-3, -2)); e.mouseUp(at: e.point(-3, -2))
        }
        #expect(e.sketch.objects.map(\.name) == ["A", "P"])
        #expect(e.geometry[e.id("A")]!.asPoint!.distance(to: Vec2(-3, -2)) < 0.3)
    }

    @Test func enterCommitsAndSwaps() async throws {
        let e = try await run("A = (0, 0)\nC = (1, 1)\nD = (2, 0)", select: "D", type: "C") { _, w in
            (w.firstResponder as? NSTextView)?.insertNewline(nil)
        }
        #expect(e.sketch.objects.map(\.name) == ["A", "D", "C"])
    }

    @Test func emptyNameIsRejected() async throws {
        let e = try await run("A = (0, 0)", select: "A", type: " ") { e, _ in e.click(-5, -5) }
        #expect(e.sketch.objects.map(\.name) == ["A"])
    }

    @Test func sliderNamesAreProtected() throws {
        let e = try makeEditor("A = (0, 0)")
        e.insertSlider(at: Vec2(-4, 0), name: "a", min: 0, max: 5, step: 0.1, value: 1)
        #expect(!e.rename(e.id("A"), to: "a") && !e.rename(e.id("a"), to: "A") && !e.rename(e.id("a"), to: "x"))
        #expect(e.rename(e.id("a"), to: "k") && e.sketch.objects.map(\.name) == ["A", "k"])
    }
}

@MainActor
@Suite struct PlainDragKeepsGroup {
    @Test func dragOneOfSeveral() throws {
        let e = try makeEditor("A = (0, 0)\nB = (2, 0)")
        e.settings.value.snapAlign = false
        e.click(0, 0); e.click(2, 0, command: true)
        e.mouseDown(at: e.point(0, 0), clickCount: 1, shift: false, panning: false)
        e.mouseDragged(to: e.point(0.5, 1)); e.mouseUp(at: e.point(0.5, 1))
        #expect(e.selection.count == 2 && e.geometry[e.id("B")]!.asPoint!.distance(to: Vec2(2.5, 1)) < 0.05)
    }
}
