import SwiftUI
import GeoKernel

/// “全部工具”面板：从工具栏最下面打开，盖在画布左下角。
/// 能搜索、换工作区；单击临时用一次，拖到左边就固定在工具栏里。网页版在 app.js 的 drawToolPanel
struct ToolPanel: View {
    @ObservedObject var editor: EditorModel
    @Binding var isOpen: Bool
    /// 打开时光标放进搜索框；引导里演示时不放，回车要留给“下一步”
    var focuses = true
    @ObservedObject private var workspaces = WorkspaceStore.shared
    @ObservedObject private var settings = SettingsStore.shared
    @ObservedObject private var plugins = PluginStore.shared
    @State private var query = ""
    @State private var hovered: Tool?
    @FocusState private var searching: Bool
    private let columns = Array(repeating: GridItem(.flexible(), spacing: 2, alignment: .leading), count: 4)

    var body: some View {
        let shown = Set(workspaces.shown.layout.flatMap(\.tools)), found = Tool.search(query)
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 7) {
                Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
                TextField("搜索工具", text: $query, prompt: Text("搜索工具，例如 外接圆、中垂线"))
                    .textFieldStyle(.plain).focused($searching)
                    .onSubmit { if let t = found.first?.tools.first { pick(t) } }
                    .onExitCommand { if query.isEmpty { isOpen = false } else { query = "" } }
            }
            .padding(.horizontal, 10).frame(height: 32)
            .background(RoundedRectangle(cornerRadius: 8).fill(Color(nsColor: .textBackgroundColor)))
            .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(Color(nsColor: .separatorColor)))
            .padding(.trailing, workspaces.managing ? 0 : 108)
            .overlay(alignment: .trailing) { if !workspaces.managing { Button("管理工具栏…") { workspaces.beginManaging() }.help("增减工具、换位置") } }
            .padding(12)
            workspaceRow.padding(.horizontal, 12).padding(.bottom, 10)
            Divider()
            ScrollView {
                VStack(alignment: .leading, spacing: 4) {
                    if found.isEmpty {
                        Text("没有找到“\(query)”。换个叫法试试，或在“说明”里搜。").foregroundStyle(.secondary).padding(.vertical, 24).frame(maxWidth: .infinity)
                    }
                    ForEach(found, id: \.name) { sec in
                        Text(sec.name).font(.system(size: 12, weight: .semibold)).foregroundStyle(.secondary).padding(.top, 8).padding(.leading, 2)
                        LazyVGrid(columns: columns, spacing: 2) {
                            ForEach(sec.tools) { t in item(t, shown.contains(t.rawValue)) }
                        }
                    }
                }
                .padding(.horizontal, 12).padding(.bottom, 10)
            }
            Divider()
            HStack(spacing: 14) {
                Text(workspaces.managing ? "单击或拖到左边，放进工具栏" : "蓝色的已经在工具栏里").foregroundStyle(.secondary).lineLimit(1)
                Spacer(minLength: 0)
                Toggle("单栏", isOn: $settings.value.toolbarSingle).help("工具栏只有一列，鼠标停上去展开同组的工具")
                Toggle("同类收在一格", isOn: Binding(get: { settings.value.toolbarFolds }, set: { settings.value.toolbarFolded = $0 }))
                    .disabled(settings.value.toolbarSingle)
                    .help("一格只显示一个工具，右下角有小三角的，双击或长按换同组的")
                Toggle("显示名字", isOn: $settings.value.toolNames)
            }
            .font(.system(size: 12)).toggleStyle(.switch).controlSize(.mini).fixedSize(horizontal: false, vertical: true)
            .padding(.horizontal, 14).frame(height: 38)
        }
        .frame(width: 520)
        .guideAnchor("panel")
        .background(RoundedRectangle(cornerRadius: 12).fill(Color(nsColor: .windowBackgroundColor)))
        .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(Color(nsColor: .separatorColor)))
        .shadow(color: .black.opacity(0.18), radius: 18, y: 8)
        .onAppear { if focuses { DispatchQueue.main.async { searching = true } } }
    }

    private func pick(_ t: Tool) {
        editor.tool = t
        isOpen = false
    }

    private func add(_ t: Tool) {
        guard !workspaces.current.tools.contains(t.rawValue) else { editor.status.message = "“\(t.shortName)”已经在工具栏里了"; return }
        workspaces.place(t.rawValue)
        editor.status.message = "“\(t.shortName)”放进工具栏了"
    }

    private var workspaceRow: some View {
        VStack(alignment: .leading, spacing: 6) {
            FlowLayout(spacing: 6) {
                ForEach(Array(workspaces.byKind.enumerated()), id: \.element.id) { i, w in
                    let on = w.id == workspaces.shown.id
                    if i == workspaces.fixedCount { Text("自定义").foregroundStyle(.secondary).padding(.vertical, 4).padding(.leading, i > 0 ? 6 : 0) }
                    chip(w.name, on: on) { workspaces.currentID = w.id }
                        .guideAnchor(w.id == ToolWorkspace.solid.id ? "workspace" : "workspace:" + w.id)
                        .contextMenu {
                            Button("改名、重新排列…") { workspaces.focus = w.id; SettingsWindow.show(.workspaces) }
                            if w.builtin {
                                Button("恢复成自带的样子") { workspaces.change { $0.restore(w.id) } }.disabled(!workspaces.state.isModified(w.id))
                            } else {
                                Button("删除“\(w.name)”", role: .destructive) { workspaces.change { $0.delete(w.id) } }
                            }
                        }
                        .accessibilityAddTraits(on ? .isSelected : [])
                }
                chip("＋ 新建", on: false) { editor.status.message = "另存成“\(workspaces.duplicateCurrent())”了，加减工具只改它。右键它的名字可以改名" }
                    .help("以现在这套为底，另存一套自己的")
            }
            if let note = workspaces.shown.note { Text(note).font(.system(size: 12)).foregroundStyle(.secondary) }
        }
    }

    private func chip(_ title: String, on: Bool, _ action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title).font(.system(size: 12.5)).padding(.horizontal, 10).padding(.vertical, 4)
                .foregroundStyle(on ? Color.white : .primary)
                .background(Capsule().fill(on ? Color.accentColor : Color.secondary.opacity(0.13)))
                .contentShape(Capsule())
        }
        .buttonStyle(.plain)
    }

    private func item(_ t: Tool, _ pinned: Bool) -> some View {
        HStack(spacing: 7) {
            ToolIcon(tool: t).frame(width: 20, height: 20)
            Text(t.shortName).font(.system(size: 12.5)).lineLimit(1)
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 7).frame(height: 32)
        .foregroundStyle(pinned ? Color.accentColor : .primary)
        .background(RoundedRectangle(cornerRadius: 7).fill(Color.accentColor.opacity(editor.isOn(t) ? 0.18 : hovered == t ? 0.10 : 0)))
        .contentShape(Rectangle())
        .guideAnchor(t == GuideStep.demoTool ? "demo" : "panel:" + t.rawValue)
        .onTapGesture { if workspaces.managing { add(t) } else { pick(t) } }
        .modifier(DragWhenManaging(tool: t, on: workspaces.managing))
        .onHover { if $0 { hovered = t } else if hovered == t { hovered = nil } }
        .contextMenu {
            if !workspaces.managing { Button("管理工具栏…") { workspaces.beginManaging() } }
            else if !pinned { Button("放进工具栏") { add(t) } }
            else if !workspaces.current.isFixed(t.rawValue) { Button("从工具栏去掉“\(t.shortName)”") { workspaces.hide(t) } }
        }
        .help(t.title)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(t.title).accessibilityAddTraits(.isButton).accessibilityAction { pick(t) }
    }
}

/// 只有管理工具栏时才能拖
private struct DragWhenManaging: ViewModifier {
    let tool: Tool, on: Bool
    func body(content: Content) -> some View {
        if on { content.onDrag { PaletteDrop.provider([tool.rawValue]) } preview: { ToolIcon(tool: tool).frame(width: 24, height: 24).padding(6) } } else { content }
    }
}
