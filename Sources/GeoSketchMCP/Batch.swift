import Foundation
import GeoKernel

// 批量出图、识图（读图、对照）、提示词

let batchTools: [[String: Any]] = [
    ["name": "draw_figures", "title": "批量出图",
     "description": """
     一次画一张或很多张图：检查脚本、按教材的样子排好版、存成文件，并返回一张带编号的总览图供你检查。画图首选这个工具，不用先 validate_script 或 preview；有错的图会列出全部错误和正确写法，不影响其他的，只重画那几张就行。
     \(ConstructionScript.quick)
     更多构造和三维画板（point3、cube、surface3…，脚本里用了就自动按三维画）见 script_reference；画图的规矩见提示词 draw。
     """,
     "inputSchema": schema([
        "figures": ["type": "array", "description": "每张图一项，最多 100 张",
                    "items": schema(["name": ["type": "string", "description": "图名，也是文件名（不带扩展名）"],
                                     "script": ["type": "string", "description": "构造脚本"],
                                     "template": ["type": "string", "description": "不写脚本，用模板库里的图：id 或名字"],
                                     "path": ["type": "string", "description": "不写脚本，用现成的 .geosketch 文件"],
                                     "check": stringList.merging(["description": "要成立的等式，例如 [\"len(A,B)=5\", \"angle(A,C,B)=90\"]，不成立会报出来"]) { a, _ in a }],
                                    required: ["name"])],
        "file": ["type": "string", "description": "图很多时：先把脚本写进一个文本文件，每张图前面一行 “=== 图名”，这里给它的绝对路径（不用再转义反斜杠）"],
        "output_dir": ["type": "string", "description": "存到哪个文件夹（绝对路径，没有就新建）；不给只看图不存"],
        "formats": ["type": "array", "items": ["type": "string", "enum": ["png", "pdf", "svg", "tikz", "geosketch"]], "description": "默认 [\"png\"]；png、svg 里带着图形数据，拖回 GeoSketch 能继续编辑"],
        "style": ["type": "string", "enum": ["plain", "rich", "none"], "description": "plain 黑白习题配图（默认；你写了颜色线型的不动），rich 彩色讲解图，none 完全按脚本"],
        "overwrite": ["type": "boolean", "description": "覆盖同名文件，默认 false"],
        "preview": ["type": "boolean", "description": "返回总览图，默认 true"],
        "width": ["type": "number", "description": "每张的画面宽（点），默认 640"],
        "height": ["type": "number", "description": "画面高，默认 460"],
        "scale": ["type": "number", "description": "PNG 倍数，默认 3"],
        "factor": ["type": "number", "description": "TikZ 缩放，默认 0.6"],
     ])],
    ["name": "read_images", "title": "读图（照着画的第一步）",
     "description": """
     要照着图片画图时先用它：裁掉空白、铺上坐标格（长边 10 个单位，左下角是原点），并认出图里的字母、文字和它们的坐标。照格子读出各点坐标写脚本，再用 compare_images 对照。一次可以给很多张；整页的试卷、讲义（PDF 或照片）会自动把每张图分开，给出各自的 box（compare_images 要用）和页面上的文字；分得不对时自己给 box。从 GeoSketch 导出的 PNG 会直接给出原来的脚本。
     """,
     "inputSchema": schema([
        "images": ["type": "array", "description": "图片或 PDF，最多 24 个",
                   "items": schema(["path": ["type": "string", "description": "绝对路径（PNG、JPEG、HEIC、PDF…）；给文件夹就读里面全部图片"],
                                    "page": ["type": "number", "description": "PDF 的第几页，从 1 起"],
                                    "box": ["type": "array", "items": ["type": "number"], "description": "只要其中一块：[左, 上, 右, 下]，占整张图的百分比，左上角是 0, 0"]],
                                   required: ["path"])],
     ], required: ["images"]), "annotations": ["readOnlyHint": true]],
    ["name": "compare_images", "title": "和原图对照",
     "description": "把你写的脚本画出来，和原图叠在一起比：返回 原图 | 你画的 | 重叠（灰的是对上的，红的是原图有你没画的，蓝的是你多画的），并说出差在哪个坐标附近。脚本用 read_images 的坐标时直接重叠；函数图像等用别的坐标时自动按大小和位置对齐。page、box 和 read_images 时给的一样。",
     "inputSchema": schema([
        "pairs": ["type": "array", "items": schema(["image": ["type": "string", "description": "原图的绝对路径"],
                                                    "page": ["type": "number"], "box": ["type": "array", "items": ["type": "number"]],
                                                    "script": ["type": "string", "description": "构造脚本"],
                                                    "path": ["type": "string", "description": "或者 .geosketch 文件"]], required: ["image"])],
     ], required: ["pairs"]), "annotations": ["readOnlyHint": true]],
]

