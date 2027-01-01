import Foundation
import GeoKernel

// Windows 版的 MCP：和 Mac 版同一份工具代码（Server、Figures、Batch 是指过去的链接），编进网页内核。
// 文件由桌面程序读写（windows/McpFiles.cs），画图、设置由 GeoWeb 完成（MCPBridge.swift）。

/// GeoWeb 接进来的部分
public enum MCPHost {
    nonisolated(unsafe) public static var helper: ([String: Any]) throws -> [String: Any] = { _ in throw Unavailable() }
    /// 请求和结果都是一段 JSON
    nonisolated(unsafe) public static var file: (String) -> String = { _ in #"{"error":"读写不了文件"}"# }
    nonisolated(unsafe) public static var storage: (any MCPTemplateStorage)!
    struct Unavailable: Error {}
    /// helper 报的错，原样告诉模型
    public struct Failure: Error { let message: String; public var text: String { message }; public init(_ m: String) { message = m } }

    /// 一条消息进来，返回要发回去的（通知没有回应）
    public static func handle(_ line: String) -> String? {
        outbox = nil
        if let obj = (try? JSONSerialization.jsonObject(with: Data(line.utf8))) as? [String: Any] { GeoMCP.handle(obj) }
        else { send(["jsonrpc": "2.0", "id": NSNull(), "error": ["code": -32700, "message": "Parse error"] as [String: Any]]) }
        return outbox
    }
}

/// 模板存在哪里（网页的本地存储）
public protocol MCPTemplateStorage: AnyObject {
    var mcpUsers: [SketchTemplate] { get set }
    var mcpOverrides: [SketchTemplate] { get set }
    var mcpFavorites: [UUID] { get set }
    var mcpTrash: [SketchTemplate] { get set }
}

nonisolated(unsafe) private var outbox: String?
func send(_ obj: [String: Any]) { outbox = (try? JSONSerialization.data(withJSONObject: obj)).map { String(decoding: $0, as: UTF8.self) } }

enum Host {
    static let system = "Windows"
    static let imageKinds = "PNG、JPEG、GIF、BMP、TIFF、PDF；系统装了对应的扩展时也能读 HEIC、WebP"
    /// 免安装的程序在系统里查不到，模型会以为没装，自己去跑命令找、开，在沙箱里又会失败：告诉它用工具
    static let openHint = "\n用户要看的话，用 open_sketch 打开，不要自己运行命令。免安装版在系统的程序列表里查不到，是正常的。"
    static let formats = ["png", "pdf", "svg", "tikz"]
    static func text(_ v: Any?) -> String {
        switch v {
        case nil, is NSNull: return ""
        case let b as Bool: return b ? "true" : "false"
        case let d as Double: return String(format: "%.10g", d)
        case let o as [String: Any]:   // 键的顺序固定，才能和默认值比较
            return (try? JSONSerialization.data(withJSONObject: o, options: .sortedKeys)).map { String(decoding: $0, as: UTF8.self) } ?? "\(o)"
        case let v?: return "\(v)"
        }
    }
}

func helper(_ request: [String: Any], timeout: Double = 60) throws -> [String: Any] {
    do { return try MCPHost.helper(request) } catch let e as MCPHost.Failure { throw ToolError(message: e.message) }
}

// MARK: - 文件

/// Windows 的路径用反斜杠，和 URL 合不来：自己拆
struct FilePath: Hashable {
    var path: String
    private var cut: String.Index? { path.lastIndex { $0 == "/" || $0 == "\\" } }
    private var separator: String { path.contains("\\") || path.dropFirst().first == ":" ? "\\" : "/" }
    var lastPathComponent: String { cut.map { String(path[path.index(after: $0)...]) } ?? path }
    private var dot: String.Index? { let n = lastPathComponent; return n.lastIndex(of: ".").flatMap { $0 == n.startIndex ? nil : path.index(path.endIndex, offsetBy: -n.distance(from: $0, to: n.endIndex)) } }
    var pathExtension: String { dot.map { String(path[path.index(after: $0)...]) } ?? "" }
    func deletingPathExtension() -> FilePath { FilePath(path: dot.map { String(path[..<$0]) } ?? path) }
    func deletingLastPathComponent() -> FilePath {
        guard let c = cut else { return self }
        let head = String(path[..<c])
        return FilePath(path: head.isEmpty || head.hasSuffix(":") ? String(path[...c]) : head)     // C:\、/
    }
    func appendingPathComponent(_ s: String) -> FilePath { FilePath(path: path.hasSuffix("/") || path.hasSuffix("\\") ? path + s : path + separator + s) }
}

enum Files {
    struct Reply: Decodable { var error: String?, path: String?, data: String?, yes: Bool?, list: [String]?, size: Double? }
    @discardableResult
    private static func ask(_ op: String, _ path: String = "", to: String? = nil, data: Data? = nil) throws -> Reply {
        var q = ["op": op, "path": path]
        q["to"] = to
        q["data"] = data?.base64EncodedString()
        let r = try JSONDecoder().decode(Reply.self, from: Data(MCPHost.file(String(decoding: JSONEncoder().encode(q), as: UTF8.self)).utf8))
        if let e = r.error { throw ToolError(message: e) }
        return r
    }
    static func open(_ u: FilePath?) throws { try ask("open", u?.path ?? "") }
    static var backups: FilePath { FilePath(path: (try? ask("backups").path) ?? "") }
    static func absolute(_ raw: String) -> FilePath? { (try? ask("absolute", raw))?.path.map(FilePath.init) }
    static func exists(_ u: FilePath) -> Bool { (try? ask("exists", u.path))?.yes ?? false }
    static func isDirectory(_ u: FilePath) -> Bool { (try? ask("isDirectory", u.path))?.yes ?? false }
    static func read(_ u: FilePath) throws -> Data { try ask("read", u.path).data.flatMap { Data(base64Encoded: $0) } ?? Data() }
    static func write(_ d: Data, to u: FilePath) throws { try ask("write", u.path, data: d) }
    static func makeDirectory(_ u: FilePath) throws { try ask("makeDirectory", u.path) }
    static func copy(_ u: FilePath, to v: FilePath) throws { try ask("copy", u.path, to: v.path) }
    static func remove(_ u: FilePath) { _ = try? ask("remove", u.path) }
    static func oldestFirst(_ dir: FilePath, ext: String) -> [FilePath] { ((try? ask("list", dir.path, to: ext))?.list ?? []).map(FilePath.init) }
    static func size(_ u: FilePath) -> Int { Int((try? ask("size", u.path))?.size ?? 0) }
    static func pictures(_ dir: FilePath) -> [FilePath] { ((try? ask("pictures", dir.path))?.list ?? []).map(FilePath.init) }
    static func timestamp() -> String { (try? ask("timestamp").path) ?? "备份" }
}
/// 批量出图存文件用
public func mcpWrite(_ d: Data, to path: String) throws {
    do { try Files.write(d, to: FilePath(path: path)) } catch let e as ToolError { throw MCPHost.Failure(e.message) }
}

public func mcpRead(_ path: String) throws -> Data {
    do { return try Files.read(FilePath(path: path)) } catch let e as ToolError { throw MCPHost.Failure(e.message) }
}

// MARK: - 模板库：Mac 版是一个文件夹（GeoKernel 的 TemplateLibrary），这里存在网页的本地存储里

struct TemplateLibrary {
    private var store: any MCPTemplateStorage { MCPHost.storage }
    private static let builtinIDs = Set(BuiltinTemplates.all.map(\.id))
    func isBuiltin(_ id: UUID) -> Bool { Self.builtinIDs.contains(id) }
    func isModified(_ id: UUID) -> Bool { store.mcpOverrides.contains { $0.id == id } }
    func all() -> [SketchTemplate] {
        BuiltinTemplates.all.map { b in
            guard var t = store.mcpOverrides.first(where: { $0.id == b.id }) else { return b }
            t.category = b.category
            return t
        } + store.mcpUsers
    }
    func categories() -> [String] { BuiltinTemplates.categories(with: store.mcpUsers) }
    private func put(_ t: SketchTemplate, in list: inout [SketchTemplate]) {
        if let i = list.firstIndex(where: { $0.id == t.id }) { list[i] = t } else { list.append(t) }
    }
    func save(_ t: SketchTemplate) throws { if isBuiltin(t.id) { put(t, in: &store.mcpOverrides) } else { put(t, in: &store.mcpUsers) } }
    func delete(_ t: SketchTemplate) throws {
        if isBuiltin(t.id) { store.mcpOverrides.removeAll { $0.id == t.id }; return }
        store.mcpUsers.removeAll { $0.id == t.id }
        put(t, in: &store.mcpTrash)          // 收藏记录留着，恢复以后还是收藏
    }
    func trashed() -> [SketchTemplate] { store.mcpTrash }
    func restore(_ id: UUID) throws -> SketchTemplate {
        guard let t = store.mcpTrash.first(where: { $0.id == id }) else { throw ToolError(message: "废纸篓里没有这个 id 的模板") }
        try save(t)
        store.mcpTrash.removeAll { $0.id == id }
        return t
    }
    func favorites() -> [UUID]? { store.mcpFavorites }
    func saveFavorites(_ ids: [UUID]) throws { store.mcpFavorites = ids }
}
