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
            SpaceToolPalette(editor: editor)
            Divider()
            if editor.showsProblem { ProblemPanel(host: editor) }
            VStack(spacing: 0) {
                if let tid = editor.sketch.templateID { TemplateEditBanner(editor: editor, document: document, templateID: tid) }
                SpaceCanvasRepresentable(editor: editor)
                    .overlay(alignment: .bottom) {
                        if editor.showMotion { SpaceMotionConsole(editor: editor).padding(10) }
                    }
                SpaceBottomBar(editor: editor, status: editor.status)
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
        .inspector(isPresented: $showInspector) {
            SpaceSidePanel(editor: editor, assistant: assistant, page: $page)
                .inspectorColumnWidth(min: 250, ideal: 280, max: 420)
        }
        .toolbar {
            ToolbarItem(placement: .principal) { SpaceViewControls(editor: editor) }
            ToolbarItemGroup {
                if ProblemFeature.on {
                    Button { editor.toggleProblem() } label: { Label("题目", systemImage: "doc.plaintext") }.help("题目栏：把题目放在图旁边")
                }
                if settings.value.toolbarAssistant {
                    Button(action: toggleAssistant) { Label("AI 助手", systemImage: "sparkles") }
                        .help("AI 助手：用一句话作图、改图" + (ShortcutStore.shared.combo(.assistant).map { "（\($0.display)）" } ?? ""))
                }
                Button { editor.toggleAxes() } label: {
                    Label("坐标轴", icon: editor.scene.axes.showAxes ? .axes3D : .axes3DOff)
                }
                .help(editor.scene.axes.showAxes ? "隐藏坐标轴" : "显示坐标轴")
                Button { editor.toggleGrid() } label: {
                    Label("网格", icon: editor.scene.axes.showGrid ? .floor : .floorOff)
                }
                .help(editor.scene.axes.showGrid ? "隐藏 xOy 平面上的网格" : "显示 xOy 平面上的网格")
                Button { editor.showMotion.toggle() } label: { Label("运动", systemImage: "play.circle") }
                    .help("运动控制台：让视角、滑块、动点、展开图动起来，录成视频或 GIF")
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
                } label: {
                    Label("导出", systemImage: "square.and.arrow.up")
                }
                .menuIndicator(.hidden)
                Button { showHelp.toggle() } label: { Label("说明", systemImage: "questionmark.circle") }
                    .help("三维画板怎么用")
                    .popover(isPresented: $showHelp, arrowEdge: .bottom) { SpaceHelpPopover() }
                Button { showInspector.toggle() } label: { Label("检查器", systemImage: "sidebar.right") }
                    .help("显示 / 隐藏检查器")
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