// MARK: - 出图

private struct Figure {
    var name: String, sketch: Sketch?, errors: [String] = [], notes: [String] = []
}

/// “=== 图名” 隔开的脚本文件
func figureSections(_ text: String) -> [(name: String, script: String)] {
    var out: [(String, [String])] = []
    for line in text.components(separatedBy: .newlines) {
        let t = line.trimmingCharacters(in: .whitespaces)
        if t.hasPrefix("===") { out.append((t.trimmingCharacters(in: CharacterSet(charactersIn: "= \t")), [])) }
        else if !out.isEmpty { out[out.count - 1].1.append(line) }
    }
    return out.map { ($0.0, $0.1.joined(separator: "\n")) }
}

/// 平面或三维的脚本。错误一次报全
func parseAny(_ script: String) throws -> Sketch {
    let bad = ConstructionScript.diagnose(script)
    guard bad.isEmpty else { throw ToolError(message: bad.joined(separator: "\n")) }
    if ConstructionScript.isSpace(script) {
        var s = Sketch()
        s.space = try ConstructionScript.parseSpace(script)
        return s
    }
    return Sketch(objects: try ConstructionScript.parse(script))
}

func isEmpty(_ s: Sketch) -> Bool { s.objects.isEmpty && s.space?.scenes.allSatisfy { $0.objects.isEmpty } ?? true }

/// 作不出来的对象
func undefined(_ s: Sketch) -> [String] {
    guard let b = s.space else { return ConstructionScript.problems(s.objects) }
    return b.scenes.flatMap { c -> [String] in
        let g = SpaceSolver.solve(c)
        return c.objects.filter { o in ![.text, .slider].contains(o.definition.kind) && { if case .undefined? = g[o.id] { return true }; return g[o.id] == nil }() }.map(\.name)
    }
}

/// “len(A,B)=5” 成立吗。不成立时说出实际的值
func failedChecks(_ list: [String], _ s: Sketch) -> [String] {
    let ctx: EvalContext
    if let c = s.space?.scenes.first { ctx = .of(c, geometry: SpaceSolver.solve(c)) } else { ctx = .of(s, result: Solver.solve(s)) }
    return list.compactMap { src in
        let side = src.components(separatedBy: "=").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
        guard side.count == 2 else { return "“\(src)”要写成 式子 = 值" }
        do {
            let v = try side.map { try SketchEdit.spatial(ExprParser.parse($0), ctx).evaluate(ctx) }
            return abs(v[0] - v[1]) <= 1e-4 * max(1, abs(v[1])) ? nil : "\(src) 不成立：左边是 \(String(format: "%.5g", v[0]))" + (Double(side[1]) == nil ? "，右边是 \(String(format: "%.5g", v[1]))" : "")
        } catch { return "\(src) 算不出来：\(error)" }
    }
}

/// 这次运行里自己写出来的文件：再画时直接覆盖
private var written = Set<String>()
/// 上一次画的内容：一模一样的不重画（有的模型会反复发同一段）
private var lastDraw: (key: Data, text: String)?

private let extensions = ["png": "png", "pdf": "pdf", "svg": "svg", "tikz": "tex", "geosketch": "geosketch"]

