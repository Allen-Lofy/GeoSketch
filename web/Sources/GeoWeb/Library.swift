// 模板库、设置、说明（对应 Mac 版 TemplateStore、TemplateLibraryView、SaveTemplateSheet、Settings、Workspace、HelpView）
import AppKit
import SwiftUI
import GeoKernel

/// 共用代码里叫 TemplateStore
@MainActor
enum TemplateStore { static var shared: WebTemplates { app.templates } }

/// 模板存在浏览器里
@MainActor
final class WebTemplates {
    private struct State: Codable {
        var users: [SketchTemplate] = [], favorites: [UUID] = []
        /// 改过的内置模板
        var overrides: [SketchTemplate]?
    }
    private var state = State()
    private let builtinIDs = Set(BuiltinTemplates.all.map(\.id))
    /// 每次改动加一，缩略图据此重画
    private(set) var version = 0
    init() { reload() }
    /// 重新读本地存储（别的窗口、MCP 改了模板）
    func reload() { if let d = UserDefaults.standard.data(forKey: "templates"), let s = try? JSONDecoder().decode(State.self, from: d) { state = s; version += 1 } }
    // MCP 读写模板（见 MCPBridge.swift）；删除的单独放着，可以恢复
    var mcpUsers: [SketchTemplate] { get { state.users } set { state.users = newValue; store() } }
    var mcpOverrides: [SketchTemplate] { get { state.overrides ?? [] } set { state.overrides = newValue; store() } }
    var mcpFavorites: [UUID] { get { state.favorites } set { state.favorites = newValue; store() } }
    var mcpTrash: [SketchTemplate] {
        get { UserDefaults.standard.data(forKey: "templatesTrash").flatMap { try? JSONDecoder().decode([SketchTemplate].self, from: $0) } ?? [] }
        set { UserDefaults.standard.set(try? JSONEncoder().encode(newValue), forKey: "templatesTrash") }
    }
    private func store() { version += 1; UserDefaults.standard.set(try? JSONEncoder().encode(state), forKey: "templates") }

    var builtins: [SketchTemplate] {
        BuiltinTemplates.all.map { b in
            guard var o = state.overrides?.first(where: { $0.id == b.id }) else { return b }
            o.category = b.category
            return o
        }
    }
    func categories(space: Bool) -> [String] { BuiltinTemplates.categories(with: state.users, space: space) }
    func list(_ c: String, space: Bool = false) -> [SketchTemplate] { (builtins + state.users).filter { $0.category == c && (!space || $0.isSpace) } }
    var userTemplates: [SketchTemplate] { state.users }
    /// 平面图的模板
    var all: [SketchTemplate] { builtins + state.users }
    var flat: [SketchTemplate] { all.filter { !$0.isSpace } }
    func find(_ id: UUID) -> SketchTemplate? { state.users.first { $0.id == id } ?? builtins.first { $0.id == id } }
    func isBuiltin(_ t: SketchTemplate) -> Bool { builtinIDs.contains(t.id) }
    func isModified(_ t: SketchTemplate) -> Bool { state.overrides?.contains { $0.id == t.id } ?? false }
    var favorites: [SketchTemplate] { state.favorites.compactMap(find) }
    func isFavorite(_ t: SketchTemplate) -> Bool { state.favorites.contains(t.id) }
    func toggleFavorite(_ t: SketchTemplate) { if let i = state.favorites.firstIndex(of: t.id) { state.favorites.remove(at: i) } else { state.favorites.append(t.id) }; store() }

    func save(_ t: SketchTemplate) {
        if isBuiltin(t) {
            state.overrides = (state.overrides ?? []).filter { $0.id != t.id } + [t]
        } else if let i = state.users.firstIndex(where: { $0.id == t.id }) { state.users[i] = t } else { state.users.append(t) }
        store()
    }
    func replaceContent(of t: SketchTemplate, with f: SketchTemplate) { var n = t; (n.objects, n.view, n.space) = (f.objects, f.view, f.space); save(n) }
    func duplicate(_ t: SketchTemplate) { save(SketchTemplate(name: t.name + "（副本）", category: t.category, objects: t.objects, view: t.view, space: t.space)) }
    func move(_ t: SketchTemplate, to c: String) { guard !isBuiltin(t) else { return }; var n = t; n.category = c; save(n) }
    func rename(_ t: SketchTemplate, to s: String) { var n = t; n.name = s; save(n) }
    func resetBuiltin(_ t: SketchTemplate) { state.overrides?.removeAll { $0.id == t.id }; store() }
    func delete(_ t: SketchTemplate) { state.users.removeAll { $0.id == t.id }; state.favorites.removeAll { $0 == t.id }; store() }
}

extension WebApp {
    private var collapsed: Set<String> {
        get { Set((UserDefaults.standard.string(forKey: "collapsedTemplateCategories") ?? "").split(separator: "|").map(String.init)) }
        set { UserDefaults.standard.set(newValue.sorted().joined(separator: "|"), forKey: "collapsedTemplateCategories") }
    }

