import SwiftUI
import GeoKernel

struct ContentView: View {
    /// 不直接观察文档：画板的变化经 editor 转发（拖动时面板限速刷新，见 EditorModel.canvasChanged）
    let document: SketchDocument
    @StateObject private var editor: EditorModel
    @Environment(\.undoManager) private var undoManager
    @Environment(\.newDocument) private var newDocument
    @State private var showInspector = SettingsStore.shared.value.showInspector
    @State private var inspectorTab = 0
    @State private var page: SidePage?
    @StateObject private var assistant = Assistant()
    @ObservedObject private var settings = SettingsStore.shared
    /// 打开 GeoGebra 文件后，没导入好的对象列在这里弹出
    @State private var importNotice: GeoGebraImport.Report?

    /// 顶栏的 ✦、? 按钮：打开 / 关闭这一页（关闭后回到原来的 属性 / 模板 页）
    private func toggle(_ p: SidePage) {
        if showInspector && page == p {
            page = nil
        } else {
            showInspector = true
            page = p
        }
    }

    /// 打开说明页，入门展开在最上面
    private func showIntro() {
        UserDefaults.standard.set(true, forKey: HelpTopic.introOpenKey)
        showInspector = true
        page = .help
    }

    /// 从 GeoGebra 文件转换来的：状态栏写结果；有没导入好的，弹窗列出来
    private func showImportReport() {
        guard let r = document.importReport else { return }
        document.importReport = nil
        editor.status.message = r.summary
        DispatchQueue.main.async {
            SketchDocument.detachGeoGebraDocuments()
            editor.zoomToFitIfOffscreen()
            if r.details != nil { importNotice = r }
        }
    }

    private func hint(_ c: EditorCommand) -> String { ShortcutStore.shared.combo(c).map { "（\($0.display)）" } ?? "" }

    init(document: SketchDocument) {
        self.document = document
        _editor = StateObject(wrappedValue: EditorModel(document: document))
    }

    /// 定角弹窗是浮动面板，其余弹窗照旧是模态 sheet
    private var modalSheet: Binding<ActiveSheet?> {
        Binding(
            get: { editor.floatingAnglePrompt == nil ? editor.activeSheet : nil },
            set: { if editor.floatingAnglePrompt == nil || $0 != nil { editor.activeSheet = $0 } }
        )
    }

