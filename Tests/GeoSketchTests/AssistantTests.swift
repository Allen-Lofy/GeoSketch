import AppKit
import Testing
import Foundation
import os
import GeoKernel
@testable import GeoSketch

@MainActor
@Suite struct AssistantTests {
    private func store() -> AIConfigStore {
        let s = AIConfigStore(url: FileManager.default.temporaryDirectory.appendingPathComponent("geosketch-ai-\(UUID().uuidString)/AI.json"))
        s.value.entry.key = "k"
        return s
    }

    private func editor(_ script: String = "") throws -> EditorModel {
        let e = EditorModel(document: SketchDocument(sketch: Sketch(objects: try ConstructionScript.parse(script))))
        e.viewSize = CGSize(width: 800, height: 600)
        e.undoManager = UndoManager()
        e.undoManager?.groupsByEvent = false
        return e
    }

    private static func call(_ name: String, _ args: String) -> [String: Any] {
        ["id": "c\(UUID())", "type": "function", "function": ["name": name, "arguments": args]]
    }

    private func wait(_ a: Assistant) async throws {
        // 界面测试排队用主线程，机器忙时要等得久一些
        for _ in 0..<12000 where a.busy { try await Task.sleep(nanoseconds: 5_000_000) }
        try #require(!a.busy)
    }

    /// 按顺序给出回答的假模型；记下收到的对话
    final class Fake {
        var replies: [AIClient.Reply]
        var seen: [[[String: Any]]] = []
        var tools: [String] = []
        init(_ r: [AIClient.Reply]) { replies = r }
        @MainActor func next(_ m: [[String: Any]], _ t: [[String: Any]]) -> AIClient.Reply {
            seen.append(m)
            tools = t.compactMap { ($0["function"] as? [String: Any])?["name"] as? String }
            return replies.isEmpty ? .init(text: "好") : replies.removeFirst()
        }
    }

