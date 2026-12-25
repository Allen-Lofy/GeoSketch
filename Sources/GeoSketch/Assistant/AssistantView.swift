import AppKit
import SwiftUI
import AVKit
import UniformTypeIdentifiers
import GeoKernel

/// 右侧的 AI 面板
struct AssistantView<Host: AssistantHost>: View {
    @ObservedObject var editor: Host
    @ObservedObject var assistant: Assistant
    @ObservedObject private var store = AIConfigStore.shared
    @FocusState private var focused: Bool
    @State private var dropping = false

    var body: some View {
        VStack(spacing: 0) {
            if let missing = store.value.missing, assistant.items.isEmpty {
                setup(missing)
            } else if assistant.items.isEmpty {
                welcome
            } else {
                conversation
            }
            if let a = assistant.ask { confirm(a) }
            input
        }
        .onAppear { focused = true }
        .background(PasteImageMonitor { assistant.images.append($0) })
        .onDrop(of: [.image, .fileURL], isTargeted: $dropping) { drop($0) }
        .overlay { if dropping { RoundedRectangle(cornerRadius: 8).stroke(Color.accentColor, lineWidth: 2).padding(4).allowsHitTesting(false) } }
    }

    // MARK: 空白时

    private func setup(_ missing: String) -> some View {
        let p = store.value.current
        return VStack(spacing: 10) {
            Spacer()
            Image(systemName: "sparkles").font(.system(size: 26)).foregroundStyle(.secondary)
            Text("还没有填\(missing)").font(.headline)
            Text("AI 助手用你自己在服务商那里申请的密钥，按用量由服务商收费。现在选的是 \(p.name)：")
                .font(.callout).foregroundStyle(.secondary).multilineTextAlignment(.center)
            VStack(alignment: .leading, spacing: 5) {
                ForEach(Array(p.setupSteps.enumerated()), id: \.offset) { i, step in
                    HStack(alignment: .firstTextBaseline, spacing: 5) {
                        Text("\(i + 1).").monospacedDigit().foregroundStyle(.secondary)
                        Text(step.replacingOccurrences(of: "上面的", with: "设置里的").replacingOccurrences(of: "点下面的按钮", with: "点“获取密钥”"))
                    }
                }
            }
            .font(.callout)
            .padding(10)
            .background(RoundedRectangle(cornerRadius: 8).fill(Color.primary.opacity(0.05)))
            HStack {
                if let page = p.keyPage.flatMap(URL.init(string:)) {
                    Link(p.needsKey ? "获取密钥" : "下载 Ollama", destination: page).buttonStyle(.bordered)
                }
                Button("去设置…") { SettingsWindow.show(.assistant) }.buttonStyle(.borderedProminent)
            }
            Text(p.setupNote).font(.caption).foregroundStyle(.tertiary).multilineTextAlignment(.center)
            Spacer()
        }
        .padding(16)
        .frame(maxWidth: .infinity)
    }