    var body: some View {
        HStack(spacing: 0) {
            ToolPalette(editor: editor)
            Divider()
            if editor.showsProblem { ProblemPanel(host: editor, importWord: { editor.importWord() }) }
            VStack(spacing: 0) {
                if let tid = document.sketch.templateID {
                    TemplateEditBanner(editor: editor, document: document, templateID: tid)
                }
                ZStack(alignment: .bottom) {
                    CanvasRepresentable(editor: editor)
                        .overlay(alignment: .top) { FreeTransformBar(editor: editor) }
                        .overlay(alignment: .top) { if editor.freeTransform == nil { UpdateBanner() } }
                        .overlay(alignment: .topTrailing) {
                            if let prompt = editor.floatingAnglePrompt {
                                FloatingPromptCard { ValuePromptSheet(editor: editor, prompt: prompt) }
                            }
                        }
                    VStack(spacing: 0) {
                        if editor.showMotionConsole {
                            MotionConsole(editor: editor)
                                .padding(.horizontal, 10)
                                .padding(.bottom, 6)
                                .transition(.move(edge: .bottom).combined(with: .opacity))
                        }
                        StatusBar(editor: editor, status: editor.status)
                    }
                    .animation(.easeOut(duration: 0.15), value: editor.showMotionConsole)
                }
                if let input = editor.curveInput {
                    Divider()
                    CurveInputPanel(editor: editor, editing: editor.editingCurve)
                        .id(input.id)
                        .transition(.move(edge: .bottom))
                }
            }
            .sheet(item: modalSheet) { sheet in
                switch sheet {
                case .solid(let p): SolidPickerSheet(editor: editor, at: p)
                case .slider(let p): SliderSheet(editor: editor, at: p)
                case .transformParam(let r, let src, let c):
                    TransformParamSheet(editor: editor, rotate: r, sources: src, center: c)
                case .matrix(let src): MatrixSheet(editor: editor, sources: src)
                case .tikz: TikZSheet(editor: editor)
                case .valuePrompt(let v): ValuePromptSheet(editor: editor, prompt: v)
                case .divide(let t): DivideSheet(editor: editor, target: t)
                case .iteration: IterationSheet(editor: editor)
                case .region(let u, let l): RegionSheet(editor: editor, upper: u, lower: l)
                case .triangleCenters(let a, let b, let c): TriangleCenterSheet(editor: editor, a: a, b: b, c: c)
                case .feedback: FeedbackSheet(sketch: editor.sketch)
                case .recordVideo: RecordVideoSheet(editor: editor)
                case .plugin(let c, let f): PluginRunSheet(editor: editor, command: c, file: f)
                case .pluginCode(let c): PluginCodeSheet(editor: editor, command: c)
                }
            }
        }
        .onChange(of: settings.value.showInspector) { _, v in showInspector = v }   // 设置里、MCP 改了马上生效
        .inspector(isPresented: $showInspector) {
            InspectorView(editor: editor, assistant: assistant, tab: $inspectorTab, page: $page)
                .inspectorColumnWidth(min: 250, ideal: 280, max: 420)
        }
        .toolbar {
            // 显示哪些在 设置 → 常规 里选；藏起来的功能菜单里都有
            ToolbarItemGroup {
                if ProblemFeature.on {
                    Button { editor.toggleProblem() } label: { Label("题目", systemImage: "doc.plaintext") }.help("题目栏：把题目放在图旁边")
                }
                if settings.value.toolbarAssistant {
                    Button { toggle(.assistant) } label: { Label("AI 助手", systemImage: "sparkles") }
                        .help("AI 助手：用一句话作图、改图" + hint(.assistant))
                }
                if settings.value.toolbarAxes {
                    Button { editor.run(.toggleAxes) } label: {
                        Label("坐标系", icon: editor.hasVisibleAxes ? .axes : .axesOff)
                    }
                    .help(editor.hasVisibleAxes ? "隐藏坐标系" : editor.sketch.objects.contains { $0.kind == .axes } ? "显示坐标系" : "插入坐标系")
                }
                if settings.value.toolbarExport {
                    Menu {
                        Button("导出 PDF…") { Exporter.exportPDF(editor) }
                        Button("导出 PNG…") { Exporter.exportPNG(editor) }
                        Button("导出 SVG…") { Exporter.exportSVG(editor) }
                        Button("导出 WSD（EduEditer）…") { Exporter.exportWSD(editor) }
                        Divider()
                        Button("拷贝为 PDF") { Exporter.copyToPasteboard(editor) }
                        Button("拷贝为 SVG") { Exporter.copySVG(editor) }
                        Divider()
                        Button("导出 TikZ…") { editor.activeSheet = .tikz }
                        Button("导出动画（MP4 / GIF）…") { editor.activeSheet = .recordVideo }
                        PluginMenuItems(editor: editor, exportsOnly: true)
                    } label: {
                        Label("导出", systemImage: "square.and.arrow.up")
                    }
                    .menuIndicator(.hidden)
                }
                if settings.value.toolbarMotion {
                    Button { editor.showMotionConsole.toggle() } label: {
                        Label("运动控制台", systemImage: editor.showMotionConsole ? "play.circle.fill" : "play.circle")
                    }
                    .help("运动控制台：播放、暂停动画，调快慢和方向" + hint(.motionConsole))
                }
                if settings.value.toolbarHelp {
                    Button { toggle(.help) } label: { Label("说明", systemImage: "questionmark.circle") }
                        .help("工具和功能的使用说明" + hint(.help))
                }
                if settings.value.toolbarInspector {
                    Button { showInspector.toggle() } label: { Label("检查器", systemImage: "sidebar.right") }
                        .help("显示 / 隐藏检查器" + hint(.toggleInspector))
                }
            }
        }
        .onChange(of: editor.helpRequest) { _, _ in toggle(.help) }
        .onChange(of: editor.assistantRequest) { _, _ in toggle(.assistant) }
        .onChange(of: editor.inspectorRequest) { _, _ in showInspector.toggle() }
        .onChange(of: editor.introRequest) { _, _ in showIntro() }
        .sheet(item: $editor.editRequest) { req in
            LabelEditorSheet(editor: editor, request: req)
        }
        .sheet(item: $editor.wordImport) { WordImportSheet(editor: editor, word: $0) }
        .focusedSceneObject(editor)
        .onAppear {
            editor.undoManager = undoManager
            editor.openBoard = { s in newDocument { SketchDocument(sketch: s) } }
            EditorModel.current = editor
            editor.refreshFollowing = { [weak editor] in if let editor { SceneLinks.shared.refresh(editor) } }
            editor.openSpaceScene = { s in BoardTabs.openFilled { newDocument { SketchDocument.space([s]) } } }
            editor.openSpaceFigure = { [weak editor] id in
                guard let editor, case .image(let spec)? = editor.sketch[id]?.definition, let scene = spec.space else { return }
                if spec.follow != nil, SceneLinks.shared.reveal(scene.id) { return }
                if let s = editor.sceneToEdit(id) { editor.openSpaceScene?(s) }
            }
            // 画布进了窗口再对
            DispatchQueue.main.async { editor.refreshFollowing?() }
            showImportReport()
            // 设了“打开文件时自动播放”的动画（等画布量好大小再开始：直线上的点按画面范围动）
            DispatchQueue.main.async { editor.startAutoplay() }
            // 第一次打开 GeoSketch：右侧显示入门，只这一次
            let d = UserDefaults.standard
            if !d.bool(forKey: HelpTopic.introShownKey) {
                d.set(true, forKey: HelpTopic.introShownKey)
                showIntro()
            }
        }
        .onChange(of: undoManager) { _, new in editor.undoManager = new }
        .importNotice($importNotice)
    }
}

