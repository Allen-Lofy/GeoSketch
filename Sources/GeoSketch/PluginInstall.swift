import Foundation
import GeoKernel

/// 准备装的插件：先给用户看里面有什么、会改哪些设置
@MainActor
struct PluginPlan: Identifiable {
    let plugin: Plugin
    /// 已经装着的版本
    let replacing: Plugin?
    /// 预设会改什么，一行一项
    let changes: [String]
    nonisolated var id: String { plugin.id }

    init(_ data: Data) throws {
        plugin = try Plugin.read(data)
        let id = plugin.id
        replacing = PluginStore.shared.installed.first { $0.id == id }
        changes = plugin.preset.map(PluginPreset.changes) ?? []
    }

    var title: String { (replacing == nil ? "装插件“" : "更新插件“") + plugin.name + "”" }
    var about: String {
        var t = [plugin.version.map { "版本 \($0)" + (replacing?.version.map { "（现在是 \($0)）" } ?? "") }, plugin.author.map { "作者 \($0)" }].compactMap { $0 }
        if !plugin.tools.isEmpty { t.append("\(plugin.tools.count) 个工具") }
        if !plugin.programs.isEmpty { t.append("\(plugin.programs.count) 段程序") }
        if let n = plugin.templates?.count, n > 0 { t.append("\(n) 个模板") }
        return t.joined(separator: "，")
    }
    /// 插件管理里的说明；装的时候按有没有程序各写各的
    static let safety = "插件可以带工具、模板和设置，也可以带程序。程序只在你点它时运行，不能联网，读不到你的文件。"
    var hasCode: Bool { !plugin.programs.isEmpty }
    var safety: String {
        hasCode ? "这个插件带程序（JavaScript）。它能看到当前画板上的图形，只在你点它时运行，不能联网，也读不到你的文件。" : "插件里只有构造、模板和设置，没有程序，不会执行任何代码。"
    }
    static let trust = "我信任它的来源，允许运行"

    /// 装上；返回给用户看的结果
    func install(into editor: EditorModel, preset: Bool) throws -> String {
        let list = plugin.templates ?? []
        // 更新时换掉上次放进去的同名模板
        for var t in list {
            let old = TemplateStore.shared.userTemplates.first { $0.category == plugin.name && $0.name == t.name }
            t.id = old?.id ?? UUID(); t.category = plugin.name
            try TemplateStore.shared.save(t)
        }
        let p = editor.plugins.install(plugin), ws = WorkspaceStore.shared
        // 新版本里没有了的工具，从工具栏去掉
        ws.forget(Set(replacing?.tools.map(\.id) ?? []).subtracting(p.tools.map(\.id)).sorted())
        ws.show(p.tools.map(\.id).filter { id in replacing?.tools.contains { $0.id == id } != true })
        if preset, let s = p.preset { PluginPreset.apply(s, plugin: p.id) }
        if let t = p.tools.first { editor.tool = .plugin(t.id) }
        return "已装上“\(p.name)”" + (p.tools.isEmpty ? "" : "，\(p.tools.count) 个工具放在工具栏上") + (p.programs.isEmpty ? "" : "，\(p.programs.count) 个命令在“插件”菜单和右键菜单里") + (list.isEmpty ? "" : "，\(list.count) 个模板放进了模板库") + (preset && !changes.isEmpty ? "，设置也改好了" : "")
    }
}

extension Plugin {
    /// 作者和里面有什么，一行
    var contents: String {
        [author, tools.isEmpty ? nil : "\(tools.count) 个工具", programs.isEmpty ? nil : "\(programs.count) 个命令"].compactMap { $0 }.joined(separator: "，")
    }
    /// 导出自己的东西时起的名字
    var shareName: String {
        let names = tools.map(\.name) + programs.map(\.name)
        return names.count == 1 ? names[0] : names.isEmpty ? "我的设置" : "我的工具"
    }
}

/// 插件里带的设置：能带哪些、会改什么、怎么用上
@MainActor
enum PluginPreset {
    /// 只能改和作图样式有关的，不能碰更新检查、快捷操作习惯这些
    static let keys = ["labelPoints", "labelLines", "labelCircles", "labelFunctions", "labelAngles", "labelAuto", "labelSize", "textWeight", "functionLabelsFollowView",
                       "rightAngleSymbol", "polygonColor", "polygonFill", "polygonWidth", "polygonDash", "polygonPattern", "polygonMarks", "newGrid", "newFrame",
                       "rotateKeepsOriginal", "rotateMarksAngle", "extensionDash", "solidKeepsShape", "axesFinite", "newBackground", "exportBackground",
                       "lineWidthUnit", "rulerUnit", "mmPerUnit", "wsdLineWidth", "eeLabelSize"]
    private static let titles = ["newGrid": "新建网格的大小和样式", "newFrame": "新建坐标轴的大小和样式"]

