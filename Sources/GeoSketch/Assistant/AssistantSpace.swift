import Foundation
import GeoKernel

/// AI 在三维画板上的工具，和平面的 AssistantCanvas 对应。一次提问只改开始时的那个场景
@MainActor
final class AssistantSpace: AssistantBoard {
    typealias Result = AssistantCanvas.Result
    let editor: SpaceEditorModel
    var host: any AssistantHost { editor }
    var style: FigureStyle = .auto
    var templates: AssistantCanvas.Templates?
    var onStep: (String) -> Void = { _ in }

    private var lastScript: String?
    private struct Job {
        let group: String
        let start: SpaceScene
        var looked = false
    }
    private var job: Job?

    init(_ editor: SpaceEditorModel) { self.editor = editor }

    func forget() { lastScript = nil }
    func looked() { job?.looked = true }

    /// 这次提问要改的场景；用户中途删掉了就是当前的
    private var scene: SpaceScene {
        let b = editor.board
        return b.scenes.first { $0.id == job?.start.id } ?? b.scenes[b.current]
    }
    var script: String { ConstructionScript.export(SpaceBoard(scenes: [scene])) }

    // MARK: 一次提问

    func begin(_ question: String) -> String {
        let b = editor.board
        job = Job(group: "assistant" + UUID().uuidString, start: b.scenes[b.current])
        return context() + (style == .auto ? "" : "\n画图风格：" + (style == .rich ? "rich" : "plain"))
            + "\n\n[提问]\n" + (question.isEmpty ? "看图" : question)
    }

    @discardableResult
    func end() -> Bool {
        guard let j = job else { return false }
        defer { job = nil }
        let s = scene
        guard s.id == j.start.id, s.objects != j.start.objects || s.motion != j.start.motion else { return false }
        if s.objects != j.start.objects { reveal() }
        return true
    }

    func review(vision: Bool) -> (text: String, png: Data)? {
        guard vision, let j = job, !j.looked else { return nil }
        let made = scene.objects.filter { o in !j.start.objects.contains { $0.id == o.id } }.count
        guard made >= 8, let png = picture() else { return nil }
        job?.looked = true
        return (Self.review + problems(), png)
    }

    /// 脚本分成两部分：视角和坐标轴、对象。转一下视角不用把对象再发一遍
    private func parts() -> (view: String, objects: String) {
        let lines = script.components(separatedBy: "\n").dropFirst()      // 第一行是 scene(…)，只改一个场景，不给模型
        let head = lines.prefix { $0.hasPrefix("view(") || $0.hasPrefix("axes3(") }
        return (head.joined(separator: "\n"), lines.dropFirst(head.count).joined(separator: "\n"))
    }

    private func context() -> String {
        let (view, objects) = parts(), b = editor.board
        var out = "[当前画板] 三维，场景“\(scene.name)”" + (b.scenes.count > 1 ? "（共 \(b.scenes.count) 个场景，只能改这一个）" : "") + "\n"
        if objects == lastScript { out += "对象和你上次看到的一样" }
        else { out += objects.isEmpty ? "空的" : "```\n\(objects)\n```" }
        lastScript = objects
        out += "\n视角和坐标轴：" + view.replacingOccurrences(of: "\n", with: "；")
        let chosen = editor.selectedNames
        return out + "\n选中：" + (chosen.isEmpty ? "无" : chosen.joined(separator: "、"))
    }

    /// 原来是空的：放在正中，大小合适；不是空的：画到外面时才缩放。角度都不变
    private func reveal() {
        let e = editor
        guard let j = job, e.scene.id == j.start.id, e.viewSize.width > 10 else { return }
        let fresh = j.start.objects.isEmpty, old = e.view
        if fresh { e.zoomToFit() } else { e.zoomToFitIfOffscreen() }
        guard e.view != old else { return }
        var v = e.view
        v.scale *= 0.85
        if fresh { v.scale = min(v.scale, SpaceEditorModel.baseScale * 1.5) }
        e.setView(v)
    }

    // MARK: 工具

