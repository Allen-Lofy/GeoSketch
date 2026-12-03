import Foundation
import GeoKernel

// 看图、导出、读写 .geosketch 文件、增量修改、测量、设置与工作区。
// 画图和设置要用到 App 的代码：由同一个文件夹里的 GeoSketch 以 --mcp-helper 方式运行一次完成。

/// 工具的结果：文字，可以带一张图
struct ToolResult {
    var text: String
    var png: Data?
}

// MARK: - 参数

let sourceProps: [String: [String: Any]] = [
    "script": ["type": "string", "description": "构造脚本（与 template、path 三选一）"],
    "template": ["type": "string", "description": "模板的 id 或名字"],
    "path": ["type": "string", "description": ".geosketch 文件的绝对路径（可以用 ~）"],
]
func withSource(_ more: [String: [String: Any]] = [:]) -> [String: [String: Any]] { sourceProps.merging(more) { a, _ in a } }
let stringList: [String: Any] = ["type": "array", "items": ["type": "string"]]

let figureTools: [[String: Any]] = [
    ["name": "preview", "title": "看图",
     "description": "把构造脚本、模板或 .geosketch 文件画成图片给你看，并指出作不出来的对象、互相压住的标签。写完或改完图形后用它检查：比例、标签位置、有没有画错。",
     "inputSchema": schema(withSource([
        "width": ["type": "number", "description": "画面宽（点），默认 800"],
        "height": ["type": "number", "description": "画面高（点），默认 560"],
     ])), "annotations": ["readOnlyHint": true]],
    ["name": "export_figure", "title": "导出图形",
     "description": "导出 PNG、PDF（矢量）或 TikZ 代码。PNG、PDF 必须给 output；TikZ 不给 output 时直接返回代码。PNG 里带着图形数据，拖回 GeoSketch 可以继续编辑；白色底色导出为透明。",
     "inputSchema": schema(withSource([
        "format": ["type": "string", "enum": ["png", "pdf", "tikz"]],
        "output": ["type": "string", "description": "保存到的绝对路径，扩展名与格式一致（.png / .pdf / .tex）"],
        "overwrite": ["type": "boolean", "description": "文件已存在时覆盖，默认 false"],
        "scale": ["type": "number", "description": "PNG 的倍数，默认 3"],
        "width": ["type": "number", "description": "脚本和模板的画面宽（点），默认 800；.geosketch 文件按它自己的缩放"],
        "height": ["type": "number", "description": "画面高，默认 560"],
        "factor": ["type": "number", "description": "TikZ 的缩放，默认 0.6"],
        "document_font": ["type": "boolean", "description": "TikZ 的字号跟随文档正文"],
     ]), required: ["format"])],
    ["name": "read_sketch", "title": "读取画板文件",
     "description": "读取一个 .geosketch 文件的构造脚本和对象说明。修改前先读。",
     "inputSchema": schema(["path": sourceProps["path"]!], required: ["path"]), "annotations": ["readOnlyHint": true]],
    ["name": "create_sketch", "title": "新建画板文件",
     "description": "用构造脚本新建一个 .geosketch 文件（双击即可在 GeoSketch 里打开）。",
     "inputSchema": schema([
        "path": sourceProps["path"]!, "script": ["type": "string", "description": "构造脚本"],
        "overwrite": ["type": "boolean", "description": "文件已存在时覆盖（会先备份），默认 false"],
     ], required: ["path", "script"])],
    ["name": "update_sketch", "title": "改写画板文件",
     "description": "用新的完整脚本替换 .geosketch 文件里的图形（图片、底色、视图保留；会先备份）。只改一部分时用 edit_objects。",
     "inputSchema": schema(["path": sourceProps["path"]!, "script": ["type": "string", "description": "新的完整构造脚本"]], required: ["path", "script"]),
     "annotations": ["destructiveHint": true]],
    ["name": "edit_objects", "title": "修改几个对象",
     "description": "只改模板或 .geosketch 文件里的几个对象，其余不动。依次：remove 删除 → rename 改名 → set 执行脚本行（已有的名字是重新定义，没写的样式和标签保持原样；新名字是新增）。有一步不成立就什么都不改。",
     "inputSchema": schema([
        "template": sourceProps["template"]!, "path": sourceProps["path"]!,
        "set": ["type": "string", "description": "构造脚本行，例如 \"B = point(3, 1)\\ns = segment(A, B) [color=red]\""],
        "remove": stringList.merging(["description": "要删除的对象名字"]) { a, _ in a },
        "cascade": ["type": "boolean", "description": "连依赖它们的对象一起删，默认 false（有依赖时报错）"],
        "rename": ["type": "array", "items": ["type": "object", "properties": ["from": ["type": "string"], "to": ["type": "string"]], "required": ["from", "to"]]],
     ]), "annotations": ["destructiveHint": true]],
    ["name": "measure", "title": "测量",
     "description": "计算长度、角度、面积、坐标等，能认出精确值（例如 9π−4、√2/2）。不给 expressions 时列出主要的量。用来核对题目数据。",
     "inputSchema": schema(withSource([
        "expressions": stringList.merging(["description": "例如 [\"len(A,B)\", \"angle(A,B,C)\", \"area(p)\", \"x(P)\", \"len3d(A,C_1)\", \"len(A,B)/radius(c)\"]，角度以度为单位"]) { a, _ in a },
     ])), "annotations": ["readOnlyHint": true]],
    ["name": "get_settings", "title": "查看设置",
     "description": "GeoSketch 的全部设置（现在的值、默认值、说明）和快捷键。",
     "inputSchema": schema(["shortcuts": ["type": "boolean", "description": "同时列出全部快捷键，默认只列改过的"]]), "annotations": ["readOnlyHint": true]],
    ["name": "update_settings", "title": "修改设置",
     "description": "修改或恢复设置，正在运行的 App 立即生效。只在用户要求时使用；改之前先 get_settings。",
     "inputSchema": schema([
        "changes": ["type": "object", "description": "设置名 → 新的值，例如 {\"labelAuto\": true, \"newBackground\": \"#FFFDF5\"}"],
        "reset": stringList.merging(["description": "恢复默认的设置名；[\"all\"] 为全部恢复"]) { a, _ in a },
     ]), "annotations": ["destructiveHint": true]],
    ["name": "set_shortcut", "title": "修改快捷键",
     "description": "给一个工具或命令设快捷键；combo 为空则清除。",
     "inputSchema": schema([
        "action": ["type": "string", "description": "动作的 id（如 tool:segment、cmd:rotate，见 get_settings）或名称"],
        "combo": ["type": "string", "description": "例如 cmd+shift+e、r、f5"],
        "replace": ["type": "boolean", "description": "这个快捷键已被占用时抢过来"],
        "restore_all": ["type": "boolean", "description": "全部快捷键恢复默认"],
     ]), "annotations": ["destructiveHint": true]],
    ["name": "list_workspaces", "title": "列出工作区",
     "description": "工具栏的全部工作区、各自包含的工具，以及可用的工具。",
     "inputSchema": schema([:]), "annotations": ["readOnlyHint": true]],
    ["name": "change_workspace", "title": "新建 / 修改 / 删除工作区",
     "description": "工作区决定工具栏显示哪些工具。create 新建；update 改名、改工具（tools 整份替换，或 add / remove 增减）；delete 删除；restore 恢复全部自带的工作区。正在运行的 App 立即生效。",
     "inputSchema": schema([
        "action": ["type": "string", "enum": ["create", "update", "delete", "restore"]],
        "workspace": ["type": "string", "description": "工作区的 id 或名字（update、delete）"],
        "name": ["type": "string", "description": "新名字"],
        "tools": stringList.merging(["description": "工具的 id 或中文名"]) { a, _ in a },
        "add": stringList, "remove": stringList,
        "use": ["type": "boolean", "description": "同时切换到这个工作区"],
     ], required: ["action"]), "annotations": ["destructiveHint": true]],
]