func drawFigures(_ args: [String: Any]) throws -> ToolResult {
    var plain = args
    plain["overwrite"] = nil
    let file = str(args, "file").flatMap { try? Data(contentsOf: URL(fileURLWithPath: ($0 as NSString).expandingTildeInPath)) } ?? Data()
    let key = ((try? JSONSerialization.data(withJSONObject: plain, options: .sortedKeys)) ?? Data()) + file
    if let l = lastDraw, l.key == key { return ToolResult(text: "和上一次的内容完全一样，图没有变化，没有重画。上次的结果：\(l.text)\n要改就先改脚本；不用改就直接回答用户。") }
    var figures: [Figure] = []
    func add(_ name: String, _ script: String, checks: [String] = []) {
        do {
            let s = try parseAny(script)
            guard !isEmpty(s) else { throw ToolError(message: "脚本是空的") }
            let bad = undefined(s)
            figures.append(Figure(name: name, sketch: s, notes: (bad.isEmpty ? [] : ["作不出来：" + bad.joined(separator: "、")]) + failedChecks(checks, s)))
        } catch { figures.append(Figure(name: name, sketch: nil, errors: [(error as? ToolError)?.message ?? "\(error)"])) }
    }
    if let f = str(args, "file"), !f.isEmpty {
        let u = URL(fileURLWithPath: (f as NSString).expandingTildeInPath)
        guard let t = try? String(contentsOf: u, encoding: .utf8) else { throw ToolError(message: "读不了这个文件：\(f)") }
        let parts = figureSections(t)
        guard !parts.isEmpty else { throw ToolError(message: "\(u.lastPathComponent) 里没有图：每张图前面要有一行 “=== 图名”") }
        for p in parts { add(p.name, p.script) }
    }
    for (i, item) in (args["figures"] as? [[String: Any]] ?? []).enumerated() {
        let name = str(item, "name") ?? "图\(i + 1)", checks = item["check"] as? [String] ?? []
        if let s = str(item, "script"), !s.isEmpty { add(name, s, checks: checks); continue }
        do {
            let s = try source(item.filter { $0.key == "template" || $0.key == "path" }).sketch
            figures.append(Figure(name: name, sketch: s, notes: failedChecks(checks, s)))
        } catch { figures.append(Figure(name: name, sketch: nil, errors: [(error as? ToolError)?.message ?? "\(error)"])) }
    }
    guard !figures.isEmpty else { throw ToolError(message: "要给 figures 或 file") }
    guard figures.count <= 100 else { throw ToolError(message: "一次最多 100 张，这里有 \(figures.count) 张：分几次画") }

    var dir: URL?
    let formats = args["formats"] as? [String] ?? ["png"]
    if let bad = formats.first(where: { extensions[$0] == nil }) { throw ToolError(message: "没有格式 \(bad)，可以用 png、pdf、svg、tikz、geosketch") }
    if let d = str(args, "output_dir"), !d.isEmpty {
        let p = (d as NSString).expandingTildeInPath
        guard p.hasPrefix("/") else { throw ToolError(message: "output_dir 要用绝对路径（或以 ~ 开头）") }
        dir = URL(fileURLWithPath: p, isDirectory: true).standardizedFileURL
        do { try FileManager.default.createDirectory(at: dir!, withIntermediateDirectories: true) } catch { throw ToolError(message: "建不了文件夹 \(p)：\(error.localizedDescription)") }
    }
    var used = Set<String>(), items: [[String: Any]] = [], order: [Int] = []
    for i in figures.indices {
        guard let s = figures[i].sketch else { continue }
        var item: [String: Any] = ["name": figures[i].name, "sketch": try sketchJSON(s)]
        if let dir {
            let stem = String(figures[i].name.map { "/:\\\n\t".contains($0) ? "-" : $0 }).trimmingCharacters(in: CharacterSet(charactersIn: " ."))
            guard !stem.isEmpty, used.insert(stem.lowercased()).inserted else { figures[i].errors.append("图名\(stem.isEmpty ? "是空的" : "重复了")，没有存"); figures[i].sketch = nil; continue }
            var files: [String: String] = [:]
            for f in formats { files[f] = dir.appendingPathComponent(stem + "." + extensions[f]!).path }
            let exist = files.values.filter { !written.contains($0) && FileManager.default.fileExists(atPath: $0) }.sorted()
            if !exist.isEmpty {
                guard args["overwrite"] as? Bool == true else {
                    figures[i].errors.append("文件已存在：\(exist.map { ($0 as NSString).lastPathComponent }.joined(separator: "、"))。要覆盖就传 overwrite=true"); figures[i].sketch = nil; continue
                }
                for p in exist where p.hasSuffix(".geosketch") { _ = try backup(URL(fileURLWithPath: p)) }
            }
            item["files"] = files
        }
        items.append(item)
        order.append(i)
    }
    var sheets: [Data] = []
    if !items.isEmpty {
        var req: [String: Any] = ["op": "figures", "items": items, "style": str(args, "style") ?? "plain", "sheet": args["preview"] as? Bool ?? true]
        for k in ["width", "height", "scale", "factor"] { if let v = args[k] as? NSNumber { req[k] = v } }
        let out = try helper(req, timeout: 300)
        for (i, r) in zip(order, out["items"] as? [[String: Any]] ?? []) {
            if let e = r["error"] as? String { figures[i].errors.append(e); figures[i].sketch = nil }
            else { written.formUnion((items[order.firstIndex(of: i)!]["files"] as? [String: String] ?? [:]).values) }
            figures[i].notes += r["warnings"] as? [String] ?? []
        }
        sheets = images(out)
    }
    let good = figures.filter { $0.sketch != nil }.count
    var text = "画好 \(good) 张" + (good < figures.count ? "，\(figures.count - good) 张没画出来" : "")
    if let dir, good > 0 { text += "，存在 \(dir.path)（\(formats.map { "." + extensions[$0]! }.joined(separator: "、"))）" }
    if !sheets.isEmpty { text += "\n附图按顺序编号（没画出来的不在里面）。" }
    var n = 0
    for f in figures {
        if f.sketch != nil { n += 1 }
        if !f.errors.isEmpty { text += "\n✗ \(f.name)：\(f.errors.joined(separator: "\n"))" }
        else if !f.notes.isEmpty { text += "\n△ \(n) \(f.name)：\(f.notes.joined(separator: "；"))" }
    }
    if figures.allSatisfy({ $0.errors.isEmpty && $0.notes.isEmpty }) { text += "\n程序检查全部通过（能作出、check 成立、标签不重叠）\(sheets.isEmpty ? "" : "。看一眼附图，满意就完成了")\(dir == nil ? "" : "；文件已存好")，不用再测量或重画。" }
    lastDraw = (key, text)
    return ToolResult(text: text, images: sheets, failed: good == 0)
}

