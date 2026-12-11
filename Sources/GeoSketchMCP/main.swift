import Foundation
import GeoKernel

// GeoSketch 模板的 MCP 服务（stdio，JSON-RPC 2.0，每行一条消息）。
// 读写的就是 App 用的模板文件夹；App 会监视文件夹，改动后模板库自动刷新。
// stdout 只输出协议消息，日志写到 stderr。

let library = TemplateLibrary()

// MARK: - 协议

func send(_ obj: [String: Any]) {
    guard let data = try? JSONSerialization.data(withJSONObject: obj, options: [.withoutEscapingSlashes]) else { return }
    FileHandle.standardOutput.write(data)
    FileHandle.standardOutput.write(Data([0x0A]))
}

func log(_ s: String) {
    FileHandle.standardError.write(Data(("[geosketch-mcp] " + s + "\n").utf8))
}

struct ToolError: Error { let message: String }

let serverInstructions = """
GeoSketch 是一个 macOS 几何画板。这些工具可以画图、看图、导出，读写模板库和 .geosketch 文件，测量，调整 App 的设置和工作区。
图形用“构造脚本”表示：每行一个对象，按名字引用，例如
  A = point(0, 0)
  B = point(4, 0)
  c = circle(A, B)
写脚本前先调用 script_reference 查看全部构造和属性；保存前可以用 validate_script 检查。
画图的一般步骤：写脚本 → validate_script → preview 看一眼（比例、标签、虚实线）→ 修改 → 保存（create_template / create_sketch）或导出（export_figure）。
图形里的数据用 measure 核对，不要凭图估计。
只改几个对象时用 edit_objects，不用整份重写。
动画：滑块和线上、圆上、曲线上的点可以动。用 set_animation 设速度、方向、只播一次、自动播放（或在脚本里写 animSpeed 等属性），用 export_animation 录成 MP4。
修改已有模板时，先 get_template 取得当前脚本，在它的基础上改，再用 update_template 写回（未写出的对象会被删除）。
删除自己的模板会移到废纸篓，可用 restore_template 恢复；删除内置模板等于恢复默认。
设置、快捷键、工作区只在用户要求时修改。不要覆盖用户的文件，除非用户要求。
"""

func schema(_ props: [String: [String: Any]], required: [String] = []) -> [String: Any] {
    ["type": "object", "properties": props, "required": required]
}

let templateArg: [String: Any] = ["type": "string", "description": "模板的 id，或模板名字（名字须唯一）"]

let tools: [[String: Any]] = [
    ["name": "list_templates", "title": "列出模板",
     "description": "列出模板库中的模板（按分类），包括内置模板、自己的模板、收藏标记和 id。",
     "inputSchema": schema([
        "category": ["type": "string", "description": "只列出这个分类"],
        "favorites_only": ["type": "boolean", "description": "只列出收藏的模板"],
     ]),
     "annotations": ["readOnlyHint": true]],
    ["name": "get_template", "title": "查看模板",
     "description": "取得一个模板的构造脚本和每个对象的说明。修改模板前先调用它。",
     "inputSchema": schema(["template": templateArg], required: ["template"]),
     "annotations": ["readOnlyHint": true]],
    ["name": "create_template", "title": "新建模板",
     "description": "用构造脚本新建一个模板。分类可以是已有分类（坐标系、函数与三角、平面几何、立体几何…）或新分类。",
     "inputSchema": schema([
        "name": ["type": "string", "description": "模板名字"],
        "category": ["type": "string", "description": "分类，默认“其他”"],
        "script": ["type": "string", "description": "构造脚本（语法见 script_reference）"],
        "favorite": ["type": "boolean", "description": "同时加入收藏"],
     ], required: ["name", "script"])],
    ["name": "update_template", "title": "修改模板",
     "description": "修改模板：替换构造脚本（整份替换）、改名、移动分类。内置模板也可以修改（保存为修改版，可恢复默认），但分类固定。",
     "inputSchema": schema([
        "template": templateArg,
        "script": ["type": "string", "description": "新的完整构造脚本；省略则不改内容"],
        "name": ["type": "string", "description": "新名字"],
        "category": ["type": "string", "description": "新分类（仅限自己的模板）"],
     ], required: ["template"]),
     "annotations": ["destructiveHint": true]],
    ["name": "delete_template", "title": "删除模板",
     "description": "删除自己的模板（移到废纸篓，可恢复）；对内置模板则恢复默认内容。",
     "inputSchema": schema(["template": templateArg], required: ["template"]),
     "annotations": ["destructiveHint": true]],
    ["name": "restore_template", "title": "恢复删除的模板",
     "description": "从废纸篓恢复模板。不传 id 时列出废纸篓里的模板。",
     "inputSchema": schema(["id": ["type": "string", "description": "废纸篓中模板的 id"]])],
    ["name": "set_favorite", "title": "收藏 / 取消收藏",
     "description": "把模板加入或移出收藏。",
     "inputSchema": schema(["template": templateArg, "favorite": ["type": "boolean"]], required: ["template", "favorite"])],
    ["name": "validate_script", "title": "检查构造脚本",
     "description": "解析并计算构造脚本，报告语法错误和作不出来的对象，不保存。",
     "inputSchema": schema(["script": ["type": "string"]], required: ["script"]),
     "annotations": ["readOnlyHint": true]],
    ["name": "script_reference", "title": "构造脚本说明",
     "description": "构造脚本的完整语法：所有构造（点、线、圆、圆锥曲线、函数、变换、滑块、立体几何…）和属性，附例子。",
     "inputSchema": schema([:]),
     "annotations": ["readOnlyHint": true]],
] + figureTools