    private var welcome: some View {
        VStack(alignment: .leading, spacing: 8) {
            Spacer()
            ForEach(Host.assistantExamples, id: \.self) { e in
                Button { assistant.draft = e; focused = true } label: {
                    Text(e).font(.callout).foregroundStyle(.secondary).multilineTextAlignment(.leading)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.horizontal, 10).padding(.vertical, 7)
                        .background(RoundedRectangle(cornerRadius: 8).fill(Color.primary.opacity(0.05)))
                }
                .buttonStyle(.plain)
            }
            Text("提问时会把当前画板发给 \(store.value.current.name)。").font(.caption).foregroundStyle(.tertiary).padding(.top, 2)
        }
        .padding(12)
    }

    // MARK: 对话

    private var conversation: some View {
        ScrollViewReader { proxy in
            ScrollView {
                VStack(alignment: .leading, spacing: 10) {
                    ForEach(assistant.items) { item in
                        if assistant.shows(item) {
                            ItemView(item: item).frame(maxWidth: .infinity, alignment: item.isUser ? .trailing : .leading)
                            if assistant.canUndo(item, editor), !assistant.busy {
                                Button("撤销这次修改") { assistant.undo(item, editor) }.buttonStyle(.link).font(.callout)
                            }
                        }
                    }
                    if assistant.busy {
                        HStack(spacing: 6) {
                            ProgressView().controlSize(.small)
                            Text(assistant.activity).font(.callout).foregroundStyle(.secondary)
                        }
                    }
                    Color.clear.frame(height: 1).id("end")
                }
                .padding(12)
            }
            .onChange(of: assistant.items.count) { _, _ in withAnimation { proxy.scrollTo("end", anchor: .bottom) } }
            .onChange(of: assistant.items.last?.length) { _, _ in proxy.scrollTo("end", anchor: .bottom) }
            .onAppear { proxy.scrollTo("end", anchor: .bottom) }
        }
    }

    private func confirm(_ a: Assistant.Ask) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("要\(a.title)，可以吗？").font(.callout.weight(.semibold))
            Text(a.detail).font(.caption).foregroundStyle(.secondary).lineLimit(8).textSelection(.enabled)
            HStack {
                Button("可以") { assistant.answer(true) }.buttonStyle(.borderedProminent)
                Button("不要") { assistant.answer(false) }
                Spacer()
                Button("这次对话都可以") { assistant.answer(true, always: true) }.buttonStyle(.link)
            }
            .controlSize(.small)
        }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.accentColor.opacity(0.1))
    }

    // MARK: 输入

    private var input: some View {
        VStack(alignment: .leading, spacing: 6) {
            if !assistant.images.isEmpty {
                HStack(spacing: 6) {
                    ForEach(Array(assistant.images.enumerated()), id: \.offset) { i, d in
                        Thumbnail(data: d, size: 44).overlay(alignment: .topTrailing) {
                            Button { assistant.images.remove(at: i) } label: { Image(systemName: "xmark.circle.fill") }
                                .buttonStyle(.plain).offset(x: 4, y: -4).help("去掉这张图")
                        }
                    }
                }
            }
            TextField("想画什么，或怎么改选中的对象", text: $assistant.draft, axis: .vertical)
                .textFieldStyle(.plain)
                .lineLimit(1...8)
                .focused($focused)
                .onSubmit(send)
            HStack(spacing: 10) {
                if store.value.entry.vision {
                    Button(action: pick) { Image(systemName: "photo") }.help("加一张图，比如题目的截图（也可以直接粘贴或拖进来）")
                }
                Text(selectionHint).font(.caption).foregroundStyle(.tertiary).lineLimit(1)
                Spacer(minLength: 0)
                if assistant.busy {
                    Button { assistant.stop() } label: { Image(systemName: "stop.circle.fill").font(.system(size: 17)) }.help("停止")
                } else {
                    Button(action: send) { Image(systemName: "arrow.up.circle.fill").font(.system(size: 17)) }
                        .foregroundStyle(canSend ? Color.accentColor : .secondary)
                        .disabled(!canSend)
                        .help("发送（回车）；⌥回车换行")
                }
            }
            .buttonStyle(.borderless)
        }
        .padding(9)
        .background(RoundedRectangle(cornerRadius: 10).fill(Color.primary.opacity(0.06)))
        .padding(10)
    }

    private var selectionHint: String {
        let names = editor.selectedNames
        return names.isEmpty ? "" : "选中 " + (names.count > 3 ? "\(names.count) 个对象" : names.joined(separator: "、"))
    }

    private var canSend: Bool {
        store.value.missing == nil && !(assistant.images.isEmpty && assistant.draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
    }

    private func send() {
        guard canSend, !assistant.busy else { return }
        assistant.send(editor)
        focused = true
    }

    private func pick() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.image]
        panel.allowsMultipleSelection = true
        guard panel.runModal() == .OK else { return }
        assistant.images += panel.urls.compactMap { try? Data(contentsOf: $0) }.compactMap { Clipboard.normalized($0)?.0 }
    }

    private func drop(_ providers: [NSItemProvider]) -> Bool {
        guard store.value.entry.vision else { return false }
        for p in providers {
            let type = p.hasItemConformingToTypeIdentifier(UTType.image.identifier) ? UTType.image : .fileURL
            p.loadDataRepresentation(forTypeIdentifier: type.identifier) { data, _ in
                guard let data else { return }
                let raw = type == .image ? data : URL(dataRepresentation: data, relativeTo: nil).flatMap { try? Data(contentsOf: $0) }
                Task { @MainActor in
                    if let d = raw.flatMap({ Clipboard.normalized($0)?.0 }) { assistant.images.append(d) }
                }
            }
        }
        return true
    }
}

