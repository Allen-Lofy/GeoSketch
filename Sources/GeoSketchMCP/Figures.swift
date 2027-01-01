import Foundation
import GeoKernel

// 看图、导出、读写 .geosketch 文件、增量修改、测量、设置与工作区。
// 画图和设置要用到 App 的代码，由 helper 完成（Mac 版另开一次 GeoSketch，Windows 版在同一个内核里）。

/// 工具的结果：文字，可以带图
struct ToolResult {
    var text: String
    var images: [Data] = []
    var failed = false

    init(text: String, png: Data? = nil) { self.text = text; images = png.map { [$0] } ?? [] }
    init(text: String, images: [Data], failed: Bool = false) { self.text = text; self.images = images; self.failed = failed }
}

// MARK: - 参数

let sourceProps: [String: [String: Any]] = [
    "script": ["type": "string", "description": "构造脚本（与 template、path 三选一）"],
    "template": ["type": "string", "description": "模板的 id 或名字"],
    "path": ["type": "string", "description": ".geosketch 文件的绝对路径（可以用 ~）"],
]
func withSource(_ more: [String: [String: Any]] = [:]) -> [String: [String: Any]] { sourceProps.merging(more) { a, _ in a } }
let stringList: [String: Any] = ["type": "array", "items": ["type": "string"]]
let sceneArg: [String: Any] = ["type": "string", "description": "三维画板有几个场景时，要哪一个（名字）；默认当前场景"]