// MARK: - 模板查找与描述

func allTemplates() -> [SketchTemplate] { library.all() }

func findTemplate(_ key: String) throws -> SketchTemplate {
    let all = allTemplates()
    let k = key.trimmingCharacters(in: .whitespaces)
    if let id = UUID(uuidString: k) {
        if let t = all.first(where: { $0.id == id }) { return t }
        throw ToolError(message: "没有 id 为 \(k) 的模板")
    }
    let exact = all.filter { $0.name == k }
    if exact.count == 1 { return exact[0] }
    if exact.count > 1 {
        throw ToolError(message: "有 \(exact.count) 个模板都叫“\(k)”，请用 id：\n" + exact.map { "- \($0.id.uuidString)（\($0.category)）" }.joined(separator: "\n"))
    }
    let similar = all.filter { $0.name.localizedCaseInsensitiveContains(k) }
    var msg = "没有名为“\(k)”的模板"
    if !similar.isEmpty { msg += "。相近的：" + similar.map { "\($0.name)（\($0.id.uuidString)）" }.joined(separator: "、") }
    throw ToolError(message: msg)
}

func kindText(_ t: SketchTemplate) -> String {
    library.isBuiltin(t.id) ? (library.isModified(t.id) ? "内置·已修改" : "内置") : "自己的"
}

func favoriteSet() -> Set<UUID> { Set(library.favorites() ?? []) }

func parseScript(_ script: String) throws -> [GeoObject] {
    do { return try ConstructionScript.parse(script) } catch let e as ScriptError {
        throw ToolError(message: "构造脚本有错误：\(e.description)\n（语法见 script_reference）")
    }
}

/// 计算后作不出来的对象
func problemsText(_ objects: [GeoObject]) -> String {
    let p = ConstructionScript.problems(objects)
    guard !p.isEmpty else { return "" }
    return "\n注意：以下对象在当前位置作不出来（可能参数有误，也可能只是此刻不存在，例如圆内一点的切线）：\n"
        + p.map { "- \($0)" }.joined(separator: "\n")
}

func objectList(_ objects: [GeoObject]) -> String {
    let s = Sketch(objects: objects)
    return objects.map { "- \($0.name)：\(s.describe($0))\($0.hidden ? "（隐藏）" : "")" }.joined(separator: "\n")
}

// MARK: - 工具

func str(_ args: [String: Any], _ k: String) -> String? {
    guard let v = args[k] as? String else { return nil }
    return v
}

