import SwiftUI
import Combine
import GeoKernel

/// 左侧工具栏：最上面打开输入面板，中间按工作区的分栏显示，最下面打开“全部工具”。
/// 折叠时每组只显示一个工具（右下角小三角），双击、长按或右键弹出同组的工具；图标下面可以写名字。
/// 单栏时一格一组，鼠标停上去往右展开剩下的
struct ToolPalette: View, Equatable {
    let editor: EditorModel
    /// 只在换工具、输入区开关时重建：几十个按钮，选中什么、改了什么都和它无关
    @StateObject private var watch: ToolWatch
    /// “全部工具”面板开着没有
    @Binding var showsAll: Bool
    @ObservedObject var workspaces = WorkspaceStore.shared
    @ObservedObject private var shortcuts = ShortcutStore.shared
    @ObservedObject private var settings = SettingsStore.shared
    @ObservedObject private var plugins = PluginStore.shared
    private var single: Bool { settings.value.toolbarSingle }
    /// 整条工具栏多高（量出来的）
    @State private var height: CGFloat = 0
    private var fit: PaletteFit {
        PaletteFit(rows: sections.map { single ? $0.count : ($0.count + 1) / 2 }, names: settings.value.toolNames, single: single,
                   height: height > 0 ? height - (single && settings.value.toolNames ? 114 : 90) : 0)
    }
    @StateObject private var row: PaletteFlyout

    init(editor: EditorModel, showsAll: Binding<Bool>, flyout: PaletteFlyout? = nil) {
        self.editor = editor
        _watch = StateObject(wrappedValue: ToolWatch(editor))
        _showsAll = showsAll
        open = showsAll.wrappedValue
        _row = StateObject(wrappedValue: flyout ?? PaletteFlyout())
    }
    private let open: Bool
    nonisolated static func == (a: ToolPalette, b: ToolPalette) -> Bool { a.editor === b.editor && a.open == b.open }
    /// 折叠时每组上次用的工具（组里第一个工具 → 显示的工具）
    @State private var shown: [String: Tool] = [:]
    /// 弹出同组工具的那一组
    @State private var flyout: String?
    @State private var press = ToolGroupPress<String>()
    @StateObject private var hints = PaletteHints()
    @State private var hovered: Tool?
    /// 从面板里拖过来，正停在哪个工具上
    @State private var dropping: Tool?
    /// 弹出的同组工具里正指着的那个
    @State private var preview: Tool?

    private struct Slot: Identifiable {
        var tool: Tool
        var group: [Tool]
        var id: String { tool.rawValue }
    }

    /// 当前工作区的分栏（空栏不显示）。折叠时每组只留一个
    private var sections: [[Slot]] {
        let folded = settings.value.toolbarFolds
        return workspaces.shown.layout(single: single).compactMap { sec in
            let groups = sec.groups.map { $0.compactMap(Tool.init(rawValue:)) }.filter { !$0.isEmpty }
            let slots: [Slot] = groups.flatMap { g -> [Slot] in
                guard folded, g.count > 1 else { return g.map { Slot(tool: $0, group: g) } }
                let key = g[0].rawValue
                let t = g.contains(editor.tool) ? editor.tool : (shown[key].flatMap { g.contains($0) ? $0 : nil } ?? g[0])
                return [Slot(tool: t, group: g)]
            }
            return slots.isEmpty ? nil : slots
        }
    }

    var body: some View {
        let fit = fit, names = fit.names, width: CGFloat = single ? (names ? 62 : 48) : names ? 118 : 84
        return VStack(spacing: 0) {
            wide("输入", icon: "function", on: editor.inputArea?.isOpen == true, names: names, width: width, help: "写函数、方程、点、滑块、数列，一行一个") { editor.toggleCurvePanel() }
                .guideAnchor("input").padding(.top, 8).padding(.bottom, 2)
            tools(fit, width)
            // 正在用的工具不在工具栏里：这里写着它
            let away = !workspaces.current.layout.contains { $0.tools.contains(editor.tool.rawValue) }
            wide(away ? editor.tool.shortName : "全部工具", icon: "plus", tool: away ? editor.tool : nil, on: showsAll || away, names: names, width: width, help: "搜索全部工具，换工作区") { showsAll.toggle() }
                .padding(.vertical, 8)
        }
        .frame(width: width)
        .background(.background)
        .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { height = $0 }
        .contentShape(Rectangle())
        .contextMenu {
            Toggle("单栏（鼠标停上去展开同组的工具）", isOn: $settings.value.toolbarSingle)
            Toggle("折叠工具栏（双击或长按换同组工具）", isOn: $settings.value.toolbarFolded).disabled(single)
            Toggle("显示工具名字", isOn: $settings.value.toolNames)
            workspaceItems
        }
        .dropDestination(for: String.self) { items, _ in place(items.first, after: nil) }
        .guideAnchor("tools")
        .paletteHints(hints)
        .paletteFlyout(row)
        .onChange(of: single) { _, _ in row.close(); flyout = nil }
        .onChange(of: flyout) { _, _ in hints.dismiss() }
        .onChange(of: settings.value.toolCards) { _, _ in hints.dismiss() }
        .onChange(of: editor.tool) { _, t in
            // 用快捷键换了工具：折叠时让它所在的组显示它
            for sec in workspaces.current.layout { for g in sec.groups where g.contains(t.rawValue) { if let k = g.first { shown[k] = t } } }
        }
    }

