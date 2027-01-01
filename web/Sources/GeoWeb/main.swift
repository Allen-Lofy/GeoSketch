// 网页调用的入口
import AppKit
import SwiftUI
import UniformTypeIdentifiers
import GeoKernel
import GeoMCP

struct PaletteSection: Codable { var name: String, groups: [[String]] }

@MainActor
final class WebApp {
    let editor: EditorModel
    /// 三维画板模式时的编辑器；非空表示当前处于三维画板模式，二维 EditorModel 不参与
    var space: SpaceEditorModel?
    var is3D: Bool { space != nil }
    private var spaceSubs = Set<AnyCancellable>()
    /// 设置页的草稿：点“保存”才生效（见 SettingsSession）
    lazy var settingsSession: SettingsSession = {
        let s = SettingsSession()
        s.extras = [WebAIDraft(app: self)]
        return s
    }()
    let undo = UndoManager()
    let templates = WebTemplates()
    var canvasDirty = true, uiDirty = true
    // 属性栏指向的对象只影响绘图。写入 editor.hover 会触发属性栏刷新，又让鼠标移入新建的行。
    var inspectorHover: UUID?
    var sheet: SheetModel? { didSet { uiDirty = true } }
    /// 等网页拿去写剪贴板的图（三视图、平面展开图），和它的名字
    var figure: (sketch: Sketch, what: String)?
    /// 上次送给二维画板的场景
    var scenesSent: [SpaceScene] = []
    /// 要在三维画板里打开的场景：网页看到 openSceneRequest 变了就来取
    var openScene: SpaceScene? { didSet { if openScene != nil { openSceneRequest += 1 } } }
    var openSceneRequest = 0
    /// 撤销以后要和开着的三维画板再对一遍
    var followAsk = 0
    /// 三视图窗口里的预览
    var figurePreview: Sketch?
    var surfacePreview: (SpaceEditorModel, SpaceDefinition)?

    // MARK: 录 MP4（WebCodecs 编码，见 site/video.js）
    struct VideoJob { var player: EditorModel; var frames: Int; var fps: Int; var w: Int; var h: Int; var size: CGSize; var background: RGBA; var name: String }
    /// 对话框里点了“录制”：加一，网页看到后开始（videoBegin）
    var videoRequest = 0
    var videoOptions = AnimationPlayback.Options()
    /// 从时间轴的开头录
    var videoFromStart = true
    private var video: VideoJob?
    private var clip: (clip: SpaceClip, fps: Int)?
    /// 上一次录的：秒数、像素、动的对象（AI 助手回给模型）
    struct VideoInfo: Codable { var seconds: Double; var w: Int; var h: Int; var names: String }
    var lastVideoInfo = VideoInfo(seconds: 0, w: 0, h: 0, names: "")

    /// 开始录：按现在的画面（范围、大小）建一个只在内存里走动画的编辑器
    func videoBegin() -> [String: Double]? {
        if let space {
            let clip = SpaceClip(space), o = videoOptions, delay = AnimationPlayback.gifDelay(o.fps)
            guard !clip.scene.tracks.isEmpty else { return nil }
            let fps = o.gif ? 100 / delay : min(60, max(1, o.fps)), (w, h) = AnimationPlayback.pixelSize(clip.size, scale: o.scale)
            let seconds = min(AnimationPlayback.maxSeconds, max(0.1, o.seconds ?? clip.length))
            self.clip = (clip, fps)
            lastVideoInfo = VideoInfo(seconds: seconds, w: w, h: h, names: space.tracks.map(space.trackName).joined(separator: "、"))
            return ["frames": max(1, (seconds * Double(fps)).rounded()), "fps": Double(fps), "w": Double(w), "h": Double(h),
                    "pw": clip.size.width, "ph": clip.size.height, "gif": o.gif ? Double(delay) : 0]
        }
        let s = videoFromStart && editor.timelineOrigin != nil ? editor.sketchAtTimelineStart : editor.sketch, size = editor.viewSize, o = videoOptions
        let ids = o.objects ?? AnimationPlayback.defaultObjects(s)
        guard !ids.isEmpty else { return nil }
        let gifDelay = AnimationPlayback.gifDelay(o.fps), fps = o.gif ? 100 / gifDelay : min(60, max(1, o.fps))
        let seconds = min(AnimationPlayback.maxSeconds, max(0.1, o.seconds ?? AnimationPlayback.naturalDuration(s, size: size, options: o)))
        let (w, h) = AnimationPlayback.pixelSize(size, scale: o.scale)
        video = VideoJob(player: AnimationPlayback.player(s, size: size, ids: ids, options: o), frames: max(1, Int((seconds * Double(fps)).rounded())),
                         fps: fps, w: w, h: h, size: size, background: s.background, name: "")
        lastVideoInfo = VideoInfo(seconds: Double(video!.frames) / Double(fps), w: w, h: h, names: s.objects.filter { ids.contains($0.id) }.map(\.name).joined(separator: "、"))
        return ["frames": Double(video!.frames), "fps": Double(fps), "w": Double(w), "h": Double(h), "pw": size.width, "ph": size.height, "gif": o.gif ? Double(gifDelay) : 0]
    }

    /// 第 i 帧的绘制指令（i > 0 时先走一帧）。画布坐标：画面大小（点），网页按像素大小缩放
    func videoFrame(_ i: Int) -> CGContext? {
        if let clip {
            let c = CGContext()
            clip.clip.draw(at: Double(i) / Double(clip.fps), in: c)
            return c
        }
        guard let v = video else { return nil }
        if i > 0 { v.player.recordingStep(dt: 1 / Double(v.fps)) }
        let c = CGContext()
        AnimationPlayback.draw(v.player, background: v.background, size: v.size, in: c)
        return c
    }

    func videoEnd() { clip = nil; video?.player.stopAllAnimations(); video = nil }

    private var sheetCache: SheetModel?
    /// 样式页：选中哪套、展开了哪几类；小样的版本号
    var styleID = StylePreset.plainID, styleOpen: Set<StyleClass> = [], prefsRequest = 0
    var styleVersions: [String: (StylePreset, StylePreset, Int)] = [:], styleCount = 0
    var settingsPage = 0, shortcutQuery = "", shortcutNotice: (id: String, text: String, bad: Bool)?
    var workspaceID = WorkspaceStore.shared.currentID
    /// “存为模板”里的预览
    var draft: SketchTemplate?, draftVersion = 0
    var copyText: String?
    // AI 助手（AI.swift）
    /// 反馈问题里附带的版本、系统（网页告诉我们：版本|浏览器信息）
    var platform = "网页版|"
    var native = false, nativeExe = "", aiBoard: (any AssistantBoard)?, aiAfter: AssistantState?, aiModels: [String] = [], aiCheck = 0, aiFind = 0, pluginPick = 0, pluginExport = (templates: false, styles: false, workspace: false), conditionProblem: (Set<UUID>, String)?, paramProblem: (String, String)?, updateCheck = 0, ollama = Ollama.State.checking, aiNote: (String, Bool)?, aiSteps: [String] = []
    private var subs = Set<AnyCancellable>()
    private var panels: [String: Panel] = [:]
    private var menu: [MenuEntry] = []

    init() {
        editor = EditorModel(document: SketchDocument.fresh())
        editor.undoManager = undo
        editor.inputArea = InputArea(editor)
        undo.onChange = { [weak self] in self?.uiDirty = true }
        let touch = { [weak self] (_: ()) in self?.canvasDirty = true; self?.uiDirty = true }
        editor.objectWillChange.sink(touch).store(in: &subs)
        // 拖动、动画时画板每帧都变，属性栏限速刷新（见 EditorModel.canvasChanged）
        editor.canvasChanged.sink { [weak self] _ in self?.canvasDirty = true }.store(in: &subs)
        editor.status.objectWillChange.sink { [weak self] _ in self?.uiDirty = true }.store(in: &subs)
        SettingsStore.shared.objectWillChange.sink(touch).store(in: &subs)
        ShortcutStore.shared.objectWillChange.sink(touch).store(in: &subs)
        PluginStore.shared.objectWillChange.sink(touch).store(in: &subs)
        WorkspaceStore.shared.objectWillChange.sink(touch).store(in: &subs)
        Exporter.download = { [weak self] n, t, d in self?.download(n, t, d) }
        editor.refreshFollowing = { [weak self] in if self?.editor.hasFollowing == true { self?.followAsk += 1 } }
        editor.openSpaceScene = { [weak self] s in self?.openScene = s; self?.uiDirty = true }
        editor.openSpaceFigure = { [weak self] id in
            guard let self, let s = self.editor.sceneToEdit(id) else { return }
            self.editor.openSpaceScene?(s)
        }
    }
    func download(_ name: String, _ type: String, _ d: Data) {
        let b = Array(d)
        withBytes(name) { np, nn in withBytes(type) { tp, tn in b.withUnsafeBufferPointer { hostDownload(np, nn, tp, tn, $0.baseAddress, Int32($0.count)) } } }
    }

    var currentSheet: SheetModel? {
        if let sheet { return sheet }
        if let sp = space {
            if let r = sp.editRequest {
                if sheetCache?.id != "slabel" + r.id.uuidString { sheetCache = spaceLabelSheet(r, sp) }
                return sheetCache
            }
            if let a = sp.activeSheet {
                let sid = spaceSheetCacheID(a)
                if sheetCache?.id != sid { sheetCache = spaceSheetModel(a, sp, self) }
                return sheetCache
            }
            sheetCache = nil
            return nil
        }
        let target = editor.pictureSession?.editor ?? editor
        if let r = target.editRequest {
            if sheetCache?.id != "label" + r.id.uuidString { sheetCache = labelSheet(r, target) }
            return sheetCache
        }
        if let a = editor.activeSheet {
            if sheetCache?.id != a.id { sheetCache = sheetModel(a, editor, self) }
            return sheetCache
        }
        sheetCache = nil
        return nil
    }