// MARK: - 文件

func fileURL(_ raw: String?, ext: String) throws -> URL {
    guard let raw, !raw.isEmpty else { throw ToolError(message: "缺少文件路径") }
    let p = (raw as NSString).expandingTildeInPath
    guard p.hasPrefix("/") else { throw ToolError(message: "请用绝对路径（或以 ~ 开头）：\(raw)") }
    let u = URL(fileURLWithPath: p).standardizedFileURL
    guard u.pathExtension.lowercased() == ext else { throw ToolError(message: "文件的扩展名应是 .\(ext)：\(raw)") }
    return u
}

func readSketch(_ u: URL) throws -> Sketch {
    guard FileManager.default.fileExists(atPath: u.path) else { throw ToolError(message: "没有这个文件：\(u.path)") }
    do { return try JSONDecoder().decode(Sketch.self, from: Data(contentsOf: u)) } catch { throw ToolError(message: "\(u.lastPathComponent) 不是 GeoSketch 画板，或者已损坏") }
}

/// 覆盖之前先备份（最多留 50 份）
func backup(_ u: URL) throws -> URL? {
    let fm = FileManager.default
    guard fm.fileExists(atPath: u.path) else { return nil }
    let dir = library.base.appendingPathComponent("Backups", isDirectory: true)
    try fm.createDirectory(at: dir, withIntermediateDirectories: true)
    let f = DateFormatter()
    f.locale = Locale(identifier: "en_US_POSIX")
    f.dateFormat = "yyyyMMdd-HHmmss"
    let stem = "\(u.deletingPathExtension().lastPathComponent) \(f.string(from: Date()))"
    var dst = dir.appendingPathComponent("\(stem).geosketch"), i = 2
    while fm.fileExists(atPath: dst.path) { dst = dir.appendingPathComponent("\(stem)-\(i).geosketch"); i += 1 }
    try fm.copyItem(at: u, to: dst)
    let all = ((try? fm.contentsOfDirectory(at: dir, includingPropertiesForKeys: [.creationDateKey])) ?? []).filter { $0.pathExtension == "geosketch" }
    if all.count > 50 {
        func date(_ u: URL) -> Date { (try? u.resourceValues(forKeys: [.creationDateKey]).creationDate) ?? .distantPast }
        for old in all.sorted(by: { date($0) < date($1) }).prefix(all.count - 50) { try? fm.removeItem(at: old) }
    }
    return dst
}