    private func place(_ raw: String?, after: Tool?) -> Bool {
        guard let raw, let t = Tool(rawValue: raw) else { return false }
        workspaces.place(raw, after: after?.rawValue)
        editor.status.message = "“\(t.shortName)”放进工具栏了。右键它可以去掉"
        return true
    }

    /// 最上面、最下面那两个通栏的按钮
    private func wide(_ title: String, icon: String, tool: Tool? = nil, on: Bool, names: Bool, width: CGFloat, help: String, _ action: @escaping () -> Void) -> some View {
        Button(action: action) {
            let stack = single ? AnyLayout(VStackLayout(spacing: 1)) : AnyLayout(HStackLayout(spacing: 6))
            stack {
                Group { if let tool { ToolIcon(tool: tool) } else { Image(systemName: icon).font(.system(size: 13)) } }.frame(width: 20, height: 20)
                if names { Text(title).font(.system(size: single ? 11 : 12.5)).lineLimit(1).minimumScaleFactor(0.8) }
            }
            .frame(width: width - (single ? 8 : 12), height: single && names ? 44 : 32)
            .foregroundStyle(on ? Color.accentColor : .primary)
            .background(RoundedRectangle(cornerRadius: 8).fill(Color.accentColor.opacity(on ? 0.14 : 0)))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain).help(help).accessibilityLabel(title)
    }

    private func tools(_ fit: PaletteFit, _ width: CGFloat) -> some View {
        let columns = Array(repeating: GridItem(.fixed(fit.cell.width), spacing: fit.names ? 2 : 4), count: single ? 1 : 2)
        return ScrollView(.vertical, showsIndicators: false) {
            VStack(spacing: 4) {
                ForEach(Array(sections.enumerated()), id: \.offset) { i, slots in
                    if i > 0 { Divider().frame(width: width - 20).padding(.top, 2) }
                    LazyVGrid(columns: columns, spacing: fit.spacing) {
                        ForEach(slots) { slot in button(slot, fit) }
                    }
                }
            }
            .padding(.vertical, 4)
            .frame(maxWidth: .infinity, alignment: .top)
        }
        .frame(maxHeight: .infinity)
        // 放不下时最下面淡出，看得出还能往下滚
        .mask { VStack(spacing: 0) { Color.black; LinearGradient(colors: [.black, .black.opacity(0.1)], startPoint: .top, endPoint: .bottom).frame(height: 14) } }
    }

