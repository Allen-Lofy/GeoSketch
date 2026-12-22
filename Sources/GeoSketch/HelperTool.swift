import AppKit
import GeoKernel

/// 给 MCP 服务用的命令行模式：画图、导出、读写设置和工作区（这些要用到 App 的代码）。
///
///     GeoSketch --mcp-helper <请求.json> <结果.json>
@MainActor
enum HelperTool {
    struct Failure: Error { let message: String }

    static func runIfRequested() {
        let args = CommandLine.arguments
        guard let i = args.firstIndex(of: "--mcp-helper"), i + 2 < args.count else { return }
        var out: [String: Any]
        do {
            guard let req = try JSONSerialization.jsonObject(with: Data(contentsOf: URL(fileURLWithPath: args[i + 1]))) as? [String: Any] else { throw Failure(message: "请求格式不对") }
            out = try handle(req, preferences: Preferences())
            out["ok"] = true
        } catch let e as Failure { out = ["ok": false, "error": e.message] } catch { out = ["ok": false, "error": "\(error)"] }
        do {
            try JSONSerialization.data(withJSONObject: out).write(to: URL(fileURLWithPath: args[i + 2]))
            exit(0)
        } catch { exit(1) }
    }

    /// 设置、快捷键、工作区
    @MainActor
    struct Preferences {
        let defaults: UserDefaults
        let settings: SettingsStore, shortcuts: ShortcutStore, workspaces: WorkspaceStore
        /// 正在运行的 App 用的偏好域；改完通知它重新读取
        let domain: String

        init() {
            let env = ProcessInfo.processInfo.environment["GEOSKETCH_DEFAULTS"] ?? ""
            let bundle = Bundle.main.bundleIdentifier ?? ""
            if !env.isEmpty, let d = UserDefaults(suiteName: env) { self.init(defaults: d, domain: env) }
            else if bundle.hasPrefix("local.geosketch") { self.init(defaults: .standard, domain: bundle) }
            else { self.init(defaults: UserDefaults(suiteName: "local.geosketch") ?? .standard, domain: "local.geosketch") }
        }

        init(defaults: UserDefaults, domain: String) {
            self.defaults = defaults
            self.domain = domain
            settings = SettingsStore(defaults: defaults)
            shortcuts = ShortcutStore(defaults: defaults)
            workspaces = WorkspaceStore(defaults: defaults)
        }

        func publish() {
            defaults.synchronize()
            PreferencesSync.post(domain: domain)
        }
    }

    static func handle(_ req: [String: Any], preferences p: @autoclosure () -> Preferences) throws -> [String: Any] {
        switch req["op"] as? String ?? "" {
        case "render": return try render(req, p())
        case "video": return try video(req, p())
        case "figures": return FigureBatch.draw(req, p())
        case "images.read": return FigureBatch.read(req)
        case "images.compare": return FigureBatch.compare(req, p())
        case "settings": return settingsDump(p())
        case "settings.set": return try setSettings(req, p())
        case "shortcut.set": return try setShortcut(req, p())
        case "workspaces": return workspaceDump(p())
        case "workspace.change": return try changeWorkspace(req, p())
        case let op: throw Failure(message: "不认识的操作 \(op)")
        }
    }

    // MARK: - 画图

