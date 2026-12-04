import Foundation

/// 密钥单独存成只有自己能读的文件：不进偏好设置，所以不会跟着“导出设置”或 MCP 出去。
/// （没有开发者证书的 App 用钥匙串，每次更新都要重新输入登录密码。）
@MainActor
final class AIConfigStore: ObservableObject {
    static let shared = AIConfigStore()
    private let url: URL

    @Published var value: AIConfig {
        didSet { if value != oldValue { save() } }
    }

    init(url: URL? = nil) {
        let u = url ?? FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("GeoSketch/AI.json")
        self.url = u
        value = (try? Data(contentsOf: u)).flatMap { try? JSONDecoder().decode(AIConfig.self, from: $0) } ?? AIConfig()
    }

    private func save() {
        let e = JSONEncoder()
        e.outputFormatting = [.prettyPrinted, .sortedKeys]
        guard let data = try? e.encode(value) else { return }
        let fm = FileManager.default
        try? fm.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        // 先建好只有自己能读的空文件再写内容
        if !fm.fileExists(atPath: url.path) { fm.createFile(atPath: url.path, contents: nil, attributes: [.posixPermissions: 0o600]) }
        try? data.write(to: url)
        try? fm.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
    }
}
