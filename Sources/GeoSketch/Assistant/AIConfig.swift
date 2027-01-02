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
    /// 申请密钥的页面（第一次用时的引导里打开）
    var keyPage: String?
    /// 海外的服务：在国内要能访问海外网络，一般也要海外的付款方式
    var overseas = false

    static let all: [AIProvider] = [
        .init(id: "deepseek", name: "DeepSeek", baseURL: "https://api.deepseek.com", model: "deepseek-flash", effort: "low",
              keyPage: "https://platform.deepseek.com/api_keys"),
        .init(id: "openai", name: "OpenAI", baseURL: "https://api.openai.com/v1", keyPage: "https://platform.openai.com/api-keys", overseas: true),
        .init(id: "anthropic", name: "Claude", baseURL: "https://api.anthropic.com/v1", keyPage: "https://platform.claude.com/keys/api-keys", overseas: true),
        .init(id: "gemini", name: "Gemini", baseURL: "https://generativelanguage.googleapis.com/v1beta/openai",
              keyPage: "https://aistudio.google.com/apikey", overseas: true),
        .init(id: "qwen", name: "通义千问", baseURL: "https://dashscope.aliyuncs.com/compatible-mode/v1",
              keyPage: "https://bailian.console.aliyun.com/?tab=model#/api-key"),
        .init(id: "kimi", name: "Kimi", baseURL: "https://api.moonshot.cn/v1", keyPage: "https://platform.kimi.com/console/api-keys"),
        .init(id: "glm", name: "智谱 GLM", baseURL: "https://open.bigmodel.cn/api/paas/v4", keyPage: "https://bigmodel.cn/usercenter/proj-mgmt/apikeys"),
        .init(id: "doubao", name: "豆包", baseURL: "https://ark.cn-beijing.volces.com/api/v3",
              keyPage: "https://console.volcengine.com/ark/region:ark+cn-beijing/apiKey"),
        .init(id: "siliconflow", name: "硅基流动", baseURL: "https://api.siliconflow.cn/v1", keyPage: "https://cloud.siliconflow.cn/account/ak"),
        .init(id: "openrouter", name: "OpenRouter", baseURL: "https://openrouter.ai/api/v1", keyPage: "https://openrouter.ai/settings/keys", overseas: true),
        .init(id: "aiapi-network", name: "AI API (aiapi.network)", baseURL: "https://api.aiapi.network/v1", keyPage: "https://aiapi.network/keys", overseas: true),
        .init(id: "ollama", name: "Ollama（本机）", baseURL: "http://localhost:11434/v1", vision: false, needsKey: false,
              keyPage: "https://ollama.com/download"),
        .init(id: "custom", name: "自定义", baseURL: "", vision: false, needsKey: false),
    ]

    /// 设置里“去获取密钥”按钮上的字
    var keyPageTitle: String { needsKey ? "打开 \(name) 获取密钥" : "下载 Ollama" }

    /// 第一次用的步骤（设置页和 AI 面板里显示）
    var setupSteps: [String] {
        switch id {
        case "custom":
            return ["填上服务商给的接口地址（一般以 /v1 结尾）、密钥和模型名字", "点“检查并取模型列表”，看到“可以用”就好了"]
        case "ollama":
            return ["安装 Ollama，再下载一个支持工具调用的模型，例如在终端里运行 ollama pull qwen3",
                    "打开 Ollama，回到这里点“重新检测”，会自动填上能作图的模型"]
        default:
            return ["点下面的按钮打开 \(name) 的开放平台，注册账号" + (id == "deepseek" ? "，充值几元（可以用支付宝、微信）" : "，按提示开通或充值"),
                    "在 API Keys 页面新建一个密钥，复制下来（通常只显示这一次）",
                    "粘贴到上面的“密钥”一栏",
                    model.isEmpty ? "点“检查并取模型列表”，再从列表里选一个模型（要支持工具调用）" : "点“检查并取模型列表”，看到“可以用”就好了"]
        }
    }

    /// 补充提示：费用、网络
    var setupNote: String {
        if overseas { return "\(name) 是海外的服务：在国内要能访问海外网络，付款一般要用海外的信用卡。不方便的话选 DeepSeek 等国内服务商。" }
        switch id {
        case "deepseek": return "费用由服务商按用量收取，用 DeepSeek 画一张图大约几分钱到一毛钱。"
        case "ollama": return "Ollama 在你自己的电脑上运行，不花钱，但需要电脑性能够好；画图质量取决于模型。"
        case "custom": return "可以填任何兼容 OpenAI 格式的接口，费用和网络要求看你用的服务。"
        default: return "费用由服务商按用量收取，具体看它的价格页。不知道选哪家：推荐 DeepSeek，便宜，国内直接注册。"
        }
    }

    static func with(_ id: String) -> AIProvider { all.first { $0.id == id } ?? all[0] }
}