extension View {
    /// 打开 GeoGebra 文件后，没导入好的对象列出来（二维、三维画板共用）
    func importNotice(_ r: Binding<GeoGebraImport.Report?>) -> some View {
        alert(r.wrappedValue?.summary ?? "", isPresented: Binding(get: { r.wrappedValue != nil }, set: { if !$0 { r.wrappedValue = nil } })) {
            Button("好") {}
        } message: {
            Text((r.wrappedValue?.details ?? "") + "\n\n存盘时会存成 GeoSketch 画板（.geosketch），不会改动原来的 GeoGebra 文件。")
        }
    }
}

struct StatusBar: View {
    @ObservedObject var editor: EditorModel
    @ObservedObject var status: StatusModel
    @ObservedObject private var settings = SettingsStore.shared
    @State private var input = ""
    @State private var historyIndex: Int?
    @FocusState private var inputFocused: Bool

    /// 动画控制条：全部暂停 / 继续、单步、调速、停止
    private var animationBar: some View {
        HStack(spacing: 8) {
            if editor.animating.isEmpty {
                Button { editor.resumeAnimations() } label: { Image(systemName: "play.fill") }.help("继续播放")
                Button { editor.stepAnimations() } label: { Image(systemName: "forward.frame.fill") }.help("单步")
            } else {
                Button { editor.pauseAnimations() } label: { Image(systemName: "pause.fill") }.help("全部暂停（停在这里，可以撤销）")
            }
            Menu {
                ForEach([0.25, 0.5, 1, 2, 4], id: \.self) { r in
                    Button { editor.animationRate = r } label: {
                        if editor.animationRate == r { Label(Self.rateTitle(r), systemImage: "checkmark") } else { Text(Self.rateTitle(r)) }
                    }
                }
            } label: { Text(Self.rateTitle(editor.animationRate)).monospacedDigit() }
            .menuStyle(.borderlessButton).fixedSize().help("全部动画的速度")
            Button { editor.stopAllAnimations() } label: { Image(systemName: "stop.fill") }.help("停止动画")
        }
        .buttonStyle(.borderless)
    }
    static func rateTitle(_ r: Double) -> String { "×" + AxesLayoutFormat.format(r, decimals: 2) }

