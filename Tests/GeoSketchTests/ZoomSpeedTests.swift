import Testing
import AppKit
import SwiftUI
import GeoKernel
@testable import GeoSketch

private final class FarWindow: NSWindow {
    override func constrainFrameRect(_ r: NSRect, to screen: NSScreen?) -> NSRect { r }
}

/// 主线程真正占用处理器的时间（毫秒）：不算等屏幕刷新、等别的程序
private func busy() -> Double { Double(clock_gettime_nsec_np(CLOCK_THREAD_CPUTIME_ID)) / 1e6 }

/// 和 DocumentGroup 一样：文档每次变化都重新生成一遍 ContentView
private struct DocumentWindow: View {
    @ObservedObject var document: SketchDocument
    var body: some View { ContentView(document: document).equatable() }
}

/// 整个窗口里缩放、框选一步要多久（只在 SPEED=1 swift test --filter ZoomSpeedTests 时跑）。
/// 机器忙闲能差几倍，只拿同一轮里的“对照”比
@MainActor @Suite(.serialized) struct ZoomSpeedTests {
    static let figure = """
    ax = axes()
    O = (0,0)
    P = (3,0)
    c = circle(O,P)
    A = pointOnCircle(c, 1)
    B = pointOnCircle(c, 2.5)
    C = pointOnCircle(c, 4.2)
    t = polygon(A,B,C)
    M = midpoint(A,B)
    l = line(O,M)
    f = function("x^2/4-1")
    g = function("sin(x)+2")
    s = segment(A,C)
    H = foot(B,s)
    h = segment(B,H)
    """

