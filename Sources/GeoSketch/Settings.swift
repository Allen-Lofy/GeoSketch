import AppKit
import SwiftUI
import UniformTypeIdentifiers
import GeoKernel

/// 智能吸附用的修饰键
enum SmartKey: String, Codable, CaseIterable, Identifiable {
    case control, option, command, shift
    var id: String { rawValue }
    var symbol: String { [.control: "⌃", .option: "⌥", .command: "⌘", .shift: "⇧"][self]! }
    var flag: NSEvent.ModifierFlags { [.control: .control, .option: .option, .command: .command, .shift: .shift][self]! }
}

/// 偏好设置（工作区和快捷键另外存）
struct AppSettings: Codable, Equatable {
    // 常规
    var returnToSelect = false
    /// 删除父对象时，子对象尽量留在原处
    var deleteKeepsChildren = false
    var showInspector = true
    var showCoordinates = true
    /// 状态栏里输入构造脚本的输入栏
    var showCommandInput = false
    // 标签：新建对象时
    var labelPoints = true
    var labelLines = false
    var labelCircles = false
    var labelFunctions = true
    var labelAngles = false
    /// 自动避让图形和其他标签
    var labelAuto = true
    // 变换
    var rotateKeepsOriginal = true
    var rotateMarksAngle = false
    /// 新插入的立体图形（含模板里的）保形：拖动只改大小
    var solidKeepsShape = false
    // 坐标系：新插入的坐标系有限延伸
    var axesFinite = false
    // 画布与导出
    var newBackground = RGBA.white
    var exportBackground = true
    // 吸附
    var snapGrid = true
    var snapAxes = true
    var snapAlign = true
    var snapAttach = true
    /// 吸附范围的倍数
    var snapStrength = 1.0
    var haptics = true
    // 智能吸附
    var smartSnap = true
    /// 建立真实的几何关系；否则只对齐位置
    var smartRelations = true
    var relationKey = SmartKey.control
    var directionKey = SmartKey.command
    var pauseKey = SmartKey.option

    static let strengthRange = 0.25...3.0

    /// 每一项的说明（给 MCP 用）
    static let catalog: [(key: String, about: String)] = [
        ("returnToSelect", "作完图自动回到选择工具（true / false）"),
        ("deleteKeepsChildren", "删除父对象时，子对象尽量留在原处（true / false）"),
        ("showInspector", "显示右侧属性栏（true / false）"),
        ("showCoordinates", "状态栏显示鼠标坐标（true / false）"),
        ("showCommandInput", "状态栏显示输入构造脚本的输入栏（true / false）"),
        ("labelPoints", "新建的点显示标签（true / false）"),
        ("labelLines", "新建的线显示标签（true / false）"),
        ("labelCircles", "新建的圆显示标签（true / false）"),
        ("labelFunctions", "新建的函数显示标签（true / false）"),
        ("labelAngles", "新建的角标记显示度数（true / false）"),
        ("labelAuto", "新建对象的标签自动避让（true / false）"),
        ("rotateKeepsOriginal", "旋转时保留原图形（true / false）"),
        ("rotateMarksAngle", "旋转后标出旋转角（true / false）"),
        ("solidKeepsShape", "新插入的立体图形保形，拖动只改大小（true / false）"),
        ("axesFinite", "新插入的坐标系有限延伸（true / false）"),
        ("newBackground", "新画板的底色（#RRGGBB，白色导出时透明）"),
        ("exportBackground", "导出时带上底色（true / false）"),
        ("snapGrid", "拖动、作图时吸附到网格（true / false）"),
        ("snapAxes", "吸附到坐标轴（true / false）"),
        ("snapAlign", "吸附到与其他点对齐的位置（true / false）"),
        ("snapAttach", "拖动点靠近线、圆时附着上去（true / false）"),
        ("snapStrength", "吸附范围的倍数（0.25…3）"),
        ("haptics", "触控板震动反馈（true / false）"),
        ("smartSnap", "智能吸附（true / false）"),
        ("smartRelations", "智能吸附建立真实的几何关系，否则只对齐位置（true / false）"),
        ("relationKey", "智能吸附：中点、平行、垂足的按键（control / option / command / shift）"),
        ("directionKey", "智能吸附：水平竖直、垂线、三角形的心的按键（control / option / command / shift）"),
        ("pauseKey", "暂停吸附的按键（control / option / command / shift）"),
    ]

    /// 在默认值上套用读到的内容：缺的、类型不对的、不认识的项都忽略（旧版本的设置、别人导出的文件都能读）
    init(merging raw: [String: Any]) {
        self.init()
        for (k, v) in raw {
            guard var d = Self.dictionary(self), d[k] != nil else { continue }
            d[k] = v
            if JSONSerialization.isValidJSONObject(d), let data = try? JSONSerialization.data(withJSONObject: d),
               let s = try? JSONDecoder().decode(AppSettings.self, from: data) { self = s }
        }
        newBackground.a = 1
        if Set([relationKey, directionKey, pauseKey]).count < 3 { (relationKey, directionKey, pauseKey) = (.control, .command, .option) }
        snapStrength = min(Self.strengthRange.upperBound, max(Self.strengthRange.lowerBound, snapStrength))
    }

