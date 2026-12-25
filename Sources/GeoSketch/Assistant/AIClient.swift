import Foundation
import os

struct AIError: LocalizedError {
    let message: String
    /// 服务商说这个模型要用 /v1/responses
    var wantsResponses = false
    /// 服务商不接受 reasoning.summary（组织没认证之类）
    var summaryRejected = false
    var errorDescription: String? { message }
}

/// OpenAI 兼容接口（流式）。一般走 Chat Completions；模型要求新的 Responses 接口时自动换过去（见 ResponsesAPI）
enum AIClient {
    /// 回答还在生成时，把目前的正文和思考过程交给界面
    typealias Progress = @Sendable (_ text: String, _ reasoning: String) async -> Void

    /// 模型的一次回答。raw 是要原样放回对话里的内容（思考过程、各家自己的附加字段）
    struct Reply: @unchecked Sendable {
        var text = ""
        var reasoning = ""
        var calls: [[String: Any]] = []
        /// Responses 接口的输出，下一轮原样传回（里面有加密的思考过程）
        var output: [[String: Any]] = []
        /// 这次回答的 reasoning.summary 被拒了，已经去掉它重试（或者早就知道拿不到）
        var summaryRejected = false

        var message: [String: Any] {
            var m: [String: Any] = ["role": "assistant", "content": text]
            if !reasoning.isEmpty { m["reasoning_content"] = reasoning }   // 有些服务商要求把思考过程传回去
            if !calls.isEmpty { m["tool_calls"] = calls }
            if !output.isEmpty { m[outputKey] = output }
            return m
        }
    }

    static let outputKey = "_responses_output"
    /// 已经知道要用 Responses 接口的模型
    private static let usesResponses = OSAllocatedUnfairLock(initialState: Set<String>())

    static func chat(_ endpoint: AIEndpoint, messages: [[String: Any]], tools: [[String: Any]],
                     session: URLSession = .shared, onProgress: @escaping Progress) async throws -> Reply {
        if endpoint.ollama { return try await Ollama.chat(endpoint, messages: messages, tools: tools, session: session, onProgress: onProgress) }
        let id = endpoint.baseURL + "|" + endpoint.model
        if !usesResponses.withLock({ $0.contains(id) }) {
            do {
                return try await completions(endpoint, messages: messages, tools: tools, session: session, onProgress: onProgress)
            } catch let e as AIError where e.wantsResponses {
                usesResponses.withLock { _ = $0.insert(id) }
            }
        }
        return try await ResponsesAPI.chat(endpoint, messages: messages, tools: tools, session: session, onProgress: onProgress)
    }

    private static func completions(_ endpoint: AIEndpoint, messages: [[String: Any]], tools: [[String: Any]],
                     session: URLSession = .shared, onProgress: @escaping Progress) async throws -> Reply {
        let plain = messages.map { $0.filter { $0.key != outputKey } }
        var body: [String: Any] = ["model": endpoint.model, "messages": plain, "stream": true]
        if !tools.isEmpty { body["tools"] = tools }
        body.merge(AIEffort.body(endpoint.effort, provider: endpoint.provider, model: endpoint.model)) { $1 }
        body.merge(endpoint.parameters.options(.completions, provider: endpoint.provider)) { $1 }
        var reply = Reply()
        try await stream(endpoint, "chat/completions", body, session) { d in
            guard let delta = ((d["choices"] as? [[String: Any]])?.first)?["delta"] as? [String: Any] else { return }
            let before = reply.text, thinking = reply.reasoning
            merge(delta, into: &reply)
            if reply.text != before || reply.reasoning != thinking { await onProgress(reply.text, reply.reasoning) }
        }
        for i in reply.calls.indices where (reply.calls[i]["id"] as? String ?? "").isEmpty { reply.calls[i]["id"] = "call_\(UUID().uuidString.prefix(8))" }
        return reply
    }

    /// 发请求，逐条交出服务端推送的 JSON。lines：每行就是一条 JSON（Ollama），没有 data: 开头
    static func stream(_ endpoint: AIEndpoint, _ path: String, _ body: [String: Any], _ session: URLSession, lines: Bool = false,
                       _ each: ([String: Any]) async throws -> Void) async throws {
        var req = try request(endpoint, path)
        req.httpMethod = "POST"
        req.httpBody = try JSONSerialization.data(withJSONObject: body, options: [.withoutEscapingSlashes])
        req.timeoutInterval = lines ? 900 : 180   // 本机的模型第一次要先读进内存
        let (bytes, response) = try await connect { try await session.bytes(for: req) }
        if (response as? HTTPURLResponse)?.statusCode != 200 {
            var data = Data()
            for try await b in bytes { data.append(b); if data.count > 20_000 { break } }
            throw failure(response, data)
        }
        for try await line in bytes.lines {
            try Task.checkCancellation()
            guard lines || line.hasPrefix("data:") else { continue }
            let payload = (lines ? line[...] : line.dropFirst(5)).trimmingCharacters(in: .whitespaces)
            if payload == "[DONE]" { break }
            guard let d = try? JSONSerialization.jsonObject(with: Data(payload.utf8)) as? [String: Any] else { continue }
            if let e = d["error"] as? [String: Any] { throw AIError(message: e["message"] as? String ?? "服务商返回了错误") }
            try await each(d)
        }
    }