    var body: some View {
        HStack(spacing: 12) {
            Text(status.smartHint ?? status.message ?? editor.hint)
                .lineLimit(1)
                .layoutPriority(-1)
            if editor.canAdvanceIteration {
                Button("下一步") { editor.confirmIterationSources() }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.mini)
                    .help("选完原象点，进入象点配对（也可直接按回车）")
            }
            Spacer(minLength: 8)
            // 输入栏：直接输入构造脚本（A = (1, 2)、c = circleRadius(A, "2")、midpoint(A, B)…），默认不显示
            if settings.value.showCommandInput { commandInput }
            // 运动控制台收起时，状态栏上留一个小控制条
            if !editor.showMotionConsole, !editor.animating.isEmpty || !editor.pausedAnimations.isEmpty { animationBar }
            if !editor.traced.isEmpty {
                Button("清除追踪") { editor.clearTraces() }
                    .buttonStyle(.borderless)
            }
            if settings.value.showCoordinates, let c = status.coordinate {
                MathText(String(format: "$x$: %.2f   $y$: %.2f", c.x, c.y), size: 11, dim: true)
                    .monospacedDigit()
            }
            Divider().frame(height: 14)
            HStack(spacing: 6) {
                Button { editor.zoomStep(false) } label: { Image(systemName: "minus.magnifyingglass") }
                    .help("缩小一档" + (ShortcutStore.shared.combo(.zoomOut).map { "（\($0.display)）" } ?? ""))
                ZoomSlider(percent: editor.zoomPercent) { editor.zoom(toPercent: $0) }
                    .frame(width: 96)
                    .help("拖动缩放；双击回到 100%")
                Button { editor.zoomStep(true) } label: { Image(systemName: "plus.magnifyingglass") }
                    .help("放大一档" + (ShortcutStore.shared.combo(.zoomIn).map { "（\($0.display)）" } ?? ""))
                Button { editor.zoom(toPercent: 100) } label: {
                    Text("\(Int(editor.zoomPercent.rounded()))%").monospacedDigit().frame(minWidth: 42)
                }
                .help("回到 100%")
                Button { editor.standardView() } label: { Image(systemName: "house") }
                    .help("标准视图：回到 100%，图形放正中，放不下就缩小" + (ShortcutStore.shared.combo(.standardView).map { "（\($0.display)）" } ?? ""))
                Button { editor.zoomToFit() } label: { Image(systemName: "arrow.up.left.and.down.right.magnifyingglass") }
                    .help("适应画面：全部图形正好放满" + (ShortcutStore.shared.combo(.zoomFit).map { "（\($0.display)）" } ?? ""))
            }
            .buttonStyle(.borderless)
        }
        .font(.system(size: 11))
        .foregroundStyle(.secondary)
        .padding(.horizontal, 12)
        .padding(.vertical, 6)
        .background(.bar)
        .overlay(alignment: .top) { Divider() }
    }

    private var commandInput: some View {
        HStack(spacing: 4) {
            Image(systemName: "chevron.right").font(.system(size: 9, weight: .bold))
            TextField("输入：A = (1, 2)   c = circleRadius(A, \"2\")   midpoint(A, B)", text: $input)
                .textFieldStyle(.plain)
                .font(.system(size: 11, design: .monospaced))
                .focused($inputFocused)
                .onSubmit {
                    if editor.runInput(input) {
                        input = ""
                        historyIndex = nil
                    }
                }
                .onKeyPress(.upArrow) { recall(-1) }
                .onKeyPress(.downArrow) { recall(1) }
                .onKeyPress(.escape) {
                    inputFocused = false
                    return .handled
                }
        }
        .padding(.horizontal, 7)
        .padding(.vertical, 2)
        .frame(width: 300)
        .background(RoundedRectangle(cornerRadius: 5).fill(Color.primary.opacity(inputFocused ? 0.09 : 0.05)))
        .help("输入构造脚本，回车执行；↑↓ 翻历史。可引用已有对象，给已有名字赋值会重新定义它。完整语法见 说明 → 输入栏")
    }

    private func recall(_ step: Int) -> KeyPress.Result {
        let h = editor.inputHistory
        guard !h.isEmpty else { return .ignored }
        var i = (historyIndex ?? h.count) + step
        i = min(max(i, 0), h.count)
        historyIndex = i
        input = i < h.count ? h[i] : ""
        return .handled
    }
}

