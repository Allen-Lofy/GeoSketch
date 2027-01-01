import AppKit
import WebKit
import SwiftUI
import Testing
import GeoKernel
@testable import GeoSketch

@Suite struct KeyCombos {
    @Test func storageRoundTrip() {
        for c in [KeyCombo("p"), KeyCombo("h", .command), KeyCombo("+", [.command, .shift]), KeyCombo("f5"),
                  KeyCombo("left", [.control, .option]), KeyCombo("=", [.control, .option, .shift, .command])] {
            #expect(KeyCombo(stored: c.stored) == c)
        }
        for bad in ["", "cmd+", "cmd+xyz", "P", " "] { #expect(KeyCombo(stored: bad) == nil) }
    }

    @Test func fromEvent() {
        #expect(KeyCombo(keyCode: 4, characters: "h", flags: [.command, .capsLock]) == KeyCombo("h", .command))
        #expect(KeyCombo(keyCode: 4, characters: "H", flags: [.shift]) == KeyCombo("h", .shift))
        #expect(KeyCombo(keyCode: 96, characters: "\u{F708}", flags: [.function]) == KeyCombo("f5"))
        #expect(KeyCombo(keyCode: 200, characters: "\u{F739}", flags: []) == nil)
        #expect(KeyCombo(keyCode: 200, characters: "", flags: []) == nil)
        #expect(KeyCombo("h", [.command, .shift]).display == "⇧⌘H")
    }

    @Test func verdicts() {
        func forbidden(_ c: KeyCombo) -> Bool { if case .forbidden = c.verdict { return true }; return false }
        for c in [KeyCombo("escape"), KeyCombo("space"), KeyCombo("left", .shift), KeyCombo("delete"), KeyCombo("c", .command),
                  KeyCombo("z", [.command, .shift]), KeyCombo("tab", .command), KeyCombo("4", [.command, .shift]), KeyCombo("left", .command)] {
            #expect(forbidden(c), "\(c.display)")
        }
        for c in [KeyCombo("p"), KeyCombo("f2"), KeyCombo("k", .option), KeyCombo("left", [.control, .option])] { #expect(c.verdict == .ok) }
        if case .overrides = KeyCombo("h", .command).verdict {} else { Issue.record("⌘H 应提示会盖掉系统默认") }
    }

    /// 单键放进菜单会让人没法在输入框里打字
    @Test func onlyCommandCombosGoIntoMenus() {
        #expect(KeyCombo("p").menuShortcut == nil)
        #expect(KeyCombo("a", .control).menuShortcut == nil)
        #expect(KeyCombo("h", .command).menuShortcut != nil)
    }

    @Test func defaultsAreValidAndDistinct() {
        let combos = ShortcutAction.all.compactMap(\.defaultCombo)
        #expect(Set(combos).count == combos.count)
        for c in combos { if case .forbidden(let why) = c.verdict { Issue.record("\(c.display) \(why)") } }
        // 设置页列出了每一个动作，且只列一次
        let listed = ShortcutAction.groups.flatMap(\.actions)
        #expect(Set(listed) == Set(ShortcutAction.all) && listed.count == ShortcutAction.all.count)
    }
}

@MainActor
@Suite struct Shortcuts {
    @Test func assignConflictReplaceRestore() {
        let d = scratchDefaults(), s = ShortcutStore(defaults: d)
        let seg = ShortcutAction.tool(.segment), rot = ShortcutAction.tool(.rotate)
        #expect(s.assign(KeyCombo("s"), to: rot) == .conflict(seg))
        #expect(s.combo(seg) == KeyCombo("s") && s.combo(rot) == nil)     // 没确认前不变
        #expect(s.assign(KeyCombo("s"), to: rot, replacing: true) == .done)
        #expect(s.action(for: KeyCombo("s")) == rot && s.combo(seg) == nil)
        let again = ShortcutStore(defaults: d)                             // 重新打开
        #expect(again.action(for: KeyCombo("s")) == rot && again.combo(seg) == nil)
        #expect(again.assign(seg.defaultCombo, to: seg) == .conflict(rot)) // 恢复默认也要先解决冲突
        again.restoreAll()
        #expect(again.combo(seg) == KeyCombo("s") && again.combo(rot) == nil && !again.hasChanges)
        #expect(ShortcutStore(defaults: d).combo(seg) == KeyCombo("s"))
    }

    @Test func clearAndForbid() {
        let s = ShortcutStore(defaults: scratchDefaults())
        s.assign(nil, to: .tool(.point))
        #expect(s.combo(Tool.point) == nil && s.action(for: KeyCombo("p")) == nil)
        if case .forbidden = s.assign(KeyCombo("c", .command), to: .tool(.point)) {} else { Issue.record("⌘C 不该能用") }
        s.assign(KeyCombo("p"), to: .tool(.point))
        #expect(!s.hasChanges)
    }

    @Test func loadDropsBadEntries() {
        let s = ShortcutStore(defaults: scratchDefaults())
        s.load(["tool:rotate": "k", "tool:reflect": "k", "tool:nope": "j", "tool:dilate": "cmd+c", "tool:line": "??", "tool:text": "p"], save: false)
        #expect(s.action(for: KeyCombo("k")) == .tool(.rotate) && s.combo(Tool.reflect) == nil && s.combo(Tool.dilate) == nil)
        #expect(s.combo(Tool.line) == KeyCombo("l"))                        // 坏的当没设
        #expect(s.action(for: KeyCombo("p")) == .tool(.text) && s.combo(Tool.point) == nil)
    }

    @Test func typingKeepsItsKeys() {
        #expect(!ShortcutMonitor.accepts(KeyCombo("p"), editingText: true))
        #expect(!ShortcutMonitor.accepts(KeyCombo("a", .control), editingText: true))
        #expect(!ShortcutMonitor.accepts(KeyCombo("k", .option), editingText: true))
        #expect(ShortcutMonitor.accepts(KeyCombo("h", .command), editingText: true))
        #expect(ShortcutMonitor.accepts(KeyCombo("p"), editingText: false))
    }

    /// 真实的按键事件：⌘H 隐藏对象而不是隐藏应用；打字时单键不切换工具；面板打开时不响应
    @Test func dispatch() throws {
        _ = NSApplication.shared
        let e = try makeEditor("A = (0, 0)\nB = (1, 0)")
        let canvas = CanvasNSView(editor: e)
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 400, height: 300), styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        let root = NSView(frame: NSRect(x: 0, y: 0, width: 400, height: 300))
        let field = NSTextField(frame: NSRect(x: 0, y: 0, width: 100, height: 22))
        root.addSubview(canvas); root.addSubview(field)
        window.contentView = root
        let store = ShortcutStore(defaults: scratchDefaults())
        func press(_ ch: String, code: UInt16, _ m: NSEvent.ModifierFlags = [], repeated: Bool = false) -> Bool {
            let ev = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: m, timestamp: 0, windowNumber: window.windowNumber,
                                      context: nil, characters: ch, charactersIgnoringModifiers: ch, isARepeat: repeated, keyCode: code)!
            return ShortcutMonitor.handle(ev, store: store)
        }
        window.makeFirstResponder(canvas)
        e.selection = [e.id("A")]
        #expect(press("h", code: 4, .command))
        #expect(e.sketch[e.id("A")]!.hidden && !e.sketch[e.id("B")]!.hidden)
        #expect(press("p", code: 35) && e.tool == .point)
        #expect(!press("j", code: 38))                                     // 没设的键放行
        #expect(press("h", code: 4, .command, repeated: true))             // 按住不放：吃掉但不重复执行
        #expect(!e.sketch[e.id("B")]!.hidden)

        window.makeFirstResponder(field)
        #expect(window.firstResponder is NSText)
        #expect(!press("s", code: 1) && e.tool == .point)
        #expect(press("h", code: 4, .command))                             // 没选中：隐藏全部点
        #expect(e.sketch[e.id("B")]!.hidden)

        // MathLive 的输入焦点在 WKWebView 中，输入 s 不能切到线段工具。
        let formula = WKWebView(frame: NSRect(x: 0, y: 40, width: 180, height: 44))
        root.addSubview(formula)
        #expect(window.makeFirstResponder(formula))
        #expect(!press("s", code: 1) && e.tool == .point)

        window.makeFirstResponder(canvas)
        ShortcutMonitor.recording = true
        #expect(!press("s", code: 1))
        ShortcutMonitor.recording = false
        store.assign(nil, to: .command(.hideSelection))
        #expect(!press("h", code: 4, .command))                            // 清除后还给系统
    }
}

