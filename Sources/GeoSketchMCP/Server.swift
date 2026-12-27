import Foundation
import GeoKernel

// GeoSketch 的 MCP 服务（JSON-RPC 2.0）：协议、工具和模板。Mac 版和 Windows 版（编进网页内核，见 web/Sources/GeoMCP）共用；
// 和系统打交道的部分（收发消息、文件、调用 App、识图、录动画）各自在 MacHost.swift、WebHost.swift 里。

let library = TemplateLibrary()
/// 和 App 的版本号一致，发布时一起改
let version = "0.5.4"

// MARK: - 协议

struct ToolError: Error { let message: String }

// Claude Code 只读前 2000 个字符左右，最要紧的写在前面
let serverInstructions = """
GeoSketch 是一个 \(Host.system) 几何画板，能画平面几何、函数、立体几何、三维曲面的教材配图。图形用“构造脚本”表示，一行一个对象，例如：
  A = point(0, 0)
  B = point(4, 0)
  c = circle(A, B)
常用写法在 draw_figures 的说明里；第一次画几何题先看 script_reference 的 topic=examples（题目和写法对照），用到别的构造再查对应的 topic。

\(FigureGuide.short)

画图（一张或很多张）：把全部脚本放进一次 draw_figures，它会检查脚本、核对 check 里的等式、返回总览图并存成文件；看图，只重画有问题的。不用先 validate_script、preview。图很多时把脚本写进一个文件（每张前面一行 “=== 图名”）给 file。
照着图片重画（识图）：read_images 一次读完全部图片，得到坐标格和文字位置 → 写脚本（自由点读坐标，其余用构造）→ compare_images 一次对照全部，只改没对上的 → draw_figures 导出。
提示词 draw、redraw、explain 里有画图的规矩。

给用户看：用 open_sketch 在 GeoSketch 窗口里打开文件；不要自己运行命令、找程序或操作电脑去开它。
改现成的：只改几个对象用 edit_objects，不要整份重写；改模板先 get_template 再 update_template（没写出来的对象会被删除）。图形里的数据用 measure 或 check 核对，不要凭图估计。
动画：滑块和线上、圆上、曲线上的点可以动，用 set_animation 设置，用 export_animation 录成 MP4。
设置、快捷键、工作区只在用户要求时改；不要覆盖用户的文件，除非用户要求。删除的模板可以用 restore_template 恢复。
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
     "description": "用构造脚本新建一个模板，平面图或三维图（point3、cube… 只能一个场景）都行。分类可以是已有分类（坐标系、函数与三角、平面几何、立体几何、线面关系、棱锥与外接球…）或新分类。",
     "inputSchema": schema([
        "name": ["type": "string", "description": "模板名字"],
        "category": ["type": "string", "description": "分类，默认“其他”，三维的默认“立体几何”"],
        "script": ["type": "string", "description": "构造脚本（语法见 script_reference）"],
        "favorite": ["type": "boolean", "description": "同时加入收藏"],
     ], required: ["name", "script"])],
    ["name": "update_template", "title": "修改模板",
     "description": "修改模板：替换构造脚本（整份替换，平面、三维不能互换）、改名、移动分类。内置模板也可以修改（保存为修改版，可恢复默认），但分类固定。",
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
     "description": "构造脚本的完整语法。只需要某一类时给 topic，省时间：\(ConstructionScript.topics.map { "\($0.key) \($0.title)" }.joined(separator: "；"))。不给就是全部（很长）。",
     "inputSchema": schema(["topic": ["type": "array", "items": ["type": "string", "enum": ConstructionScript.topics.map(\.key)], "description": "要哪几类，可以给几个"]]),
     "annotations": ["readOnlyHint": true]],
] + figureTools + batchTools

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
    (t.isSpace ? "三维，" : "") + (library.isBuiltin(t.id) ? (library.isModified(t.id) ? "内置·已修改" : "内置") : "自己的")
}

func favoriteSet() -> Set<UUID> { Set(library.favorites() ?? []) }

/// 模板的内容：平面图，或只有一个场景的三维图
func templateContent(_ script: String, old: [GeoObject] = []) throws -> Sketch {
    let s: Sketch
    do { s = try parseAny(script, old: old) } catch let e as ToolError { throw ToolError(message: "构造脚本有错误：\n\(e.message)") }
    guard !isEmpty(s) else { throw ToolError(message: "构造脚本是空的") }
    if let n = s.space?.scenes.count, n > 1 { throw ToolError(message: "一个模板只能存一个场景，这里有 \(n) 个：分成几个模板存") }
    return s
}

func undefinedText(_ s: Sketch) -> String {
    if s.space == nil { return problemsText(s.objects) }
    let bad = undefined(s)
    return bad.isEmpty ? "" : "\n作不出来：" + bad.joined(separator: "、")
}

/// old：改写已有的图时，原来的对象（标签位置按原来的）
func parseScript(_ script: String, old: [GeoObject] = []) throws -> [GeoObject] {
    do {
        var s = Sketch(objects: try ConstructionScript.parse(script))
        s.placeLabels(script: script, old: old)
        return s.objects
    } catch let e as ScriptError {
        let all = ConstructionScript.diagnose(script)
        throw ToolError(message: "构造脚本有错误：\n" + (all.isEmpty ? e.description : all.joined(separator: "\n")))
    }
}

/// 新画的图：凑坐标的点换成构造，只为作图用的点不露出来。old：原来就有的点不动。返回要告诉 AI 的话
struct Tidied {
    var done = "", loose: [String] = []
    var text: String { done + loose.map { "\n" + $0 }.joined() }
}
func tidy(_ s: inout Sketch, old: [GeoObject] = []) -> Tidied {
    guard s.space == nil else { return Tidied() }
    let kept = Set(old.map(\.name))
    let new = Set(s.objects.filter { !kept.contains($0.name) }.map(\.id))
    // 圆点和字母都关掉的点，画面上看不见却能点中
    for i in s.objects.indices where new.contains(s.objects[i].id) && s.objects[i].kind == .point && s.objects[i].animation == nil {
        if !s.objects[i].style.showDot || s.objects[i].style.pointSize == 0, !s.objects[i].label.visible { s.objects[i].hidden = true }
    }
    let r = s.makeDraggable(among: new)
    let bare = s.objects.filter { o in
        guard o.kind == .point, new.contains(o.id), !o.hidden, o.showWhen == nil, !o.label.visible, !s.objects.contains(where: { $0.kind == .solid }) else { return false }
        return true
    }.map(\.name)
    return Tidied(done: Sketch.DragReport(changed: r.changed, angles: r.angles).text,
            loose: (r.loose.isEmpty ? [] : [String(Sketch.DragReport(loose: r.loose).text.dropFirst())])
                + (bare.isEmpty ? [] : ["看得见却没有字母的点：\(bare.joined(separator: "、"))。题里有这个点就去掉 showLabel=false，只为作图用的加 hidden"]))
}

/// 图里的关系，拿去和题目对照
func relationsText(_ s: Sketch) -> String {
    let t = s.relations()
    return t.isEmpty ? "" : "\n图里现在是（和题目逐条对照，读错、漏掉的就改）：\(t.count > 700 ? t.prefix(700) + "…" : t)"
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

/// 按工具的参数说明整理 AI 给的参数：写法不同但看得懂的转过来（脚本给成一行一行的数组、数组给成一段 JSON 文字、"true"、"3"），
/// 看不懂的报错。以前当作没给，结果是改了一半还说改好了。unused：工具没有的参数，提醒一声
func fit(_ v: Any, _ schema: [String: Any], _ at: String, _ unused: inout [String]) throws -> Any {
    func json(_ open: Character) -> Any? {
        guard let s = v as? String, s.drop(while: \.isWhitespace).first == open else { return nil }
        return try? JSONSerialization.jsonObject(with: Data(s.utf8))
    }
    switch schema["type"] as? String {
    case "string":
        if v is String { return v }
        if let list = v as? [String], list.count == 1 || ["script", "set"].contains(at.split(separator: ".").last ?? "") { return list.joined(separator: "\n") }
        if let n = number(v) { return n == n.rounded() ? "\(Int(n))" : "\(n)" }
        throw ToolError(message: "\(at) 要写成一段文字")
    case "number":
        if number(v) != nil { return v }
        if let s = v as? String, let n = Double(s), n.isFinite { return n }
        throw ToolError(message: "\(at) 要写成数字")
    case "boolean":
        if v is Bool { return v }
        if let s = v as? String, let b = ["true": true, "false": false][s.lowercased()] { return b }
        if let n = number(v), n == 0 || n == 1 { return n == 1 }
        throw ToolError(message: "\(at) 要写成 true 或 false")
    case "array":
        let list = v as? [Any] ?? json("[") as? [Any] ?? [v], item = schema["items"] as? [String: Any] ?? [:]
        if (v as? String)?.isEmpty == true { return [Any]() }
        var out: [Any] = []
        for (i, x) in list.enumerated() { out.append(try fit(x, item, "\(at) 第 \(i + 1) 项", &unused)) }
        if item["type"] as? String == "string" { return out.compactMap { $0 as? String } }
        return out
    case "object":
        let props = schema["properties"] as? [String: [String: Any]] ?? [:]
        if let s = v as? String, json("{") == nil, schema["required"] as? [String] == ["path"] { return ["path": s] }
        guard let o = v as? [String: Any] ?? json("{") as? [String: Any] else { throw ToolError(message: "\(at) 要写成 {\(props.keys.sorted().map { "\"\($0)\": …" }.joined(separator: ", "))}") }
        return props.isEmpty ? o : try fit(o, props, at + ".", &unused)
    default: return v
    }
}
func fit(_ args: [String: Any], _ props: [String: [String: Any]], _ at: String, _ unused: inout [String]) throws -> [String: Any] {
    var out: [String: Any] = [:]
    for (k, v) in args.sorted(by: { $0.key < $1.key }) where !(v is NSNull) {
        if let p = props[k] { out[k] = try fit(v, p, at + k, &unused) } else { unused.append(at + k) }
    }
    return out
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
                out.append("- \(favs.contains(t.id) ? "★ " : "")\(t.name)  [\(kindText(t))]  \(t.count) 个对象  id: \(t.id.uuidString)")
            }
        }
        if out.isEmpty { return cat.map { "分类“\($0)”里没有模板。现有分类：\(library.categories().joined(separator: "、"))" } ?? "没有模板" }
        return out.joined(separator: "\n")

    case "get_template":
        let t = try findTemplate(str(args, "template") ?? "")
        let board = t.asSketch.space
        let script = board.map { ConstructionScript.export($0) } ?? ConstructionScript.export(t.objects)
        return """
        模板：\(t.name)
        id：\(t.id.uuidString)
        分类：\(t.category)（\(kindText(t))\(favoriteSet().contains(t.id) ? "，已收藏" : "")）
        对象：\(t.count) 个

        构造脚本：
        ```
        \(script)
        ```
        """ + (board == nil ? "\n\n对象说明：\n\(objectList(t.objects))" : "")

    case "create_template":
        guard let name = str(args, "name")?.trimmingCharacters(in: .whitespaces), !name.isEmpty else {
            throw ToolError(message: "缺少模板名字")
        }
        var made = try templateContent(str(args, "script") ?? "")
        let drag = tidy(&made)
        var category = str(args, "category")?.trimmingCharacters(in: .whitespaces) ?? ""
        if category.isEmpty { category = made.space == nil ? "其他" : "立体几何" }
        var t = SketchTemplate(name: name, category: category)
        t.setContent(made)
        try library.save(t)
        var note = ""
        if args["favorite"] as? Bool == true {
            try library.saveFavorites((library.favorites() ?? []) + [t.id])
            note = "，已收藏"
        }
        let dup = allTemplates().filter { $0.name == name && $0.id != t.id }.isEmpty ? "" : "\n（已有同名模板，之后请用 id 指定）"
        return "已新建\(t.isSpace ? "三维" : "")模板“\(name)”（分类：\(category)\(note)），\(t.count) 个对象，id：\(t.id.uuidString)\(dup)\(undefinedText(made))\(drag.text)"

    case "update_template":
        var t = try findTemplate(str(args, "template") ?? "")
        let builtin = library.isBuiltin(t.id)
        var changes: [String] = []
        var problems = ""
        if let script = str(args, "script") {
            var made = try templateContent(script, old: t.objects)
            let drag = tidy(&made, old: t.objects)
            guard (made.space != nil) == t.isSpace else { throw ToolError(message: "“\(t.name)”是\(t.isSpace ? "三维" : "平面")模板，不能换成\(t.isSpace ? "平面图" : "三维图")；用 create_template 另存一个") }
            if let old = t.asSketch.space { made.space = try SpaceEdit.replacing(old, with: script) }   // 还在的对象留着编号和动画
            else { made.objects = t.objects.filter { $0.kind == .image } + made.objects }   // 脚本里写不了图片，原样保留
            t.setContent(made)
            changes.append("内容（\(t.count) 个对象）")
            problems = undefinedText(made) + drag.text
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
        if ConstructionScript.isSpace(str(args, "script") ?? "") {
            let s = try parseAny(str(args, "script")!), bad = undefined(s)
            return "三维脚本正确，共 \(s.space!.scenes.reduce(0) { $0 + $1.objects.count }) 个对象。" + (bad.isEmpty ? "所有对象都能作出。" : "作不出来：" + bad.joined(separator: "、"))
        }
        let objects = try parseScript(str(args, "script") ?? "")
        let p = problemsText(objects)
        return "脚本正确，共 \(objects.count) 个对象（包括自动生成的立体顶点、坐标轴直线）。\(p.isEmpty ? "所有对象都能作出。" : p)\n\n对象：\n\(objectList(objects))"

    case "script_reference":
        let keys = args["topic"] as? [String] ?? (args["topic"] as? String).map { [$0] } ?? []
        guard let t = ConstructionScript.reference(topics: keys) else { throw ToolError(message: "topic 只能是 " + ConstructionScript.topics.map(\.key).joined(separator: "、")) }
        return t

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
            "capabilities": ["tools": ["listChanged": false], "prompts": ["listChanged": false]],
            "serverInfo": ["name": "geosketch", "title": "GeoSketch", "version": version],
            "instructions": serverInstructions,
        ])
    case "ping":
        reply([:])
    case "prompts/list":
        reply(["prompts": promptList])
    case "prompts/get":
        guard let r = promptResult(params["name"] as? String ?? "", params["arguments"] as? [String: Any] ?? [:]) else { error(-32602, "Unknown prompt"); return }
        reply(r)
    case "tools/list":
        reply(["tools": tools])
    case "tools/call":
        let name = params["name"] as? String ?? ""
        guard let tool = tools.first(where: { $0["name"] as? String == name }) else {
            error(-32602, "Unknown tool: \(name)")
            return
        }
        let props = (tool["inputSchema"] as? [String: Any])?["properties"] as? [String: [String: Any]] ?? [:]
        var unused: [String] = []
        var note: String { unused.isEmpty ? "" : "\n（这个工具没有参数 \(unused.joined(separator: "、"))，没有用上。可用的参数：\(props.keys.sorted().joined(separator: "、"))）" }
        do {
            let args = try fit(params["arguments"] as? [String: Any] ?? [:], props, "", &unused)
            let r = try callFigureTool(name, args) ?? ToolResult(text: callTool(name, args))
            var content: [[String: Any]] = [["type": "text", "text": r.text + note]]
            for png in r.images { content.append(["type": "image", "data": png.base64EncodedString(), "mimeType": "image/png"]) }
            reply(["content": content, "isError": r.failed])
        } catch let e as ToolError {
            reply(["content": [["type": "text", "text": e.message + note]], "isError": true])
        } catch {
            reply(["content": [["type": "text", "text": "出错了：\(error.localizedDescription)"]], "isError": true])
        }
    default:
        if method.hasPrefix("notifications/") { return }   // 通知不需要回复
        error(-32601, "Method not found: \(method)")
    }
}