/// “思考”这一项
enum AIEffort {
    static let off = "off"
    /// 设置里能选的。Claude 的兼容接口不理会这一项，关不掉
    static func choices(_ provider: String) -> [(title: String, value: String)] {
        [("服务商默认", "")] + (provider == "anthropic" ? [] : [("关闭（最快）", off)]) + [("少（快）", "low"), ("中", "medium"), ("多（难题更准）", "high")]
    }
    /// Chat Completions 请求里要加的项。强度大家都认 reasoning_effort，关闭的写法各家不同
    static func body(_ effort: String?, provider: String, model: String) -> [String: Any] {
        guard let effort, !effort.isEmpty else { return [:] }
        guard effort == off else { return ["reasoning_effort": effort] }
        let m = model.lowercased()
        func named(_ s: String...) -> Bool { s.contains { m.contains($0) } }
        switch provider {
        case "anthropic": return [:]
        case "deepseek", "kimi", "glm", "doubao": return ["thinking": ["type": "disabled"]]
        case "qwen", "siliconflow": return ["enable_thinking": false]
        case "openrouter": return ["reasoning": ["effort": "none"]]
        case "custom" where named("deepseek", "kimi", "glm", "doubao"): return ["thinking": ["type": "disabled"]]   // 中转站：看模型的名字
        case "custom" where named("qwen"): return ["enable_thinking": false]
        default: return ["reasoning_effort": "none"]
        }
    }
}

/// 生成参数。没填的不发送，用服务商的默认值
struct AIParameters: Codable, Equatable {
    var temperature: Double?
    var topP: Double?
    /// 只有 Ollama 和一部分兼容接口认
    var topK: Double?
    /// 一次回答最长多少 token
    var maxTokens: Double?
    /// 上下文长度，只有 Ollama 能指定
    var context: Double?

    static let contextRange = 8192.0...1_048_576

    enum Kind { case completions, responses, ollama }

    /// 温度、top_p 在这家服务商上起不起作用（各家文档写的），设置页里提醒
    static func samplingNote(_ provider: String, effort: String?) -> String? {
        switch provider {
        case "deepseek": return effort == AIEffort.off ? nil : "DeepSeek 思考的时候不理会温度（不报错，也不起作用），top_p 也基本不起作用。想让它们起作用，把上面的“思考”改成“关闭”。"
        case "openai": return effort == AIEffort.off ? nil : "OpenAI 的推理模型只有“思考”选“关闭”时才能改温度和 top_p，否则会报错。"
        case "kimi": return "Kimi K2.6、K3 等模型的温度和 top_p 是固定的，填别的值会报错。"
        case "anthropic": return "Claude 4.7 以后的模型不能改温度和 top_p，填了会报错。"
        default: return nil
        }
    }

    /// 请求里要加的项（Ollama 是 options 里的）
    func options(_ kind: Kind, provider: String) -> [String: Double] {
        var out: [String: Double] = [:]
        out["temperature"] = temperature.map { min(2, max(0, $0)) }
        out["top_p"] = topP.map { min(1, max(0, $0)) }
        let tokens = maxTokens.map { max(256, $0.rounded()) }, k = topK.map { max(1, $0.rounded()) }
        switch kind {
        case .completions:
            out[provider == "openai" ? "max_completion_tokens" : "max_tokens"] = tokens
            if Self.takesTopK(provider) { out["top_k"] = k }
        case .responses:
            out["max_output_tokens"] = tokens
        case .ollama:
            out["num_predict"] = tokens
            out["top_k"] = k
            out["num_ctx"] = context.map { min(Self.contextRange.upperBound, max(Self.contextRange.lowerBound, $0.rounded())) } ?? Double(Ollama.context)
        }
        return out
    }