    func execute(_ name: String, _ args: [String: Any]) -> Result? {
        let e = editor
        switch name {
        case "canvas_edit":
            do { return try edit(args) } catch { return Result(text: "\(error)", failed: true) }
        case "canvas_motion":
            do { return try motion(args) } catch { return Result(text: "\(error)", failed: true) }
        case "canvas_read":
            let (view, objects) = parts()
            lastScript = objects
            return Result(text: view + "\n" + (objects.isEmpty ? "# 还没有对象" : objects))
        case "canvas_look":
            job?.looked = true
            guard let png = picture() else { return Result(text: "画板是空的", failed: true) }
            return Result(text: "图在下一条消息里" + problems(), png: png)
        case "canvas_measure":
            let list = args["expressions"] as? [String] ?? []
            return Result(text: list.isEmpty ? SpaceEdit.report(scene) : SpaceEdit.measure(scene, expressions: list))
        case "canvas_select":
            let names = args["names"] as? [String] ?? []
            let ids = names.compactMap { n in e.scene.objects.first { $0.name == n }?.id }
            guard ids.count == names.count else { return Result(text: "有的名字不存在", failed: true) }
            e.tool = .select
            e.selection = Set(ids)
            return Result(text: "已选中")
        default:
            return AssistantCanvas.template(name, args, templates)
        }
    }

    /// 要改的场景还在不在
    private func target() throws -> SpaceScene {
        let s = scene
        if let j = job, s.id != j.start.id { throw EditError("用户把这个场景删掉了，先停下，问用户想画在哪") }
        return s
    }

    private func edit(_ args: [String: Any]) throws -> Result {
        let rename = (args["rename"] as? [[String: Any]] ?? []).compactMap { r in
            (r["from"] as? String).flatMap { a in (r["to"] as? String).map { (from: a, to: $0) } }
        }
        var s = try target()
        let changes = try SpaceEdit.apply(remove: args["remove"] as? [String] ?? [], cascade: args["cascade"] as? Bool ?? false,
                                          rename: rename, script: args["set"] as? String ?? "", to: &s)
        guard !changes.isEmpty else { return Result(text: "没有变化") }
        editor.perform("AI 作图", group: job?.group ?? "assistant", scene: s)
        if job?.start.objects.isEmpty == true { reveal() }
        onStep(changes.text)
        lastScript = nil
        return Result(text: changes.text + problems())
    }

    private func motion(_ args: [String: Any]) throws -> Result {
        var s = try target()
        let text = try SpaceEdit.setMotion(&s, args["objects"] as? [[String: Any]] ?? [])
        guard !text.isEmpty else { return Result(text: "objects 是空的", failed: true) }
        editor.perform("AI 设置动画", group: job?.group ?? "assistant", scene: s)
        if !s.motion.isEmpty { editor.showMotion = true }
        onStep(text)
        return Result(text: text + (s.motion.isEmpty ? "" : "\n运动控制台已经打开，用户点播放就能看"))
    }

    private func problems() -> String {
        let bad = SpaceEdit.undefined(scene)
        return bad.isEmpty ? "" : "\n这些对象现在作不出来：" + bad.joined(separator: "、")
    }

    /// 用户看到的样子，裁到图形的范围
    private func picture() -> Data? {
        reveal()
        guard editor.scene.objects.contains(where: { !$0.hidden }) else { return nil }
        #if os(macOS)
        return SpaceExporter.pngData(editor, scale: 1.5, opaque: true)
        #elseif os(iOS)
        return nil      // iPad 版还没有 AI 助手
        #else
        return SpaceWebExporter.pngData(editor, scale: 1.5, opaque: true)
        #endif
    }

    // MARK: 发给模型的内容

    static func tools(vision: Bool, templates: Bool) -> [[String: Any]] {
        let tool = AssistantCanvas.tool
        let list: [String: Any] = ["type": "array", "items": ["type": "string"]]
        var out = [
            tool("canvas_edit", "修改用户当前打开的三维画板（当前场景）。依次：remove 删除 → rename 改名 → set 执行构造脚本（已有的名字是重新定义，没写的样式和标签保持原样；新名字是新增；view(…)、axes3(…) 改视角和坐标轴，只改写到的几项）。有一步不成立就什么都不改。", [
                "set": ["type": "string", "description": "三维的构造脚本，一行一个对象，不写 scene(…)"],
                "remove": list,
                "cascade": ["type": "boolean", "description": "连依赖它们的对象一起删，默认 false（有依赖时报错）"],
                "rename": ["type": "array", "items": ["type": "object", "properties": ["from": ["type": "string"], "to": ["type": "string"]], "required": ["from", "to"]]],
            ], []),
            tool("canvas_read", "当前场景的构造脚本。", [:], []),
            tool("canvas_measure", "量当前场景里的长度、角度、面积、体积、坐标，能认出精确值。不给 expressions 时列出主要的量。", [
                "expressions": list.merging(["description": "例如 [\"dist(A,B)\", \"angle3(p,q)\", \"volume(c)\", \"area(s)\"]"]) { a, _ in a },
            ], []),
            tool("canvas_select", "选中当前场景里的对象。", ["names": list], []),
            tool("canvas_motion", "设置运动：能动的是滑块、线上和棱上的点、空间曲线上的点、展开图，名字写“视角”就是让视角转动。没写的设置保持原样。", [
                "objects": ["type": "array", "items": ["type": "object", "properties": [
                    "name": ["type": "string", "description": "对象名字，或“视角”"],
                    "seconds": ["type": "number", "description": "走一趟（视角是转一趟）几秒，默认 4，视角 8"],
                    "degrees": ["type": "number", "description": "只用于“视角”：转多少度，负数反着转，默认 360"],
                    "direction": ["type": "string", "enum": ["bounce", "forward", "backward"], "description": "往返 / 正向循环 / 反向循环"],
                    "once": ["type": "boolean", "description": "只播放一次"],
                    "remove": ["type": "boolean", "description": "不再动"],
                ] as [String: Any], "required": ["name"]] as [String: Any]],
            ], ["objects"]),
            tool("canvas_record", "把当前场景的动画录成 MP4 视频，在对话里给用户看，用户可以播放、保存。先用 canvas_motion 设好要动的东西。默认录“播放一遍”。", [
                "seconds": ["type": "number", "description": "时长（秒）；不给为播放一遍"],
            ], []),
        ]
        if vision { out.append(tool("canvas_look", "看当前场景的图。画完用它检查视角、标签和虚实线。", [:], [])) }
        return out + (templates ? AssistantCanvas.templateTools : [])
    }