    // MARK: 状态

    struct SheetState: Codable { var id, title, ok: String, wide, enabled, hasOK: Bool, hasCancel: Bool = true, rows: [Row] }
    struct SpaceSceneTab: Codable { var id, name: String }
    struct SpaceState: Codable {
        var preset: String
        var perspective: Bool
        var showAxes: Bool
        var showGrid: Bool
        var scenes: [SpaceSceneTab]
        var currentScene: Int
    }
    struct State: Codable {
        var tool, hint, coord: String, zoom: Int, undo, redo, smart, animating, traced: Bool, cursor: String, selected, objects: Int
        /// 动画控制条：有暂停的动画、全部动画的速度倍数
        var paused = false, rate = 1.0
        /// 右侧栏的标题（选中了什么）；点了属性栏里的“模板”就加一
        var sideTitle = "", templatesAsk = 0
        /// 设置页有没保存的改动
        var settingsDirty = false, exportBlack = false
        var properties = 0
        /// 运动控制台（打开时才有）
        var motion: [Row]? = nil
        var groups: [[String]], workspace: String, background: String
        /// 工具栏的分栏（名字 + 分组）；folded：折叠，每组只显示一个
        var sections: [PaletteSection] = [], folded = false, single = false, toolNames = false, toolCards = true, shortcutRevision = 0
        var inspector: [Row], templates: [Row]?, settings: [Row]?, settingsPage: Int
        var commandInput, showInspector, showHidden: Bool, banner: String?, bannerOK: String
        /// 是否显示手写批注、画板上是否有手写批注
        var showInk = true, hasInk = false
        /// 题目栏
        var problem: String? = nil, showProblem = false, problemOn = ProblemFeature.on
        /// 迭代工具选完原象点后，状态栏显示“下一步”按钮
        var iterNext = false
        var sheet: SheetState?, input: InputState?, help: Int
        /// 录 MP4 的请求（加一时网页开始录）
        var videoRequest = 0
        var assistant: Int, sideToggle: Int, aiCheck: Int, aiFind: Int, pluginPick: Int, updateCheck: Int, prefs: Int, toolbar: [String: Bool]
        /// 装、停用插件后加一：网页重新取图标和工具名
        var plugins = 0
        /// 插件程序要运行或要选文件时加一（见 PluginWeb.swift）
        var pluginAsk = 0
        /// 外观：system / light / dark
        var appearance: String
        /// 是否处于三维画板模式，以及三维画板专属状态
        var is3D = false
        var space: SpaceState? = nil
        var openScene = 0, followAsk = 0
        /// 自由变换的数值条（没在变换时没有）
        var transform: TransformState? = nil
        var picture: PictureState? = nil
        /// 浮窗、两边的宽度、只看画布（BoardPanels.swift）
        var panels = BoardPanels.Saved()
        /// 正在管理工具栏
        var manage: ManageState? = nil
    }
    struct ManageState: Codable {
        /// 每栏的格子（空栏也在）；前 fixed 栏不能动；before：前面那一格的第一个工具
        var sections: [[[String]]], fixed: Int, fixedTools: [String], before: [String: String], pool: [String], undo, restore: Bool
    }
    private func manageState(space: Bool) -> ManageState? {
        let ws = WorkspaceStore.shared
        guard ws.managing else { return nil }
        let w = space ? ws.state.spaceBar : ws.current, secs = w.layout(single: SettingsStore.shared.value.toolbarSingle).map(\.groups)
        var before: [String: String] = [:]
        for g in secs.joined() { if let b = ws.cell(before: g, space: space) { before[g[0]] = b[0] } }
        return ManageState(sections: secs, fixed: w.fixedSections > 0 ? secs.count - 1 : 0, fixedTools: w.tools.filter(w.isFixed), before: before,
                           pool: space ? w.available.map(\.id).filter { !w.tools.contains($0) } : [], undo: ws.canUndo, restore: ws.canRestoreCurrent(space: space))
    }
    struct PictureState: Codable {
        var tools: [String], active: String, hint: String, controls: [Row]
        var undo, redo, edited: Bool
    }
    struct TransformState: Codable { var w, h, a: String, linked, canRotate: Bool }
    var templatesAsk = 0
    var wantsTemplates = false, wantsSettings = false

