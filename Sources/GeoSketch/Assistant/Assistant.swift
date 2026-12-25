import AppKit
import GeoKernel

/// 每个窗口一个：和模型的对话，替它执行工具
@MainActor
final class Assistant: ObservableObject {
    struct Item: Identifiable {
        enum Kind {
            case user(String, images: [Data])
            case reply(String)
            /// 改了画板、调了工具
            case step(String)
            case error(String)
            /// 录好的动画（canvas_record）：对话里可以播放、保存
            case video(URL)
            /// 模型的思考过程（思维链）
            case reasoning(String)
            /// 拿不到思考过程时的说明
            case reasoningNote(String)
        }
        let id = UUID()
        var kind: Kind
        /// 这次提问改完之后的画板：画板还是这样时可以整体撤销
        var after: AssistantState?
        var isReply: Bool { if case .reply = kind { return true }; return false }
        var isReasoning: Bool {
            switch kind {
            case .reasoning, .reasoningNote: return true
            default: return false
            }
        }
    }

    /// 改模板、设置、文件之前的询问
    struct Ask {
        let title: String
        let detail: String
        let answer: CheckedContinuation<Bool, Never>
    }

    @Published private(set) var items: [Item] = []
    @Published private(set) var busy = false
    @Published private(set) var activity = ""
    @Published private(set) var ask: Ask?
    /// 这次提问已经说过“拿不到思考过程”
    private var reasoningNoticeShown = false
    /// 还没发出去的内容：切到别的页再回来还在
    @Published var draft = ""
    @Published var images: [Data] = []

    private var messages: [[String: Any]] = []
    private var lastEndpoint: AIEndpoint?
    /// 画板上的工具（和 Windows 版共用）
    private var canvas: (any AssistantBoard)?
    private var task: Task<Void, Never>?
    private var trusted = false
    private var mcp: MCPClient?
    private var mcpTools: [MCPClient.Tool] = []
    /// 用户发来的图片，存成临时文件：给 read_images、compare_images 用
    private var sent: [URL] = []

    typealias Chat = (_ messages: [[String: Any]], _ tools: [[String: Any]], _ onProgress: @escaping @Sendable (String, String) async -> Void) async throws -> AIClient.Reply
    private let store: AIConfigStore
    private let mcpURL: URL?
    /// 测试时换成假的模型
    private let chat: Chat?

    init(store: AIConfigStore? = nil, mcp: URL? = MCPClient.bundled, chat: Chat? = nil) {
        self.store = store ?? .shared
        mcpURL = mcp
        self.chat = chat
    }

    // MARK: - 对话

    func send(_ editor: any AssistantHost) {
        let text = draft.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !busy, !text.isEmpty || !images.isEmpty else { return }
        let pictures = images
        draft = ""
        images = []
        for i in items.indices { items[i].after = nil }
        reasoningNoticeShown = false
        items.append(Item(kind: .user(text, images: pictures)))
        busy = true
        activity = "正在思考…"
        task = Task { [weak self, weak editor] in
            guard let self, let editor else { return }
            await self.turn(text, pictures, editor)
            self.busy = false
            self.task = nil
        }
    }

    func stop() {
        answer(false)
        task?.cancel()
    }

    func clear() {
        let running = task
        stop()
        Task {
            await running?.value      // 等正在进行的这次停下来，免得它再写进新对话
            items = []
            messages = []
            sent.forEach { try? FileManager.default.removeItem(at: $0) }
            sent = []
            canvas?.forget()
            trusted = false
        }
    }

    func answer(_ ok: Bool, always: Bool = false) {
        if always { trusted = true }
        let a = ask
        ask = nil
        a?.answer.resume(returning: ok)
    }

    func canUndo(_ item: Item, _ editor: any AssistantHost) -> Bool { item.after != nil && item.after == editor.assistantState && editor.undoManager?.canUndo == true }

    /// 这条消息现在是否显示（思考过程可以关掉）
    func shows(_ item: Item) -> Bool { store.value.showReasoning || !item.isReasoning }

    func undo(_ item: Item, _ editor: any AssistantHost) {
        guard canUndo(item, editor) else { return }
        editor.undoManager?.undo()
    }

    private func canvas(for editor: any AssistantHost) -> any AssistantBoard {
        if let c = canvas, c.host === editor { return c }
        let c = editor.makeAssistantBoard()
        c.onStep = { [weak self] in self?.items.append(Item(kind: .step($0))) }
        canvas = c
        return c
    }

