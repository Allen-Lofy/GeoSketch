import SwiftUI
import GeoKernel

// MARK: - 说明面板

struct HelpView: View {
    @ObservedObject var editor: EditorModel
    @ObservedObject private var shortcuts = ShortcutStore.shared
    @State private var query = ""
    @State private var expanded: Set<Tool> = []
    /// 入门那一块展开着；第一次打开、或者从“帮助 → 入门”进来时是展开的
    @AppStorage(HelpTopic.introOpenKey) private var introOpen = true

    /// 快捷键可以自定义，所以这一条按当前设置生成
    private var topics: [HelpTopic] {
        let tools = Tool.allCases.compactMap { t in shortcuts.combo(t).map { "\($0.display) \(t.title)" } }
        let commands = EditorCommand.allCases.compactMap { c in shortcuts.combo(c).map { "\($0.display) \(c.title)" } }
        // 入门平时在最上面单独一块，搜索时才混在这里
        let intro = query.trimmingCharacters(in: .whitespaces).isEmpty ? [] : HelpTopic.intro
        return intro + HelpTopic.all + [HelpTopic(id: "keys", title: "快捷键", icon: "keyboard",
                                          lines: ["在 设置（⌘,）→ 快捷键 里可以全部自定义"] + tools + commands + ["⌘Z 撤销　⇧⌘Z 重做"])]
    }

    private func matches(_ tool: Tool) -> Bool {
        let q = query.trimmingCharacters(in: .whitespaces)
        if q.isEmpty { return true }
        let h = tool.help
        return ([tool.title] + h.steps + h.tips).contains { $0.localizedCaseInsensitiveContains(q) }
    }