func write(_ s: Sketch, to u: URL) throws {
    let dir = u.deletingLastPathComponent()
    var isDir: ObjCBool = false
    guard FileManager.default.fileExists(atPath: dir.path, isDirectory: &isDir), isDir.boolValue else { throw ToolError(message: "文件夹不存在：\(dir.path)") }
    let enc = JSONEncoder()
    enc.outputFormatting = [.prettyPrinted, .sortedKeys]
    try enc.encode(s).write(to: u, options: .atomic)
}

/// 三选一：脚本、模板、文件
func source(_ args: [String: Any]) throws -> (sketch: Sketch, title: String, isFile: Bool) {
    let given = ["script", "template", "path"].filter { !(str(args, $0) ?? "").isEmpty }
    guard given.count == 1 else { throw ToolError(message: "script、template、path 要给且只给一个") }
    switch given[0] {
    case "script": return (Sketch(objects: try parseScript(str(args, "script")!)), "脚本", false)
    case "template":
        let t = try findTemplate(str(args, "template")!)
        return (t.asSketch, "模板“\(t.name)”", false)
    default:
        let u = try fileURL(str(args, "path"), ext: "geosketch")
        return (try readSketch(u), u.lastPathComponent, true)
    }
}

let openNote = "\n（如果这个文件正在 GeoSketch 里打开着，窗口里的内容不会自动更新：请关掉重新打开，不要在旧窗口里继续存盘。）"

// MARK: - 调用 App

