import Foundation

/// 连 App 自带的 geosketch-mcp（stdio，JSON-RPC 2.0，每行一条消息）
final class MCPClient: @unchecked Sendable {
    struct Tool: @unchecked Sendable {
        let name: String, title: String, description: String
        let schema: [String: Any]
        let readOnly: Bool
    }
    struct Result: Sendable {
        var text: String
        var pngs: [Data] = []
        var failed = false
        init(text: String, png: Data? = nil, failed: Bool = false) { self.text = text; pngs = png.map { [$0] } ?? []; self.failed = failed }
    }

    private let executable: URL
    private let environment: [String: String]
    private let queue = DispatchQueue(label: "geosketch.mcp")
    // 以下只在 queue 上用
    private var process: Process?
    private var input: FileHandle?, output: FileHandle?
    private var buffer = Data()
    private var nextID = 0

    /// 和 App 在同一个文件夹里
    static var bundled: URL? {
        let u = Bundle.main.executableURL?.deletingLastPathComponent().appendingPathComponent("geosketch-mcp")
        return u.flatMap { FileManager.default.isExecutableFile(atPath: $0.path) ? $0 : nil }
    }

    /// environment：另加的环境变量（测试时把模板库、备份放到别处）
    init(executable: URL, environment: [String: String] = [:]) { self.executable = executable; self.environment = environment }

    deinit { process?.terminate() }

    func tools() async throws -> [Tool] {
        let r = try await call("tools/list", [:])
        return (r["tools"] as? [[String: Any]] ?? []).compactMap { t in
            guard let n = t["name"] as? String else { return nil }
            return Tool(name: n, title: t["title"] as? String ?? n, description: t["description"] as? String ?? "",
                        schema: t["inputSchema"] as? [String: Any] ?? ["type": "object", "properties": [String: Any]()],
                        readOnly: (t["annotations"] as? [String: Any])?["readOnlyHint"] as? Bool ?? false)
        }
    }

    func run(_ name: String, _ arguments: [String: Any]) async throws -> Result {
        let r = try await call("tools/call", ["name": name, "arguments": arguments])
        var out = Result(text: "", failed: r["isError"] as? Bool ?? false)
        for c in r["content"] as? [[String: Any]] ?? [] {
            if let t = c["text"] as? String { out.text += t }
            if c["type"] as? String == "image", let d = (c["data"] as? String).flatMap({ Data(base64Encoded: $0) }) { out.pngs.append(d) }
        }
        return out
    }

    private func call(_ method: String, _ params: [String: Any]) async throws -> [String: Any] {
        struct Box: @unchecked Sendable { let v: [String: Any] }
        let p = Box(v: params)
        let r: Box = try await withCheckedThrowingContinuation { k in
            queue.async {
                do {
                    try self.start()
                    k.resume(returning: Box(v: try self.request(method, p.v)))
                } catch {
                    self.stop()      // 下次调用重新启动
                    k.resume(throwing: error)
                }
            }
        }
        return r.v
    }

    private func start() throws {
        if process?.isRunning == true { return }
        stop()
        let p = Process(), i = Pipe(), o = Pipe()
        p.executableURL = executable
        if !environment.isEmpty { p.environment = ProcessInfo.processInfo.environment.merging(environment) { _, b in b } }
        p.standardInput = i
        p.standardOutput = o
        p.standardError = FileHandle.nullDevice
        try p.run()
        _ = fcntl(i.fileHandleForWriting.fileDescriptor, F_SETNOSIGPIPE, 1)   // 对方退出时写入报错，而不是带着 App 一起退出
        (process, input, output, buffer) = (p, i.fileHandleForWriting, o.fileHandleForReading, Data())
        _ = try request("initialize", ["protocolVersion": "2025-06-18", "capabilities": [String: Any](),
                                       "clientInfo": ["name": "GeoSketch", "version": "1"]])
        try write(["jsonrpc": "2.0", "method": "notifications/initialized"])
    }

    private func stop() {
        process?.terminate()
        (process, input, output) = (nil, nil, nil)
    }

    private func write(_ m: [String: Any]) throws {
        try input?.write(contentsOf: JSONSerialization.data(withJSONObject: m) + Data([0x0A]))
    }

    private func request(_ method: String, _ params: [String: Any]) throws -> [String: Any] {
        nextID += 1
        let id = nextID
        try write(["jsonrpc": "2.0", "id": id, "method": method, "params": params])
        while true {
            while let end = buffer.firstIndex(of: 0x0A) {
                let line = buffer[buffer.startIndex..<end]
                buffer = Data(buffer[buffer.index(after: end)...])
                guard let m = try? JSONSerialization.jsonObject(with: line) as? [String: Any], m["id"] as? Int == id else { continue }
                if let e = m["error"] as? [String: Any] { throw AIError(message: e["message"] as? String ?? "MCP 出错了") }
                return m["result"] as? [String: Any] ?? [:]
            }
            let more = output?.availableData ?? Data()
            guard !more.isEmpty else { throw AIError(message: "geosketch-mcp 意外退出了") }
            buffer.append(more)
        }
    }
}