    static func render(_ req: [String: Any], _ p: Preferences) throws -> [String: Any] {
        guard let raw = req["sketch"], JSONSerialization.isValidJSONObject(raw),
              var s = try? JSONDecoder().decode(Sketch.self, from: JSONSerialization.data(withJSONObject: raw)) else { throw Failure(message: "图形数据读不出来") }
        let format = req["format"] as? String ?? "png"
        let w = min(4000, max(100, (req["width"] as? NSNumber)?.doubleValue ?? 800)), h = min(4000, max(100, (req["height"] as? NSNumber)?.doubleValue ?? 560))
        let keepScale = req["keepScale"] as? Bool ?? false
        if s.space != nil {
            let f = FigureBatch.Figure(s, size: CGSize(width: w, height: h), style: "none", settings: p.settings)
            if format == "png" {
                guard let png = f.png(min(6, max(0.5, (req["scale"] as? NSNumber)?.doubleValue ?? 2)), opaque: true) else { throw Failure(message: "图是空的，没有可画的内容") }
                return ["data": png.base64EncodedString()]
            }
            let d = try f.file(format, scale: 3, factor: (req["factor"] as? NSNumber)?.doubleValue ?? 0.6)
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
            let scale = min(6, max(0.5, (req["scale"] as? NSNumber)?.doubleValue ?? 2))
            guard var data = Exporter.pngData(e, scale: scale, opaque: req["opaque"] as? Bool ?? false) else { throw Failure(message: "图是空的，没有可画的内容") }
            if req["embed"] as? Bool == true, let t = Clipboard.Fragment(objects: e.sketch.objects).text {
                data = PNGMetadata.embed(t, keyword: Clipboard.keyword, in: data)
            }
            out["data"] = data.base64EncodedString()
            if let rep = NSBitmapImageRep(data: data) { out["size"] = [rep.pixelsWide, rep.pixelsHigh] }
        case "svg":
            guard let data = Exporter.svgData(e) else { throw Failure(message: "图是空的，没有可画的内容") }
            out["data"] = data.base64EncodedString()
        case "pdf":
            guard let data = Exporter.pdfData(e) else { throw Failure(message: "图是空的，没有可画的内容") }
            out["data"] = data.base64EncodedString()
        case "tikz":
            guard let rect = TikZExporter.exportRect(r) else { throw Failure(message: "图是空的，没有可画的内容") }
            var o = TikZExporter.Options(settings: e.settings)
            o.factor = min(5, max(0.1, (req["factor"] as? NSNumber)?.doubleValue ?? 0.6))
            o.documentFontSize = req["documentFont"] as? Bool ?? false
            let t = TikZExporter(sketch: e.sketch, geometry: e.geometry, viewport: e.viewport, rect: rect, options: o).export()
            out["text"] = t.code
            out["preamble"] = t.preamble
        default: throw Failure(message: "格式只能是 png、pdf、svg、tikz")
        }
        return out
    }

    // MARK: - 录 MP4

