import Foundation
import GeoKernel

// 批量出图、提示词

let batchTools: [[String: Any]] = [
    ["name": "draw_figures", "title": "批量出图",
     "description": """
     一次画一张或很多张图：检查脚本、按教材的样子排好版、存成文件，并返回一张带编号的总览图供你检查。画图首选这个工具，不用先 validate_script 或 preview；有错的图会列出全部错误和正确写法，不影响其他的，只重画那几张就行。
     \(ConstructionScript.quick)
     检查拖动后仍要成立的关系时给每张图 check_drag=true。只检查题设，别增设条件。平行直接写 parallel(A,B,C,D)，不要猜内错角或同旁内角。角平分线 VM 的核对是 angle(A,V,M)=angle(M,V,B)，共线可检查 angle(A,M,B)=180（M 在中间）。不要把同一份报错脚本反复提交。
     更多构造和三维画板（point3、cube、surface3…，脚本里用了就自动按三维画）见 script_reference；画图的规矩见提示词 draw。
     """,
     "inputSchema": schema([
        "figures": ["type": "array", "description": "每张图一项，最多 100 张",
                    "items": schema(["name": ["type": "string", "description": "图名，也是文件名（不带扩展名）"],
                                     "script": ["type": "string", "description": "构造脚本"],
                                     "template": ["type": "string", "description": "不写脚本，用模板库里的图：id 或名字"],
                                     "path": ["type": "string", "description": "不写脚本，用现成的 .geosketch 文件"],
                                     "check_drag": ["type": "boolean", "description": "额外在副本上小幅移动自由点和轨道点，复查 check 等式。默认关闭，只有要求拖动保持时才开。"],
                                     "check": stringList.merging(["description": "二维平行用 parallel(A,B,C,D)，垂直用 perpendicular(A,B,C,D)，共线用 collinear(A,B,C)。也可比较数值（=、<、>、<=、>=），例如 [\"len(A,B)=5\", \"angle(A,C,B)=90\"]，不成立会报出来"]) { a, _ in a }],
                                    required: ["name"])],
        "file": ["type": "string", "description": "图很多时：先把脚本写进一个文本文件，每张图前面一行 “=== 图名”，这里给它的绝对路径（不用再转义反斜杠）"],
        "output_dir": ["type": "string", "description": "存到哪个文件夹（绝对路径，没有就新建）；不给只看图不存"],
        "formats": ["type": "array", "items": ["type": "string", "enum": Host.formats + ["geosketch"]], "description": "默认 [\"png\"]；png、svg 里带着图形数据，拖回 GeoSketch 能继续编辑"],
        "style": ["type": "string", "enum": ["plain", "rich", "none"], "description": "plain 黑白习题配图（默认；你写了颜色线型的不动；坐标系默认不画网格，写了 axes(grid=true) 才画），rich 彩色讲解图，none 完全按脚本"],
        "overwrite": ["type": "boolean", "description": "覆盖同名文件，默认 false"],
        "preview": ["type": "boolean", "description": "返回总览图，默认 true"],
        "width": ["type": "number", "description": "每张的画面宽（点），默认 640"],
        "height": ["type": "number", "description": "画面高，默认 460"],
        "scale": ["type": "number", "description": "PNG 倍数，默认 3"],
        "factor": ["type": "number", "description": "TikZ 缩放，默认 0.6"],
     ])],
] + platformTools

// MARK: - 出图