func helper(_ request: [String: Any]) throws -> [String: Any] {
    var me = [CChar](repeating: 0, count: 4096)
    let n = proc_pidpath(getpid(), &me, UInt32(me.count))
    let exe = n > 0 ? URL(fileURLWithPath: String(cString: me)) : URL(fileURLWithPath: CommandLine.arguments[0])
    let app = exe.deletingLastPathComponent().appendingPathComponent("GeoSketch")
    guard FileManager.default.isExecutableFile(atPath: app.path) else { throw ToolError(message: "找不到 GeoSketch 程序（应和 geosketch-mcp 在同一个文件夹）：\(app.path)") }
    let dir = FileManager.default.temporaryDirectory.appendingPathComponent("geosketch-mcp-\(UUID().uuidString)", isDirectory: true)
    try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: dir) }
    let req = dir.appendingPathComponent("request.json"), resp = dir.appendingPathComponent("response.json")
    try JSONSerialization.data(withJSONObject: request).write(to: req)
    let p = Process()
    p.executableURL = app
    p.arguments = ["--mcp-helper", req.path, resp.path]
    p.standardInput = FileHandle.nullDevice
    p.standardOutput = FileHandle.nullDevice
    p.standardError = FileHandle.nullDevice
    let done = DispatchSemaphore(value: 0)
    p.terminationHandler = { _ in done.signal() }
    try p.run()
    if done.wait(timeout: .now() + 60) == .timedOut {
        p.terminate()
        throw ToolError(message: "GeoSketch 没有在 60 秒内完成")
    }
    guard let data = try? Data(contentsOf: resp), let out = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
        throw ToolError(message: "GeoSketch 没有返回结果（退出码 \(p.terminationStatus)）。它的版本可能比 geosketch-mcp 旧")
    }
    guard out["ok"] as? Bool == true else { throw ToolError(message: out["error"] as? String ?? "出错了") }
    return out
}

func sketchJSON(_ s: Sketch) throws -> Any { try JSONSerialization.jsonObject(with: JSONEncoder().encode(s)) }

func renderRequest(_ s: Sketch, _ args: [String: Any], format: String) throws -> [String: Any] {
    var r: [String: Any] = ["op": "render", "sketch": try sketchJSON(s), "format": format]
    for k in ["width", "height", "factor", "scale"] { if let v = args[k] as? NSNumber { r[k] = v } }
    if let v = args["document_font"] as? Bool { r["documentFont"] = v }
    return r
}

// MARK: - 工具