private extension Assistant.Item {
    var isUser: Bool { if case .user = kind { return true }; return false }
    var length: Int {
        switch kind {
        case .user(let t, _), .reply(let t), .step(let t), .error(let t), .reasoning(let t), .reasoningNote(let t): return t.count
        case .video: return 0
        }
    }
}

private struct ItemView: View {
    let item: Assistant.Item

    var body: some View {
        switch item.kind {
        case .user(let t, let images):
            VStack(alignment: .trailing, spacing: 5) {
                ForEach(Array(images.enumerated()), id: \.offset) { _, d in Thumbnail(data: d, size: 120) }
                if !t.isEmpty {
                    MathText(t).textSelection(.enabled)
                        .padding(.horizontal, 10).padding(.vertical, 6)
                        .background(RoundedRectangle(cornerRadius: 10).fill(Color.accentColor.opacity(0.18)))
                }
            }
            .padding(.leading, 30)
        case .reply(let t):
            MathText(t, markdown: true).textSelection(.enabled)
                .contextMenu { Button("拷贝全文") { copy(t) } }
        case .step(let t):
            Label(t, systemImage: "checkmark").font(.caption).foregroundStyle(.secondary).lineLimit(3).help(t)
        case .error(let t):
            Label(t, systemImage: "exclamationmark.triangle").font(.callout).foregroundStyle(.red).textSelection(.enabled)
        case .video(let url):
            VideoBubble(url: url)
        case .reasoning(let t):
            ReasoningView(text: t)
        case .reasoningNote(let t):
            Label(t, systemImage: "info.circle").font(.caption).foregroundStyle(.secondary).textSelection(.enabled)
        }
    }

    /// 原文，公式保留 LaTeX 写法
    private func copy(_ s: String) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(s, forType: .string)
    }
}

/// 可以展开的思考过程
private struct ReasoningView: View {
    let text: String
    @State private var expanded = false

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Button {
                expanded.toggle()
            } label: {
                HStack(spacing: 4) {
                    Image(systemName: "chevron.right").rotationEffect(.degrees(expanded ? 90 : 0))
                    Text("思考过程").font(.caption.weight(.medium))
                }
                .foregroundStyle(.secondary)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            if expanded {
                MathText(text, size: 10, markdown: true, maxWidth: 270, dim: true).font(.caption).textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(8)
                    .background(RoundedRectangle(cornerRadius: 6).fill(Color.primary.opacity(0.04)))
            }
        }
    }
}

/// 对话里的视频：播放、存储、在访达里显示。
/// 不用 SwiftUI 的 VideoPlayer：命令行编译的 App 没有自动链接 AVKit，显示它会直接崩溃。这里直接用 AVPlayerView
private struct VideoBubble: View {
    let url: URL

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            PlayerView(url: url)
                .aspectRatio(aspect, contentMode: .fit)
                .frame(maxWidth: .infinity)
                .clipShape(RoundedRectangle(cornerRadius: 8))
            HStack {
                Button("存储视频…") { save() }
                Button("在访达中显示") { NSWorkspace.shared.activateFileViewerSelecting([url]) }
            }
            .controlSize(.small)
        }
    }

    private var aspect: CGFloat {
        guard let t = AVURLAsset(url: url).tracks(withMediaType: .video).first else { return 4 / 3 }
        let s = t.naturalSize
        return s.height > 0 ? s.width / s.height : 4 / 3
    }


    private func save() {
        let p = NSSavePanel()
        p.allowedContentTypes = [.mpeg4Movie]
        p.nameFieldStringValue = url.lastPathComponent
        p.canCreateDirectories = true
        guard p.runModal() == .OK, let dst = p.url else { return }
        try? FileManager.default.removeItem(at: dst)
        try? FileManager.default.copyItem(at: url, to: dst)
    }
}

