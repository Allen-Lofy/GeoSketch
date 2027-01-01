import SwiftUI
import GeoKernel

/// 三维画板的窗口：和二维画板同一套结构（左工具栏、中间画布、底部状态栏、右侧属性栏、顶栏按钮），
/// 多出顶栏的视角 / 投影控件和画布底部的场景标签。界面约定见 docs/3D第一阶段设计.md 第 5 节
struct SpaceContentView: View {
    let document: SketchDocument
    @StateObject private var editor: SpaceEditorModel
    @Environment(\.undoManager) private var undoManager
    @State private var showHelp = false
    @State private var importNotice: GeoGebraImport.Report?
    @State private var showInspector = SettingsStore.shared.value.showInspector
    /// 盖在 属性 / 模板 上面的 AI 助手
    @State private var page: SidePage?
    @StateObject private var assistant = Assistant()
    @ObservedObject private var settings = SettingsStore.shared
    @ObservedObject private var panels = BoardPanels.shared
    @ObservedObject private var workspaces = WorkspaceStore.shared

    private func toggleInspector() {
        if panels.bare { panels.toggleBare(); showInspector = true } else { showInspector.toggle() }
    }

    /// 顶栏的 ✦ 按钮、⌘K：打开 / 关闭 AI 助手
    private func toggleAssistant() {
        if showInspector && page == .assistant {
            page = nil
        } else {
            showInspector = true
            page = .assistant
        }
    }

    init(document: SketchDocument) {
        self.document = document
        _editor = StateObject(wrappedValue: SpaceEditorModel(document: document))
    }

    var body: some View {
        HStack(spacing: 0) {
            if !panels.bare { SpaceToolPalette(editor: editor); Divider() }
            if editor.showsProblem { ProblemPanel(host: editor) }
            VStack(spacing: 0) {
                if let tid = editor.sketch.templateID { TemplateEditBanner(editor: editor, document: document, templateID: tid) }
                SpaceCanvasRepresentable(editor: editor)
                    .overlay(alignment: .top) { BareHint() }
                    .overlay(alignment: .top) { if workspaces.managing { ManageBar(space: true) { editor.status.message = $0 } } }
                    .overlay(alignment: .bottom) {
                        if editor.showMotion { SpaceMotionConsole(editor: editor).padding(10) }
                    }
                if !panels.bare { SpaceBottomBar(editor: editor, status: editor.status) }
            }
        }
        .sheet(item: $editor.activeSheet) { sheet in
            switch sheet {
            case .solid(let p): SpaceSolidSheet(editor: editor, at: p)
            case .presets: SpacePresetSheet(editor: editor)
            case .extrude(let id): SpaceExtrudeSheet(editor: editor, polygon: id)
            case .threeViews: SpaceThreeViewsSheet(editor: editor)
            case .surface(let id): SpaceSurfaceSheet(editor: editor, id: id)
            case .record: RecordVideoSheet(space: editor)
            case .measurement(let ms, let p): SpaceMeasurementSheet(editor: editor, measurements: ms, at: p)
            }
        }
        .sheet(item: $editor.editRequest) { req in SpaceLabelSheet(editor: editor, request: req) }
        .onChange(of: settings.value.showInspector) { _, v in showInspector = v }   // 设置里、MCP 改了马上生效
        .onChange(of: showInspector) { _, on in if on, panels.bare { panels.toggleBare() } }
        .inspector(isPresented: Binding(get: { showInspector && !panels.bare }, set: { if !panels.bare { showInspector = $0 } })) {
            SpaceSidePanel(editor: editor, assistant: assistant, page: $page)
                .inspectorColumnWidth(min: 250, ideal: 280, max: 420)
        }
        .toolbar {
            ToolbarItem(placement: .principal) { SpaceViewControls(editor: editor) }
            ToolbarItemGroup {
                Button { undoManager?.undo() } label: { Label("撤销", systemImage: "arrow.uturn.backward") }
                    .disabled(undoManager?.canUndo != true).help("撤销（⌘Z）")
                Button { undoManager?.redo() } label: { Label("重做", systemImage: "arrow.uturn.forward") }
                    .disabled(undoManager?.canRedo != true).help("重做（⇧⌘Z）")
                if ProblemFeature.on {
                    Button { editor.toggleProblem() } label: { Label("题目", systemImage: "doc.plaintext") }.help("题目栏：把题目放在图旁边")
                }
                if settings.value.toolbarAssistant {
                    Button(action: toggleAssistant) { Label("AI 助手", systemImage: "sparkles") }
                        .help("AI 助手：用一句话作图、改图" + (ShortcutStore.shared.combo(.assistant).map { "（\($0.display)）" } ?? ""))
                }
                Menu {
                    Button("导出 PDF…") { SpaceExporter.exportPDF(editor) }
                    Button("导出 PNG…") { SpaceExporter.exportPNG(editor) }
                    Button("导出 SVG…") { SpaceExporter.exportSVG(editor) }
                    Button("导出动画（MP4 / GIF）…") { editor.exportAnimation() }
                    Divider()
                    PutOnBoardMenu(editor: editor)
                    Divider()
                    Button("拷贝整个场景") { SpaceFigure.copy(editor, whole: true) }
                    Button("拷贝为 PDF") { SpaceExporter.copyPDF(editor) }
                    Divider()
                    Button("拷贝 TikZ 代码") { SpaceExporter.copyTikZ(editor) }
                } label: { Text("导出") }
                .menuStyle(.button).buttonStyle(.borderedProminent).menuIndicator(.hidden)
                .help("导出、拷贝，或放进二维画板")
                Menu {
                    Toggle("显示坐标轴", isOn: Binding(get: { editor.scene.axes.showAxes }, set: { _ in editor.toggleAxes() }))
                    Toggle("显示底面网格", isOn: Binding(get: { editor.scene.axes.showGrid }, set: { _ in editor.toggleGrid() }))
                    Toggle("运动控制台", isOn: $editor.showMotion)
                    Divider()
                    Button("说明") { showHelp = true }
                    Button("设置…") { SettingsWindow.show() }
                } label: { Label("更多", systemImage: "ellipsis") }
                .menuIndicator(.hidden).help("坐标轴、网格、运动、说明、设置")
                .popover(isPresented: $showHelp, arrowEdge: .bottom) { SpaceHelpPopover() }
                Button(action: toggleInspector) { Label("右侧栏", systemImage: "sidebar.right") }
                    .help("显示 / 隐藏右侧栏")
            }
        }
        .onChange(of: editor.assistantRequest) { _, _ in toggleAssistant() }
        .focusedSceneObject(editor)
        .onAppear {
            editor.undoManager = undoManager
            if let id = editor.sketch.templateID { DispatchQueue.main.async { editor.settleTemplate(TemplateStore.shared.template(id: id)) } }
            if let r = document.importReport {
                document.importReport = nil
                editor.status.message = r.summary
                // 等画布量好大小
                DispatchQueue.main.async {
                    SketchDocument.detachGeoGebraDocuments()
                    editor.zoomToFitIfOffscreen()
                    if r.details != nil { importNotice = r }
                }
            }
        }
        .importNotice($importNotice)
        .onChange(of: undoManager) { _, new in editor.undoManager = new }
    }
}

