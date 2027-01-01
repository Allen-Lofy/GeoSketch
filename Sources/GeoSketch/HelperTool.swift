import AppKit
import GeoKernel

/// 给 MCP 服务用：画图、导出、读写设置和工作区（这些要用到 App 的代码）。
/// Mac 版怎么调用见 HelperToolMac.swift，Windows 版见 web/Sources/GeoWeb/MCPBridge.swift
@MainActor
enum HelperTool {
    struct Failure: Error { let message: String }

    static func handle(_ req: [String: Any], preferences p: @autoclosure () -> Preferences) throws -> [String: Any] {
        switch req["op"] as? String ?? "" {
        case "render": return try render(req, p())
        case "figures": return FigureBatch.draw(req, p())
        case "settings": return settingsDump(p())
        case "settings.set": return try setSettings(req, p())
        case "shortcut.set": return try setShortcut(req, p())
        case "workspaces": return workspaceDump(p())
        case "workspace.change": return try changeWorkspace(req, p())
        case let op: return try platform(op, req, p())
        }
    }

    /// JSON 里的数。大得离谱的收到 ±10 亿以内：换成整数时才不会出错
    static func number(_ v: Any?) -> Double? { (v is String ? nil : (v as? Double) ?? (v as? Int).map(Double.init)).map { min(1e9, max(-1e9, $0)) } }

    // MARK: - 画图

    static func render(_ req: [String: Any], _ p: Preferences) throws -> [String: Any] {
        guard let raw = req["sketch"], JSONSerialization.isValidJSONObject(raw),
              var s = try? JSONDecoder().decode(Sketch.self, from: JSONSerialization.data(withJSONObject: raw)) else { throw Failure(message: "图形数据读不出来") }
        let format = req["format"] as? String ?? "png"
        let w = min(4000, max(100, number(req["width"]) ?? 800)), h = min(4000, max(100, number(req["height"]) ?? 560))
        let keepScale = req["keepScale"] as? Bool ?? false
        if s.space != nil {
            let f = FigureBatch.Figure(s, size: CGSize(width: w, height: h), style: "none", settings: p.settings)
            if format == "png" {
                guard let png = f.png(min(6, max(0.5, number(req["scale"]) ?? 2)), opaque: true) else { throw Failure(message: "图是空的，没有可画的内容") }
                return ["data": png.base64EncodedString()]
            }
            let d = try f.file(format, scale: 3, factor: number(req["factor"]) ?? 0.6)
            return format == "tikz" ? ["text": String(decoding: d, as: UTF8.self), "preamble": ["\\usepackage{tikz}"]] : ["data": d.base64EncodedString()]
        }
        s.ensureAxisLines()
        let infinite = s.objects.contains { o in
            if case .axes(let a) = o.definition { return !o.hidden && (a.showXAxis && !a.xFinite || a.showYAxis && !a.yFinite) }
            return o.kind == .line && !o.hidden && { if case .line(let l)? = Solver.evaluate(s)[o.id] { return !l.kind.isFinite }; return false }()
        }
        var size = CGSize(width: w, height: h)
        let g = Solver.evaluate(s)
        if keepScale, !infinite, let fit = SketchRenderer.fittingView(for: s, geometry: g, size: CGSize(width: 3000, height: 3000)) {
            // 按文件里的缩放画全部内容
            size = CGSize(width: 4000, height: 4000)
            s.view = ViewState(center: fit.center, scale: s.view.scale)
        } else if !keepScale, let fit = SketchRenderer.fittingView(for: s, geometry: g, size: size, padding: 60, including: FigureChecks.framing(s, g)) {
            s.view = fit
        }
        let e = EditorModel(document: SketchDocument(sketch: s))
        e.settings = p.settings
        e.viewSize = size
        if !keepScale, e.sketch.objects.contains(where: { $0.kind == .text }),
           let v = FigureChecks.fitting(e, padding: 60, maxScale: .infinity, including: FigureChecks.framing(e.sketch, g)) { e.document.sketch.view = v }
        let r = SketchRenderer(sketch: e.sketch, geometry: e.geometry, viewport: e.viewport)
        var out: [String: Any] = [:]
        let clash = FigureChecks.labelClashes(e)
        if !clash.isEmpty { out["clashes"] = clash }
        let pressed = FigureChecks.pressed(e)
        if !pressed.isEmpty { out["pressed"] = pressed }
        switch format {
        case "png":
            let scale = min(6, max(0.5, number(req["scale"]) ?? 2))
            guard var data = Exporter.pngData(e, scale: scale, opaque: req["opaque"] as? Bool ?? false) else { throw Failure(message: "图是空的，没有可画的内容") }
            if req["embed"] as? Bool == true, let t = Clipboard.Fragment(objects: e.sketch.objects).text {
                data = PNGMetadata.embed(t, keyword: Clipboard.keyword, in: data)
            }
            out["data"] = data.base64EncodedString()
            if let (w, h) = pixels(data) { out["size"] = [w, h] }
        case "svg":
            guard let data = Exporter.svgData(e) else { throw Failure(message: "图是空的，没有可画的内容") }
            out["data"] = data.base64EncodedString()
        case "pdf":
            guard let data = pdf(e) else { throw Failure(message: "图是空的，没有可画的内容") }
            out["data"] = data.base64EncodedString()
        case "tikz":
            guard let rect = TikZExporter.exportRect(r) else { throw Failure(message: "图是空的，没有可画的内容") }
            var o = TikZExporter.Options(settings: e.settings)
            o.factor = min(5, max(0.1, number(req["factor"]) ?? 0.6))
            o.documentFontSize = req["documentFont"] as? Bool ?? false
            let t = TikZExporter(sketch: e.sketch, geometry: e.geometry, viewport: e.viewport, rect: rect, options: o).export()
            out["text"] = t.code
            out["preamble"] = t.preamble
        default: throw Failure(message: "格式只能是 png、pdf、svg、tikz")
        }
        return out
    }