@MainActor
@Suite struct Workspaces {
    let common = ToolWorkspace.common.id

    @Test func editRenameDeleteRestoreBuiltins() {
        var s = WorkspaceState()
        let n = s.list.count
        s.update(common) { $0.tools.append("harmonic"); $0.name = "我的常用" }
        #expect(s[common]!.name == "我的常用" && s[common]!.tools.contains("harmonic") && s.isModified(common))
        let removed = s.delete("builtin.basic")
        #expect(removed && s.list.count == n - 1 && s["builtin.basic"] == nil)
        s.restoreBuiltins()
        #expect(s.list == ToolWorkspace.builtins && !s.builtinsChanged)
    }

    @Test func changingBackIsNotAModification() {
        var s = WorkspaceState()
        s.update(common) { $0.tools.reverse() }
        #expect(!s.isModified(common))
    }

    @Test func lastOneStays() {
        var s = WorkspaceState()
        for w in s.list where w.fixedSections == 0 { s.delete(w.id) }
        let last = s.delete(s.list[0].id)
        #expect(s.list == [.standard] && !last)
    }

    @Test func namesStayUnique() {
        var s = WorkspaceState()
        let id = s.create(name: "常用", tools: [])
        #expect(s[id]!.name == "常用 2")
        s.update(id) { $0.name = "  " }
        #expect(s[id]!.name == "我的工作区")
        s.update(common) { $0.name = "X" }
        s.update(id) { $0.name = "常用" }
        s.restoreBuiltins()
        #expect(Set(s.list.map(\.name)).count == s.list.count)
    }

