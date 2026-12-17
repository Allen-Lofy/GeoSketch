import Foundation
import Combine

// MARK: - 设置窗口的草稿
//
// 设置窗口里的改动先改在草稿上，点“保存”才写回真正在用的设置，“还原”丢掉草稿。
// 保存时只写改过的项：窗口开着的时候别处（AI 助手、MCP、菜单）改了别的设置，不会被草稿里的旧值盖掉。
// Mac 和网页 / Windows 版共用；Mac 的 AI 助手设置另见 SettingsSession+AI。

@MainActor
final class SettingsSession: ObservableObject {
    let settings: SettingsStore
    let shortcuts: ShortcutStore
    let workspaces: WorkspaceStore
    /// 打开（或上次保存）时的样子：判断改没改、改了哪些
    private var baseSettings = AppSettings()
    private var baseShortcuts: [String: String] = [:]
    private var baseWorkspaces = WorkspaceState()
    private var baseWorkspace = ""
    /// 其他草稿（Mac 的 AI 助手设置）挂在这里：dirty、save、reload 都会问到它们
    var extras: [SettingsDraftPart] = [] { didSet { observe() } }
    private var bag: Set<AnyCancellable> = []

    private let liveSettings: SettingsStore, liveShortcuts: ShortcutStore, liveWorkspaces: WorkspaceStore

    init(settings: SettingsStore? = nil, shortcuts: ShortcutStore? = nil, workspaces: WorkspaceStore? = nil) {
        liveSettings = settings ?? .shared
        liveShortcuts = shortcuts ?? .shared
        liveWorkspaces = workspaces ?? .shared
        // 草稿存在一个单独的、用完就清的地方，不碰真正的设置
        let scratch = UserDefaults(suiteName: "GeoSketch.settingsDraft") ?? .standard
        scratch.removePersistentDomain(forName: "GeoSketch.settingsDraft")
        self.settings = SettingsStore(defaults: scratch, live: false)
        self.shortcuts = ShortcutStore(defaults: scratch)
        self.workspaces = WorkspaceStore(defaults: scratch)
        reload()
        observe()
    }

    private func observe() {
        bag = []
        let pubs: [ObservableObjectPublisher] = [settings.objectWillChange, shortcuts.objectWillChange, workspaces.objectWillChange] + extras.map(\.willChange)
        for p in pubs { p.sink { [weak self] _ in self?.objectWillChange.send() }.store(in: &bag) }
    }

    /// 有没改动没保存
    var dirty: Bool {
        settings.value != baseSettings || shortcuts.overrides != baseShortcuts
            || workspaces.state != baseWorkspaces || workspaces.currentID != baseWorkspace
            || extras.contains { $0.dirty }
    }

    /// 从真正在用的设置重新拷一份（打开窗口、点“还原”、导入之后）
    func reload() {
        baseSettings = liveSettings.value
        baseShortcuts = liveShortcuts.overrides
        baseWorkspaces = liveWorkspaces.state
        baseWorkspace = liveWorkspaces.currentID
        settings.value = baseSettings
        shortcuts.load(baseShortcuts, save: true)
        workspaces.replace(baseWorkspaces, current: baseWorkspace)
        for e in extras { e.reload() }
        objectWillChange.send()
    }

    /// 保存：只把改过的项写回去
    func save() {
        if settings.value != baseSettings {
            liveSettings.value = mergingChangedFields(base: baseSettings, edited: settings.value, into: liveSettings.value)
        }
        if shortcuts.overrides != baseShortcuts {
            var cur = liveShortcuts.overrides
            for k in Set(baseShortcuts.keys).union(shortcuts.overrides.keys) where baseShortcuts[k] != shortcuts.overrides[k] {
                cur[k] = shortcuts.overrides[k]
            }
            liveShortcuts.load(cur, save: true)
        }
        if workspaces.state != baseWorkspaces || workspaces.currentID != baseWorkspace {
            liveWorkspaces.replace(workspaces.state != baseWorkspaces ? workspaces.state : liveWorkspaces.state,
                                   current: workspaces.currentID != baseWorkspace ? workspaces.currentID : liveWorkspaces.currentID)
        }
        for e in extras where e.dirty { e.save() }
        reload()
    }
}

/// 设置窗口里另外一份草稿（Mac 的 AI 助手设置）
@MainActor
protocol SettingsDraftPart: AnyObject {
    var dirty: Bool { get }
    var willChange: ObservableObjectPublisher { get }
    func reload()
    func save()
}

/// 把 Codable 的值按顶层字段合并：base → edited 改过的字段写进 current
func mergingChangedFields<T: Codable>(base: T, edited: T, into current: T) -> T {
    func fields(_ v: T) -> [String: JSONValue] {
        (try? JSONEncoder().encode(v)).flatMap { try? JSONDecoder().decode([String: JSONValue].self, from: $0) } ?? [:]
    }
    var cur = fields(current)
    let b = fields(base), d = fields(edited)
    for k in Set(b.keys).union(d.keys) where b[k] != d[k] { cur[k] = d[k] }
    guard let data = try? JSONEncoder().encode(cur), let v = try? JSONDecoder().decode(T.self, from: data) else { return edited }
    return v
}

/// 任意 JSON 值（比较、合并设置的字段用；网页版没有 NSObject）
enum JSONValue: Codable, Equatable {
    case null, bool(Bool), int(Int), number(Double), string(String), array([JSONValue]), object([String: JSONValue])

    init(from decoder: Decoder) throws {
        let c = try decoder.singleValueContainer()
        if c.decodeNil() { self = .null }
        else if let b = try? c.decode(Bool.self) { self = .bool(b) }
        else if let i = try? c.decode(Int.self) { self = .int(i) }
        else if let d = try? c.decode(Double.self) { self = .number(d) }
        else if let s = try? c.decode(String.self) { self = .string(s) }
        else if let a = try? c.decode([JSONValue].self) { self = .array(a) }
        else { self = .object(try c.decode([String: JSONValue].self)) }
    }

    func encode(to encoder: Encoder) throws {
        var c = encoder.singleValueContainer()
        switch self {
        case .null: try c.encodeNil()
        case .bool(let b): try c.encode(b)
        case .int(let i): try c.encode(i)
        case .number(let d): try c.encode(d)
        case .string(let s): try c.encode(s)
        case .array(let a): try c.encode(a)
        case .object(let o): try c.encode(o)
        }
    }
}
