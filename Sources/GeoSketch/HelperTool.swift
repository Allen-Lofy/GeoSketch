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
        ["current": p.workspaces.currentID,
         "workspaces": p.workspaces.all.map { w -> [String: Any] in
             ["id": w.id, "name": w.name, "builtin": w.builtin, "modified": p.workspaces.state.isModified(w.id), "tools": w.tools]
         },
         "allTools": Tool.allCases.filter { $0 != .select }.map { ["id": $0.rawValue, "title": $0.title] }]
    }

    static func tools(_ v: Any?) throws -> [String]? {
        guard let v else { return nil }
        guard let list = v as? [String] else { throw Failure(message: "工具要写成列表") }
        return try list.map { t in
            guard let tool = Tool.allCases.first(where: { $0.rawValue == t || $0.title == t }) else {
                let near = t.isEmpty ? [] : Tool.allCases.filter { $0.title.contains(t) || $0.rawValue.lowercased().contains(t.lowercased()) }.prefix(6).map(\.title)
                throw Failure(message: "没有“\(t)”这个工具" + (near.isEmpty ? "（用 list_workspaces 查看全部工具）" : "，相近的：" + near.joined(separator: "、")))
            }
            return tool.rawValue
        }
    }

    static func changeWorkspace(_ req: [String: Any], _ p: Preferences) throws -> [String: Any] {
        func find() throws -> ToolWorkspace {
            let k = req["workspace"] as? String ?? ""
            guard let w = p.workspaces.all.first(where: { $0.id == k || $0.name == k }) else {
                throw Failure(message: "没有“\(k)”这个工作区。现有：" + p.workspaces.all.map(\.name).joined(separator: "、"))
            }
            return w
        }
        /// 按工具栏里的顺序排
        func ordered(_ ids: Set<String>) -> [String] {
            // 插件工具这个程序不认识，原样留在后面
            Tool.allCases.map(\.rawValue).filter { ids.contains($0) && $0 != Tool.select.rawValue } + ids.filter { $0.hasPrefix(Tool.pluginPrefix) }.sorted()
        }
        var text = ""
        switch req["action"] as? String ?? "" {
        case "create":
            guard let t = try tools(req["tools"]), !t.isEmpty else { throw Failure(message: "新工作区里至少要有一个工具") }
            var id = ""
            p.workspaces.change { id = $0.create(name: req["name"] as? String ?? "", tools: ordered(Set(t))) }
            if req["use"] as? Bool == true { p.workspaces.currentID = id }
            text = "已新建工作区“\(p.workspaces.state[id]?.name ?? "")”"
        case "update":
            let w = try find()
            var t = Set(w.tools)
            if let all = try tools(req["tools"]) { t = Set(all) }
            t.formUnion(try tools(req["add"]) ?? [])
            t.subtract(try tools(req["remove"]) ?? [])
            let list = ordered(t)
            guard !list.isEmpty else { throw Failure(message: "工作区里至少要有一个工具") }
            p.workspaces.change { $0.update(w.id) { x in
                if Set(x.tools) != t { x.tools = list }
                if let n = req["name"] as? String, !n.trimmingCharacters(in: .whitespaces).isEmpty { x.name = n }
            } }
            if req["use"] as? Bool == true { p.workspaces.currentID = w.id }
            text = "已修改工作区“\(p.workspaces.state[w.id]?.name ?? "")”"
        case "delete":
            let w = try find()
            var ok = false
            p.workspaces.change { ok = $0.delete(w.id) }
            guard ok else { throw Failure(message: "至少要留一个工作区") }
            text = "已删除工作区“\(w.name)”" + (w.builtin ? "（自带的，可以用 restore 恢复）" : "")
        case "restore":
            p.workspaces.change { $0.restoreBuiltins() }
            text = "自带的工作区已恢复，自己建的不变"
        default: throw Failure(message: "action 只能是 create、update、delete、restore")
        }
        p.publish()
        var out = workspaceDump(p)
        out["text"] = text
        return out
    }
}