    // MARK: - 设置

    static func settingsDump(_ p: Preferences) -> [String: Any] {
        let now = AppSettings.dictionary(p.settings.value) ?? [:], base = AppSettings.dictionary(AppSettings()) ?? [:]
        let list = AppSettings.catalog.map { item -> [String: Any] in
            ["key": item.key, "about": item.about, "value": plain(now[item.key]), "default": plain(base[item.key])]
        }
        let keys = ShortcutAction.all.map { a -> [String: Any] in
            ["id": a.id, "title": a.title, "combo": p.shortcuts.combo(a)?.stored ?? "", "modified": p.shortcuts.isModified(a)]
        }
        return ["settings": list, "shortcuts": keys]
    }

    /// 颜色写成 #RRGGBB
    private static func plain(_ v: Any?) -> Any {
        if let d = v as? [String: Any], let r = d["r"] as? Double, let g = d["g"] as? Double, let b = d["b"] as? Double {
            return String(format: "#%02X%02X%02X", Int((r * 255).rounded()), Int((g * 255).rounded()), Int((b * 255).rounded()))
        }
        return v ?? NSNull()
    }

    static func setSettings(_ req: [String: Any], _ p: Preferences) throws -> [String: Any] {
        let before = p.settings.value
        var now = before
        if let reset = req["reset"] as? [String] {
            let base = AppSettings.dictionary(AppSettings()) ?? [:]
            var d = AppSettings.dictionary(now) ?? [:]
            for k in reset == ["all"] ? Array(base.keys) : reset {
                guard let v = base[k] else { throw Failure(message: "没有 \(k) 这个设置") }
                d[k] = v
            }
            now = AppSettings(merging: d)
        }
        for (k, v) in req["changes"] as? [String: Any] ?? [:] {
            guard AppSettings.catalog.contains(where: { $0.key == k }) else { throw Failure(message: "没有 \(k) 这个设置（用 get_settings 查看全部）") }
            var value = v
            if k == "newBackground" {
                guard let t = v as? String, let c = hex(t) else { throw Failure(message: "newBackground 写成 #RRGGBB") }
                value = ["r": c.r, "g": c.g, "b": c.b, "a": 1]
            }
            var d = AppSettings.dictionary(now) ?? [:]
            d[k] = value
            // 类型不对时 merging 会悄悄忽略，所以严格解一遍
            guard JSONSerialization.isValidJSONObject(d), let data = try? JSONSerialization.data(withJSONObject: d),
                  let s = try? JSONDecoder().decode(AppSettings.self, from: data) else { throw Failure(message: "\(k) 的值不对。\(AppSettings.catalog.first { $0.key == k }!.about)") }
            now = s
        }
        guard Set([now.relationKey, now.directionKey, now.pauseKey]).count == 3 else { throw Failure(message: "relationKey、directionKey、pauseKey 不能相同") }
        guard AppSettings.strengthRange.contains(now.snapStrength) else { throw Failure(message: "snapStrength 的范围是 0.25…3") }
        guard AlignmentGrid.spacingRange.contains(now.alignmentGrid.spacing) else { throw Failure(message: "alignmentGrid 的格距超出范围") }
        guard now.creationStyles.isValid else { throw Failure(message: "creationStyles 的点大小、线宽、标记、箭头或颜色超出范围") }
        p.settings.value = now
        p.publish()
        let a = AppSettings.dictionary(before) ?? [:], b = AppSettings.dictionary(now) ?? [:]
        func same(_ x: Any?, _ y: Any?) -> Bool {
            func json(_ v: Any?) -> Data? { try? JSONSerialization.data(withJSONObject: ["v": v ?? 0], options: .sortedKeys) }
            return json(x) == json(y)
        }
        let changed = AppSettings.catalog.filter { !same(a[$0.key], b[$0.key]) }
        return ["changed": changed.map { ["key": $0.key, "from": plain(a[$0.key]), "to": plain(b[$0.key])] }]
    }

