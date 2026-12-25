import Foundation

extension Ollama {
    static func detect(session: URLSession = .shared) async -> State {
        func get(_ path: String, _ body: [String: Any]? = nil) async -> Data? {
            var r = URLRequest(url: URL(string: base + path)!)
            r.timeoutInterval = 4
            if let body { r.httpMethod = "POST"; r.httpBody = try? JSONSerialization.data(withJSONObject: body) }
            guard let (d, res) = try? await session.data(for: r), (res as? HTTPURLResponse)?.statusCode == 200 else { return nil }
            return d
        }
        guard let d = await get("/api/tags"), let models = parseTags(d) else { return .off }
        // 一起问各个模型会什么
        let all = await withTaskGroup(of: Model.self) { g in
            for m in models {
                g.addTask {
                    var m = m
                    if let d = await get("/api/show", ["model": m.name]) { apply(d, to: &m) }
                    return m
                }
            }
            return await g.reduce(into: []) { $0.append($1) }
        }
        return .on(sorted(all))
    }

    /// 走 Ollama 自己的 /api/chat：兼容 OpenAI 的那个接口不能指定上下文长度
    static func chat(_ endpoint: AIEndpoint, messages: [[String: Any]], tools: [[String: Any]],
                     session: URLSession, onProgress: @escaping AIClient.Progress) async throws -> AIClient.Reply {
        var e = endpoint
        e.baseURL = base + "/api"
        let body = request(endpoint, messages: messages, tools: tools)
        var reply = AIClient.Reply(), finished = false
        try await AIClient.stream(e, "chat", body, session, lines: true) { d in
            if let x = d["error"] as? String { throw AIError(message: "Ollama：" + x) }
            let before = reply.text.count + reply.reasoning.count
            merge(d, into: &reply)
            if d["done"] as? Bool == true { finished = true }
            if reply.text.count + reply.reasoning.count != before { await onProgress(reply.text, reply.reasoning) }
        }
        if !finished { throw AIError(message: "连接中断了，请再试一次") }
        return reply
    }

    /// 对话按 Chat Completions 的格式存，发送时转成 Ollama 的：工具参数是对象，图片单独放
    static func request(_ endpoint: AIEndpoint, messages: [[String: Any]], tools: [[String: Any]]) -> [String: Any] {
        var names: [String: String] = [:]
        let converted = messages.map { m -> [String: Any] in
            var out: [String: Any] = ["role": m["role"] as? String ?? "user"]
            if let parts = m["content"] as? [[String: Any]] {
                out["content"] = parts.compactMap { $0["text"] as? String }.joined(separator: "\n")
                let images = parts.compactMap { ($0["image_url"] as? [String: Any])?["url"] as? String }.map { $0.components(separatedBy: "base64,").last ?? $0 }
                if !images.isEmpty { out["images"] = images }
            } else {
                out["content"] = m["content"] as? String ?? ""
            }
            if let t = m["reasoning_content"] as? String { out["thinking"] = t }
            if let calls = m["tool_calls"] as? [[String: Any]] {
                out["tool_calls"] = calls.map { c -> [String: Any] in
                    let f = c["function"] as? [String: Any] ?? [:], name = f["name"] as? String ?? ""
                    if let id = c["id"] as? String { names[id] = name }
                    let args = (f["arguments"] as? String).flatMap { try? JSONSerialization.jsonObject(with: Data($0.utf8)) as? [String: Any] } ?? [:]
                    return ["function": ["name": name, "arguments": args]]
                }
            }
            if let id = m["tool_call_id"] as? String { out["tool_name"] = names[id] ?? "" }
            return out
        }
        var body: [String: Any] = ["model": endpoint.model, "messages": converted, "stream": true, "options": endpoint.parameters.options(.ollama, provider: "ollama")]
        if !tools.isEmpty { body["tools"] = tools }
        switch endpoint.effort ?? "" {
        case "low", AIEffort.off: body["think"] = false
        case "medium", "high": body["think"] = true
        default: break
        }
        return body
    }

    static func merge(_ d: [String: Any], into r: inout AIClient.Reply) {
        guard let m = d["message"] as? [String: Any] else { return }
        r.text += m["content"] as? String ?? ""
        r.reasoning += m["thinking"] as? String ?? ""
        for c in m["tool_calls"] as? [[String: Any]] ?? [] {
            let f = c["function"] as? [String: Any] ?? [:]
            let args = (try? JSONSerialization.data(withJSONObject: f["arguments"] ?? [:])).map { String(decoding: $0, as: UTF8.self) } ?? "{}"
            r.calls.append(["id": "call_\(UUID().uuidString.prefix(8))", "type": "function",
                            "function": ["name": f["name"] as? String ?? "", "arguments": args]])
        }
    }
}
