import SwiftUI

/// 三维画板左侧的工具栏：样子和二维的 ToolPalette 一致（两列图标、分栏标题、悬停变蓝、折叠时双击或长按换同组工具）
struct SpaceToolPalette: View {
    @ObservedObject var editor: SpaceEditorModel
    @ObservedObject private var settings = SettingsStore.shared
    @State private var hovered: SpaceTool?
    @State private var flyout: SpaceTool?
    @State private var press = ToolGroupPress<SpaceTool>()
    /// 折叠时每组当前显示哪个工具（键是这组的第一个工具）
    @State private var shown: [SpaceTool: SpaceTool] = [:]

    private let columns = [GridItem(.fixed(34), spacing: 4), GridItem(.fixed(34), spacing: 4)]

    private struct Slot: Identifiable {
        var tool: SpaceTool
        var group: [SpaceTool]
        var id: String { tool.rawValue }
    }

    private var sections: [(name: String, slots: [Slot])] {
        let folded = settings.value.toolbarFolded
        return SpaceTool.defaultLayout.map { sec in
            let slots: [Slot] = sec.groups.flatMap { g -> [Slot] in
                guard folded, g.count > 1 else { return g.map { Slot(tool: $0, group: g) } }
                let t = g.contains(editor.tool) ? editor.tool : (shown[g[0]].flatMap { g.contains($0) ? $0 : nil } ?? g[0])
                return [Slot(tool: t, group: g)]
            }
            return (sec.name, slots)
        }
    }

    var body: some View {
        ScrollView(.vertical, showsIndicators: false) {
            VStack(spacing: 4) {
                ForEach(Array(sections.enumerated()), id: \.offset) { i, sec in
                    if i > 0 { Divider().frame(width: 64).padding(.top, 3) }
                    Text(sec.name).font(.system(size: 9)).foregroundStyle(.tertiary).lineLimit(1).frame(width: 72)
                    LazyVGrid(columns: columns, spacing: 4) {
                        ForEach(sec.slots) { slot in button(slot) }
                    }
                }
            }
            .padding(.vertical, 8)
            .frame(maxWidth: .infinity, alignment: .top)
        }
        .frame(width: 84)
        .background(.background)
        .onChange(of: editor.tool) { _, t in
            for sec in SpaceTool.defaultLayout { for g in sec.groups where g.contains(t) { shown[g[0]] = t } }
        }
    }

    private func button(_ slot: Slot) -> some View {
        let tool = slot.tool, active = editor.tool == tool, highlight = hovered == tool
        let folds = settings.value.toolbarFolded && slot.group.count > 1
        let key = slot.group[0]
        return SpaceToolIcon(tool: tool)
            .frame(width: 22, height: 22)
            .frame(width: 34, height: 34)
            .background(RoundedRectangle(cornerRadius: 7).fill(active ? Color.accentColor.opacity(0.18) : (highlight ? Color.accentColor.opacity(0.10) : Color.clear)))
            .overlay(alignment: .bottomTrailing) {
                if folds {
                    Path { p in p.move(to: CGPoint(x: 5, y: 0)); p.addLine(to: CGPoint(x: 5, y: 5)); p.addLine(to: CGPoint(x: 0, y: 5)); p.closeSubpath() }
                        .fill(Color.secondary).frame(width: 5, height: 5).padding(3)
                }
            }
            .foregroundStyle(active || highlight ? Color.accentColor : Color.primary)
            .contentShape(Rectangle())
            .onHover { inside in if inside { hovered = tool } else if hovered == tool { hovered = nil } }
            .toolGroupGesture(key, title: tool.title, folds: folds, press: $press, flyout: $flyout) { editor.tool = tool }
            .help(tool.title + (tool.defaultKey.map { "（\($0.uppercased())）" } ?? "") + (folds ? "；双击、长按或右键换成同组的工具" : ""))
            .popover(isPresented: Binding(get: { flyout == key && folds }, set: { if !$0 { if flyout == key { press.dismissed(key, at: ProcessInfo.processInfo.systemUptime) }; flyout = nil } }), arrowEdge: .trailing) {
                VStack(alignment: .leading, spacing: 2) {
                    ForEach(slot.group) { t in
                        Button {
                            shown[slot.group[0]] = t
                            editor.tool = t
                            flyout = nil
                        } label: {
                            HStack(spacing: 8) {
                                SpaceToolIcon(tool: t).frame(width: 18, height: 18)
                                Text(t.title).lineLimit(1)
                                Spacer(minLength: 12)
                                if let k = t.defaultKey { Text(k.uppercased()).foregroundStyle(.secondary).font(.caption) }
                            }
                            .padding(.horizontal, 8).padding(.vertical, 5)
                            .background(RoundedRectangle(cornerRadius: 5).fill(t == editor.tool ? Color.accentColor.opacity(0.15) : .clear))
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(6)
                .frame(minWidth: 220)
            }
            .contextMenu {
                if folds {
                    ForEach(slot.group) { t in Button(t.title) { shown[slot.group[0]] = t; editor.tool = t } }
                    Divider()
                }
                Toggle("折叠工具栏（双击或长按换同组工具）", isOn: $settings.value.toolbarFolded)
            }
    }
}