    @Test func measure() async throws {
        guard ProcessInfo.processInfo.environment["SPEED"] != nil else { return }
        let set = SettingsStore.shared, was = set.value, d = UserDefaults.standard, seen = d.string(forKey: GuideStep.key)
        GuideStep.markShown(); set.value = AppSettings()
        defer { set.value = was; if seen == nil { d.removeObject(forKey: GuideStep.key) }; d.removeObject(forKey: InputArea.openKey) }
        var script = Self.figure
        for i in 0..<Int(ProcessInfo.processInfo.environment["MORE"] ?? "0")! {
            script += "\nX\(i) = (\(Double(i % 10) * 0.7 - 3), \(Double(i / 10) - 3))\nk\(i) = circleRadius(X\(i), \"0.4\")"
        }
        let doc = SketchDocument(sketch: Sketch(objects: try ConstructionScript.parse(script)))
        let size = CGSize(width: 1440, height: 860)
        let win = FarWindow(contentRect: CGRect(origin: CGPoint(x: -20000, y: -20000), size: size), styleMask: [.titled, .resizable, .fullSizeContentView], backing: .buffered, defer: false)
        let host = NSHostingController(rootView: DocumentWindow(document: doc)); host.sceneBridgingOptions = [.toolbars]
        win.isReleasedWhenClosed = false; win.contentViewController = host; win.level = NSWindow.Level(rawValue: -1)
        win.setFrame(CGRect(origin: CGPoint(x: -20000, y: -20000), size: size), display: true); win.orderBack(nil)
        for _ in 0..<50 where EditorModel.current?.sketch != doc.sketch { try await Task.sleep(for: .milliseconds(100)) }
        let e = try #require(EditorModel.current)
        func settle() { RunLoop.main.run(mode: .default, before: Date()); win.layoutIfNeeded(); win.displayIfNeeded(); CATransaction.flush() }
        func time(_ name: String, _ n: Int = 40, _ step: (Int) -> Void) {
            for _ in 0..<20 { settle() }
            var t: [Double] = []
            for i in 0..<n { let a = busy(); step(i); settle(); t.append(busy() - a) }
            t.sort()
            print("SPEED", name.padding(toLength: 26, withPad: " ", startingAt: 0), String(format: "中位 %6.1f  最慢 %6.1f ms", t[n / 2], t[n - 1]))
        }
        let zoom = { (i: Int) in e.zoom(by: i % 20 < 10 ? 1.04 : 1 / 1.04, around: CGPoint(x: 300, y: 300)) }
        let ids = { (n: [String]) in Set(e.sketch.objects.filter { n.contains($0.name) }.map(\.id)) }
        try await Task.sleep(for: .milliseconds(800))
        for open in [false, true] {
            e.inputArea?.isOpen = open
            try await Task.sleep(for: .milliseconds(600))
            let tag = open ? "输入区开 " : "输入区关 "
            e.selection = []; time(tag + "缩放 没选", 40, zoom)
            // 原来的做法：每一步都重建一次面板
            e.selection = ids(["c"]); time(tag + "对照：每步刷新面板") { zoom($0); e.objectWillChange.send() }
            for n in ["c", "t"] { e.selection = ids([n]); time(tag + "缩放 选" + n, 40, zoom) }
            e.selection = ids(["A", "B", "C"]); time(tag + "缩放 选3点", 40, zoom)
            e.selectAll(); time(tag + "缩放 全选", 40, zoom)
            e.selection = ids(["c"]); time(tag + "平移 选圆") { e.pan(byScreen: CGSize(width: $0 % 20 < 10 ? 5 : -5, height: 0)) }
            e.selection = []
            let order = e.sketch.objects.filter { $0.kind != .axes && !$0.hidden }.map(\.id)
            time(tag + "逐个加选", min(40, order.count)) { e.selection.insert(order[$0]) }
            e.selection = []
            e.mouseDown(at: CGPoint(x: 5, y: 5), clickCount: 1, shift: false, panning: false)
            time(tag + "框选") { e.mouseDragged(to: CGPoint(x: 5 + Double($0) * 25, y: 5 + Double($0) * 20)) }
            let up = busy(); e.mouseUp(at: CGPoint(x: 980, y: 785)); settle()
            print("SPEED", tag + "框选松手", String(format: "%.1f ms", busy() - up), "选中", e.selection.count)
            // 拖：点（圆跟着变大小）；一下一下点着换选
            let at = { (n: String) in e.viewport.toScreen(e.geometry[e.id(n)]!.asPoint!) }
            e.selection = []; e.zoomToFit(); let p = at("P")
            e.mouseDown(at: p, clickCount: 1, shift: false, panning: false)
            time(tag + "拖圆上的点") { e.mouseDragged(to: CGPoint(x: p.x + Double($0) * 2, y: p.y)) }
            e.mouseUp(at: CGPoint(x: p.x + 80, y: p.y)); e.undoManager?.undo()
            e.selection = []
            let names = ["A", "B", "C", "O", "M", "H"], spots = names.map(at)
            time(tag + "按下 ⇧ 加选", 6) { e.mouseDown(at: spots[$0], clickCount: 1, shift: true, panning: false) }
            e.mouseUp(at: spots[5]); e.selection = []
            time(tag + "整个一下 ⇧ 点", 6) { e.mouseDown(at: spots[$0], clickCount: 1, shift: true, panning: false); settle(); e.mouseUp(at: spots[$0]) }
            e.selection = [e.id("A")]
            time(tag + "方向键微调") { e.nudge(by: CGSize(width: $0 % 2 == 0 ? 1 : -1, height: 0)) }
            e.selection = []
            time(tag + "鼠标划过对象", 24) { e.mouseMoved(to: $0 % 2 == 0 ? spots[$0 % 6] : CGPoint(x: 3, y: 3)) }
        }
        // 只是画布、只是求解各占多少
        e.selection = ids(["c"])
        func plain(_ n: String, _ f: () -> Void) { let a = busy(); for _ in 0..<20 { f() }; print("SPEED 单项", n, String(format: "%.2f ms", (busy() - a) / 20)) }
        plain("求解") { _ = Solver.solve(e.sketch) }
        plain("输入区的行") { _ = e.sketch.inputRows(e.solved) }
        plain("标签排布") { zoom(0); _ = e.labelLayout }
        win.close()
    }