    /// 一次提问：来回调用工具，直到模型不再调用
    private func turn(_ text: String, _ pictures: [Data], _ editor: any AssistantHost) async {
        let config = store.value, endpoint = config.endpoint
        let call = chat ?? { try await AIClient.chat(endpoint, messages: $0, tools: $1, onProgress: $2) }
        let board = canvas(for: editor)
        board.style = config.style
        // 换了模型：各家的思考过程互不相认，之前的对话只带文字
        if let old = lastEndpoint, old.baseURL != endpoint.baseURL || old.model != endpoint.model, !messages.isEmpty {
            messages = [AssistantCanvas.user("[之前的对话]\n" + items.dropLast().compactMap {
                switch $0.kind {
                case .user(let t, _): return "用户：" + t
                case .reply(let t): return "助手：" + t
                case .step, .error, .video, .reasoning, .reasoningNote: return nil
                }
            }.joined(separator: "\n"), [])]
            board.forget()
        }
        lastEndpoint = endpoint
        await connect()
        let read = config.entry.vision ? await read(pictures) : nil
        let kind = type(of: board)
        let tools = kind.tools(vision: config.entry.vision, templates: false) + (sent.isEmpty || !config.entry.vision ? [] : [Self.compareTool]) + mcpTools.map { AssistantCanvas.function($0.name, $0.description, $0.schema) }
        messages.append(AssistantCanvas.user(board.begin(text) + (read.map { "\n\n" + $0.text } ?? ""), pictures + (read?.pngs ?? [])))
        do {
            for round in 0..<40 {
                if round == 39 { throw AIError(message: "步骤太多，先停下了。可以说“继续”") }
                try Task.checkCancellation()
                let reply = try await call([["role": "system", "content": kind.instructions(others: Self.others, custom: config.customPrompt)]] + messages, tools) { [weak self] t, r in
                    await self?.show(t, reasoning: r)
                }
                show(reply.text, reasoning: reply.reasoning, force: true)
                if reply.summaryRejected, store.value.showReasoning, !reasoningNoticeShown {
                    let note = Item(kind: .reasoningNote("这个账号拿不到思考过程"))
                    if let s = streaming, let i = items.firstIndex(where: { $0.id == s }) { items.insert(note, at: i) } else { items.append(note) }
                    reasoningNoticeShown = true
                }
                resetStreaming()
                messages.append(reply.message)
                if reply.calls.isEmpty {
                    // 画了不少东西却没看过：让它看一眼再交
                    guard let r = board.review(vision: config.entry.vision) else { break }
                    if items.last?.isReply == true { items.removeLast() }
                    activity = "正在检查…"
                    messages.append(AssistantCanvas.user(r.text, [r.png]))
                    continue
                }
                try await run(reply.calls, board)
                activity = activity == "正在检查…" ? activity : "正在思考…"
            }
        } catch is CancellationError {
            stopped()
        } catch {
            if Task.isCancelled { stopped() } else {
                resetStreaming()
                items.append(Item(kind: .error(error.localizedDescription)))
                // 没得到回答的这一问留在对话里没有意义，重发时会再带上
                if messages.last?["role"] as? String == "user" { messages.removeLast(); board.forget() }
            }
        }
        if board.end(), let i = items.lastIndex(where: { !$0.isReasoning }) { items[i].after = editor.assistantState }
    }

    private var streaming: UUID?
    private var reasoningStreaming: UUID?
    private var reasoningShown = ""
    private var reasoningUpdatedAt: TimeInterval = 0
    var reasoningRefreshInterval: TimeInterval = 0.1

    private func resetStreaming() {
        streaming = nil; reasoningStreaming = nil
        reasoningShown = ""; reasoningUpdatedAt = 0
    }

    private func show(_ text: String, reasoning: String = "", force: Bool = false) {
        guard busy else { return }
        if !reasoning.isEmpty, store.value.showReasoning, reasoning != reasoningShown {
            let now = ProcessInfo.processInfo.systemUptime
            if force || reasoningStreaming == nil || now - reasoningUpdatedAt >= reasoningRefreshInterval {
                if let i = items.firstIndex(where: { $0.id == reasoningStreaming }) {
                    items[i].kind = .reasoning(reasoning)
                } else {
                    let item = Item(kind: .reasoning(reasoning))
                    reasoningStreaming = item.id
                    items.append(item)
                }
                reasoningShown = reasoning
                reasoningUpdatedAt = now
            }
        }
        guard !text.isEmpty else { return }
        if let i = items.firstIndex(where: { $0.id == streaming }) { items[i].kind = .reply(text); return }
        let item = Item(kind: .reply(text))
        streaming = item.id
        items.append(item)
    }

    private func stopped() {
        resetStreaming()
        items.append(Item(kind: .step("已停止")))
        messages.append(["role": "assistant", "content": "（用户停止了这次回答）"])
    }