/// 文档每次变化（拖动、旋转、缩放时每一帧），DocumentGroup 都会重新生成一遍 SpaceContentView。
/// 同一个文档就不用跟着重建：里面该刷新的由 editor 通知。用的地方要写 .equatable()
extension SpaceContentView: Equatable {
    nonisolated static func == (a: SpaceContentView, b: SpaceContentView) -> Bool { a.document === b.document }
}

/// 说明：冒号前面的小标题加粗
private struct SpaceHelpPopover: View {
    var body: some View {
        VStack(alignment: .leading, spacing: 9) {
            Text("三维画板").font(.headline)
            ForEach(Array(HelpTopic.space.lines.enumerated()), id: \.offset) { _, line in
                let cut = line.firstIndex(of: "：") ?? line.startIndex
                (Text(line[..<cut]).fontWeight(.semibold) + Text(line[cut...]).foregroundColor(.secondary))
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .font(.system(size: 12))
        .padding(16)
        .frame(width: 400)
    }
}

/// 顶栏中间：视角预设 + 投影
struct SpaceViewControls: View {
    @ObservedObject var editor: SpaceEditorModel

    static let presets: [(SpaceView.Preset, String, String)] = [
        (.oblique, "斜二测", "课本斜二测画法（x 向左下 45°、长度减半，y 向右，z 向上）"),
        (.front, "正视", "沿 x 轴方向看（看 yOz 平面）"),
        (.side, "侧视", "沿 y 轴方向看（看 xOz 平面）"),
        (.top, "俯视", "从上往下看（看 xOy 平面）"),
        (.isometric, "等轴测", "三个坐标轴的缩短比例相同"),
    ]

    var body: some View {
        HStack(spacing: 10) {
            Picker("视角", selection: Binding(get: { editor.view.preset }, set: { if let p = $0 { editor.setPreset(p) } })) {
                ForEach(Self.presets, id: \.0) { p in Text(p.1).tag(Optional(p.0)).help(p.2) }
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .fixedSize()
            .help("视角预设；拖动画布空白处可以自由旋转")
            Picker("投影", selection: Binding(get: { editor.view.projection == .parallel ? 0 : 1 },
                                             set: { editor.setProjection($0 == 0 ? .parallel : .perspective(distance: 18)) })) {
                Text("平行").tag(0)
                Text("透视").tag(1)
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .fixedSize()
            .disabled(editor.view.preset == .oblique)
            .help(editor.view.preset == .oblique ? "斜二测本身是平行投影" : "平行投影（课本、讲义）或透视投影（近大远小，课堂演示更直观）")
        }
    }
}

/// 画布底部：场景标签 + 状态提示 + 缩放
struct SpaceBottomBar: View {
    @ObservedObject var editor: SpaceEditorModel
    @ObservedObject var status: StatusModel
    @State private var renaming: Int?
    @State private var newName = ""
    @FocusState private var nameFocused: Bool

    var body: some View {
        HStack(spacing: 10) {
            sceneTabs
            Divider().frame(height: 14)
            Text(status.smartHint ?? status.message ?? editor.hint)
                .lineLimit(1)
                .layoutPriority(-1)
                .foregroundStyle(.secondary)
            Spacer(minLength: 8)
            HStack(spacing: 6) {
                Button { editor.zoomStep(false) } label: { Image(systemName: "minus.magnifyingglass") }.help("缩小")
                Text("\(Int((editor.view.scale / SpaceEditorModel.baseScale * 100).rounded()))%").monospacedDigit().frame(minWidth: 40)
                Button { editor.zoomStep(true) } label: { Image(systemName: "plus.magnifyingglass") }.help("放大")
                Button { editor.resetView() } label: { Image(systemName: "house") }
                    .help("标准视图：回到斜二测，图形放正中，放不下就缩小" + (ShortcutStore.shared.combo(.standardView).map { "（\($0.display)）" } ?? ""))
                Button { editor.zoomToFit() } label: { Image(systemName: "arrow.up.left.and.down.right.magnifyingglass") }
                    .help("适应画面：角度不变，全部图形正好放满" + (ShortcutStore.shared.combo(.zoomFit).map { "（\($0.display)）" } ?? ""))
            }
            .buttonStyle(.borderless)
            .foregroundStyle(.secondary)
        }
        .font(.system(size: 11))
        .padding(.horizontal, 10)
        .padding(.vertical, 5)
        .background(.bar)
        .overlay(alignment: .top) { Divider() }
    }

    /// 场景标签：像表格软件的工作表；双击改名，右键复制 / 删除，“+”新建
    private var sceneTabs: some View {
        HStack(spacing: 4) {
            ForEach(Array(editor.board.scenes.enumerated()), id: \.element.id) { i, s in
                let current = i == editor.currentSceneIndex
                Group {
                    if renaming == i {
                        TextField("场景名", text: $newName)
                            .textFieldStyle(.plain)
                            .focused($nameFocused)
                            .frame(width: 80)
                            .onSubmit { commitRename(i) }
                            .onChange(of: nameFocused) { _, f in if !f { commitRename(i) } }
                    } else {
                        Text(s.name).lineLimit(1)
                    }
                }
                .font(.system(size: 11, weight: current ? .semibold : .regular))
                .foregroundStyle(current ? Color.primary : Color.secondary)
                .padding(.horizontal, 9).padding(.vertical, 3)
                .background(RoundedRectangle(cornerRadius: 5).fill(current ? Color.accentColor.opacity(0.16) : Color.primary.opacity(0.05)))
                .contentShape(Rectangle())
                .onTapGesture(count: 2) { newName = s.name; renaming = i; nameFocused = true }
                .onTapGesture { editor.selectScene(i) }
                .contextMenu {
                    Button("重命名…") { newName = s.name; renaming = i; nameFocused = true }
                    Button("复制场景") { editor.duplicateScene(i) }
                    Button("往左移") { editor.moveScene(i, to: i - 1) }.disabled(i == 0)
                    Button("往右移") { editor.moveScene(i, to: i + 1) }.disabled(i == editor.board.scenes.count - 1)
                    Divider()
                    Button("删除场景", role: .destructive) { editor.deleteScene(i) }
                        .disabled(editor.board.scenes.count <= 1)
                }
                .help("双击改名，右键复制、移动或删除")
            }
            Button { editor.addScene() } label: { Image(systemName: "plus").font(.system(size: 10, weight: .semibold)) }
                .buttonStyle(.borderless)
                .help("新建场景")
        }
    }

    private func commitRename(_ i: Int) {
        guard renaming == i else { return }
        let n = newName.trimmingCharacters(in: .whitespaces)
        if !n.isEmpty { editor.renameScene(i, to: n) }
        renaming = nil
    }
}