    static func instructions(others: String, custom: String? = nil) -> String {
        let reference = "\n\n下面是三维构造脚本的完整说明（属性里的 anim 开头几项在三维里不用，改用 canvas_motion）。\n\n" + (ConstructionScript.reference(topics: ["3d"]) ?? "")
        let mine = custom?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        guard !mine.isEmpty else { return guide.replacingOccurrences(of: "{others}", with: others) + reference }
        return mine + "\n\n[工具]\n现在打开的是三维画板，只能用三维的构造（point3、cube、segment3…），上面讲平面构造的地方不适用。用户说的“图”“画板”都是指它，用 canvas_ 开头的工具操作。" + others
            + "\n" + FigureGuide.space + reference
    }

    static let review = """
    [自动检查] 这是画出来的样子。像挑剔的教材编辑那样看一遍：有没有画错或漏掉题目要的东西；视角好不好，有没有点或棱重叠、要看的面被挡住或压成一条线；标签有没有压住线、点或彼此；直角标记、角度有没有。有问题就用 canvas_edit 只改那几处（换视角、挪标签、改样式），不要删掉重画；没问题就不要动。最后用一两句话回答用户原来的提问，不要提这次检查。
    """

    private static let guide = #"""
    你是 GeoSketch（几何画板）里的助手。用户现在打开的是三维画板，你替用户在上面作图、改图、测量，也回答和图有关的问题。

    - 用户说的“图”“画板”都是指当前打开的三维画板，用 canvas_ 开头的工具操作。{others}
    - 要画图就直接用 canvas_edit 画出来，不要把脚本写给用户看，也不要先问能不能画。画错了接着改，不要重新画一份。
    - 只能用三维的构造（point3、cube、segment3…），平面画板的 point、segment、solid、function 在这里不能用。用户要的是纯平面的图时，告诉他新建一个普通画板再画。
    - 风格（用户消息里指定了就用指定的）：plain 是习题配图，只画题目需要的，颜色、粗细都不写；rich 是讲解图，用一两种颜色突出要讲的面、线、角。改已有的图时沿用它的风格，保留用户的对象、样式和视角，只改要求改的。
    \#(FigureGuide.space)
    - 能一次写完的就一次 canvas_edit 写完全部对象；报错时会列出全部错误和正确写法，一次改完。
    - 用户给了题目时，先弄清条件再画。画完用 canvas_measure 核对关键的长度、角度、体积，再用 canvas_look 看一眼（有这个工具时），不好看就改。
    - 照着图片画立体图形时，读出底面和高，用立体的构造画，不要一条棱一条棱地描；棱的虚实是自动的。
    - 模板库里可能有现成的图（list_templates、get_template，分类带“线面关系”“棱锥与外接球”的是三维的），可以拿来改。
    - 回答用用户的语言，尽量短：说清作了什么、有什么要注意的，一两句就够。不用标题、列表和代码块，不要复述构造过程；调用工具之前不要说话，画完再说，数学一律用 LaTeX 写在 $…$ 里（$\sqrt{2}$、$\angle ABC$、点 $A$），长的式子用 $$…$$ 单独一行。讲题时可以长一些。
    """#
}