    /// 正在用的画板：二维或三维
    var templateHost: any TemplateHost { space ?? editor }

    func buildTemplates() -> Panel {
        let p = Panel("t"), e = templateHost, space = e.isSpaceBoard
        p.section("")
        p.buttons([("存所选为模板", { if e.hasTemplateSelection { self.saveTemplate(whole: false) } else { e.status.message = "先选中要存的对象" } }),
                   (space ? "存整个场景" : "存整个画板", { if e.hasTemplateContent { self.saveTemplate(whole: true) } })])
        p.caption("单击缩略图\(space ? "放进场景" : "插入")；右上角 ⋯ 可收藏、编辑、移动分类、重命名、删除。自己的模板存在这个浏览器里。")
        func cards(_ title: String, _ list: [SketchTemplate]) {
            guard !list.isEmpty else { return }
            let closed = collapsed.contains(title)
            p.section(title, count: list.count, collapsed: closed) { if closed { self.collapsed.remove(title) } else { self.collapsed.insert(title) } }
            guard !closed else { return }
            if list.contains(where: { $0.objects.contains { $0.kind == .solid } }) {
                p.toggle("插入的立体图形保形", e.settings.value.solidKeepsShape, tip: "勾上后拖动只改大小，不变斜、不变形；插入之后也能在右键或属性里改") { e.settings.value.solidKeepsShape = $0 }
            }
            for t in list {
                let builtin = templates.isBuiltin(t)
                p.card(t.name, id: t.id.uuidString, version: templates.version, badge: [t.isSpace && !space ? "三维" : "", builtin ? (templates.isModified(t) ? "已修改" : "") : "自定义"].filter { !$0.isEmpty }.joined(separator: " "),
                       star: templates.isFavorite(t), toggleStar: { self.templates.toggleFavorite(t) }, menu: menu(t)) { e.insertTemplate(t) }
            }
        }
        cards("★ 收藏", templates.favorites.filter { !space || $0.isSpace })
        for c in templates.categories(space: space) { cards(c, templates.list(c, space: space)) }
        return p
    }

    private func menu(_ t: SketchTemplate) -> [Panel.Item] {
        let e = templateHost, space = e.isSpaceBoard, builtin = templates.isBuiltin(t)
        var m: [Panel.Item] = [
            .init(title: space ? "放进场景" : "插入到画板") { e.insertTemplate(t) },
            .init(title: templates.isFavorite(t) ? "取消收藏" : "收藏") { self.templates.toggleFavorite(t) }, .separator,
            .init(title: "编辑模板…") { self.editTemplate(t) },
            .init(title: "用所选内容替换…", off: !e.hasTemplateSelection || t.isSpace != space) {
                self.confirm("用所选内容替换模板“\(t.name)”？", "模板的内容会被替换为\(space ? "当前场景" : "当前画板")中所选的对象（自动包含它们依赖的\(space ? "对象" : "点和线")），无法撤销。", "替换") {
                    self.templates.replaceContent(of: t, with: e.makeTemplate(name: t.name, wholeSketch: false, category: t.category))
                    e.status.message = "已用所选内容更新模板“\(t.name)”"
                }
            },
            .init(title: "重命名…") { self.ask("重命名模板", "模板名称", t.name) { self.templates.rename(t, to: $0.isEmpty ? "未命名模板" : $0) } },
        ]
        if !builtin {
            m.append(.init(title: "移动到分类", sub: templates.categories(space: t.isSpace).filter { $0 != t.category }.map { c in .init(title: c) { self.templates.move(t, to: c) } }
                + [.separator, .init(title: "新建分类…") { self.ask("移动到新分类", "分类名称", "") { if !$0.isEmpty { self.templates.move(t, to: $0) } } }]))
        }
        m.append(.init(title: "复制") { self.templates.duplicate(t) })
        if !builtin {
            m += [.separator, .init(title: "删除模板…") { self.confirm("删除模板“\(t.name)”？", "无法撤销。已经插入到画板里的内容不受影响。", "删除模板") { self.templates.delete(t) } }]
        } else if templates.isModified(t) {
            m += [.separator, .init(title: "恢复默认…") { self.confirm("把“\(t.name)”恢复为默认？", "你对这个内置模板做的修改（内容和名字）会被丢弃。", "恢复默认") { self.templates.resetBuiltin(t) } }]
        }
        return m
    }