let figureTools: [[String: Any]] = [
    ["name": "preview", "title": "看图",
     "description": "把一个构造脚本、模板或 .geosketch 文件画成图片给你看，并指出作不出来的对象、互相压住的标签。改完模板、文件后用它检查；画新图用 draw_figures，一次就能检查、看图、存文件。",
     "inputSchema": schema(withSource([
        "width": ["type": "number", "description": "画面宽（点），默认 800"],
        "height": ["type": "number", "description": "画面高（点），默认 560"],
     ])), "annotations": ["readOnlyHint": true]],
    ["name": "export_figure", "title": "导出图形",
     "description": "导出一张图：PNG、\(Host.formats.contains("pdf") ? "PDF、" : "")SVG（矢量）或 TikZ 代码（很多张用 draw_figures）。除 TikZ 外必须给 output；TikZ 不给 output 时直接返回代码。PNG、SVG 里带着图形数据（平面图），拖回 GeoSketch 可以继续编辑；白色底色导出为透明。",
     "inputSchema": schema(withSource([
        "format": ["type": "string", "enum": Host.formats],
        "output": ["type": "string", "description": "保存到的绝对路径，扩展名与格式一致（\(Host.formats.map { $0 == "tikz" ? ".tex" : "." + $0 }.joined(separator: " / "))）"],
        "overwrite": ["type": "boolean", "description": "文件已存在时覆盖，默认 false"],
        "scale": ["type": "number", "description": "PNG 的倍数，默认 3"],
        "width": ["type": "number", "description": "脚本和模板的画面宽（点），默认 800；.geosketch 文件按它自己的缩放"],
        "height": ["type": "number", "description": "画面高，默认 560"],
        "factor": ["type": "number", "description": "TikZ 的缩放，默认 0.6"],
        "document_font": ["type": "boolean", "description": "TikZ 的字号跟随文档正文"],
     ]), required: ["format"])],
    ["name": "set_animation", "title": "设置动画",
     "description": "给 .geosketch 文件或模板里能动的对象（滑块，线上、圆上、曲线上、棱上的点）加上或修改动画设置，它们会出现在 App 的运动控制台里；remove=true 移出。没写的设置保持原样。也可以直接在构造脚本里写 animDir、animSpeed、animOnce、animFrom、animTo、autoplay、anim 属性（见 script_reference）。三维画板的文件：能动的还有展开图，名字写“视角”就是让视角转动；设置是 seconds（走一趟几秒）、direction（forward 循环、bounce 来回）、once、degrees（视角转多少度），这些只能在这里设，不能写在脚本里。",
     "inputSchema": schema([
        "scene": sceneArg,
        "template": sourceProps["template"]!, "path": sourceProps["path"]!,
        "objects": ["type": "array", "description": "每个对象的设置", "items": ["type": "object", "properties": [
            "name": ["type": "string", "description": "对象名字"],
            "direction": ["type": "string", "enum": ["bounce", "forward", "backward"], "description": "往返 / 正向（圆上为逆时针）/ 反向"],
            "speed": ["type": "number", "description": "速度倍数，1 为中速（点每秒在屏幕上走约 100 点，滑块 4 秒一趟），慢 0.4、快 2.5"],
            "once": ["type": "boolean", "description": "只播放一次（转一圈 / 走一个来回 / 走到头就停）"],
            "from": ["type": "number", "description": "滑块只在 from…to 之间动"], "to": ["type": "number"],
            "autoplay": ["type": "boolean", "description": "打开文件时自动播放"],
            "seconds": ["type": "number", "description": "只用于三维：走一趟几秒"],
            "degrees": ["type": "number", "description": "只用于三维的“视角”：转多少度，负数反着转，默认 360"],
            "remove": ["type": "boolean", "description": "移出运动控制台（去掉动画设置）"],
        ], "required": ["name"]]],
     ], required: ["objects"]), "annotations": ["destructiveHint": true]],
    ["name": "read_sketch", "title": "读取画板文件",
     "description": "读取一个 .geosketch 文件的构造脚本和对象说明。修改前先读。",
     "inputSchema": schema(["path": sourceProps["path"]!], required: ["path"]), "annotations": ["readOnlyHint": true]],
    ["name": "create_sketch", "title": "新建画板文件",
     "description": "用构造脚本新建一个 .geosketch 文件。要给用户看，再用 open_sketch 打开。\n\(FigureGuide.short)",
     "inputSchema": schema([
        "path": sourceProps["path"]!, "script": ["type": "string", "description": "构造脚本"],
        "overwrite": ["type": "boolean", "description": "文件已存在时覆盖（会先备份），默认 false"],
     ], required: ["path", "script"])],
    ["name": "open_sketch", "title": "在 GeoSketch 里打开",
     "description": "打开 GeoSketch 窗口给用户看：给了 path 就显示这个 .geosketch 文件，不给就只打开程序。用户说“打开、显示、启动 GeoSketch”时用它，不要自己运行命令、找程序的位置或操作电脑。只在用户要看窗口时用。",
     "inputSchema": schema(["path": ["type": "string", "description": ".geosketch 文件的绝对路径，可以不填"]]), "annotations": ["readOnlyHint": true]],
    ["name": "update_sketch", "title": "改写画板文件",
     "description": "用新的完整脚本替换 .geosketch 文件里的图形（图片、底色、视图保留；会先备份）。只改一部分时用 edit_objects。\n\(FigureGuide.short)",
     "inputSchema": schema(["path": sourceProps["path"]!, "script": ["type": "string", "description": "新的完整构造脚本"]], required: ["path", "script"]),
     "annotations": ["destructiveHint": true]],
    ["name": "edit_objects", "title": "修改几个对象",
     "description": "只改模板或 .geosketch 文件里的几个对象，其余不动。依次：remove 删除 → rename 改名 → set 执行脚本行（已有的名字是重新定义，没写的样式和标签保持原样；新名字是新增）。有一步不成立就什么都不改。\n\(FigureGuide.short)",
     "inputSchema": schema([
        "scene": sceneArg,
        "template": sourceProps["template"]!, "path": sourceProps["path"]!,
        "polygon": ["type": "object", "description": "二维多边形保留第一条边，设为特殊图形。corner 为顶角或直角的顶点名，默认第三点。free 恢复任意。",
                    "properties": ["name": ["type":"string"], "shape": ["type":"string", "enum": PolygonInfo.Shape.allCases.map { $0.rawValue }], "corner": ["type":"string"]],
                    "required": ["name","shape"]],
        "set": ["type": "string", "description": "构造脚本行，例如 \"B = point(3, 1)\\ns = segment(A, B) [color=red]\""],
        "remove": stringList.merging(["description": "要删除的对象名字"]) { a, _ in a },
        "cascade": ["type": "boolean", "description": "连依赖它们的对象一起删，默认 false（有依赖时报错）"],
        "relabel": ["type": "boolean", "description": "让全部字母重新自动避开线和别的字母（以前画的图字母压线时用）；用户自己摆好的位置也会变"],
        "rename": ["type": "array", "items": ["type": "object", "properties": ["from": ["type": "string"], "to": ["type": "string"]], "required": ["from", "to"]]],
     ]), "annotations": ["destructiveHint": true]],
    ["name": "measure", "title": "测量",
     "description": "计算长度、角度、面积、坐标等，能认出精确值（例如 9π−4、√2/2）。不给 expressions 时列出主要的量。用来核对题目数据。",
     "inputSchema": schema(withSource([
        "scene": sceneArg,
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
     "description": "工具栏的全部工作区、三维工具栏、各自的分栏和分组，以及可用的工具。",
     "inputSchema": schema([:]), "annotations": ["readOnlyHint": true]],
    ["name": "change_workspace", "title": "新建 / 修改 / 删除工作区",
     "description": "工作区决定工具栏显示哪些工具。create 新建；update 改名、改工具（tools 整份替换，或 add / remove 增减）；delete 删除；restore 恢复自带的（写了 workspace 只恢复那一个，不写就全部恢复）。正在运行的 App 立即生效。\n整理工具栏：工作区分成几栏，一栏里有几格，一格放一个或几个同类的工具；折叠时一格只显示一个图标，双击或长按换同格的。只收几个工具用 group，全部重排用 sections。先用 list_workspaces 看现在怎么分的。\n三维画板的工具栏只有一份：workspace 写“三维工具栏”，action 用 update，其余写法一样，工具用三维工具的名字。",
     "inputSchema": schema([
        "action": ["type": "string", "enum": ["create", "update", "delete", "restore"]],
        "workspace": ["type": "string", "description": "工作区的 id 或名字（update、delete、restore）；三维画板的写“三维工具栏”"],
        "name": ["type": "string", "description": "新名字"],
        "tools": stringList.merging(["description": "工具的 id 或中文名"]) { a, _ in a },
        "add": stringList, "remove": stringList,
        "sections": ["type": "array", "description": "整份重排（没写到的工具不再显示），例如 [{\"name\": \"作图\", \"groups\": [[\"点\"], [\"线段\", \"直线\", \"射线\"]]}]",
                     "items": ["type": "object", "properties": ["name": ["type": "string"], "groups": ["type": "array", "items": stringList] as [String: Any]] as [String: Any], "required": ["name", "groups"]] as [String: Any]] as [String: Any],
        "group": stringList.merging(["description": "把这几个工具收成一格，放在第一个工具现在的位置；还没显示的会加进来"]) { a, _ in a },
        "ungroup": stringList.merging(["description": "把这些工具从所在的格里拆出来，各占一格"]) { a, _ in a },
        "reset_layout": ["type": "boolean", "description": "分栏、分组回到默认排列（显示哪些工具不变）"],
        "folded": ["type": "boolean", "description": "折叠（一格只显示一个）还是全部展开；对所有工作区和三维工具栏生效。只要一列（单栏）用 update_settings 的 toolbarSingle"],
        "use": ["type": "boolean", "description": "同时切换到这个工作区"],
     ], required: ["action"]), "annotations": ["destructiveHint": true]],
]

// MARK: - 文件

func fileURL(_ raw: String?, ext: String) throws -> FilePath {
    guard let raw, !raw.isEmpty else { throw ToolError(message: "缺少文件路径") }
    guard let u = Files.absolute(raw) else { throw ToolError(message: "请用绝对路径（或以 ~ 开头）：\(raw)") }
    guard u.pathExtension.lowercased() == ext else { throw ToolError(message: "文件的扩展名应是 .\(ext)：\(raw)") }
    return u
}

func readSketch(_ u: FilePath) throws -> Sketch {
    guard Files.exists(u) else { throw ToolError(message: "没有这个文件：\(u.path)") }
    do { return try JSONDecoder().decode(Sketch.self, from: Files.read(u)) } catch { throw ToolError(message: "\(u.lastPathComponent) 不是 GeoSketch 画板，或者已损坏") }
}

/// 覆盖之前先备份（最多留 50 份）
func backup(_ u: FilePath) throws -> FilePath? {
    guard Files.exists(u) else { return nil }
    let dir = Files.backups
    try Files.makeDirectory(dir)
    let stem = "\(u.deletingPathExtension().lastPathComponent) \(Files.timestamp())"
    var dst = dir.appendingPathComponent("\(stem).geosketch"), i = 2
    while Files.exists(dst) { dst = dir.appendingPathComponent("\(stem)-\(i).geosketch"); i += 1 }
    try Files.copy(u, to: dst)
    for old in Files.oldestFirst(dir, ext: "geosketch").dropLast(50) { Files.remove(old) }
    return dst
}

func write(_ s: Sketch, to u: FilePath) throws {
    let dir = u.deletingLastPathComponent()
    guard Files.isDirectory(dir) else { throw ToolError(message: "文件夹不存在：\(dir.path)") }
    let enc = JSONEncoder()
    enc.outputFormatting = [.prettyPrinted, .sortedKeys]
    try Files.write(enc.encode(s), to: u)
}

/// JSON 里的数。大得离谱的收到 ±10 亿以内：换成整数时才不会出错
func number(_ v: Any?) -> Double? { (v is String ? nil : (v as? Double) ?? (v as? Int).map(Double.init)).map { min(1e9, max(-1e9, $0)) } }

/// 三选一：脚本、模板、文件
func source(_ args: [String: Any]) throws -> (sketch: Sketch, title: String, isFile: Bool) {
    let given = ["script", "template", "path"].filter { !(str(args, $0) ?? "").isEmpty }
    guard given.count == 1 else { throw ToolError(message: "script、template、path 要给且只给一个") }
    switch given[0] {
    case "script":
        do { return (try parseAny(str(args, "script")!), "脚本", false) } catch let e as ToolError { throw ToolError(message: "构造脚本有错误：\n\(e.message)") }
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

func sketchJSON(_ s: Sketch) throws -> Any { try JSONSerialization.jsonObject(with: JSONEncoder().encode(s)) }

func renderRequest(_ s: Sketch, _ args: [String: Any], format: String) throws -> [String: Any] {
    var r: [String: Any] = ["op": "render", "sketch": try sketchJSON(s), "format": format]
    for k in ["width", "height", "factor", "scale"] { if let v = number(args[k]) { r[k] = v } }
    if let v = args["document_font"] as? Bool { r["documentFont"] = v }
    return r
}

/// 要改、要量的是哪个场景
func sceneIndex(_ b: SpaceBoard, _ args: [String: Any]) throws -> Int {
    guard let n = str(args, "scene"), !n.isEmpty else { return min(max(0, b.current), b.scenes.count - 1) }
    if let i = b.scenes.firstIndex(where: { $0.name == n }) { return i }
    throw ToolError(message: "没有叫 \(n) 的场景。现有：" + b.scenes.map(\.name).joined(separator: "、"))
}

// MARK: - 工具

func callFigureTool(_ name: String, _ args: [String: Any]) throws -> ToolResult? {
    switch name {
    case "preview":
        // 导出好的 PNG：直接给它看
        if let p = str(args, "path"), p.lowercased().hasSuffix(".png") {
            let u = try fileURL(p, ext: "png")
            guard let d = try? Files.read(u) else { throw ToolError(message: "读不了这个文件：\(u.path)") }
            guard d.count < 4_000_000 else { throw ToolError(message: "这张图太大（\(d.count / 1_000_000) MB），用 script 或 .geosketch 文件看") }
            return ToolResult(text: u.lastPathComponent, png: d)
        }
        let (s, title, _) = try source(args)
        var req = try renderRequest(s, args, format: "png")
        req["opaque"] = true
        req["scale"] = 1.5
        let out = try helper(req)
        guard let png = (out["data"] as? String).flatMap({ Data(base64Encoded: $0) }) else { throw ToolError(message: "没有画出来") }
        var text = "\(title)，\(s.objects.count + (s.space?.scenes.first?.objects.count ?? 0)) 个对象"
        if let c = out["clashes"] as? [String], !c.isEmpty { text += "\n互相压住的标签：\(c.joined(separator: "；"))" }
        for t in out["pressed"] as? [String] ?? [] { text += "\n" + t }
        return ToolResult(text: text + problemsText(s.objects), png: png)

    case "export_figure":
        let format = str(args, "format") ?? ""
        guard Host.formats.contains(format) else { throw ToolError(message: "format 只能是 \(Host.formats.joined(separator: "、"))") }
        let (s, title, isFile) = try source(args)
        let dst = (str(args, "output") ?? "").isEmpty ? nil : try fileURL(str(args, "output"), ext: format == "tikz" ? "tex" : format)
        if dst == nil, format != "tikz" { throw ToolError(message: "导出 \(format.uppercased()) 要给 output（保存到哪里）") }
        if let dst {
            if Files.exists(dst), args["overwrite"] as? Bool != true { throw ToolError(message: "文件已存在：\(dst.path)。要覆盖就传 overwrite=true") }
            guard Files.isDirectory(dst.deletingLastPathComponent()) else { throw ToolError(message: "文件夹不存在：\(dst.deletingLastPathComponent().path)") }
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
            try Files.write(Data((pre.split(separator: "\n").map { "% 导言区：\($0)" }.joined(separator: "\n") + "\n" + code + "\n").utf8), to: dst)
            return ToolResult(text: "\(title) 已导出：\(dst.path)\n导言区需要：\n\(pre)")
        }
        guard let data = (out["data"] as? String).flatMap({ Data(base64Encoded: $0) }), let dst else { throw ToolError(message: "没有画出来") }
        try Files.write(data, to: dst)
        let size = ((out["size"] as? [Any])?.compactMap(number).map { Int($0) }).flatMap { $0.count == 2 ? "，\($0[0])×\($0[1]) 像素" : nil } ?? ""
        let pressed = (out["pressed"] as? [String] ?? []).map { "\n" + $0 }.joined()
        return ToolResult(text: "\(title) 已导出：\(dst.path)（\(data.count / 1024 + 1) KB\(size)）\(problemsText(s.objects))\(pressed)")

    case "set_animation":
        let byPath = !(str(args, "path") ?? "").isEmpty
        guard byPath != !(str(args, "template") ?? "").isEmpty else { throw ToolError(message: "template、path 要给且只给一个") }
        let list = args["objects"] as? [[String: Any]] ?? []
        guard !list.isEmpty else { throw ToolError(message: "objects 是空的") }
        func apply(_ s: inout Sketch) throws -> String {
            var lines: [String] = []
            for item in list {
                guard let name = (item["name"] as? String).map(plainPrimes), let o = s.objects.first(where: { $0.name == name }) else { throw ToolError(message: "没有叫 \(item["name"] ?? "") 的对象") }
                switch o.definition {
                case .slider, .pointOnLine, .pointOnCircle, .pointOnCurve, .solidEdgePoint, .solidSurfacePoint: break
                default: throw ToolError(message: "\(name) 不能动：能放动画的是滑块，以及线上、圆上、曲线上、棱上、立体表面上的点")
                }
                if item["remove"] as? Bool == true { s[o.id]?.animation = nil; lines.append("\(name)：移出运动控制台"); continue }
                var a = o.animation ?? AnimationSpec()
                if let d = item["direction"] as? String {
                    guard let v = AnimationSpec.Direction(rawValue: d) else { throw ToolError(message: "direction 只能是 bounce、forward、backward") }
                    a.direction = v
                }
                if let v = number(item["speed"]) { guard v > 0, v <= 50 else { throw ToolError(message: "speed 应在 0 到 50 之间") }; a.speed = v }
                if let v = item["once"] as? Bool { a.once = v }
                if let v = item["autoplay"] as? Bool { a.autoplay = v }
                if item.keys.contains("from") { a.from = number(item["from"]) }
                if item.keys.contains("to") { a.to = number(item["to"]) }
                s[o.id]?.animation = a
                var desc = ["速度 ×" + String(format: "%g", a.speed)]
                if let d = a.direction { desc.append(d.title) }
                if a.once { desc.append("只播放一次") }
                if let f = a.from, let t = a.to { desc.append("范围 \(String(format: "%g", f))…\(String(format: "%g", t))") }
                if a.autoplay { desc.append("打开时自动播放") }
                lines.append("\(name)：" + desc.joined(separator: "，"))
            }
            return lines.joined(separator: "\n")
        }
        if byPath {
            let u = try fileURL(str(args, "path"), ext: "geosketch")
            var s = try readSketch(u)
            let text: String
            if let b = s.space { text = try SpaceEdit.setMotion(&s.space!.scenes[try sceneIndex(b, args)], list) } else { text = try apply(&s) }
            let saved = try backup(u)
            try write(s, to: u)
            return ToolResult(text: "\(u.lastPathComponent) 已修改：\n\(text)\n原来的备份在 \(saved?.path ?? "")\(openNote)")
        }
        var t = try findTemplate(str(args, "template")!)
        var s = t.asSketch
        let text = try s.space == nil ? apply(&s) : SpaceEdit.setMotion(&s.space!.scenes[0], list)
        t.setContent(s)
        try library.save(t)
        return ToolResult(text: "模板“\(t.name)”已修改：\n\(text)")

    case "read_sketch":
        let u = try fileURL(str(args, "path"), ext: "geosketch")
        let s = try readSketch(u)
        if let b = s.space {
            let scenes = b.scenes.map { c -> String in
                let motion = c.motion.map { t in "\(t.target.map { x in c.objects.first { $0.id == x }?.name ?? "?" } ?? "视角")（\(t.mode.title)，\(String(format: "%g", t.seconds)) 秒）" }
                return "- \(c.name)：\(c.objects.count) 个对象" + (motion.isEmpty ? "" : "，动画：\(motion.joined(separator: "、"))")
            }
            return ToolResult(text: "文件：\(u.path)\n三维画板，\(b.scenes.count) 个场景：\n\(scenes.joined(separator: "\n"))\n\n构造脚本：\n```\n\(ConstructionScript.export(b))\n```")
        }
        return ToolResult(text: "文件：\(u.path)\n对象：\(s.objects.count) 个\n\n构造脚本：\n```\n\(ConstructionScript.export(s.objects))\n```\n\n对象说明：\n\(objectList(s.objects))")

    case "create_sketch":
        let u = try fileURL(str(args, "path"), ext: "geosketch")
        var made: Sketch
        do { made = try parseAny(str(args, "script") ?? "") } catch let e as ToolError { throw ToolError(message: "构造脚本有错误：\n\(e.message)") }
        let drag = tidy(&made), objects = made.objects
        let exists = Files.exists(u)
        if exists, args["overwrite"] as? Bool != true { throw ToolError(message: "文件已存在：\(u.path)。要覆盖就传 overwrite=true；只改一部分用 edit_objects") }
        var s = made
        if s.space == nil { s.ensureAxisLines() }
        let saved = try backup(u)
        try write(s, to: u)
        return ToolResult(text: "已\(exists ? "覆盖" : "新建") \(u.path)，\(objects.count + (s.space?.scenes.reduce(0) { $0 + $1.objects.count } ?? 0)) 个对象\(saved.map { "。原来的备份在 \($0.path)" } ?? "")\(problemsText(objects))\(drag.text)\(relationsText(s))\(exists ? openNote : "")\(Host.openHint)")

    case "open_sketch":
        if let v = args["path"], !(v is String), !(v is NSNull) { throw ToolError(message: "path 要写成文字：.geosketch 文件的绝对路径") }
        let raw = str(args, "path") ?? ""
        let u = raw.isEmpty ? nil : try fileURL(raw, ext: "geosketch")
        if let u { _ = try readSketch(u) }      // 先看清楚文件在、没有坏
        try Files.open(u)
        return ToolResult(text: u.map { "已经在 GeoSketch 窗口里打开 \($0.path)。之前就开着这个文件的话，窗口里还是旧的内容，请用户关掉那个标签页再打开。" } ?? "GeoSketch 已经打开")

    case "update_sketch":
        let u = try fileURL(str(args, "path"), ext: "geosketch")
        var s = try readSketch(u)
        let script = str(args, "script") ?? ""
        if let b = s.space {
            guard ConstructionScript.isSpace(script) else { throw ToolError(message: "\(u.lastPathComponent) 是三维画板，脚本要用三维的构造（point3、cube…，见 script_reference 的 3d）；平面图请另存成一个新文件") }
            let bad = ConstructionScript.diagnose(script)
            guard bad.isEmpty else { throw ToolError(message: "构造脚本有错误：\n" + bad.joined(separator: "\n")) }
            s.space = try SpaceEdit.replacing(b, with: script)
            guard !isEmpty(s) else { throw ToolError(message: "构造脚本是空的") }
            let saved = try backup(u), miss = undefined(s)
            try write(s, to: u)
            return ToolResult(text: "已改写 \(u.path)，\(s.space!.scenes.count) 个场景、\(s.space!.scenes.reduce(0) { $0 + $1.objects.count }) 个对象。原来的备份在 \(saved?.path ?? "")\(miss.isEmpty ? "" : "\n作不出来：" + miss.joined(separator: "、"))\(openNote)")
        }
        if ConstructionScript.isSpace(script) { throw ToolError(message: "\(u.lastPathComponent) 是平面画板，不能放三维的构造；三维图请用 create_sketch 存成新文件") }
        var made = Sketch(objects: try parseScript(script, old: s.objects))
        guard !made.objects.isEmpty else { throw ToolError(message: "构造脚本是空的") }
        let drag = tidy(&made, old: s.objects), objects = made.objects
        s.objects = s.objects.filter { $0.kind == .image } + objects     // 脚本里写不了图片
        s.ensureAxisLines()
        let saved = try backup(u)
        try write(s, to: u)
        return ToolResult(text: "已改写 \(u.path)，\(s.objects.count) 个对象。原来的备份在 \(saved?.path ?? "")\(problemsText(objects))\(drag.text)\(relationsText(s))\(openNote)")

    case "edit_objects":
        let byPath = !(str(args, "path") ?? "").isEmpty
        guard byPath != !(str(args, "template") ?? "").isEmpty else { throw ToolError(message: "template、path 要给且只给一个") }
        let rename = try (args["rename"] as? [[String: Any]] ?? []).map { r -> (from: String, to: String) in
            guard let a = r["from"] as? String, let b = r["to"] as? String else { throw ToolError(message: "rename 写成 [{\"from\": \"A\", \"to\": \"B\"}]") }
            return (a, b)
        }
        let relabel = args["relabel"] as? Bool ?? false
        func edit(_ s: inout Sketch) throws -> String {
            let labels = relabel ? s.relabel() : 0
            if relabel, args["polygon"] == nil, args["set"] == nil, args["remove"] == nil, args["rename"] == nil { return labels > 0 ? "重新排了 \(labels) 个字母" : "字母已经都是自动避让的" }
            do {
                let c = try SketchEdit.apply(remove: args["remove"] as? [String] ?? [], cascade: args["cascade"] as? Bool ?? false,
                                             rename: rename, script: str(args, "set") ?? "", to: &s)
                if let arg = args["polygon"] as? [String: Any] {
                    guard let name = arg["name"] as? String, let obj = s.objects.first(where: { $0.name == name }),
                          let poly = PolygonEdit(s, obj.id), let shape = PolygonInfo.Shape(rawValue: arg["shape"] as? String ?? "") else {
                        throw ToolError(message: "请检查多边形名称和 shape")
                    }
                    let corner = (arg["corner"] as? String).map { poly.names.firstIndex(of: $0) ?? -1 } ?? 2
                    do { s = try poly.reshape(s, to: shape, corner: corner) }
                    catch { throw ToolError(message: String(describing: error)) }
                    return (c.isEmpty ? "" : c.text + "；") + name + " · " + shape.title
                }
                guard !c.isEmpty else { throw ToolError(message: "没有要改的内容（set、remove、rename、polygon）") }
                return c.text + (labels > 0 ? "；重新排了 \(labels) 个字母" : "") + c.drag.text
            } catch let e as EditError { throw ToolError(message: e.description) }
        }
        if byPath {
            let u = try fileURL(str(args, "path"), ext: "geosketch")
            var s = try readSketch(u)
            if let b = s.space {
                let i = try sceneIndex(b, args)
                do {
                    let c = try SpaceEdit.apply(remove: args["remove"] as? [String] ?? [], cascade: args["cascade"] as? Bool ?? false,
                                                rename: rename, script: str(args, "set") ?? "", to: &s.space!.scenes[i])
                    guard !c.isEmpty else { throw ToolError(message: "没有要改的内容（set、remove、rename）") }
                    let saved = try backup(u), miss = undefined(s)
                    try write(s, to: u)
                    return ToolResult(text: "\(u.lastPathComponent)\(b.scenes.count > 1 ? "（\(b.scenes[i].name)）" : "") 已修改。\(c.text)\n原来的备份在 \(saved?.path ?? "")\(miss.isEmpty ? "" : "\n作不出来：" + miss.joined(separator: "、"))\(openNote)")
                } catch let e as EditError { throw ToolError(message: e.description) }
            }
            let text = try edit(&s)
            let saved = try backup(u)
            try write(s, to: u)
            return ToolResult(text: "\(u.lastPathComponent) 已修改。\(text)\n原来的备份在 \(saved?.path ?? "")\(problemsText(s.objects))\(openNote)")
        }
        var t = try findTemplate(str(args, "template")!)
        var s = t.asSketch
        let text: String
        if s.space != nil {
            do {
                let c = try SpaceEdit.apply(remove: args["remove"] as? [String] ?? [], cascade: args["cascade"] as? Bool ?? false,
                                            rename: rename, script: str(args, "set") ?? "", to: &s.space!.scenes[0])
                guard !c.isEmpty else { throw ToolError(message: "没有要改的内容（set、remove、rename）") }
                text = c.text
            } catch let e as EditError { throw ToolError(message: e.description) }
        } else { text = try edit(&s) }
        guard !isEmpty(s) else { throw ToolError(message: "模板不能是空的；要删除模板用 delete_template") }
        t.setContent(s)
        try library.save(t)
        return ToolResult(text: "模板“\(t.name)”已修改。\(text)\(library.isBuiltin(t.id) ? "\n这是内置模板，可以用 delete_template 恢复默认" : "")\(undefinedText(s))")

    case "measure":
        let (s, title, _) = try source(args)
        let list = args["expressions"] as? [String] ?? []
        if let b = s.space {
            let c = b.scenes[try sceneIndex(b, args)]
            return ToolResult(text: "\(title)（三维\(b.scenes.count > 1 ? "，" + c.name : "")）：\n" + (list.isEmpty ? SpaceEdit.report(c) : SpaceEdit.measure(c, expressions: list)))
        }
        return ToolResult(text: "\(title)：\n" + (list.isEmpty ? SketchEdit.report(s) : SketchEdit.measure(s, expressions: list)) + problemsText(s.objects))

    case "get_settings":
        let out = try helper(["op": "settings"])
        let lines = (out["settings"] as? [[String: Any]] ?? []).map { i -> String in
            let v = Host.text(i["value"]), d = Host.text(i["default"])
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
        return ToolResult(text: "已修改：\n" + list.map { "- \($0["key"] ?? "")：\(Host.text($0["from"])) → \(Host.text($0["to"]))" }.joined(separator: "\n"))

    case "set_shortcut":
        var req: [String: Any] = ["op": "shortcut.set"]
        for k in ["action", "combo", "replace"] { if let v = args[k] { req[k] = v } }
        if args["restore_all"] as? Bool == true { req["restoreAll"] = true }
        return ToolResult(text: try helper(req)["text"] as? String ?? "")

    case "list_workspaces", "change_workspace":
        var req = args
        req["op"] = name == "list_workspaces" ? "workspaces" : "workspace.change"
        let out = try helper(req)
        func names(_ k: String) -> [(String, String)] { (out[k] as? [[String: String]] ?? []).map { ($0["id"] ?? "", $0["title"] ?? "") } }
        let current = out["current"] as? String
        func describe(_ w: [String: Any], _ all: [(String, String)]) -> String {
            let titles = Dictionary(all, uniquingKeysWith: { a, _ in a })
            let tools = w["tools"] as? [String] ?? []
            let mark = [w["id"] as? String == current ? "正在使用" : nil, w["builtin"] as? Bool == true ? (w["modified"] as? Bool == true ? "自带·已改" : "自带") : "自己建的"].compactMap { $0 }.joined(separator: "，")
            let secs = (w["sections"] as? [[String: Any]] ?? []).map { s in
                "  \(s["name"] ?? "")：" + (s["groups"] as? [[String]] ?? []).map { g in
                    let t = g.map { $0 == "select" ? "选择" : titles[$0] ?? $0 }
                    return t.count == 1 ? t[0] : "[" + t.joined(separator: "、") + "]"
                }.joined(separator: " ")
            }
            return "- \(w["name"] ?? "")（\(mark)，\(tools.filter { $0 != "select" }.count) 个工具）id: \(w["id"] ?? "")\n" + secs.joined(separator: "\n")
        }
        func every(_ all: [(String, String)]) -> String { all.map { "\($0.1)（\($0.0)）" }.joined(separator: "、") }
        let space = describe(out["space"] as? [String: Any] ?? [:], names("allSpaceTools"))
        let only = out["only"] as? String == "space", listing = name == "list_workspaces"
        var text = (out["text"] as? String).map { $0 + "\n\n" } ?? ""
        text += "工具栏现在是\(out["folded"] as? Bool == true ? "折叠" : "展开")的\(out["single"] as? Bool == true ? "，单栏，一组一格" : "")。每行一栏；方括号里的工具同在一格。"
        if !only { text += "\n## 工作区\n" + (out["workspaces"] as? [[String: Any]] ?? []).map { describe($0, names("allTools")) }.joined(separator: "\n") }
        if only || listing { text += "\n## 三维画板\n" + space }
        if listing { text += "\n\n## 全部工具\n" + every(names("allTools")) + "\n\n## 全部三维工具\n" + every(names("allSpaceTools")) }
        return ToolResult(text: text)

    default: return try callBatchTool(name, args)
    }
}
