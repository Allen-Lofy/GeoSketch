import SwiftUI
import GeoKernel

struct ToolPalette: View {
    @ObservedObject var editor: EditorModel
    @ObservedObject var workspaces = WorkspaceStore.shared
    @ObservedObject private var shortcuts = ShortcutStore.shared
    private let columns = [GridItem(.fixed(34), spacing: 4), GridItem(.fixed(34), spacing: 4)]

    /// 当前工作区里的工具（按分组，空组不显示）
    private var groups: [[Tool]] {
        let w = workspaces.current
        return Tool.groups.map { $0.filter(w.contains) }.filter { !$0.isEmpty }
    }

    var body: some View {
        ScrollView(.vertical, showsIndicators: false) {
            VStack(spacing: 4) {
                ForEach(Array(groups.enumerated()), id: \.offset) { i, group in
                    if i > 0 { Divider().frame(width: 64).padding(.vertical, 3) }
                    LazyVGrid(columns: columns, spacing: 4) {
                        ForEach(group) { tool in
                            Button { editor.tool = tool } label: {
                                ToolIcon(tool: tool)
                                    .frame(width: 22, height: 22)
                                    .frame(width: 34, height: 34)
                                    .background(
                                        RoundedRectangle(cornerRadius: 7)
                                            .fill(editor.tool == tool ? Color.accentColor.opacity(0.18) : .clear)
                                    )
                                    .foregroundStyle(editor.tool == tool ? Color.accentColor : Color.primary)
                                    .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                            .help(tool.title + (shortcuts.combo(tool).map { "（\($0.display)）" } ?? ""))
                            .contextMenu {
                                if tool != .select {
                                    Button("在工具栏中隐藏“\(tool.title)”") { workspaces.hide(tool) }
                                }
                                workspaceItems
                            }
                        }
                    }
                }
            }
            .padding(.vertical, 10)
            .frame(maxWidth: .infinity, minHeight: 300, alignment: .top)
            .contentShape(Rectangle())
            .contextMenu { workspaceItems }
        }
        .frame(width: 84)
        .background(.background)
    }

    /// 右键菜单：切换 / 编辑工作区（与“窗口 → 工作区”相同）
    @ViewBuilder
    private var workspaceItems: some View {
        Picker("工作区", selection: $workspaces.currentID) {
            ForEach(workspaces.all) { Text($0.name).tag($0.id) }
        }
        Button("编辑工作区…") { SettingsWindow.show(.workspaces) }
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
