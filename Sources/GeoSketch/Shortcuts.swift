import AppKit
import SwiftUI

// MARK: - 按键组合

struct KeyCombo: Hashable {
    struct Modifiers: OptionSet, Hashable {
        let rawValue: Int
        static let control = Modifiers(rawValue: 1)
        static let option = Modifiers(rawValue: 2)
        static let shift = Modifiers(rawValue: 4)
        static let command = Modifiers(rawValue: 8)
    }

    /// 普通键是小写字符；特殊键是 Self.special 里的名字
    var key: String
    var modifiers: Modifiers

    init(_ key: String, _ modifiers: Modifiers = []) { self.key = key; self.modifiers = modifiers }

    private static let special: [UInt16: (name: String, symbol: String)] = [
        36: ("return", "↩"), 76: ("enter", "⌅"), 48: ("tab", "⇥"), 49: ("space", "空格"), 51: ("delete", "⌫"), 117: ("forwardDelete", "⌦"),
        53: ("escape", "⎋"), 123: ("left", "←"), 124: ("right", "→"), 125: ("down", "↓"), 126: ("up", "↑"),
        115: ("home", "↖"), 119: ("end", "↘"), 116: ("pageUp", "⇞"), 121: ("pageDown", "⇟"),
        122: ("f1", "F1"), 120: ("f2", "F2"), 99: ("f3", "F3"), 118: ("f4", "F4"), 96: ("f5", "F5"), 97: ("f6", "F6"),
        98: ("f7", "F7"), 100: ("f8", "F8"), 101: ("f9", "F9"), 109: ("f10", "F10"), 103: ("f11", "F11"), 111: ("f12", "F12"),
    ]
    private static let symbols = Dictionary(uniqueKeysWithValues: special.values.map { ($0.name, $0.symbol) })
    private static let functionKeys = Set((1...12).map { "f\($0)" })

    /// characters 是不带修饰键的字符（⇧= 仍是 =）
    init?(keyCode: UInt16, characters: String?, flags: NSEvent.ModifierFlags) {
        var m: Modifiers = []
        if flags.contains(.control) { m.insert(.control) }
        if flags.contains(.option) { m.insert(.option) }
        if flags.contains(.shift) { m.insert(.shift) }
        if flags.contains(.command) { m.insert(.command) }
        modifiers = m
        if let s = Self.special[keyCode] {
            key = s.name
        } else {
            guard let c = characters?.lowercased().first, !c.isWhitespace,
                  c.unicodeScalars.allSatisfy({ $0.value >= 0x20 && !(0xF700...0xF8FF).contains($0.value) }) else { return nil }
            key = String(c)
        }
    }

    @MainActor init?(_ e: NSEvent) {
        self.init(keyCode: e.keyCode, characters: e.characters(byApplyingModifiers: []) ?? e.charactersIgnoringModifiers,
                  flags: e.modifierFlags)
    }

    // 存储格式：cmd+shift+e

    init?(stored s: String) {
        guard !s.isEmpty else { return nil }
        var rest = Substring(s)
        var m: Modifiers = []
        for (p, f) in [("ctrl+", Modifiers.control), ("opt+", .option), ("shift+", .shift), ("cmd+", .command)]
        where rest.hasPrefix(p) {
            m.insert(f)
            rest = rest.dropFirst(p.count)
        }
        let k = String(rest)
        guard k.count == 1 && k == k.lowercased() && k != " " || Self.symbols[k] != nil else { return nil }
        key = k; modifiers = m
    }

    var stored: String {
        (modifiers.contains(.control) ? "ctrl+" : "") + (modifiers.contains(.option) ? "opt+" : "")
            + (modifiers.contains(.shift) ? "shift+" : "") + (modifiers.contains(.command) ? "cmd+" : "") + key
    }

