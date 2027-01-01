import SwiftUI
import GeoKernel

/// 设置 → 工作区
struct WorkspacePane: View {
    /// 设置窗口里传进来的是草稿（点“保存”才生效）
    @ObservedObject var store: WorkspaceStore
    /// 折叠工具栏的开关在常规设置里，这里也放一个（同样是草稿）
    @ObservedObject var settings: SettingsStore
    @ObservedObject private var active = WorkspaceStore.shared
    @State private var selected: String?

    init(store: WorkspaceStore, settings: SettingsStore) {
        self.store = store
        self.settings = settings
        _selected = State(initialValue: store.currentID)
    }
    @State private var nameInput: (original: String, text: String)?
    @State private var confirmRestore = false
    @FocusState private var nameFocused: Bool

    private var workspace: ToolWorkspace? { selected.flatMap { store.state[$0] } }

    var body: some View {
        HStack(spacing: 0) {
            VStack(spacing: 0) {
                List(selection: $selected) {
                    // 三维画板只有一份工具栏，单独放在下面
                    Section { ForEach(store.all) { w in
                        HStack(spacing: 6) {
                            Image(systemName: w.id == active.currentID ? "checkmark" : "clock")
                                .frame(width: 12).opacity(w.id == store.currentID ? 1 : 0)
                            Text(w.name).lineLimit(1).help(w.note.map { w.name + "：" + $0 } ?? w.name)
                            Spacer(minLength: 0)
                            if store.state.isModified(w.id) { Image(systemName: "pencil").foregroundStyle(.secondary).help("已自定义此工作区") }
                        }
                        .tag(w.id)
                    }
                    .onMove { from, to in
                        var ids = store.all.map(\.id)
                        ids.move(fromOffsets: from, toOffset: to)
                        store.change { $0.order = ids }
                    } }
                    Section("三维画板") {
                        HStack(spacing: 6) {
                            Image(systemName: "move.3d").frame(width: 12)
                            Text(ToolWorkspace.space.name).lineLimit(1)
                            Spacer(minLength: 0)
                            if store.state.space != nil { Image(systemName: "pencil").foregroundStyle(.secondary).help("已改过") }
                        }
                        .tag(ToolWorkspace.space.id)
                    }
                }
                Divider()
                HStack(spacing: 4) {
                    Button { add(from: workspace.flatMap { $0.isSpace ? nil : $0 } ?? store.current) } label: {
                        Image(systemName: "plus").frame(width: 18, height: 18)
                    }
                    .help("新建工作区（以选中的为底）")
                    Button(action: remove) { Image(systemName: "minus").frame(width: 18, height: 18) }
                        .disabled(workspace?.isSpace != false || workspace?.fixedSections != 0 || store.all.count < 2)
                        .help("删除选中的工作区")
                    Spacer()
                    Button("恢复自带…") { confirmRestore = true }
                        .disabled(!store.state.builtinsChanged)
                }
                .buttonStyle(.borderless)
                .padding(8)
            }
            .frame(width: 166)
            Divider()
            if let w = workspace { detail(w) } else {
                Text("选择一个工作区").foregroundStyle(.secondary).frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .onChange(of: selected) { nameInput = nil }
        .onChange(of: store.focus, initial: true) { if let f = store.focus { selected = f; store.focus = nil } }
        .onChange(of: store.all.map(\.id)) {
            // 还原或导入后，之前选中的草稿可能已经不存在。
            if workspace == nil { selected = store.currentID }
        }
        .confirmationDialog("恢复自带工作区？", isPresented: $confirmRestore) {
            Button("恢复") { store.change { $0.restoreBuiltins() }; nameInput = nil }
        } message: {
            Text("自带工作区的改名、增减工具和删除，还有三维工具栏都会还原；自己新建的工作区不受影响。")
        }
    }

    private func detail(_ w: ToolWorkspace) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                if w.isSpace {
                    Text(w.name).font(.headline)
                    Text("所有三维画板共用").foregroundStyle(.secondary).fixedSize()
                } else {
                    if w.fixedSections > 0 {
                        Text(w.name).font(.headline)
                    } else {
                        // 每次输入都更新草稿，避免直接点保存或按 ⌘S 漏掉改名。
                        // 编辑时保留原始输入，结束后再显示去重、去空格后的名字。
                        TextField("工作区名称", text: Binding(get: { nameInput?.text ?? w.name }, set: { text in
                            let original = nameInput?.original ?? w.name
                            nameInput = (original, text)
                            let name = text.trimmingCharacters(in: .whitespaces).isEmpty ? original : text
                            store.change { $0.update(w.id) { $0.name = name } }
                        }))
                        .frame(minWidth: 70, maxWidth: 220)
                        .focused($nameFocused)
                        .onSubmit { nameInput = nil }
                        .onChange(of: nameFocused) { if !nameFocused { nameInput = nil } }
                    }
                    if w.id == store.currentID {
                        Text(w.id == active.currentID ? "当前工作区" : "保存后启用")
                            .foregroundStyle(.secondary).fixedSize()
                    } else {
                        Button("设为当前工作区") { store.currentID = w.id }
                            .fixedSize().help("保存设置后切换到这个工作区")
                    }
                }
                Spacer(minLength: 12)
                Text("工具栏").fixedSize()
                Picker("工具栏", selection: $settings.value.toolbarMode) {
                    Text("展开").tag(AppSettings.ToolbarMode.expanded)
                    Text("折叠").tag(AppSettings.ToolbarMode.folded)
                    Text("单栏").tag(AppSettings.ToolbarMode.single)
                }
                .labelsHidden().pickerStyle(.segmented).fixedSize()
                .help("展开、折叠都是两列：折叠时每组只显示一个图标，右下角有小三角，双击、长按或右键换同组的。单栏只有一列，鼠标停上去展开同组的")
            }
            if let note = w.note { Text(note).font(.callout).foregroundStyle(.secondary) }
            if w.fixedSections > 0 {
                HStack {
                    Text("标准模式上面的部分固定。想全部自己排，用它另建一套。").font(.callout).foregroundStyle(.secondary)
                    Button("另存一套") { add(from: w) }
                }
            }
            SectionEditor(store: store, workspaceID: w.id)
                .id(w.id)
            Text("拖到图标前插入，拖到 + 新建组，拖到右侧隐藏工具。保存设置后生效。")
                .font(.caption).foregroundStyle(.secondary)
        }
        .padding(12)
    }

    private func add(from w: ToolWorkspace) {
        var id = ""
        store.change { id = $0.create(name: w.fixedSections > 0 ? "我的工作区" : w.name + " 副本", tools: w.tools, sections: w.sections) }
        selected = id
    }

    private func remove() {
        guard let id = selected, let i = store.all.firstIndex(where: { $0.id == id }) else { return }
        store.change { $0.delete(id) }
        let rest = store.all
        selected = rest[min(i, rest.count - 1)].id
    }
}