private struct Figure {
    var name: String, sketch: Sketch?, keep: [String] = [], errors: [String] = [], notes: [String] = []
    /// 自动改好的，不算问题
    var fixed = ""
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

/// 平面或三维的脚本。错误一次报全。没写位置的标签自动避让；old 见 parseScript
func parseAny(_ script: String, old: [GeoObject] = []) throws -> Sketch {
    let bad = ConstructionScript.diagnose(script)
    guard bad.isEmpty else { throw ToolError(message: bad.joined(separator: "\n")) }
    if ConstructionScript.isSpace(script) {
        var s = Sketch()
        s.space = try ConstructionScript.parseSpace(script)
        return s
    }
    return Sketch(objects: try parseScript(script, old: old))
}

func isEmpty(_ s: Sketch) -> Bool { s.objects.isEmpty && s.space?.scenes.allSatisfy { $0.objects.isEmpty } ?? true }

/// 作不出来的对象
func undefined(_ s: Sketch) -> [String] {
    guard let b = s.space else { return ConstructionScript.problems(s.objects) }
    return b.scenes.flatMap(SpaceEdit.undefined)
}

/// 两条边可以不相交，方向也可能相反。用归一化的叉积和点积，不比较斜率。
private func directionCheck(_ src: String, _ ctx: EvalContext) -> String? {
    guard let start = src.firstIndex(of: "("), src.last == ")" else { return "“\(src)”要写成 式子 = 值" }
    let op = String(src[..<start]).trimmingCharacters(in: .whitespaces)
    guard ["parallel", "perpendicular", "collinear"].contains(op) else { return "“\(src)”要写成 式子 = 值" }
    let names = String(src[src.index(after: start)..<src.index(before: src.endIndex)]).components(separatedBy: ",").map { plainPrimes($0.trimmingCharacters(in: .whitespaces)) }
    let count = op == "collinear" ? 3 : 4
    guard names.count == count else { return "\(op) 需要 \(count) 个点名" }
    var p: [Vec2] = []
    for name in names {
        guard case .point(let point)? = ctx.object(name) else { return "\(src) 算不出来：找不到点 \(name)" }
        p.append(point)
    }
    let u = p[1] - p[0], v = count == 3 ? p[2] - p[0] : p[3] - p[2]
    guard u.length > 0, v.length > 0, count != 3 || p[1] != p[2] else { return "\(src) 算不出来：点重合" }
    let error = abs(op == "perpendicular" ? u.dot(v) : u.cross(v)) / u.length / v.length
    return error <= 1e-6 ? nil : "\(src) 不成立"
}

/// “len(A,B)=5” 成立吗。不成立时说出实际的值
func failedChecks(_ list: [String], _ s: Sketch) -> [String] {
    guard !list.isEmpty else { return [] }
    let ctx: EvalContext
    if let c = s.space?.scenes.first { ctx = .of(c, geometry: SpaceSolver.solve(c)) } else { ctx = .of(s, result: Solver.solve(s)) }
    return list.compactMap { src in
        let input = src.replacingOccurrences(of: "≤", with: "<=").replacingOccurrences(of: "≥", with: ">=")
        guard let op = ["<=", ">=", "==", "=", "<", ">"].first(where: { input.contains($0) }) else { return s.space == nil ? directionCheck(input.trimmingCharacters(in: .whitespaces), ctx) : "“\(src)”要写成 式子 = 值" }
        let side = input.components(separatedBy: op).map { $0.trimmingCharacters(in: .whitespaces) }
        guard side.count == 2, !side.contains("") else { return "“\(src)”请只写一个比较关系" }
        do {
            let v = try side.map { try SketchEdit.spatial(ExprParser.parse($0), ctx).evaluate(ctx) }
            guard v[0].isFinite, v[1].isFinite else { return "\(src) 算不出来：请检查重合点或未定义的对象" }
            let delta = v[0] - v[1], tol = 1e-4 * max(1, abs(v[1]))
            let ok: Bool
            switch op {
            case "<": ok = delta < 0
            case ">": ok = delta > 0
            case "<=": ok = delta <= tol
            case ">=": ok = delta >= -tol
            default: ok = abs(delta) <= tol
            }
            return ok ? nil : "\(src) 不成立：左边是 \(String(format: "%.5g", v[0]))" + (Double(side[1]) == nil ? "，右边是 \(String(format: "%.5g", v[1]))" : "")
        } catch { return "\(src) 算不出来：\(error)" }
    }
}

/// 只在副本上试拖。静态条件先过关，避免同一条错误重复出现。抽样不能代替证明。
private func figureChecks(_ checks: [String], _ s: Sketch, _ drag: Bool) -> [String] {
    guard !checks.isEmpty else { return [] }
    let initial = failedChecks(checks, s)
    guard drag, initial.isEmpty else { return initial }
    guard s.space == nil, s.objects.count <= 400 else { return ["拖动复查仅支持不超过 400 个对象的二维图"] }
    for sign in [1.0, -1.0] {
        var copy = s
        var moved = false
        for i in copy.objects.indices where !copy.objects[i].locked {
            let a = Double(i + 1) * 2.4
            let d = sign * 0.035
            switch copy.objects[i].definition {
            case .freePoint(let x, let y): copy.objects[i].definition = .freePoint(x: x + d * cos(a), y: y + d * sin(a))
            case .pointOnLine(let l, let t): copy.objects[i].definition = .pointOnLine(line: l, t: t + d * cos(a))
            case .pointOnCircle(let c, let t): copy.objects[i].definition = .pointOnCircle(circle: c, angle: t + d * sin(a))
            default: continue
            }
            moved = true
        }
        guard moved else { return ["没有可复查的自由点、直线上的点或圆上的点"] }
        let failures = failedChecks(checks, copy)
        if !failures.isEmpty {
            return ["初始成立，但试拖后：" + failures.joined(separator: "；") + "。定长用 polarPoint，等长用 compass 求交，折叠用 reflect。"]
        }
    }
    return []
}

/// 这次运行里自己写出来的文件：再画时直接覆盖
private var written = Set<String>()
/// 上一次画的内容：一模一样的不重画（有的模型会反复发同一段）
private var lastDraw: (key: Data, text: String)?

private let extensions = ["png": "png", "pdf": "pdf", "svg": "svg", "tikz": "tex", "geosketch": "geosketch"]

func drawFigures(_ args: [String: Any]) throws -> ToolResult {
    var plain = args
    plain["overwrite"] = nil
    let file = str(args, "file").flatMap { Files.absolute($0) }.flatMap { try? Files.read($0) } ?? Data()
    let key = ((try? JSONSerialization.data(withJSONObject: plain, options: .sortedKeys)) ?? Data()) + file
    if let l = lastDraw, l.key == key { return ToolResult(text: "和上一次的内容完全一样，图没有变化，没有重画。上次的结果：\(l.text)\n要改就先改脚本；不用改就直接回答用户。") }
    var figures: [Figure] = []
    func add(_ name: String, _ script: String, checks: [String] = [], dragCheck: Bool = false) {
        do {
            var s = try parseAny(script)
            guard !isEmpty(s) else { throw ToolError(message: "脚本是空的") }
            let bad = undefined(s), drag = str(args, "style") == "none" ? Tidied() : tidy(&s)
            figures.append(Figure(name: name, sketch: s, keep: ConstructionScript.writtenAxisParts(script).sorted(), notes: (bad.isEmpty ? [] : ["作不出来：" + bad.joined(separator: "、")]) + figureChecks(checks, s, dragCheck) + drag.loose, fixed: drag.done))
        } catch { figures.append(Figure(name: name, sketch: nil, errors: [(error as? ToolError)?.message ?? "\(error)"])) }
    }
    if let f = str(args, "file"), !f.isEmpty {
        guard let u = Files.absolute(f), let t = (try? Files.read(u)).flatMap({ String(data: $0, encoding: .utf8) }) else { throw ToolError(message: "读不了这个文件：\(f)") }
        let parts = figureSections(t)
        guard !parts.isEmpty else { throw ToolError(message: "\(u.lastPathComponent) 里没有图：每张图前面要有一行 “=== 图名”") }
        for p in parts { add(p.name, p.script) }
    }
    for (i, item) in (args["figures"] as? [[String: Any]] ?? []).enumerated() {
        let name = str(item, "name") ?? "图\(i + 1)", checks = item["check"] as? [String] ?? []
        if let s = str(item, "script"), !s.isEmpty { add(name, s, checks: checks, dragCheck: item["check_drag"] as? Bool == true); continue }
        do {
            let s = try source(item.filter { $0.key == "template" || $0.key == "path" }).sketch
            figures.append(Figure(name: name, sketch: s, notes: figureChecks(checks, s, item["check_drag"] as? Bool == true)))
        } catch { figures.append(Figure(name: name, sketch: nil, errors: [(error as? ToolError)?.message ?? "\(error)"])) }
    }
    guard !figures.isEmpty else { throw ToolError(message: "要给 figures 或 file") }
    guard figures.count <= 100 else { throw ToolError(message: "一次最多 100 张，这里有 \(figures.count) 张：分几次画") }

    var dir: FilePath?
    let formats = args["formats"] as? [String] ?? ["png"]
    let allowed = Host.formats + ["geosketch"]
    if let bad = formats.first(where: { !allowed.contains($0) }) { throw ToolError(message: "没有格式 \(bad)，可以用 \(allowed.joined(separator: "、"))") }
    if let d = str(args, "output_dir"), !d.isEmpty {
        guard let u = Files.absolute(d) else { throw ToolError(message: "output_dir 要用绝对路径（或以 ~ 开头）") }
        dir = u
        do { try Files.makeDirectory(u) } catch { throw ToolError(message: "建不了文件夹 \(u.path)：\(error.localizedDescription)") }
    }
    var used = Set<String>(), items: [[String: Any]] = [], order: [Int] = []
    for i in figures.indices {
        guard let s = figures[i].sketch else { continue }
        var item: [String: Any] = ["name": figures[i].name, "sketch": try sketchJSON(s), "keep": figures[i].keep]
        if let dir {
            let stem = String(figures[i].name.map { "/:\\*?\"<>|\n\t".contains($0) ? "-" : $0 }).trimmingCharacters(in: CharacterSet(charactersIn: " ."))
            guard !stem.isEmpty, used.insert(stem.lowercased()).inserted else { figures[i].errors.append("图名\(stem.isEmpty ? "是空的" : "重复了")，没有存"); figures[i].sketch = nil; continue }
            var files: [String: String] = [:]
            for f in formats { files[f] = dir.appendingPathComponent(stem + "." + extensions[f]!).path }
            let exist = files.values.filter { !written.contains($0) && Files.absolute($0).map(Files.exists) == true }.sorted()
            if !exist.isEmpty {
                guard args["overwrite"] as? Bool == true else {
                    figures[i].errors.append("文件已存在：\(exist.compactMap { Files.absolute($0)?.lastPathComponent }.joined(separator: "、"))。要覆盖就传 overwrite=true"); figures[i].sketch = nil; continue
                }
                for p in exist where p.hasSuffix(".geosketch") { _ = try Files.absolute(p).flatMap(backup) }
            }
            item["files"] = files
        }
        items.append(item)
        order.append(i)
    }
    var sheets: [Data] = []
    if !items.isEmpty {
        var req: [String: Any] = ["op": "figures", "items": items, "style": str(args, "style") ?? "plain", "sheet": args["preview"] as? Bool ?? true]
        for k in ["width", "height", "scale", "factor"] { if let v = number(args[k]) { req[k] = v } }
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
    if figures.allSatisfy({ $0.errors.isEmpty && $0.notes.isEmpty }) { text += "\n程序检查全部通过（能作出、check 成立、标签不重叠）\(sheets.isEmpty ? "" : "。看一眼附图，满意就完成了")\(dir == nil ? "" : "；文件已存好")，不用再测量。" }
    n = 0
    for f in figures where f.sketch != nil {
        n += 1
        if !f.fixed.isEmpty { text += "\n· \(n) \(f.name)：\(f.fixed.dropFirst())" }
    }
    // 图不多时，把关系念一遍，让它和题目对照
    n = 0
    if good <= 8 {
        var lines: [String] = []
        for f in figures { if let s = f.sketch { n += 1; let t = s.relations(); if !t.isEmpty { lines.append("\(n) \(f.name)：\(t.count > 700 ? t.prefix(700) + "…" : t)") } } }
        if !lines.isEmpty { text += "\n图里现在是（和题目逐条对照：点、线、条件有没有读错、漏掉，有就改）：\n" + lines.joined(separator: "\n") }
    }
    if good > 0, dir != nil, formats.contains("geosketch") { text += Host.openHint }
    lastDraw = (key, text)
    return ToolResult(text: text, images: sheets, failed: good == 0)
}

func images(_ out: [String: Any]) -> [Data] { (out["sheets"] as? [String] ?? []).compactMap { Data(base64Encoded: $0) } }

func callBatchTool(_ name: String, _ args: [String: Any]) throws -> ToolResult? {
    switch name {
    case "draw_figures": return try drawFigures(args)
    default: return try callPlatformTool(name, args)
    }
}

// MARK: - 提示词（客户端里显示成命令）

struct Prompt {
    let name: String, title: String, about: String
    let args: [(name: String, about: String, required: Bool)]
    let body: ([String: String]) -> String
}

private let rules = FigureGuide.construct + "\n" + FigureGuide.composition

private let prompts: [Prompt] = [
    Prompt(name: "draw", title: "按题目出图", about: "给一道或一批题目、图名清单，画好并导出",
           args: [("task", "题目或要画的图，可以有很多", true), ("output_dir", "存到哪个文件夹", false), ("formats", "\((Host.formats + ["geosketch"]).joined(separator: "、"))，逗号隔开", false)]) { a in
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
           args: [("images", "图片、PDF 或文件夹的绝对路径，可以有很多个", true), ("output_dir", "存到哪个文件夹", false), ("formats", "\((Host.formats + ["geosketch"]).joined(separator: "、"))，逗号隔开", false)]) { a in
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