/// 系统的播放器（带播放 / 暂停、进度条）
private struct PlayerView: NSViewRepresentable {
    let url: URL
    func makeNSView(context: Context) -> AVPlayerView {
        let v = AVPlayerView()
        v.controlsStyle = .inline
        v.player = AVPlayer(url: url)
        return v
    }
    func updateNSView(_ v: AVPlayerView, context: Context) {
        if (v.player?.currentItem?.asset as? AVURLAsset)?.url != url { v.player = AVPlayer(url: url) }
    }
    static func dismantleNSView(_ v: AVPlayerView, coordinator: ()) { v.player?.pause() }
}

private struct Thumbnail: View {
    let data: Data
    let size: CGFloat

    var body: some View {
        if let i = ImageCache.image(data) {
            Image(decorative: i, scale: 2).resizable().scaledToFit()
                .frame(maxWidth: size * 1.6, maxHeight: size)
                .background(.white)
                .clipShape(RoundedRectangle(cornerRadius: 6))
        }
    }
}

/// 面板的输入框有焦点时，⌘V 粘贴图片（输入框自己只认文字）
private struct PasteImageMonitor: NSViewRepresentable {
    let onImage: (Data) -> Void

    final class Anchor: NSView {
        var onImage: (Data) -> Void = { _ in }
        private var token: Any?

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            if let t = token { NSEvent.removeMonitor(t); token = nil }
            guard window != nil else { return }
            token = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] e in
                nonisolated(unsafe) let ev = e
                return MainActor.assumeIsolated { self?.handle(ev) ?? false } ? nil : e
            }
        }

        private func handle(_ e: NSEvent) -> Bool {
            guard let window, e.window === window, e.modifierFlags.intersection([.command, .option, .control, .shift]) == .command,
                  e.charactersIgnoringModifiers == "v", let field = window.firstResponder as? NSTextView,
                  // 焦点在这个面板里的输入框
                  bounds.contains(convert(field.convert(CGPoint(x: field.bounds.midX, y: field.bounds.midY), to: nil), from: nil)) else { return false }
            let pb = NSPasteboard.general
            guard AIConfigStore.shared.value.entry.vision, pb.string(forType: .string) == nil else { return false }
            let url = (pb.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL])?.first
            let raw = url.flatMap { try? Data(contentsOf: $0) } ?? pb.data(forType: .png) ?? pb.data(forType: .tiff)
            guard let d = raw.flatMap({ Clipboard.normalized($0)?.0 }) else { return false }
            onImage(d)
            return true
        }
    }

    func makeNSView(context: Context) -> Anchor { Anchor() }
    func updateNSView(_ v: Anchor, context: Context) { v.onImage = onImage }
}

// MARK: - 设置页

struct AssistantPane: View {
    /// 设置窗口里传进来的是草稿（点“保存”才生效）
    @ObservedObject var store: AIConfigStore = .shared
    @State private var models: [String] = []
    @State private var message: (text: String, bad: Bool)?
    @State private var loading = false
    /// 本机的 Ollama；打开这一页就看一次
    @State private var ollama = Ollama.State.checking
    private var isOllama: Bool { store.value.provider == "ollama" }

    private func detectOllama() async {
        ollama = .checking
        let found = await Ollama.detect()
        ollama = found
        store.value.adopt(found.models)
    }

    /// 选了别家时，提醒本机就有能用的
    @ViewBuilder private var ollamaHint: some View {
        if !isOllama, ollama.models.contains(where: { $0.tools != false }) {
            HStack {
                Text("本机的 Ollama 在运行，有 \(ollama.models.count) 个模型，不用密钥").font(.callout).foregroundStyle(.secondary)
                Spacer()
                Button("改用 Ollama") { store.value.provider = "ollama"; store.value.adopt(ollama.models) }
            }
        }
    }