    var display: String {
        (modifiers.contains(.control) ? "⌃" : "") + (modifiers.contains(.option) ? "⌥" : "")
            + (modifiers.contains(.shift) ? "⇧" : "") + (modifiers.contains(.command) ? "⌘" : "")
            + (Self.symbols[key] ?? key.uppercased())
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

    // MARK: 能不能用

    enum Verdict: Equatable {
        case ok
        /// 可以用，但会盖掉系统默认的用途
        case overrides(String)
        case forbidden(String)
    }

    var verdict: Verdict {
        let m = modifiers
        let plain = m.isDisjoint(with: [.command, .control, .option])
        if plain, !Self.functionKeys.contains(key), Self.symbols[key] != nil {
            return .forbidden("\(display) 在画布上有固定用途（Esc 取消、空格平移、方向键微调、删除），要加上 ⌘、⌃ 或 ⌥")
        }
        if let why = Self.fixed[stored] { return .forbidden("\(display) 固定用于“\(why)”") }
        if let why = Self.system[stored] { return .forbidden("\(display) 是系统的“\(why)”，应用收不到这个按键") }
        if m.contains(.command), ["left", "right", "up", "down", "delete", "forwardDelete"].contains(key) {
            return .forbidden("\(display) 在输入框里用来移动光标或删除文字")
        }
        if let why = Self.overridable[stored] { return .overrides("会盖掉系统默认的“\(why)”（只在 GeoSketch 的画板窗口里）") }
        return .ok
    }

    private static let fixed: [String: String] = [
        "cmd+n": "新建", "cmd+o": "打开", "cmd+s": "存储", "shift+cmd+s": "复制 / 另存", "cmd+w": "关闭窗口", "cmd+q": "退出",
        "cmd+z": "撤销", "shift+cmd+z": "重做", "cmd+x": "剪切", "cmd+c": "拷贝", "cmd+v": "粘贴", "cmd+a": "全选",
        "cmd+,": "设置", "cmd+`": "切换窗口",
    ]
    private static let system: [String: String] = [
        "cmd+tab": "切换应用", "shift+cmd+tab": "切换应用", "cmd+space": "聚焦搜索", "opt+cmd+space": "访达搜索", "ctrl+space": "切换输入法",
        "ctrl+opt+space": "切换输入法", "shift+cmd+3": "截屏", "shift+cmd+4": "截屏", "shift+cmd+5": "截屏", "shift+cmd+6": "截屏",
        "opt+cmd+escape": "强制退出", "ctrl+cmd+q": "锁定屏幕", "shift+cmd+q": "退出登录",
        "ctrl+up": "调度中心", "ctrl+down": "应用窗口", "ctrl+left": "切换桌面", "ctrl+right": "切换桌面",
    ]
    private static let overridable: [String: String] = [
        "cmd+h": "隐藏 GeoSketch", "opt+cmd+h": "隐藏其他", "cmd+m": "最小化", "ctrl+cmd+f": "全屏幕",
    ]
}

// MARK: - 可以设快捷键的动作

enum ShortcutAction: Hashable, Identifiable {
    case tool(Tool)
    case command(EditorCommand)

    static let all: [ShortcutAction] = Tool.allCases.map(ShortcutAction.tool) + EditorCommand.allCases.map(ShortcutAction.command)
    static let byID = Dictionary(uniqueKeysWithValues: all.map { ($0.id, $0) })

    /// 设置页里的分组
    static let groups: [(title: String, actions: [ShortcutAction])] =
        Tool.groups.enumerated().map { i, g in ("工具 · " + Tool.groupTitles[i], g.map(ShortcutAction.tool)) }
        + EditorCommand.Group.allCases.map { g in
            ("菜单 · " + g.rawValue, EditorCommand.allCases.filter { $0.group == g }.map(ShortcutAction.command))
        }

    var id: String {
        switch self {
        case .tool(let t): return "tool:" + t.rawValue
        case .command(let c): return "cmd:" + c.rawValue
        }
    }