    static func hex(_ s: String) -> RGBA? {
        let t = s.hasPrefix("#") ? String(s.dropFirst()) : s
        guard t.count == 6, t.allSatisfy(\.isHexDigit), let v = Int(t, radix: 16) else { return nil }
        return RGBA(Double(v >> 16) / 255, Double(v >> 8 & 255) / 255, Double(v & 255) / 255)
    }

    static func setShortcut(_ req: [String: Any], _ p: Preferences) throws -> [String: Any] {
        if req["restoreAll"] as? Bool == true {
            p.shortcuts.restoreAll()
            p.publish()
            return ["text": "快捷键已全部恢复默认"]
        }
        let key = req["action"] as? String ?? ""
        let found = ShortcutAction.all.filter { $0.id == key || $0.title == key }
        guard let a = found.first else { throw Failure(message: "没有 \(key) 这个动作（用 get_settings 查看 id）") }
        guard found.count == 1 else { throw Failure(message: "“\(key)”有 \(found.count) 个动作，请用 id：" + found.map(\.id).joined(separator: "、")) }
        let text = (req["combo"] as? String ?? "").lowercased().replacingOccurrences(of: " ", with: "")
        var combo: KeyCombo?
        if !text.isEmpty {
            guard let c = KeyCombo(stored: normalized(text)) else { throw Failure(message: "快捷键 \(text) 写得不对，例如 cmd+shift+e、r、f5") }
            combo = c
        }
        switch p.shortcuts.assign(combo, to: a, replacing: req["replace"] as? Bool ?? false) {
        case .done: break
        case .forbidden(let why): throw Failure(message: why)
        case .conflict(let o): throw Failure(message: "\(combo!.display) 已经用于“\(o.title)”；要抢过来就传 replace=true")
        }
        p.publish()
        return ["text": combo.map { "“\(a.title)”的快捷键改成 \($0.display)" } ?? "已清除“\(a.title)”的快捷键"]
    }

    /// 修饰键的顺序、写法随意
    private static func normalized(_ s: String) -> String {
        var parts = s.components(separatedBy: "+")
        if s.hasSuffix("+") { parts = parts.dropLast(2) + ["+"] }   // cmd++
        guard let key = parts.last else { return s }
        let alias = ["command": "cmd", "⌘": "cmd", "option": "opt", "alt": "opt", "⌥": "opt", "control": "ctrl", "⌃": "ctrl", "⇧": "shift"]
        let mods = Set(parts.dropLast().map { alias[$0] ?? $0 })
        return ["ctrl", "opt", "shift", "cmd"].filter(mods.contains).map { $0 + "+" }.joined() + key
            + (mods.isSubset(of: ["ctrl", "opt", "shift", "cmd"]) ? "" : "?")
    }

    // MARK: - 工作区

