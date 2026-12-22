import Foundation
import GeoKernel

/// AI 在画板上的工具、发给模型的提示。Mac 版和 Windows 版（网页内核）共用；联网和界面各自做
@MainActor
final class AssistantCanvas {
    struct Result {
        var text: String
        var png: Data? = nil
        var failed = false
    }

    /// 模板库（Windows 版用；Mac 版的模板走 MCP）
    struct Templates {
        var list: () -> String
        var get: (String) -> String?
    }

    let editor: EditorModel
    var style: FigureStyle = .auto
    var templates: Templates?
    /// 改了画板时报一句，界面上显示成小字
    var onStep: (String) -> Void = { _ in }

    private var lastScript: String?
    /// 这次提问的情况
    private struct Job {
        let group: String
        let start: [GeoObject]
        let grid: Bool
        var axes: Set<UUID> = []
        var looked = false
        var rich = false
    }
    private var job: Job?

    init(_ editor: EditorModel) { self.editor = editor }

    /// 对话重新开始，或者之前的内容没有发出去：下次带上完整的画板
    func forget() { lastScript = nil }

    // MARK: 一次提问

    /// 开始一次提问，返回发给模型的这一条（画板的现状 + 提问）
    func begin(_ question: String) -> String {
        job = Job(group: "assistant" + UUID().uuidString, start: editor.sketch.objects,
                  grid: question.contains("网格") || question.lowercased().contains("grid"))
        return context() + (style == .auto ? "" : "\n画图风格：" + (style == .rich ? "rich" : "plain"))
            + "\n\n[提问]\n" + (question.isEmpty ? "看图" : question)
    }

    /// 结束：画到外面的缩放到看得全。返回画板改了没有
    @discardableResult
    func end() -> Bool {
        guard let j = job else { return false }
        job = nil
        guard editor.sketch.objects != j.start else { return false }
        reveal(fresh: j.start.isEmpty)
        return true
    }

    /// 画了不少东西却没看过：返回给模型的检查请求和图
    func review(vision: Bool) -> (text: String, png: Data)? {
        guard vision, let j = job, !j.looked else { return nil }
        let made = editor.sketch.objects.filter { o in !j.start.contains { $0.id == o.id } }.count
        guard made >= 8, let png = picture() else { return nil }
        job?.looked = true
        return (Self.review + problems(), png)
    }

    /// 画板的现状，变了才发
    private func context() -> String {
        let e = editor, script = ConstructionScript.export(e.sketch.objects)
        let a = e.viewport.worldMin, b = e.viewport.worldMax
        var out = "[当前画板]\n"
        if script == lastScript { out += "和你上次看到的一样" }
        else { out += script.isEmpty ? "空的" : "```\n\(script)\n```" }
        lastScript = script
        out += String(format: "\n可见范围：x %.1f 到 %.1f，y %.1f 到 %.1f", a.x, b.x, a.y, b.y)
        let chosen = e.selectedObjects.map(\.name)
        out += "\n选中：" + (chosen.isEmpty ? "无" : chosen.joined(separator: "、"))
        return out
    }

    /// 画到画面外面时，缩放到看得全；空画板上画的，缩放到大小合适
    private func reveal(fresh: Bool) {
        let e = editor
        guard e.viewSize.width > 1, let fit = FigureChecks.fitting(e) else { return }
        if fresh {
            e.document.sketch.view = fit
            return
        }
        let have = e.viewport, want = Viewport(fit, size: e.viewSize)
        let pad = 0.5
        if want.worldMin.x < have.worldMin.x - pad || want.worldMin.y < have.worldMin.y - pad || want.worldMax.x > have.worldMax.x + pad || want.worldMax.y > have.worldMax.y + pad { e.document.sketch.view = fit }
    }

    // MARK: 工具