    var title: String {
        switch self {
        case .tool(let t): return t.title
        case .command(let c): return c.title
        }
    }

    var defaultCombo: KeyCombo? {
        switch self {
        case .tool(let t): return t.shortcut.map { KeyCombo(String($0)) }
        case .command(let c): return c.defaultCombo
        }
    }

    /// 按住不放时要不要连续触发
    var repeats: Bool { self == .command(.zoomIn) || self == .command(.zoomOut) }
}

// MARK: - 存储

@MainActor
final class ShortcutStore: ObservableObject {
    static let shared = ShortcutStore()
    static let key = "shortcuts"

    /// 和默认不同的：动作 id → 组合（空字符串表示不设快捷键）
    @Published private(set) var overrides: [String: String] = [:]
    private var effective: [String: KeyCombo] = [:]
    private var lookup: [KeyCombo: ShortcutAction] = [:]
    private let defaults: UserDefaults

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        load(defaults.dictionary(forKey: Self.key) as? [String: String] ?? [:], save: false)
    }

    /// 别的进程改过之后重新读取
    func reload() {
        let raw = defaults.dictionary(forKey: Self.key) as? [String: String] ?? [:]
        if raw != overrides { load(raw, save: false) }
    }

    func combo(_ a: ShortcutAction) -> KeyCombo? { effective[a.id] }
    func combo(_ c: EditorCommand) -> KeyCombo? { effective[ShortcutAction.command(c).id] }
    func combo(_ t: Tool) -> KeyCombo? { effective[ShortcutAction.tool(t).id] }
    func action(for c: KeyCombo) -> ShortcutAction? { lookup[c] }
    func isModified(_ a: ShortcutAction) -> Bool { combo(a) != a.defaultCombo }
    var hasChanges: Bool { !overrides.isEmpty }

    func conflict(_ c: KeyCombo, excluding a: ShortcutAction) -> ShortcutAction? {
        lookup[c].flatMap { $0 == a ? nil : $0 }
    }

    enum AssignResult: Equatable {
        case done
        case forbidden(String)
        case conflict(ShortcutAction)
    }

    /// 设快捷键；nil 表示清除。别的动作已经占用时返回 conflict，replacing 为 true 时把它让出来
    @discardableResult
    func assign(_ c: KeyCombo?, to a: ShortcutAction, replacing: Bool = false) -> AssignResult {
        var next = overrides
        if let c {
            if case .forbidden(let why) = c.verdict { return .forbidden(why) }
            if let other = conflict(c, excluding: a) {
                guard replacing else { return .conflict(other) }
                next[other.id] = ""
            }
        }
        next[a.id] = c == a.defaultCombo ? nil : (c?.stored ?? "")
        load(next, save: true)
        return .done
    }

    func restoreAll() { load([:], save: true) }

    /// 导入或读取：不认识的动作、不合法或重复的组合都丢掉
    func load(_ raw: [String: String], save: Bool) {
        var clean: [String: String] = [:]
        var used = Set<KeyCombo>()
        for a in ShortcutAction.all {
            guard let s = raw[a.id] else { continue }
            if s.isEmpty {
                if a.defaultCombo != nil { clean[a.id] = "" }
                continue
            }
            guard let c = KeyCombo(stored: s), c != a.defaultCombo else { continue }
            if case .forbidden = c.verdict { continue }
            if used.insert(c).inserted { clean[a.id] = s }
        }
        // 自己设的优先；默认的被占用时让出来
        var eff: [String: KeyCombo] = [:]
        for (id, s) in clean { eff[id] = KeyCombo(stored: s) }
        for a in ShortcutAction.all where clean[a.id] == nil {
            if let c = a.defaultCombo, used.insert(c).inserted { eff[a.id] = c }
        }
        effective = eff
        lookup = [:]
        for a in ShortcutAction.all { if let c = eff[a.id] { lookup[c] = a } }
        overrides = clean
        if save { defaults.set(clean, forKey: Self.key) }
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