    /// 把一段增量并进回答。各家的差别：有的不给 index，有的一次给完整的调用，有的附带自己的字段
    static func merge(_ delta: [String: Any], into r: inout Reply) {
        r.text += delta["content"] as? String ?? ""
        r.reasoning += delta["reasoning_content"] as? String ?? ""
        for c in delta["tool_calls"] as? [[String: Any]] ?? [] {
            let id = c["id"] as? String ?? ""
            var i = c["index"] as? Int ?? (id.isEmpty || id == r.calls.last?["id"] as? String ? max(0, r.calls.count - 1) : r.calls.count)
            i = min(max(i, 0), r.calls.count)
            if i == r.calls.count { r.calls.append(["type": "function", "function": ["name": "", "arguments": ""]]) }
            var call = r.calls[i], f = call["function"] as? [String: Any] ?? [:]
            for (k, v) in c where k != "index" && k != "function" {
                if v is NSNull || k == "id" && id.isEmpty { continue }
                call[k] = v
            }
            if let g = c["function"] as? [String: Any] {
                f["name"] = (f["name"] as? String ?? "") + (g["name"] as? String ?? "")
                f["arguments"] = (f["arguments"] as? String ?? "") + (g["arguments"] as? String ?? "")
            }
            call["function"] = f
            r.calls[i] = call
        }
    }

    /// 服务商提供的模型
    static func models(_ endpoint: AIEndpoint, session: URLSession = .shared) async throws -> [String] {
        var req = try request(endpoint, "models")
        req.timeoutInterval = 20
        let (data, response) = try await connect { try await session.data(for: req) }
        guard (response as? HTTPURLResponse)?.statusCode == 200 else { throw failure(response, data) }
        let d = try? JSONSerialization.jsonObject(with: data) as? [String: Any]
        let ids = (d?["data"] as? [[String: Any]] ?? []).compactMap { $0["id"] as? String }
            .map { $0.hasPrefix("models/") ? String($0.dropFirst(7)) : $0 }
        guard !ids.isEmpty else { throw AIError(message: "没有取到模型列表，请直接填写模型的名字") }
        return ids.sorted()
    }

    private static func request(_ e: AIEndpoint, _ path: String) throws -> URLRequest {
        guard let u = e.url(path) else { throw AIError(message: "接口地址不对") }
        // 密钥只走加密连接；本机的服务除外
        if u.scheme == "http", !e.key.isEmpty, !["localhost", "127.0.0.1", "::1", "[::1]"].contains(u.host ?? "") {
            throw AIError(message: "接口地址不是 https，为了不泄露密钥没有发送")
        }
        var r = URLRequest(url: u)
        r.setValue("application/json", forHTTPHeaderField: "Content-Type")
        if !e.key.isEmpty { r.setValue("Bearer \(e.key)", forHTTPHeaderField: "Authorization") }
        return r
    }

    private static func connect<T>(_ body: () async throws -> T) async throws -> T {
        do { return try await body() } catch let e as URLError {
            switch e.code {
            case .cancelled: throw CancellationError()
            case .notConnectedToInternet: throw AIError(message: "没有连上网")
            case .timedOut: throw AIError(message: "服务商没有回应，稍后再试")
            case .cannotFindHost, .cannotConnectToHost: throw AIError(message: "连不上 \(e.failingURL?.host ?? "服务商")")
            default: throw AIError(message: e.localizedDescription)
            }
        }
    }

    private static func failure(_ response: URLResponse, _ data: Data) -> AIError {
        let code = (response as? HTTPURLResponse)?.statusCode ?? 0
        let raw = try? JSONSerialization.jsonObject(with: data)
        let d = raw as? [String: Any] ?? (raw as? [[String: Any]])?.first
        let e = d?["error"] as? [String: Any]
        let detail = e?["message"] as? String ?? d?["message"] as? String ?? d?["error"] as? String
        let param = e?["param"] as? String ?? d?["param"] as? String
        let summaryRejected = param == "reasoning.summary"
            || detail?.localizedCaseInsensitiveContains("reasoning summar") == true
            || detail?.contains("推理摘要") == true
        let why: String
        switch code {
        case 401: why = "密钥不对"
        case 402: why = "账户余额不足"
        case 403: why = "没有权限用这个模型"
        case 404: why = "接口地址或模型名字不对"
        case 413: why = "内容太长"
        case 429: why = "请求太频繁，或额度用完了"
        case 500...599: why = "服务商出错了，稍后再试"
        default: why = "请求失败（\(code)）"
        }
        return AIError(message: why + (detail.map { "：" + String($0.prefix(300)) } ?? ""),
                       wantsResponses: (code == 400 || code == 404) && detail?.contains("/responses") == true,
                       summaryRejected: summaryRejected)
    }
}
