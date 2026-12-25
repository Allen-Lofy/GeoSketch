import Foundation
import GeoKernel

// Mac 版：收发消息、文件、调用 App，以及要用系统功能的工具（识图、录动画）

enum Host {
    static let system = "macOS"
    static let readsImages = true
    /// 存好 .geosketch 后告诉模型怎么打开；Mac 双击就行，不用说
    static let openHint = ""
    static let formats = ["png", "pdf", "svg", "tikz"]

    /// 设置的值写成文字
    static func text(_ v: Any?) -> String {
        if let n = v as? NSNumber, CFGetTypeID(n) == CFBooleanGetTypeID() { return n.boolValue ? "true" : "false" }
        return "\(v ?? "")"
    }
}

func send(_ obj: [String: Any]) {
    guard let data = try? JSONSerialization.data(withJSONObject: obj, options: [.withoutEscapingSlashes]) else { return }
    FileHandle.standardOutput.write(data)
    FileHandle.standardOutput.write(Data([0x0A]))
}

func log(_ s: String) {
    FileHandle.standardError.write(Data(("[geosketch-mcp] " + s + "\n").utf8))
}

// MARK: - 文件

typealias FilePath = URL

enum Files {
    private static var fm: FileManager { .default }
    static var backups: URL { library.base.appendingPathComponent("Backups", isDirectory: true) }
    /// 绝对路径（可以用 ~）；相对路径返回 nil
    static func absolute(_ raw: String) -> URL? {
        let p = (raw as NSString).expandingTildeInPath
        return p.hasPrefix("/") ? URL(fileURLWithPath: p).standardizedFileURL : nil
    }
    static func exists(_ u: URL) -> Bool { fm.fileExists(atPath: u.path) }
    static func isDirectory(_ u: URL) -> Bool { var d: ObjCBool = false; return fm.fileExists(atPath: u.path, isDirectory: &d) && d.boolValue }
    static func read(_ u: URL) throws -> Data { try Data(contentsOf: u) }
    static func write(_ d: Data, to u: URL) throws { try d.write(to: u, options: .atomic) }
    static func makeDirectory(_ u: URL) throws { try fm.createDirectory(at: u, withIntermediateDirectories: true) }
    static func copy(_ u: URL, to v: URL) throws { try fm.copyItem(at: u, to: v) }
    static func remove(_ u: URL) { try? fm.removeItem(at: u) }
    static func oldestFirst(_ dir: URL, ext: String) -> [URL] {
        let all = ((try? fm.contentsOfDirectory(at: dir, includingPropertiesForKeys: [.creationDateKey])) ?? []).filter { $0.pathExtension == ext }
        guard all.count > 50 else { return all }
        func date(_ u: URL) -> Date { (try? u.resourceValues(forKeys: [.creationDateKey]).creationDate) ?? .distantPast }
        return all.sorted { date($0) < date($1) }
    }
    static func timestamp() -> String {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "yyyyMMdd-HHmmss"
        return f.string(from: Date())
    }
}

// MARK: - 调用 App：由同一个文件夹里的 GeoSketch 以 --mcp-helper 方式运行一次完成

func helper(_ request: [String: Any], timeout: Double = 60) throws -> [String: Any] {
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
    if done.wait(timeout: .now() + timeout) == .timedOut {
        p.terminate()
        throw ToolError(message: "GeoSketch 没有在 \(Int(timeout)) 秒内完成")
    }
    guard let data = try? Data(contentsOf: resp), let out = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
        throw ToolError(message: "GeoSketch 没有返回结果（退出码 \(p.terminationStatus)）。它的版本可能比 geosketch-mcp 旧")
    }
    guard out["ok"] as? Bool == true else { throw ToolError(message: out["error"] as? String ?? "出错了") }
    return out
}

// MARK: - 只有 Mac 版有的工具

