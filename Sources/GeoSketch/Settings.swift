import AppKit
import SwiftUI
import UniformTypeIdentifiers
import GeoKernel

// MARK: - 设置窗口

enum SettingsPane: String, CaseIterable, Identifiable {
    case general = "常规", styles = "样式", labels = "标签", axes = "坐标系", transform = "作图与变换", canvas = "画布与导出", snapping = "吸附", shortcuts = "快捷键", workspaces = "工作区", assistant = "AI 助手"
    var id: String { rawValue }
    var icon: String {
        switch self {
        case .general: return "gearshape"
        case .styles: return "paintpalette"
        case .labels: return "character.textbox"
        case .axes: return "grid"
        case .transform: return "arrow.triangle.2.circlepath"
        case .canvas: return "photo"
        case .snapping: return "scope"
        case .shortcuts: return "keyboard"
        case .workspaces: return "square.grid.2x2"
        case .assistant: return "sparkles"
        }
    }
}

final class SettingsNavigation: ObservableObject {
    @Published var pane: SettingsPane = .general
}

@MainActor
enum SettingsWindow {
    private static var window: NSWindow?
    private static let nav = SettingsNavigation()
    /// 窗口里的改动先改在草稿上，点“保存”才生效
    static let ai = AIConfigDraft()
    static let session: SettingsSession = {
        let s = SettingsSession()
        s.extras = [ai]
        return s
    }()
    private static let closer = CloseGuard()

    /// 关窗口时还有没保存的改动：问一下
    final class CloseGuard: NSObject, NSWindowDelegate {
        func windowShouldClose(_ sender: NSWindow) -> Bool {
            MainActor.assumeIsolated {
                sender.makeFirstResponder(nil)
                guard SettingsWindow.session.dirty else { return true }
                let a = NSAlert()
                a.messageText = "设置有改动还没保存"
                a.informativeText = "保存之后才会生效。"
                a.addButton(withTitle: "保存")
                a.addButton(withTitle: "不保存")
                a.addButton(withTitle: "取消")
                switch a.runModal() {
                case .alertFirstButtonReturn: SettingsWindow.session.save(); return true
                case .alertSecondButtonReturn: SettingsWindow.session.reload(); return true
                default: return false
                }
            }
        }
    }

    static func show(_ pane: SettingsPane? = nil) {
        if let pane { nav.pane = pane }
        // 重新打开时：没有没保存的改动，就按现在的设置重新拷一份
        if !session.dirty { session.reload() }
        if window == nil {
            let w = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 900, height: 600),
                             styleMask: [.titled, .closable, .miniaturizable, .resizable], backing: .buffered, defer: false)
            w.title = "设置"
            w.isReleasedWhenClosed = false
            w.contentViewController = NSHostingController(rootView: SettingsView(nav: nav, session: session, settings: session.settings))
            w.delegate = closer
            w.setContentSize(NSSize(width: 900, height: 600))
            w.contentMinSize = NSSize(width: 720, height: 440)
            w.center()
            window = w
        }
        window?.makeKeyAndOrderFront(nil)
    }
}

/// 设置窗口左下角的版本号：build.sh 写进 Info.plist（本地构建另有开发版标记）
enum AppVersion {
    static var text: String {
        let info = Bundle.main.infoDictionary ?? [:]
        guard Bundle.main.bundleURL.pathExtension == "app", let v = info["CFBundleShortVersionString"] as? String else { return "开发版" }
        if let dev = info["GeoSketchDevBuild"] as? String { return "版本 \(v)\n开发版 \(dev)" }
        return "版本 \(v)"
    }
}