    @Test func orderIsKept() {
        var s = WorkspaceState()
        s.order = s.list.map(\.id).reversed()
        #expect(s.list.first!.id == ToolWorkspace.builtins.last!.id)
        let id = s.create(name: "新", tools: [])
        #expect(s.list.last!.id == id)
    }

    @Test func storeMigratesAndPersists() throws {
        let d = scratchDefaults()
        let old = ToolWorkspace(id: "custom.1", name: "旧的", tools: ["point", "不存在的工具"])
        d.set(try JSONEncoder().encode([old]), forKey: "customToolWorkspaces")
        d.set("custom.1", forKey: "toolWorkspace")
        let s = WorkspaceStore(defaults: d)
        #expect(s.current.name == "旧的" && s.current.tools == ["point"])
        s.hide(.point)
        s.change { $0.delete("builtin.solid") }
        let again = WorkspaceStore(defaults: d)
        #expect(again.current.tools.isEmpty && again.state["builtin.solid"] == nil)
        again.change { $0.delete("custom.1") }                             // 删掉正在用的
        #expect(again.current.id == again.all[0].id && again.currentID == again.all[0].id)
    }

    @Test func hideToolInBuiltinEditsIt() {
        let s = WorkspaceStore(defaults: scratchDefaults())
        s.currentID = common
        let n = s.all.count
        s.hide(.circle)
        #expect(s.all.count == n && !s.current.contains(.circle) && s.current.contains(.select))
    }

    @Test func preferencesFileRoundTrip() throws {
        let a = (SettingsStore(defaults: scratchDefaults()), ShortcutStore(defaults: scratchDefaults()), WorkspaceStore(defaults: scratchDefaults()))
        a.0.value.snapGrid = false; a.0.value.snapStrength = 2
        a.1.assign(KeyCombo("k"), to: .tool(.rotate))
        a.2.change { $0.update(common) { $0.name = "改名" }; $0.delete("builtin.basic") }
        let data = try PreferencesFile.encode(settings: a.0, shortcuts: a.1, workspaces: a.2)
        let b = (SettingsStore(defaults: scratchDefaults()), ShortcutStore(defaults: scratchDefaults()), WorkspaceStore(defaults: scratchDefaults()))
        try PreferencesFile.apply(data, settings: b.0, shortcuts: b.1, workspaces: b.2)
        #expect(b.0.value == a.0.value && b.1.overrides == a.1.overrides && b.2.state == a.2.state)
        for bad in ["", "[]", "{\"type\":\"别的\"}", "不是 JSON"] {
            let failed = (try? PreferencesFile.apply(Data(bad.utf8), settings: b.0, shortcuts: b.1, workspaces: b.2)) == nil
            #expect(failed)
        }
        #expect(b.0.value == a.0.value)
    }
}

@Suite struct Colors {
    @Test func hsvRoundTrip() {
        for r in stride(from: 0.0, through: 1, by: 0.25) { for g in stride(from: 0.0, through: 1, by: 0.25) { for b in stride(from: 0.0, through: 1, by: 0.25) {
            let c = HSV(RGBA(r, g, b)).rgba(alpha: 0.5)
            #expect(abs(c.r-r) + abs(c.g-g) + abs(c.b-b) < 1e-9 && c.a == 0.5)
        } } }
    }

