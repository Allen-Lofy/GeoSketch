import Combine
import Foundation

/// 密钥单独存成只有自己能读的文件：不进偏好设置，所以不会跟着“导出设置”或 MCP 出去。
/// （没有开发者证书的 App 用钥匙串，每次更新都要重新输入登录密码。）
@MainActor
final class AIConfigStore: ObservableObject {
    static let shared = AIConfigStore()
    /// nil：设置窗口里的草稿，不写文件
    private let url: URL?

    @Published var value: AIConfig {
        didSet { if value != oldValue { save() } }
    }

    init(url: URL? = nil) {
        // 测试时（GEOSKETCH_HOME）和模板库一样换到别的文件夹，不碰用户的密钥
        let home = ProcessInfo.processInfo.environment["GEOSKETCH_HOME"].flatMap { $0.isEmpty ? nil : URL(fileURLWithPath: $0) }
        let u = url ?? (home ?? FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent("GeoSketch"))
            .appendingPathComponent("AI.json")
        self.url = u
        value = (try? Data(contentsOf: u)).flatMap { try? JSONDecoder().decode(AIConfig.self, from: $0) } ?? AIConfig()
    }

    /// 设置窗口的草稿：拷一份，不写文件
    init(copying v: AIConfig) {
        url = nil
        value = v
    }

    private func save() {
        guard let url else { return }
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

/// 设置窗口里 AI 助手那一页的草稿（系统提示词、模型、密钥……），点“保存”才生效
@MainActor
final class AIConfigDraft: SettingsDraftPart {
    let store: AIConfigStore
    private let live: AIConfigStore
    private var base: AIConfig

    init(live: AIConfigStore? = nil) {
        let live = live ?? .shared
        self.live = live
        base = live.value
        store = AIConfigStore(copying: base)
    }

    var dirty: Bool { store.value != base }
    var willChange: ObservableObjectPublisher { store.objectWillChange }
    func reload() { base = live.value; store.value = base }
    func save() { live.value = mergingChangedFields(base: base, edited: store.value, into: live.value) }
}
