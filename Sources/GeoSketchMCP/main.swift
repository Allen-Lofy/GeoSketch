import Foundation

// 命令行程序 geosketch-mcp：stdio，每行一条消息。stdout 只输出协议消息，日志写到 stderr。
// 读写的就是 App 用的模板文件夹；App 会监视文件夹，改动后模板库自动刷新。

if CommandLine.arguments.contains("--version") {
    print("geosketch-mcp \(version)")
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