    /// 以前的 bug：拖到最右边、拖出边界会变白
    @Test func edgesNeverTurnWhite() {
        for x in [224.0, 225, 500, 1e6] { #expect(ColorEditor.fraction(x, 224) == 1) }
        for x in [-1.0, -500] { #expect(ColorEditor.fraction(x, 224) == 0) }
        #expect(ColorEditor.fraction(10, 0) == 0)
        let red = HSV(h: 1, s: 1, v: 1).rgba(alpha: 1)                     // 色相最右端是红色
        #expect(red == RGBA(1, 0, 0))
        #expect(HSV(h: 0.6, s: 1, v: 1).rgba(alpha: 1).r < 0.5)
    }

    @Test func hueSurvivesGrayAndBlack() {
        let was = HSV(h: 0.6, s: 0.8, v: 0.5)
        #expect(HSV(RGBA(0.5, 0.5, 0.5), keep: was).h == 0.6)
        let black = HSV(RGBA(0, 0, 0), keep: was)
        #expect(black.h == 0.6 && black.s == 0.8)
        #expect(HSV(RGBA(1, 0, 0), keep: HSV(h: 1, s: 1, v: 1)).h == 1)
    }

    @Test func hex() {
        #expect(RGBA(hex: "#FF8000")!.hex == "FF8000" && RGBA(hex: "f80")!.hex == "FF8800")
        for bad in ["", "12345", "GGGGGG", "#１２３４５６", "+12345"] { #expect(RGBA(hex: bad) == nil) }
    }
}

/// 把取色器放进真窗口，发鼠标事件（拖出边界很远），检查颜色停在边界上
@MainActor
@Suite struct ColorEditorDragging {
    final class Box: ObservableObject { @Published var color = RGBA(0.13, 0.40, 0.85) }
    struct Host: View {
        @ObservedObject var box: Box
        var body: some View { ColorEditor(color: $box.color) }
    }

    @Test func dragOutOfBounds() async throws {
        _ = NSApplication.shared
        let box = Box()
        let view = NSHostingView(rootView: Host(box: box))
        let size = view.fittingSize
        let window = NSWindow(contentRect: NSRect(origin: NSPoint(x: -3000, y: -3000), size: size), styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = view
        window.orderFrontRegardless()
        view.layoutSubtreeIfNeeded()
        func settle() async { try? await Task.sleep(nanoseconds: 80_000_000) }
        func send(_ t: NSEvent.EventType, _ x: CGFloat, _ yFromTop: CGFloat) async {
            window.sendEvent(NSEvent.mouseEvent(with: t, location: NSPoint(x: x, y: size.height - yFromTop), modifierFlags: [],
                timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1)!)
            await settle()
        }
        func drag(from: (CGFloat, CGFloat), to: [(CGFloat, CGFloat)]) async {
            await send(.leftMouseDown, from.0, from.1)
            for p in to { await send(.leftMouseDragged, p.0, p.1) }
            await send(.leftMouseUp, to.last!.0, to.last!.1)
        }
        await settle()
        // 饱和度 × 亮度：方块在 12…(宽−12)、12…152
        await drag(from: (120, 60), to: [(200, 60), (size.width + 5, 60), (size.width + 400, 60)])
        let c = HSV(box.color)
        #expect(c.s > 0.999 && c.v > 0.5 && c.v < 0.8, "\(box.color)")
        await drag(from: (120, 60), to: [(size.width + 300, -300)])
        #expect(HSV(box.color).s > 0.999 && HSV(box.color).v > 0.999, "\(box.color)")
        // 色相条：最右端是红，不是白
        await drag(from: (60, 169), to: [(200, 169), (size.width + 300, 169)])
        #expect(box.color.hex == "FF0000", "\(box.color)")
        // 左边拖出去是白（饱和度 0），不透明度不变
        await drag(from: (120, 60), to: [(-200, -200)])
        #expect(box.color.hex == "FFFFFF" && box.color.a == 1)
        // 再拖回右边，色相还在
        await drag(from: (30, 60), to: [(size.width + 50, -50)])
        #expect(box.color.hex == "FF0000", "\(box.color)")
        window.orderOut(nil)
    }
}