    private func matches(_ topic: HelpTopic) -> Bool {
        let q = query.trimmingCharacters(in: .whitespaces)
        if q.isEmpty { return true }
        return ([topic.title] + topic.lines).contains { $0.localizedCaseInsensitiveContains(q) }
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
                TextField("搜索工具或功能，例如 截面、滑块", text: $query)
                    .textFieldStyle(.plain)
                if !query.isEmpty {
                    Button { query = "" } label: { Image(systemName: "xmark.circle.fill") }
                        .buttonStyle(.borderless).foregroundStyle(.secondary)
                }
            }
            .padding(7)
            .background(RoundedRectangle(cornerRadius: 7).fill(Color.primary.opacity(0.06)))
            .padding(.horizontal, 10)
            .padding(.vertical, 8)
            Divider()
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    if query.isEmpty {
                        introCard
                    }
                    if query.isEmpty, editor.tool != .select {
                        currentToolCard
                    }
                    toolList
                    topicList
                    if !anyMatch {
                        Text("没有找到“\(query)”相关的说明")
                            .foregroundStyle(.secondary)
                            .frame(maxWidth: .infinity)
                            .padding(.top, 30)
                    }
                }
                .padding(12)
            }
        }
    }

    private var anyMatch: Bool {
        Tool.allCases.contains(where: matches) || topics.contains(where: matches)
    }

    /// 入门：界面、设置在哪、第一张图……可以收起
    private var introCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            Button { introOpen.toggle() } label: {
                HStack(spacing: 8) {
                    Image(systemName: "chevron.right")
                        .font(.system(size: 9, weight: .semibold))
                        .rotationEffect(.degrees(introOpen ? 90 : 0))
                        .foregroundStyle(.secondary)
                        .frame(width: 10)
                    Image(systemName: "graduationcap").foregroundStyle(Color.accentColor)
                    Text("入门").font(.headline)
                    Spacer()
                    if !introOpen { Text("展开").font(.caption).foregroundStyle(.secondary) }
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            if introOpen {
                ForEach(HelpTopic.intro) { t in
                    VStack(alignment: .leading, spacing: 5) {
                        Label(t.title, systemImage: t.icon).font(.callout.weight(.medium))
                        ForEach(t.lines, id: \.self) { bullet($0) }
                    }
                }
                HStack {
                    if let url = URL(string: HelpTopic.guideURL) {
                        Link("带截图的完整指南", destination: url).font(.callout)
                    }
                    Spacer()
                    Button("收起") { introOpen = false }.controlSize(.small)
                }
            }
        }
        .padding(10)
        .background(RoundedRectangle(cornerRadius: 9).fill(Color.primary.opacity(0.04)))
        .overlay(RoundedRectangle(cornerRadius: 9).stroke(Color.primary.opacity(0.1)))
    }

    /// 正在使用的工具
    private var currentToolCard: some View {
        let tool = editor.tool
        return VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                ToolIcon(tool: tool).frame(width: 20, height: 20).foregroundStyle(Color.accentColor)
                VStack(alignment: .leading, spacing: 1) {
                    Text("当前工具").font(.caption).foregroundStyle(.secondary)
                    Text(tool.title).font(.headline)
                }
                Spacer()
                shortcutBadge(tool)
            }
            ToolHelpBody(help: tool.help)
        }
        .padding(10)
        .background(RoundedRectangle(cornerRadius: 9).fill(Color.accentColor.opacity(0.08)))
        .overlay(RoundedRectangle(cornerRadius: 9).stroke(Color.accentColor.opacity(0.3)))
    }

    @ViewBuilder
    private var toolList: some View {
        ForEach(Array(Tool.groups.enumerated()), id: \.offset) { i, group in
            let tools = group.filter(matches)
            if !tools.isEmpty {
                VStack(alignment: .leading, spacing: 2) {
                    Text(i < Tool.groupTitles.count ? Tool.groupTitles[i] : "其他")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.secondary)
                        .padding(.bottom, 2)
                    ForEach(tools) { tool in toolRow(tool) }
                }
            }
        }
    }

    private func toolRow(_ tool: Tool) -> some View {
        let open = expanded.contains(tool) || !query.trimmingCharacters(in: .whitespaces).isEmpty
        return VStack(alignment: .leading, spacing: 6) {
            Button {
                if expanded.contains(tool) { expanded.remove(tool) } else { expanded.insert(tool) }
            } label: {
                HStack(spacing: 8) {
                    Image(systemName: "chevron.right")
                        .font(.system(size: 9, weight: .semibold))
                        .rotationEffect(.degrees(open ? 90 : 0))
                        .foregroundStyle(.secondary)
                        .frame(width: 10)
                    ToolIcon(tool: tool).frame(width: 18, height: 18)
                    Text(tool.title).lineLimit(1)
                    Spacer()
                    shortcutBadge(tool)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            if open {
                VStack(alignment: .leading, spacing: 8) {
                    ToolHelpBody(help: tool.help)
                    if editor.tool != tool {
                        Button("使用这个工具") { editor.tool = tool }
                            .controlSize(.small)
                    }
                }
                .padding(.leading, 18)
                .padding(.bottom, 4)
            }
        }
        .padding(.vertical, 3)
    }

    @ViewBuilder
    private func shortcutBadge(_ tool: Tool) -> some View {
        if let k = shortcuts.combo(tool) {
            Text(k.display)
                .font(.system(size: 10, weight: .medium, design: .monospaced))
                .padding(.horizontal, 5).padding(.vertical, 1)
                .background(RoundedRectangle(cornerRadius: 4).stroke(Color.secondary.opacity(0.5)))
                .foregroundStyle(.secondary)
        }
    }

    @ViewBuilder
    private var topicList: some View {
        let topics = topics.filter(matches)
        if !topics.isEmpty {
            VStack(alignment: .leading, spacing: 10) {
                Text("通用功能")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)
                ForEach(topics) { t in
                    VStack(alignment: .leading, spacing: 5) {
                        Label(t.title, systemImage: t.icon).font(.callout.weight(.medium))
                        ForEach(t.lines, id: \.self) { line in
                            bullet(line)
                        }
                    }
                }
            }
            .padding(.top, 4)
        }
    }

    private func bullet(_ s: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 6) {
            Text("•").foregroundStyle(.secondary)
            Text(s).fixedSize(horizontal: false, vertical: true)
        }
        .font(.callout)
    }
}

/// 一个工具的步骤 + 技巧
struct ToolHelpBody: View {
    let help: ToolHelp

    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            ForEach(Array(help.steps.enumerated()), id: \.offset) { i, s in
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    Text(help.steps.count > 1 ? "\(i + 1)" : "•")
                        .font(.caption2.weight(.bold))
                        .foregroundStyle(.white)
                        .frame(width: 15, height: 15)
                        .background(Circle().fill(help.steps.count > 1 ? Color.accentColor : Color.secondary))
                    Text(s).fixedSize(horizontal: false, vertical: true)
                }
                .font(.callout)
            }
            ForEach(help.tips, id: \.self) { t in
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    Image(systemName: "lightbulb").font(.caption).foregroundStyle(.orange)
                        .frame(width: 15)
                    Text(t).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                }
                .font(.callout)
            }
        }
    }
}