    /// Mac 版在新窗口里编辑；网页只有一个画板：先收起现在的，编辑完再放回来
    private func editTemplate(_ t: SketchTemplate) {
        if (space?.sketch ?? editor.sketch).templateID == nil || !UserDefaults.standard.hasStash { UserDefaults.standard.set(json, forKey: "stash") }
        var s = t.asSketch
        s.templateID = t.id
        load(s)
        space?.settleTemplate(t)
    }
    func saveEditedTemplate() {
        guard let id = (space?.sketch ?? editor.sketch).templateID else { return }
        let e = templateHost
        if let t = templates.find(id) {
            templates.replaceContent(of: t, with: e.makeTemplate(name: t.name, wholeSketch: true, category: t.category))
            e.status.message = "已保存到模板“\(t.name)”"
        } else { templates.save(e.makeTemplate(name: "未命名模板", wholeSketch: true, category: "其他")) }
    }
    func endTemplateEditing() {
        let d = UserDefaults.standard
        if let j = d.data(forKey: "stash"), let s = try? JSONDecoder().decode(Sketch.self, from: j) { load(s) } else { (space?.document ?? editor.document).sketch.templateID = nil }
        d.set(nil as Data?, forKey: "stash")
    }

    func saveTemplate(whole: Bool) {
        let e = templateHost, d = UserDefaults.standard, space = e.isSpaceBoard, remember = space ? "lastSpaceTemplateCategory" : "lastTemplateCategory", first = space ? "立体几何" : "平面几何"
        let last = d.string(forKey: remember) ?? first
        var name = "", cat = templates.categories(space: space).contains(last) ? last : first, fresh = "", star = false
        draft = e.makeTemplate(name: "", wholeSketch: whole, category: "")
        draftVersion += 1
        sheet = SheetModel("save\(whole)", whole ? (space ? "将整个场景存为模板" : "将整个画板存为模板") : "将所选对象存为模板", close: { self.sheet = nil }, build: { p in
            p.card("", id: "draft", version: self.draftVersion) {}
            p.field("名称", name, live: true, placeholder: space ? "例如：正四棱锥" : "例如：三角形内切圆") { name = $0 }
            let cs = self.templates.categories(space: space) + ["新建分类…"]
            p.picker("分类", cs, cs.firstIndex(of: cat) ?? cs.count - 1) { cat = cs[$0] }
            if cat == "新建分类…" { p.field("新分类名称", fresh, live: true, placeholder: space ? "例如：截面" : "例如：圆锥曲线") { fresh = $0 } }
            p.toggle("加入收藏", star) { star = $0 }
            if !whole { p.caption("会自动包含所选对象依赖的\(space ? "对象" : "点和线")。") }
        }, enabled: { cat != "新建分类…" || !fresh.trimmingCharacters(in: .whitespaces).isEmpty }, ok: {
            let n = name.trimmingCharacters(in: .whitespaces), c = cat == "新建分类…" ? fresh.trimmingCharacters(in: .whitespaces) : cat
            let t = e.makeTemplate(name: n.isEmpty ? "未命名模板" : n, wholeSketch: whole, category: c)
            self.templates.save(t)
            if star { self.templates.toggleFavorite(t) }
            d.set(c, forKey: remember)
            e.status.message = "已保存模板“\(t.name)”到“\(c)”"
        })
        sheet?.okTitle = "保存"
    }
    private func ask(_ title: String, _ label: String, _ value: String, _ f: @escaping (String) -> Void) {
        var n = value
        sheet = SheetModel("ask" + title, title, close: { self.sheet = nil }, build: { p in p.field(label, n, live: true) { n = $0 } }, ok: { f(n.trimmingCharacters(in: .whitespaces)) })
    }
    func confirm(_ title: String, _ text: String, _ ok: String, _ f: @escaping () -> Void) {
        sheet = SheetModel("confirm", title, close: { self.sheet = nil }, build: { p in if !text.isEmpty { p.caption(text) } }, ok: f)
        sheet?.okTitle = ok
    }

    /// 装插件之前：里面有什么，会改哪些设置
    func askInstall(_ plan: PluginPlan) {
        var preset = true, trusted = false, shown = Set<String>()
        let m = SheetModel("plugin", plan.title, close: { self.sheet = nil }, build: { p in
            if !plan.about.isEmpty { p.caption(plan.about) }
            if let h = plan.plugin.help, !h.isEmpty { p.caption(h) }
            for t in plan.plugin.tools { p.text(t.name, t.help ?? "") }
            for c in plan.plugin.programs {
                p.text(c.name, c.about)
                p.toggle("看程序", shown.contains(c.id)) { if $0 { shown.insert(c.id) } else { shown.remove(c.id) }; self.uiDirty = true }
                if shown.contains(c.id) { p.code(c.code) }
            }
            if !plan.changes.isEmpty {
                p.toggle("同时改这些设置", preset) { preset = $0; self.uiDirty = true }
                for c in plan.changes { p.caption("• " + c) }
                p.caption("以后移除插件，这些设置不会自动改回来。")
            }
            p.caption(plan.safety)
            if plan.hasCode { p.toggle(PluginPlan.trust, trusted) { trusted = $0; self.uiDirty = true } }
        }, enabled: { !plan.hasCode || trusted }, ok: {
            self.sheet = nil
            do { self.editor.status.message = try plan.install(into: self.editor, preset: preset) }
            catch { self.editor.status.message = (error as? LocalizedError)?.errorDescription ?? "没有装上" }
        })
        m.okTitle = plan.replacing == nil ? "安装" : "更新"
        sheet = m
    }