func callTool(_ name: String, _ args: [String: Any]) throws -> String {
    switch name {
    case "list_templates":
        let favs = favoriteSet()
        let onlyFav = args["favorites_only"] as? Bool ?? false
        let cat = str(args, "category")
        var out: [String] = []
        for c in library.categories() where cat == nil || cat == c {
            let ts = allTemplates().filter { $0.category == c && (!onlyFav || favs.contains($0.id)) }
            if ts.isEmpty { continue }
            out.append("## \(c)")
            for t in ts {
                out.append("- \(favs.contains(t.id) ? "★ " : "")\(t.name)  [\(kindText(t))]  \(t.objects.count) 个对象  id: \(t.id.uuidString)")
            }
        }
        if out.isEmpty { return cat.map { "分类“\($0)”里没有模板。现有分类：\(library.categories().joined(separator: "、"))" } ?? "没有模板" }
        return out.joined(separator: "\n")

    case "get_template":
        let t = try findTemplate(str(args, "template") ?? "")
        let script = ConstructionScript.export(t.objects)
        return """
        模板：\(t.name)
        id：\(t.id.uuidString)
        分类：\(t.category)（\(kindText(t))\(favoriteSet().contains(t.id) ? "，已收藏" : "")）
        对象：\(t.objects.count) 个

        构造脚本：
        ```
        \(script)
        ```

        对象说明：
        \(objectList(t.objects))
        """

    case "create_template":
        guard let name = str(args, "name")?.trimmingCharacters(in: .whitespaces), !name.isEmpty else {
            throw ToolError(message: "缺少模板名字")
        }
        let objects = try parseScript(str(args, "script") ?? "")
        guard !objects.isEmpty else { throw ToolError(message: "构造脚本是空的") }
        var category = str(args, "category")?.trimmingCharacters(in: .whitespaces) ?? "其他"
        if category.isEmpty { category = "其他" }
        let t = SketchTemplate(name: name, category: category, objects: objects)
        try library.save(t)
        var note = ""
        if args["favorite"] as? Bool == true {
            try library.saveFavorites((library.favorites() ?? []) + [t.id])
            note = "，已收藏"
        }
        let dup = allTemplates().filter { $0.name == name && $0.id != t.id }.isEmpty ? "" : "\n（已有同名模板，之后请用 id 指定）"
        return "已新建模板“\(name)”（分类：\(category)\(note)），\(objects.count) 个对象，id：\(t.id.uuidString)\(dup)\(problemsText(objects))"

    case "update_template":
        var t = try findTemplate(str(args, "template") ?? "")
        let builtin = library.isBuiltin(t.id)
        var changes: [String] = []
        var problems = ""
        if let script = str(args, "script") {
            let objects = try parseScript(script)
            guard !objects.isEmpty else { throw ToolError(message: "构造脚本是空的") }
            t.objects = t.objects.filter { $0.kind == .image } + objects   // 脚本里写不了图片，原样保留
            changes.append("内容（\(objects.count) 个对象）")
            problems = problemsText(objects)
        }
        if let name = str(args, "name")?.trimmingCharacters(in: .whitespaces), !name.isEmpty, name != t.name {
            t.name = name
            changes.append("名字 → \(name)")
        }
        if let cat = str(args, "category")?.trimmingCharacters(in: .whitespaces), !cat.isEmpty, cat != t.category {
            guard !builtin else { throw ToolError(message: "内置模板的分类不能修改；可以先 get_template 再 create_template 存一份到别的分类") }
            t.category = cat
            changes.append("分类 → \(cat)")
        }
        guard !changes.isEmpty else { return "没有需要修改的内容（可传 script、name、category）" }
        try library.save(t)
        return "已修改“\(t.name)”：\(changes.joined(separator: "，"))\(builtin ? "。这是内置模板，可以用 delete_template 恢复默认" : "")\(problems)"

    case "delete_template":
        let t = try findTemplate(str(args, "template") ?? "")
        if library.isBuiltin(t.id) {
            guard library.isModified(t.id) else { return "“\(t.name)”是内置模板，没有修改过，无需恢复，也不能删除" }
            try library.delete(t)
            return "内置模板“\(t.name)”已恢复默认内容"
        }
        try library.delete(t)
        return "已删除“\(t.name)”（移到废纸篓，可用 restore_template 恢复，id：\(t.id.uuidString)）"

    case "restore_template":
        guard let idText = str(args, "id"), !idText.isEmpty else {
            let ts = library.trashed()
            if ts.isEmpty { return "废纸篓是空的" }
            return "废纸篓中的模板：\n" + ts.map { "- \($0.name)（\($0.category)）id: \($0.id.uuidString)" }.joined(separator: "\n")
        }
        guard let id = UUID(uuidString: idText) else { throw ToolError(message: "id 格式不对") }
        do {
            let t = try library.restore(id)
            return "已恢复“\(t.name)”到分类“\(t.category)”"
        } catch {
            throw ToolError(message: "废纸篓里没有这个 id 的模板")
        }

    case "set_favorite":
        let t = try findTemplate(str(args, "template") ?? "")
        guard let fav = args["favorite"] as? Bool else { throw ToolError(message: "缺少 favorite（true / false）") }
        var ids = library.favorites() ?? []
        ids.removeAll { $0 == t.id }
        if fav { ids.append(t.id) }
        try library.saveFavorites(ids)
        return fav ? "已收藏“\(t.name)”" : "已取消收藏“\(t.name)”"

    case "validate_script":
        let objects = try parseScript(str(args, "script") ?? "")
        let p = problemsText(objects)
        return "脚本正确，共 \(objects.count) 个对象（包括自动生成的立体顶点、坐标轴直线）。\(p.isEmpty ? "所有对象都能作出。" : p)\n\n对象：\n\(objectList(objects))"

    case "script_reference":
        return ConstructionScript.reference

    default:
        throw ToolError(message: "没有工具 \(name)")
    }
}

