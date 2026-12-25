import Foundation
import os

/// OpenAI 的 Responses 接口：对话仍按 Chat Completions 的格式存，发送时转换
enum ResponsesAPI {
    /// 哪些地址和模型不接受 reasoning.summary（组织没认证之类）
    private static let noSummary = OSAllocatedUnfairLock(initialState: Set<String>())

    static func chat(_ endpoint: AIEndpoint, messages: [[String: Any]], tools: [[String: Any]],
                     session: URLSession, onProgress: @escaping AIClient.Progress) async throws -> AIClient.Reply {
        let id = endpoint.baseURL + "|" + endpoint.model
        let known = noSummary.withLock { $0.contains(id) }
        let ask = endpoint.showReasoning && !known
        do {
            var reply = try await attempt(endpoint, messages: messages, tools: tools, session: session,
                                          summary: ask, onProgress: onProgress)
            if endpoint.showReasoning && known { reply.summaryRejected = true }
            return reply
        } catch let e as AIError where ask && e.summaryRejected {
            noSummary.withLock { _ = $0.insert(id) }
            var reply = try await attempt(endpoint, messages: messages, tools: tools, session: session,
                                          summary: false, onProgress: onProgress)
            reply.summaryRejected = true
            return reply
        }
    }

    private static func attempt(_ endpoint: AIEndpoint, messages: [[String: Any]], tools: [[String: Any]],
                                session: URLSession, summary: Bool,
                                onProgress: @escaping AIClient.Progress) async throws -> AIClient.Reply {
        var body: [String: Any] = ["model": endpoint.model, "input": input(messages), "stream": true,
                                   "store": false, "include": ["reasoning.encrypted_content"]]
        let functions = tools.compactMap { $0["function"] as? [String: Any] }
        if !functions.isEmpty { body["tools"] = functions.map { $0.merging(["type": "function", "strict": false]) { a, _ in a } } }
        body.merge(endpoint.parameters.options(.responses, provider: endpoint.provider)) { $1 }
        var thinking: [String: Any] = [:]
        if let e = endpoint.effort, !e.isEmpty { thinking["effort"] = e == AIEffort.off ? "none" : e }
        if summary, endpoint.effort != AIEffort.off { thinking["summary"] = "auto" }
        if !thinking.isEmpty { body["reasoning"] = thinking }
        var reply = AIClient.Reply()
        var finished = false
        // 有的服务商给摘要，有的直接给思考过程；两种都有时优先摘要
        var streamedSummary = "", thought = ""
        try await AIClient.stream(endpoint, "responses", body, session) { d in
            switch d["type"] as? String ?? "" {
            case "response.output_text.delta":
                reply.text += d["delta"] as? String ?? ""
                await onProgress(reply.text, reply.reasoning)
            case "response.reasoning_summary_text.delta":
                streamedSummary += d["delta"] as? String ?? ""
                reply.reasoning = streamedSummary
                await onProgress(reply.text, reply.reasoning)
            case "response.reasoning_text.delta":
                thought += d["delta"] as? String ?? ""
                if streamedSummary.isEmpty { reply.reasoning = thought }
                await onProgress(reply.text, reply.reasoning)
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
        if let r = reasoning(reply.output) { reply.reasoning = r }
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

    /// reasoning 输出里的思考过程：优先摘要，其次原文
    private static func reasoning(_ output: [[String: Any]]) -> String? {
        let items = output.filter { $0["type"] as? String == "reasoning" }
        let summary = items.flatMap { $0["summary"] as? [[String: Any]] ?? [] }.compactMap { $0["text"] as? String }.filter { !$0.isEmpty }
        if !summary.isEmpty { return summary.joined(separator: "\n\n") }
        let parts = items.flatMap { $0["content"] as? [[String: Any]] ?? [] }.compactMap { $0["text"] as? String }.filter { !$0.isEmpty }
        return parts.isEmpty ? nil : parts.joined(separator: "\n\n")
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