// MARK: - 分栏、分组编辑

/// 工作区的分栏和分组：拖动工具换组、换栏、隐藏
struct SectionEditor: View {
    @ObservedObject var store: WorkspaceStore
    let workspaceID: String
    @State private var over: String?
    @State private var hovered: String?

    private var w: ToolWorkspace? { store.state[workspaceID] }

    typealias Target = ToolWorkspace.LayoutTarget

    private func update(_ body: (inout ToolWorkspace) -> Void) { store.change { $0.update(workspaceID, body) } }
    private func move(_ raw: String, to t: Target) { update { $0.moveTool(raw, to: t) } }

    var body: some View {
        if let w {
            let secs = w.layout
            let shown = Set(secs.flatMap(\.tools))
            let pool = w.available.map(\.id).filter { !shown.contains($0) }
            HStack(alignment: .top, spacing: 10) {
                ScrollView {
                    VStack(alignment: .leading, spacing: 10) {
                        ForEach(Array(secs.enumerated()), id: \.offset) { si, sec in
                            let fixed = si < w.fixedSections
                            VStack(alignment: .leading, spacing: 5) {
                                HStack(spacing: 6) {
                                    if w.fixedSections > 0 {
                                        Text(sec.name).font(.callout.weight(.semibold))
                                    } else {
                                        TextField("分栏名字", text: Binding(get: { sec.name }, set: { n in update { $0.renameSection(si, n) } }))
                                            .textFieldStyle(.plain).font(.callout.weight(.semibold)).frame(maxWidth: 200)
                                    }
                                    Spacer()
                                    if fixed {
                                        Text("固定").font(.caption).foregroundStyle(.secondary)
                                    } else {
                                        if w.fixedSections == 0 {
                                            Button { update { $0.moveSection(si, by: -1) } } label: { Image(systemName: "chevron.up") }
                                                .disabled(si == 0).help("上移这一栏")
                                            Button { update { $0.moveSection(si, by: 1) } } label: { Image(systemName: "chevron.down") }
                                                .disabled(si == secs.count - 1).help("下移这一栏")
                                        }
                                        Button { update { $0.removeSection(si) } } label: { Image(systemName: "trash") }
                                            .help(w.fixedSections > 0 ? "清空自选工具" : "删除这一栏（里面的工具挪到右边“未用的工具”）")
                                    }
                                }
                                .buttonStyle(.borderless)
                                // 一个虚线框是一组；折叠工具栏时一组只显示一个图标
                                FlowLayout(spacing: 8) {
                                    ForEach(Array(sec.groups.enumerated()), id: \.offset) { gi, g in
                                        zone("g\(si)-\(gi)", target: .group(si, gi, before: nil)) {
                                            ForEach(g, id: \.self) { raw in chip(raw, before: (si, gi)) }
                                        }
                                    }
                                    if !fixed {
                                        zone("n\(si)", target: .newGroup(si)) {
                                            Image(systemName: "plus").foregroundStyle(.tertiary).frame(width: Self.chipSide, height: Self.chipSide)
                                        }
                                        .help("拖到这里另起一组")
                                    }
                                }
                                .allowsHitTesting(!fixed)
                            }
                            .opacity(fixed ? 0.6 : 1)
                            Divider()
                        }
                        HStack {
                            if w.fixedSections == 0 { Button("新建分栏") { update { $0.addSection() } } }
                            Spacer()
                            Button("恢复默认排列") { store.change { $0.update(workspaceID) { $0.sections = nil } } }
                                .disabled(w.sections == nil)
                                .help("按默认的分栏、分组重新排（显示哪些工具不变）")
                        }
                    }
                    .padding(4)
                }
                // 没放进工具栏的工具单独一栏，往左拖就加进去
                VStack(alignment: .leading, spacing: 6) {
                    Text("未用的工具（\(pool.count)）").font(.callout.weight(.semibold))
                    GeometryReader { area in
                        ScrollView {
                            zone("pool", target: .pool, fillHeight: area.size.height) {
                                ForEach(pool, id: \.self) { raw in chip(raw, before: nil) }
                            }
                        }
                    }
                }
                .frame(width: 146)
            }
            Label(hovered.map(title) ?? Self.nameHint.0, systemImage: Self.nameHint.1)
                .font(.callout).foregroundStyle(hovered == nil ? Color.secondary : Color.primary)
                .lineLimit(1)
        }
    }

