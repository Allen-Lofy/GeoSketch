import Foundation
import Combine
import GeoKernel

/// 现在能用的插件工具。工具栏、快捷键、图标按编号来这里查（不一定在主线程）
enum PluginRegistry {
    struct Entry { var tool: Plugin.Tool, plugin: (id: String, name: String) }
    private static let lock = NSLock()
    nonisolated(unsafe) private static var stored: [Entry]?
    nonisolated(unsafe) private static var icons: [String: PluginIcon] = [:]

    static var entries: [Entry] {
        lock.lock(); defer { lock.unlock() }
        if let stored { return stored }
        let d = UserDefaults.standard
        let e = make(PluginStore.stored(d), off: PluginStore.storedOff(d))
        stored = e
        return e
    }
    static func set(_ plugins: [Plugin], off: Set<String>) {
        lock.lock(); defer { lock.unlock() }
        stored = make(plugins, off: off)
        icons = [:]
    }
    private static func make(_ plugins: [Plugin], off: Set<String>) -> [Entry] {
        plugins.filter { !off.contains($0.id) }.flatMap { p in p.tools.map { Entry(tool: $0, plugin: (p.id, p.name)) } }
    }

    static func entry(_ id: String) -> Entry? { entries.first { $0.tool.id == id } }
    static var tools: [Tool] { entries.map { .plugin($0.tool.id) } }
    /// 按插件分组，“我的工具”在最前
    static var groups: [(id: String, title: String, tools: [Tool])] {
        var out: [(id: String, title: String, tools: [Tool])] = []
        for e in entries {
            if let i = out.firstIndex(where: { $0.id == e.plugin.id }) { out[i].tools.append(.plugin(e.tool.id)) }
            else { out.append((e.plugin.id, e.plugin.name, [.plugin(e.tool.id)])) }
        }
        return out
    }

    static func icon(_ id: String) -> PluginIcon {
        lock.lock()
        let hit = icons[id]
        lock.unlock()
        if let hit { return hit }
        let i = entry(id).map { PluginIcon($0.tool) } ?? PluginIcon()
        lock.lock(); icons[id] = i; lock.unlock()
        return i
    }
}

/// 装上的插件和自己做的工具
@MainActor
final class PluginStore: ObservableObject {
    static let shared = PluginStore(live: true)
    nonisolated static let key = "plugins", offKey = "pluginsOff", valuesKey = "pluginValues"
    /// 自己做的工具放在这一个里面，总是第一个
    nonisolated static let mineID = "mine"

    @Published private(set) var plugins: [Plugin]
    /// 停用的插件
    @Published private(set) var off: Set<String>
    /// 上次填的参数：工具编号 → 参数名 → 值
    @Published private(set) var values: [String: [String: String]]
    /// 程序上一次没运行成的原因
    @Published var problems: [String: String] = [:]
    /// 上次用的自定义工具
    @Published var currentID: String { didSet { defaults.set(currentID, forKey: "customTool") } }
    /// 每改一次加一（网页据此重新取图标和工具名）
    private(set) var revision = 0
    private let defaults: UserDefaults
    /// 真正在用的那一份（测试里另建的不影响工具栏）
    private let live: Bool

    nonisolated static func stored(_ d: UserDefaults) -> [Plugin] { d.data(forKey: key).flatMap { try? JSONDecoder().decode([Plugin].self, from: $0) } ?? [] }
    nonisolated static func storedOff(_ d: UserDefaults) -> Set<String> { d.data(forKey: offKey).flatMap { try? JSONDecoder().decode(Set<String>.self, from: $0) } ?? [] }

    init(defaults: UserDefaults = .standard, live: Bool = false) {
        self.defaults = defaults
        self.live = live
        plugins = Self.stored(defaults)
        off = Self.storedOff(defaults)
        values = defaults.data(forKey: Self.valuesKey).flatMap { try? JSONDecoder().decode([String: [String: String]].self, from: $0) } ?? [:]
        currentID = defaults.string(forKey: "customTool") ?? ""
        if live { PluginRegistry.set(plugins, off: off) }
    }

    var mine: Plugin { plugins.first { $0.id == Self.mineID } ?? { var p = Plugin(name: "我的工具"); p.id = Self.mineID; return p }() }
    var installed: [Plugin] { plugins.filter { $0.id != Self.mineID } }
    /// 能用的工具（停用的插件不算）
    var tools: [Plugin.Tool] { mine.tools + installed.filter { !off.contains($0.id) }.flatMap(\.tools) }
    var current: Plugin.Tool? { tools.first { $0.id == currentID } ?? tools.first }
    /// 能用的程序，自己写的在前
    var commands: [Plugin.Command] { mine.programs + installed.filter { !off.contains($0.id) }.flatMap(\.programs) }
    func isMine(_ t: Plugin.Tool) -> Bool { mine.tools.contains { $0.id == t.id } }

    private func save(_ list: [Plugin]) {
        plugins = list
        if let d = try? JSONEncoder().encode(list) { defaults.set(d, forKey: Self.key) }
        changed()
    }
    private func changed() {
        revision += 1
        prepared = [:]
        guard live else { return }
        PluginRegistry.set(plugins, off: off)
        ShortcutStore.shared.refresh()   // 插件工具的快捷键跟着有或没有
    }
    func changeMine(_ body: (inout [Plugin.Tool]) -> Void) {
        var m = mine
        body(&m.tools)
        save((m.tools.isEmpty && m.programs.isEmpty ? [] : [m]) + installed)
    }
    func changeMyCommands(_ body: (inout [Plugin.Command]) -> Void) {
        var m = mine, list = m.programs
        body(&list)
        m.commands = list.isEmpty ? nil : list
        save((m.tools.isEmpty && list.isEmpty ? [] : [m]) + installed)
    }