    func state() -> State {
        panels = [:]
        if let sp = space {
            return spaceState(sp)
        }
        let ins = buildInspector(editor, self)
        panels["i"] = ins
        var tr: [Row]?, gr: [Row]?
        if wantsTemplates { let p = buildTemplates(); panels["t"] = p; tr = p.rows }
        if wantsSettings { let p = buildSettings(); panels["g"] = p; gr = p.rows }
        var ss: SheetState?
        if let m = currentSheet {
            let p = Panel("s" + m.id.hashKey)
            m.build(p)
            panels["s"] = p
            ss = SheetState(id: m.id, title: m.title, ok: m.okTitle, wide: m.wide, enabled: m.enabled(), hasOK: m.ok != nil, hasCancel: m.hasCancel, rows: p.rows)
        }
        let w = WorkspaceStore.shared.shown
        let st = editor.status
        var state = State(tool: editor.tool.rawValue, hint: st.smartHint ?? st.message ?? editor.hint,
                     coord: SettingsStore.shared.value.showCoordinates ? st.coordinate.map { "$x$: " + String(format: "%.2f", $0.x) + "   $y$: " + String(format: "%.2f", $0.y) } ?? "" : "",
                     zoom: Int((editor.sketch.view.scale / 50 * 100).rounded()), undo: undo.canUndo || editor.inputArea?.draft != nil, redo: undo.canRedo, smart: st.smartHint != nil,
                     animating: !editor.animating.isEmpty, traced: !editor.traced.isEmpty, cursor: cursor, selected: editor.selection.count, objects: editor.sketch.objects.count,
                     groups: Tool.groups.map { $0.filter(w.contains).map(\.rawValue) }.filter { !$0.isEmpty }, workspace: w.name, background: "#" + editor.sketch.background.hex,
                     inspector: ins.rows, templates: tr, settings: gr, settingsPage: settingsPage,
                     commandInput: SettingsStore.shared.value.showCommandInput, showInspector: SettingsStore.shared.value.showInspector, showHidden: editor.showHidden,
                     banner: banner.0, bannerOK: banner.1, sheet: ss, input: editor.inputArea.flatMap(inputState), help: editor.helpRequest,
                     assistant: editor.assistantRequest, sideToggle: editor.inspectorRequest, aiCheck: aiCheck, aiFind: aiFind, pluginPick: pluginPick, updateCheck: updateCheck, prefs: prefsRequest,
                     toolbar: ["ai": native && SettingsStore.shared.value.toolbarAssistant, "export": SettingsStore.shared.value.toolbarExport,
                               "help": SettingsStore.shared.value.toolbarHelp, "motion": SettingsStore.shared.value.toolbarMotion, "side": SettingsStore.shared.value.toolbarInspector],
                     appearance: SettingsStore.shared.value.appearance.rawValue)
        if let session = editor.pictureSession, let mode = session.editor.imageEdit {
            let d = session.editor, p = Panel("picture")
            if mode.brush {
                p.number("粗细", d.pictureDiameter, 1...90, step: 1, unit: "px", decimals: 0) { d.pictureDiameter = $0 }
            }
            if mode != .crop && mode != .pick {
                let ink = mode == .pen || mode == .marker
                p.color(ink ? "笔色" : d.imagePaint == nil ? "自动底色" : "指定底色", d.pictureColor, alpha: false) { d.pictureColor = $0 }
                if !ink { p.button("自动取色") { d.imagePaint = nil } }
            }
            panels["picture"] = p
            state.picture = PictureState(tools: PictureTool.available.map(\.rawValue), active: mode.rawValue,
                hint: mode.hint, controls: p.rows, undo: session.undo.canUndo, redo: session.undo.canRedo,
                edited: d.picture?.1.edited == true)
        }
        state.panels = BoardPanels.shared.value; state.manage = manageState(space: false)
        state.sideTitle = editor.sidebarTitle; state.templatesAsk = templatesAsk; state.toolNames = SettingsStore.shared.value.toolNames
        state.properties = editor.revealProperties
        state.exportBlack = SettingsStore.shared.value.exportBlack
        state.paused = !editor.pausedAnimations.isEmpty
        state.sections = w.layout(single: SettingsStore.shared.value.toolbarSingle).map { PaletteSection(name: $0.name, groups: $0.groups.map { $0.filter { Tool(rawValue: $0) != nil } }.filter { !$0.isEmpty }) }.filter { !$0.groups.isEmpty }
        state.folded = SettingsStore.shared.value.toolbarFolds; state.single = SettingsStore.shared.value.toolbarSingle
        state.toolCards = SettingsStore.shared.value.toolCards
        state.plugins = PluginStore.shared.revision
        state.pluginAsk = PluginHost.askCount
        if gr != nil { state.settingsDirty = settingsSession.dirty }
        state.videoRequest = videoRequest
        state.openScene = openSceneRequest
        state.followAsk = followAsk
        if editor.showMotionConsole { let p = buildMotion(); panels["m"] = p; state.motion = p.rows } else { panels["m"] = nil }
        state.rate = editor.animationRate
        state.showInk = editor.showInk
        state.problem = editor.sketch.problem; state.showProblem = editor.showsProblem
        state.hasInk = editor.hasInk
        state.iterNext = editor.canAdvanceIteration
        state.transform = editor.freeTransform.map {
            func f(_ v: Double) -> String { AxesLayoutFormat.format(v, decimals: 1) }
            return TransformState(w: f($0.factor.x * 100), h: f($0.factor.y * 100), a: f($0.degrees), linked: $0.linked, canRotate: $0.canRotate)
        }
        return state
    }
    private var banner: (String?, String) {
        guard let id = (space?.sketch ?? editor.sketch).templateID else { return (nil, "") }
        guard let t = templates.find(id) else { return ("这个画板关联的模板已被删除", "另存为新模板") }
        return ((templates.isBuiltin(t) ? "正在编辑内置模板" : "正在编辑模板") + "“\(t.name)”：修改完成后点“保存到模板”" + (templates.isBuiltin(t) ? "（可在模板库 ⋯ 菜单中恢复默认）" : ""), "保存到模板")
    }
    private var cursor: String {
        if editor.freeTransform != nil { return editor.freeTransformCursor(at: editor.mouseScreen) }
        switch editor.tool {
        case .select: if let h = editor.hover, let o = editor.sketch[h], o.kind == .button || (o.kind != .axes && !o.locked) { return "pointer" }; return editor.overAxisText ? "move" : "default"
        case .text: return "text"
        default: return "crosshair"
        }
    }
    /// 三维画板的光标样式
    private func spaceCursor(_ sp: SpaceEditorModel) -> String {
        switch sp.drag {
        case .rotate?, .pan?: return "grabbing"
        default: break
        }
        switch sp.tool {
        case .select: return sp.hover != nil ? "pointer" : "default"
        case .text: return "text"
        default: return "crosshair"
        }
    }
    /// 三维画板模式下的界面状态（二维 EditorModel 不参与）
    private func spaceState(_ sp: SpaceEditorModel) -> State {
        let ins = buildSpaceInspector(sp, self)
        panels["i"] = ins
        var tr: [Row]?, gr: [Row]?
        if wantsTemplates { let p = buildTemplates(); panels["t"] = p; tr = p.rows }
        if wantsSettings { let p = buildSettings(); panels["g"] = p; gr = p.rows }
        var ss: SheetState?
        if let m = currentSheet {
            let p = Panel("s" + m.id.hashKey)
            m.build(p)
            panels["s"] = p
            ss = SheetState(id: m.id, title: m.title, ok: m.okTitle, wide: m.wide, enabled: m.enabled(), hasOK: m.ok != nil, hasCancel: m.hasCancel, rows: p.rows)
        }
        let s = sp.scene
        let board = sp.board
        let settings = SettingsStore.shared.value
        var st = State(
            tool: sp.tool.rawValue,
            hint: sp.status.smartHint ?? sp.status.message ?? sp.hint,
            coord: "",
            zoom: Int((sp.view.scale / SpaceEditorModel.baseScale * 100).rounded()),
            undo: undo.canUndo,
            redo: undo.canRedo,
            smart: false,
            animating: false,
            traced: false,
            cursor: spaceCursor(sp),
            selected: sp.selection.count,
            objects: s.objects.count,
            groups: [],
            workspace: "",
            background: "#FFFFFF",
            inspector: ins.rows,
            templates: tr,
            settings: gr,
            settingsPage: settingsPage,
            commandInput: false,
            showInspector: settings.showInspector,
            showHidden: false,
            banner: banner.0,
            bannerOK: banner.1,
            sheet: ss,
            input: nil,
            help: editor.helpRequest,
            assistant: editor.assistantRequest,
            sideToggle: editor.inspectorRequest,
            aiCheck: aiCheck, aiFind: aiFind, pluginPick: pluginPick, updateCheck: updateCheck, prefs: prefsRequest,
            toolbar: [
                "ai": native && settings.toolbarAssistant,
                "export": settings.toolbarExport,
                "help": settings.toolbarHelp,
                "motion": settings.toolbarMotion,
                "side": settings.toolbarInspector
            ],
            appearance: settings.appearance.rawValue
        )
        st.problem = sp.sketch.problem; st.showProblem = sp.showsProblem
        st.sections = WorkspaceStore.shared.state.spaceBar.spaceLayout.map { sec in
            PaletteSection(name: sec.name, groups: sec.groups.map { $0.map(\.rawValue) })
        }
        st.folded = settings.toolbarFolds; st.single = settings.toolbarSingle; st.panels = BoardPanels.shared.value; st.manage = manageState(space: true)
        st.templatesAsk = templatesAsk
        let picked = sp.selectedObjects
        st.sideTitle = picked.isEmpty ? s.name : picked.count == 1 ? picked[0].name : "选中了 \(picked.count) 个"
        st.toolCards = settings.toolCards
        st.shortcutRevision = ShortcutStore.shared.revision
        if gr != nil { st.settingsDirty = settingsSession.dirty }
        st.videoRequest = videoRequest
        st.is3D = true
        if sp.showMotion { let p = buildSpaceMotion(sp); panels["m"] = p; st.motion = p.rows } else { panels["m"] = nil }
        st.space = SpaceState(
            preset: sp.view.preset?.rawValue ?? "",
            perspective: sp.view.projection != .parallel,
            showAxes: s.axes.showAxes,
            showGrid: s.axes.showGrid,
            scenes: board.scenes.map { SpaceSceneTab(id: $0.id.uuidString, name: $0.name) },
            currentScene: sp.currentSceneIndex
        )
        return st
    }
    /// 运动控制台：第一行管全部，下面每个对象一行（和 Mac 版的 MotionConsole 一样）
    func buildMotion() -> Panel {
        let p = Panel("m"), e = editor
        let objs = e.motionObjects
        var head: [(String, () -> Void)] = []
        if e.animating.isEmpty {
            if !objs.isEmpty { head.append(("▶ 全部播放", { e.playAllMotion() })) }
            if !e.pausedAnimations.isEmpty { head.append(("单步", { e.stepAnimations() })) }
        } else {
            head.append(("⏸ 全部暂停", { e.pauseAnimations() }))
        }
        if !e.animating.isEmpty || !e.pausedAnimations.isEmpty { head.append(("⏹ 停止", { e.stopAllAnimations() })) }
        let rates = [0.25, 0.5, 1, 2, 4]
        let next = rates.first { $0 > e.animationRate + 1e-9 } ?? rates[0]
        head.append(("×" + AxesLayoutFormat.format(e.animationRate, decimals: 2), { e.animationRate = next }))
        let adding = e.animatableSelection.filter { $0.animation == nil }
        if !adding.isEmpty { head.append(("＋ 添加所选", { e.addToMotionConsole(adding.map(\.id)) })) }
        if !objs.isEmpty { head.append(("录制", { e.activeSheet = .recordVideo })) }
        head.append(("收起", { e.showMotionConsole = false }))
        p.buttons(head, label: "运动控制台")
        if objs.isEmpty { p.caption("选中线上、圆上、曲线上的点或滑块，点“＋ 添加所选”。") }
        for o in objs {
            let spec = o.animation ?? AnimationSpec()
            let slider = Animator.isSlider(o.definition)
            let around = !slider && e.animatesAround(o)
            let dir = spec.direction ?? (around ? .forward : .bounce)
            let dirs = AnimationSpec.Direction.allCases
            func set<T>(_ kp: WritableKeyPath<AnimationSpec, T>, _ v: T, _ a: String) { e.animationBinding(o.id, kp, action: a).wrappedValue = v }
            let presets = AnimationSpec.presets
            let k = presets.firstIndex { abs($0.speed - spec.speed) < 1e-9 }
            let speedTitle = k.map { presets[$0].title } ?? "×" + AxesLayoutFormat.format(spec.speed, decimals: 2)
            let nextSpeed = presets[k.map { ($0 + 1) % presets.count } ?? 0].speed
            p.buttons([
                (e.animating.contains(o.id) ? "⏸" : "▶", { e.toggleAnimation(o.id) }),
                ("速度：" + speedTitle, { set(\.speed, nextSpeed, "动画速度") }),
                (e.directionTitle(dir, around: around), { set(\.direction, dirs[(dirs.firstIndex(of: dir)! + 1) % dirs.count], "动画方向") }),
                (spec.once ? "只播一次 ✓" : "只播一次", { set(\.once, !spec.once, "只播放一次") }),
                (spec.autoplay ? "自动播放 ✓" : "自动播放", { set(\.autoplay, !spec.autoplay, "自动播放") }),
                ("移出", { e.removeFromMotionConsole(o.id) }),
            ], label: o.name)
        }
        return p
    }

    func act(_ key: String, _ value: String) {
        FieldCommit.flush()
        for p in panels.values { if let f = p.actions[key] { f(value); break } }
        canvasDirty = true; uiDirty = true
    }
    func sheetOK() { guard let m = currentSheet, m.enabled(), let f = m.ok else { return }; m.close(); sheetCache = nil; f(); canvasDirty = true; uiDirty = true }
    func sheetCancel() {
        if space != nil {
            currentSheet?.close(); sheetCache = nil
            uiDirty = true
            return
        }
        let wasIter: Bool = { if case .iteration = editor.activeSheet { return true }; return false }()
        currentSheet?.close(); sheetCache = nil
        if wasIter { editor.cancelIterationDraft() }
        uiDirty = true
    }

    // MARK: 菜单

