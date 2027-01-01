import Foundation
import GeoKernel

// Mac 版：收发消息、文件、调用 App

enum Host {
    static let system = "macOS"
    static let imageKinds = "PNG、JPEG、HEIC、PDF…"
    /// 存好 .geosketch 后告诉模型怎么打开
    static let openHint = "\n用户要看的话，用 open_sketch 在 GeoSketch 里打开。"
    static let formats = ["png", "pdf", "svg", "tikz"]

    /// 设置的值写成文字
    static func text(_ v: Any?) -> String {
        if let n = v as? NSNumber, CFGetTypeID(n) == CFBooleanGetTypeID() { return n.boolValue ? "true" : "false" }
        // 几项合在一起的设置（网格对齐这类）写成 JSON，键的顺序固定，才能和默认值比较
        if let v = v as? [String: Any], JSONSerialization.isValidJSONObject(v), let d = try? JSONSerialization.data(withJSONObject: v, options: .sortedKeys) {
            return String(decoding: d, as: UTF8.self)
        }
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
    static func size(_ u: URL) -> Int { (try? fm.attributesOfItem(atPath: u.path)[.size] as? Int) ?? 0 }
    /// 文件夹里的图片，按名字排
    static func pictures(_ dir: URL) -> [URL] {
        ((try? fm.contentsOfDirectory(atPath: dir.path)) ?? []).filter { ["png", "jpg", "jpeg", "heic", "gif", "tif", "tiff", "bmp", "webp"].contains(($0 as NSString).pathExtension.lowercased()) }
            .sorted { $0.localizedStandardCompare($1) == .orderedAscending }.map { dir.appendingPathComponent($0) }
    }
    /// 在 GeoSketch 窗口里打开；u 为空时只打开程序。服务在 App 包里时用同一个 App，免得打开别处的旧版
    static func open(_ u: URL?) throws {
        if ProcessInfo.processInfo.environment["GEOSKETCH_MCP_TEST"] != nil { return }     // 测试时不真的弹窗口
        let app = URL(fileURLWithPath: CommandLine.arguments[0]).resolvingSymlinksInPath().deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        let p = Process(), pipe = Pipe()
        p.executableURL = URL(fileURLWithPath: "/usr/bin/open")
        p.arguments = (app.pathExtension == "app" ? ["-a", app.path] : ["-b", "local.geosketch"]) + (u.map { [$0.path] } ?? [])
        p.standardOutput = FileHandle.nullDevice; p.standardError = pipe
        try p.run()
        let said = String(decoding: pipe.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
        p.waitUntilExit()
        if p.terminationStatus != 0 { throw ToolError(message: "没有打开 GeoSketch：\(said.trimmingCharacters(in: .whitespacesAndNewlines))") }
    }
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