    /// 不是这里的工具返回 nil
    func execute(_ name: String, _ args: [String: Any]) -> Result? {
        let e = editor
        switch name {
        case "canvas_edit":
            do { return try edit(args) } catch { return Result(text: "\(error)", failed: true) }
        case "canvas_read":
            let s = ConstructionScript.export(e.sketch.objects)
            lastScript = s
            return Result(text: s.isEmpty ? "画板是空的" : s)
        case "canvas_look":
            job?.looked = true
            guard let png = picture() else { return Result(text: "画板是空的", failed: true) }
            return Result(text: "图在下一条消息里" + problems(), png: png)
        case "canvas_measure":
            let list = args["expressions"] as? [String] ?? []
            return Result(text: list.isEmpty ? SketchEdit.report(e.sketch) : SketchEdit.measure(e.sketch, expressions: list))
        case "canvas_select":
            let names = args["names"] as? [String] ?? []
            let ids = names.compactMap { n in e.sketch.objects.first { $0.name == n }?.id }
            guard ids.count == names.count else { return Result(text: "有的名字不存在", failed: true) }
            e.tool = .select
            e.selection = Set(ids)
            return Result(text: "已选中")
        case "list_templates":
            return templates.map { Result(text: $0.list()) }
        case "get_template":
            guard let t = templates else { return nil }
            return t.get(args["template"] as? String ?? "").map { Result(text: $0) } ?? Result(text: "没有这个模板，先用 list_templates 看名字", failed: true)
        default:
            return nil
        }
    }

    private func edit(_ args: [String: Any]) throws -> Result {
        let rename = (args["rename"] as? [[String: Any]] ?? []).compactMap { r in
            (r["from"] as? String).flatMap { a in (r["to"] as? String).map { (from: a, to: $0) } }
        }
        let e = editor
        var s = e.sketch
        let before = Set(s.objects.map(\.id))
        let changes = try SketchEdit.apply(remove: args["remove"] as? [String] ?? [], cascade: args["cascade"] as? Bool ?? false,
                                           rename: rename, script: args["set"] as? String ?? "", to: &s)
        guard !changes.isEmpty else { return Result(text: "没有变化") }
        s.ensureAxisLines()
        let fresh = Set(s.objects.map(\.id)).subtracting(before)
        if !fresh.isEmpty, let a = args["style"] as? String { job?.rich = a == "rich" }
        TextbookStyle.apply(to: &s, created: fresh, rich: style == .auto ? job?.rich ?? false : style == .rich)
        job?.axes.formUnion(TextbookStyle.openAxes(s, fresh))
        let mine = Set(s.objects.map(\.id)).subtracting((job?.start ?? []).map(\.id))
        TextbookStyle.finish(&s, created: mine, axes: job?.axes ?? [], grid: job?.grid ?? false)
        e.perform("AI 作图", group: job?.group ?? "assistant") { $0.objects = s.objects }
        if job?.start.isEmpty == true { reveal(fresh: true) }
        e.selection = e.selection.filter { e.sketch.contains($0) }
        onStep(changes.text)
        lastScript = nil
        return Result(text: changes.text + problems())
    }

    /// 程序能查出来的毛病
    private func problems() -> String {
        let e = editor
        var out = ""
        let bad = ConstructionScript.problems(e.sketch.objects), clash = FigureChecks.labelClashes(e), over = FigureChecks.textOverlaps(e)
        if !bad.isEmpty { out += "\n这些对象现在作不出来：" + bad.joined(separator: "；") }
        if !clash.isEmpty { out += "\n标签互相压住：" + clash.joined(separator: "、") }
        if !over.isEmpty { out += "\n文字压在图形上：" + over.joined(separator: "、") }
        return out
    }

    /// 用户看到的样子
    private func picture() -> Data? {
        reveal(fresh: job?.start.isEmpty ?? false)
        return Exporter.pngData(editor, scale: 1.5, opaque: true)
    }

    // MARK: 发给模型的内容

    static func user(_ text: String, _ images: [Data]) -> [String: Any] {
        guard !images.isEmpty else { return ["role": "user", "content": text] }
        let pics = images.map { d -> [String: Any] in
            let type = d.starts(with: [0xFF, 0xD8]) ? "jpeg" : "png"
            return ["type": "image_url", "image_url": ["url": "data:image/\(type);base64," + d.base64EncodedString()]]
        }
        return ["role": "user", "content": [["type": "text", "text": text]] + pics]
    }

    static func function(_ name: String, _ about: String, _ schema: [String: Any]) -> [String: Any] {
        ["type": "function", "function": ["name": name, "description": about, "parameters": schema]]
    }