/// 菜单“文件 → 新建三维画板”
struct NewSpaceBoardButton: View {
    @Environment(\.newDocument) private var newDocument
    let shortcut: KeyboardShortcut?
    var body: some View {
        Button("新建三维画板") { newDocument { SketchDocument.fresh3D() } }
            .keyboardShortcut(shortcut)
    }
}

struct EditorCommands: Commands {
    @FocusedObject var editor: EditorModel?
    /// 前面的窗口是三维画板时：缩放、标准视图、坐标轴、AI 助手几项归它
    @FocusedObject var space: SpaceEditorModel?
    @ObservedObject private var shortcuts = ShortcutStore.shared

    /// 菜单项。没有 ⌘ 的快捷键写在标题后面（见 KeyCombo.menuShortcut）
    private func item(_ c: EditorCommand, title: String? = nil) -> some View {
        let combo = shortcuts.combo(c)
        let key = combo?.menuShortcut
        let suffix = combo != nil && key == nil ? "（\(combo!.display)）" : ""
        return Button((title ?? c.title) + suffix) { editor?.run(c) }
            .keyboardShortcut(key)
            .disabled(editor == nil)
    }

    /// 二维、三维画板都能用的菜单项
    private func viewItem(_ c: EditorCommand, title: String? = nil) -> some View {
        let combo = shortcuts.combo(c)
        let key = combo?.menuShortcut
        return Button((title ?? c.title) + (combo != nil && key == nil ? "（\(combo!.display)）" : "")) {
            if let editor { editor.run(c) } else { space?.run(c) }
        }
        .keyboardShortcut(key)
        .disabled(editor == nil && space == nil)
    }

    private func free(_ c: KeyCombo) -> KeyboardShortcut? { shortcuts.action(for: c) == nil ? c.menuShortcut : nil }

