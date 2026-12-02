import AppKit
import SwiftUI
import UniformTypeIdentifiers

/// 偏好设置（工作区和快捷键另外存）
struct AppSettings: Codable, Equatable {
    // 常规
    var returnToSelect = false
    var showInspector = true
    var showCoordinates = true
    /// 状态栏里输入构造脚本的输入栏
    var showCommandInput = false
    // 吸附
    var snapGrid = true
    var snapAxes = true
    var snapAlign = true
    var snapAttach = true
    /// 吸附范围的倍数
    var snapStrength = 1.0
    var haptics = true

    static let strengthRange = 0.25...3.0

    /// 在默认值上套用读到的内容：缺的、类型不对的、不认识的项都忽略（旧版本的设置、别人导出的文件都能读）
    init(merging raw: [String: Any]) {
        self.init()
        for (k, v) in raw {
            guard var d = Self.dictionary(self), d[k] != nil else { continue }
            d[k] = v
            if JSONSerialization.isValidJSONObject(d), let data = try? JSONSerialization.data(withJSONObject: d),
               let s = try? JSONDecoder().decode(AppSettings.self, from: data) { self = s }
        }
        snapStrength = min(Self.strengthRange.upperBound, max(Self.strengthRange.lowerBound, snapStrength))
    }

    init() {}

    static func dictionary(_ s: AppSettings) -> [String: Any]? {
        (try? JSONEncoder().encode(s)).flatMap { try? JSONSerialization.jsonObject(with: $0) as? [String: Any] }
    }
}

@MainActor
final class SettingsStore: ObservableObject {
    static let shared = SettingsStore()
    static let key = "appSettings"
    private let defaults: UserDefaults

    @Published var value: AppSettings {
        didSet {
            guard value != oldValue else { return }
            defaults.set(try? JSONEncoder().encode(value), forKey: Self.key)
        }
    }

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        let raw = defaults.data(forKey: Self.key).flatMap { try? JSONSerialization.jsonObject(with: $0) as? [String: Any] }
        value = AppSettings(merging: raw ?? [:])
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
    case general = "常规", snapping = "吸附", shortcuts = "快捷键", workspaces = "工作区"
    var id: String { rawValue }
    var icon: String {
        switch self {
        case .general: return "gearshape"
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
                if nav.pane == .general || nav.pane == .snapping {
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
            Section("窗口") {
                Toggle("新窗口显示右侧属性栏", isOn: $settings.value.showInspector)
                Toggle("状态栏显示鼠标坐标", isOn: $settings.value.showCoordinates)
                Toggle("状态栏显示输入栏（用脚本作图）", isOn: $settings.value.showCommandInput)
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
                Text("按住 ⌘ 拖动可以临时关闭吸附。").font(.caption).foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
    }

    private func resetPane() {
        let d = AppSettings()
        switch nav.pane {
        case .general:
            settings.value.returnToSelect = d.returnToSelect
            settings.value.showInspector = d.showInspector
            settings.value.showCoordinates = d.showCoordinates
            settings.value.showCommandInput = d.showCommandInput
        case .snapping:
            var v = d
            v.returnToSelect = settings.value.returnToSelect
            v.showInspector = settings.value.showInspector
            v.showCoordinates = settings.value.showCoordinates
            v.showCommandInput = settings.value.showCommandInput
            settings.value = v
        default: break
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
