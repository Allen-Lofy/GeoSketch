import Testing
import Foundation
@testable import GeoSketch

struct AIParameterTests {
    @Test func onlyFilledParametersAreSent() throws {
        #expect(AIParameters().options(.completions, provider: "deepseek").isEmpty)
        #expect(AIParameters().options(.responses, provider: "openai").isEmpty)
        #expect(AIParameters().options(.ollama, provider: "ollama") == ["num_ctx": 32768])
        var p = AIParameters()
        for (f, t) in zip(AIParameters.fields("ollama"), ["3", "0.9", "40", "4000", "100"]) { let ok = p.set(f, t); #expect(ok) }
        #expect(p == AIParameters(temperature: 2, topP: 0.9, topK: 40, maxTokens: 4000, context: 8192))   // 超出范围的取边界
        #expect(p.options(.completions, provider: "openai") == ["temperature": 2, "top_p": 0.9, "max_completion_tokens": 4000])
        #expect(p.options(.completions, provider: "custom") == ["temperature": 2, "top_p": 0.9, "max_tokens": 4000, "top_k": 40])
        #expect(p.options(.ollama, provider: "ollama")["num_ctx"] == 8192)
        let heat = AIParameters.fields("ollama")[0], bad = p.set(heat, "热")
        #expect(!bad && p.temperature == 2)
        p.set(heat, " ")
        #expect(p.temperature == nil)
    }

    /// 关闭思考：各家的写法不同；其余强度照旧
    @Test func thinkingOffIsSentTheWayEachProviderWants() throws {
        func json(_ e: String?, _ p: String, _ m: String = "") -> String {
            String(decoding: try! JSONSerialization.data(withJSONObject: AIEffort.body(e, provider: p, model: m), options: .sortedKeys), as: UTF8.self)
        }
        #expect(json("off", "deepseek") == #"{"thinking":{"type":"disabled"}}"#)
        #expect(json("off", "qwen") == #"{"enable_thinking":false}"#)
        #expect(json("off", "openai") == #"{"reasoning_effort":"none"}"#)
        #expect(json("off", "aiapi-network", "glm-5.3-flash") == json("off", "openai"))
        #expect(json("off", "custom", "deepseek-ai/DeepSeek-V4") == json("off", "deepseek"))
        #expect(json("off", "anthropic") == "{}" && !AIEffort.choices("anthropic").contains { $0.value == "off" })
        #expect(json("low", "deepseek") == #"{"reasoning_effort":"low"}"#)
        #expect(json(nil, "deepseek") == "{}" && json("", "openai") == "{}")
        // DeepSeek 思考时温度不起作用：要提醒；关了思考就不用
        #expect(AIParameters.samplingNote("deepseek", effort: "low") != nil && AIParameters.samplingNote("deepseek", effort: "off") == nil)
    }

    @Test func savedPerProviderAndOldFilesStillLoad() throws {
        let old = Data(#"{"provider":"deepseek","confirms":true,"entries":{"deepseek":{"key":"k","model":"m","baseURL":"","vision":true}}}"#.utf8)
        var c = try JSONDecoder().decode(AIConfig.self, from: old)
        #expect(c.endpoint.parameters == AIParameters())
        c.entry.parameters = AIParameters(temperature: 0.2)
        c = try JSONDecoder().decode(AIConfig.self, from: JSONEncoder().encode(c))
        #expect(c.endpoint.parameters.temperature == 0.2 && c.endpoint.provider == "deepseek")
        c.provider = "openai"
        #expect(c.endpoint.parameters.temperature == nil)
    }
}