    static func workspaceDump(_ p: Preferences) -> [String: Any] {
        func dump(_ w: ToolWorkspace) -> [String: Any] {
            var out: [String: Any] = ["id": w.id, "name": w.name, "note": w.note ?? "", "builtin": w.builtin || w.isSpace, "modified": p.workspaces.state.isModified(w.id), "tools": w.tools,
             "sections": keepingPlugins(w.layout, of: w).filter { w.fixedSections > 0 || !$0.groups.isEmpty }.map { ["name": $0.name, "groups": $0.groups] as [String: Any] }]
            if w.fixedSections > 0 { out["fixed"] = w.layout.prefix(w.fixedSections).flatMap(\.tools) }
            return out
        }
        return ["current": p.workspaces.currentID,
         "folded": p.settings.value.toolbarFolds, "single": p.settings.value.toolbarSingle,
         "workspaces": p.workspaces.all.map(dump),
         "space": dump(p.workspaces.state.spaceBar),
         "allSpaceTools": SpaceTool.allCases.filter { $0 != .select }.map { ["id": $0.rawValue, "title": $0.title] },
         "allTools": Tool.allCases.filter { $0 != .select }.map { ["id": $0.rawValue, "title": $0.title] }]
    }

    /// 工具的 id 或中文名 → id；工作区里已有的插件工具用 id 写
    static func tools(_ v: Any?, for w: ToolWorkspace) throws -> [String]? {
        guard let v else { return nil }
        guard let list = v as? [String] else { throw Failure(message: "工具要写成列表") }
        let all = w.catalog
        return try list.map { t in
            if t.hasPrefix(Tool.pluginPrefix), w.tools.contains(t) { return t }
            if t == "选择" { return Tool.select.rawValue }          // 列表里这么写
            guard let tool = all.first(where: { $0.id == t }) ?? all.first(where: { $0.title == t }) else {
                let near = t.isEmpty ? [] : all.filter { $0.title.contains(t) || $0.id.lowercased().contains(t.lowercased()) }.prefix(6).map(\.title)
                throw Failure(message: (w.isSpace ? "三维工具里" : "") + "没有“\(t)”这个工具" + (near.isEmpty ? "（用 list_workspaces 查看全部工具）" : "，相近的：" + near.joined(separator: "、")))
            }
            return tool.id
        }
    }

    /// 这个程序不认识插件，默认排列里没有它们：没排进去的插件工具放在最后一栏，不弄丢
    static func keepingPlugins(_ s: [ToolSection], of w: ToolWorkspace) -> [ToolSection] {
        let have = Set(s.flatMap(\.tools)), rest = w.tools.filter { $0.hasPrefix(Tool.pluginPrefix) && !have.contains($0) }
        return rest.isEmpty ? s : s + [ToolSection(id: "plugins", name: "插件工具", groups: rest.map { [$0] })]
    }

    private static let fixedWorkspace = Failure(message: "标准模式上面的部分是固定的，不能改。可以在“自选”里加减工具，或者先用 create 另建一套再改")