func callFigureTool(_ name: String, _ args: [String: Any]) throws -> ToolResult? {
    switch name {
    case "preview":
        let (s, title, _) = try source(args)
        var req = try renderRequest(s, args, format: "png")
        req["opaque"] = true
        req["scale"] = 1.5
        let out = try helper(req)
        guard let png = (out["data"] as? String).flatMap({ Data(base64Encoded: $0) }) else { throw ToolError(message: "没有画出来") }
        var text = "\(title)，\(s.objects.count) 个对象"
        if let c = out["clashes"] as? [String], !c.isEmpty { text += "\n互相压住的标签：\(c.joined(separator: "；"))" }
        return ToolResult(text: text + problemsText(s.objects), png: png)

    case "export_figure":
        let format = str(args, "format") ?? ""
        guard ["png", "pdf", "tikz"].contains(format) else { throw ToolError(message: "format 只能是 png、pdf、tikz") }
        let (s, title, isFile) = try source(args)
        let dst = (str(args, "output") ?? "").isEmpty ? nil : try fileURL(str(args, "output"), ext: format == "tikz" ? "tex" : format)
        if dst == nil, format != "tikz" { throw ToolError(message: "导出 \(format.uppercased()) 要给 output（保存到哪里）") }
        if let dst {
            if FileManager.default.fileExists(atPath: dst.path), args["overwrite"] as? Bool != true { throw ToolError(message: "文件已存在：\(dst.path)。要覆盖就传 overwrite=true") }
            guard FileManager.default.fileExists(atPath: dst.deletingLastPathComponent().path) else { throw ToolError(message: "文件夹不存在：\(dst.deletingLastPathComponent().path)") }
        }
        var req = try renderRequest(s, args, format: format)
        req["keepScale"] = isFile
        req["embed"] = true
        if req["scale"] == nil { req["scale"] = 3 }
        let out = try helper(req)
        let pre = (out["preamble"] as? [String] ?? []).joined(separator: "\n")
        if format == "tikz" {
            let code = out["text"] as? String ?? ""
            guard let dst else { return ToolResult(text: "导言区：\n\(pre)\n\n\(code)") }
            try Data((pre.split(separator: "\n").map { "% 导言区：\($0)" }.joined(separator: "\n") + "\n" + code + "\n").utf8).write(to: dst, options: .atomic)
            return ToolResult(text: "\(title) 已导出：\(dst.path)\n导言区需要：\n\(pre)")
        }
        guard let data = (out["data"] as? String).flatMap({ Data(base64Encoded: $0) }), let dst else { throw ToolError(message: "没有画出来") }
        try data.write(to: dst, options: .atomic)
        let size = (out["size"] as? [Int]).map { "，\($0[0])×\($0[1]) 像素" } ?? ""
        return ToolResult(text: "\(title) 已导出：\(dst.path)（\(data.count / 1024 + 1) KB\(size)）\(problemsText(s.objects))")

    case "read_sketch":
        let u = try fileURL(str(args, "path"), ext: "geosketch")
        let s = try readSketch(u)
        return ToolResult(text: "文件：\(u.path)\n对象：\(s.objects.count) 个\n\n构造脚本：\n```\n\(ConstructionScript.export(s.objects))\n```\n\n对象说明：\n\(objectList(s.objects))")

    case "create_sketch":
        let u = try fileURL(str(args, "path"), ext: "geosketch")
        let objects = try parseScript(str(args, "script") ?? "")
        let exists = FileManager.default.fileExists(atPath: u.path)
        if exists, args["overwrite"] as? Bool != true { throw ToolError(message: "文件已存在：\(u.path)。要覆盖就传 overwrite=true；只改一部分用 edit_objects") }
        var s = Sketch(objects: objects)
        s.ensureAxisLines()
        let saved = try backup(u)
        try write(s, to: u)
        return ToolResult(text: "已\(exists ? "覆盖" : "新建") \(u.path)，\(objects.count) 个对象\(saved.map { "。原来的备份在 \($0.path)" } ?? "")\(problemsText(objects))\(exists ? openNote : "")")

    case "update_sketch":
        let u = try fileURL(str(args, "path"), ext: "geosketch")
        var s = try readSketch(u)
        let objects = try parseScript(str(args, "script") ?? "")
        guard !objects.isEmpty else { throw ToolError(message: "构造脚本是空的") }
        s.objects = s.objects.filter { $0.kind == .image } + objects     // 脚本里写不了图片
        s.ensureAxisLines()
        let saved = try backup(u)
        try write(s, to: u)
        return ToolResult(text: "已改写 \(u.path)，\(s.objects.count) 个对象。原来的备份在 \(saved?.path ?? "")\(problemsText(objects))\(openNote)")

    case "edit_objects":
        let byPath = !(str(args, "path") ?? "").isEmpty
        guard byPath != !(str(args, "template") ?? "").isEmpty else { throw ToolError(message: "template、path 要给且只给一个") }
        let rename = try (args["rename"] as? [[String: Any]] ?? []).map { r -> (from: String, to: String) in
            guard let a = r["from"] as? String, let b = r["to"] as? String else { throw ToolError(message: "rename 写成 [{\"from\": \"A\", \"to\": \"B\"}]") }
            return (a, b)
        }
        func edit(_ s: inout Sketch) throws -> String {
            do {
                let c = try SketchEdit.apply(remove: args["remove"] as? [String] ?? [], cascade: args["cascade"] as? Bool ?? false,
                                             rename: rename, script: str(args, "set") ?? "", to: &s)
                guard !c.isEmpty else { throw ToolError(message: "没有要改的内容（set、remove、rename）") }
                return c.text
            } catch let e as EditError { throw ToolError(message: e.description) }
        }
        if byPath {
            let u = try fileURL(str(args, "path"), ext: "geosketch")
            var s = try readSketch(u)
            let text = try edit(&s)
            let saved = try backup(u)
            try write(s, to: u)
            return ToolResult(text: "\(u.lastPathComponent) 已修改。\(text)\n原来的备份在 \(saved?.path ?? "")\(problemsText(s.objects))\(openNote)")
        }
        var t = try findTemplate(str(args, "template")!)
        var s = t.asSketch
        let text = try edit(&s)
        guard !s.objects.isEmpty else { throw ToolError(message: "模板不能是空的；要删除模板用 delete_template") }
        t.objects = s.objects
        try library.save(t)
        return ToolResult(text: "模板“\(t.name)”已修改。\(text)\(library.isBuiltin(t.id) ? "\n这是内置模板，可以用 delete_template 恢复默认" : "")\(problemsText(s.objects))")

    case "measure":
        let (s, title, _) = try source(args)
        let list = args["expressions"] as? [String] ?? []
        return ToolResult(text: "\(title)：\n" + (list.isEmpty ? SketchEdit.report(s) : SketchEdit.measure(s, expressions: list)) + problemsText(s.objects))

    case "get_settings":
        let out = try helper(["op": "settings"])
        func show(_ v: Any?) -> String {
            if let n = v as? NSNumber, CFGetTypeID(n) == CFBooleanGetTypeID() { return n.boolValue ? "true" : "false" }
            return "\(v ?? "")"
        }
        let lines = (out["settings"] as? [[String: Any]] ?? []).map { i -> String in
            let v = show(i["value"]), d = show(i["default"])
            return "- \(i["key"] ?? "") = \(v)\(v == d ? "" : "（默认 \(d)）")　\(i["about"] ?? "")"
        }
        let all = args["shortcuts"] as? Bool ?? false
        let keys = (out["shortcuts"] as? [[String: Any]] ?? []).filter { all || $0["modified"] as? Bool == true }.map {
            "- \($0["id"] ?? "")　\($0["title"] ?? "")：\(($0["combo"] as? String).flatMap { $0.isEmpty ? nil : $0 } ?? "无")"
        }
        return ToolResult(text: "## 设置\n" + lines.joined(separator: "\n") + "\n\n## 快捷键\(all ? "" : "（只列改过的）")\n" + (keys.isEmpty ? "都是默认的" : keys.joined(separator: "\n")))

    case "update_settings":
        let changes = args["changes"] as? [String: Any] ?? [:], reset = args["reset"] as? [String] ?? []
        guard !changes.isEmpty || !reset.isEmpty else { throw ToolError(message: "要给 changes 或 reset") }
        let out = try helper(["op": "settings.set", "changes": changes, "reset": reset])
        let list = out["changed"] as? [[String: Any]] ?? []
        if list.isEmpty { return ToolResult(text: "和现在的设置一样，没有变化") }
        func show(_ v: Any?) -> String {
            if let n = v as? NSNumber, CFGetTypeID(n) == CFBooleanGetTypeID() { return n.boolValue ? "true" : "false" }
            return "\(v ?? "")"
        }
        return ToolResult(text: "已修改：\n" + list.map { "- \($0["key"] ?? "")：\(show($0["from"])) → \(show($0["to"]))" }.joined(separator: "\n"))

    case "set_shortcut":
        var req: [String: Any] = ["op": "shortcut.set"]
        for k in ["action", "combo", "replace"] { if let v = args[k] { req[k] = v } }
        if args["restore_all"] as? Bool == true { req["restoreAll"] = true }
        return ToolResult(text: try helper(req)["text"] as? String ?? "")

    case "list_workspaces", "change_workspace":
        var req = args
        req["op"] = name == "list_workspaces" ? "workspaces" : "workspace.change"
        let out = try helper(req)
        let titles = Dictionary((out["allTools"] as? [[String: String]] ?? []).map { ($0["id"] ?? "", $0["title"] ?? "") }, uniquingKeysWith: { a, _ in a })
        let current = out["current"] as? String
        let list = (out["workspaces"] as? [[String: Any]] ?? []).map { w -> String in
            let tools = w["tools"] as? [String] ?? []
            let mark = [w["id"] as? String == current ? "正在使用" : nil, w["builtin"] as? Bool == true ? (w["modified"] as? Bool == true ? "自带·已改" : "自带") : "自己建的"].compactMap { $0 }.joined(separator: "，")
            return "- \(w["name"] ?? "")（\(mark)）id: \(w["id"] ?? "")\n  \(tools.count == titles.count || tools.count == titles.count + 1 ? "全部工具" : tools.map { titles[$0] ?? $0 }.joined(separator: "、"))"
        }
        var text = (out["text"] as? String).map { $0 + "\n\n" } ?? ""
        text += "## 工作区\n" + list.joined(separator: "\n")
        if name == "list_workspaces" { text += "\n\n## 全部工具\n" + (out["allTools"] as? [[String: String]] ?? []).map { "\($0["title"] ?? "")（\($0["id"] ?? "")）" }.joined(separator: "、") }
        return ToolResult(text: text)

    default: return nil
    }
}
