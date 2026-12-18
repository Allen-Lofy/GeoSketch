import SwiftUI
import GeoKernel

/// 左侧工具栏：按工作区的分栏显示。折叠模式下每组只显示一个工具（右下角小三角），双击、长按或右键弹出同组的工具
struct ToolPalette: View {
    @ObservedObject var editor: EditorModel
    @ObservedObject var workspaces = WorkspaceStore.shared
    @ObservedObject private var shortcuts = ShortcutStore.shared
    @ObservedObject private var settings = SettingsStore.shared
    private let columns = [GridItem(.fixed(34), spacing: 4), GridItem(.fixed(34), spacing: 4)]
    /// 折叠时每组上次用的工具（组里第一个工具 → 显示的工具）
    @State private var shown: [String: Tool] = [:]
    /// 弹出同组工具的那一组
    @State private var flyout: String?
    @State private var press = ToolGroupPress<String>()
    @State private var hovered: Tool?

    private struct Slot: Identifiable {
        var tool: Tool
        var group: [Tool]
        var id: String { tool.rawValue }
    }

    /// 当前工作区的分栏（空栏不显示）。折叠时每组只留一个
    private var sections: [[Slot]] {
        let folded = settings.value.toolbarFolded
        return workspaces.current.layout.compactMap { sec in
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
        ScrollView(.vertical, showsIndicators: false) {
            VStack(spacing: 4) {
                ForEach(Array(sections.enumerated()), id: \.offset) { i, slots in
                    if i > 0 { Divider().frame(width: 64).padding(.top, 3) }
                    LazyVGrid(columns: columns, spacing: 4) {
                        ForEach(slots) { slot in button(slot) }
                    }
                }
            }
            .padding(.vertical, 8)
            .frame(maxWidth: .infinity, minHeight: 300, alignment: .top)
            .contentShape(Rectangle())
            .contextMenu { workspaceItems }
        }
        .frame(width: 84)
        .background(.background)
        .onChange(of: editor.tool) { _, t in
            // 用快捷键换了工具：折叠时让它所在的组显示它
            for sec in workspaces.current.layout { for g in sec.groups where g.contains(t.rawValue) { if let k = g.first { shown[k] = t } } }
        }
    }

    private func button(_ slot: Slot) -> some View {
        let tool = slot.tool, active = editor.tool == tool
        let highlight = hovered == tool
        let folds = settings.value.toolbarFolded && slot.group.count > 1
        let key = slot.group[0].rawValue
        return ToolIcon(tool: tool)
            .frame(width: 22, height: 22)
            .frame(width: 34, height: 34)
            // 选中态保持 0.18 强调色背景，未选中悬停态使用 0.10 强调色背景，悬停与选中图标均高亮为强调色
            .background(RoundedRectangle(cornerRadius: 7).fill(active ? Color.accentColor.opacity(0.18) : (highlight ? Color.accentColor.opacity(0.10) : Color.clear)))
            .overlay(alignment: .bottomTrailing) {
                if folds {
                    Path { p in p.move(to: CGPoint(x: 5, y: 0)); p.addLine(to: CGPoint(x: 5, y: 5)); p.addLine(to: CGPoint(x: 0, y: 5)); p.closeSubpath() }
                        .fill(Color.secondary).frame(width: 5, height: 5).padding(3)
                }
            }
            .foregroundStyle(active || highlight ? Color.accentColor : Color.primary)
            .contentShape(Rectangle())
            .onHover { inside in
                if inside { hovered = tool } else if hovered == tool { hovered = nil }
            }
            .onDisappear { if hovered == tool { hovered = nil } }
            .toolGroupGesture(key, title: tool.title, folds: folds, press: $press, flyout: $flyout) { editor.tool = tool }
            .help(tool.title + (shortcuts.combo(tool).map { "（\($0.display)）" } ?? "") + (folds ? "；双击、长按或右键换成同组的工具" : ""))
            .popover(isPresented: Binding(get: { flyout == key && folds }, set: { if !$0 { if flyout == key { press.dismissed(key, at: ProcessInfo.processInfo.systemUptime) }; flyout = nil } }), arrowEdge: .trailing) {
                VStack(alignment: .leading, spacing: 2) {
                    ForEach(slot.group) { t in
                        Button {
                            shown[slot.group[0].rawValue] = t
                            editor.tool = t
                            flyout = nil
                        } label: {
                            HStack(spacing: 8) {
                                ToolIcon(tool: t).frame(width: 18, height: 18)
                                Text(t.title).lineLimit(1)
                                Spacer(minLength: 12)
                                if let c = shortcuts.combo(t) { Text(c.display).foregroundStyle(.secondary).font(.caption) }
                            }
                            .padding(.horizontal, 8).padding(.vertical, 5)
                            .background(RoundedRectangle(cornerRadius: 5).fill(t == editor.tool ? Color.accentColor.opacity(0.15) : .clear))
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(6)
                .frame(minWidth: 200)
            }
            .contextMenu {
                if folds {
                    ForEach(slot.group) { t in
                        Button(t.title) { shown[slot.group[0].rawValue] = t; editor.tool = t }
                    }
                    Divider()
                }
                if tool != .select {
                    Button("在工具栏中隐藏“\(tool.title)”") { workspaces.hide(tool) }
                }
                Toggle("折叠工具栏（双击或长按换同组工具）", isOn: $settings.value.toolbarFolded)
                workspaceItems
            }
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

/// 用路径画的工具图标
struct ToolIcon: View {
    let tool: Tool

    var body: some View {
        if tool == .select {
            Image(systemName: "cursorarrow").font(.system(size: 16))
        } else if tool == .text {
            Text("Tx").font(.system(size: 15, weight: .medium, design: .serif)).italic()
        } else {
            Canvas { ctx, size in
                tool.drawIcon(&ctx, size)
            }
        }
    }
}