let platformTools: [[String: Any]] = [
    ["name": "export_animation", "title": "导出动画（MP4 / GIF）",
     "description": "把动画录成 MP4 视频（H.264）或 GIF（看 output 的扩展名），并返回开头、1/3、2/3、结尾四帧的预览图。默认让运动控制台里的对象动（没有就是所有能动的），时长为“播放一遍”（每个动画转一圈 / 走一个来回，以最慢的为准，最多 120 秒）。画面自动框住全部图形；.geosketch 文件可以用 keep_view 按文件里保存的视图。三维画板的文件也可以录：没设动画时让视角转一圈。",
     "inputSchema": schema(withSource([
        "scene": sceneArg,
        "output": ["type": "string", "description": "保存到的绝对路径（.mp4 或 .gif）"],
        "overwrite": ["type": "boolean", "description": "文件已存在时覆盖，默认 false"],
        "seconds": ["type": "number", "description": "时长（秒）；不给为播放一遍"],
        "fps": ["type": "number", "description": "帧率，默认 30"],
        "width": ["type": "number", "description": "画面宽（点），默认 800"],
        "height": ["type": "number", "description": "画面高（点），默认 560"],
        "scale": ["type": "number", "description": "像素倍数，默认 2（800×560 → 1600×1120）"],
        "objects": stringList.merging(["description": "让哪些对象动（名字）；不给为运动控制台里的全部"]) { a, _ in a },
        "trace": stringList.merging(["description": "留下痕迹的点（名字）"]) { a, _ in a },
        "keep_view": ["type": "boolean", "description": ".geosketch 文件按它自己保存的视图（中心、缩放），默认 false：自动框住"],
     ]), required: ["output"])],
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

func callPlatformTool(_ name: String, _ args: [String: Any]) throws -> ToolResult? {
    switch name {
    case "export_animation":
        var (s, title, isFile) = try source(args)
        let gif = str(args, "output")?.lowercased().hasSuffix(".gif") == true
        let dst = try fileURL(str(args, "output"), ext: gif ? "gif" : "mp4")
        if FileManager.default.fileExists(atPath: dst.path), args["overwrite"] as? Bool != true { throw ToolError(message: "文件已存在：\(dst.path)。要覆盖就传 overwrite=true") }
        guard FileManager.default.fileExists(atPath: dst.deletingLastPathComponent().path) else { throw ToolError(message: "文件夹不存在：\(dst.deletingLastPathComponent().path)") }
        func ids(_ key: String) throws -> [String]? {
            guard let names = args[key] as? [String] else { return nil }
            for n in names where !s.objects.contains(where: { $0.name == n }) && s.space == nil { throw ToolError(message: "没有叫 \(n) 的对象") }
            return names
        }
        if let b = s.space { s.space!.current = try sceneIndex(b, args) }
        var req: [String: Any] = ["op": "video", "gif": gif, "sketch": try sketchJSON(s), "output": dst.path, "keepView": isFile && args["keep_view"] as? Bool == true]
        for k in ["width", "height", "scale", "seconds", "fps"] { if let v = number(args[k]) { req[k] = v } }
        if let o = try ids("objects") { req["objects"] = o }
        if let t = try ids("trace") { req["trace"] = t }
        let out = try helper(req, timeout: 600)
        let size = (out["size"] as? [Int]).map { "\($0[0])×\($0[1])" } ?? ""
        let secs = number(out["seconds"]) ?? 0
        let bytes = (try? FileManager.default.attributesOfItem(atPath: dst.path)[.size] as? Int) ?? 0
        let sheet = (out["sheet"] as? String).flatMap { Data(base64Encoded: $0) }
        return ToolResult(text: "\(title) 的动画已导出：\(dst.path)（\(String(format: "%.1f", secs)) 秒，\(out["fps"] ?? 30) 帧 / 秒，\(size)，\(bytes / 1024 + 1) KB）。动的对象：\((out["objects"] as? [String] ?? []).joined(separator: "、"))" + (sheet == nil ? "" : "\n附图是开头、1/3、2/3、结尾四帧（左上、右上、左下、右下），看一下动得对不对。"), png: sheet)

    case "read_images": return try readImages(args)
    case "compare_images": return try compareImages(args)
    default: return nil
    }
}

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
        item["name"] = (path as NSString).lastPathComponent + (number(item["page"]).map { " 第 \(Int($0)) 页" } ?? "") + (item["box"] == nil ? "" : " 局部")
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
