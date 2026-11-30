import SwiftUI
import GeoKernel

/// 工具栏工作区：只显示一部分工具（类似 Photoshop 的“窗口 → 工作区”）。
/// 隐藏的工具快捷键仍然可用。
struct ToolWorkspace: Codable, Identifiable, Equatable {
    var id: String
    var name: String
    var tools: [String]
    var builtin: Bool { id.hasPrefix("builtin.") }

    func contains(_ t: Tool) -> Bool { t == .select || tools.contains(t.rawValue) }

    static let all = ToolWorkspace(id: "builtin.all", name: "全部工具", tools: Tool.allCases.map(\.rawValue))

    /// 默认工作区：平面、函数、立体各取最常用的，其余在“全部工具”里
    static let common = ToolWorkspace(id: "builtin.common", name: "常用", tools: [
        "point", "segment", "fixedSegment", "line", "circle", "circleRadius", "polygon", "regularPolygon", "vector",
        "midpoint", "intersection", "perpendicular", "parallel", "triangleCenters", "angleWithSize", "compass",
        "function", "tangent", "functionPoints", "region",
        "rotate", "reflect",
        "angleMark", "slider", "text",
        "solid", "section",
    ])

    static let builtins: [ToolWorkspace] = [
        common,
        all,
        ToolWorkspace(id: "builtin.basic", name: "简洁", tools: [
            "point", "segment", "line", "circle", "polygon", "midpoint", "intersection",
            "perpendicular", "parallel", "angleMark", "text",
        ]),
        ToolWorkspace(id: "builtin.plane", name: "平面几何", tools: [
            "point", "segment", "fixedSegment", "line", "ray", "vector", "vectorAt", "circle", "circleRadius", "circle3", "arc",
            "polygon", "regularPolygon", "midpoint", "intersection", "perpendicular", "parallel", "perpBisector", "angleBisector",
            "tangent", "translate", "rotate", "reflect", "centralSymmetry", "dilate", "angleMark", "text",
        ]),
        ToolWorkspace(id: "builtin.analytic", name: "函数与解析几何", tools: [
            "point", "segment", "line", "vector", "vectorAt", "circle", "circleRadius", "polygon", "intersection", "perpendicular", "parallel",
            "ellipse", "hyperbola", "parabola", "function", "tangent", "functionPoints", "region",
            "angleMark", "slider", "locus", "text",
        ]),
        ToolWorkspace(id: "builtin.solid", name: "立体几何", tools: [
            "point", "segment", "line", "polygon", "midpoint", "intersection", "perpendicular",
            "angleMark", "solid", "section", "text",
        ]),
    ]
}

@MainActor
final class WorkspaceStore: ObservableObject {
    static let shared = WorkspaceStore()

    @Published private(set) var custom: [ToolWorkspace] = []
    @Published var currentID: String {
        didSet { UserDefaults.standard.set(currentID, forKey: "toolWorkspace") }
    }

    private init() {
        currentID = UserDefaults.standard.string(forKey: "toolWorkspace") ?? ToolWorkspace.common.id
        if let data = UserDefaults.standard.data(forKey: "customToolWorkspaces"),
           let list = try? JSONDecoder().decode([ToolWorkspace].self, from: data) {
            custom = list
        }
        if workspace(currentID) == nil { currentID = ToolWorkspace.common.id }
    }

    var all: [ToolWorkspace] { ToolWorkspace.builtins + custom }
    var current: ToolWorkspace { workspace(currentID) ?? .common }

    func workspace(_ id: String) -> ToolWorkspace? { all.first { $0.id == id } }

    private func persist() {
        if let data = try? JSONEncoder().encode(custom) {
            UserDefaults.standard.set(data, forKey: "customToolWorkspaces")
        }
    }

    /// 存为新的自定义工作区并切换过去
    @discardableResult
    func create(name: String, tools: [String]) -> ToolWorkspace {
        var n = name.trimmingCharacters(in: .whitespaces)
        if n.isEmpty { n = "我的工作区" }
        var unique = n, i = 2
        while all.contains(where: { $0.name == unique }) { unique = "\(n) \(i)"; i += 1 }
        let w = ToolWorkspace(id: "custom.\(UUID().uuidString)", name: unique, tools: tools)
        custom.append(w)
        persist()
        currentID = w.id
        return w
    }

    func update(_ w: ToolWorkspace) {
        guard let i = custom.firstIndex(where: { $0.id == w.id }) else { return }
        custom[i] = w
        persist()
        objectWillChange.send()
    }