    /// 用户发来的图片：先认字、铺好坐标格，和原图一起给模型，省一个来回
    private func read(_ pictures: [Data]) async -> MCPClient.Result? {
        guard !pictures.isEmpty, let mcp, mcpTools.contains(where: { $0.name == "read_images" }) else { return nil }
        activity = "正在读图…"
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("GeoSketch 图片", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let first = sent.count
        for d in pictures {
            let u = dir.appendingPathComponent("图片\(sent.count + 1)-\(UUID().uuidString.prefix(6)).\(d.starts(with: [0xFF, 0xD8]) ? "jpg" : "png")")
            guard (try? d.write(to: u)) != nil else { return nil }
            sent.append(u)
        }
        defer { activity = "正在思考…" }
        guard var r = try? await mcp.run("read_images", ["images": sent[first...].map { ["path": $0.path] }]), !r.failed else { return nil }
        for (i, u) in sent.enumerated() { r.text = r.text.replacingOccurrences(of: u.lastPathComponent, with: "图片\(i + 1)") }
        r.text = "[读图结果] " + (r.pngs.isEmpty ? "" : "原图后面附了铺好坐标格的一份。要照着画时：空画板上直接用格子的坐标，画完用 canvas_compare 和原图对照；只是问问题就不用管它。\n")
            + r.text.replacingOccurrences(of: "compare_images", with: "canvas_compare")
        return r
    }

    private static let compareTool = AssistantCanvas.function("canvas_compare", "把当前画板和用户发来的图片叠在一起比：返回 原图 | 画板 | 重叠（红的是原图有你没画的，蓝的是你多画的），并说出差在哪个坐标附近。照着图片画完后用它检查。", [
        "type": "object", "properties": ["image": ["type": "number", "description": "第几张图片，默认最后一张"],
                                         "box": ["type": "array", "items": ["type": "number"], "description": "图片里有几张图时，读图结果里给的 box"]] as [String: Any], "required": [String]()])

    private func compare(_ args: [String: Any], _ board: any AssistantBoard) async throws -> MCPClient.Result {
        let n = Int(limited: HelperTool.number(args["image"]) ?? Double(sent.count), 1e6)
        guard let mcp, sent.indices.contains(n - 1) else { return .init(text: "没有第 \(n) 张图片", failed: true) }
        activity = "正在对照…"
        var pair: [String: Any] = ["image": sent[n - 1].path, "script": board.script]
        if let b = args["box"] { pair["box"] = b }
        var r = try await mcp.run("compare_images", ["pairs": [pair]])
        r.text = r.text.replacingOccurrences(of: sent[n - 1].lastPathComponent, with: "图片\(n)")
        board.looked()
        return r
    }

    /// 连不上 MCP 时仍然可以操作画板
    private func connect() async {
        guard mcpTools.isEmpty, let mcpURL else { return }
        let c = mcp ?? MCPClient(executable: mcpURL)
        mcp = c
        // 语法说明已经在系统提示里
        mcpTools = ((try? await c.tools()) ?? []).filter { $0.name != "script_reference" }
    }

    // MARK: - 工具

    private func run(_ calls: [[String: Any]], _ board: any AssistantBoard) async throws {
        var pictures: [Data] = []
        for (i, c) in calls.enumerated() {
            let f = c["function"] as? [String: Any], name = f?["name"] as? String ?? ""
            var out: MCPClient.Result
            if Task.isCancelled {
                out = .init(text: "用户停止了", failed: true)
            } else if let args = Self.arguments(f?["arguments"] as? String ?? "") {
                do { out = try await execute(name, args, board) }
                catch { out = .init(text: error.localizedDescription, failed: true) }
            } else {
                out = .init(text: "参数不是正确的 JSON", failed: true)
            }
            // 每个调用都要有结果，否则后面的对话服务商不认
            messages.append(["role": "tool", "tool_call_id": calls[i]["id"] as? String ?? "", "content": (out.failed ? "失败：" : "") + out.text])
            if store.value.entry.vision { pictures += out.pngs }
        }
        // 图片放在用户消息里：工具消息带图只有部分服务商支持
        if !pictures.isEmpty { messages.append(AssistantCanvas.user("[工具返回的图]", pictures)) }
        try Task.checkCancellation()
    }

    private static func arguments(_ s: String) -> [String: Any]? {
        let t = s.trimmingCharacters(in: .whitespacesAndNewlines)
        return t.isEmpty ? [:] : try? JSONSerialization.jsonObject(with: Data(t.utf8)) as? [String: Any]
    }

    private func execute(_ name: String, _ args: [String: Any], _ board: any AssistantBoard) async throws -> MCPClient.Result {
        if name == "canvas_edit" {
            activity = "正在作图…"
            while NSEvent.pressedMouseButtons != 0 { try await Task.sleep(nanoseconds: 50_000_000) }   // 正在拖动时不插手
        } else if name == "canvas_look" { activity = "正在看图…" } else if name == "canvas_motion" { activity = "正在设置动画…" }
        if name == "canvas_compare" { return try await compare(args, board) }
        if name == "canvas_record" { return try await record(args, board.host) }
        if let r = board.execute(name, args) { return .init(text: r.text, png: r.png, failed: r.failed) }
        guard let mcp, let t = mcpTools.first(where: { $0.name == name }) else { throw AIError(message: "没有工具 \(name)") }
        if !t.readOnly {
            guard await allowed(t, args) else { return .init(text: "用户不同意执行这一步。不要换个方式重试，问用户想怎么做", failed: true) }
        }
        activity = t.title + "…"
        let r = try await mcp.run(name, args)
        if !t.readOnly { items.append(Item(kind: .step(t.title + (r.failed ? "：没有成功" : "")))) }
        return r
    }

    /// 录动画：从时间轴的开头录，存到临时文件夹，对话里显示视频；能看图的模型另外拿到几帧截图
    private func record(_ args: [String: Any], _ host: any AssistantHost) async throws -> MCPClient.Result {
        activity = "正在录视频…"
        var o = AnimationRecorder.Options()
        o.seconds = HelperTool.number(args["seconds"])
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("GeoSketch 动画", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let url = dir.appendingPathComponent("动画 \(items.filter { if case .video = $0.kind { return true }; return false }.count + 1).mp4")
        let r: (frames: Int, seconds: Double, pixels: CGSize), names: [String], frames: () -> Data?
        if let e = host as? SpaceEditorModel {
            guard !e.tracks.isEmpty else { return .init(text: "还没有会动的东西，先用 canvas_motion 设置（例如让“视角”转一圈）", failed: true) }
            let clip = SpaceClip(e)
            r = try await AnimationRecorder.record(clip, to: url, options: o)
            names = e.tracks.map(e.trackName)
            frames = { AnimationRecorder.frameSheet(clip, seconds: r.seconds) }
        } else if let e = host as? EditorModel {
            let s = e.timelineOrigin != nil ? e.sketchAtTimelineStart : e.sketch
            o.traced = e.traced
            let size = e.viewSize.width > 10 ? e.viewSize : CGSize(width: 800, height: 560), options = o
            r = try await AnimationRecorder.record(s, size: size, to: url, options: o)
            names = s.objects.filter { (o.objects ?? AnimationPlayback.defaultObjects(s)).contains($0.id) }.map(\.name)
            frames = { AnimationRecorder.frameSheet(s, size: size, options: options, seconds: r.seconds) }
        } else { return .init(text: "这个画板不能录", failed: true) }
        items.append(Item(kind: .video(url)))
        return .init(text: "已录好：\(String(format: "%.1f", r.seconds)) 秒，\(Int(r.pixels.width))×\(Int(r.pixels.height))，动的是 \(names.joined(separator: "、"))。视频已经显示在对话里，用户可以播放和保存，不用再说文件在哪。" + (store.value.entry.vision ? "下一条消息是开头、1/3、2/3、结尾四帧，看一下动得对不对。" : ""),
                     png: store.value.entry.vision ? frames() : nil)
    }

    private func allowed(_ t: MCPClient.Tool, _ args: [String: Any]) async -> Bool {
        if trusted || !store.value.confirms { return true }
        let detail = args.sorted { $0.key < $1.key }.map { k, v in
            let d = (try? JSONSerialization.data(withJSONObject: v, options: [.fragmentsAllowed, .withoutEscapingSlashes])).flatMap { String(data: $0, encoding: .utf8) }
            return "\(k)：\(String(((v as? String) ?? d ?? "").prefix(160)))"
        }.joined(separator: "\n")
        activity = "等你确认"
        return await withCheckedContinuation { ask = Ask(title: t.title, detail: detail, answer: $0) }
    }

    /// 画板以外的工具（MCP）怎么用
    private static let others = "其余工具用来看和改模板库、.geosketch 文件、设置、工作区，用户要求时才用；不要用它们去改当前画板对应的文件。用户要一次出很多张图、存成文件时，用一次 draw_figures 全部画完，不要一张张画在画板上；要把文件夹里的图片、PDF 重画出来时，用 read_images、compare_images，再用 draw_figures 导出。"
}