    /// 一个能放工具的虚线框
    private func zone<C: View>(_ key: String, target: Target, fillHeight: CGFloat? = nil, @ViewBuilder _ content: () -> C) -> some View {
        FlowLayout(spacing: 4) { content() }
            .padding(4)
            .frame(maxWidth: fillHeight == nil ? nil : .infinity, minHeight: fillHeight, alignment: .topLeading)
            .background(RoundedRectangle(cornerRadius: 7).fill(over == key ? Color.accentColor.opacity(0.15) : Color.secondary.opacity(fillHeight == nil ? 0 : 0.05)))
            .overlay(RoundedRectangle(cornerRadius: 7).strokeBorder(Color.secondary.opacity(0.35), style: StrokeStyle(lineWidth: 1, dash: [4, 3])))
            .contentShape(Rectangle())
            .dropDestination(for: String.self) { items, _ in
                guard let raw = items.first else { return false }
                move(raw, to: target)
                return true
            } isTargeted: { on in over = on ? key : (over == key ? nil : over) }
    }

    #if os(iOS)
    /// 手指点得准：格子大一点
    private static let chipSide: CGFloat = 42, iconSide: CGFloat = 24
    static let nameHint = ("按住图标拖动；点一下看名字", "hand.tap")
    #else
    private static let chipSide: CGFloat = 30, iconSide: CGFloat = 18
    static let nameHint = ("悬停查看工具名称", "cursorarrow")
    #endif