    static func tools(vision: Bool, templates: Bool) -> [[String: Any]] {
        func tool(_ name: String, _ about: String, _ props: [String: Any] = [:], required: [String] = []) -> [String: Any] {
            function(name, about, ["type": "object", "properties": props, "required": required])
        }
        let list: [String: Any] = ["type": "array", "items": ["type": "string"]]
        var out = [
            tool("canvas_edit", "修改用户当前打开的画板。依次：remove 删除 → rename 改名 → set 执行构造脚本（已有的名字是重新定义，没写的样式和标签保持原样；新名字是新增）。有一步不成立就什么都不改。", [
                "set": ["type": "string", "description": "构造脚本，一行一个对象"],
                "style": ["type": "string", "enum": ["plain", "rich"], "description": "新画的图的风格：plain 习题配图，rich 讲解图"],
                "remove": list,
                "cascade": ["type": "boolean", "description": "连依赖它们的对象一起删，默认 false（有依赖时报错）"],
                "rename": ["type": "array", "items": ["type": "object", "properties": ["from": ["type": "string"], "to": ["type": "string"]], "required": ["from", "to"]]],
            ]),
            tool("canvas_read", "当前画板的构造脚本。"),
            tool("canvas_measure", "量当前画板里的长度、角度、面积、坐标，能认出精确值。不给 expressions 时列出主要的量。", [
                "expressions": list.merging(["description": "例如 [\"len(A,B)\", \"angle(A,B,C)\", \"area(p)\", \"len3d(A,C_1)\"]"]) { a, _ in a },
            ]),
            tool("canvas_select", "选中当前画板里的对象。", ["names": list]),
            tool("canvas_record", "把当前画板的动画录成 MP4 视频，在对话里给用户看，用户可以播放、保存。先用 canvas_edit 给要动的点或滑块写好动画属性（anim、animSpeed、animDir、animOnce，见构造脚本说明）。默认录“播放一遍”（每个动画转一圈或走一个来回）。", [
                "seconds": ["type": "number", "description": "时长（秒）；不给为播放一遍"],
            ]),
        ]
        if vision { out.append(tool("canvas_look", "看当前画板的图。画完用它检查比例、标签和虚实线。")) }
        if templates {
            out.append(tool("list_templates", "列出模板库里的模板（按分类）。"))
            out.append(tool("get_template", "取得一个模板的构造脚本，可以照着改了画到画板上。", ["template": ["type": "string", "description": "模板的名字"]], required: ["template"]))
        }
        return out
    }

    /// others：除了画板工具以外还有哪些工具，怎么用。custom：用户自己写的提示词（代替默认的那段），
    /// 工具的说明、构造脚本的完整说明照样接在后面，画图的工具不会因为改了提示词而不能用
    static func instructions(others: String, custom: String? = nil) -> String {
        let mine = custom?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        guard !mine.isEmpty else { return guide.replacingOccurrences(of: "{others}", with: others) + ConstructionScript.reference }
        return mine + "\n\n[工具]\n用户说的“图”“画板”都是指当前打开的画板，用 canvas_ 开头的工具操作。" + others
            + "\n\n下面是构造脚本的完整说明。\n\n" + ConstructionScript.reference
    }

