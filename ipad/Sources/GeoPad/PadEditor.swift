import SwiftUI
import UIKit
import GeoKernel

/// 一个平面画板的窗口
struct PadEditor: View {
    private let document: SketchDocument
    @StateObject private var editor: EditorModel
    @StateObject private var state = PadState()
    @Environment(\.undoManager) private var undoManager
    @Environment(\.horizontalSizeClass) private var width
    @State private var importNotice: GeoGebraImport.Report?
    @State private var showSettings = false

    init(document: SketchDocument) {
        self.document = document
        _editor = StateObject(wrappedValue: EditorModel(document: document))
    }

    var body: some View {
        VStack(spacing: 0) {
            GeometryReader { g in
                ZStack(alignment: .topLeading) {
                    PadCanvas(editor: editor, state: state).ignoresSafeArea(.container, edges: .horizontal)
                    overlays(g.size)
                }
            }
            if let input = editor.curveInput {
                Divider()
                CurveInputPanel(editor: editor, editing: editor.editingCurve).id(input.id).background(Color(uiColor: .systemGroupedBackground))
            }
        }
        // 曲线面板跟着软键盘升上来；别的时候（比如在属性栏里打字）画布不动
        .ignoresSafeArea(.keyboard, edges: editor.curveInput == nil ? .bottom : [])
        .inspector(isPresented: $state.showInspector) {
            VStack(spacing: 0) {
                Picker("", selection: $state.inspectorTab) { Text("属性").tag(0); Text("模板").tag(1) }
                    .pickerStyle(.segmented).labelsHidden().padding(12)
                if state.inspectorTab == 0 { PropertiesView(editor: editor) } else { TemplateLibraryView(editor: editor) }
            }
            .inspectorColumnWidth(min: 280, ideal: 310, max: 380)
        }
        .toolbar { bar }
        .navigationBarTitleDisplayMode(.inline)
        .toolbarBackground(.visible, for: .navigationBar)
        .sheet(item: $editor.activeSheet) { sheet($0) }
        .sheet(item: $editor.pictureSession) { PictureEditorSheet(owner: editor, session: $0) }
        .sheet(item: $editor.editRequest) { LabelEditorSheet(editor: editor, request: $0).modifier(PadSheet()) }
        .sheet(isPresented: $showSettings) { PadSettingsView().modifier(PageSheet()) }
        .onAppear {
            editor.undoManager = undoManager
            EditorModel.current = editor
            StyleNavigation.shared.open = { showSettings = true }
            if let r = document.importReport {
                document.importReport = nil
                editor.status.message = r.summary
                DispatchQueue.main.async { editor.zoomToFitIfOffscreen(); if r.details != nil { importNotice = r } }
            }
            DispatchQueue.main.async { editor.startAutoplay() }
        }
        .onChange(of: undoManager) { _, new in if let new { editor.undoManager = new } }
        .onChange(of: editor.revealProperties) { _, _ in state.showInspector = true }
        .onChange(of: editor.inspectorRequest) { _, _ in state.showInspector.toggle() }
        .alert(importNotice?.summary ?? "", isPresented: Binding(get: { importNotice != nil }, set: { if !$0 { importNotice = nil } })) {
            Button("好") {}
        } message: { Text(importNotice?.details ?? "") }
    }

    @ViewBuilder private func overlays(_ size: CGSize) -> some View {
        // iPad mini 竖屏宽 744，横屏高 744 左右
        let tall = size.height > 900, compact = min(size.width, size.height) < 790
        PadRail(editor: editor, state: state, height: min(size.height - 20, 700), compact: compact)
            .frame(height: size.height)
            .padding(.leading, 10)
            .animation(.easeOut(duration: 0.13), value: state.flyout)
            .animation(.easeOut(duration: 0.13), value: state.showAll)
        if !state.showAll {
            ThumbKey(editor: editor, state: state, compact: compact)
                .position(x: tall ? (compact ? 48 : 56) : (compact ? 100 : 112), y: size.height - (compact ? 50 : 58))
        }
        StepBar(editor: editor, status: editor.status).frame(width: size.width).padding(.top, 10)
        // 小屏上属性栏盖在画布上面，操作条先收起
        if !state.busy, !(state.showInspector && compact), editor.tool == .select, !editor.selection.isEmpty, editor.freeTransform == nil, let b = SelectionBar.box(editor) {
            SelectionBarHolder(editor: editor, state: state, box: b, size: size)
        }
        Message(status: editor.status).frame(width: size.width, height: size.height - 34, alignment: .bottom)
        if editor.showMotionConsole {
            MotionConsole(editor: editor).padding(.horizontal, 96).padding(.bottom, 16).frame(width: size.width, height: size.height, alignment: .bottom)
        }
    }