    @Test func drawsAndUndoesAsOneStep() async throws {
        let f = Fake([.init(reasoning: "想一想", calls: [Self.call("canvas_edit", #"{"set":"A = point(0,0)\nB = point(4,0)"}"#)]),
                      .init(calls: [Self.call("canvas_edit", #"{"set":"s = segment(A, B)"}"#), Self.call("canvas_edit", #"{"set":"x = segment(A, Q)"}"#)]),
                      .init(text: "作了线段")])
        let e = try editor("P = point(1,1)")
        let undo = e.undoManager!
        undo.beginUndoGrouping()
        let a = Assistant(store: store(), mcp: nil) { m, t, _ in await f.next(m, t) }
        a.draft = "画一条线段"
        a.send(e)
        #expect(a.draft.isEmpty && a.busy)
        try await wait(a)
        undo.endUndoGrouping()
        #expect(e.sketch.objects.map(\.name) == ["P", "A", "B", "s"])
        // 每个调用都有结果，思考过程传了回去，错误告诉了模型
        let last = f.seen.last!
        let ids = last.compactMap { $0["tool_calls"] as? [[String: Any]] }.flatMap { $0 }.compactMap { $0["id"] as? String }
        #expect(ids == last.filter { $0["role"] as? String == "tool" }.compactMap { $0["tool_call_id"] as? String })
        #expect(last.contains { $0["reasoning_content"] as? String == "想一想" })
        #expect((last.last?["content"] as? String)?.hasPrefix("失败：") == true)
        #expect((last[1]["content"] as? String)?.contains("P = point(1, 1)") == true)
        let item = try #require(a.items.last)
        #expect(a.canUndo(item, e))
        a.undo(item, e)
        #expect(e.sketch.objects.map(\.name) == ["P"])
        #expect(!a.canUndo(item, e))
    }

    @Test func userEditInBetweenIsItsOwnUndoStep() throws {
        let e = try editor("A = point(0,0)")
        let u = e.undoManager!
        func step(_ body: () -> Void) { u.beginUndoGrouping(); body(); u.endUndoGrouping() }
        step { e.perform("AI", group: "g") { $0.objects += (try? ConstructionScript.parse("B = point(1,0)")) ?? [] } }
        step { e.perform("移动", { $0.objects[0].hidden = true }) }
        step { e.perform("AI", group: "g") { $0.objects += (try? ConstructionScript.parse("C = point(2,0)")) ?? [] } }
        u.undo(); #expect(e.sketch.objects.map(\.name) == ["A", "B"])
        u.undo(); #expect(!e.sketch.objects[0].hidden)
        u.undo(); #expect(e.sketch.objects.map(\.name) == ["A"])
        u.redo(); #expect(e.sketch.objects.map(\.name) == ["A", "B"])
    }

    @Test func failureKeepsConversationUsable() async throws {
        struct Boom: LocalizedError { var errorDescription: String? { "断了" } }
        let f = Fake([.init(text: "第二次")])
        var first = true
        let e = try editor("A = point(0,0)")
        let a = Assistant(store: store(), mcp: nil) { m, t, _ in
            if first { first = false; throw Boom() }
            return await f.next(m, t)
        }
        a.draft = "一"; a.send(e); try await wait(a)
        if case .error(let t)? = a.items.last?.kind { #expect(t == "断了") } else { Issue.record("应该显示错误") }
        a.draft = "二"; a.send(e); try await wait(a)
        let m = f.seen[0]
        #expect(m.filter { $0["role"] as? String == "user" }.count == 1)
        #expect((m.last?["content"] as? String)?.contains("A = point(0, 0)") == true)
    }

    @Test func switchingModelCarriesOnlyText() async throws {
        let f = Fake([.init(reasoning: "想", calls: [Self.call("canvas_edit", #"{"set":"A = point(0,0)"}"#)]), .init(text: "画了 A")])
        let st = store(), e = try editor()
        e.undoManager = nil
        let a = Assistant(store: st, mcp: nil) { m, t, _ in await f.next(m, t) }
        a.draft = "画点"; a.send(e); try await wait(a)
        st.value.provider = "openai"
        st.value.entry.model = "x"
        a.draft = "再画"; a.send(e); try await wait(a)
        let m = f.seen.last!
        #expect(m.count == 3 && m[1]["content"] as? String == "[之前的对话]\n用户：画点\n助手：画了 A")
        #expect((m[2]["content"] as? String)?.contains("A = point(0, 0)") == true)
    }

    @Test func showsReasoningOnlyWhenEnabled() async throws {
        let st = store(), e = try editor()
        st.value.showReasoning = true
        let f = Fake([.init(text: "好了", reasoning: "先想一想")])
        let a = Assistant(store: st, mcp: nil) { m, t, _ in await f.next(m, t) }
        a.draft = "画"; a.send(e); try await wait(a)
        let r = try #require(a.items.first { $0.isReasoning })
        if case .reasoning(let t) = r.kind { #expect(t == "先想一想") } else { Issue.record("应该是思考过程") }
        #expect(a.shows(r))
        st.value.showReasoning = false
        #expect(!a.shows(r))
        #expect(a.items.contains { $0.isReply && a.shows($0) })
        st.value.showReasoning = true
        #expect(a.shows(r))
    }

    @Test func streamsReasoningAndTextAsTheyArrive() async throws {
        let st = store()
        st.value.showReasoning = true
        let e = try editor()
        let a = Assistant(store: st, mcp: nil) { _, _, said in
            await said("", "先")
            await said("", "先想")
            await said("结", "先想")
            return .init(text: "结论", reasoning: "先想")
        }
        a.draft = "画"; a.send(e); try await wait(a)
        let reasoning = a.items.compactMap { item -> String? in
            if case .reasoning(let t) = item.kind { return t }
            return nil
        }
        let replies = a.items.compactMap { item -> String? in
            if case .reply(let t) = item.kind { return t }
            return nil
        }
        #expect(reasoning == ["先想"] && replies == ["结论"])
    }

    @Test func doesNotUseReasoningWhenOff() async throws {
        let e = try editor()
        let a = Assistant(store: store(), mcp: nil) { _, _, said in
            await said("", "先想一想")
            await said("想好了", "先想一想")
            return .init(text: "想好了", reasoning: "先想一想")
        }
        a.draft = "画"; a.send(e); try await wait(a)
        #expect(!a.items.contains { $0.isReasoning })
        #expect(a.items.contains { item in
            if case .reply(let t) = item.kind { return t == "想好了" }
            return false
        })
    }

    @Test func throttlesReasoningRefresh() async throws {
        let st = store()
        st.value.showReasoning = true
        let e = try editor()
        let a = Assistant(store: st, mcp: nil) { _, _, said in
            await said("", "一")
            await said("", "一二")
            await said("", "一二三")
            return .init(text: "好")
        }
        a.reasoningRefreshInterval = 1000   // 测试期间一定到不了
        a.draft = "画"; a.send(e); try await wait(a)
        let reasoning = a.items.compactMap { item -> String? in
            if case .reasoning(let t) = item.kind { return t }
            return nil
        }
        #expect(reasoning == ["一"])
        #expect(a.items.contains { item in
            if case .reply(let t) = item.kind { return t == "好" }
            return false
        })
    }

    @Test func notesWhenSummaryIsUnavailable() async throws {
        let st = store()
        st.value.showReasoning = true
        let e = try editor()
        let a = Assistant(store: st, mcp: nil) { _, _, _ in
            var r = AIClient.Reply(text: "好")
            r.summaryRejected = true
            return r
        }
        a.draft = "画"; a.send(e); try await wait(a)
        let note = try #require(a.items.first { item in
            if case .reasoningNote = item.kind { return true }
            return false
        })
        if case .reasoningNote(let t) = note.kind { #expect(t == "这个账号拿不到思考过程") } else { Issue.record("应该是提示") }
        st.value.showReasoning = false
        #expect(!a.shows(note))
    }

    @Test func stopping() async throws {
        let e = try editor()
        let a = Assistant(store: store(), mcp: nil) { _, _, _ in try await Task.sleep(nanoseconds: 30_000_000_000); return .init() }
        a.draft = "画"; a.send(e)
        try await Task.sleep(nanoseconds: 30_000_000)
        a.stop()
        try await wait(a)
        if case .step("已停止")? = a.items.last?.kind {} else { Issue.record("应该显示已停止") }
        a.clear()
        try await Task.sleep(nanoseconds: 30_000_000)
        #expect(a.items.isEmpty)
    }

    /// 连真正的 geosketch-mcp：列工具、只读的直接执行、要改东西的先问
    @Test func usesBundledMCP() async throws {
        let bin = Bundle(for: Fake.self).bundleURL.deletingLastPathComponent().appendingPathComponent("geosketch-mcp")
        guard FileManager.default.isExecutableFile(atPath: bin.path) else { return }
        let f = Fake([.init(calls: [Self.call("list_templates", "{}"), Self.call("validate_script", #"{"script":"A = point(0,0)"}"#)]),
                      .init(calls: [Self.call("update_settings", #"{"changes":{}}"#)]),
                      .init(text: "好")])
        let e = try editor()
        let a = Assistant(store: store(), mcp: bin) { m, t, _ in await f.next(m, t) }
        a.draft = "看看模板"; a.send(e)
        for _ in 0..<2000 where a.ask == nil && a.busy { try await Task.sleep(nanoseconds: 5_000_000) }
        #expect(a.ask?.title == "修改设置")
        a.answer(false)
        try await wait(a)
        #expect(f.tools.contains("canvas_edit") && f.tools.contains("get_template") && !f.tools.contains("script_reference"))
        let results = f.seen.last!.filter { $0["role"] as? String == "tool" }.compactMap { $0["content"] as? String }
        #expect(results.count == 3)
        #expect(results[0].contains("正方体") || results[0].contains("坐标系"))
        #expect(results[2].contains("不同意"))
    }

    /// 发图片：先认字、铺坐标格一起给模型；画完和原图对照
    @Test func readsPicturesAndComparesWithTheBoard() async throws {
        let bin = Bundle(for: Fake.self).bundleURL.deletingLastPathComponent().appendingPathComponent("geosketch-mcp")
        guard FileManager.default.isExecutableFile(atPath: bin.path) else { return }
        let page = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().appendingPathComponent("samples/scan-page.jpg")
        let f = Fake([.init(calls: [Self.call("canvas_edit", #"{"set":"A = point(3.5,6.2)\nB = point(0.9,0.85)\nC = point(9.1,0.85)\nc = segment(A,B)\na = segment(B,C)\nb = segment(C,A)"}"#)]),
                      .init(calls: [Self.call("canvas_compare", #"{"box":[33,10.2,66,26.6]}"#)]),
                      .init(text: "画好了")])
        let e = try editor(), st = store()
        st.value.entry.vision = true
        let a = Assistant(store: st, mcp: bin) { m, t, _ in await f.next(m, t) }
        a.draft = "照着第一张图画"
        a.images = [try Data(contentsOf: page)]
        e.undoManager!.beginUndoGrouping()
        a.send(e)
        try await wait(a)
        e.undoManager!.endUndoGrouping()
        #expect(f.tools.contains("canvas_compare"))
        // 第一条消息：原图、铺了格子的图、认出的文字；临时文件名不给模型看
        let parts = try #require(f.seen[0].last?["content"] as? [[String: Any]])
        #expect(parts.filter { $0["type"] as? String == "image_url" }.count == 2)
        let text = try #require(parts.first?["text"] as? String)
        #expect(text.contains("[读图结果]") && text.contains("box=[33, 10.2, 66, 26.6]") && text.contains("图片1 ") && !text.contains(".jpg") && !text.contains("compare_images"))
        let result = try #require(f.seen.last?.last { $0["role"] as? String == "tool" }?["content"] as? String)
        #expect(result.contains("没对上") && result.contains("原图有、你没画"))     // 还没画高和中线
        #expect(a.items.contains { if case .error = $0.kind { return true }; return false } == false)
    }

    // MARK: 讲义样式

    @Test func textbookStyle() throws {
        var s = Sketch(objects: try ConstructionScript.parse("""
        ax = axes()
        f = function("x^2", xMin=-2, xMax=2) [color=red]
        g = function("x", xMin=-1, xMax=2)
        S = solid(cuboid, width=4, depth=3, height=3)
        A = vertex(S, 0)
        B = vertex(S, 1)
        C = vertex(S, 2)
        A_1 = vertex(S, 4)
        B_1 = vertex(S, 5)
        C_1 = vertex(S, 6)
        底 = segment(A, C)
        前 = segment(A, B_1)
        体 = segment(A, C_1)
        顶 = segment(A_1, C_1)
        P = point(1, 1)
        """))
        let ids = Set(s.objects.map(\.id))
        TextbookStyle.apply(to: &s, created: ids)
        let axes = TextbookStyle.openAxes(s, ids)
        TextbookStyle.finish(&s, created: ids, axes: axes)
        let once = s
        TextbookStyle.finish(&s, created: ids, axes: axes)
        #expect(s == once)
        func o(_ n: String) -> GeoObject { s.objects.first { $0.name == n }! }
        #expect(o("f").style.color != .ink && o("g").style.color == .ink && o("P").style.color == .ink)
        #expect(o("底").style.dash == .dashed && o("体").style.dash == .dashed)
        #expect(o("前").style.dash == .solid && o("顶").style.dash == .solid)
        guard case .axes(let a) = o("ax").definition else { Issue.record("没有坐标轴"); return }
        #expect(!a.showGrid && a.showNumbers && a.xFinite && a.yFinite && a.xMin <= -2 && a.yMax >= 4)
        // 已有的对象不动
        var t = s
        TextbookStyle.apply(to: &t, created: [])
        TextbookStyle.finish(&t, created: [], axes: [])
        #expect(t == s)
    }

    @Test func mutesOnlyLoudColors() throws {
        for c in [RGBA.ink, .gray, .white, RGBA(0.71, 0.32, 0.29), RGBA(0.24, 0.42, 0.58)] { #expect(TextbookStyle.muted(c) == c) }
        let r = TextbookStyle.muted(RGBA(1, 0, 0, 0.5))
        #expect(r.r > r.g && r.g == r.b && r.r < 0.75 && r.g > 0.25 && r.a == 0.5)
        var s = Sketch(objects: try ConstructionScript.parse("A = point(0,0) [color=#ff0000]\nB = point(1,0)"))
        TextbookStyle.apply(to: &s, created: Set(s.objects.map(\.id)), rich: true)
        #expect(s.objects[0].style.color == TextbookStyle.muted(RGBA(1, 0, 0)) && s.objects[1].style.color == .ink)
    }

    @Test func configKeepsWorkingAcrossVersions() throws {
        let old = #"{"provider":"deepseek","confirms":true,"entries":{"deepseek":{"key":"k","model":"m","baseURL":"","vision":true}}}"#
        var c = try JSONDecoder().decode(AIConfig.self, from: Data(old.utf8))
        #expect(c.style == .auto && c.endpoint.key == "k" && c.missing == nil)
        #expect(!c.showReasoning)
        c.showReasoning = true
        let again = try JSONDecoder().decode(AIConfig.self, from: JSONEncoder().encode(c))
        #expect(again.showReasoning && again.endpoint.showReasoning)
    }

    // MARK: 接口的格式

    @Test func mergesDeltas() {
        var r = AIClient.Reply()
        for d: [String: Any] in [["reasoning_content": "想"], ["content": "好"],
                                 ["tool_calls": [["index": 0, "id": "a", "function": ["name": "x", "arguments": ""]]]],
                                 ["tool_calls": [["index": 0, "function": ["arguments": "{\"k\""]]]],
                                 ["tool_calls": [["index": 0, "id": "", "function": ["arguments": ":1}"]]]],
                                 ["tool_calls": [["index": 1, "id": "b", "function": ["name": "y", "arguments": "{}"], "extra_content": ["s": 1]]]]] { AIClient.merge(d, into: &r) }
        #expect(r.text == "好" && r.reasoning == "想" && r.calls.count == 2)
        #expect((r.calls[0]["function"] as? [String: Any])?["arguments"] as? String == "{\"k\":1}")
        #expect(r.calls[0]["id"] as? String == "a" && r.calls[1]["extra_content"] != nil)
        // 不给 index、一次给全的服务商
        var q = AIClient.Reply()
        AIClient.merge(["tool_calls": [["id": "a", "function": ["name": "x", "arguments": "{}"]], ["id": "b", "function": ["name": "y", "arguments": "{}"]]]], into: &q)
        #expect(q.calls.compactMap { $0["id"] as? String } == ["a", "b"])
    }

    /// 换接口：老接口报“要用 /v1/responses”时自动切过去，之后不再试老接口
    @Test func switchesToResponses() async throws {
        let c = URLSessionConfiguration.ephemeral
        c.protocolClasses = [FakeServer.self]
        let session = URLSession(configuration: c)
        let e = AIEndpoint(baseURL: "https://fake.invalid/v1", key: "k", model: "m", effort: "low", showReasoning: true)
        let tools = AssistantCanvas.tools(vision: true, templates: false)
        let r = try await AIClient.chat(e, messages: [["role": "user", "content": "画"]], tools: tools, session: session) { _, _ in }
        #expect(r.text == "好的" && r.calls.count == 1 && r.reasoning == "想一想")
        #expect((r.calls[0]["function"] as? [String: Any])?["name"] as? String == "canvas_edit")
        _ = try await AIClient.chat(e, messages: [["role": "user", "content": "画"], r.message, ["role": "tool", "tool_call_id": "c1", "content": "成了"]], tools: tools, session: session) { _, _ in }
        #expect(FakeServer.seen.map(\.path) == ["/v1/chat/completions", "/v1/responses", "/v1/responses"])
        let body = FakeServer.seen[2].body
        let types = (body["input"] as? [[String: Any]])?.map { $0["type"] as? String ?? $0["role"] as? String ?? "" }
        #expect(types == ["user", "reasoning", "message", "function_call", "function_call_output"])
        #expect((body["reasoning"] as? [String: Any])?["effort"] as? String == "low" && body["store"] as? Bool == false)
        #expect((body["reasoning"] as? [String: Any])?["summary"] as? String == "auto")
        #expect(((body["tools"] as? [[String: Any]])?.first)?["name"] as? String == "canvas_edit")
    }

    /// summary 被拒：去掉 summary 重试一次，之后不再带
    @Test func retriesWithoutSummaryWhenRejected() async throws {
        SummaryServer.bodies = []
        let c = URLSessionConfiguration.ephemeral
        c.protocolClasses = [SummaryServer.self]
        let session = URLSession(configuration: c)
        let e = AIEndpoint(baseURL: "https://summary-\(UUID().uuidString).invalid/v1", key: "k", model: "m", showReasoning: true)
        let r = try await ResponsesAPI.chat(e, messages: [["role": "user", "content": "画"]], tools: [], session: session) { _, _ in }
        #expect(r.text == "好" && r.summaryRejected)
        #expect(SummaryServer.bodies.count == 2)
        #expect((SummaryServer.bodies[0]["reasoning"] as? [String: Any])?["summary"] as? String == "auto")
        #expect((SummaryServer.bodies[1]["reasoning"] as? [String: Any])?["summary"] == nil)
        let again = try await ResponsesAPI.chat(e, messages: [["role": "user", "content": "画"]], tools: [], session: session) { _, _ in }
        #expect(again.text == "好" && again.summaryRejected)
        #expect(SummaryServer.bodies.count == 3)
        #expect((SummaryServer.bodies[2]["reasoning"] as? [String: Any])?["summary"] == nil)
        SummaryServer.bodies = []
        let off = AIEndpoint(baseURL: "https://off-\(UUID().uuidString).invalid/v1", key: "k", model: "m")
        let plain = try await ResponsesAPI.chat(off, messages: [["role": "user", "content": "画"]], tools: [], session: session) { _, _ in }
        #expect(plain.text == "好" && !plain.summaryRejected)
        #expect(SummaryServer.bodies.count == 1)
        #expect((SummaryServer.bodies[0]["reasoning"] as? [String: Any])?["summary"] == nil)
    }

    /// DeepSeek 的 Responses 接口直接流式给出思考过程
    @Test func readsReasoningTextFromResponses() async throws {
        let c = URLSessionConfiguration.ephemeral
        c.protocolClasses = [RawReasoningServer.self]
        let session = URLSession(configuration: c)
        let e = AIEndpoint(baseURL: "https://raw.invalid/v1", key: "k", model: "m")
        let seen = OSAllocatedUnfairLock(initialState: [String]())
        let r = try await ResponsesAPI.chat(e, messages: [["role": "user", "content": "画"]], tools: [], session: session) { _, reasoning in
            seen.withLock { $0.append(reasoning) }
        }
        #expect(r.text == "好" && r.reasoning == "想一想")
        #expect(seen.withLock { $0.last } == "想一想")
    }

    final class RawReasoningServer: URLProtocol {
        override class func canInit(with request: URLRequest) -> Bool { true }
        override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
        override func stopLoading() {}
        override func startLoading() {
            let text = """
            data: {"type":"response.reasoning_text.delta","delta":"想"}

            data: {"type":"response.reasoning_text.delta","delta":"一想"}

            data: {"type":"response.output_text.delta","delta":"好"}

            data: {"type":"response.completed","response":{"output":[{"type":"reasoning","id":"rs_1","content":[{"type":"reasoning_text","text":"想一想"}]},{"type":"message","role":"assistant","content":[{"type":"output_text","text":"好"}]}]}}

            """
            client?.urlProtocol(self, didReceive: HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!, cacheStoragePolicy: .notAllowed)
            client?.urlProtocol(self, didLoad: Data(text.utf8))
            client?.urlProtocolDidFinishLoading(self)
        }
    }

    final class SummaryServer: URLProtocol {
        nonisolated(unsafe) static var bodies: [[String: Any]] = []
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
            let body = (try? JSONSerialization.jsonObject(with: data) as? [String: Any]) ?? [:]
            Self.bodies.append(body)
            if (body["reasoning"] as? [String: Any])?["summary"] as? String == "auto" {
                let error = #"{"error":{"message":"Your organization must be verified to generate reasoning summaries.","type":"invalid_request_error","param":"reasoning.summary","code":"unsupported_value"}}"#
                client?.urlProtocol(self, didReceive: HTTPURLResponse(url: request.url!, statusCode: 400, httpVersion: nil, headerFields: nil)!, cacheStoragePolicy: .notAllowed)
                client?.urlProtocol(self, didLoad: Data(error.utf8))
            } else {
                let text = """
                data: {"type":"response.output_text.delta","delta":"好"}

                data: {"type":"response.completed","response":{"output":[{"type":"message","role":"assistant","content":[{"type":"output_text","text":"好"}]}]}}

                """
                client?.urlProtocol(self, didReceive: HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!, cacheStoragePolicy: .notAllowed)
                client?.urlProtocol(self, didLoad: Data(text.utf8))
            }
            client?.urlProtocolDidFinishLoading(self)
        }
    }

    final class FakeServer: URLProtocol {
        nonisolated(unsafe) static var seen: [(path: String, body: [String: Any])] = []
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
            Self.seen.append((request.url!.path, (try? JSONSerialization.jsonObject(with: data) as? [String: Any]) ?? [:]))
            let old = request.url!.path.hasSuffix("completions")
            let text = old ? #"{"error":{"message":"Function tools with reasoning_effort are not supported in /v1/chat/completions. To use function tools, use /v1/responses"}}"# : """
            data: {"type":"response.reasoning_summary_text.delta","delta":"想"}

            data: {"type":"response.reasoning_summary_text.delta","delta":"一想"}

            event: response.output_text.delta
            data: {"type":"response.output_text.delta","delta":"好"}

            data: {"type":"response.output_text.delta","delta":"的"}

            data: {"type":"response.completed","response":{"output":[{"type":"reasoning","id":"rs_1","encrypted_content":"x","summary":[{"type":"summary_text","text":"想一想"}]},{"type":"message","role":"assistant","content":[{"type":"output_text","text":"好的"}]},{"type":"function_call","call_id":"c1","name":"canvas_edit","arguments":"{}"}]}}

            """
            client?.urlProtocol(self, didReceive: HTTPURLResponse(url: request.url!, statusCode: old ? 400 : 200, httpVersion: nil, headerFields: nil)!, cacheStoragePolicy: .notAllowed)
            client?.urlProtocol(self, didLoad: Data(text.utf8))
            client?.urlProtocolDidFinishLoading(self)
        }
    }

    @Test func endpoints() {
        func u(_ b: String) -> String? { AIEndpoint(baseURL: b, key: "", model: "m").url("models")?.absoluteString }
        #expect(u("https://a.com/v1/") == "https://a.com/v1/models")
        #expect(u("https://a.com/v1/chat/completions") == "https://a.com/v1/models")
        #expect(u("") == nil && u("file:///etc") == nil && u("a.com") == nil)
        for p in AIProvider.all where p.id != "custom" { #expect(AIEndpoint(baseURL: p.baseURL, key: "", model: "").url("models") != nil) }
        #expect(Set(AIProvider.all.map(\.id)).count == AIProvider.all.count)
    }

    @Test func keyIsNotSentInTheClear() async {
        await #expect(throws: AIError.self) { try await AIClient.models(AIEndpoint(baseURL: "http://example.invalid/v1", key: "k", model: "m")) }
    }

    @Test func configFileIsPrivate() throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("geosketch-ai-\(UUID().uuidString)/AI.json")
        let s = AIConfigStore(url: url)
        #expect(s.value.missing == "密钥")
        s.value.entry.key = "secret"
        #expect(s.value.missing == nil)
        s.value.provider = "openai"
        #expect(s.value.entry.key.isEmpty && s.value.missing == "密钥")
        s.value.provider = "ollama"
        #expect(s.value.missing == "模型")
        let mode = try FileManager.default.attributesOfItem(atPath: url.path)[.posixPermissions] as? Int
        #expect(mode == 0o600)
        let again = AIConfigStore(url: url)
        #expect(again.value.provider == "ollama" && again.value.entries["deepseek"]?.key == "secret")
        // 设置的导出里没有密钥
        let data = try PreferencesFile.encode(settings: SettingsStore(defaults: scratchDefaults()), shortcuts: ShortcutStore(defaults: scratchDefaults()),
                                              workspaces: WorkspaceStore(defaults: scratchDefaults()))
        #expect(!String(decoding: data, as: UTF8.self).contains("secret"))
    }
}