    /// 每块面板单独重建一次要多久
    @Test func panels() async throws {
        guard ProcessInfo.processInfo.environment["SPEED"] != nil else { return }
        let set = SettingsStore.shared, was = set.value
        set.value = AppSettings(); defer { set.value = was }
        let e = EditorModel(document: SketchDocument(sketch: Sketch(objects: try ConstructionScript.parse(Self.figure))))
        let area = InputArea(e); e.inputArea = area
        let ids = { (n: [String]) in Set(e.sketch.objects.filter { n.contains($0.name) }.map(\.id)) }
        func time(_ name: String, _ w: CGFloat, _ h: CGFloat, _ v: some View) async throws {
            let host = NSHostingView(rootView: v)
            let win = FarWindow(contentRect: CGRect(x: -20000, y: -20000, width: w, height: h), styleMask: [.borderless], backing: .buffered, defer: false)
            win.isReleasedWhenClosed = false; win.contentView = host; win.level = NSWindow.Level(rawValue: -1); win.orderBack(nil)
            try await Task.sleep(for: .milliseconds(400))
            func settle() { RunLoop.main.run(mode: .default, before: Date()); win.layoutIfNeeded(); win.displayIfNeeded(); CATransaction.flush() }
            for _ in 0..<10 { settle() }
            var t: [Double] = []
            for _ in 0..<30 { let a = busy(); e.objectWillChange.send(); settle(); t.append(busy() - a) }
            t.sort(); print("SPEED 面板", name, String(format: "%.1f ms", t[15])); win.close()
        }
        e.selection = []
        try await time("空", 200, 200, Text("a"))
        try await time("工具栏", 118, 800, ToolPalette(editor: e, showsAll: .constant(false)))
        try await time("状态栏", 900, 30, StatusBar(editor: e, status: e.status))
        try await time("输入区", 288, 800, InputAreaView(editor: e, area: area))
        try await time("样式菜单", 100, 30, StyleMenu(editor: e))
        for n in [[], ["c"], ["t"], ["f"], ["A"], ["A", "B", "C"], ["c", "f", "t"]] {
            e.selection = ids(n)
            try await time("属性栏 " + (n.isEmpty ? "没选" : n.joined()), 280, 800, PropertiesView(editor: e))
        }
    }

    /// 三维画板：转动、缩放、拖点
    @Test func space() async throws {
        guard ProcessInfo.processInfo.environment["SPEED"] != nil else { return }
        let set = SettingsStore.shared, was = set.value
        GuideStep.markShown(); set.value = AppSettings(); defer { set.value = was }
        let doc = SketchDocument.fresh3D(), e = SpaceEditorModel(document: doc)
        let ids = (0..<8).map { i in e.create(.point(x: "\(i % 2 * 2)", y: "\(i / 2 % 2 * 2)", z: "\(i / 4 * 2)"), action: "点") }
        let size = CGSize(width: 1440, height: 860)
        let win = FarWindow(contentRect: CGRect(origin: CGPoint(x: -20000, y: -20000), size: size), styleMask: [.borderless], backing: .buffered, defer: false)
        win.isReleasedWhenClosed = false; win.level = NSWindow.Level(rawValue: -1)
        // 属性栏单独放：窗口里的 editor 是 SpaceContentView 自己建的，拿不到
        win.contentView = NSHostingView(rootView: HStack(spacing: 0) { SpaceToolPalette(editor: e); SpaceInspectorView(editor: e).frame(width: 280) })
        win.orderBack(nil); e.viewSize = size
        try await Task.sleep(for: .milliseconds(500))
        func settle() { RunLoop.main.run(mode: .default, before: Date()); win.layoutIfNeeded(); win.displayIfNeeded(); CATransaction.flush() }
        func time(_ name: String, _ step: (Int) -> Void) {
            for _ in 0..<10 { settle() }
            var t: [Double] = []
            for i in 0..<40 { let a = busy(); step(i); settle(); t.append(busy() - a) }
            t.sort(); print("SPEED 三维", name, String(format: "中位 %.1f  最慢 %.1f ms", t[20], t[39]))
        }
        for (n, pick) in [("没选", Set<UUID>()), ("选一个点", [ids[0]]), ("选 8 个点", Set(ids))] {
            e.selection = pick
            time(n + "，转动") { _ in e.rotate(dx: 3, dy: 1) }
            time(n + "，对照：每步刷新面板") { _ in e.rotate(dx: 3, dy: 1); e.objectWillChange.send() }
        }
        win.close()
    }
}