    struct MenuItem: Codable { var t: String, sep, on: Bool, c: String, sub: [MenuItem]?, off = false, clipboard: String? = nil }
    private func describe(_ es: [MenuEntry]) -> [MenuItem] {
        es.map { e in
            switch e.kind {
            case .separator: MenuItem(t: "", sep: true, on: false, c: "", sub: nil)
            case .submenu(let s): MenuItem(t: e.title, sep: false, on: false, c: "", sub: describe(s))
            case .action: MenuItem(t: e.title, sep: false, on: e.checked, c: e.swatch.map { "#" + $0.hex } ?? "", sub: nil, off: !e.enabled, clipboard: e.clipboard?.rawValue)
            }
        }
    }
    var skippedSpaceMenu = false
    func openMenu(_ x: Double, _ y: Double) -> [MenuItem] { let p = CGPoint(x: x, y: y); menu = space?.contextMenu(at: p) ?? editor.contextMenu(at: p); return describe(menu) }
    func pick(_ path: [Int]) {
        var list = menu
        for (d, i) in path.enumerated() {
            guard list.indices.contains(i), list[i].enabled else { return }
            switch list[i].kind {
            case .submenu(let s): list = s
            case .action(let f): if d == path.count - 1 { f() }
            case .separator: return
            }
        }
        canvasDirty = true; uiDirty = true
    }

    // MARK: 文件

    var json: Data {
        let e = JSONEncoder()
        e.outputFormatting = [.prettyPrinted, .sortedKeys]
        return (try? e.encode(space?.sketch ?? editor.sketch)) ?? Data()
    }
    func load(_ s: Sketch) {
        sheet = nil
        sheetCache = nil
        editor.cancelSession()
        editor.closeCurveInput()
        editor.stopAllAnimations()
        if s.space != nil {
            // 有 space 字段：进入三维画板模式，二维 EditorModel 不参与
            space?.cancelSession()
            spaceSubs.removeAll()
            let doc = SketchDocument(sketch: s)
            let sp = SpaceEditorModel(document: doc)
            sp.viewSize = editor.viewSize
            sp.undoManager = undo
            undo.removeAllActions()
            let touch = { [weak self] (_: ()) in self?.canvasDirty = true; self?.uiDirty = true }
            sp.objectWillChange.sink(touch).store(in: &spaceSubs)
            sp.canvasChanged.sink { [weak self] _ in self?.canvasDirty = true }.store(in: &spaceSubs)
            sp.status.objectWillChange.sink { [weak self] _ in self?.uiDirty = true }.store(in: &spaceSubs)
            space = sp
            canvasDirty = true
            uiDirty = true
            return
        }
        // 打开二维文件：退出三维模式，恢复二维画板
        space?.cancelSession()
        space = nil
        spaceSubs.removeAll()
        editor.tool = .select
        editor.selection = []
        var t = s
        t.ensureAxisLines()
        editor.document.sketch = t
        undo.removeAllActions()
        editor.startAutoplay()
    }
    func thumb(_ id: String, _ w: Double, _ h: Double) -> CGContext? {
        /// 按 176 宽画好再放大，字和线的粗细正常
        func framed(_ width: Double, _ body: (CGContext, CGSize) -> Void) -> CGContext {
            let c = CGContext()
            c.setFillColor(.white)
            c.fill(CGRect(x: 0, y: 0, width: w, height: h))
            c.scaleBy(x: w / width, y: w / width)
            body(c, CGSize(width: width, height: h * width / w))
            return c
        }
        if id.hasPrefix("surface:"), let x = SpaceSurfaceExample.find(String(id.dropFirst(8))) { return framed(176) { x.drawThumbnail(in: $0, size: $1) } }
        if id == "surface", let (e, d) = surfacePreview { return framed(480) { e.drawSurfacePreview(d, in: $0, size: $1) } }
        if let s = (id == "draft" ? draft : UUID(uuidString: id).flatMap(templates.find))?.space { return framed(200) { SpacePreset.draw(s, in: $0, size: $1, shrink: 1) } }
        if id.hasPrefix("style:") || id.hasPrefix("draft-style:") { return styleThumb(id, w, h) }
        if id == "flat" {
            let c = CGContext()
            c.setFillColor(.white)
            c.fill(CGRect(x: 0, y: 0, width: w, height: h))
            if let s = figurePreview { SpaceFlatFigure.draw(s, in: c, size: CGSize(width: w, height: h)) }
            return c
        }
        let s: Sketch
        if id.hasPrefix("solid:"), let k = SolidKind(rawValue: String(id.dropFirst(6))) {
            var spec = SolidSpec(kind: k), x = Sketch()
            if k == .cuboid { spec.width = 3; spec.depth = 3; spec.height = 3 }
            x.addSolid(spec)
            s = x
        } else if id == "draft", let t = draft { s = t.asSketch } else if let t = UUID(uuidString: id).flatMap(templates.find) { s = t.asSketch } else { return nil }
        let l = TemplateThumbnail.layout(s, size: CGSize(width: w, height: h)), c = CGContext()
        c.setFillColor(.white)
        c.fill(CGRect(x: 0, y: 0, width: w, height: h))
        c.scaleBy(x: l.scale, y: l.scale)
        SketchRenderer(sketch: l.sketch, geometry: l.geometry, viewport: l.viewport).draw(in: c)
        return c
    }
}

nonisolated(unsafe) var appInstance: WebApp?
nonisolated(unsafe) var output: [UInt8] = []
nonisolated(unsafe) var opsBuffer: [Double] = []
nonisolated(unsafe) var inputBuffer: UnsafeMutablePointer<UInt8>?

@MainActor var app: WebApp { appInstance! }
func onMain<T>(_ f: @MainActor () -> T) -> T { MainActor.assumeIsolated { f() } }

/// 申请一块内存放传入的数据
@_expose(wasm, "alloc") public func alloc(_ n: Int32) -> UnsafeMutablePointer<UInt8> {
    inputBuffer?.deallocate()
    inputBuffer = .allocate(capacity: max(1, Int(n)))
    return inputBuffer!
}
@_expose(wasm, "outPtr") public func outPtr() -> UnsafePointer<UInt8>? { output.withUnsafeBufferPointer { $0.baseAddress } }
@_expose(wasm, "opsPtr") public func opsPtr() -> UnsafePointer<Double>? { opsBuffer.withUnsafeBufferPointer { $0.baseAddress } }
private func input(_ n: Int32) -> Data { Data(bytes: inputBuffer!, count: Int(n)) }
// 键的顺序要固定：默认每次都是乱的，网页按文字比较“内容变没变”会次次误判，把整个面板重建，
// 鼠标停在可悬停的行上时就成了“重建 → 又触发移入 → 再重建”的闪烁（issue #7）
// 写成静态成员：main.swift 的全局变量在网页的启动方式下不会初始化
private enum Reply { static let encoder = { let e = JSONEncoder(); e.outputFormatting = .sortedKeys; return e }() }
func reply<T: Encodable>(_ v: T) -> Int32 { output = Array((try? Reply.encoder.encode(v)) ?? Data("null".utf8)); return Int32(output.count) }
private func put(_ c: CGContext) -> Int32 { opsBuffer = c.ops; output = Array((try? JSONEncoder().encode(c.strings)) ?? Data("[]".utf8)); return Int32(output.count) }

/// 启动：传入浏览器里存的偏好；mac 表示 Mac 键盘
@_expose(wasm, "boot") public func boot(_ n: Int32, _ mac: Int32) {
    installHost()
    if let d = try? JSONDecoder().decode([String: String].self, from: input(n)) { UserDefaults.standard.storage = d }
    onMain {
        SmartKey.pcKeyboard = mac == 0      // 要在读设置之前
        HelpTopic.settingsInMenuBar = false  // 设置在右上角的按钮
        let a = WebApp()
        appInstance = a
    }
}
@_expose(wasm, "resize") public func resize(_ w: Double, _ h: Double) {
    onMain {
        let size = CGSize(width: w, height: h)
        app.editor.viewSize = size
        app.space?.viewSize = size
        app.canvasDirty = true
    }
}
/// 跑到期的计时；返回 1 画布要重画，2 界面要更新
@_expose(wasm, "tick") public func tick() -> Int32 { WebClock.run(); return onMain { (app.canvasDirty ? 1 : 0) + (app.uiDirty ? 2 : 0) } }