    private static func values(_ s: AppSettings) -> [String: JSONValue] {
        (try? JSONEncoder().encode(s)).flatMap { try? JSONDecoder().decode([String: JSONValue].self, from: $0) } ?? [:]
    }
    private static func merged(_ s: Plugin.Preset, _ now: AppSettings) -> AppSettings {
        var d = AppSettings.dictionary(now) ?? [:]
        for (k, v) in s.settings ?? [:] where keys.contains(k) { d[k] = v.any }
        var out = AppSettings(merging: d)
        out.latexMacros = adding(s.macros, to: now.latexMacros)
        out.tikzPreamble = adding(s.preamble, to: now.tikzPreamble)
        return out
    }
    /// 一行一行加，已经有的不重复
    private static func adding(_ more: String?, to old: String) -> String {
        let have = Set(old.split(separator: "\n").map { $0.trimmingCharacters(in: .whitespaces) })
        let new = (more ?? "").split(separator: "\n").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty && !have.contains($0) }
        return new.isEmpty ? old : (old.isEmpty || old.hasSuffix("\n") ? old : old + "\n") + new.joined(separator: "\n")
    }
    /// 快捷键：认识的动作、能用的组合
    private static func shortcuts(_ s: Plugin.Preset) -> [(ShortcutAction, KeyCombo)] {
        (s.shortcuts ?? [:]).sorted { $0.key < $1.key }.compactMap { id, c in
            guard let a = ShortcutAction.byID[id], let c = KeyCombo(stored: c), ShortcutStore.shared.combo(a) != c else { return nil }
            if case .forbidden = c.verdict { return nil }
            return (a, c)
        }
    }

    static func changes(_ s: Plugin.Preset) -> [String] {
        let st = SettingsStore.shared.value, new = merged(s, st)
        let a = values(st), b = values(new)
        func text(_ v: JSONValue?, _ k: String) -> String? {
            switch v {
            case .string(let s)?: return ["solid": "实线", "dashed": "虚线", "dotted": "点线"][k == "polygonPattern" ? "" : s] ?? s
            case .int(let i)?: return "\(i)"
            case .number(let d)?: return AxesLayoutFormat.format(d, decimals: 3)
            default: return nil
            }
        }
        var out: [String] = []
        for k in keys where a[k] != b[k] {
            let about = titles[k] ?? AppSettings.catalog.first { $0.key == k }?.about ?? k
            let title = about.split(separator: "（").first.map { String($0.split(separator: "：")[0]) } ?? k
            if case .bool(let on)? = b[k] { out.append("\(title)：\(on ? "打开" : "关闭")") }
            else if let p = text(a[k], k), let q = text(b[k], k) { out.append("\(title)：\(p) → \(q)") }
            else { out.append("\(title)：改成插件里的") }
        }
        func lines(_ t: String) -> Int { t.split(separator: "\n").count }
        if new.latexMacros != st.latexMacros { out.append("自定义宏：加 \(lines(new.latexMacros) - lines(st.latexMacros)) 行") }
        if new.tikzPreamble != st.tikzPreamble { out.append("TikZ 导言区：加 \(lines(new.tikzPreamble) - lines(st.tikzPreamble)) 行") }
        for (a, c) in shortcuts(s) {
            out.append("快捷键 \(c.display)：给“\(a.title)”" + (ShortcutStore.shared.conflict(c, excluding: a).map { "（原来是“\($0.title)”）" } ?? ""))
        }
        if let w = s.workspace { out.append("新建工作区“\(w.name)”，并切换过去") }
        return out
    }

    static func apply(_ s: Plugin.Preset, plugin: String) {
        let st = SettingsStore.shared
        st.value = merged(s, st.value)
        for (a, c) in shortcuts(s) { ShortcutStore.shared.assign(c, to: a, replacing: true) }
        if let w = s.workspace { WorkspaceStore.shared.adopt(w, plugin: plugin) }
    }

    /// 自己现在的样式、宏和导言区里，和默认不同的
    static func current(_ st: AppSettings) -> Plugin.Preset {
        let a = values(AppSettings()), b = values(st)
        var p = Plugin.Preset()
        let diff = b.filter { keys.contains($0.key) && a[$0.key] != $0.value }
        if !diff.isEmpty { p.settings = diff }
        if !st.latexMacros.isEmpty { p.macros = st.latexMacros }
        if !st.tikzPreamble.isEmpty { p.preamble = st.tikzPreamble }
        return p
    }
}

private extension JSONValue {
    /// JSONSerialization 用的样子
    var any: Any {
        switch self {
        case .null: return ""
        case .bool(let v): return v
        case .int(let v): return v
        case .number(let v): return v
        case .string(let v): return v
        case .array(let v): return v.map(\.any)
        case .object(let v): return v.mapValues(\.any)
        }
    }
}