    private func title(_ raw: String) -> String { w?.available.first { $0.id == raw }?.title ?? "停用的插件里的工具" }

    @ViewBuilder private func icon(_ raw: String) -> some View {
        if w?.isSpace == true {
            if let t = SpaceTool(rawValue: raw) { SpaceToolIcon(tool: t) } else { Text("?") }
        } else if let t = Tool(rawValue: raw) { ToolIcon(tool: t) } else { Text("?") }
    }

    /// 一个工具（只显示图标，名字在鼠标提示里）：可以拖；拖到它上面时插在它前面
    private func chip(_ raw: String, before: (Int, Int)?) -> some View {
        let highlighted = hovered == raw
        return icon(raw).frame(width: Self.iconSide, height: Self.iconSide)
        .frame(width: Self.chipSide, height: Self.chipSide)
        .foregroundStyle(highlighted ? Color.accentColor : Color.primary)
        .background(RoundedRectangle(cornerRadius: 6).fill(highlighted ? Color.accentColor.opacity(0.20) : Color.secondary.opacity(0.14)))
        .overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(highlighted ? Color.accentColor : .clear))
        .animation(.easeOut(duration: 0.1), value: highlighted)
        .contentShape(Rectangle())
        .draggable(raw) {
            icon(raw).frame(width: 22, height: 22).padding(4)
        }
        .dropDestination(for: String.self) { items, _ in
            guard let r = items.first, r != raw else { return false }
            if let (si, gi) = before { move(r, to: .group(si, gi, before: raw)) } else { move(r, to: .pool) }
            return true
        }
        .onHover { inside in
            if inside { hovered = raw } else if hovered == raw { hovered = nil }
        }
        .modifier(TapToName { hovered = raw })
        .onDisappear { if hovered == raw { hovered = nil } }
        .help(title(raw))
        .accessibilityLabel(title(raw))
    }
}

/// iPad 上没有悬停：点一下显示名字
private struct TapToName: ViewModifier {
    let action: () -> Void
    func body(content: Content) -> some View {
        #if os(iOS)
        content.onTapGesture(perform: action)
        #else
        content
        #endif
    }
}

/// 自动换行的横排
struct FlowLayout: Layout {
    var spacing: CGFloat = 6

    // 内层分组先按自然宽度排，超过可用宽度时让组内图标继续换行。
    private func layout(width: CGFloat?, subviews: Subviews, origin: CGPoint? = nil) -> CGSize {
        let limit = width ?? .infinity
        var x: CGFloat = 0, y: CGFloat = 0, row: CGFloat = 0, maxX: CGFloat = 0
        for view in subviews {
            var size = view.sizeThatFits(.unspecified)
            if size.width > limit {
                size = view.sizeThatFits(ProposedViewSize(width: limit, height: nil))
            }
            if x > 0, x + size.width > limit { x = 0; y += row + spacing; row = 0 }
            if let origin {
                view.place(at: CGPoint(x: origin.x + x, y: origin.y + y), proposal: ProposedViewSize(size))
            }
            maxX = max(maxX, x + size.width)
            x += size.width + spacing
            row = max(row, size.height)
        }
        return CGSize(width: limit.isFinite ? limit : maxX, height: y + row)
    }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        layout(width: proposal.width, subviews: subviews)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        _ = layout(width: bounds.width, subviews: subviews, origin: bounds.origin)
    }
}

#if os(macOS)
/// 菜单栏“窗口 → 工作区”
struct WorkspaceMenu: View {
    @ObservedObject var store = WorkspaceStore.shared

    var body: some View {
        Menu("工作区") {
            Picker("工作区", selection: $store.currentID) {
                ForEach(store.all) { Text($0.name).tag($0.id) }
            }
            .pickerStyle(.inline)
            .labelsHidden()
            Divider()
            Button("编辑工作区…") { SettingsWindow.show(.workspaces) }
        }
    }
}
#endif