    /// 装插件；同一个（id 相同）换成新的。模板、预设交给调用的地方处理。返回装上的样子（工具编号可能换过）
    @discardableResult
    func install(_ p: Plugin) -> Plugin {
        var p = p
        if p.id == Self.mineID { p.id = UUID().uuidString }
        // 和别的插件、自己的工具撞了编号（自己导出的又装回来）：换新的，工作区里的也跟着换
        let used = Set(plugins.filter { $0.id != p.id }.flatMap { $0.tools.map(\.id) })
        for i in p.tools.indices where used.contains(p.tools[i].id) {
            let old = p.tools[i].id
            p.tools[i].id = UUID().uuidString
            let from = Tool.plugin(old).rawValue, to = Tool.plugin(p.tools[i].id).rawValue
            if let s = p.preset?.workspace?.sections {
                p.preset?.workspace?.sections = s.map { ToolSection(id: $0.id, name: $0.name, groups: $0.groups.map { $0.map { $0 == from ? to : $0 } }) }
            }
        }
        let mineToo = Set(plugins.filter { $0.id != p.id }.flatMap { $0.programs.map(\.id) })
        for i in p.programs.indices where mineToo.contains(p.programs[i].id) { p.commands?[i].id = UUID().uuidString }
        var kept = p
        kept.templates = nil; kept.preset = nil
        off.remove(p.id)
        saveOff()
        guard !p.tools.isEmpty || !p.programs.isEmpty else { return p }
        let old = plugins
        save(old.contains { $0.id == p.id } ? old.map { $0.id == p.id ? kept : $0 } : old + [kept])
        if let t = p.tools.first { currentID = t.id }
        return p
    }
    func remove(_ id: String) {
        let gone = plugins.first { $0.id == id }.map { $0.tools.map(\.id) + $0.programs.map(\.id) } ?? []
        off.remove(id)
        saveOff()
        setValues(values.filter { !gone.contains($0.key) })
        save(plugins.filter { $0.id != id })
    }
    private func saveOff() { if let d = try? JSONEncoder().encode(off) { defaults.set(d, forKey: Self.offKey) } }
    /// 停用 / 启用：工具栏上的位置留着，启用后还在原处
    func setEnabled(_ id: String, _ on: Bool) {
        if on { off.remove(id) } else { off.insert(id) }
        saveOff()
        changed()
    }

    // MARK: 参数

    func value(_ id: String, _ p: Plugin.Param) -> String { values[id]?[p.name].flatMap { p.problem($0) == nil ? $0 : nil } ?? p.value }
    func value(_ t: Plugin.Tool, _ p: Plugin.Param) -> String { value(t.id, p) }
    /// 改程序的一个参数；用不了时返回原因，不改
    func setValue(_ c: Plugin.Command, _ p: Plugin.Param, _ v: String) -> String? {
        let v = p.kind == .text ? v : v.trimmingCharacters(in: .whitespaces)
        if let why = p.problem(v) { return why }
        put(c.id, p, v)
        return nil
    }
    private func put(_ id: String, _ p: Plugin.Param, _ v: String) {
        var all = values
        all[id, default: [:]][p.name] = v == p.value ? nil : v
        if all[id]?.isEmpty == true { all[id] = nil }
        setValues(all)
    }
    /// 改一个参数；用不了时返回原因，不改
    func setValue(_ t: Plugin.Tool, _ p: Plugin.Param, _ v: String) -> String? {
        let v = p.kind == .text ? v : v.trimmingCharacters(in: .whitespaces)
        if let why = p.problem(v) { return why }
        var mine = Dictionary(uniqueKeysWithValues: (t.params ?? []).map { ($0.name, value(t, $0)) })
        mine[p.name] = v
        do { _ = try t.objects(mine) } catch { return (error as? Plugin.Failure)?.text ?? "作不出来" }
        put(t.id, p, v)
        return nil
    }
    func resetValues(_ t: Plugin.Tool) { var v = values; v[t.id] = nil; setValues(v) }
    private func setValues(_ v: [String: [String: String]]) {
        guard v != values else { return }
        values = v
        prepared = [:]
        if let d = try? JSONEncoder().encode(v) { defaults.set(d, forKey: Self.valuesKey) }
    }

    private var prepared: [String: (all: [GeoObject], inputs: [GeoObject])] = [:]
    /// 按现在的参数解析好的工具（提示每次刷新都要用，记下来）
    func objects(_ t: Plugin.Tool) throws -> (all: [GeoObject], inputs: [GeoObject]) {
        if let p = prepared[t.id] { return p }
        let r = try t.objects(Dictionary(uniqueKeysWithValues: (t.params ?? []).map { ($0.name, value(t, $0)) }))
        prepared[t.id] = r
        return r
    }
    /// 依次要选的对象的名字
    func inputNames(_ t: Plugin.Tool) -> [String] { (try? objects(t).inputs.map(\.name)) ?? t.inputs }
}