    static func video(_ req: [String: Any], _ p: Preferences) throws -> [String: Any] {
        guard let raw = req["sketch"], JSONSerialization.isValidJSONObject(raw),
              var s = try? JSONDecoder().decode(Sketch.self, from: JSONSerialization.data(withJSONObject: raw)) else { throw Failure(message: "图形数据读不出来") }
        guard let path = req["output"] as? String else { throw Failure(message: "缺少输出路径") }
        let w = min(3840, max(100, (req["width"] as? NSNumber)?.doubleValue ?? 800)), h = min(3840, max(100, (req["height"] as? NSNumber)?.doubleValue ?? 560))
        let size = CGSize(width: w, height: h), url = URL(fileURLWithPath: path)
        var o = AnimationRecorder.Options()
        o.gif = req["gif"] as? Bool ?? false
        o.fps = Int((req["fps"] as? NSNumber)?.doubleValue ?? (o.gif ? 20 : 30))
        o.scale = (req["scale"] as? NSNumber).map { CGFloat($0.doubleValue) } ?? (o.gif ? 1 : 2)
        o.seconds = (req["seconds"] as? NSNumber)?.doubleValue
        /// 录完之前一直转着主循环
        func wait(_ body: @escaping @MainActor () async throws -> (frames: Int, seconds: Double, pixels: CGSize)) throws -> (frames: Int, seconds: Double, pixels: CGSize) {
            var result: Result<(frames: Int, seconds: Double, pixels: CGSize), Error>?
            Task { @MainActor in do { result = .success(try await body()) } catch { result = .failure(error) } }
            while result == nil { RunLoop.main.run(mode: .default, before: Date().addingTimeInterval(0.01)) }
            do { return try result!.get() } catch { throw Failure(message: "\(error)") }
        }
        if s.space != nil {
            let e = SpaceEditorModel(document: SketchDocument(sketch: s))
            e.viewSize = size
            if e.tracks.isEmpty { e.addTrack(nil) }
            if req["keepView"] as? Bool != true {
                e.zoomToFit()
                // 转起来占的地方比静止时大
                if e.tracks.contains(where: { $0.target == nil }) { var v = e.scene.view; v.scale *= 0.8; e.setView(v) }
            }
            let clip = SpaceClip(e), opts = o
            let r = try wait { try await AnimationRecorder.record(clip, to: url, options: opts) }
            var out: [String: Any] = ["seconds": r.seconds, "fps": o.fps, "size": [Int(r.pixels.width), Int(r.pixels.height)], "objects": e.tracks.map { e.trackName($0) }]
            if let d = AnimationRecorder.frameSheet(clip, seconds: r.seconds) { out["sheet"] = d.base64EncodedString() }
            return out
        }
        s.ensureAxisLines()
        if req["keepView"] as? Bool != true {
            let g = Solver.evaluate(s)
            if let fit = SketchRenderer.fittingView(for: s, geometry: g, size: size, padding: 50, including: FigureChecks.framing(s, g)) { s.view = fit }
        }
        func ids(_ key: String) -> Set<UUID>? {
            guard let names = req[key] as? [String] else { return nil }
            return Set(names.compactMap { n in s.objects.first { $0.name == n }?.id })
        }
        o.objects = ids("objects")
        o.traced = ids("trace") ?? []
        let objects = o.objects ?? AnimationRecorder.defaultObjects(s)
        let sketch = s, opts = o
        let r = try wait { try await AnimationRecorder.record(sketch, size: size, to: url, options: opts) }
        var out: [String: Any] = ["seconds": r.seconds, "fps": o.fps, "size": [Int(r.pixels.width), Int(r.pixels.height)],
                                  "objects": s.objects.filter { objects.contains($0.id) }.map(\.name)]
        if let sheet = AnimationRecorder.frameSheet(s, size: size, options: o, seconds: r.seconds) { out["sheet"] = sheet.base64EncodedString() }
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
        let changed = AppSettings.catalog.filter { !NSDictionary(dictionary: ["v": a[$0.key] ?? 0]).isEqual(to: ["v": b[$0.key] ?? 0]) }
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
            guard let tool = Tool.allCases.first(where: { $0.rawValue == t || $0.title == t }) else { throw Failure(message: "没有“\(t)”这个工具（用 list_workspaces 查看全部工具）") }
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
        func ordered(_ ids: Set<String>) -> [String] { Tool.allCases.map(\.rawValue).filter { ids.contains($0) && $0 != Tool.select.rawValue } }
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

/// 别的进程（MCP）改了设置之后，让正在运行的 App 重新读取
@MainActor
enum PreferencesSync {
    nonisolated static let name = Notification.Name("local.geosketch.preferencesChanged")

    nonisolated static func post(domain: String) {
        DistributedNotificationCenter.default().postNotificationName(name, object: domain, userInfo: nil, deliverImmediately: true)
    }

    private static var token: NSObjectProtocol?

    static func install() {
        let domain = Bundle.main.bundleIdentifier ?? "local.geosketch"
        DistributedNotificationCenter.default().suspended = false
        token = DistributedNotificationCenter.default().addObserver(forName: name, object: domain, queue: .main) { _ in
            MainActor.assumeIsolated {
                UserDefaults.standard.synchronize()
                SettingsStore.shared.reload()
                ShortcutStore.shared.reload()
                WorkspaceStore.shared.reload()
            }
        }
    }
}