struct SettingsView: View {
    @ObservedObject var nav: SettingsNavigation
    @ObservedObject var session: SettingsSession
    /// 草稿（session.settings）：点“保存”才写回真正的设置
    @ObservedObject var settings: SettingsStore
    @State private var showFeedback = false
    @State private var showSaved = false

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 0) {
                VStack(spacing: 0) {
                    List(selection: Binding(get: { nav.pane }, set: { if let p = $0 as SettingsPane? { nav.pane = p } })) {
                        ForEach(SettingsPane.allCases) { p in Label(p.rawValue, systemImage: p.icon).tag(p) }
                    }
                    .listStyle(.sidebar)
                    Text(AppVersion.text)
                        .font(.caption2).foregroundStyle(.tertiary)
                        .multilineTextAlignment(.center).textSelection(.enabled)
                        .padding(8).frame(maxWidth: .infinity)
                }
                .frame(width: 150)
                Divider()
                Group {
                    switch nav.pane {
                    case .general: general
                    case .styles: StylePane(settings: session.settings)
                    case .labels: labels
                    case .axes: axes
                    case .transform: transform
                    case .canvas: canvas
                    case .snapping: snapping
                    case .shortcuts: ShortcutsPane(store: session.shortcuts)
                    case .workspaces: WorkspacePane(store: session.workspaces, settings: session.settings)
                    case .assistant: AssistantPane(store: SettingsWindow.ai.store)
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
            Divider()
            HStack {
                Button("导入设置…", action: importFile)
                Button("导出设置…", action: exportFile)
                Button("反馈问题…") { showFeedback = true }
                Spacer()
                if ![.shortcuts, .workspaces, .assistant].contains(nav.pane) {
                    Button("恢复本页默认") { resetPane() }
                }
                if session.dirty {
                    Text("有改动未保存").font(.caption).foregroundStyle(.orange)
                    Button("还原") {
                        NSApp.keyWindow?.makeFirstResponder(nil)
                        session.reload()
                    }
                    .help("丢掉没保存的改动，回到现在在用的设置")
                } else if showSaved {
                    Label("已保存", systemImage: "checkmark")
                        .font(.caption).foregroundStyle(.secondary)
                        .task {
                            try? await Task.sleep(for: .seconds(2))
                            showSaved = false
                        }
                }
                Button("保存设置") {
                    NSApp.keyWindow?.makeFirstResponder(nil)
                    session.save()
                    showSaved = !session.dirty
                }
                .keyboardShortcut("s", modifiers: .command)
                .buttonStyle(.borderedProminent)
                .fixedSize()
                .disabled(!session.dirty)
                .help("保存后生效（⌘S）")
            }
            .padding(10)
            .fixedSize(horizontal: false, vertical: true)
        }
        .frame(minWidth: 720, minHeight: 440)
        .sheet(isPresented: $showFeedback) { FeedbackSheet(sketch: EditorModel.current?.sketch) }
    }

    private var general: some View {
        Form {
            Section {
                Picker("外观", selection: $settings.value.appearance) {
                    ForEach(Appearance.allCases) { Text($0.title).tag($0) }
                }
                .pickerStyle(.segmented)
            } header: {
                Text("外观")
            } footer: {
                Text("画布、模板缩略图始终是白纸，和导出的效果一致。").font(.caption).foregroundStyle(.secondary)
            }
            Section("作图") {
                Toggle("作完一个图形后回到“选择”工具", isOn: $settings.value.returnToSelect)
            }
            Section {
                Picker("删除对象时，依赖它的子对象", selection: $settings.value.deleteKeepsChildren) {
                    Text("一起删除").tag(false)
                    Text("尽量保留").tag(true)
                }
            } header: {
                Text("父子对象")
            } footer: {
                Text("尽量保留：点变成自由点，线、圆固定在原来的位置；切点、区域这类离开父对象没有意义的仍会删除。")
                    .font(.caption).foregroundStyle(.secondary)
            }
            Section {
                Toggle("图标下面写名字", isOn: $settings.value.toolNames)
                Toggle("显示工具提示卡片", isOn: $settings.value.toolCards)
                Picker("左侧工具栏", selection: $settings.value.toolbarMode) {
                    ForEach(AppSettings.ToolbarMode.allCases, id: \.self) { Text($0.title).tag($0) }
                }
            } header: {
                Text("工具栏")
            } footer: {
                Text("同组的收在一格时右下角有小三角：双栏双击、长按或右键弹出同组的，单栏鼠标停上去就展开。尺规构造和变换在菜单栏里也有。分栏和分组在“工作区”里拖动调整。")
                    .font(.caption).foregroundStyle(.secondary)
            }
            Section {
                Picker("标注、文本、曲线方程", selection: $settings.value.visualFormula) {
                    Text("可视化编辑（所见即所得）").tag(true)
                    Text("纯 LaTeX 源码").tag(false)
                }
            } header: {
                Text("公式输入")
            } footer: {
                Text(#"可视化：直接看到排好的公式，输入 / 变分式、^ 变上标，打 \ 开头的命令有补全，Tab 跳到下一个空位。纯 LaTeX：和以前一样直接写源码。"#)
                    .font(.caption).foregroundStyle(.secondary)
            }
            Section {
                Toggle("AI 助手", isOn: $settings.value.toolbarAssistant)
                Toggle("导出", isOn: $settings.value.toolbarExport)
                Toggle("右侧栏", isOn: $settings.value.toolbarInspector)
                Toggle("运动控制台", isOn: $settings.value.toolbarMotion)
                Toggle("说明", isOn: $settings.value.toolbarHelp)
            } header: {
                Text("顶栏按钮")
            } footer: {
                Text("运动控制台、说明平时在“更多”（⋯）里，打开后单独放在顶栏上。导出在菜单栏的“文件”里也有，AI 助手和右侧栏在“显示”里。")
                    .font(.caption).foregroundStyle(.secondary)
            }
            Section {
                Toggle("每天检查一次有没有新版本", isOn: $settings.value.checksUpdates)
                Button("现在检查…") { UpdateWindow.show() }
            } header: {
                Text("更新")
            } footer: {
                Text("只向 GitHub 查询最新版本号，不发送任何个人信息。有新版时在画布上方提示，下载和安装都要你点。").font(.caption).foregroundStyle(.secondary)
            }
            Section("窗口") {
                Toggle("显示右侧属性栏", isOn: $settings.value.showInspector)
                Toggle("状态栏显示鼠标坐标", isOn: $settings.value.showCoordinates)
                Toggle("状态栏显示输入栏（用脚本作图）", isOn: $settings.value.showCommandInput)
            }
        }
        .formStyle(.grouped)
    }

    private func latexEditor(_ text: Binding<String>, example: String) -> some View {
        TextEditor(text: text)
            .font(.system(.body, design: .monospaced))
            .autocorrectionDisabled()
            .frame(height: 72)
            .overlay(alignment: .topLeading) {
                if text.wrappedValue.isEmpty {
                    Text(verbatim: example)
                        .font(.system(.body, design: .monospaced))
                        .foregroundStyle(.tertiary)
                        .padding(.horizontal, 5)
                        .allowsHitTesting(false)
                }
            }
    }

    private var labels: some View {
        Form {
            Section("新建时显示标签") {
                Toggle("点", isOn: $settings.value.labelPoints)
                Toggle("线（线段、直线、射线……）", isOn: $settings.value.labelLines)
                Toggle("圆", isOn: $settings.value.labelCircles)
                Toggle("函数（用方程作标注）", isOn: $settings.value.labelFunctions)
                Toggle("角标记（显示度数）", isOn: $settings.value.labelAngles)
            }
            Section {
                NumberField(title: "新建标签的字号", value: $settings.value.labelSize, range: 8...48, step: 1, limits: 4...120)
                Picker("字的粗细", selection: $settings.value.textWeight) { ForEach(TextWeight.allCases, id: \.self) { Text($0.title).tag($0) } }.pickerStyle(.segmented)
                Toggle("自动避让图形和其他标签", isOn: $settings.value.labelAuto)
            } footer: {
                Text("字的粗细对所有画板、导出都起作用，其他只影响新建的对象。手动拖过的标签不再自动移动；“编辑 → 标签 → 自动重排标签”可以恢复，也能用在旧画板上。已画好的标签：什么都不选时，在属性栏里一次改全部字号。")
                    .font(.caption).foregroundStyle(.secondary)
            }
            Section {
                Toggle("函数图像的标注跟着画面移动", isOn: $settings.value.functionLabelsFollowView)
            } footer: {
                Text("关闭（默认）：标注固定在曲线上的一点，缩放、平移时不动，可能移出画面。打开：缩放、平移时标注沿曲线移动，总留在画面右上方。")
                    .font(.caption).foregroundStyle(.secondary)
            }
            Section {
                Toggle("90° 的角自动画直角符号", isOn: $settings.value.rightAngleSymbol)
            } footer: {
                Text("关掉后 90° 的角也画成圆弧。单个角标记可以在右侧属性里另外设。")
                    .font(.caption).foregroundStyle(.secondary)
            }
            // 自定义宏、导言区是进阶用法，放在这一页最后
            Section {
                latexEditor($settings.value.latexMacros, example: AppSettings.macroExample)
            } header: {
                Text("自定义宏（每行一个 \\newcommand）")
            } footer: {
                Text(settings.macroSummary)
            }
            Section("TikZ 导言区附加内容") {
                latexEditor($settings.value.tikzPreamble, example: AppSettings.preambleExample)
            }
        }
        .formStyle(.grouped)
    }

    private var axes: some View {
        Form {
            Section {
                Toggle("新插入的坐标系有限延伸", isOn: $settings.value.axesFinite)
            } footer: {
                MathText("$x$ 轴默认 −5 到 5，$y$ 轴默认 −4 到 4。已有的坐标系在属性栏里改，选中后可以拖动四个端点。", size: 10, dim: true)
                    .font(.caption)
            }
        }
        .formStyle(.grouped)
    }

    private var transform: some View {
        Form {
            Section {
                Toggle("保留原图形", isOn: $settings.value.rotateKeepsOriginal)
                Toggle("标出旋转角", isOn: $settings.value.rotateMarksAngle).disabled(!settings.value.rotateKeepsOriginal)
            } header: {
                Text("旋转")
            } footer: {
                Text("输入角度时也可以改。不保留原图形时直接转动原来的点；函数图像、方程画的曲线没有可动的点，会换成转过之后的像，原来的隐藏起来。")
                    .font(.caption).foregroundStyle(.secondary)
            }
            Section {
                PolygonDefaults(settings: settings)
            } header: { Text("新建多边形的样式") } footer: {
                Text("用在“彩色”样式的画板上。画板换成别的样式时，照那套样式里的。").font(.caption).foregroundStyle(.secondary)
            }
            Section {
                Picker("延长部分的线型", selection: $settings.value.extensionDash) {
                    Text("虚线").tag(DashStyle.dashed)
                    Text("实线").tag(DashStyle.solid)
                    Text("点线").tag(DashStyle.dotted)
                }
            } header: {
                Text("延长线段")
            } footer: {
                Text("按住 ⌘（Windows 上 Ctrl）拖线段的端点往外拉时，延长出来的那段的线型。已经画好的在右侧属性里改。")
                    .font(.caption).foregroundStyle(.secondary)
            }
            Section("立体图形") {
                Toggle("新插入的立体图形保形（拖动只改大小）", isOn: $settings.value.solidKeepsShape)
            }
            Section("手写批注") {
                Picker("模式", selection: $settings.value.inkMode) {
                    ForEach(InkMode.allCases) { Text($0.title).tag($0) }
                }
                .pickerStyle(.segmented)
                ColorField(settings.value.inkMode == .highlighter ? "荧光笔颜色" : "钢笔颜色", color: $settings.value.currentInkColor, allowsAlpha: false)
                Picker("粗细", selection: $settings.value.inkWidth) {
                    ForEach(InkWidth.allCases) { Text($0.title).tag($0) }
                }
                .pickerStyle(.segmented)
            }
        }
        .formStyle(.grouped)
    }

    private var canvas: some View {
        Form {
            Section {
                Picker("线宽单位", selection: $settings.value.lineWidthUnit) {
                    ForEach(LineWidthUnit.allCases, id: \.self) { Text($0.rawValue).tag($0) }
                }.pickerStyle(.segmented)
            } footer: {
                Text(LineWidthUnit.hint).font(.caption).foregroundStyle(.secondary)
            }
            Section {
                Picker("二维标尺", selection: $settings.value.rulerUnit) {
                    ForEach(RulerUnit.allCases, id: \.self) { Text($0.rawValue).tag($0) }
                }.pickerStyle(.segmented)
                NumberField(title: "每个数学单位", value: $settings.value.mmPerUnit, range: 0.1...100, step: 0.1, unit: "mm")
                Toggle("导出和拷贝到 EE 时跟随画板缩放", isOn: $settings.value.eeFollowZoom)
                Toggle("读取旧版（0.4.2 及以前）导出的 EE 图形", isOn: Binding(get: { !settings.value.fixedEEScale }, set: { settings.value.fixedEEScale = !$0 }))
                NumberField(title: "导出到 EE 的线宽", value: $settings.value.wsdLineWidth, range: 0.1...1.5, step: 0.05, unit: "mm")
                NumberField(title: "导出到 EE 的标签字号", value: $settings.value.eeLabelSize, range: 6...24, step: 0.5, unit: "磅")
            } footer: {
                Text("标尺不改变点的坐标。导出到 EE 时每个数学单位是上面的毫米数，10 mm 正好是在 EE 里新画的坐标轴的一格。打开“跟随画板缩放”后，100% 时还是这么大，200% 时大一倍。画板上有坐标轴时会换成 EE 自带的坐标轴，刻度跟着一起放大，点的坐标都对得上；没有坐标轴、要到 EE 里再画的，把 EE 坐标轴的单位长度改成一样。粘贴、插入旧版导出的图时打开“读取旧版”，用完关掉；它不影响导出。标签字号为 9 磅时，EE 认成它自带的“几何”样式；在 EE 里改过这个样式的，把字号设成一样。")
                    .font(.caption).foregroundStyle(.secondary)
            }
            Section("三维视角") {
                Toggle("限制下方视角（俯仰角不低于 0°）", isOn: $settings.value.limitLowerView)
            }
            Section("新建画板") {
                ColorField("底色", color: $settings.value.newBackground, allowsAlpha: false)
            }
            Section {
                Toggle("导出和拷贝成黑白", isOn: $settings.value.exportBlack)
                Toggle("导出和拷贝时带上底色", isOn: $settings.value.exportBackground)
                Toggle("导出时包含按钮", isOn: $settings.value.exportButtons)
            } footer: {
                Text("黑白：线、点、字都变成纯黑，画板上还是彩色。彩色的线用黑白打印机印会变成一粒粒的灰。白色底色在导出和拷贝时就是透明底；其他颜色会一起带上。操作按钮默认不出现在导出和拷贝的图片里。当前画板的底色在属性栏里改（不选中任何对象时）。")
                    .font(.caption).foregroundStyle(.secondary)
            }
            Section {
                Picker("⌘C 拷贝为", selection: $settings.value.copyFormat) {
                    ForEach(CopyFormat.allCases.filter { $0 != .emf && $0 != .sde }) { Text($0.title).tag($0) }
                }
            } footer: {
                Text("PNG：粘到 Word、WPS、PPT，拷回来还能编辑。PDF：矢量，适合 Keynote、Pages；粘到 Affinity、Illustrator 里是散开的路径，没有分组，文字也是轮廓。SVG：最好改，每个对象一组、带名字，点名是文字，适合 Affinity、Illustrator、Figma、Inkscape；但 Word 不认，会粘成一段代码。\n无论选哪种，粘回 GeoSketch 都是可以编辑的图形；文件菜单里也能临时拷贝为 PDF 或 SVG。")
                    .font(.caption).foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
    }

    private var snapping: some View {
        Form {
            Section("拖动和放置点时") {
                Toggle("吸附到网格", isOn: $settings.value.snapGrid)
                Toggle("吸附到坐标轴", isOn: $settings.value.snapAxes)
                Toggle("与其他点水平、竖直对齐", isOn: $settings.value.snapAlign)
                Toggle("拖到线、圆、交点上时附着", isOn: $settings.value.snapAttach)
            }
            Section {
                LabeledContent("吸附范围") {
                    HStack {
                        Slider(value: $settings.value.snapStrength, in: AppSettings.strengthRange, step: 0.25).frame(width: 180)
                        Text(String(format: "%.2g 倍", settings.value.snapStrength)).monospacedDigit().frame(width: 52, alignment: .trailing)
                    }
                }
                Toggle("吸附时触控板震动", isOn: $settings.value.haptics)
            } footer: {
                Text("按住 \(settings.value.pauseKey.name) 拖动可以临时关闭吸附。").font(.caption).foregroundStyle(.secondary)
            }
            Section {
                Toggle("作图时按住快捷键智能吸附", isOn: $settings.value.smartSnap)
                keyPicker("中点、垂足、平行、平行四边形", \.relationKey)
                keyPicker("水平、竖直、垂直；三角形四心", \.directionKey)
                keyPicker("暂停吸附", \.pauseKey)
                Picker("吸附之后", selection: $settings.value.smartRelations) {
                    Text("建立几何关系").tag(true)
                    Text("只对齐位置").tag(false)
                }
            } header: {
                Text("智能吸附")
            } footer: {
                Text("建立几何关系：拖动之后中点仍是中点、平行的仍平行。选了别项正在用的键，两项会互换。")
                    .font(.caption).foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
    }

    private func keyPicker(_ title: String, _ kp: WritableKeyPath<AppSettings, SmartKey>) -> some View {
        Picker(title, selection: Binding(get: { settings.value[keyPath: kp] }, set: { settings.value.setSmartKey(kp, $0) })) {
            ForEach(SmartKey.choices) { Text($0.name).tag($0) }
        }
    }

    private func resetPane() {
        let d = AppSettings()
        func reset<T>(_ kp: WritableKeyPath<AppSettings, T>) { settings.value[keyPath: kp] = d[keyPath: kp] }
        switch nav.pane {
        case .general:
            reset(\.appearance); reset(\.returnToSelect); reset(\.deleteKeepsChildren); reset(\.showInspector); reset(\.checksUpdates); reset(\.showCoordinates); reset(\.showCommandInput)
            reset(\.toolbarAssistant); reset(\.toolbarExport); reset(\.toolbarHelp); reset(\.toolbarInspector); reset(\.toolbarMotion); reset(\.toolNames); reset(\.toolbarFolded); reset(\.toolbarSingle); reset(\.toolCards); reset(\.visualFormula)
        case .labels:
            reset(\.pointDots); reset(\.labelPoints); reset(\.labelLines); reset(\.labelCircles); reset(\.labelFunctions); reset(\.labelAngles); reset(\.labelAuto); reset(\.labelSize); reset(\.textWeight)
            reset(\.functionLabelsFollowView); reset(\.rightAngleSymbol); reset(\.latexMacros); reset(\.tikzPreamble)
        case .axes: reset(\.axesFinite); reset(\.newGrid); reset(\.newFrame)
        case .transform:
            reset(\.creationStyles); reset(\.polygonColor); reset(\.polygonFill); reset(\.polygonWidth); reset(\.polygonDash); reset(\.polygonPattern); reset(\.polygonMarks)
            reset(\.rotateKeepsOriginal); reset(\.rotateMarksAngle); reset(\.solidKeepsShape); reset(\.extensionDash); reset(\.inkMode); reset(\.inkColor); reset(\.highlighterColor); reset(\.inkWidth)
        case .canvas: reset(\.rulerUnit); reset(\.mmPerUnit); reset(\.fixedEEScale); reset(\.eeFollowZoom); reset(\.wsdLineWidth); reset(\.eeLabelSize); reset(\.limitLowerView); reset(\.lineWidthUnit); reset(\.newBackground); reset(\.exportBlack); reset(\.exportBackground); reset(\.exportButtons); reset(\.copyFormat)
        case .snapping:
            reset(\.alignmentGrid); reset(\.snapGrid); reset(\.snapAxes); reset(\.snapAlign); reset(\.snapAttach); reset(\.snapStrength); reset(\.haptics)
            reset(\.smartSnap); reset(\.smartRelations); reset(\.relationKey); reset(\.directionKey); reset(\.pauseKey)
        case .styles: reset(\.stylePresets); reset(\.newLook)
        case .shortcuts, .workspaces, .assistant: break
        }
    }

    private func exportFile() {
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.json]
        panel.nameFieldStringValue = "GeoSketch 设置.json"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        // 导出窗口里看到的（含没保存的改动）
        do { try PreferencesFile.encode(settings: session.settings, shortcuts: session.shortcuts, workspaces: session.workspaces).write(to: url) }
        catch { NSAlert(error: error).runModal() }
    }

    private func importFile() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.json]
        guard panel.runModal() == .OK, let url = panel.url else { return }
        // 导入到草稿里，点“保存”才生效
        do { try PreferencesFile.apply(Data(contentsOf: url), settings: session.settings, shortcuts: session.shortcuts, workspaces: session.workspaces) }
        catch { NSAlert(error: error).runModal() }
    }
}

// MARK: - 快捷键页

struct ShortcutsPane: View {
    @ObservedObject var store: ShortcutStore = .shared
    @State private var query = ""
    @State private var recording: ShortcutAction?
    @State private var pending: (action: ShortcutAction, combo: KeyCombo, other: ShortcutAction)?
    @State private var notice: (id: String, text: String, bad: Bool)?
    @State private var confirmReset = false
    @FocusState private var searching: Bool

    private func matches(_ a: ShortcutAction) -> Bool {
        let q = query.trimmingCharacters(in: .whitespaces)
        return q.isEmpty || a.title.localizedCaseInsensitiveContains(q) || (store.combo(a)?.display.localizedCaseInsensitiveContains(q) ?? false)
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
                TextField("搜索工具、命令或按键", text: $query).textFieldStyle(.plain)
                    .focused($searching)
                    .onChange(of: searching) { _, on in if on { recording = nil } }
                Spacer()
                Button("全部恢复默认…") { confirmReset = true }.disabled(!store.hasChanges)
            }
            .padding(10)
            Divider()
            ScrollView {
                VStack(alignment: .leading, spacing: 2) {
                    ForEach(ShortcutAction.groups, id: \.title) { g in
                        let items = g.actions.filter(matches)
                        if !items.isEmpty {
                            Text(g.title).font(.caption.weight(.semibold)).foregroundStyle(.secondary).padding(.top, 10)
                            ForEach(items) { row($0) }
                        }
                    }
                }
                .padding(.horizontal, 14)
                .padding(.bottom, 14)
            }
        }
        .background { if recording != nil { KeyRecorder(onKey: recorded, onCancel: { recording = nil }).frame(width: 0, height: 0) } }
        .onDisappear { recording = nil }
        .onReceive(NotificationCenter.default.publisher(for: NSWindow.didResignKeyNotification)) { _ in recording = nil }
        .confirmationDialog("全部恢复默认快捷键？", isPresented: $confirmReset) {
            Button("恢复默认") { store.restoreAll(); notice = nil }
        }
        .confirmationDialog(pending.map { "\($0.combo.display) 已经用于“\($0.other.title)”" } ?? "",
                            isPresented: Binding(get: { pending != nil }, set: { if !$0 { pending = nil } })) {
            if let p = pending {
                Button("改给“\(p.action.title)”") { finish(p.action, p.combo, replacing: true) }
            }
        } message: {
            Text("改过来之后，原来的动作就没有快捷键了。")
        }
    }

    private func row(_ a: ShortcutAction) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack(spacing: 8) {
                if case .tool(let t) = a { ToolIcon(tool: t).frame(width: 16, height: 16) } else { Color.clear.frame(width: 16, height: 16) }
                Text(a.title)
                Spacer()
                if store.isModified(a) {
                    Button { finish(a, a.defaultCombo) } label: { Image(systemName: "arrow.uturn.backward") }
                        .buttonStyle(.borderless)
                        .help("恢复默认：\(a.defaultCombo?.display ?? "无")")
                }
                Button { notice = nil; recording = recording == a ? nil : a } label: {
                    Text(recording == a ? "按下新的快捷键…" : store.combo(a)?.display ?? "—")
                        .frame(minWidth: 92)
                        .foregroundStyle(recording == a ? Color.accentColor : store.combo(a) == nil ? .secondary : .primary)
                }
                .accessibilityLabel("\(a.title) 的快捷键")
                Button { finish(a, nil) } label: { Image(systemName: "xmark.circle.fill") }
                    .buttonStyle(.borderless)
                    .foregroundStyle(.secondary)
                    .opacity(store.combo(a) == nil ? 0 : 1)
                    .disabled(store.combo(a) == nil)
                    .help("清除快捷键")
            }
            if let n = notice, n.id == a.id {
                Text(n.text).font(.caption).foregroundStyle(n.bad ? Color.red : .secondary)
                    .frame(maxWidth: .infinity, alignment: .trailing)
            }
        }
        .padding(.vertical, 2)
    }

    private func recorded(_ c: KeyCombo) {
        guard let a = recording else { return }
        recording = nil
        finish(a, c)
    }

    private func finish(_ a: ShortcutAction, _ c: KeyCombo?, replacing: Bool = false) {
        notice = nil
        pending = nil
        switch store.assign(c, to: a, replacing: replacing) {
        case .done:
            if let c, case .overrides(let why) = c.verdict { notice = (a.id, why, false) }
        case .forbidden(let why): notice = (a.id, why, true)
        case .conflict(let other): if let c { pending = (a, c, other) }
        }
    }
}

