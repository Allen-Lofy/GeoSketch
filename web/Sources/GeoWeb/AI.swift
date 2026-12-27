// AI 助手（只在 Windows 桌面版里打开）：画板工具在共用的 AssistantCanvas 里，这里是给网页的调用和设置页。
// 联网、对话、面板在 site/assistant.js
import AppKit
import SwiftUI
import GeoKernel

extension WebApp {
    /// Windows 版的 MCP 服务，和程序放在一起
    var mcpExe: String { nativeExe.lastIndex(of: "\\").map { nativeExe[...$0] + "geosketch-mcp.exe" } ?? nativeExe }

    /// 设置（密钥也在里面，和其他偏好一样存在本机，不随“导出设置”带走）
    var aiConfig: AIConfig {
        get { UserDefaults.standard.data(forKey: "aiConfig").flatMap { try? JSONDecoder().decode(AIConfig.self, from: $0) } ?? AIConfig() }
        set { UserDefaults.standard.set(try? JSONEncoder().encode(newValue), forKey: "aiConfig"); uiDirty = true }
    }

    /// 设置页里改的先放在草稿里，点“保存”才生效
    var aiDraft: WebAIDraft { settingsSession.extras.first as! WebAIDraft }

    /// 打开着的画板：二维或三维
    private var aiHost: any AssistantHost { if let space { return space }; return editor }

    var assistant: any AssistantBoard {
        let host = aiHost
        if let a = aiBoard, a.host === host { return a }
        let a = host.makeAssistantBoard()
        // 平面画板只列平面的模板，三维画板只列三维的
        let is3D = space != nil
        a.templates = .init(list: { [unowned self] in
            let list = self.templates.all.filter { $0.isSpace == is3D }
            return BuiltinTemplates.categories(with: list, space: is3D).compactMap { c in
                let names = list.filter { $0.category == c }.map(\.name)
                return names.isEmpty ? nil : c + "：" + names.joined(separator: "、")
            }.joined(separator: "\n")
        }, get: { [unowned self] name in
            let n = name.trimmingCharacters(in: .whitespaces)
            guard let t = self.templates.all.first(where: { $0.isSpace == is3D && $0.name == n }) else { return nil }
            // 三维的去掉第一行 scene(…)：助手只改一个场景
            let script = t.space.map { ConstructionScript.export(SpaceBoard(scenes: [$0])).components(separatedBy: "\n").dropFirst().joined(separator: "\n") } ?? ConstructionScript.export(t.objects)
            return "模板“\(t.name)”（\(t.category)）的构造脚本：\n```\n\(script)\n```"
        })
        a.onStep = { [unowned self] in self.aiSteps.append($0) }
        aiBoard = a
        return a
    }

    struct AIEndpointState: Codable {
        var baseURL, key, model, effort, provider, missing: String, vision: Bool
        /// 还没配好时 AI 面板里的引导
        var steps: [String], keyPage, note: String, needsKey: Bool, showReasoning: Bool
        /// 本机的 Ollama：上下文长度；别家为 0
        var ollama: Int
        /// 温度等参数，按三种接口各自的写法
        /// 思考强度在 Chat Completions 请求里的写法（JSON）
        var thinking: String
        var chatOptions, responsesOptions, ollamaOptions: [String: Double]
    }
    struct AIResult: Codable { var text: String, png: String?, failed: Bool, steps: [String] }

