import AppKit
import Foundation
import GeoKernel
import SwiftUI
import Testing
@testable import GeoSketch

/// 第 27 批：浮窗、两边的宽度、只看画布（规则在 BoardPanels，界面只照着画）
@MainActor @Suite(.serialized) struct Batch27Tests {
    @Test func floatsStayInside() {
        let d = scratchDefaults(), p = BoardPanels(defaults: d), big = CGSize(width: 900, height: 700), bar = CGSize(width: 700, height: 60)
        p.toggle("构造")
        #expect(p.isOpen("构造") && !p.isOpen("变换"))
        // 拖到右下角外面：停在角上；窗口变小还在角上
        p.put("构造", at: CGPoint(x: 5000, y: 5000), canvas: big, bar: bar)
        for c in [big, CGSize(width: 1400, height: 400), CGSize(width: 720, height: 300)] {
            let o = p.origin("构造", canvas: c, bar: bar)
            #expect(o.x + bar.width <= c.width - 8 + 0.5 && abs(o.y + bar.height - (c.height - 8)) < 1)
        }
        // 放在哪就在哪
        p.put("构造", at: CGPoint(x: 100, y: 200), canvas: big, bar: bar)
        #expect(p.origin("构造", canvas: big, bar: bar) == CGPoint(x: 100, y: 200))
        // 两条默认不叠在一起
        let q = BoardPanels(defaults: scratchDefaults()), a = q.origin("构造", canvas: CGSize(width: 800, height: 560), bar: bar), b = q.origin("变换", canvas: CGSize(width: 800, height: 560), bar: bar)
        #expect(b.y >= a.y + bar.height)
        // 重新打开软件：位置记得，开没开不记
        let again = BoardPanels(defaults: d)
        #expect(again.value == p.value)
        again.toggleBare(); again.start()
        #expect(!again.isOpen("构造") && !again.bare && again.spot("构造") == p.spot("构造"))
        p.reload()
        #expect(!p.isOpen("构造"))
    }

    @Test func rowsKeepEveryTool() {
        for m in Tool.menus {
            let all = m.groups.flatMap { $0 }
            for fit in 3...12 {
                let r = BoardPanels.rows(m.groups, fit: fit)
                #expect(r.flatMap { $0.flatMap { $0 } } == all)
                #expect(r.allSatisfy { $0.reduce(0) { $0 + $1.count } <= fit && !$0.isEmpty && $0.allSatisfy { !$0.isEmpty } })
            }
            #expect(BoardPanels.rows(m.groups, fit: 20).count == 1)
        }
    }

    @Test func widths() {
        let p = BoardPanels(defaults: scratchDefaults())
        #expect(p.input(in: 2000) == 288)
        p.setInput(9000); #expect(p.value.input == 520 && p.input(in: 700) == 300 && p.input(in: 500) == 240)
        p.setInput(1); #expect(p.value.input == 240)
        p.setSide(1000); #expect(p.value.side == 420)
    }

