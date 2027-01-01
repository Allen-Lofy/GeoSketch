import SwiftUI

/// 三维画板左侧的工具栏：样子和二维的 ToolPalette 一致（两列图标、分栏标题、悬停变蓝、折叠时双击或长按换同组工具）
struct SpaceToolPalette: View {
    @ObservedObject var editor: SpaceEditorModel
    @ObservedObject private var settings = SettingsStore.shared
    @ObservedObject private var workspaces = WorkspaceStore.shared
    @StateObject private var hints = PaletteHints()
    @State private var hovered: SpaceTool?
    /// 弹出的同组工具里正指着的那个
    @State private var preview: SpaceTool?
    @State private var flyout: SpaceTool?
    @State private var press = ToolGroupPress<SpaceTool>()
    /// 折叠时每组当前显示哪个工具（键是这组的第一个工具）
    @State private var shown: [SpaceTool: SpaceTool] = [:]

    private var single: Bool { settings.value.toolbarSingle }
    private var columns: [GridItem] { Array(repeating: GridItem(.fixed(34), spacing: 4), count: single ? 1 : 2) }
    @StateObject private var row = PaletteFlyout()

    private struct Slot: Identifiable {
        var tool: SpaceTool
        var group: [SpaceTool]
        var id: String { tool.rawValue }
    }

    private var sections: [(name: String, slots: [Slot])] {
        let folded = settings.value.toolbarFolds
        return workspaces.state.spaceBar.spaceLayout.map { sec in
            let slots: [Slot] = sec.groups.flatMap { g -> [Slot] in
                guard folded, g.count > 1 else { return g.map { Slot(tool: $0, group: g) } }
                let t = g.contains(editor.tool) ? editor.tool : (shown[g[0]].flatMap { g.contains($0) ? $0 : nil } ?? g[0])
                return [Slot(tool: t, group: g)]
            }
            return (sec.name, slots)
        }
    }

    var body: some View {
        Group {
            if workspaces.managing { ManagedPalette(space: true, single: single, names: false) { editor.status.message = $0 } } else { tools }
        }
        .frame(width: single ? 48 : 84)
        .background(.background)
        .contentShape(Rectangle())
        .contextMenu {
            Toggle("单栏（鼠标停上去展开同组的工具）", isOn: $settings.value.toolbarSingle)
            Toggle("折叠工具栏（双击或长按换同组工具）", isOn: $settings.value.toolbarFolded).disabled(single)
            Button("管理工具栏…") { workspaces.beginManaging() }
            Button("编辑三维工具栏…") {
                SettingsWindow.show(.workspaces)
                SettingsWindow.session.workspaces.focus = ToolWorkspace.space.id
            }
        }
        .paletteHints(hints)
        .paletteFlyout(row)
        .onChange(of: single) { _, _ in row.close(); flyout = nil }
        .onChange(of: flyout) { _, _ in hints.dismiss() }
        .onChange(of: settings.value.toolCards) { _, _ in hints.dismiss() }
        .onChange(of: editor.tool) { _, t in
            for sec in workspaces.state.spaceBar.spaceLayout { for g in sec.groups where g.contains(t) { shown[g[0]] = t } }
        }
    }

    private var tools: some View {
        ScrollView(.vertical, showsIndicators: false) {
            VStack(spacing: 4) {
                ForEach(Array(sections.enumerated()), id: \.offset) { i, sec in
                    if i > 0 { Divider().frame(width: single ? 32 : 64).padding(.top, 3) }
                    Text(sec.name).font(.system(size: 9)).foregroundStyle(.tertiary).lineLimit(1).minimumScaleFactor(0.8).frame(width: single ? 46 : 72)
                    LazyVGrid(columns: columns, spacing: 4) {
                        ForEach(sec.slots) { slot in button(slot) }
                    }
                }
            }
            .padding(.vertical, 8)
            .frame(maxWidth: .infinity, alignment: .top)
        }
    }

    private func button(_ slot: Slot) -> some View {
        let tool = slot.tool, active = editor.tool == tool, highlight = hovered == tool
        let grouped = settings.value.toolbarFolds && slot.group.count > 1, folds = grouped && !single
        let key = slot.group[0]
        // 弹开时指着哪个工具，这里就先显示哪个
        let face = flyout == key ? (preview.flatMap { slot.group.contains($0) ? $0 : nil } ?? tool) : tool
        return SpaceToolIcon(tool: face)
            .frame(width: 22, height: 22)
            .frame(width: 34, height: 34)
            .background(RoundedRectangle(cornerRadius: 7).fill(active ? Color.accentColor.opacity(0.18) : (highlight ? Color.accentColor.opacity(0.10) : Color.clear)))
            .overlay(alignment: .bottomTrailing) {
                if grouped {
                    Path { p in p.move(to: CGPoint(x: 5, y: 0)); p.addLine(to: CGPoint(x: 5, y: 5)); p.addLine(to: CGPoint(x: 0, y: 5)); p.closeSubpath() }
                        .fill(Color.secondary).frame(width: 5, height: 5).padding(3)
                }
            }
            .foregroundStyle(active || highlight ? Color.accentColor : Color.primary)
            .contentShape(Rectangle())
            .onHover { inside in if inside { hovered = tool } else if hovered == tool { hovered = nil } }
            .toolGroupGesture(key, title: tool.title, folds: folds, press: $press, flyout: $flyout) { editor.tool = tool }
            .modifier(PaletteHint(id: tool.rawValue, info: ToolCard(tool), hints: hints,
                                  enabled: settings.value.toolCards && !(single && grouped), folds: folds, available: flyout == nil) { editor.tool = tool })
            .popover(isPresented: Binding(get: { flyout == key && folds }, set: { if !$0 { if flyout == key { press.dismissed(key, at: ProcessInfo.processInfo.systemUptime) }; flyout = nil } }), arrowEdge: .trailing) {
                ToolFlyoutList(tools: slot.group, current: editor.tool, preview: $preview, title: { $0.title },
                               shortcut: { $0.defaultKey?.uppercased() }, icon: { SpaceToolIcon(tool: $0) }) { t in
                    shown[slot.group[0]] = t
                    editor.tool = t
                    flyout = nil
                }
                .frame(minWidth: 220)
            }
            .flyoutCell(key.rawValue, row, row: single && grouped ? AnyView(rest(slot)) : nil)
            .contextMenu {
                if grouped {
                    ForEach(slot.group) { t in Button(t.title) { shown[slot.group[0]] = t; editor.tool = t } }
                    Divider()
                }
                Button("管理工具栏…") { workspaces.beginManaging() }
            }
    }

    /// 单栏：同组剩下的工具
    private func rest(_ slot: Slot) -> some View {
        FlyoutTools(tools: slot.group.filter { $0 != slot.tool }, current: editor.tool, title: { $0.title },
                    help: { $0.title + ($0.defaultKey.map { "（\($0.uppercased())）" } ?? "") }, icon: { SpaceToolIcon(tool: $0) }) { t in
            shown[slot.group[0]] = t
            editor.tool = t
            row.close()
        }
    }
}