    private func button(_ slot: Slot, _ fit: PaletteFit) -> some View {
        let names = fit.names, cellSize = fit.cell
        let tool = slot.tool, active = editor.isOn(tool)
        let open = active && tool == .function   // 曲线面板开着：描边，和正在用的工具分得开
        let highlight = hovered == tool
        let grouped = settings.value.toolbarFolds && slot.group.count > 1, folds = grouped && !single
        let key = slot.group[0].rawValue
        // 弹开时指着哪个工具，这里就先显示哪个
        let face = flyout == key ? (preview.flatMap { slot.group.contains($0) ? $0 : nil } ?? tool) : tool
        return VStack(spacing: 3) {
            ToolIcon(tool: face).frame(width: 22, height: 22)
            if names { Text(face.shortName).font(.system(size: 11)).lineLimit(1).minimumScaleFactor(0.8) }
        }
            .frame(width: cellSize.width, height: cellSize.height)
            .guideAnchor("tool:" + tool.rawValue)
            // 选中态保持 0.18 强调色背景，未选中悬停态使用 0.10 强调色背景，悬停与选中图标均高亮为强调色
            .background(cell(active: active && !open, hover: highlight, open: open))
            .overlay(alignment: .bottomTrailing) {
                if grouped {
                    Path { p in p.move(to: CGPoint(x: 5, y: 0)); p.addLine(to: CGPoint(x: 5, y: 5)); p.addLine(to: CGPoint(x: 0, y: 5)); p.closeSubpath() }
                        .fill(Color.secondary).frame(width: 5, height: 5).padding(3)
                }
            }
            .foregroundStyle(active || highlight ? Color.accentColor : Color.primary)
            .overlay(alignment: .bottom) { if dropping == tool { Capsule().fill(Color.accentColor).frame(height: 3).offset(y: 3) } }
            .dropDestination(for: String.self) { items, _ in place(items.first, after: tool) } isTargeted: { on in
                if on { dropping = tool } else if dropping == tool { dropping = nil }
            }
            .contentShape(Rectangle())
            .onHover { inside in
                if inside { hovered = tool } else if hovered == tool { hovered = nil }
            }
            .onDisappear { if hovered == tool { hovered = nil } }
            .toolGroupGesture(key, title: tool.title, folds: folds, press: $press, flyout: $flyout) { editor.tool = tool }
            .modifier(PaletteHint(id: tool.rawValue, info: ToolCard(tool, shortcuts: shortcuts), hints: hints,
                                  enabled: settings.value.toolCards && !(single && grouped), folds: folds, available: flyout == nil) { editor.tool = tool })
            .popover(isPresented: Binding(get: { flyout == key && folds }, set: { if !$0 { if flyout == key { press.dismissed(key, at: ProcessInfo.processInfo.systemUptime) }; flyout = nil } }), arrowEdge: .trailing) {
                ToolFlyoutList(tools: slot.group, current: editor.tool, preview: $preview, title: { $0.title },
                               shortcut: { shortcuts.combo($0)?.display }, icon: { ToolIcon(tool: $0) }) { t in
                    shown[slot.group[0].rawValue] = t
                    editor.tool = t
                    flyout = nil
                }
                .frame(minWidth: 200)
            }
            .flyoutCell(key, row, row: single && grouped ? AnyView(rest(slot)) : nil)
            .contextMenu {
                // 只放和这个工具有关的；折叠、换工作区在工具栏空白处右键
                if grouped {
                    ForEach(slot.group) { t in
                        Button(t.title) { shown[slot.group[0].rawValue] = t; editor.tool = t }
                    }
                    if tool != .select { Divider() }
                }
                if tool != .select {
                    Button("从工具栏去掉“\(tool.title)”") { workspaces.hide(tool); editor.status.message = "去掉了“\(tool.title)”。从“全部工具”里拖过来可以放回去" }
                    if tool.isPlugin { Button("管理自定义工具和插件…") { editor.tool = .custom } }
                }
            }
    }

    /// 单栏：同组剩下的工具
    private func rest(_ slot: Slot) -> some View {
        FlyoutTools(tools: slot.group.filter { $0 != slot.tool }, current: editor.tool, title: { $0.shortName },
                    help: { $0.title + (shortcuts.combo($0).map { "（\($0.display)）" } ?? "") }, icon: { ToolIcon(tool: $0) }) { t in
            shown[slot.group[0].rawValue] = t
            editor.tool = t
            row.close()
        }
    }

    private func cell(active: Bool, hover: Bool, open: Bool) -> some View {
        let shape = RoundedRectangle(cornerRadius: 7), tint = active ? 0.18 : hover ? 0.10 : 0
        return shape.fill(Color.accentColor.opacity(tint))
            .overlay(shape.strokeBorder(Color.accentColor.opacity(open ? 0.7 : 0), lineWidth: 1.5))
    }

    /// 右键菜单：切换 / 编辑工作区（与“窗口 → 工作区”相同）
    @ViewBuilder
    private var workspaceItems: some View {
        Picker("工作区", selection: $workspaces.currentID) {
            ForEach(workspaces.all) { Text($0.name).tag($0.id) }
        }
        Button("编辑工作区和分栏…") { SettingsWindow.show(.workspaces) }
    }
}

/// 在滚动区外画卡片，工具栏仍可点击，卡片也不会被滚动区裁掉。
@MainActor
final class PaletteHints: ObservableObject {
    @Published private(set) var visible: String?
    private var pending: Task<Void, Never>?
    private var target: String?
    private var lastHidden = -Double.infinity

    func enter(_ id: String) {
        pending?.cancel()
        target = id
        if visible != nil || ProcessInfo.processInfo.systemUptime - lastHidden < 0.16 {
            visible = id
        } else {
            pending = Task { @MainActor [weak self] in
                try? await Task.sleep(for: .milliseconds(600))
                guard !Task.isCancelled else { return }
                self?.visible = id
            }
        }
    }

    func leave(_ id: String) {
        guard target == id else { return }
        let shown = visible != nil
        dismiss()
        if shown { lastHidden = ProcessInfo.processInfo.systemUptime }
    }

