import SwiftUI
import GeoKernel

/// 设置 → 工作区
struct WorkspacePane: View {
    @ObservedObject var store = WorkspaceStore.shared
    @State private var selected: String? = WorkspaceStore.shared.currentID
    @State private var name = ""
    @State private var confirmRestore = false
    @FocusState private var nameFocused: Bool

    private var workspace: ToolWorkspace? { selected.flatMap { store.state[$0] } }

    var body: some View {
        HStack(spacing: 0) {
            VStack(spacing: 0) {
                List(selection: $selected) {
                    ForEach(store.all) { w in
                        HStack(spacing: 6) {
                            Image(systemName: "checkmark").frame(width: 12).opacity(w.id == store.currentID ? 1 : 0)
                            Text(w.name).lineLimit(1)
                            Spacer()
                            if store.state.isModified(w.id) { Text("已改").font(.caption2).foregroundStyle(.secondary) }
                        }
                        .tag(w.id)
                    }
                    .onMove { from, to in
                        var ids = store.all.map(\.id)
                        ids.move(fromOffsets: from, toOffset: to)
                        store.change { $0.order = ids }
                    }
                }
                Divider()
                HStack(spacing: 4) {
                    Button { add(tools: workspace?.tools ?? [], name: workspace.map { $0.name + " 副本" } ?? "") } label: {
                        Image(systemName: "plus").frame(width: 18, height: 18)
                    }
                    .help("新建工作区（以选中的为底）")
                    Button(action: remove) { Image(systemName: "minus").frame(width: 18, height: 18) }
                        .disabled(workspace == nil || store.all.count < 2)
                        .help("删除选中的工作区")
                    Spacer()
                    Button("恢复自带…") { confirmRestore = true }
                        .disabled(!store.state.builtinsChanged)
                }
                .buttonStyle(.borderless)
                .padding(8)
            }
            .frame(width: 190)
            Divider()
            if let w = workspace { detail(w) } else {
                Text("选择一个工作区").foregroundStyle(.secondary).frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .onAppear { name = workspace?.name ?? "" }
        .onChange(of: selected) { old, _ in
            commitName(of: old)
            name = workspace?.name ?? ""
        }
        .confirmationDialog("恢复自带工作区？", isPresented: $confirmRestore) {
            Button("恢复") { store.change { $0.restoreBuiltins() }; name = workspace?.name ?? "" }
        } message: {
            Text("自带工作区的改名、增减工具和删除都会还原；自己新建的工作区不受影响。")
        }
    }

    private func detail(_ w: ToolWorkspace) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                TextField("名字", text: $name)
                    .frame(width: 200)
                    .focused($nameFocused)
                    .onSubmit { commitName(of: w.id) }
                    .onChange(of: nameFocused) { _, on in if !on { commitName(of: w.id) } }
                Spacer()
                if w.id == store.currentID {
                    Label("正在使用", systemImage: "checkmark").foregroundStyle(.secondary)
                } else {
                    Button("使用这个工作区") { store.currentID = w.id }
                }
            }
            ScrollView {
                VStack(alignment: .leading, spacing: 10) {
                    ForEach(Array(Tool.groups.enumerated()), id: \.offset) { i, group in
                        let ids = group.filter { $0 != .select }.map(\.rawValue)
                        let allOn = ids.allSatisfy(w.tools.contains)
                        VStack(alignment: .leading, spacing: 4) {
                            HStack {
                                Text(Tool.groupTitles[i]).font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                                Spacer()
                                Button(allOn ? "全不选" : "全选") { set(ids, on: !allOn, in: w.id) }
                                    .buttonStyle(.link).font(.caption)
                            }
                            LazyVGrid(columns: [GridItem(.adaptive(minimum: 180), alignment: .leading)], spacing: 4) {
                                ForEach(group) { tool in
                                    Toggle(isOn: Binding(get: { w.contains(tool) }, set: { set([tool.rawValue], on: $0, in: w.id) })) {
                                        HStack(spacing: 6) {
                                            ToolIcon(tool: tool).frame(width: 16, height: 16)
                                            Text(tool.title).lineLimit(1)
                                        }
                                    }
                                    .toggleStyle(.checkbox)
                                    .disabled(tool == .select)
                                }
                            }
                        }
                    }
                }
                .padding(4)
            }
            Text("改动立即生效。“选择 / 移动”始终显示；隐藏的工具快捷键仍然可用。左边的列表可以拖动排序。")
                .font(.caption).foregroundStyle(.secondary)
        }
        .padding(14)
    }

    private func set(_ ids: [String], on: Bool, in w: String) {
        store.change {
            $0.update(w) { w in
                var t = Set(w.tools)
                if on { t.formUnion(ids) } else { t.subtract(ids) }
                w.tools = Tool.allCases.map(\.rawValue).filter(t.contains)
            }
        }
    }

    private func add(tools: [String], name: String) {
        var id = ""
        store.change { id = $0.create(name: name, tools: tools) }
        selected = id
    }

    private func remove() {
        guard let id = selected, let i = store.all.firstIndex(where: { $0.id == id }) else { return }
        store.change { $0.delete(id) }
        let rest = store.all
        selected = rest[min(i, rest.count - 1)].id
    }

    private func commitName(of id: String?) {
        guard let id, let w = store.state[id], w.name != name else { return }
        if !name.trimmingCharacters(in: .whitespaces).isEmpty { store.change { $0.update(id) { $0.name = name } } }
        if selected == id { name = store.state[id]?.name ?? "" }
    }
}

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