private func images(_ out: [String: Any]) -> [Data] { (out["sheets"] as? [String] ?? []).compactMap { Data(base64Encoded: $0) } }

// MARK: - 识图

func readImages(_ args: [String: Any]) throws -> ToolResult {
    var items: [[String: Any]] = []
    for raw in args["images"] as? [Any] ?? [] {
        var item = raw as? [String: Any] ?? [:]
        if let p = raw as? String { item = ["path": p] }
        guard let p = item["path"] as? String else { throw ToolError(message: "每一项要有 path") }
        let path = (p as NSString).expandingTildeInPath
        guard path.hasPrefix("/") else { throw ToolError(message: "请用绝对路径：\(p)") }
        var isDir: ObjCBool = false
        guard FileManager.default.fileExists(atPath: path, isDirectory: &isDir) else { throw ToolError(message: "没有这个文件：\(path)") }
        if isDir.boolValue {
            let names = ((try? FileManager.default.contentsOfDirectory(atPath: path)) ?? []).filter { ["png", "jpg", "jpeg", "heic", "gif", "tif", "tiff", "bmp", "webp"].contains(($0 as NSString).pathExtension.lowercased()) }
            items += names.sorted { $0.localizedStandardCompare($1) == .orderedAscending }.map { ["path": path + "/" + $0, "name": $0] }
            continue
        }
        item["path"] = path
        item["name"] = (path as NSString).lastPathComponent + ((item["page"] as? NSNumber).map { " 第 \($0) 页" } ?? "") + (item["box"] == nil ? "" : " 局部")
        items.append(item)
    }
    guard !items.isEmpty else { throw ToolError(message: "images 是空的（文件夹里没有图片？）") }
    guard items.count <= 24 else { throw ToolError(message: "一次最多 24 张，这里有 \(items.count) 张：分几次读") }
    let out = try helper(["op": "images.read", "items": items], timeout: 180)
    var text = "", n = 0
    var told = Set<Int>()
    for r in out["items"] as? [[String: Any]] ?? [] {
        let k = r["item"] as? Int ?? 0, box = (r["box"] as? [NSNumber])?.map(\.doubleValue)
        if let t = r["text"] as? [String], told.insert(k).inserted, !t.isEmpty { text += "\(items[k]["name"] ?? "") 上的文字：\(t.joined(separator: " / "))\n" }
        let name = (items[k]["name"] as? String ?? "") + (box.map { " box=[\($0.map { String(format: "%g", $0) }.joined(separator: ", "))]" } ?? "")
        if let e = r["error"] as? String { text += "✗ \(name)：\(e)\n"; continue }
        if let s = r["script"] as? String { text += "\(name)：这张是 GeoSketch 导出的，原来的脚本：\n```\n\(s)\n```\n"; continue }
        n += 1
        let u = r["units"] as? [Double] ?? [10, 10]
        text += "\(n) \(name)：宽 \(String(format: "%.1f", u[0]))、高 \(String(format: "%.1f", u[1]))。"
        let words = (r["words"] as? [[String: Any]] ?? []).prefix(60).map { w in "\(w["text"] ?? "")(\(String(format: "%.1f", w["x"] as? Double ?? 0)), \(String(format: "%.1f", w["y"] as? Double ?? 0)))" }
        text += words.isEmpty ? "没认出文字。\n" : "认出的文字（字的中心，可能有认错、漏掉的）：\(words.joined(separator: " "))\n"
    }
    if n > 0 { text += "格子每 1 个单位一条粗线、0.5 一条细线；字母在点的旁边，点的位置以线的交点、端点为准。脚本直接用这些坐标，写完用 compare_images 对照。函数图像、坐标系的图按图上的刻度写真正的函数和坐标，不用这里的格子。" }
    return ToolResult(text: text, images: images(out), failed: n == 0 && !text.contains("原来的脚本"))
}

