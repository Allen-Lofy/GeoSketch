import Testing
import Foundation
import os
@testable import GeoSketch

@Suite struct OllamaTests {
    private var session: URLSession {
        let c = URLSessionConfiguration.ephemeral
        c.protocolClasses = [FakeOllama.self]
        return URLSession(configuration: c)
    }

    @Test func detectsModelsAndWhatTheyCanDo() async {
        guard case .on(let m) = await Ollama.detect(session: session) else { Issue.record("没检测到"); return }
        #expect(m.map(\.name) == ["llava:7b", "qwen3:8b", "gemma:2b"] || m.map(\.name) == ["qwen3:8b", "gemma:2b", "llava:7b"])
        let q = m.first { $0.name == "qwen3:8b" }
        #expect(q?.tools == true && q?.vision == false && q?.size == "8.2B")
        var c = AIConfig()
        c.adopt(m)
        #expect(c.entries.isEmpty)   // 没选 Ollama 时不动
        c.provider = "ollama"
        #expect(c.missing == "模型")
        c.adopt(m)
        #expect(c.entry.model == "qwen3:8b" && !c.entry.vision && c.missing == nil && c.endpoint.ollama)
        c.entry.model = "gemma:2b"
        c.adopt(m)
        #expect(c.entry.model == "gemma:2b")   // 自己选的不改
        c.entry.model = "deleted"
        c.adopt(m)
        #expect(c.entry.model == "qwen3:8b")
    }

    @Test func notes() {
        #expect(Ollama.State.on([]).text.contains("ollama pull") && Ollama.State.on([]).bad)
        #expect(Ollama.State.on([.init(name: "a", size: "", tools: false)]).bad)
        #expect(!Ollama.State.on([.init(name: "a", size: "")]).bad)
        #expect(Ollama.State.off.bad)
    }

    @Test func chatUsesNativeInterfaceWithLongContext() async throws {
        let e = AIEndpoint(baseURL: Ollama.base + "/v1", key: "", model: "qwen3:8b", effort: "low", ollama: true)
        let messages: [[String: Any]] = [
            ["role": "system", "content": "说明"],
            ["role": "user", "content": [["type": "text", "text": "看图"], ["type": "image_url", "image_url": ["url": "data:image/png;base64,QUJD"]]]],
            ["role": "assistant", "content": "", "tool_calls": [["id": "c1", "type": "function", "function": ["name": "canvas_read", "arguments": "{\"a\":1}"]]]],
            ["role": "tool", "tool_call_id": "c1", "content": "空"],
        ]
        let r = try await AIClient.chat(e, messages: messages, tools: [["type": "function", "function": ["name": "canvas_edit"]]], session: session) { _, _ in }
        #expect(r.text == "好的" && r.reasoning == "想")
        #expect((r.calls.first?["function"] as? [String: Any])?["name"] as? String == "canvas_edit")
        #expect((r.calls.first?["function"] as? [String: Any])?["arguments"] as? String == #"{"set":"A = point(0, 0)"}"#)
        let body = FakeOllama.chat.withLock { $0 }
        let sent = try #require(JSONSerialization.jsonObject(with: body) as? [String: Any])
        #expect((sent["options"] as? [String: Any])?["num_ctx"] as? Int == Ollama.context && sent["think"] as? Bool == false)
        let m = try #require(sent["messages"] as? [[String: Any]])
        #expect(m[1]["images"] as? [String] == ["QUJD"] && m[1]["content"] as? String == "看图")
        #expect((((m[2]["tool_calls"] as? [[String: Any]])?.first?["function"] as? [String: Any])?["arguments"] as? [String: Any])?["a"] as? Int == 1)
        #expect(m[3]["tool_name"] as? String == "canvas_read")
    }

    final class FakeOllama: URLProtocol {
        static let chat = OSAllocatedUnfairLock(initialState: Data())
        override class func canInit(with request: URLRequest) -> Bool { true }
        override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
        override func stopLoading() {}
        override func startLoading() {
            var data = Data()
            if let s = request.httpBodyStream {
                s.open()
                var buf = [UInt8](repeating: 0, count: 65536)
                while case let n = s.read(&buf, maxLength: buf.count), n > 0 { data.append(contentsOf: buf[0..<n]) }
            }
            var text = ""
            switch request.url!.path {
            case "/api/tags":
                text = #"{"models":[{"name":"gemma:2b","details":{"parameter_size":"2B"}},{"name":"llava:7b","details":{}},{"name":"qwen3:8b","details":{"parameter_size":"8.2B"}}]}"#
            case "/api/show":
                let name = (try? JSONSerialization.jsonObject(with: data) as? [String: Any])?["model"] as? String
                text = name == "qwen3:8b" ? #"{"capabilities":["completion","tools","thinking"]}"# : name == "llava:7b" ? #"{"capabilities":["completion","vision"]}"# : #"{"capabilities":["completion"]}"#
            default:
                Self.chat.withLock { $0 = data }
                text = """
                {"message":{"role":"assistant","content":"","thinking":"想"},"done":false}
                {"message":{"role":"assistant","content":"好"},"done":false}
                {"message":{"role":"assistant","content":"的","tool_calls":[{"function":{"name":"canvas_edit","arguments":{"set":"A = point(0, 0)"}}}]},"done":false}
                {"message":{"role":"assistant","content":""},"done":true}

                """
            }
            client?.urlProtocol(self, didReceive: HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!, cacheStoragePolicy: .notAllowed)
            client?.urlProtocol(self, didLoad: Data(text.utf8))
            client?.urlProtocolDidFinishLoading(self)
        }
    }
}