    @ToolbarContentBuilder private var bar: some ToolbarContent {
        // 撤销、重做不放在标题左边：系统会重置那一侧，按钮有时会不见
        ToolbarItemGroup(placement: .topBarTrailing) {
            Button { editor.undoManager?.undo(); editor.objectWillChange.send() } label: { Label("撤销", systemImage: "arrow.uturn.backward") }
                .disabled(editor.undoManager?.canUndo != true)
            Button { editor.undoManager?.redo(); editor.objectWillChange.send() } label: { Label("重做", systemImage: "arrow.uturn.forward") }
                .disabled(editor.undoManager?.canRedo != true)
            Button { editor.run(.zoomFit) } label: { Label("适应画面", systemImage: "arrow.up.left.and.arrow.down.right") }
            Button { editor.run(.toggleAxes) } label: { Label("坐标系", systemImage: "move.3d") }
            Button { editor.showMotionConsole.toggle() } label: { Label("运动控制台", systemImage: editor.showMotionConsole ? "play.circle.fill" : "play.circle") }
            StyleMenu(editor: editor)
            Menu {
                Toggle("黑白（打印用）", isOn: Binding(get: { editor.settings.value.exportBlack }, set: { editor.settings.value.exportBlack = $0 }))
                Divider()
                Button("导出 PDF…") { Exporter.exportPDF(editor) }
                Button("导出 PNG…") { Exporter.exportPNG(editor) }
                Button("导出 SVG…") { Exporter.exportSVG(editor) }
                Button("导出 TikZ…") { editor.activeSheet = .tikz }
                PluginMenuItems(editor: editor, exportsOnly: true)
                Divider()
                Button("拷贝图形") { _ = Clipboard.copy(editor) }
                Button("粘贴") { _ = Clipboard.paste(editor) }.disabled(!Clipboard.canPaste())
            } label: { Label("导出、分享", systemImage: "square.and.arrow.up") }
            Button { showSettings = true } label: { Label("设置", systemImage: "gearshape") }
            Button { state.showInspector.toggle() } label: { Label("属性", systemImage: "sidebar.right") }
        }
    }

    @ViewBuilder private func sheet(_ s: ActiveSheet) -> some View {
        Group {
            switch s {
            case .solid(let p): SolidPickerSheet(editor: editor, at: p)
            case .slider(let p): SliderSheet(editor: editor, at: p)
            case .transformParam(let r, let src, let c): TransformParamSheet(editor: editor, rotate: r, sources: src, center: c)
            case .matrix(let src): MatrixSheet(editor: editor, sources: src)
            case .tikz: TikZSheet(editor: editor)
            case .valuePrompt(let v): ValuePromptSheet(editor: editor, prompt: v)
            case .divide(let t): DivideSheet(editor: editor, target: t)
            case .iteration: IterationSheet(editor: editor)
            case .region(let u, let l): RegionSheet(editor: editor, upper: u, lower: l)
            case .triangleCenters(let a, let b, let c): TriangleCenterSheet(editor: editor, a: a, b: b, c: c)
            case .plugin(let c, let f): PluginRunSheet(editor: editor, command: c, file: f)
            case .pluginCode(let c): PluginCodeSheet(editor: editor, command: c)
            case .feedback, .recordVideo: ContentUnavailableView("这项还没搬到 iPad", systemImage: "hammer")
            }
        }
        .modifier(PadSheet())
    }
}

/// Mac 的弹窗内容宽度是定死的：窗口跟着内容大小走
struct PadSheet: ViewModifier {
    func body(content: Content) -> some View {
        if #available(iOS 18, *) { content.presentationSizing(.fitted) } else { content }
    }
}

/// 设置里要拖图标：给大一点的窗口
private struct PageSheet: ViewModifier {
    func body(content: Content) -> some View {
        if #available(iOS 18, *) { content.presentationSizing(.page) } else { content.presentationDetents([.large]) }
    }
}

/// 操作条放在选中对象上方，放不下时放下面，不压住常用栏
private struct SelectionBarHolder: View {
    let editor: EditorModel, state: PadState
    let box: CGRect, size: CGSize
    @State private var bar = CGSize(width: 420, height: 48)

    var body: some View {
        let left: CGFloat = 74, right = size.width - 10
        let x = min(max(box.midX, left + bar.width / 2), max(left + bar.width / 2, right - bar.width / 2))
        let above = box.minY - 22 - bar.height / 2, below = box.maxY + 30 + bar.height / 2
        let y = above > bar.height / 2 + 8 ? above : min(below, size.height - 130)
        SelectionBar(editor: editor, state: state)
            .background(GeometryReader { g in Color.clear.onAppear { bar = g.size }.onChange(of: g.size) { _, s in bar = s } })
            .position(x: x, y: y)
    }
}

/// 底部一闪而过的提示
private struct Message: View {
    @ObservedObject var status: StatusModel
    var body: some View {
        if let m = status.message {
            Text(StepBar.touch(m)).font(.system(size: 14)).foregroundStyle(.white).lineLimit(2).multilineTextAlignment(.center)
                .padding(.horizontal, 18).padding(.vertical, 10)
                .background(Capsule().fill(Color(white: 0.17)))
                .frame(maxWidth: 520).allowsHitTesting(false)
        }
    }
}