func compareImages(_ args: [String: Any]) throws -> ToolResult {
    let pairs = args["pairs"] as? [[String: Any]] ?? []
    guard !pairs.isEmpty else { throw ToolError(message: "pairs 是空的") }
    guard pairs.count <= 24 else { throw ToolError(message: "一次最多 24 对") }
    var items: [[String: Any]] = [], lines = [String](repeating: "", count: pairs.count), order: [Int] = []
    for (i, p) in pairs.enumerated() {
        let path = ((str(p, "image") ?? "") as NSString).expandingTildeInPath, name = (path as NSString).lastPathComponent
        do {
            guard FileManager.default.fileExists(atPath: path) else { throw ToolError(message: "没有这个文件") }
            let s: Sketch
            if let t = str(p, "script"), !t.isEmpty { s = try parseAny(t) } else { s = try readSketch(fileURL(str(p, "path"), ext: "geosketch")) }
            guard !isEmpty(s) else { throw ToolError(message: "脚本是空的") }
            var item: [String: Any] = ["path": path, "name": name, "sketch": try sketchJSON(s)]
            for k in ["page", "box"] { if let v = p[k] { item[k] = v } }
            items.append(item)
            order.append(i)
        } catch { lines[i] = "✗ \(name)：\((error as? ToolError)?.message ?? "\(error)")" }
    }
    var sheets: [Data] = []
    if !items.isEmpty {
        let out = try helper(["op": "images.compare", "items": items], timeout: 180)
        for (n, (i, r)) in zip(order, out["items"] as? [[String: Any]] ?? []).enumerated() {
            let name = items[n]["name"] as? String ?? ""
            if let e = r["error"] as? String { lines[i] = "✗ \(name)：\(e)"; continue }
            let missing = Int(((r["missing"] as? Double ?? 0) * 100).rounded()), extra = Int(((r["extra"] as? Double ?? 0) * 100).rounded())
            let places = r["where"] as? [String] ?? []
            lines[i] = "\(n + 1) \(name)：原图有 \(missing)% 的线没对上，你画的有 \(extra)% 是多出来的\(r["aligned"] as? Bool == true ? "（坐标和原图不同，按大小、位置对齐后比的）" : "")。"
                + (max(missing, extra) <= 5 ? "线条一致。" : places.isEmpty ? "" : places.joined(separator: "；") + "。")
                + ((r["letters"] as? [String]).flatMap { $0.isEmpty ? nil : "原图里好像还有字母 \($0.joined(separator: "、"))，看看是不是漏了。" } ?? "")
        }
        sheets = images(out)
    }
    return ToolResult(text: lines.joined(separator: "\n") + "\n只比线条，字母不算在内；都对上了就不用再改。有问题的只改那几处，再对照一次。", images: sheets, failed: items.isEmpty)
}