    /// OpenAI、Claude 等的接口收到不认识的 top_k 会报错
    static func takesTopK(_ provider: String) -> Bool { ["ollama", "custom", "openrouter", "siliconflow", "qwen"].contains(provider) }

    /// 设置页里的一行：名字、说明、现在的值
    struct Field: Identifiable {
        let id: String
        let title: String, help: String
        let path: WritableKeyPath<AIParameters, Double?>
        let range: ClosedRange<Double>
    }
    static func fields(_ provider: String) -> [Field] {
        var list = [Field(id: "temperature", title: "温度", help: "0 到 2。越低越稳定，作图可以用 0.2 左右", path: \.temperature, range: 0...2),
                    Field(id: "topP", title: "top_p", help: "0 到 1。和温度一般只改一个", path: \.topP, range: 0...1)]
        if takesTopK(provider) { list.append(Field(id: "topK", title: "top_k", help: "只在概率最高的几个字里选，常见 40", path: \.topK, range: 1...1000)) }
        list.append(Field(id: "maxTokens", title: "回答长度上限", help: "单位 token。太小时复杂的图会画到一半被截断", path: \.maxTokens, range: 256...1_000_000))
        if provider == "ollama" { list.append(Field(id: "context", title: "上下文长度", help: "单位 token，不填为 \(Ollama.context)。作图的说明就要一万多，太小会答非所问；越大越占内存", path: \.context, range: contextRange)) }
        return list
    }
    /// 输入框里的字：空着为默认；不是数时返回 false
    @discardableResult
    mutating func set(_ f: Field, _ text: String) -> Bool {
        let t = text.trimmingCharacters(in: .whitespaces)
        if t.isEmpty { self[keyPath: f.path] = nil; return true }
        guard let v = Double(t), v.isFinite else { return false }
        self[keyPath: f.path] = min(f.range.upperBound, max(f.range.lowerBound, v))
        return true
    }
    func text(_ f: Field) -> String { self[keyPath: f.path].map { $0 == $0.rounded() && abs($0) < 1e15 ? String(Int64($0)) : String($0) } ?? "" }
}

/// 一次调用用到的全部内容
struct AIEndpoint: Equatable {
    var baseURL: String
    var key: String
    var model: String
    var effort: String?
    /// 在对话里显示思考过程：Responses 接口顺带要一份推理摘要
    var showReasoning = false
    /// 本机的 Ollama：走它自己的接口
    var ollama = false
    var parameters = AIParameters()
    var provider = ""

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
        /// 温度等；没有为全部用默认
        var parameters: AIParameters?
    }
    var provider = "deepseek"
    var entries: [String: Entry] = [:]
    /// 改模板、设置、文件之前先问（画板上的修改可以撤销，不问）
    var confirms = true
    /// 自己写的系统提示词（nil 或空为默认）。构造脚本的说明和工具的说明总会接在后面
    var customPrompt: String?
    /// 在对话里显示模型的思考过程（nil 为不显示）
    private var reasoningShown: Bool?
    var showReasoning: Bool {
        get { reasoningShown ?? false }
        set { reasoningShown = newValue }
    }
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
                   model: entry.model.trimmingCharacters(in: .whitespacesAndNewlines), effort: entry.effort,
                   showReasoning: showReasoning, ollama: provider == "ollama",
                   parameters: entry.parameters ?? AIParameters(), provider: provider)
    }

    /// 还缺什么；nil 表示可以用了
    var missing: String? {
        if current.needsKey && endpoint.key.isEmpty { return "密钥" }
        if endpoint.url("models") == nil { return "接口地址" }
        if endpoint.model.isEmpty { return "模型" }
        return nil
    }
}