    func handleAI(_ r: Request) -> Encodable? {
        let a = assistant
        switch r.m {
        case "aiConfig":
            let c = r.f == true ? aiDraft.value : aiConfig, e = c.endpoint   // baseURL 以 / 结尾；f：设置页里检查，用还没保存的草稿
            return AIEndpointState(baseURL: e.url("x").map { String($0.absoluteString.dropLast(1)) } ?? "", key: e.key, model: e.model, effort: e.effort ?? "",
                                   provider: c.current.name, missing: c.missing ?? "", vision: c.entry.vision,
                                   steps: c.current.setupSteps, keyPage: c.current.keyPage ?? "", note: c.current.setupNote, needsKey: c.current.needsKey,
                                   showReasoning: c.showReasoning, ollama: c.provider == "ollama" ? Ollama.context : 0,
                                   thinking: (try? JSONSerialization.data(withJSONObject: AIEffort.body(e.effort, provider: e.provider, model: e.model))).map { String(decoding: $0, as: UTF8.self) } ?? "{}",
                                   chatOptions: e.parameters.options(.completions, provider: e.provider), responsesOptions: e.parameters.options(.responses, provider: e.provider),
                                   ollamaOptions: e.parameters.options(.ollama, provider: e.provider))
        case "aiTools": return type(of: a).tools(vision: aiConfig.entry.vision, templates: true).compactMap { try? JSONSerialization.data(withJSONObject: $0) }.map { String(decoding: $0, as: UTF8.self) }
        case "aiInstructions": return type(of: a).instructions(others: "list_templates、get_template 可以看模板库。", custom: aiConfig.customPrompt)
        case "aiBegin":
            a.style = aiConfig.style
            aiAfter = nil
            return a.begin(r.v ?? "")
        case "aiExec":
            let args = (try? JSONSerialization.jsonObject(with: Data((r.k ?? "{}").utf8))) as? [String: Any] ?? [:]
            let x = a.execute(r.v ?? "", args) ?? .init(text: "没有工具 \(r.v ?? "")", failed: true)
            defer { aiSteps = [] }
            canvasDirty = true; uiDirty = true
            return AIResult(text: x.text, png: x.png?.base64EncodedString(), failed: x.failed, steps: aiSteps)
        case "aiReview": return Maybe(a.review(vision: aiConfig.entry.vision).map { AIResult(text: $0.text, png: $0.png.base64EncodedString(), failed: false, steps: []) })
        case "aiEnd":
            let changed = a.end()
            if changed { aiAfter = aiHost.assistantState }
            canvasDirty = true; uiDirty = true
            return changed
        case "aiExamples": return type(of: aiHost).assistantExamples
        case "aiForget": a.forget(); return true
        case "aiCanUndo": return aiAfter != nil && aiAfter == aiHost.assistantState && undo.canUndo
        case "aiUndo":
            if aiAfter == aiHost.assistantState { undo.undo(); aiAfter = nil }
            canvasDirty = true; uiDirty = true
            return true
        case "aiModels":   // 取模型列表的结果：v 是 JSON 数组，或者出错的说明
            if let d = r.v, let list = try? JSONDecoder().decode([String].self, from: Data(d.utf8)) {
                aiModels = list
                aiNote = ("可以用，有 \(list.count) 个模型", false)
            } else { aiNote = (r.v ?? "出错了", true) }
            uiDirty = true
            return true
        case "aiOllama":   // 网页问到的结果：v 是 {"tags": …, "show": {模型名: …}}，空串表示没有在运行
            var found = Ollama.State.off
            if let d = r.v, let o = try? JSONSerialization.jsonObject(with: Data(d.utf8)) as? [String: Any],
               let tags = o["tags"].flatMap({ try? JSONSerialization.data(withJSONObject: $0) }), let models = Ollama.parseTags(tags) {
                let show = o["show"] as? [String: Any] ?? [:]
                found = .on(Ollama.sorted(models.map { m in
                    var m = m
                    if let s = show[m.name], let d = try? JSONSerialization.data(withJSONObject: s) { Ollama.apply(d, to: &m) }
                    return m
                }))
            }
            ollama = found
            aiDraft.value.adopt(found.models)
            uiDirty = true
            return true
        case "native": native = true; nativeExe = r.v ?? ""; uiDirty = true; return true
        case "platform": platform = r.v ?? platform; return true
        default: return nil
        }
    }