    @Test func escapeLeavesCanvasOnly() throws {
        let panels = BoardPanels.shared, was = panels.bare
        defer { if panels.bare != was { panels.toggleBare() } }
        if panels.bare { panels.toggleBare() }
        let e = try makeEditor("A = (0,0)")
        e.run(.canvasOnly)
        #expect(panels.bare)
        #expect(ShortcutStore(defaults: scratchDefaults()).combo(.canvasOnly) == KeyCombo("f", [.command, .option]))
        let v = CanvasNSView(editor: e)
        func esc() { v.keyDown(with: NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0, windowNumber: 0, context: nil, characters: "\u{1b}", charactersIgnoringModifiers: "\u{1b}", isARepeat: false, keyCode: 53)!) }
        e.tool = .segment; esc()
        #expect(panels.bare && e.tool == .select)
        e.selection = [e.id("A")]; esc()
        #expect(panels.bare && e.selection.isEmpty)
        esc()
        #expect(!panels.bare)
    }

    /// SHOTS27=<目录>：整个窗口的截图，看排版用
    @Test func pictures27() async throws {
        guard let dir = ProcessInfo.processInfo.environment["SHOTS27"] else { return }
        let set = SettingsStore.shared, ws = WorkspaceStore.shared, panels = BoardPanels.shared, was = (set.value, ws.currentID)
        GuideStep.markShown()
        defer { set.value = was.0; ws.currentID = was.1; panels.start() }
        ws.currentID = "builtin.standard"; set.value = AppSettings()
        let tri = "A = (-1,3)\nB = (-3,-1)\nC = (3,-1)\nt = polygon(A,B,C)\nk = circle3(A,B,C)"
        func shot(_ name: String, _ size: CGSize = CGSize(width: 1280, height: 800), dark: Bool = false, script: String? = nil, space: Bool = false, before: () -> Void = {}, after: (EditorModel) -> Void = { _ in }) async throws {
            panels.start(); before()
            UserDefaults.standard.set("0", forKey: InputArea.openKey)
            let doc = space ? SketchDocument.fresh3D() : SketchDocument(sketch: Sketch(objects: try ConstructionScript.parse(script ?? tri)))
            let host = NSHostingController(rootView: space ? AnyView(SpaceContentView(document: doc)) : AnyView(ContentView(document: doc)))
            host.sceneBridgingOptions = [.toolbars]
            let win = HiddenWindow(contentRect: CGRect(origin: CGPoint(x: -20000, y: -20000), size: size), styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView], backing: .buffered, defer: false)
            win.isReleasedWhenClosed = false; win.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
            win.contentViewController = host; win.title = "图纸 1"; win.toolbarStyle = .unified; win.level = NSWindow.Level(rawValue: -1)
            win.setFrame(CGRect(origin: CGPoint(x: -20000, y: -20000), size: size), display: true); win.orderBack(nil)
            for _ in 0..<50 where !space && EditorModel.current?.sketch != doc.sketch { try await Task.sleep(for: .milliseconds(100)) }
            after(try #require(EditorModel.current))
            try await Task.sleep(for: .milliseconds(900))
            let v = try #require(win.contentView?.superview), rep = try #require(v.bitmapImageRepForCachingDisplay(in: v.bounds))
            v.cacheDisplay(in: v.bounds, to: rep)
            try #require(rep.representation(using: .png, properties: [:])).write(to: URL(fileURLWithPath: dir + "/27-" + name + ".png"))
            win.close()
        }
        func both() { panels.toggle("构造"); panels.toggle("变换") }
        try await shot("float", before: both) { $0.tool = .perpBisector }
        try await shot("float-small", CGSize(width: 860, height: 600), dark: true, before: both)
        try await shot("input", script: "ax = axes()\nf = function(\"x^2-2x-1\")\nA = (1,2)") { $0.inputArea?.isOpen = true }
        try await shot("input-narrow", CGSize(width: 1100, height: 720), before: { panels.setInput(400) }) { $0.inputArea?.isOpen = true }
        panels.setInput(288)
        try await shot("bare", before: { panels.toggle("构造") }) { $0.run(.canvasOnly) }
        try await shot("manage") { _ in ws.beginManaging() }
        ws.endManaging(); ws.currentID = "builtin.common"
        try await shot("manage-common", CGSize(width: 1000, height: 700), dark: true) { _ in ws.beginManaging() }
        ws.endManaging(); ws.currentID = "builtin.standard"; set.value.toolbarSingle = true
        try await shot("manage-one") { _ in ws.beginManaging() }
        set.value.toolbarSingle = false; ws.endManaging()
        try await shot("panel") { _ in ws.beginManaging(); ws.endManaging() }
        ws.change { $0.update("space") { $0.tools.removeAll { ["net", "ray"].contains($0) } } }
        try await shot("manage-3d", space: true) { _ in ws.beginManaging() }
        ws.endManaging(); ws.change { $0.restore("space") }
    }
}
