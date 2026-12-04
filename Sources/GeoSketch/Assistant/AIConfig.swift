import Foundation

/// 服务商。都走 OpenAI 的 Chat Completions 格式，所以加一家只要加一行地址
struct AIProvider: Identifiable, Hashable {
    let id: String
    let name: String
    let baseURL: String
    var model = ""
    var vision = true
    var needsKey = true
    /// 作图一般不用想很久
    var effort: String?

    static let all: [AIProvider] = [
        .init(id: "deepseek", name: "DeepSeek", baseURL: "https://api.deepseek.com", model: "deepseek-flash", effort: "low"),
        .init(id: "openai", name: "OpenAI", baseURL: "https://api.openai.com/v1"),
        .init(id: "anthropic", name: "Claude", baseURL: "https://api.anthropic.com/v1"),
        .init(id: "gemini", name: "Gemini", baseURL: "https://generativelanguage.googleapis.com/v1beta/openai"),
        .init(id: "qwen", name: "通义千问", baseURL: "https://dashscope.aliyuncs.com/compatible-mode/v1"),
        .init(id: "kimi", name: "Kimi", baseURL: "https://api.moonshot.cn/v1"),
        .init(id: "glm", name: "智谱 GLM", baseURL: "https://open.bigmodel.cn/api/paas/v4"),
        .init(id: "doubao", name: "豆包", baseURL: "https://ark.cn-beijing.volces.com/api/v3"),
        .init(id: "siliconflow", name: "硅基流动", baseURL: "https://api.siliconflow.cn/v1"),
        .init(id: "openrouter", name: "OpenRouter", baseURL: "https://openrouter.ai/api/v1"),
        .init(id: "ollama", name: "Ollama（本机）", baseURL: "http://localhost:11434/v1", vision: false, needsKey: false),
        .init(id: "custom", name: "自定义", baseURL: "", vision: false, needsKey: false),
    ]

    static func with(_ id: String) -> AIProvider { all.first { $0.id == id } ?? all[0] }
}

/// 一次调用用到的全部内容
struct AIEndpoint: Equatable {
    var baseURL: String
    var key: String
    var model: String
    var effort: String?

    func url(_ path: String) -> URL? {
        var b = baseURL.trimmingCharacters(in: .whitespacesAndNewlines)
        while b.hasSuffix("/") { b.removeLast() }
        // 整个接口地址贴进来也行
        if b.hasSuffix("/chat/completions") { b.removeLast("/chat/completions".count) }
        guard let u = URL(string: b + "/" + path), let scheme = u.scheme, ["http", "https"].contains(scheme), u.host != nil else { return nil }
        return u
    }
}

/// AI 画图的风格
enum FigureStyle: String, Codable, CaseIterable {
    /// 由 AI 按用途选
    case auto
    /// 习题配图：黑白
    case plain
    /// 讲解图：按含义配色，有标题、图例
    case rich

    var title: String {
        switch self {
        case .auto: return "自动"
        case .plain: return "黑白讲义"
        case .rich: return "彩色讲解"
        }
    }
}

struct AIConfig: Codable, Equatable {
    struct Entry: Codable, Equatable {
        var key = ""
        var model = ""
        var baseURL = ""
        var vision = true
        /// reasoning_effort；空为服务商的默认
        var effort: String?
    }
    var provider = "deepseek"
    var entries: [String: Entry] = [:]
    /// 改模板、设置、文件之前先问（画板上的修改可以撤销，不问）
    var confirms = true
    private var figureStyle: FigureStyle?
    var style: FigureStyle {
        get { figureStyle ?? .auto }
        set { figureStyle = newValue }
    }

    var current: AIProvider { .with(provider) }

    var entry: Entry {
        get { entries[provider] ?? Entry(model: current.model, baseURL: current.baseURL, vision: current.vision, effort: current.effort) }
        set { entries[provider] = newValue }
    }

    var endpoint: AIEndpoint {
        AIEndpoint(baseURL: provider == "custom" ? entry.baseURL : current.baseURL,
                   key: entry.key.trimmingCharacters(in: .whitespacesAndNewlines),
                   model: entry.model.trimmingCharacters(in: .whitespacesAndNewlines), effort: entry.effort)
    }

    /// 还缺什么；nil 表示可以用了
    var missing: String? {
        if current.needsKey && endpoint.key.isEmpty { return "密钥" }
        if endpoint.url("models") == nil { return "接口地址" }
        if endpoint.model.isEmpty { return "模型" }
        return nil
    }
}