    private var ollamaRow: some View {
        HStack {
            if ollama == .checking { ProgressView().controlSize(.small) }
            Text(ollama.text).font(.callout).foregroundStyle(ollama.bad ? .orange : .secondary).fixedSize(horizontal: false, vertical: true)
            Spacer()
            Button("重新检测") { Task { await detectOllama() } }.disabled(ollama == .checking)
        }
    }

    /// 还没配好时，设置页顶上的引导
    private var firstTime: some View {
        let p = store.value.current
        return Section {
            VStack(alignment: .leading, spacing: 6) {
                ForEach(Array(p.setupSteps.enumerated()), id: \.offset) { i, step in
                    HStack(alignment: .firstTextBaseline, spacing: 6) {
                        Text("\(i + 1).").monospacedDigit().foregroundStyle(.secondary)
                        Text(step).fixedSize(horizontal: false, vertical: true)
                    }
                }
                if let page = p.keyPage.flatMap(URL.init(string:)) {
                    Link(destination: page) { Label(p.keyPageTitle, systemImage: "arrow.up.right.square") }
                        .buttonStyle(.borderedProminent).padding(.top, 4)
                }
            }
            .padding(.vertical, 4)
        } header: {
            Text("第一次用：按下面几步配好 \(p.name)")
        } footer: {
            Text(p.setupNote).font(.caption).foregroundStyle(.secondary)
        }
    }