    /// 设置 → AI 助手
    func buildAISettings(_ p: Panel) {
        let c = aiDraft.value
        if c.missing != nil {   // 还没配好：顶上先放第一次用的步骤
            p.section("第一次用：按下面几步配好 \(c.current.name)")
            for (i, s) in c.current.setupSteps.enumerated() { p.caption("\(i + 1). \(s)") }
            if let page = c.current.keyPage { p.link(c.current.keyPageTitle, url: page, primary: true) }
            p.caption(c.current.setupNote)
        }
        p.section("")
        p.picker("服务商", AIProvider.all.map { $0.name + (c.entries[$0.id]?.key.isEmpty == false ? "（已填）" : "") },
                 AIProvider.all.firstIndex { $0.id == c.provider } ?? 0) { i in
            var n = self.aiDraft.value
            n.provider = AIProvider.all[i].id
            n.adopt(self.ollama.models)
            self.aiDraft.value = n
            self.aiModels = []; self.aiNote = nil
        }
        let local = c.provider == "ollama"
        if local {
            if ollama.bad { p.warn(ollama.text) } else { p.caption(ollama.text) }
            p.button("重新检测", disabled: ollama == .checking) { self.ollama = .checking; self.aiFind += 1; self.uiDirty = true }
        } else if ollama.models.contains(where: { $0.tools != false }) {
            p.caption("本机的 Ollama 在运行，有 \(ollama.models.count) 个模型，不用密钥。")
            p.button("改用 Ollama") { var n = self.aiDraft.value; n.provider = "ollama"; n.adopt(self.ollama.models); self.aiDraft.value = n }
        }
        if c.provider == "custom" { p.field("接口地址", c.entry.baseURL, placeholder: "https://…/v1") { v in var n = self.aiDraft.value; n.entry.baseURL = v; self.aiDraft.value = n } }
        if !local { p.secret("密钥", c.entry.key, placeholder: c.current.needsKey ? "API key" : "不需要就空着") { v in var n = self.aiDraft.value; n.entry.key = v; self.aiDraft.value = n } }
        if c.missing == nil, !(local && !ollama.models.isEmpty), let page = c.current.keyPage { p.link(c.current.keyPageTitle, url: page) }
        p.field("模型", c.entry.model, placeholder: "模型的名字") { v in var n = self.aiDraft.value; n.entry.model = v; self.aiDraft.value = n }
        let usable = ollama.models.filter { $0.tools != false }
        if local, !usable.isEmpty {
            p.picker("选择模型", ["—"] + usable.map { $0.name + ($0.note.isEmpty ? "" : "（\($0.note)）") }, (usable.firstIndex { $0.name == c.entry.model } ?? -1) + 1) { i in
                guard i > 0 else { return }
                var n = self.aiDraft.value; n.entry.model = usable[i - 1].name
                if let v = usable[i - 1].vision { n.entry.vision = v }
                self.aiDraft.value = n
            }
        } else if !aiModels.isEmpty {
            p.picker("选择模型", ["—"] + aiModels, (aiModels.firstIndex(of: c.entry.model) ?? -1) + 1) { i in
                guard i > 0 else { return }
                var n = self.aiDraft.value; n.entry.model = self.aiModels[i - 1]; self.aiDraft.value = n
            }
        }
        let efforts = AIEffort.choices(c.provider).map { ($0.title, $0.value) }
        p.picker("思考", efforts.map(\.0), efforts.firstIndex { $0.1 == (c.entry.effort ?? "") } ?? 0) { i in var n = self.aiDraft.value; n.entry.effort = efforts[i].1; self.aiDraft.value = n }
        p.toggle("在对话里显示思考过程", c.showReasoning) { v in var n = self.aiDraft.value; n.showReasoning = v; self.aiDraft.value = n }
        if !local { p.button("检查并取模型列表") { self.aiCheck += 1; self.aiNote = ("正在检查…", false) } }
        if !local, let n = aiNote { if n.1 { p.warn(n.0) } else { p.caption(n.0) } }
        p.toggle("这个模型能看图", c.entry.vision) { v in var n = self.aiDraft.value; n.entry.vision = v; self.aiDraft.value = n }
        p.caption("自定义可以填任何兼容 OpenAI 格式的接口。模型要支持工具调用才能作图；不能看图的模型请关掉上面的开关；接口不认“思考”这一项时选“服务商默认”。\n打开“在对话里显示思考过程”后，对话里会显示模型给出的思考过程（思维链）；有些服务商不提供。")
        p.section("模型参数")
        let params = c.entry.parameters ?? .init()
        for f in AIParameters.fields(c.provider) {
            p.field(f.title, params.text(f), placeholder: "默认") { t in
                var n = self.aiDraft.value, v = n.entry.parameters ?? .init()
                if v.set(f, t) { n.entry.parameters = v == AIParameters() ? nil : v; self.aiDraft.value = n }
            }
        }
        if let note = AIParameters.samplingNote(c.provider, effort: c.entry.effort) {
            if params.temperature != nil || params.topP != nil { p.warn(note) } else { p.caption(note) }
        }
        p.caption("空着就不发送，用服务商的默认值。" + AIParameters.fields(c.provider).map { $0.title + "：" + $0.help }.joined(separator: "；") + "。有的模型不让改温度，报错时清空这几项。")
        p.section("")
        p.picker("画图风格", FigureStyle.allCases.map(\.title), FigureStyle.allCases.firstIndex(of: c.style) ?? 0) { i in var n = self.aiDraft.value; n.style = FigureStyle.allCases[i]; self.aiDraft.value = n }
        p.caption("自动：习题配图用黑白，讲定理、概念用彩色（按含义配色，带标题和图例）。你说了颜色、线型的按你说的。\n密钥只存在这台电脑上，不会随“导出设置”带走。提问时，当前画板的内容、你加的图片会发给所选的服务商，按它的标准收费。")
        if !nativeExe.isEmpty {
            p.section("让别的 AI 用 GeoSketch（MCP）")
            p.caption("在 Claude、Cursor、Cherry Studio 这些支持 MCP 的程序里接上以后，可以让它批量画图、改 .geosketch 文件、整理模板。类型选 stdio（不是 HTTP）。把配置贴进它的 MCP 设置，再重新打开它。以后 GeoSketch 换了文件夹，要重新拷贝一次。")
            func quoted(_ s: String) -> String { (try? JSONEncoder().encode(s)).map { String(decoding: $0, as: UTF8.self).replacingOccurrences(of: "\\/", with: "/") } ?? "" }
            p.buttons([("拷贝配置", { self.copyText = "{\n  \"mcpServers\": {\n    \"geosketch\": { \"command\": \(quoted(self.mcpExe)), \"args\": [], \"type\": \"stdio\" }\n  }\n}\n"; self.editor.status.message = "MCP 配置已拷贝" }),
                       ("拷贝 Claude Code 命令", { self.copyText = "claude mcp add geosketch -s user -- \"\(self.mcpExe)\""; self.editor.status.message = "命令已拷贝，粘贴到终端里运行" })])
        }
        p.section("系统提示词")
        let custom = (c.customPrompt ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        p.area(custom.isEmpty ? AssistantCanvas.defaultPrompt : custom, lines: 14) { t in
            var n = self.aiDraft.value
            let v = t.trimmingCharacters(in: .whitespacesAndNewlines)
            n.customPrompt = v.isEmpty || v == AssistantCanvas.defaultPrompt ? nil : t
            self.aiDraft.value = n
        }
        p.buttons([("恢复默认", { var n = self.aiDraft.value; n.customPrompt = nil; self.aiDraft.value = n })], label: custom.isEmpty ? "现在用的是默认的" : "已经改过")
        p.caption("告诉 AI 怎么画、怎么回答（例如固定的配色、讲解的详细程度、用英文回答）。构造脚本的语法说明、工具的说明会自动加在后面，不用写；改坏了点“恢复默认”。")
    }
}

extension Panel {
    /// 密码框
    func secret(_ s: String, _ v: String, placeholder: String = "", _ f: @escaping (String) -> Void) {
        field(s, v, placeholder: placeholder, f)
        markLastSecret()
    }
}

/// 可能没有：没有时给网页 null（返回 nil 会被当成不认识的调用）
struct Maybe<T: Encodable>: Encodable {
    let v: T?
    init(_ v: T?) { self.v = v }
    func encode(to e: Encoder) throws { var c = e.singleValueContainer(); try c.encode(v) }
}

/// 网页 / Windows 版设置页 AI 助手那一页的草稿
@MainActor
final class WebAIDraft: ObservableObject, SettingsDraftPart {
    unowned let app: WebApp
    private var base = AIConfig()
    @Published var value = AIConfig() { didSet { app.uiDirty = true } }
    init(app: WebApp) { self.app = app; reload() }
    var dirty: Bool { value != base }
    var willChange: ObservableObjectPublisher { objectWillChange }
    func reload() { base = app.aiConfig; value = base }
    func save() { app.aiConfig = mergingChangedFields(base: base, edited: value, into: app.aiConfig) }
}
