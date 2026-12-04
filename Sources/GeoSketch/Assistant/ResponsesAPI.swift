import Foundation

/// OpenAI 的 Responses 接口：对话仍按 Chat Completions 的格式存，发送时转换
enum ResponsesAPI {
    static func chat(_ endpoint: AIEndpoint, messages: [[String: Any]], tools: [[String: Any]],
                     session: URLSession, onText: @escaping @Sendable (String) async -> Void) async throws -> AIClient.Reply {
        var body: [String: Any] = ["model": endpoint.model, "input": input(messages), "stream": true,
                                   "store": false, "include": ["reasoning.encrypted_content"]]
        let functions = tools.compactMap { $0["function"] as? [String: Any] }
        if !functions.isEmpty { body["tools"] = functions.map { $0.merging(["type": "function", "strict": false]) { a, _ in a } } }
        if let e = endpoint.effort, !e.isEmpty { body["reasoning"] = ["effort": e] }
        var reply = AIClient.Reply()
        var finished = false
        try await AIClient.stream(endpoint, "responses", body, session) { d in
            switch d["type"] as? String ?? "" {
            case "response.output_text.delta":
                reply.text += d["delta"] as? String ?? ""
                await onText(reply.text)
            case "response.output_item.done":
                if let i = d["item"] as? [String: Any] { reply.output.append(i) }
            case "response.completed":
                finished = true
                if let o = (d["response"] as? [String: Any])?["output"] as? [[String: Any]], !o.isEmpty { reply.output = o }
            case "response.incomplete": throw AIError(message: "回答太长，被截断了")
            case "response.failed":
                let e = (d["response"] as? [String: Any])?["error"] as? [String: Any]
                throw AIError(message: e?["message"] as? String ?? "服务商返回了错误")
            case "error": throw AIError(message: d["message"] as? String ?? "服务商返回了错误")
            default: break
            }
        }
        guard finished else { throw AIError(message: "连接中断了，请再试一次") }
        reply.text = text(reply.output) ?? reply.text
        reply.calls = reply.output.filter { $0["type"] as? String == "function_call" }.map {
            ["id": $0["call_id"] ?? "", "type": "function", "function": ["name": $0["name"] ?? "", "arguments": $0["arguments"] ?? ""]]
        }
        return reply
    }

    private static func text(_ output: [[String: Any]]) -> String? {
        let parts = output.filter { $0["type"] as? String == "message" }
            .flatMap { $0["content"] as? [[String: Any]] ?? [] }.compactMap { $0["text"] as? String ?? $0["refusal"] as? String }
        return parts.isEmpty ? nil : parts.joined()
    }

    /// Chat Completions 的对话 → Responses 的 input
    static func input(_ messages: [[String: Any]]) -> [[String: Any]] {
        messages.flatMap { m -> [[String: Any]] in
            let role = m["role"] as? String ?? "user"
            if let o = m[AIClient.outputKey] as? [[String: Any]] { return o }
            if role == "tool" { return [["type": "function_call_output", "call_id": m["tool_call_id"] ?? "", "output": m["content"] ?? ""]] }
            var out: [[String: Any]] = []
            if let t = m["content"] as? String, !t.isEmpty { out.append(["role": role, "content": t]) }
            if let parts = m["content"] as? [[String: Any]] {
                out.append(["role": role, "content": parts.map { p -> [String: Any] in
                    if let u = (p["image_url"] as? [String: Any])?["url"] { return ["type": "input_image", "image_url": u] }
                    return ["type": "input_text", "text": p["text"] ?? ""]
                }])
            }
            for c in m["tool_calls"] as? [[String: Any]] ?? [] {
                let f = c["function"] as? [String: Any]
                out.append(["type": "function_call", "call_id": c["id"] ?? "", "name": f?["name"] ?? "", "arguments": f?["arguments"] ?? ""])
            }
            return out
        }
    }
}