    /// 分栏和分组：sections 整份换；group 把几个工具收成一格，ungroup 拆开。没有写这些时返回 nil
    static func arranged(_ w: ToolWorkspace, _ req: [String: Any]) throws -> [ToolSection]? {
        let select = Tool.select.rawValue
        func title(_ raw: String) -> String { w.catalog.first { $0.id == raw }?.title ?? raw }
        var out: [ToolSection]?
        if let raw = req["sections"] {
            if w.fixedSections > 0, let list = raw as? [[String: Any]], list.isEmpty { throw fixedWorkspace }
            guard let list = raw as? [[String: Any]], !list.isEmpty else { throw Failure(message: "sections 写成 [{\"name\": \"栏名\", \"groups\": [[\"circle\", \"circle3\"], [\"segment\"]]}]") }
            let old = w.layout
            var used = Set<String>(), seen = Set<String>()
            let secs = try list.map { s -> ToolSection in
                let name = (s["name"] as? String ?? "").trimmingCharacters(in: .whitespaces)
                guard !name.isEmpty else { throw Failure(message: "每一栏都要有 name") }
                guard let groups = s["groups"] as? [Any] else { throw Failure(message: "“\(name)”没有写 groups：一格一个列表，例如 [[\"circle\", \"circle3\"], [\"segment\"]]") }
                let g = try groups.map { try tools(($0 as? String).map { [$0] } ?? $0, for: w) ?? [] }
                for t in g.flatMap({ $0 }) where !seen.insert(t).inserted {
                    if w.isFixed(t) { throw fixedWorkspace }
                    throw Failure(message: "“\(title(t))”写了两遍，一个工具只能放一处")
                }
                // 编号沿用同名的栏：以后往工作区里加工具，还会放回它原来的那一栏
                let id = old.first { $0.name == name && !used.contains($0.id) }?.id ?? w.defaultTitles.firstIndex(of: name).map { "s\($0)" } ?? ""
                let free = id.isEmpty || used.contains(id) ? "c" + String(UUID().uuidString.prefix(8)) : id
                used.insert(free)
                return ToolSection(id: free, name: name, groups: g)
            }
            if w.fixedSections > 0 {
                let fixed = old.prefix(w.fixedSections)
                if secs.count == 1, secs[0].name == old.last?.name, !seen.contains(where: w.isFixed) {
                    out = Array(fixed) + secs
                } else {
                    guard secs.prefix(w.fixedSections).elementsEqual(fixed) else { throw fixedWorkspace }
                    out = secs
                }
            } else {
                guard !seen.subtracting([select]).isEmpty else { throw Failure(message: "工具栏里至少要有一个工具") }
                out = secs
            }
        }
        if let list = try tools(req["group"], for: w) {
            if list.contains(where: w.isFixed) { throw fixedWorkspace }
            guard Set(list).count == list.count, list.count > 1 else { throw Failure(message: "group 要写两个以上不同的工具") }
            guard !list.contains(select) else { throw Failure(message: "“选择”总是单独一格") }
            var s = out ?? keepingPlugins(w.layout, of: w)
            // 放在第一个工具现在的位置；还没显示的工具跟着加进来
            guard let at = list.lazy.compactMap({ t in s.firstIndex { $0.tools.contains(t) } }).first else { throw Failure(message: "这几个工具都不在工具栏里，先用 add 加进来") }
            let anchor = list.first { s[at].tools.contains($0) }!
            for i in s.indices {
                s[i].groups = s[i].groups.map { g in i == at && g.contains(anchor) ? list + g.filter { !list.contains($0) } : g.filter { !list.contains($0) } }.filter { !$0.isEmpty }
            }
            out = s
        }
        if let list = try tools(req["ungroup"], for: w) {
            if list.contains(where: w.isFixed) { throw fixedWorkspace }
            guard !list.isEmpty else { throw Failure(message: "ungroup 要写至少一个工具") }
            var s = out ?? keepingPlugins(w.layout, of: w)
            for t in list where !s.contains(where: { $0.tools.contains(t) }) { throw Failure(message: "“\(title(t))”不在工具栏里") }
            for i in s.indices {
                s[i].groups = s[i].groups.flatMap { g -> [[String]] in
                    let alone = g.filter(list.contains), rest = g.filter { !list.contains($0) }
                    return (rest.isEmpty ? [] : [rest]) + alone.map { [$0] }
                }
            }
            out = s
        }
        return out.map { keepingPlugins($0, of: w) }
    }