// MARK: - 主循环

func handle(_ msg: [String: Any]) {
    let id = msg["id"]
    let method = msg["method"] as? String ?? ""
    let params = msg["params"] as? [String: Any] ?? [:]
    func reply(_ result: [String: Any]) {
        guard let id else { return }
        send(["jsonrpc": "2.0", "id": id, "result": result])
    }
    func error(_ code: Int, _ message: String) {
        guard let id else { return }
        send(["jsonrpc": "2.0", "id": id, "error": ["code": code, "message": message]])
    }
    switch method {
    case "initialize":
        let requested = params["protocolVersion"] as? String ?? "2025-06-18"
        reply([
            "protocolVersion": requested,
            "capabilities": ["tools": ["listChanged": false]],
            "serverInfo": ["name": "geosketch", "title": "GeoSketch", "version": "0.3.7"],
            "instructions": serverInstructions,
        ])
    case "ping":
        reply([:])
    case "tools/list":
        reply(["tools": tools])
    case "tools/call":
        let name = params["name"] as? String ?? ""
        let args = params["arguments"] as? [String: Any] ?? [:]
        guard tools.contains(where: { $0["name"] as? String == name }) else {
            error(-32602, "Unknown tool: \(name)")
            return
        }
        do {
            let r = try callFigureTool(name, args) ?? ToolResult(text: callTool(name, args))
            var content: [[String: Any]] = [["type": "text", "text": r.text]]
            if let png = r.png { content.append(["type": "image", "data": png.base64EncodedString(), "mimeType": "image/png"]) }
            reply(["content": content, "isError": false])
        } catch let e as ToolError {
            reply(["content": [["type": "text", "text": e.message]], "isError": true])
        } catch {
            reply(["content": [["type": "text", "text": "出错了：\(error.localizedDescription)"]], "isError": true])
        }
    default:
        if method.hasPrefix("notifications/") { return }   // 通知不需要回复
        error(-32601, "Method not found: \(method)")
    }
}

if CommandLine.arguments.contains("--version") {
    print("geosketch-mcp 0.3.3")
    exit(0)
}
log("started, library at \(library.base.path)")
while let line = readLine(strippingNewline: true) {
    let trimmed = line.trimmingCharacters(in: .whitespaces)
    if trimmed.isEmpty { continue }
    guard let data = trimmed.data(using: .utf8),
          let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
        send(["jsonrpc": "2.0", "id": NSNull(), "error": ["code": -32700, "message": "Parse error"]])
        continue
    }
    handle(obj)
}