    var body: some Commands {
        CommandGroup(after: .appInfo) { Button("检查更新…") { UpdateWindow.show() } }
        CommandGroup(replacing: .appSettings) {
            Button("设置…") { SettingsWindow.show() }
                .keyboardShortcut(",", modifiers: .command)
        }
        CommandGroup(after: .newItem) {
            NewSpaceBoardButton(shortcut: free(KeyCombo("n", [.command, .shift])))
        }
        // ⌘H 等默认给画板用了：系统菜单项保留，但不再占着快捷键
        CommandGroup(replacing: .appVisibility) {
            Button("隐藏 GeoSketch") { NSApp.hide(nil) }.keyboardShortcut(free(KeyCombo("h", .command)))
            Button("隐藏其他") { NSApp.hideOtherApplications(nil) }.keyboardShortcut(free(KeyCombo("h", [.command, .option])))
            Button("全部显示") { NSApp.unhideAllApplications(nil) }
        }
        CommandGroup(after: .pasteboard) {
            Divider()
            item(.clearInk)
                .disabled(editor?.hasInk != true)
        }
        CommandGroup(after: .importExport) {
            if let space {
                PutOnBoardMenu(editor: space)
                Divider()
            }
            item(.insertImage)
            item(.exportPDF)
            item(.exportPNG)
            item(.exportSVG)
            item(.exportWSD)
            item(.copyPDF)
            item(.copySVG)
            item(.exportTikZ)
            item(.exportVideo)
        }
        CommandMenu("操作") {
            item(.hideSelection)
            item(.hideAllPoints)
            item(.showAllHidden)
            Divider()
            item(.toggleLabels)
            item(.showPointLabels)
            item(.hideAllLabels)
            item(.resetLabels)
            Divider()
            item(.selectParents)
            item(.selectChildren)
            item(.selectSameKind)
            item(.selectAllPoints)
            item(.invertSelection)
            Divider()
            item(.toggleLock)
            item(.markCenters)
            item(.divide)
            item(.fillHoles)
            item(.fillCommon)
            Menu("变换") {
                ForEach(Tool.allCases.filter { $0.isTransform || $0 == .iterate || $0 == .freeTransform }) { t in
                    let combo = shortcuts.combo(t), key = combo?.menuShortcut
                    Button(t.title + (key == nil ? combo.map { "（\($0.display)）" } ?? "" : "")) { editor?.run(.tool(t)) }.keyboardShortcut(key)
                }
            }
            .disabled(editor == nil)
            Divider()
            Button("设置快捷键…") { SettingsWindow.show(.shortcuts) }
        }
        Group {   // 一处最多写十组菜单
            CommandMenu("插件") {
                PluginMenuItems(editor: editor)
                Divider()
                Button("新建命令…") { editor?.activeSheet = .pluginCode(nil) }.disabled(editor == nil)
                Button("管理插件…") { editor?.tool = .custom }.disabled(editor == nil)
            }
            CommandGroup(after: .windowArrangement) {
                Divider()
                WorkspaceMenu()
            }
        }
        CommandGroup(replacing: .help) {
            Button("入门") { editor?.introRequest += 1 }
                .disabled(editor == nil)
            item(.help)
            if DebugCapture.dir != nil {
                Button("截取窗口（调试）") { DebugCapture.capture() }
            }
        }
        CommandGroup(after: .toolbar) {
            viewItem(.zoomIn)
            viewItem(.zoomOut)
            viewItem(.standardView)
            viewItem(.zoomFit)
            viewItem(.assistant)
            item(.toggleInspector)
            item(.motionConsole, title: editor?.showMotionConsole == true ? "隐藏运动控制台" : "显示运动控制台")
            viewItem(.toggleAxes, title: space != nil ? "显示 / 隐藏坐标轴" : editor?.hasVisibleAxes == true ? "隐藏坐标系" : (editor?.sketch.objects.contains { $0.kind == .axes } == true ? "显示坐标系" : "插入坐标系"))
            Divider()
            Menu("显示哪些图形") {
                ForEach(editor?.figureLayers ?? [], id: \.layer) { l in
                    Toggle(l.layer.title, isOn: Binding(get: { l.shown }, set: { _ in editor?.toggleLayer(l.layer) }))
                }
                Divider()
                Button("全部显示") { editor?.showAllLayers() }.disabled(editor?.layersOff.isEmpty != false)
            }
            .disabled(editor?.sketch.objects.isEmpty != false)
            item(.toggleShowHidden, title: editor?.showHidden == true ? "不显示隐藏对象" : "显示隐藏对象")
            Toggle(isOn: Binding(get: { editor?.showInk ?? true }, set: { _ in editor?.run(.toggleShowInk) })) {
                let combo = shortcuts.combo(.toggleShowInk)
                let suffix = combo != nil && combo?.menuShortcut == nil ? "（\(combo!.display)）" : ""
                Text("显示手写批注" + suffix)
            }
            .keyboardShortcut(shortcuts.combo(.toggleShowInk)?.menuShortcut)
            .disabled(editor == nil)
            Divider()
        }
    }
}

/// 用“编辑模板”打开的窗口顶部显示的横幅
struct TemplateEditBanner<Host: TemplateHost>: View {
    @ObservedObject var editor: Host
    let document: SketchDocument
    @ObservedObject private var store = TemplateStore.shared
    let templateID: UUID
    @State private var saved = false