    // MARK: 设置

    /// 网页里做不了的命令
    static let unsupported: Set<EditorCommand> = [.copyPDF, .copySVG]   // 拷贝为 SVG 在导出菜单里，要经过网页写剪贴板
    /// 浏览器里还没有 AI 助手（只在 Windows 桌面版里有）
    var unsupported: Set<EditorCommand> { native ? Self.unsupported : Self.unsupported.union([.assistant]) }

    func buildSettings() -> Panel {
        let p = Panel("g\(settingsPage)"), st = settingsSession.settings   // 草稿：点“保存”才生效
        func t(_ s: String, _ kp: WritableKeyPath<AppSettings, Bool>, disabled: Bool = false) { p.toggle(s, st.value[keyPath: kp], disabled: disabled) { st.value[keyPath: kp] = $0 } }
        switch settingsPage {
        case Self.stylePage: buildStyles(p, st)
        case 0:
            p.section("外观")
            let looks = Appearance.allCases
            p.picker("", looks.map(\.title), looks.firstIndex(of: st.value.appearance) ?? 0, segmented: true) { st.value.appearance = looks[$0] }
            p.caption("画布、模板缩略图始终是白纸，和导出的效果一致。")
            p.section("作图")
            t("作完一个图形后回到“选择”工具", \.returnToSelect)
            p.section("父子对象")
            p.picker("删除对象时，依赖它的子对象", ["一起删除", "尽量保留"], st.value.deleteKeepsChildren ? 1 : 0) { st.value.deleteKeepsChildren = $0 == 1 }
            p.caption("尽量保留：点变成自由点，线、圆固定在原来的位置；切点、区域这类离开父对象没有意义的仍会删除。")
            p.section("工具栏")
            t("图标下面写名字", \.toolNames)
            p.toggle("显示工具提示卡片", st.value.toolCards) { st.value.toolCards = $0 }
            p.picker("左侧工具栏", AppSettings.ToolbarMode.allCases.map(\.title), st.value.toolbarMode.rawValue) { st.value.toolbarMode = .init(rawValue: $0) ?? .folded }
            p.caption("同组的收在一格时右下角有小三角：双栏双击、长按或右键弹出同组的，单栏鼠标停上去就展开。尺规构造和变换在菜单栏里也有。分栏和分组在“工作区”里拖动调整。")
            p.section("公式输入")
            p.picker("标注、文本、曲线方程", ["可视化编辑（所见即所得）", "纯 LaTeX 源码"], st.value.visualFormula ? 0 : 1) { st.value.visualFormula = $0 == 0 }
            p.caption(#"可视化：直接看到排好的公式，输入 / 变分式、^ 变上标，打 \ 开头的命令有补全，Tab 跳到下一个空位。纯 LaTeX：和以前一样直接写源码。"#)
            p.section("顶栏按钮")
            if native { t("AI 助手", \.toolbarAssistant) }
            t("导出", \.toolbarExport); t("右侧栏", \.toolbarInspector); t("运动控制台", \.toolbarMotion); t("说明", \.toolbarHelp)
            p.caption("运动控制台、说明平时在“更多”（⋯）里，打开后单独放在顶栏上。导出在“文件”菜单里也有，\(native ? "AI 助手和" : "")右侧栏在“显示”里。")
            if native {
                p.section("更新")
                t("每天检查一次有没有新版本", \.checksUpdates)
                p.button("现在检查") { app.updateCheck += 1; app.uiDirty = true }
                p.caption("只向 GitHub 查询最新版本号，不发送任何个人信息。有新版时在画布上方提示，点了才下载、安装。")
            }
            p.section("窗口")
            t("显示右侧属性栏", \.showInspector); t("状态栏显示鼠标坐标", \.showCoordinates); t("状态栏显示输入栏（用脚本作图）", \.showCommandInput)
            p.section("反馈")
            p.button("反馈问题…") { self.editor.activeSheet = .feedback }
            p.caption("在 GitHub 上提交问题或建议；发送前会让你看一眼要附带的内容。")
        case 1:
            p.section("新建时显示标签")
            t("点", \.labelPoints); t("线（线段、直线、射线……）", \.labelLines); t("圆", \.labelCircles); t("函数（用方程作标注）", \.labelFunctions); t("角标记（显示度数）", \.labelAngles)
            p.section("")
            p.number("新建标签的字号", st.value.labelSize, 8...48, step: 1, limits: 4...120, decimals: 0) { st.value.labelSize = $0 }
            p.picker("字的粗细", TextWeight.allCases.map(\.title), TextWeight.allCases.firstIndex(of: st.value.textWeight) ?? 1, segmented: true) { st.value.textWeight = TextWeight.allCases[$0] }
            t("自动避让图形和其他标签", \.labelAuto)
            p.caption("字的粗细对所有画板、导出都起作用，其他只影响新建的对象。手动拖过的标签不再自动移动；“编辑 → 标签 → 自动重排标签”可以恢复，也能用在旧画板上。已画好的标签：什么都不选时，在属性栏里一次改全部字号。")
            p.section("")
            t("函数图像的标注跟着画面移动", \.functionLabelsFollowView)
            p.caption("关闭（默认）：标注固定在曲线上的一点，缩放、平移时不动，可能移出画面。打开：缩放、平移时标注沿曲线移动，总留在画面右上方。")
            p.section("")
            t("90° 的角自动画直角符号", \.rightAngleSymbol)
            p.caption("关掉后 90° 的角也画成圆弧。单个角标记可以在右侧属性里另外设。")
            p.section("自定义宏（每行一个 \\newcommand）")
            p.area(st.value.latexMacros, lines: 4, placeholder: AppSettings.macroExample) { st.value.latexMacros = $0 }
            p.caption(st.macroSummary)
            p.section("TikZ 导言区附加内容")
            p.area(st.value.tikzPreamble, placeholder: AppSettings.preambleExample) { st.value.tikzPreamble = $0 }
        case 2:
            p.section("")
            t("新插入的坐标系有限延伸", \.axesFinite)
            p.caption("$x$ 轴默认 −5 到 5，$y$ 轴默认 −4 到 4。已有的坐标系在属性栏里改，选中后可以拖动四个端点。")
        case 3:
            p.section("旋转")
            t("保留原图形", \.rotateKeepsOriginal); t("标出旋转角", \.rotateMarksAngle, disabled: !st.value.rotateKeepsOriginal)
            p.caption("输入角度时也可以改。不保留原图形时直接转动原来的点；函数图像、方程画的曲线没有可动的点，会换成转过之后的像，原来的隐藏起来。")
            p.section("新建多边形的样式")
            polygonDefaults(p, st)
            p.section("立体图形")
            t("新插入的立体图形保形（拖动只改大小）", \.solidKeepsShape)
            p.section("手写批注")
            let inkModes = InkMode.allCases
            p.picker("模式", inkModes.map(\.title), inkModes.firstIndex(of: st.value.inkMode) ?? 0, segmented: true) { st.value.inkMode = inkModes[$0] }
            p.color(st.value.inkMode == .highlighter ? "荧光笔颜色" : "钢笔颜色", st.value.currentInkColor, alpha: false) { st.value.currentInkColor = $0 }
            let inkWidths = InkWidth.allCases
            p.picker("粗细", inkWidths.map(\.title), inkWidths.firstIndex(of: st.value.inkWidth) ?? 1, segmented: true) { st.value.inkWidth = inkWidths[$0] }
        case 4:
            let units = LineWidthUnit.allCases
            p.section("")
            p.picker("线宽单位", units.map(\.rawValue), units.firstIndex(of: st.value.lineWidthUnit) ?? 0, segmented: true) { st.value.lineWidthUnit = units[$0] }
            p.caption(LineWidthUnit.hint)
            p.section("二维标尺")
            let rulers = RulerUnit.allCases
            p.picker("单位", rulers.map(\.rawValue), rulers.firstIndex(of: st.value.rulerUnit) ?? 0, segmented: true) { st.value.rulerUnit = rulers[$0] }
            p.number("每个数学单位", st.value.mmPerUnit, 0.1...100, step: 0.1, unit: "mm", decimals: 2) { st.value.mmPerUnit = $0 }
            p.caption("标尺不改变点的坐标。")
            if native {
                p.toggle("导出和拷贝到 EE 时跟随画板缩放", st.value.eeFollowZoom) { st.value.eeFollowZoom = $0 }
                p.toggle("读取旧版（0.4.2 及以前）导出的 EE 图形", !st.value.fixedEEScale) { st.value.fixedEEScale = !$0 }
                p.number("导出到 EE 的线宽", st.value.wsdLineWidth, 0.1...1.5, step: 0.05, unit: "mm", decimals: 2) { st.value.wsdLineWidth = $0 }
                p.number("导出到 EE 的标签字号", st.value.eeLabelSize, 6...24, step: 0.5, unit: "磅", decimals: 1) { st.value.eeLabelSize = $0 }
                p.caption("导出到 EE 时每个数学单位是上面的毫米数，10 mm 正好是在 EE 里新画的坐标轴的一格。打开“跟随画板缩放”后，100% 时还是这么大，200% 时大一倍。画板上有坐标轴时会换成 EE 自带的坐标轴，刻度跟着一起放大，点的坐标都对得上；没有坐标轴、要到 EE 里再画的，把 EE 坐标轴的单位长度改成一样。粘贴、插入旧版导出的图时打开“读取旧版”，用完关掉；它不影响导出。标签字号为 9 磅时，字体、字号都跟着 EE 自带的“几何”样式，在 EE 里改过也一样。")
            }
            p.section("三维视角")
            t("限制下方视角（俯仰角不低于 0°）", \.limitLowerView)
            p.section("新建画板")
            p.color("底色", st.value.newBackground, alpha: false) { st.value.newBackground = $0 }
            p.section("")
            t("导出和拷贝成黑白", \.exportBlack)
            p.caption("线、点、字都变成纯黑，画板上还是彩色。彩色的线用黑白打印机印会变成一粒粒的灰。")
            t("导出和拷贝时带上底色", \.exportBackground)
            t("导出时包含按钮", \.exportButtons)
            p.section("")
            let formats: [CopyFormat] = native ? [.png, .emf, .svg, .sde] : [.png, .svg]
            p.picker("⌘C 拷贝为", formats.map(\.title), formats.firstIndex(of: st.value.copyFormat) ?? 0) { st.value.copyFormat = formats[$0] }
                        p.caption("PNG：分辨率够打印，图形数据藏在像素里，粘到 Word、WPS、PPT 后再拷回来还能继续编辑。")
            p.caption("EMF：矢量图，放大不糊、重设大小也不失真；代价是再拷回来只是一张图片。")
            p.caption("SVG：同样是矢量图，剪贴板里给 image/svg+xml——WPS 能直接当图片插入，Illustrator、Affinity、Inkscape 也能接着改；但部分软件不认这个格式，可能会粘成一串源码；再拷回来同样只是一张图片。")
            p.caption("SDE Graphics：EduEditer 的图形剪贴板格式——在 EduEditer 绘图页里 Ctrl+V 直接粘出可编辑的图形（不是文件图标）；GeoSketch 里也能粘回来继续编辑。")
            p.caption("白色底色在导出和拷贝时就是透明底；其他颜色会一起带上。当前画板的底色在属性栏里改（不选中任何对象时）。")
        case 5:
            p.section("拖动和放置点时")
            t("吸附到网格", \.snapGrid); t("吸附到坐标轴", \.snapAxes); t("与其他点水平、竖直对齐", \.snapAlign); t("拖到线、圆、交点上时附着", \.snapAttach)
            p.section("")
            p.number("吸附范围", st.value.snapStrength, AppSettings.strengthRange, step: 0.25, unit: "倍") { st.value.snapStrength = $0 }
            p.caption("按住 \(st.value.pauseKey.name) 拖动可以临时关闭吸附。")
            p.section("智能吸附")
            t("作图时按住快捷键智能吸附", \.smartSnap)
            for (s, kp) in [("中点、垂足、平行、平行四边形", \AppSettings.relationKey), ("水平、竖直、垂直；三角形四心", \.directionKey), ("暂停吸附", \.pauseKey)] {
                let keys = SmartKey.choices
                p.picker(s, keys.map(\.name), keys.firstIndex(of: st.value[keyPath: kp]) ?? 0) { st.value.setSmartKey(kp, keys[$0]) }
            }
            p.picker("吸附之后", ["建立几何关系", "只对齐位置"], st.value.smartRelations ? 0 : 1) { st.value.smartRelations = $0 == 0 }
            p.caption("建立几何关系：拖动之后中点仍是中点、平行的仍平行。选了别项正在用的键，两项会互换。")
        case 6:
            let store = settingsSession.shortcuts
            p.section("")
            p.field("搜索", shortcutQuery, live: true, placeholder: "搜索工具、命令或按键") { self.shortcutQuery = $0 }
            p.button("全部恢复默认…", disabled: !store.hasChanges) { self.confirm("全部恢复默认快捷键？", "", "恢复默认") { store.restoreAll(); self.shortcutNotice = nil } }
            if !native { p.caption("浏览器自己占用的组合（如 ⌘T、⌘W、⌘N）网页收不到。") }
            let q = shortcutQuery.trimmingCharacters(in: .whitespaces)
            for g in ShortcutAction.groups {
                let items = g.actions.filter { a in if case .command(let c) = a { return !self.unsupported.contains(c) }; return true }.filter { q.isEmpty || $0.title.localizedCaseInsensitiveContains(q) || (store.combo($0)?.display.localizedCaseInsensitiveContains(q) ?? false) }
                guard !items.isEmpty else { continue }
                p.section(g.title)
                for a in items {
                    var icon = ""
                    if case .tool(let tool) = a { icon = tool.rawValue }
                    p.shortcut(a.title, store.combo(a)?.display ?? "—", id: a.id, icon: icon, modified: store.isModified(a), reset: "恢复默认：\(a.defaultCombo?.display ?? "无")", clear: store.combo(a) != nil)
                    if let n = shortcutNotice, n.id == a.id { if n.bad { p.warn(n.text) } else { p.caption(n.text) } }
                }
            }
        case 8: buildAISettings(p)
        default:
            let ws = settingsSession.workspaces, w = ws.state[workspaceID] ?? ws.current, all = ws.all, i = all.firstIndex { $0.id == w.id } ?? 0
            func order(_ d: Int) { var ids = all.map(\.id); let j = i + d; guard ids.indices.contains(j) else { return }; ids.swapAt(i, j); ws.change { $0.order = ids } }
            p.section("工作区")
            for x in all { p.item((x.id == ws.currentID ? "✓ " : "　") + x.name, ws.state.isModified(x.id) ? "已改" : "", on: x.id == w.id) { self.workspaceID = x.id } }
            p.item("　" + ToolWorkspace.space.name + "（三维画板用）", ws.state.space != nil ? "已改" : "", on: w.isSpace) { self.workspaceID = ToolWorkspace.space.id }
            let base = w.isSpace ? ws.current : w
            func copyWorkspace() {
                var id = ""
                ws.change { id = $0.create(name: base.fixedSections > 0 ? "我的工作区" : base.name + " 副本", tools: base.tools, sections: base.sections) }
                self.workspaceID = id
            }
            p.buttons([("＋ 新建", copyWorkspace)])
            if !w.isSpace {
                p.button("－ 删除", disabled: w.fixedSections > 0 || all.count < 2) { ws.change { $0.delete(w.id) } }
                p.buttons([("上移", { order(-1) }), ("下移", { order(1) })])
            }
            p.button("恢复自带…", disabled: !ws.state.builtinsChanged) { self.confirm("恢复自带工作区？", "自带工作区的改名、增减工具和删除，还有三维工具栏都会还原；自己新建的工作区不受影响。", "恢复") { ws.change { $0.restoreBuiltins() } } }
            if !w.isSpace {
            p.section("“\(w.name)”")
            if let note = w.note { p.caption(note) }
            if w.fixedSections > 0 {
                p.caption("标准模式上面的部分固定。想全部自己排，用它另建一套。")
                p.button("另存一套", copyWorkspace)
            } else {
                p.field("名字", w.name) { n in if !n.trimmingCharacters(in: .whitespaces).isEmpty { ws.change { $0.update(w.id) { $0.name = n } } } }
            }
            if w.id == ws.currentID {
                p.text(w.id == WorkspaceStore.shared.currentID ? "✓ 当前工作区" : "保存后启用", "")
            } else { p.button("设为当前工作区") { ws.currentID = w.id } }
            }
            p.section(w.isSpace ? "三维工具栏的分栏与分组" : "分栏与分组")
            p.toggle("显示工具提示卡片", st.value.toolCards) { st.value.toolCards = $0 }
            p.picker("左侧工具栏", ["展开", "折叠", "单栏"], st.value.toolbarMode.rawValue, segmented: true) { st.value.toolbarMode = .init(rawValue: $0) ?? .folded }
            p.layout(w) { op in self.layoutOp(op, workspace: w.id) }
            p.caption("一个虚线框是一组。拖动图标换组，拖到某个图标上插在它前面，拖到 + 另起一组；拖到右边“未用的工具”就从工具栏去掉（快捷键仍然可用）。鼠标停在图标上显示名字。点右下角“保存设置”后生效。")
        }
        return p
    }

    /// 设置页分栏编辑的一条指令（网页里拖动、改名、增删分栏）
    func layoutOp(_ json: String, workspace id: String) {
        struct Op: Codable { var op: String, t: String?, kind: String?, s: Int?, g: Int?, before: String?, name: String?, d: Int? }
        guard let o = try? JSONDecoder().decode(Op.self, from: Data(json.utf8)) else { return }
        let ws = settingsSession.workspaces
        if o.op == "reset" { ws.change { $0.update(id) { $0.sections = nil } }; return }
        ws.change { st in
            st.update(id) { w in
                let si = o.s ?? 0
                if w.fixedSections > 0 {
                    if ["rename", "moveSection", "addSection"].contains(o.op) { return }
                    if o.op == "removeSection", si < w.fixedSections { return }
                }
                switch o.op {
                case "move":
                    guard let t = o.t else { return }
                    switch o.kind {
                    case "group": w.moveTool(t, to: .group(o.s ?? 0, o.g ?? 0, before: o.before))
                    case "new": w.moveTool(t, to: .newGroup(o.s ?? 0))
                    default: w.moveTool(t, to: .pool)
                    }
                case "rename": w.renameSection(o.s ?? 0, o.name ?? "")
                case "moveSection": w.moveSection(o.s ?? 0, by: o.d ?? 0)
                case "removeSection": w.removeSection(o.s ?? 0)
                case "addSection": w.addSection()
                default: break
                }
            }
        }
    }

    func resetSettingsPage() {
        let d = AppSettings(), st = settingsSession.settings
        func r<T>(_ kp: WritableKeyPath<AppSettings, T>) { st.value[keyPath: kp] = d[keyPath: kp] }
        switch settingsPage {
        case Self.stylePage: r(\.stylePresets); r(\.newLook)
        case 0: r(\.appearance); r(\.returnToSelect); r(\.deleteKeepsChildren); r(\.showInspector); r(\.checksUpdates); r(\.showCoordinates); r(\.showCommandInput)
            r(\.toolbarAssistant); r(\.toolbarExport); r(\.toolbarHelp); r(\.toolbarInspector); r(\.toolbarMotion); r(\.toolbarFolded); r(\.toolbarSingle); r(\.toolNames); r(\.toolCards); r(\.visualFormula)
        case 1: r(\.latexMacros); r(\.tikzPreamble); r(\.pointDots); r(\.labelPoints); r(\.labelLines); r(\.labelCircles); r(\.labelFunctions); r(\.labelAngles); r(\.labelAuto); r(\.labelSize); r(\.textWeight); r(\.functionLabelsFollowView)
        case 2: r(\.axesFinite); r(\.newGrid); r(\.newFrame)
        case 3: r(\.creationStyles); r(\.polygonColor); r(\.polygonFill); r(\.polygonWidth); r(\.polygonDash); r(\.polygonPattern); r(\.polygonMarks); r(\.rotateKeepsOriginal); r(\.rotateMarksAngle); r(\.solidKeepsShape); r(\.extensionDash); r(\.inkMode); r(\.inkColor); r(\.highlighterColor); r(\.inkWidth)
        case 4: r(\.rulerUnit); r(\.mmPerUnit); r(\.fixedEEScale); r(\.eeFollowZoom); r(\.wsdLineWidth); r(\.eeLabelSize); r(\.limitLowerView); r(\.lineWidthUnit); r(\.newBackground); r(\.exportBlack); r(\.exportBackground); r(\.exportButtons); r(\.copyFormat)
        case 5:
            r(\.alignmentGrid); r(\.snapGrid); r(\.snapAxes); r(\.snapAlign); r(\.snapAttach); r(\.snapStrength); r(\.smartSnap); r(\.smartRelations); r(\.relationKey); r(\.directionKey); r(\.pauseKey)
        default: break
        }
    }
    /// 改快捷键；stored 为空是清除，nil 是恢复默认
    func assign(_ id: String, _ stored: String?) {
        guard let a = ShortcutAction.byID[id] else { return }
        let c = stored.map { KeyCombo(stored: $0) } ?? a.defaultCombo
        shortcutNotice = nil
        switch settingsSession.shortcuts.assign(c, to: a) {
        case .done: if let c, case .overrides(let why) = c.verdict { shortcutNotice = (a.id, why, false) }
        case .forbidden(let why): shortcutNotice = (a.id, why, true)
        case .conflict(let o):
            confirm("\(c?.display ?? "") 已经用于“\(o.title)”", "改过来之后，原来的动作就没有快捷键了。", "改给“\(a.title)”") { _ = self.settingsSession.shortcuts.assign(c, to: a, replacing: true) }
        }
        uiDirty = true
    }

    // MARK: 说明

    struct HelpItem: Codable { var title: String, icon: String, key: String, steps: [String], tips: [String], tool: String }
    struct HelpGroup: Codable { var title: String, items: [HelpItem], intro = false }
    var help: [HelpGroup] {
        if space != nil {
            let intro = [HelpItem(title: "三维画板", icon: "", key: "", steps: [], tips: HelpTopic.space.lines, tool: "")]
            let toolGroups = SpaceTool.defaultLayout.map { sec in
                HelpGroup(title: sec.name, items: sec.groups.flatMap { $0 }.map { t in
                    HelpItem(title: t.title, icon: t.rawValue, key: t.defaultKey?.uppercased() ?? "", steps: t.hint(step: 1) == t.hint(step: 0) || [.plane, .section].contains(t) ? [t.hint(step: 0)] : [t.hint(step: 0), t.hint(step: 1)], tips: [], tool: t.rawValue)
                })
            }
            return [HelpGroup(title: "入门", items: intro, intro: true)] + toolGroups
        }
        let s = ShortcutStore.shared
        let keys = Tool.allCases.compactMap { t in s.combo(t).map { "\($0.display) \(t.title)" } } + EditorCommand.allCases.filter { !self.unsupported.contains($0) }.compactMap { c in s.combo(c).map { "\($0.display) \(c.title)" } }
        let topics = HelpTopic.all.filter { native || $0.id != "assistant" }.map { ($0.title, $0.lines) } + [("快捷键", ["在 设置（⌘,）→ 快捷键 里可以全部自定义"] + keys + ["⌘Z 撤销　⇧⌘Z 重做"])]
        let intro = HelpTopic.intro.filter { native || !$0.id.hasSuffix("-ai") }
            .map { HelpItem(title: $0.title, icon: "", key: "", steps: [], tips: $0.lines, tool: "") }
        return [HelpGroup(title: "入门", items: intro, intro: true)] + Tool.groups.enumerated().map { i, g in
            HelpGroup(title: Tool.groupTitles[i], items: g.map { t in HelpItem(title: t.title, icon: t.rawValue, key: s.combo(t)?.display ?? "", steps: t.help.steps, tips: t.help.tips, tool: t.rawValue) })
        } + [HelpGroup(title: "通用功能", items: topics.map { HelpItem(title: $0.0, icon: "", key: "", steps: [], tips: $0.1, tool: "") })]
    }
}

extension UserDefaults { var hasStash: Bool { data(forKey: "stash") != nil } }