    init() {}

    /// 换一个修饰键；别项正在用的话两项互换
    mutating func setSmartKey(_ kp: WritableKeyPath<AppSettings, SmartKey>, _ k: SmartKey) {
        let old = self[keyPath: kp]
        for other in [\AppSettings.relationKey, \.directionKey, \.pauseKey] where other != kp && self[keyPath: other] == k { self[keyPath: other] = old }
        self[keyPath: kp] = k
    }

    static func dictionary(_ s: AppSettings) -> [String: Any]? {
        (try? JSONEncoder().encode(s)).flatMap { try? JSONSerialization.jsonObject(with: $0) as? [String: Any] }
    }
}

@MainActor
final class SettingsStore: ObservableObject {
    static let shared = SettingsStore()
    nonisolated static let key = "appSettings"
    private let defaults: UserDefaults

    @Published var value: AppSettings {
        didSet {
            guard value != oldValue else { return }
            defaults.set(try? JSONEncoder().encode(value), forKey: Self.key)
        }
    }

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        value = Self.stored(defaults)
    }

    /// 别的进程改过之后重新读取
    func reload() {
        let v = Self.stored(defaults)
        if v != value { value = v }
    }

    /// 直接读保存的设置（新建文档时可能不在主线程）
    nonisolated static func stored(_ defaults: UserDefaults = .standard) -> AppSettings {
        let raw = defaults.data(forKey: key).flatMap { try? JSONSerialization.jsonObject(with: $0) as? [String: Any] }
        return AppSettings(merging: raw ?? [:])
    }
}

/// 导入 / 导出的文件：设置、快捷键、工作区
@MainActor
enum PreferencesFile {
    static let magic = "GeoSketch 设置"

    static func encode(settings: SettingsStore, shortcuts: ShortcutStore, workspaces: WorkspaceStore) throws -> Data {
        let ws = try JSONSerialization.jsonObject(with: JSONEncoder().encode(workspaces.state))
        let dict: [String: Any] = [
            "type": magic, "version": 1,
            "settings": AppSettings.dictionary(settings.value) ?? [:],
            "shortcuts": shortcuts.overrides,
            "workspaces": ws,
        ]
        return try JSONSerialization.data(withJSONObject: dict, options: [.prettyPrinted, .sortedKeys])
    }

    struct Invalid: LocalizedError {
        var errorDescription: String? { "这不是 GeoSketch 导出的设置文件" }
    }

    static func apply(_ data: Data, settings: SettingsStore, shortcuts: ShortcutStore, workspaces: WorkspaceStore) throws {
        guard let d = try? JSONSerialization.jsonObject(with: data) as? [String: Any], d["type"] as? String == magic else { throw Invalid() }
        if let s = d["settings"] as? [String: Any] { settings.value = AppSettings(merging: s) }
        if let k = d["shortcuts"] as? [String: Any] { shortcuts.load(k.compactMapValues { $0 as? String }, save: true) }
        if let w = d["workspaces"], JSONSerialization.isValidJSONObject(w),
           let st = try? JSONDecoder().decode(WorkspaceState.self, from: JSONSerialization.data(withJSONObject: w)) {
            workspaces.change { $0 = st }
        }
    }
}

// MARK: - 设置窗口

enum SettingsPane: String, CaseIterable, Identifiable {
    case general = "常规", labels = "标签", axes = "坐标系", transform = "变换", canvas = "画布与导出", snapping = "吸附", shortcuts = "快捷键", workspaces = "工作区"
    var id: String { rawValue }
    var icon: String {
        switch self {
        case .general: return "gearshape"
        case .labels: return "character.textbox"
        case .axes: return "grid"
        case .transform: return "arrow.triangle.2.circlepath"
        case .canvas: return "photo"
        case .snapping: return "scope"
        case .shortcuts: return "keyboard"
        case .workspaces: return "square.grid.2x2"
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

    static func show(_ pane: SettingsPane? = nil) {
        if let pane { nav.pane = pane }
        if window == nil {
            let w = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 800, height: 560),
                             styleMask: [.titled, .closable, .miniaturizable, .resizable], backing: .buffered, defer: false)
            w.title = "设置"
            w.isReleasedWhenClosed = false
            w.contentViewController = NSHostingController(rootView: SettingsView(nav: nav))
            w.setContentSize(NSSize(width: 800, height: 560))
            w.contentMinSize = NSSize(width: 720, height: 440)
            w.center()
            window = w
        }
        window?.makeKeyAndOrderFront(nil)
    }
}

