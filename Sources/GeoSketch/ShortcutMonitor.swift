import AppKit
import SwiftUI

extension KeyCombo {
    @MainActor init?(_ e: NSEvent) {
        self.init(keyCode: e.keyCode, characters: e.characters(byApplyingModifiers: []) ?? e.charactersIgnoringModifiers,
                  flags: e.modifierFlags)
    }

    /// 菜单里显示的快捷键。只有带 ⌘ 的才交给菜单：菜单会抢在输入框之前响应，
    /// 单键或 ⌃ 组合放进菜单会让人没法打字
    var menuShortcut: KeyboardShortcut? {
        guard modifiers.contains(.command) else { return nil }
        let k: KeyEquivalent
        switch key {
        case "return", "enter": k = .return
        case "tab": k = .tab
        case "space": k = .space
        case "delete": k = .delete
        case "forwardDelete": k = .deleteForward
        case "escape": k = .escape
        case "left": k = .leftArrow
        case "right": k = .rightArrow
        case "up": k = .upArrow
        case "down": k = .downArrow
        case "home": k = .home
        case "end": k = .end
        case "pageUp": k = .pageUp
        case "pageDown": k = .pageDown
        default:
            guard key.count == 1, let c = key.first else { return nil }   // F1…F12
            k = KeyEquivalent(c)
        }
        var m: SwiftUI.EventModifiers = []
        if modifiers.contains(.control) { m.insert(.control) }
        if modifiers.contains(.option) { m.insert(.option) }
        if modifiers.contains(.shift) { m.insert(.shift) }
        if modifiers.contains(.command) { m.insert(.command) }
        return KeyboardShortcut(k, modifiers: m)
    }
}

// MARK: - 分发

/// 在菜单和系统菜单项（例如 ⌘H 隐藏应用）之前处理快捷键
@MainActor
enum ShortcutMonitor {
    /// 设置页正在录制快捷键
    static var recording = false
    private static var token: Any?
    private static let canvases = NSHashTable<CanvasNSView>.weakObjects()

    static func register(_ c: CanvasNSView) { canvases.add(c) }

    static func install() {
        guard token == nil else { return }
        token = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { e in
            nonisolated(unsafe) let ev = e
            return MainActor.assumeIsolated { handle(ev) } ? nil : e
        }
    }

    /// 当前焦点下要不要响应：打字时单键、⌥、⌃ 组合都留给输入框
    static func accepts(_ c: KeyCombo, editingText: Bool) -> Bool {
        !editingText || c.modifiers.contains(.command)
    }

    /// 返回 true 表示已经处理
    static func handle(_ e: NSEvent, store: ShortcutStore? = nil) -> Bool {
        let store = store ?? .shared
        guard !recording, let window = e.window ?? NSApp?.keyWindow, window.attachedSheet == nil,
              let canvas = canvases.allObjects.first(where: { $0.window === window }),
              let combo = KeyCombo(e), let action = store.action(for: combo),
              accepts(combo, editingText: window.firstResponder is NSText) else { return false }
        if !e.isARepeat || action.repeats { canvas.editor.run(action) }
        return true
    }
}