    static func changeWorkspace(_ req: [String: Any], _ p: Preferences) throws -> [String: Any] {
        func find() throws -> ToolWorkspace {
            let name = req["workspace"] as? String ?? ""
            let k = name == "标准" ? ToolWorkspace.standard.id : name
            if let w = p.workspaces.all.first(where: { $0.id == k || $0.name == k }) { return w }
            guard k == ToolWorkspace.space.id || k == ToolWorkspace.space.name else {
                throw Failure(message: "没有“\(k)”这个工作区。现有：" + (p.workspaces.all.map(\.name) + [ToolWorkspace.space.name]).joined(separator: "、"))
            }
            return p.workspaces.state.spaceBar
        }
        /// 按工具栏里的顺序排
        func ordered(_ ids: Set<String>, _ w: ToolWorkspace) -> [String] {
            // 插件工具这个程序不认识，原样留在后面
            w.catalog.map(\.id).filter { ids.contains($0) && $0 != Tool.select.rawValue } + ids.filter { $0.hasPrefix(Tool.pluginPrefix) }.sorted()
        }
        var text = "", touched = ""
        guard req["folded"] == nil || req["folded"] is Bool else { throw Failure(message: "folded 写 true 或 false") }
        if req["sections"] != nil, ["tools", "add", "remove"].contains(where: { req[$0] != nil }) {
            throw Failure(message: "sections 里已经写明了有哪些工具，不要再写 tools、add、remove")
        }
        switch req["action"] as? String ?? "" {
        case "create":
            var w = ToolWorkspace(id: "", name: "", tools: [])
            w.tools = ordered(Set(try tools(req["tools"], for: w) ?? []), w)
            if let s = try arranged(w, req) { w.setLayout(s) }
            guard w.tools.contains(where: { $0 != Tool.select.rawValue }) else { throw Failure(message: "新工作区里至少要有一个工具") }
            var id = ""
            p.workspaces.change { id = $0.create(name: req["name"] as? String ?? "", tools: w.tools, sections: w.sections) }
            if req["use"] as? Bool == true { p.workspaces.currentID = id }
            text = "已新建工作区“\(p.workspaces.state[id]?.name ?? "")”"
        case "update":
            let w = try find()
            if w.isSpace, req["name"] != nil || req["use"] as? Bool == true { throw Failure(message: "三维工具栏只有一份，所有三维画板都用它：不能改名，也不用切换") }
            if w.fixedSections > 0, req["name"] != nil { throw fixedWorkspace }
            let replacement = try tools(req["tools"], for: w)
            let added = try tools(req["add"], for: w) ?? [], removed = try tools(req["remove"], for: w) ?? []
            var t = Set(w.tools)
            if let replacement { t = Set(replacement) }
            t.formUnion(added)
            t.subtract(removed)
            if removed.contains(where: w.isFixed) || w.tools.contains(where: { w.isFixed($0) && !t.contains($0) }) { throw fixedWorkspace }
            let list = ordered(t, w)
            guard !list.isEmpty else { throw Failure(message: "工具栏里至少要有一个工具") }
            var next = w
            if req["reset_layout"] as? Bool == true { next.sections = nil }
            if w.fixedSections > 0 {
                next.normalizeStandard(tools: (replacement ?? w.tools).filter(t.contains) + added.filter(t.contains))
            } else if Set(next.tools) != t { next.tools = list; next.syncSections() }
            if let s = try arranged(next, req) { next.setLayout(s) }
            p.workspaces.change { $0.update(w.id) { x in
                x.tools = next.tools
                x.sections = next.sections
                if let n = req["name"] as? String, !n.trimmingCharacters(in: .whitespaces).isEmpty { x.name = n }
            } }
            if req["use"] as? Bool == true { p.workspaces.currentID = w.id }
            touched = w.id
            text = w.isSpace ? "已修改三维工具栏" : "已修改工作区“\(p.workspaces.state[w.id]?.name ?? "")”"
        case "delete":
            let w = try find()
            if w.fixedSections > 0 { throw fixedWorkspace }
            guard !w.isSpace else { throw Failure(message: "三维工具栏不能删除；想恢复原样用 restore") }
            var ok = false
            p.workspaces.change { ok = $0.delete(w.id) }
            guard ok else { throw Failure(message: "至少要留一个工作区") }
            text = "已删除工作区“\(w.name)”" + (w.builtin ? "（自带的，可以用 restore 恢复）" : "")
        case "restore":
            if let k = req["workspace"] as? String, !k.isEmpty {
                // 删掉的自带工作区按原来的名字找
                let w = try ToolWorkspace.builtins.first { b in (b.id == k || b.name == k) && p.workspaces.state[b.id] == nil } ?? find()
                guard w.builtin || w.isSpace else { throw Failure(message: "“\(w.name)”是自己建的，没有原样可以恢复") }
                p.workspaces.change { $0.restore(w.id) }
                touched = w.id
                text = "已恢复“\(p.workspaces.state[w.id]?.name ?? w.name)”"
            } else {
                p.workspaces.change { $0.restoreBuiltins() }
                text = "自带的工作区和三维工具栏已恢复，自己建的不变"
            }
        default: throw Failure(message: "action 只能是 create、update、delete、restore")
        }
        if let f = req["folded"] as? Bool, f != p.settings.value.toolbarFolds {
            p.settings.value.toolbarMode = f ? .folded : .expanded
            text += f ? "，工具栏已折叠" : "，工具栏已展开"
        }
        p.publish()
        var out = workspaceDump(p)
        out["text"] = text
        // 只动了三维工具栏：别的工作区不用再列一遍
        if ToolWorkspace.space.id == touched { out["only"] = "space" }
        return out
    }
}