    var body: some View {
        Form {
            if store.value.missing != nil { firstTime }
            Section {
                Picker("服务商", selection: $store.value.provider) {
                    ForEach(AIProvider.all) { p in
                        Text(p.name + (store.value.entries[p.id]?.key.isEmpty == false ? "（已填）" : "")).tag(p.id)
                    }
                }
                ollamaHint
                if isOllama { ollamaRow }
                if store.value.provider == "custom" {
                    TextField("接口地址", text: $store.value.entry.baseURL, prompt: Text("https://…/v1"))
                }
                if !isOllama { SecureField("密钥", text: $store.value.entry.key, prompt: Text(store.value.current.needsKey ? "API key" : "不需要就空着")) }
                if store.value.missing == nil, !(isOllama && ollama.models.count > 0), let page = store.value.current.keyPage.flatMap(URL.init(string:)) {
                    Link(store.value.current.keyPageTitle, destination: page).font(.callout)
                }
                LabeledContent("模型") {
                    HStack {
                        TextField("", text: $store.value.entry.model, prompt: Text("模型的名字")).labelsHidden()
                        if isOllama, !ollama.models.isEmpty {
                            Menu("选择") {
                                ForEach(ollama.models, id: \.name) { m in
                                    Button(m.name + (m.note.isEmpty ? "" : "（\(m.note)）")) {
                                        store.value.entry.model = m.name
                                        if let v = m.vision { store.value.entry.vision = v }
                                    }
                                    .disabled(m.tools == false)
                                }
                            }
                            .fixedSize()
                        } else if !models.isEmpty {
                            Menu("选择") {
                                ForEach(models, id: \.self) { m in Button(m) { store.value.entry.model = m } }
                            }
                            .fixedSize()
                        }
                    }
                }
                Picker("思考", selection: Binding(get: { store.value.entry.effort ?? "" }, set: { store.value.entry.effort = $0 })) {
                    ForEach(AIEffort.choices(store.value.provider), id: \.value) { Text($0.title).tag($0.value) }
                }
                Toggle("在对话里显示思考过程", isOn: $store.value.showReasoning)
                if !isOllama { HStack {
                    Button("检查并取模型列表") { check() }.disabled(loading)
                    if loading { ProgressView().controlSize(.small) }
                    if let m = message { Text(m.text).font(.callout).foregroundStyle(m.bad ? .red : .secondary).textSelection(.enabled) }
                } }
                Toggle("这个模型能看图", isOn: $store.value.entry.vision)
            } footer: {
                Text("自定义可以填任何兼容 OpenAI 格式的接口。模型要支持工具调用才能作图；不能看图的模型请关掉上面的开关；接口不认“思考”这一项时选“服务商默认”。\n打开“在对话里显示思考过程”后，对话里会显示模型给出的思考过程（思维链）；有些服务商不提供。")
                    .font(.caption).foregroundStyle(.secondary)
            }
            Section {
                DisclosureGroup("模型参数") {
                    ForEach(AIParameters.fields(store.value.provider)) { f in
                        LabeledContent(f.title) {
                            LiveField(value: (store.value.entry.parameters ?? .init()).text(f), prompt: "默认") { t in
                                var p = store.value.entry.parameters ?? .init()
                                if p.set(f, t) { store.value.entry.parameters = p == AIParameters() ? nil : p }
                            }
                            .multilineTextAlignment(.trailing).id(store.value.provider + f.id)
                        }
                        .help(f.help)
                    }
                    if let note = AIParameters.samplingNote(store.value.provider, effort: store.value.entry.effort) {
                        let filled = store.value.entry.parameters.map { $0.temperature != nil || $0.topP != nil } ?? false
                        Label(note, systemImage: "exclamationmark.triangle").font(.caption).foregroundStyle(filled ? Color.orange : .secondary)
                    }
                    if store.value.entry.parameters != nil { Button("全部用默认值") { store.value.entry.parameters = nil } }
                    Text("空着就不发送，用服务商的默认值。有的模型（例如只会思考的模型）不让改温度，报错时清空这几项。").font(.caption).foregroundStyle(.secondary)
                }
            }
            Section {
                Picker("画图风格", selection: $store.value.style) {
                    ForEach(FigureStyle.allCases, id: \.self) { Text($0.title).tag($0) }
                }
                Toggle("改模板、设置和文件之前先问我", isOn: $store.value.confirms)
            } footer: {
                Text("自动：习题配图用黑白，讲定理、概念用彩色（按含义配色，带标题和图例）。你说了颜色、线型的按你说的。\n当前画板上的修改不问，一次提问的修改可以一步撤销。密钥只存在这台 Mac 上，不会随“导出设置”带走。提问时，当前画板的内容、你加的图片会发给所选的服务商，按它的标准收费。")
                    .font(.caption).foregroundStyle(.secondary)
            }
            Section {
                TextEditor(text: Binding(
                    get: {
                        let c = (store.value.customPrompt ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
                        return c.isEmpty ? AssistantCanvas.defaultPrompt : store.value.customPrompt!
                    },
                    set: { t in
                        let v = t.trimmingCharacters(in: .whitespacesAndNewlines)
                        store.value.customPrompt = v.isEmpty || v == AssistantCanvas.defaultPrompt ? nil : t
                    }))
                    .font(.system(.callout, design: .monospaced))
                    .frame(minHeight: 220)
                HStack {
                    Text(store.value.customPrompt == nil ? "现在用的是默认的" : "已经改过").font(.caption).foregroundStyle(.secondary)
                    Spacer()
                    Button("恢复默认") { store.value.customPrompt = nil }.disabled(store.value.customPrompt == nil)
                }
            } header: {
                Text("系统提示词")
            } footer: {
                Text("告诉 AI 怎么画、怎么回答（例如固定的配色、讲解的详细程度、用英文回答）。构造脚本的语法说明、工具的说明会自动加在后面，不用写；改坏了点“恢复默认”。")
                    .font(.caption).foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
        .task { await detectOllama() }
        .onChange(of: store.value.provider) { _, _ in models = []; message = nil; store.value.adopt(ollama.models) }
    }

    private func check() {
        let endpoint = store.value.endpoint, provider = store.value.provider
        loading = true
        message = nil
        Task {
            do {
                let list = try await AIClient.models(endpoint)
                guard provider == store.value.provider else { loading = false; return }
                models = list
                message = ("可以用，有 \(list.count) 个模型", false)
            } catch {
                message = (error.localizedDescription, true)
            }
            loading = false
        }
    }
}