    var body: some View {
        let t = store.template(id: templateID)
        HStack(spacing: 10) {
            Image(systemName: "square.on.square.dashed")
            if let t {
                Text(store.isBuiltin(t)
                     ? "正在编辑内置模板“\(t.name)”：修改完成后点“保存到模板”（可在模板库 ⋯ 菜单中恢复默认）"
                     : "正在编辑模板“\(t.name)”：修改完成后点“保存到模板”")
                Spacer()
                if saved { Text("已保存").foregroundStyle(.secondary) }
                Button("保存到模板") {
                    do {
                        try store.replaceContent(of: t, with: editor.makeTemplate(name: t.name, wholeSketch: true, category: t.category))
                        saved = true
                        editor.status.message = "已保存到模板“\(t.name)”"
                    } catch {
                        NSAlert(error: error).runModal()
                    }
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.small)
            } else {
                Text("这个画板关联的模板已被删除")
                Spacer()
                Button("另存为新模板") {
                    try? store.save(editor.makeTemplate(name: "未命名模板", wholeSketch: true, category: "其他"))
                }
                .controlSize(.small)
            }
            Button {
                document.sketch.templateID = nil
            } label: {
                Image(systemName: "xmark")
            }
            .buttonStyle(.borderless)
            .help("不再与模板关联")
        }
        .font(.callout)
        .padding(.horizontal, 12)
        .padding(.vertical, 7)
        .background(Color.accentColor.opacity(0.15))
        .overlay(alignment: .bottom) { Divider() }
        .onChange(of: document.sketch.objects) { _, _ in saved = false }
        .onChange(of: document.sketch.space) { _, _ in saved = false }
    }
}


/// 状态栏的缩放划条：对数刻度（100% 在正中），拖动连续缩放，双击回到 100%
struct ZoomSlider: NSViewRepresentable {
    var percent: Double
    var set: (Double) -> Void

    final class Slider: NSSlider {
        var onDoubleClick: (() -> Void)?
        override func mouseDown(with e: NSEvent) {
            if e.clickCount == 2 { onDoubleClick?(); return }
            super.mouseDown(with: e)
        }
    }

    private static var range: ClosedRange<Double> { log10(EditorModel.zoomSliderRange.lowerBound)...log10(EditorModel.zoomSliderRange.upperBound) }

    func makeNSView(context: Context) -> Slider {
        let s = Slider(value: 2, minValue: Self.range.lowerBound, maxValue: Self.range.upperBound, target: context.coordinator, action: #selector(Coordinator.changed(_:)))
        s.controlSize = .mini
        s.isContinuous = true
        return s
    }

    func updateNSView(_ s: Slider, context: Context) {
        context.coordinator.set = set
        s.onDoubleClick = { set(100) }
        let v = min(max(log10(max(percent, 1e-6)), Self.range.lowerBound), Self.range.upperBound)
        if abs(s.doubleValue - v) > 1e-6 { s.doubleValue = v }
    }

    func makeCoordinator() -> Coordinator { Coordinator(set: set) }

    final class Coordinator: NSObject {
        var set: (Double) -> Void
        init(set: @escaping (Double) -> Void) { self.set = set }
        @MainActor @objc func changed(_ s: NSSlider) { set(pow(10, s.doubleValue)) }
    }
}


/// 画布上的浮动面板：不挡画布，顶上的把手可以拖动
struct FloatingPromptCard<Content: View>: View {
    @ViewBuilder var content: Content
    @State private var offset = CGSize.zero
    @GestureState private var drag = CGSize.zero

    var body: some View {
        VStack(spacing: 0) {
            Capsule().fill(.secondary.opacity(0.5)).frame(width: 36, height: 4)
                .padding(.vertical, 6).frame(maxWidth: .infinity).contentShape(Rectangle())
                .gesture(DragGesture().updating($drag) { v, s, _ in s = v.translation }.onEnded { offset.width += $0.translation.width; offset.height += $0.translation.height })
            content
        }
        .fixedSize(horizontal: true, vertical: false)   // 宽度跟内容走，不被把手撑满画布
        // 底色不透明：画布总是白的，半透明材质在深色外观下会发灰、看不清说明文字
        .background(Color(nsColor: .windowBackgroundColor), in: RoundedRectangle(cornerRadius: 10))
        .shadow(color: .black.opacity(0.25), radius: 10, y: 3)
        .padding(12)
        .offset(x: offset.width + drag.width, y: offset.height + drag.height)
    }
}