/// 录制快捷键：抢在菜单和输入框之前拿到按键。Esc 取消；点别的一行就改录那一行
private struct KeyRecorder: NSViewRepresentable {
    let onKey: (KeyCombo) -> Void
    let onCancel: () -> Void

    final class Coordinator {
        var token: Any?
        var onKey: (KeyCombo) -> Void = { _ in }
        var onCancel: () -> Void = {}
    }

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeNSView(context: Context) -> NSView {
        let c = context.coordinator
        ShortcutMonitor.recording = true
        c.token = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak c] e in
            nonisolated(unsafe) let ev = e
            let consumed = MainActor.assumeIsolated { () -> Bool in
                guard let c else { return false }
                if ev.keyCode == 53, ev.modifierFlags.isDisjoint(with: [.command, .option, .control, .shift]) {
                    c.onCancel()
                } else if let k = KeyCombo(ev) {
                    c.onKey(k)
                }
                return true
            }
            return consumed ? nil : e
        }
        return NSView()
    }

    func updateNSView(_ v: NSView, context: Context) {
        context.coordinator.onKey = onKey
        context.coordinator.onCancel = onCancel
    }

    static func dismantleNSView(_ v: NSView, coordinator c: Coordinator) {
        if let t = c.token { NSEvent.removeMonitor(t) }
        c.token = nil
        MainActor.assumeIsolated { ShortcutMonitor.recording = false }
    }
}