struct SettingsView: View {
    @ObservedObject var nav: SettingsNavigation
    @ObservedObject private var settings = SettingsStore.shared

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 0) {
                List(selection: Binding(get: { nav.pane }, set: { if let p = $0 as SettingsPane? { nav.pane = p } })) {
                    ForEach(SettingsPane.allCases) { p in Label(p.rawValue, systemImage: p.icon).tag(p) }
                }
                .listStyle(.sidebar)
                .frame(width: 150)
                Divider()
                Group {
                    switch nav.pane {
                    case .general: general
                    case .labels: labels
                    case .axes: axes
                    case .transform: transform
                    case .canvas: canvas
                    case .snapping: snapping
                    case .shortcuts: ShortcutsPane()
                    case .workspaces: WorkspacePane()
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
            Divider()
            HStack {
                Button("导入设置…", action: importFile)
                Button("导出设置…", action: exportFile)
                Spacer()
                Text("改动立即生效").font(.caption).foregroundStyle(.secondary)
                if nav.pane != .shortcuts && nav.pane != .workspaces {
                    Button("恢复本页默认") { resetPane() }
                }
            }
            .padding(10)
        }
        .frame(minWidth: 720, minHeight: 440)
    }

    private var general: some View {
        Form {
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
            Section("窗口") {
                Toggle("新窗口显示右侧属性栏", isOn: $settings.value.showInspector)
                Toggle("状态栏显示鼠标坐标", isOn: $settings.value.showCoordinates)
                Toggle("状态栏显示输入栏（用脚本作图）", isOn: $settings.value.showCommandInput)
            }
        }
        .formStyle(.grouped)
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
                Toggle("自动避让图形和其他标签", isOn: $settings.value.labelAuto)
            } footer: {
                Text("只影响新建的对象。手动拖过的标签不再自动移动；“操作 → 自动重排标签”可以恢复，也能用在旧画板上。")
                    .font(.caption).foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
    }

    private var axes: some View {
        Form {
            Section {
                Toggle("新插入的坐标系有限延伸", isOn: $settings.value.axesFinite)
            } footer: {
                Text("x 轴默认 −5 到 5，y 轴默认 −4 到 4。已有的坐标系在属性栏里改，选中后可以拖动四个端点。")
                    .font(.caption).foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
    }

    private var transform: some View {
        Form {
            Section("旋转") {
                Toggle("保留原图形", isOn: $settings.value.rotateKeepsOriginal)
                Toggle("标出旋转角", isOn: $settings.value.rotateMarksAngle).disabled(!settings.value.rotateKeepsOriginal)
            }
            Section("立体图形") {
                Toggle("新插入的立体图形保形（拖动只改大小）", isOn: $settings.value.solidKeepsShape)
            }
            Section {} footer: {
                Text("输入角度时也可以改。不保留原图形时直接转动原来的点；函数图像、方程画的曲线没有可动的点，会换成转过之后的像，原来的隐藏起来。")
                    .font(.caption).foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
    }

    private var canvas: some View {
        Form {
            Section("新建画板") {
                ColorField("底色", color: $settings.value.newBackground, allowsAlpha: false)
            }
            Section {
                Toggle("导出和拷贝时带上底色", isOn: $settings.value.exportBackground)
            } footer: {
                Text("白色底色在导出和拷贝时就是透明底；其他颜色会一起带上。当前画板的底色在属性栏里改（不选中任何对象时）。")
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
                Text("按住 \(settings.value.pauseKey.symbol) 拖动可以临时关闭吸附。").font(.caption).foregroundStyle(.secondary)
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
            ForEach(SmartKey.allCases) { Text($0.symbol).tag($0) }
        }
    }

    private func resetPane() {
        let d = AppSettings()
        func reset<T>(_ kp: WritableKeyPath<AppSettings, T>) { settings.value[keyPath: kp] = d[keyPath: kp] }
        switch nav.pane {
        case .general:
            reset(\.returnToSelect); reset(\.deleteKeepsChildren); reset(\.showInspector); reset(\.showCoordinates); reset(\.showCommandInput)
        case .labels:
            reset(\.labelPoints); reset(\.labelLines); reset(\.labelCircles); reset(\.labelFunctions); reset(\.labelAngles); reset(\.labelAuto)
        case .axes: reset(\.axesFinite)
        case .transform: reset(\.rotateKeepsOriginal); reset(\.rotateMarksAngle); reset(\.solidKeepsShape)
        case .canvas: reset(\.newBackground); reset(\.exportBackground)
        case .snapping:
            reset(\.snapGrid); reset(\.snapAxes); reset(\.snapAlign); reset(\.snapAttach); reset(\.snapStrength); reset(\.haptics)
            reset(\.smartSnap); reset(\.smartRelations); reset(\.relationKey); reset(\.directionKey); reset(\.pauseKey)
        case .shortcuts, .workspaces: break
        }
    }

    private func exportFile() {
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.json]
        panel.nameFieldStringValue = "GeoSketch 设置.json"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do { try PreferencesFile.encode(settings: .shared, shortcuts: .shared, workspaces: .shared).write(to: url) }
        catch { NSAlert(error: error).runModal() }
    }

    private func importFile() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.json]
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do { try PreferencesFile.apply(Data(contentsOf: url), settings: .shared, shortcuts: .shared, workspaces: .shared) }
        catch { NSAlert(error: error).runModal() }
    }
}

// MARK: - 快捷键页

struct ShortcutsPane: View {
    @ObservedObject private var store = ShortcutStore.shared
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