func callBatchTool(_ name: String, _ args: [String: Any]) throws -> ToolResult? {
    switch name {
    case "draw_figures": return try drawFigures(args)
    case "read_images": return try readImages(args)
    case "compare_images": return try compareImages(args)
    default: return nil
    }
}

// MARK: - 提示词（客户端里显示成命令）

struct Prompt {
    let name: String, title: String, about: String
    let args: [(name: String, about: String, required: Bool)]
    let body: ([String: String]) -> String
}

private let rules = FigureGuide.construct + "\n" + FigureGuide.composition

let prompts: [Prompt] = [
    Prompt(name: "draw", title: "按题目出图", about: "给一道或一批题目、图名清单，画好并导出",
           args: [("task", "题目或要画的图，可以有很多", true), ("output_dir", "存到哪个文件夹", false), ("formats", "png、pdf、svg、tikz、geosketch，逗号隔开", false)]) { a in
        """
        用 GeoSketch 画下面的图\(a["output_dir"].map { "，存到 \($0)" } ?? "")\(a["formats"].map { "，格式 \($0)" } ?? "")。

        做法（来回越少越快）：
        1. 先把每张图的条件想清楚：哪些点、哪些线、哪些数据。一张图写一段脚本，全部放进一次 draw_figures；超过 10 张时先写成一个文件（每张前面一行 “=== 图名”）再给 file。
        2. 有数据的题在 check 里写上要成立的等式（长度、角度、面积），不另外调用 measure。
        3. 看返回的总览图：条件画全没有、标签压不压线、比例好不好看。只把有问题的几张改好重画（overwrite=true），没问题的不动。
        不要先 validate_script、preview 再导出；常用写法在 draw_figures 的说明里，用到别的构造才查 script_reference（给 topic，只读那一部分）。

        画图的规矩：
        \(rules)

        要画的：
        \(a["task"] ?? "")
        """
    },
    Prompt(name: "redraw", title: "识图重画", about: "照着图片、试卷或讲义里的图重画成可以编辑的图",
           args: [("images", "图片、PDF 或文件夹的绝对路径，可以有很多个", true), ("output_dir", "存到哪个文件夹", false), ("formats", "png、pdf、svg、tikz、geosketch，逗号隔开", false)]) { a in
        """
        把下面图片里的几何图重画成 GeoSketch 的图\(a["output_dir"].map { "，存到 \($0)" } ?? "")\(a["formats"].map { "，格式 \($0)" } ?? "")。

        \(FigureGuide.recognition)

        工具的用法：read_images 一次读完全部图片 → 全部脚本写好后一次 compare_images → 只改没对上的，再对照一次 → draw_figures 一次导出全部。

        画图的规矩：
        \(rules)

        图片：
        \(a["images"] ?? "")
        """
    },
    Prompt(name: "explain", title: "画讲解图", about: "画一张定理、概念的彩色讲解图，带标题和图例",
           args: [("topic", "定理或概念，例如 九点圆", true), ("output_dir", "存到哪个文件夹", false)]) { a in
        """
        用 GeoSketch 画一张讲解图：\(a["topic"] ?? "")。用 draw_figures，style=rich\(a["output_dir"].map { "，output_dir=\($0)" } ?? "")，看过总览图再改到满意。

        \(rules)

        \(FigureGuide.rich)
        """
    },
]

func promptResult(_ name: String, _ args: [String: Any]) -> [String: Any]? {
    guard let p = prompts.first(where: { $0.name == name }) else { return nil }
    let given = args.compactMapValues { ($0 as? String).flatMap { $0.isEmpty ? nil : $0 } }
    return ["description": p.about, "messages": [["role": "user", "content": ["type": "text", "text": p.body(given)]]]]
}

var promptList: [[String: Any]] {
    prompts.map { p in ["name": p.name, "title": p.title, "description": p.about, "arguments": p.args.map { ["name": $0.name, "description": $0.about, "required": $0.required] }] }
}