    func dismiss() {
        pending?.cancel()
        target = nil
        visible = nil
        lastHidden = -.infinity
    }
}

private struct HintAnchor: PreferenceKey {
    struct Item {
        let position: Anchor<CGRect>
        let info: ToolCard
    }
    static var defaultValue: Item? { nil }
    static func reduce(value: inout Item?, nextValue: () -> Item?) { value = nextValue() ?? value }
}

struct PaletteHint: ViewModifier {
    let id: String
    let info: ToolCard
    @ObservedObject var hints: PaletteHints
    let enabled, folds, available: Bool
    let select: () -> Void
    @FocusState private var focused: Bool

    private func track(_ active: Bool) {
        if active && enabled && available && NSEvent.pressedMouseButtons == 0 { hints.enter(id) }
        else { hints.leave(id) }
    }

    func body(content: Content) -> some View {
        content
            .focusable()
            .focused($focused)
            .onKeyPress(.return) { hints.dismiss(); select(); return .handled }
            .onChange(of: focused) { _, value in track(value) }
            .onHover { track($0) }
            .onDisappear { hints.leave(id) }
            .simultaneousGesture(DragGesture(minimumDistance: 0).onChanged { _ in hints.dismiss() })
            .accessibilityLabel(info.shortTitle)
            .accessibilityHint(info.summary)
            .help(enabled ? "" : info.shortTitle + (folds ? "；双击、长按或右键换成同组的工具" : ""))
            .anchorPreference(key: HintAnchor.self, value: .bounds) {
                hints.visible == id && available ? .init(position: $0, info: info) : nil
            }
    }
}

extension View {
    func paletteHints(_ hints: PaletteHints) -> some View {
        overlayPreferenceValue(HintAnchor.self) { item in
            if let item {
                GeometryReader { geo in
                    let frame = geo[item.position]
                    if frame.intersects(CGRect(origin: .zero, size: geo.size)) {
                        ToolHintCard(info: item.info)
                            .offset(x: geo.size.width + 12, y: max(0, min(frame.minY, geo.size.height - 194)))
                    }
                }
                .allowsHitTesting(false)
                .accessibilityHidden(true)
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: NSWindow.didResignKeyNotification)) { _ in hints.dismiss() }
        .onDisappear { hints.dismiss() }
        .zIndex(1)
    }
}

struct ToolHintCard: View {
    let info: ToolCard
    @Environment(\.colorScheme) private var scheme
    var body: some View {
        VStack(alignment: .leading, spacing: 7) {
            HStack {
                Text(info.title).font(.system(size: 15, weight: .semibold))
                Spacer()
                if !info.key.isEmpty {
                    Text(info.key).padding(.horizontal, 6).padding(.vertical, 1)
                        .overlay(RoundedRectangle(cornerRadius: 4).stroke(.secondary.opacity(0.45)))
                }
            }
            Text(info.summary).font(.system(size: 14)).lineLimit(3).opacity(0.85).padding(.bottom, 4)
            Canvas { ctx, _ in
                if let example = info.example {
                    example.draw(&ctx)
                    for label in example.captions {
                        let text = Text(label.text).font(.system(size: 16, design: .serif)).italic().foregroundColor(.primary)
                        ctx.draw(text, at: CGPoint(x: label.x, y: label.y))
                    }
                } else {
                    ctx.translateBy(x: 75, y: 12)
                    ctx.scaleBy(x: 3, y: 3)
                    info.draw(&ctx)
                }
            }
            .foregroundStyle(scheme == .dark ? Color.mint : Color(red: 0.04, green: 0.57, blue: 0.41))
            .frame(width: 216, height: 90)
            .background(Color.blue.opacity(0.06), in: RoundedRectangle(cornerRadius: 8))
        }
        .padding(14).frame(width: 244).fixedSize(horizontal: true, vertical: true)
        .background(.background, in: RoundedRectangle(cornerRadius: 12))
        .overlay(RoundedRectangle(cornerRadius: 12).stroke(.secondary.opacity(0.25)))
        .shadow(color: .black.opacity(0.15), radius: 10, y: 5)
    }
}

/// 工具栏要看的两样：正在用的工具、输入区
@MainActor private final class ToolWatch: ObservableObject {
    private var subs = Set<AnyCancellable>()
    init(_ editor: EditorModel) {
        editor.$tool.dropFirst().removeDuplicates().sink { [weak self] _ in self?.objectWillChange.send() }.store(in: &subs)
        editor.inputArea?.objectWillChange.sink { [weak self] _ in self?.objectWillChange.send() }.store(in: &subs)
    }
}