    func delete(_ id: String) {
        // 先切走再删：否则菜单里的 Picker 会短暂指向不存在的选项，SwiftUI 可能把选择改成别的工作区
        if currentID == id { currentID = ToolWorkspace.common.id }
        custom.removeAll { $0.id == id }
        persist()
    }

    /// 右键菜单“隐藏这个工具”：内置工作区会先复制一份自定义的
    func hide(_ tool: Tool) {
        guard tool != .select else { return }
        var w = current
        w.tools.removeAll { $0 == tool.rawValue }
        if w.builtin {
            create(name: "\(current.name)（自定义）", tools: w.tools)
        } else {
            update(w)
        }
    }
}

/// 编辑 / 新建工作区
struct WorkspaceSheet: View {
    @ObservedObject var store = WorkspaceStore.shared
    @Environment(\.dismiss) private var dismiss
    @State private var name = ""
    @State private var selected: Set<String> = []

    private var current: ToolWorkspace { store.current }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("自定义工作区").font(.headline)
            HStack {
                Text("名字")
                TextField("例如 我的平面几何", text: $name).frame(width: 220)
                Spacer()
                Text("已选 \(selected.count + 1) 个工具").foregroundStyle(.secondary).monospacedDigit()
            }
            ScrollView {
                VStack(alignment: .leading, spacing: 10) {
                    ForEach(Array(Tool.groups.enumerated()), id: \.offset) { i, group in
                        VStack(alignment: .leading, spacing: 4) {
                            HStack {
                                Text(i < Tool.groupTitles.count ? Tool.groupTitles[i] : "其他")
                                    .font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                                Spacer()
                                let ids = group.filter { $0 != .select }.map(\.rawValue)
                                Button(ids.allSatisfy(selected.contains) ? "全不选" : "全选") {
                                    if ids.allSatisfy(selected.contains) { selected.subtract(ids) } else { selected.formUnion(ids) }
                                }
                                .buttonStyle(.link).font(.caption)
                            }
                            LazyVGrid(columns: [GridItem(.adaptive(minimum: 170), alignment: .leading)], spacing: 4) {
                                ForEach(group) { tool in
                                    Toggle(isOn: Binding(
                                        get: { tool == .select || selected.contains(tool.rawValue) },
                                        set: { on in if on { selected.insert(tool.rawValue) } else { selected.remove(tool.rawValue) } }
                                    )) {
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
            .frame(height: 360)
            Text("“选择 / 移动”始终显示。隐藏的工具快捷键仍然可用；也可以在工具栏上右键隐藏某个工具。")
                .font(.caption).foregroundStyle(.secondary)
            HStack {
                if !current.builtin {
                    Button("删除此工作区", role: .destructive) {
                        store.delete(current.id)
                        dismiss()
                    }
                }
                Spacer()
                Button("取消", role: .cancel) { dismiss() }.keyboardShortcut(.cancelAction)
                if current.builtin {
                    Button("存储为新工作区") { saveNew() }.keyboardShortcut(.defaultAction)
                } else {
                    Button("存储为新工作区") { saveNew() }
                    Button("存储") {
                        var w = current
                        w.name = name.trimmingCharacters(in: .whitespaces).isEmpty ? w.name : name
                        w.tools = ordered
                        store.update(w)
                        dismiss()
                    }
                    .keyboardShortcut(.defaultAction)
                }
            }
        }
        .padding(18)
        .frame(width: 560)
        .onAppear {
            name = current.builtin ? "我的工作区" : current.name
            selected = Set(current.tools).subtracting([Tool.select.rawValue])
        }
    }

    /// 按工具栏顺序保存
    private var ordered: [String] { Tool.allCases.map(\.rawValue).filter(selected.contains) }

    private func saveNew() {
        store.create(name: name, tools: ordered)
        dismiss()
    }
}

/// 菜单栏“窗口 → 工作区”
struct WorkspaceMenu: View {
    @ObservedObject var store = WorkspaceStore.shared
    var editor: EditorModel?

    var body: some View {
        Menu("工作区") {
            Picker("工作区", selection: $store.currentID) {
                ForEach(ToolWorkspace.builtins) { Text($0.name).tag($0.id) }
                if !store.custom.isEmpty {
                    Divider()
                    ForEach(store.custom) { Text($0.name).tag($0.id) }
                }
            }
            .pickerStyle(.inline)
            .labelsHidden()
            Divider()
            Button("编辑工作区…") { editor?.activeSheet = .workspace }
                .disabled(editor == nil)
        }
    }
}