/// 0 按下 1 拖动 2 松开 3 移动 4 离开 5 修饰键变化；mods：1 ⇧ 2 ⌃ 4 ⌥ 8 ⌘；panning：1 平移 2 右键（三维）；坐标 y 向上
@_expose(wasm, "mouse") public func mouse(_ type: Int32, _ x: Double, _ y: Double, _ mods: Int32, _ clicks: Int32, _ panning: Int32) {
    onMain {
        let p = CGPoint(x: x, y: y)
        var m: NSEvent.ModifierFlags = []
        for (b, f) in [(1, NSEvent.ModifierFlags.shift), (2, .control), (4, .option), (8, .command)] where Int(mods) & b != 0 { m.insert(f) }
        let cmd = m.contains(.command) || m.contains(.control)
        if let sp = app.space {
            sp.modifiers = m
            switch type {
            case 0:
                if panning == 2 {
                    app.skippedSpaceMenu = false
                    // 作图途中右键退回一步；否则右键拖动平移
                    if sp.tool != .select, sp.stepBack() { app.skippedSpaceMenu = true; app.canvasDirty = true; app.uiDirty = true; return }
                    sp.mouseDown(at: p, clickCount: Int(clicks), shift: m.contains(.shift), command: cmd, panning: false, right: true)
                } else {
                    sp.mouseDown(at: p, clickCount: Int(clicks), shift: m.contains(.shift), command: cmd, panning: panning != 0, right: false)
                }
            case 1: sp.mouseDragged(to: p, shift: m.contains(.shift))
            case 2: sp.mouseUp(at: p)
            case 3: sp.mouseMoved(to: p)
            case 4: sp.mouseMoved(to: nil)
            case 5: sp.dragShift = m.contains(.shift); sp.refreshSnap()
            default: break
            }
            app.canvasDirty = true
            if type == 0 || type == 2 { app.uiDirty = true }
            return
        }
        let e = app.editor
        e.modifiers = m
        switch type {
        case 0: e.mouseDown(at: p, clickCount: Int(clicks), shift: m.contains(.shift), command: cmd, panning: panning != 0)
        case 1: e.mouseDragged(to: p)
        case 2: e.mouseUp(at: p)
        case 3: e.mouseMoved(to: p)
        case 4: e.mouseMoved(to: nil)
        default: break
        }
        app.canvasDirty = true
    }
}
@_expose(wasm, "pan") public func pan(_ dx: Double, _ dy: Double) {
    onMain {
        if let sp = app.space { sp.pan(byScreen: CGSize(width: dx, height: dy)) }
        else { app.editor.pan(byScreen: CGSize(width: dx, height: dy)) }
        app.canvasDirty = true; app.uiDirty = true
    }
}
@_expose(wasm, "zoom") public func zoom(_ f: Double, _ x: Double, _ y: Double) {
    onMain {
        if let sp = app.space { sp.zoom(by: f, around: CGPoint(x: x, y: y)) }
        else { app.editor.zoom(by: f, around: CGPoint(x: x, y: y)) }
        app.canvasDirty = true; app.uiDirty = true
    }
}

/// 图片编辑器有独立画布，鼠标和绘制都只交给草稿。
@_expose(wasm, "pictureRender") public func pictureRender(_ w: Double, _ h: Double) -> Int32 {
    onMain {
        let c = CGContext()
        if let session = app.editor.pictureSession {
            let size = CGSize(width: w, height: h)
            if session.editor.viewSize != size { session.resize(size) }
            CGContext.current = c
            session.draw(in: c)
            CGContext.current = nil
        }
        return put(c)
    }
}

@_expose(wasm, "pictureMouse") public func pictureMouse(_ type: Int32, _ x: Double, _ y: Double) {
    onMain {
        guard let session = app.editor.pictureSession, session.editor.editRequest == nil else { return }
        let e = session.editor, p = CGPoint(x: x, y: y)
        switch type {
        case 0: _ = e.pictureDown(p)
        case 1: e.pictureMove(p)
        case 2:
            e.pictureUp(p)
            if e.imageEdit == .crop { session.resize(e.viewSize) }
            app.uiDirty = true
        case 3: e.mouseScreen = p
        case 4: e.mouseScreen = nil
        default: e.pictureDrag = nil; e.mouseScreen = nil
        }
    }
}

/// 画一帧：返回文字表的长度，指令在 opsPtr
@_expose(wasm, "render") public func render() -> Int32 {
    onMain {
        let c = CGContext()
        app.canvasDirty = false
        CGContext.current = c
        if let sp = app.space {
            c.setFillColor(.white)
            c.fill(CGRect(origin: .zero, size: sp.viewSize))
            sp.drawCanvas(in: c)
            CGContext.current = nil
            return put(c)
        }
        let e = app.editor
        c.setFillColor(e.sketch.background.cgColor)
        c.fill(CGRect(origin: .zero, size: e.viewSize))
        let d = e.display
        SketchRenderer(sketch: d.sketch, geometry: d.geometry, viewport: e.viewport, selection: e.shownHighlight(preview: d.preview),
                       hover: app.inspectorHover ?? e.hover, showHidden: e.showHidden, showInk: e.showInk,
                       pressedButton: e.pressedButton, activeButtons: e.activeButtons,
                       layout: d.preview == nil ? e.labelLayout : nil, editing: true).draw(in: c)
        e.drawOverlay(in: c)
        CGContext.current = nil
        return put(c)
    }
}
@_expose(wasm, "opsCount") public func opsCount() -> Int32 { Int32(opsBuffer.count) }

struct Request: Codable { var m: String; var k: String?; var v: String?; var x: Double?; var y: Double?; var p: [Int]?; var f: Bool? }