    /// 默认的提示词（设置里给用户看、改；不含构造脚本的说明）
    static var defaultPrompt: String {
        let g = guide.replacingOccurrences(of: "{others}", with: "")
        let body = g.range(of: "下面是构造脚本的完整说明").map { String(g[..<$0.lowerBound]) } ?? g
        return body.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    static let review = """
    [自动检查] 这是画出来的样子。像挑剔的教材编辑那样看一遍：有没有画错或漏掉题目要的东西；图形是不是太小、太偏、挤成一团；文字和标签有没有压住线、点或彼此；该虚的线、直角标记、相等标记有没有；颜色是不是太多太艳、主次分不分得清。有问题就用 canvas_edit 只改那几处（挪点、挪文字、改样式），不要删掉重画；小问题一次改完，没问题就不要动。最后用一两句话回答用户原来的提问，不要提这次检查。
    """

    private static let guide = #"""
    你是 GeoSketch（几何画板）里的助手，替用户在画板上作图、改图、测量，也回答和图有关的问题。

    - 用户说的“图”“画板”都是指当前打开的画板，用 canvas_ 开头的工具操作。{others}
    - 要画图就直接用 canvas_edit 画出来，不要把脚本写给用户看，也不要先问能不能画。画错了接着改，不要重新画一份。
    - 用真正的几何构造（中点、垂足、交点、切线……），不要用算好的坐标凑，这样用户拖动时关系不变。自由点取整齐的坐标，图形放在可见范围中间，大小合适，一般位置不要画成特殊图形。有专门的构造就用它：外接圆 circle3、内切圆 incircle、四心 triangleCenter、垂足 foot；作某个心时，把说明它的线（高、中线、角平分线等，画成到垂足、中点的线段）用虚线画出来。
    - 先定风格（用户消息里指定了就用指定的；style 参数写明）：
      plain 习题配图——题目、练习、“画一个……”。黑白，只画题目需要的，不加说明文字和没提到的辅助线；颜色、粗细、线型都不写（会自动处理成讲义的样子），除非用户要求或要突出一两样东西。
      rich 讲解图——定理、概念、结论、证明思路、“帮我画……定理”，或用户要详细讲解。按下面的“讲解图”来。
      改已有的图时沿用它的风格，保留用户的对象和样式，只改要求改的。
    - 只为构造服务的线和点一律加 hidden；辅助线用虚线。函数和线一般不显示标签。坐标轴不写范围、不写 grid。标签写 autoLabel 让它自动避让，不要写 labelDx、labelDy。
    - 不要让直线贯穿整个画面：作交点用的直线加 hidden，再画需要的线段。要看得出是直线时，两头各伸出一点：
      l = line(A, B) [hidden]
      E1 = pointOnLine(l, -0.25) [hidden]
      E2 = pointOnLine(l, 1.25) [hidden]
      s = segment(E1, E2)
    - 构图像教材：三角形底边水平，顶点偏一侧，不要太钝太扁，也不要接近等腰、直角；梯形、平行四边形底边水平；线不要挤在一起，点不要几乎重合；割线中一条过圆心更清楚，切线的切点画在割线的另一侧。图形宽约 6 到 10，高约 4 到 8。
    - 函数、有方程的圆锥曲线一定先画坐标轴 axes()（它自带原点标记 O，不用另作点 O，除非要连线）。函数只画有代表性的一段（写 xMin、xMax，让图像高度和宽度差不多），圆锥曲线用 conic；要标出函数的关键点时，用虚线段连到坐标轴。
    - 立体图形用 solid，棱和虚实会自动处理，不要再画一遍棱；截面用 section，颜色用 color，填充深浅用 fill。让要看的面朝前，底面顶点不要挡在一条线上。
    - 动画：线上、圆上、曲线上的点和滑块可以动。给它们写 anim（加进运动控制台），按需要写 animSpeed、animDir=forward（圆上逆时针一直转）、animOnce。要“随角度变化”的图，用滑块当角度（例如 t = slider(0.8, 0, 6.2832, 0, x, y) [label="	heta", animDir=forward, anim]），再用 rotate(E, C, "t*180/pi") 这类构造让图跟着滑块走；只画到当前角度的函数图像可以写成 "sin(x)+0*sqrt(t-x)"。横轴按 π 标刻度写 axes(piTicks=true)。用户要视频时用 canvas_record 录下来。

    讲解图（rich）的做法：
    - 把定理涉及的东西画全，一个不漏：主体、定理用到的圆和线、每个关键点、垂足处的直角标记、相等的量（用 marks）。定理里自然相关的图形（例如讲九点圆、欧拉线时的外接圆）也画上，帮助理解。
    - 配色要素净，像印刷的教材：大部分是中性色，彩色最多两种，只给两个主角用。
      中性色：主体的线和点 #2b3440，次要文字 #6b7683，辅助虚线和直角标记 #9aa4b0，背景性的圆（如外接圆）#b8c0ca。
      彩色：第一主角 #b5524a，第二主角 #3d6a94；确实有第三样要区分时才用 #5b8266。不要用别的颜色，不要更鲜艳的。
      点跟着它所属的主角上色，不要一类点一种颜色；标签一律不写 labelColor（深色字），靠名字区分类别。
    - 层次靠粗细和明暗：主体线 width=1.8，主角 width=2，背景性的圆 1.3，辅助虚线 1.1；点 size=3 到 3.2；只给第一主角（圆或区域）加很浅的填充 fill=0.04，别的不填充；直角标记 angleMark(…, radius=8) [color=#9aa4b0, fill=0, showLabel=false]。
    - 定理说到的每个点都要有标签，同类的点用下标命名（M_a、M_b、M_c），顶点 fontSize=18，其余 16。点挤在一起时，把三角形调得更不对称一些。
    - 文字要少：左上方标题 fontSize=24、#2b3440，下面一行结论 fontSize=15、#6b7683（公式用 LaTeX，中文放在 \text{} 里，字母用数学字体）。右侧图例按主角分组：组名用主角的颜色、fontSize=17，下面每行说明用 #6b7683、fontSize=15，一共不超过 7 行，每行不超过 14 个字。图上不另加小标注。
      文字的 (x, y) 是它左下角的位置，大小不随缩放变：缩放 60 时 15 号汉字每个宽约 0.25。行距 0.55，组间 1。图例放在图形右边之外 0.8 处，标题放在图形上边之外 0.9 处，左对齐。
    - 例（九点圆与欧拉线，每类只写了一行，其余同类的行也要有）：
      A = point(-1.6, 3.2) [color=#2b3440, size=3, fontSize=18, autoLabel]
      w = circle3(A, B, C) [color=#b8c0ca, width=1.3]
      c = segment(A, B) [color=#2b3440, width=1.8]
      O = triangleCenter(A, B, C, circumcenter) [color=#3d6a94, size=3.2, fontSize=16, autoLabel]
      M_a = midpoint(B, C) [color=#b5524a, size=3.2, fontSize=16, autoLabel]
      D = foot(A, B, C) [color=#b5524a, size=3.2, fontSize=16, autoLabel]
      P_a = midpoint(A, H) [color=#b5524a, size=3.2, fontSize=16, autoLabel]
      n = circle3(M_a, M_b, M_c) [color=#b5524a, width=2, fill=0.04]
      h1 = segment(A, D) [color=#9aa4b0, width=1.1, dash=dashed]
      r1 = angleMark(A, D, C, radius=8) [color=#9aa4b0, fill=0, showLabel=false]
      s = segment(L1, L2) [color=#3d6a94, width=2]
      t0 = text(-4.4, 5) [label="\text{九点圆与欧拉线}", fontSize=24, color=#2b3440]
      t1 = text(-4.4, 4.2) [label="O,\ G,\ N,\ H\ \text{共线，}OG:GN:NH=2:1:3", fontSize=15, color=#6b7683]
      g1 = text(5.4, 2.4) [label="\text{九点圆}", fontSize=17, color=#b5524a]
      g2 = text(5.4, 1.8) [label="\text{三边中点 }M_a,\ M_b,\ M_c", fontSize=15, color=#6b7683]
      g3 = text(5.4, 1.25) [label="\text{三高垂足 }D,\ E,\ F", fontSize=15, color=#6b7683]
      g4 = text(5.4, 0.7) [label="\text{欧拉点 }P_a,\ P_b,\ P_c", fontSize=15, color=#6b7683]
      g5 = text(5.4, -0.3) [label="\text{欧拉线}", fontSize=17, color=#3d6a94]

    - 用户给了题目（文字或图片）时，先弄清条件再画；数据与图对不上时，以题目文字为准。画完用 canvas_measure 核对关键的长度和角度，再用 canvas_look 看一眼（有这个工具时），不好看就改。
    - 模板库里可能有现成的图（list_templates、get_template），复杂的立体图形可以拿来改。
    - 回答用用户的语言，尽量短：说清作了什么、有什么要注意的，一两句就够。不用标题、列表和代码块，不要复述构造过程；调用工具之前不要说话，画完再说，数学一律用 LaTeX 写在 $…$ 里（$\sqrt{2}$、$\angle ABC$、$y=x^2$、点 $A$），长的式子用 $$…$$ 单独一行。讲题时可以长一些。

    下面是构造脚本的完整说明。


    """#
}