@_expose(wasm, "call") public func call(_ n: Int32) -> Int32 {
    guard let r = try? JSONDecoder().decode(Request.self, from: input(n)) else { return reply("bad request") }
    return onMain { handle(r) }
}
@MainActor func handle(_ r: Request) -> Int32 {
    let e = app.editor
    func at(_ r: Request) -> Vec2? { r.x.map { e.viewport.toWorld(CGPoint(x: $0, y: r.y ?? 0)) } }
    func done() -> Int32 { app.canvasDirty = true; app.uiDirty = true; return reply(true) }
    switch r.m {
    case "mcp":     // 桌面程序以 --mcp 运行：一条 JSON-RPC 消息
        installMCP()
        return reply(MCPHost.handle(r.v ?? "") ?? "")
    case "stored":  // 别的窗口（或 MCP）改了设置、快捷键、工作区、模板：k 是哪一项，v 是新内容
        // 只更新，不写回去：两边互相写会把后来的修改冲掉
        let write = UserDefaults.standard.onChange
        UserDefaults.standard.onChange = nil
        defer { UserDefaults.standard.onChange = write; UserDefaults.standard.storage[r.k ?? ""] = r.v }
        UserDefaults.standard.storage[r.k ?? ""] = r.v
        SettingsStore.shared.reload(); ShortcutStore.shared.reload(); WorkspaceStore.shared.reload(); BoardPanels.shared.reload()
        if r.k == "templates" { app.templates.reload() }
        return done()
    case "state":
        app.wantsTemplates = r.p?.first == 1; app.wantsSettings = r.p?.last == 1
        app.uiDirty = false
        let n = reply(app.state())
        app.uiDirty = false
        return n
    case "picture":
        guard let session = e.pictureSession, session.editor.editRequest == nil else { return reply(false) }
        switch r.k {
        case "save", "cancel": e.closePictureEditor(save: r.k == "save")
        case "undo", "redo": session.changeHistory(redo: r.k == "redo")
        case "restore": session.restore()
        case "tool":
            if let t = PictureTool(rawValue: r.v ?? ""), PictureTool.available.contains(t) { session.editor.startPictureTool(t) }
        default: return reply(false)
        }
        return done()
    case "inspectorHover":
        let id = r.v.flatMap(UUID.init(uuidString:))
        if id != app.inspectorHover { app.inspectorHover = id; app.canvasDirty = true }
        return reply(true)
    case "act": app.act(r.k ?? "", r.v ?? ""); return done()
    case "sheetOK": app.sheetOK(); return done()
    case "hasFigure": return reply(app.figure != nil)
    case "sheetPick": e.sheetPick(at: CGPoint(x: r.x ?? 0, y: r.y ?? 0)); return done()
    case "exportBlack": e.settings.value.exportBlack.toggle(); return done()
    case "keepSettings": app.editor.settings.save(); return done()
    case "eeImportUnit": return reply(e.prefs.eeImportUnit)
    case "tikzTex": return reply(tikzTeXForExport(e) ?? "")   // [改动] 给转 WSD 用
    case "sheetCancel": app.sheetCancel(); return done()
    case "inputArea":   // 返回：新的一行是不是已经空出来了（回车以后马上接着打字用）
        guard let a = e.inputArea else { return reply(false) }
        inputOp(a, r.v ?? ""); _ = done()
        return reply(a.draft == .new(""))
    case "guideInput": return reply(GuideStep.inputDemo.map { [$0.tex, "#" + String($0.color, radix: 16)] })
    case "inputTemplates": return reply(e.inputArea.map(inputTemplates) ?? [])
    case "tool":
        if let sp = app.space {
            if let t = SpaceTool(rawValue: r.v ?? "") { FieldCommit.flush(); sp.tool = t }
        } else if let t = Tool(rawValue: r.v ?? "") {
            FieldCommit.flush(); e.tool = t
        }
        return done()
    case "run":
        if let sp = app.space {
            if case .command(let c)? = ShortcutAction.byID[r.v ?? ""] { if c == .assistant { e.run(c) } else { sp.run(c) } }   // 网页只看二维编辑器的助手请求
            return done()
        }
        if let a = ShortcutAction.byID[r.v ?? ""] { e.run(a) }
        return done()
    case "key":   // 按键：三维画板用 SpaceTool.defaultKey，二维看快捷键表
        if let sp = app.space {
            if r.f != true, let v = r.v, let t = SpaceTool.allCases.first(where: { $0.defaultKey == v }) {
                FieldCommit.flush(); sp.tool = t; _ = done(); return reply(true)
            }
            if let c = KeyCombo(stored: r.v ?? ""), case .command(let cmd)? = ShortcutStore.shared.action(for: c) {
                if cmd == .assistant { e.run(cmd); _ = done(); return reply(true) }
                if sp.run(cmd) { _ = done(); return reply(true) }
            }
            return reply(false)
        }
        if let c = KeyCombo(stored: r.v ?? ""), let a = ShortcutStore.shared.action(for: c), c.modifiers.contains(.command) || r.f != true { e.run(a); _ = done(); return reply(true) }
        return reply(false)
    case "assign": app.assign(r.k ?? "", r.v); return done()
    case "settingsPage": app.settingsPage = Int(r.x ?? 0); app.shortcutNotice = nil; return done()
    case "resetPage": app.resetSettingsPage(); return done()
    case "editSpaceBar": app.workspaceID = ToolWorkspace.space.id; return done()
    case "openSettings": if !app.settingsSession.dirty { app.settingsSession.reload() }; return done()
    case "saveSettings": app.settingsSession.save(); app.uiDirty = true; return done()
    case "revertSettings": app.settingsSession.reload(); app.uiDirty = true; return done()
    case "exportSettings":
        let ss = app.settingsSession
        if let d = try? PreferencesFile.encode(settings: ss.settings, shortcuts: ss.shortcuts, workspaces: ss.workspaces) { app.download("GeoSketch 设置.json", "application/json", d) }; return done()
    case "importSettings":
        // 导入到草稿里，点“保存”才生效
        let ss = app.settingsSession
        do { try PreferencesFile.apply(Data((r.v ?? "").utf8), settings: ss.settings, shortcuts: ss.shortcuts, workspaces: ss.workspaces); _ = done(); return reply("") }
        catch { return reply("\((error as? PreferencesFile.Invalid)?.errorDescription ?? "读不了这个文件")") }
    case "bannerOK": app.saveEditedTemplate(); return done()
    case "bannerEnd": app.endTemplateEditing(); return done()
    case "input": let ok = e.runInput(r.v ?? ""); _ = done(); return reply(ok)
    case "inputHistory": return reply(e.inputHistory)
    case "hideTool": if app.space != nil { if let t = SpaceTool(rawValue: r.v ?? "") { WorkspaceStore.shared.hideSpace(t) } } else if let t = Tool(rawValue: r.v ?? "") { WorkspaceStore.shared.hide(t) }; return done()
    case "toggleFolded": SettingsStore.shared.value.toolbarFolded.toggle(); return done()
    case "toggleSingle": SettingsStore.shared.value.toolbarSingle.toggle(); return done()
    // 菜单栏里的“构造”“变换”：[标题, [[[工具, 名字, 快捷键]]]]
    case "toolMenus":
        struct Menu: Encodable { let title: String, groups: [[[String]]] }
        return reply(Tool.menus.map { m in Menu(title: m.title, groups: m.groups.map { $0.map { [$0.rawValue, $0.menuName, ShortcutStore.shared.combo($0)?.display ?? ""] } }) })
    case "panels":   // 浮窗、宽度：v 是做什么，k 是哪个浮窗
        let p = BoardPanels.shared
        switch r.v ?? "" {
        case "start": p.start()
        case "toggle": p.toggle(r.k ?? "")
        case "put": p.put(r.k ?? "", at: CGPoint(x: r.x ?? 0, y: r.y ?? 0), canvas: CGSize(width: Double(r.p?[0] ?? 0), height: Double(r.p?[1] ?? 0)), bar: CGSize(width: Double(r.p?[2] ?? 0), height: Double(r.p?[3] ?? 0)))
        case "input": p.setInput(r.x ?? 288)
        case "side": p.setSide(r.x ?? 290)
        default: break
        }
        return done()
    case "floats":   // 开着的浮窗：名字、左上角、每行的工具（画布 p[0]×p[1]，浮窗的大小 x×y）
        struct Bar: Encodable { let title: String, rows: [[[[String]]]] }
        let p = BoardPanels.shared, fit = max(3, ((r.p?[0] ?? 800) - 106) / 57)
        return reply(p.value.open.compactMap { n in Tool.menus.first { $0.title == n } }.map { m in
            Bar(title: m.title, rows: BoardPanels.rows(m.groups, fit: fit).map { $0.map { $0.map { [$0.rawValue, $0.menuName, $0.title + (ShortcutStore.shared.combo($0).map { "（\($0.display)）" } ?? "")] } } })
        })
    case "floatAt":
        let p = BoardPanels.shared.origin(r.k ?? "", canvas: CGSize(width: Double(r.p?[0] ?? 0), height: Double(r.p?[1] ?? 0)), bar: CGSize(width: Double(r.p?[2] ?? 0), height: Double(r.p?[3] ?? 0)))
        return reply([Double(p.x), Double(p.y)])
    case "manage":   // 管理工具栏：v 是 JSON，op 是做什么，g 是哪一格
        struct Op: Decodable { var op: String, g: [String]?, before, after, join: String?, end, n: Int? }
        guard let o = try? JSONDecoder().decode(Op.self, from: Data((r.v ?? "").utf8)) else { return reply(false) }
        let ws = WorkspaceStore.shared, sp = app.space != nil, g = o.g ?? []
        _ = done()
        switch o.op {
        case "begin": ws.beginManaging(); return reply(true)
        case "end": ws.endManaging(); return reply(true)
        case "undo": ws.undoManaging(); return reply(true)
        case "restore": ws.restoreCurrent(space: sp); return reply(true)
        case "copy": return reply(ws.duplicateCurrent())
        case "remove": return reply(ws.remove(g, space: sp))
        case "split": return reply(ws.split(g, space: sp))
        case "step": return reply(ws.step(g, by: o.n ?? 0, space: sp))
        case "move":
            let to: WorkspaceStore.Spot = o.before.map { .before($0) } ?? o.after.map { .after($0) } ?? o.join.map { .join($0) } ?? .end(section: o.end.flatMap { $0 < 0 ? nil : $0 })
            return reply(ws.move(g, to: to, space: sp))
        default: return reply(false)
        }
    case "say": if let sp = app.space { sp.status.message = r.v } else { e.status.message = r.v }; return done()
    case "use": if let t = Tool(rawValue: r.v ?? "") { e.use(t) }; return done()
    case "toggleNames": SettingsStore.shared.value.toolNames.toggle(); return done()
    case "curvePanel": e.toggleCurvePanel(); return done()
    case "shortNames": return reply(Dictionary(uniqueKeysWithValues: Tool.available.map { ($0.rawValue, $0.shortName) }))
    // “全部工具”面板（见 app.js 的 drawToolPanel）
    case "toolPanel":
        struct Sec: Encodable { let name: String, tools: [String] }
        struct Panel: Encodable { let sections: [Sec], shown: [String], note: String, custom: [String], changed: [String], fixed: [String], fixedTools: [String] }
        let ws = WorkspaceStore.shared
        return reply(Panel(sections: Tool.search(r.v ?? "").map { Sec(name: $0.name, tools: $0.tools.map(\.rawValue)) }, shown: ws.shown.layout.flatMap(\.tools), note: ws.shown.note ?? "",
                           custom: ws.all.filter { !$0.builtin }.map(\.id), changed: ws.all.map(\.id).filter(ws.state.isModified),
                           fixed: ws.all.filter { $0.fixedSections > 0 }.map(\.id), fixedTools: ws.current.tools.filter(ws.current.isFixed)))
    case "placeTool":
        WorkspaceStore.shared.place(r.v ?? "", after: r.k)
        if let t = Tool(rawValue: r.v ?? "") { e.status.message = "“\(t.shortName)”放进工具栏了。右键它可以去掉" }
        return done()
    // 新引导（见 app.js 的 startGuide）：没看过才有内容；again 是从帮助里再看一遍
    case "guide":
        if r.v == "adopt" { GuideStep.adopt(); return done() }
        if r.v == "again" { return reply(GuideStep.steps(asks: false)) }
        guard GuideStep.pending() else { return reply([GuideStep]()) }
        let asks = GuideStep.asks()
        GuideStep.markShown()
        return reply(GuideStep.steps(asks: asks))
    case "guideDemo": GuideStep.demo(Int(limited: r.x ?? 0)); return done()
    case "newWorkspace": e.status.message = "另存成“\(WorkspaceStore.shared.duplicateCurrent())”了，加减工具只改它。右键它的名字可以改名"; return done()
    case "restoreWorkspace": WorkspaceStore.shared.change { $0.restore(r.v ?? "") }; return done()
    case "deleteWorkspace": WorkspaceStore.shared.change { $0.delete(r.v ?? "") }; return done()
    case "focusWorkspace": app.settingsSession.workspaces.focus = r.v; return done()
    case "menu": let m = app.openMenu(r.x ?? 0, r.y ?? 0); app.canvasDirty = true; app.uiDirty = true; return reply(m)
    case "installPlugin":
        do { app.askInstall(try PluginPlan(Data((r.v ?? "").utf8))); _ = done(); return reply("") }
        catch { return reply((error as? LocalizedError)?.errorDescription ?? "读不了这个文件") }
    case "pluginPage": return reply(PluginRuntime.page)
    case "pluginAsk": let a = PluginHost.asks; PluginHost.asks = []; return reply(a)
    case "pluginResult": PluginHost.finish(Int(limited: r.x ?? 0), r.v ?? ""); return done()
    case "pluginFile": if let d = Data(base64Encoded: r.v ?? "") { PluginHost.picked?(r.k ?? "", d) }; return done()
    case "pluginMenu": return reply(PluginStore.shared.commands.map { [$0.id, $0.title, $0.isExport ? "1" : ""] })
    case "runPlugin": if let c = PluginStore.shared.commands.first(where: { $0.id == r.v }) { e.runPlugin(c) }; return done()
    case "newPlugin": e.activeSheet = .pluginCode(nil); return done()
    case "checksUpdates": return reply(SettingsStore.shared.value.checksUpdates)
    case "layers": return reply(e.figureLayers.map { [$0.layer.rawValue, $0.layer.title, $0.shown ? "1" : ""] })
    case "toggleLayer":
        if let l = r.k.flatMap(FigureLayer.init(rawValue:)) { e.toggleLayer(l) }
        return done()
    case "delete":
        if let sp = app.space { sp.deleteSelection() } else { e.deleteSelection() }
        return done()
    case "return", "iterNext":
        if e.freeTransform != nil { e.finishFreeTransform() } else if app.space == nil { _ = e.confirmIterationSources() }
        return done()
    case "escape":
        if let sp = app.space {
            if !sp.pending.isEmpty || sp.drag != nil || sp.activeSheet != nil || sp.editRequest != nil { sp.cancelSession() }
            else if sp.tool != .select { sp.tool = .select }
            else if !sp.selection.isEmpty { sp.selection = [] }
            else if BoardPanels.shared.bare { BoardPanels.shared.toggleBare() }
        } else {
            if e.freeTransform != nil { e.cancelFreeTransform() } else if e.rotating != nil { e.cancelDragRotation() } else if !e.pending.isEmpty || e.iterationDraft != nil { e.cancelSession() } else if e.tool != .select { e.tool = .select } else if !e.selection.isEmpty { e.selection = [] } else if BoardPanels.shared.bare { BoardPanels.shared.toggleBare() }
        }
        return done()
    case "nudge":
        if app.space == nil { e.nudge(by: CGSize(width: r.x ?? 0, height: r.y ?? 0)) }
        return done()
    case "undo": FieldCommit.flush(); if e.inputArea?.undoTyping() != true { app.undo.undo() }; return done()
    case "redo": FieldCommit.flush(); app.undo.redo(); return done()
    case "selectAll":
        if let sp = app.space { sp.selection = Set(sp.scene.objects.map(\.id)) } else { e.selectAll() }
        return done()
    case "fit":
        if let sp = app.space { sp.zoomToFit() } else { e.zoomToFit() }
        return done()
    case "zoomBy":
        if let sp = app.space { sp.zoom(by: r.x ?? 1) } else { e.zoom(by: r.x ?? 1) }
        return done()
    case "zoomTo":
        if let sp = app.space {
            var v = sp.view
            v.scale = min(5000, max(2, (r.x ?? 100) / 100 * SpaceEditorModel.baseScale))
            sp.setView(v)
        } else {
            e.zoom(toPercent: r.x ?? 100)          // 划条、点百分比回到 100%
        }
        return done()
    case "zoomStep":
        // 滚轮带着光标位置，以它为中心；按钮和快捷键以画面中心
        let at = r.x.flatMap { x in r.y.map { CGPoint(x: x, y: $0) } }
        if let sp = app.space { sp.zoomStep(r.f == true, around: at) } else { e.zoomStep(r.f == true, around: at) }
        return done()
    // 三维画板专属操作：视角预设、投影、坐标轴/网格、场景、导出
    case "spacePreset":
        if let sp = app.space, let p = SpaceView.Preset(rawValue: r.v ?? "") { sp.setPreset(p) }
        return done()
    case "spaceProjection":
        if let sp = app.space { sp.setProjection(r.v == "perspective" ? .perspective(distance: 18) : .parallel) }
        return done()
    case "spaceToggleAxes": app.space?.toggleAxes(); return done()
    case "spaceToggleGrid": app.space?.toggleGrid(); return done()
    case "spaceScene":
        if let sp = app.space {
            let i = Int(r.x ?? 0)
            switch r.v {
            case "select": sp.selectScene(i)
            case "add": sp.addScene()
            case "duplicate": sp.duplicateScene(i)
            case "delete": sp.deleteScene(i)
            case "rename": sp.renameScene(i, to: r.k ?? "")
            case "left": sp.moveScene(i, to: i - 1)
            case "right": sp.moveScene(i, to: i + 1)
            default: break
            }
        }
        return done()
    case "spaceExport":
        guard let sp = app.space else { return reply("") }
        switch r.v {
        case "png": SpaceWebExporter.exportPNG(sp); return done()
        case "svg": SpaceWebExporter.exportSVG(sp); return done()
        case "pdf": SpaceWebExporter.exportPDF(sp); return done()
        case "tikz":
            let code = SpaceWebExporter.tikz(sp)
            _ = done()
            return reply(code)
        default: return reply("")
        }
    case "stopAnimations": e.stopAllAnimations(); return done()
    case "motionConsole": if let sp = app.space { sp.showMotion.toggle() } else { e.showMotionConsole.toggle() }; return done()
    case "spaceRecord": app.space?.exportAnimation(); return done()
    case "sceneSend":   // 三维画板：给二维画板的内容；和上次一样时返回空（f 为 true 时总给）
        guard let sp = app.space, r.f == true || app.scenesSent != sp.board.scenes else { return reply("") }
        app.scenesSent = sp.board.scenes
        let ready = sp.board.scenes.map { SpaceFigure.portable($0, size: sp.viewSize) }
        return reply(String(decoding: (try? JSONEncoder().encode(ready)) ?? Data(), as: UTF8.self))
    case "sceneReceive":   // 二维画板：换上新的图形
        guard app.space == nil, let list = try? JSONDecoder().decode([SpaceScene].self, from: Data((r.v ?? "").utf8)) else { return reply(false) }
        let changed = e.follow(list)
        if changed { app.canvasDirty = true; app.uiDirty = true }
        return reply(changed)
    case "sceneFollowing": return reply(app.space == nil && e.hasFollowing)
    case "sceneShow":   // 别的画板要改这个场景：在这里就切过去
        guard let sp = app.space, let i = sp.board.scenes.firstIndex(where: { $0.id.uuidString == r.v }) else { return reply(false) }
        sp.selectScene(i); _ = done(); return reply(true)
    case "openScene":   // 网页取走要打开的场景
        let s = app.openScene; app.openScene = nil
        guard let s else { return reply(["", ""]) }
        return reply([s.id.uuidString, String(decoding: (try? JSONEncoder().encode(SketchDocument.space([s]).sketch)) ?? Data(), as: UTF8.self)])
    case "toggleAxes": e.toggleAxes(); return done()
    case "transform":   // 自由变换的数值条
        switch r.v {
        case "w": e.setFreeTransform(width: r.x)
        case "h": e.setFreeTransform(height: r.x)
        case "a": e.setFreeTransform(degrees: r.x)
        case "link": e.freeTransform?.linked.toggle()
        case "cancel": e.cancelFreeTransform()
        default: e.finishFreeTransform()
        }
        return done()
    case "pauseAnimations": if e.animating.isEmpty { e.resumeAnimations() } else { e.pauseAnimations() }; return done()
    case "stepAnimations": e.stepAnimations(); return done()
    case "animationRate": e.animationRate = r.x ?? 1; return done()
    case "clearTraces": e.clearTraces(); return done()
    case "right":   // 右键单击：能退回一步就退回，否则给出菜单
        if e.rotating != nil { e.cancelDragRotation(); _ = done(); return reply([WebApp.MenuItem]()) }
        if app.space != nil ? app.skippedSpaceMenu : e.stepBack() { _ = done(); return reply([WebApp.MenuItem]()) }
        let m = app.openMenu(r.x ?? 0, r.y ?? 0)
        app.canvasDirty = true; app.uiDirty = true
        return reply(m)
    case "pick": app.pick(r.p ?? []); return done()
    case "save": return reply(String(decoding: app.json, as: UTF8.self))
    case "new": app.load(SketchDocument.fresh().sketch); return done()
    case "newSpace": app.load(SketchDocument.fresh3D().sketch); return done()
    case "newSpaceJSON":
        let enc = JSONEncoder(); enc.outputFormatting = [.prettyPrinted, .sortedKeys]
        let data = (try? enc.encode(SketchDocument.fresh3D().sketch)) ?? Data()
        return reply(String(decoding: data, as: UTF8.self))
    case "flatJSON":   // 三维场景放进二维画板：只有这个场景的新画板
        guard let sp = app.space, let s = SpaceFigure.flatSketch(sp) else { _ = done(); return reply("") }
        return reply(String(decoding: (try? JSONEncoder().encode(s)) ?? Data(), as: UTF8.self))
    case "load":
        guard let s = try? JSONDecoder().decode(Sketch.self, from: Data((r.v ?? "").utf8)) else { return reply("这不是 GeoSketch 画板，或者文件已损坏") }
        app.load(s)
        _ = done()
        return reply("")
    case "ggb":   // GeoGebra 文件（base64）
        do {
            let (s, rep) = try GeoGebraFile.sketch(from: Data(base64Encoded: r.v ?? "") ?? Data())
            app.load(s)
            if let sp = app.space { sp.zoomToFitIfOffscreen() } else { e.zoomToFitIfOffscreen() }
            _ = done()
            return reply(["error": "", "summary": rep.summary, "details": rep.details ?? ""])
        } catch { return reply(["error": "\(error)", "summary": "", "details": ""]) }
    case "script":
        do { e.perform("脚本") { _ in }; app.load(Sketch(objects: try ConstructionScript.parse(r.v ?? ""))); e.zoomToFit(); _ = done(); return reply("") } catch { return reply("\(error)") }
    case "copy":
        let pb = NSPasteboard.general, format = SettingsStore.shared.value.copyFormat
        func written(svgOnly: Bool = false) -> Int32 {
            // 拷贝成 SVG 时不给 PNG：Affinity 等只要有图片就粘成图片
            reply(["objects": pb.string(forType: Clipboard.objectsType) ?? "", "png": svgOnly || format == .svg ? "" : pb.data(forType: .png)?.base64EncodedString() ?? "",
                   "svg": pb.data(forType: Clipboard.svgType).map { String(decoding: $0, as: UTF8.self) } ?? "",
                   "emf": !svgOnly && format == .emf ? "1" : "",
                   "sde": svgOnly ? "" : pb.string(forType: Clipboard.eeType) ?? ""])
        }
        if let sp = app.space {
            // 三视图、平面展开图（窗口里点了“拷贝”）
            if r.v == "figure" {
                guard let (s, what) = app.figure else { return reply([String: String]()) }
                app.figure = nil
                let ok = SpaceFlatFigure.copy(s, what: what, from: sp, to: pb)
                _ = done()
                return ok ? written() : reply([String: String]())
            }
            // 选中了就是所选的，什么都没选或者 v == "scene" 是整个场景
            let part = r.v != "scene" && !sp.selection.isEmpty
            guard part || r.f != true, SpaceFigure.copy(sp, whole: r.v == "scene", to: pb) else { _ = done(); return reply([String: String]()) }
            if r.f == true { sp.deleteSelection() }
            _ = done()
            // 画不出来的（只选了滑块）只有构造脚本
            return pb.string(forType: Clipboard.objectsType) == nil ? reply(["text": pb.string(forType: .string) ?? ""]) : written()
        }
        guard Clipboard.copy(e, to: pb) else { _ = done(); return reply([String: String]()) }
        if r.v == "svg" { Exporter.addSVG(e, to: pb) }           // 菜单里的“拷贝为 SVG”
        if r.f == true { e.deleteSelection() }                   // 剪切：上面都写好了才删
        _ = done()
        return written(svgOnly: r.v == "svg")
    case "pasteSpace":
        guard let sp = app.space else { return reply(false) }
        let ok = sp.paste(r.v ?? "")
        if !ok, sp.status.message == nil { sp.status.message = "剪贴板里不是三维画板的内容" }
        _ = done()
        return reply(ok)
    // 放进画板：x、y 是拖放的位置
    case "objects": let ok = Clipboard.Fragment(text: r.v ?? "").map { Clipboard.insert($0, into: e, at: at(r)) } ?? false; _ = done(); return reply(ok)
    case "restore": let ok = Clipboard.Fragment(png: Data(base64Encoded: r.v ?? "") ?? Data()).map { Clipboard.insert($0, into: e, at: at(r)) } ?? false; _ = done(); return reply(ok)
    case "import": let ok = Clipboard.importImage(Data(base64Encoded: r.v ?? "") ?? Data(), into: e, at: at(r)); _ = done(); return reply(ok)
    case "problem":   // 题目栏改了字
        if let sp = app.space { sp.setProblem(r.v) } else { e.setProblem(r.v) }
        return done()
    case "problemToggle":
        if let sp = app.space { sp.toggleProblem() } else { e.toggleProblem() }
        return done()
    case "wordProblems":   // Word 文档里的题目。图片原样给网页，由它转成 PNG
        struct Item: Codable { var title, text: String, pictures: [String] }
        struct Found: Codable { var problems: [Item], lost: Int }
        guard let w = try? DocxText.read(Data(base64Encoded: r.v ?? "") ?? Data()) else { return reply(Found?.none) }
        return reply(Found(problems: w.problems.map { Item(title: $0.title, text: $0.text, pictures: $0.pictures.map { $0.base64EncodedString() }) }, lost: w.lostFormulas))
    case "problemBoard":   // 一道题 → 一张画板；f：直接放进现在这张空画板
        struct Item: Codable { var text: String, pictures: [String] }
        guard let i = try? JSONDecoder().decode(Item.self, from: Data((r.v ?? "").utf8)) else { return reply("") }
        let s = ProblemBoard.sketch(i.text, i.pictures.compactMap { Data(base64Encoded: $0) }).sketch
        if r.f == true, app.space == nil, e.isBlankBoard { e.fillBoard(with: s); _ = done(); return reply("") }
        return reply(String(decoding: (try? JSONEncoder().encode(s)) ?? Data(), as: UTF8.self))
    case "docx": return reply((try? Docx.images(Data(base64Encoded: r.v ?? "") ?? Data()))?.map { $0.base64EncodedString() })
    case "take": let t = app.copyText; app.copyText = nil; return reply(t ?? "")
    case "videoBegin": return reply(app.videoBegin())
    case "videoFrame":
        guard let c = app.videoFrame(Int(r.x ?? 0)) else { return reply("") }
        return put(c)
    case "videoEnd": app.videoEnd(); return reply(true)
    // AI 助手录动画：时长可选，从时间轴的开头录
    case "videoPrepare":
        var o = AnimationPlayback.Options()
        o.seconds = r.x; o.traced = e.traced
        app.videoOptions = o; app.videoFromStart = true
        return reply(true)
    case "videoInfo": return reply(app.lastVideoInfo)
    // 时间轴：网页每帧问一次（控制台打开时），不触发界面重建
    case "timeline":
        let len = e.refreshTimelineLength(), t = e.timelineTime
        let shown = len > 0 && t > len ? t.truncatingRemainder(dividingBy: len) : t
        return reply(["t": shown, "len": len])
    case "seek": e.seekTimeline(r.x ?? 0); app.canvasDirty = true; return reply(true)
    case "scrub": if r.f == true { e.beginScrub() } else { e.endScrub() }; return done()
    case "timelineStart": e.setTimelineStart(); return done()
    case "thumb":
        guard let c = app.thumb(r.v ?? "", r.x ?? 240, r.y ?? 160) else { return reply("") }
        return put(c)
    case "tex":   // 预览一段公式
        let it = LatexRenderer.shared.item(r.v ?? "", size: r.x ?? 17, color: .ink, display: r.f ?? false), c = CGContext()
        LatexRenderer.shared.draw(it, at: CGPoint(x: 2, y: 2), in: c)
        opsBuffer = c.ops + [-1, it.size.width + 4, it.size.height + 4]
        output = Array((try? JSONEncoder().encode(c.strings)) ?? Data("[]".utf8))
        return Int32(output.count)
    case "refont": LatexRenderer.shared.reset(); return done()
    case "icons":
        var out: [String: String] = [:]
        for t in Tool.available {
            var g = GraphicsContext()
            t.drawIcon(&g, CGSize(width: 22, height: 22))
            out[t.rawValue] = g.svg
        }
        return reply(out)
    case "spaceIcons":
        var out: [String: String] = [:]
        for t in SpaceTool.allCases {
            var g = GraphicsContext()
            t.drawIcon(&g, CGSize(width: 22, height: 22))
            out[t.rawValue] = g.svg
        }
        return reply(out)
    case "toolCards":
        struct Card: Encodable {
            let title, key, summary, diagram: String
            let captions: [ToolExample.Caption]
            init(_ info: ToolCard) {
                title = info.title; key = info.key; summary = info.summary
                var g = GraphicsContext()
                captions = info.example?.captions ?? []
                if let example = info.example {
                    example.draw(&g)
                    diagram = g.svg
                } else {
                    info.draw(&g)
                    diagram = "<g transform=\"translate(75 12) scale(3)\">" + g.svg + "</g>"
                }
            }
        }
        if app.space != nil {
            return reply(Dictionary(uniqueKeysWithValues: SpaceTool.allCases.map { ($0.rawValue, Card(ToolCard($0))) }))
        }
        return reply(Dictionary(uniqueKeysWithValues: Tool.available.map { ($0.rawValue, Card(ToolCard($0, shortcuts: .shared))) }))
    case "tools":
        if app.space != nil {
            return reply(Dictionary(uniqueKeysWithValues: SpaceTool.allCases.map { ($0.rawValue, $0.title + ($0.defaultKey.map { "（\($0.uppercased())）" } ?? "")) }))
        }
        return reply(Dictionary(uniqueKeysWithValues: Tool.available.map { ($0.rawValue, $0.title + (ShortcutStore.shared.combo($0).map { "（\($0.display)）" } ?? "")) }))
    case "commands":
        return reply(EditorCommand.allCases.map { ["cmd:" + $0.rawValue, $0.title, ShortcutStore.shared.combo($0)?.display ?? "", $0.group.rawValue] })
    case "help": return reply(app.help)
    case "styles": return reply(e.prefs.styles.map { [$0.id, $0.name, $0.note ?? "", $0.id == e.boardStyle.id ? "1" : ""] })
    case "style": e.applyStyle(r.v ?? "", force: r.x == 1); return done()
    case "saveStyle": app.editStyle(e.saveBoardStyle()); return done()
    case "editStyle": app.editStyle(e.boardStyle.id); return done()
    case "workspaces": return reply(WorkspaceStore.shared.all.map { [$0.id, $0.name, $0.id == WorkspaceStore.shared.shown.id ? "1" : ""] })
    case "workspace": if WorkspaceStore.shared.state[r.v ?? ""] != nil { WorkspaceStore.shared.currentID = r.v! }; return done()
    case "measure": return reply(SketchEdit.measure(e.sketch, expressions: [r.v ?? ""]))
    case "names": return reply((app.space?.scene.objects.map(\.name)) ?? e.sketch.objects.map(\.name))
    case "where":   // 点在画布上的位置（测试用）
        guard let o = e.sketch.objects.first(where: { $0.name == r.v }), let p = e.geometry[o.id]?.asPoint else { return reply([Double]()) }
        let q = e.viewport.toScreen(p)
        return reply([q.x, q.y, p.x, p.y])
    default:
        if let x = app.handleAI(r) { return reply(AnyEncodable(x)) }
        return reply("unknown " + r.m)
    }
}
struct AnyEncodable: Encodable {
    let v: Encodable
    init(_ v: Encodable) { self.v = v }
    func encode(to e: Encoder) throws { try v.encode(to: e) }
}
