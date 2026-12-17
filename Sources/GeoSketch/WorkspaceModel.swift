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

    static let allTools = ToolWorkspace(id: "builtin.all", name: "全部工具", tools: Tool.allCases.map(\.rawValue))

    /// 默认工作区：平面、函数、立体各取最常用的，其余在“全部工具”里
    static let common = ToolWorkspace(id: "builtin.common", name: "常用", tools: [
        "point", "segment", "fixedSegment", "line", "circle", "circleRadius", "polygon", "regularPolygon", "vector",
        "midpoint", "divide", "intersection", "perpendicular", "parallel", "triangleCenters", "angleWithSize", "compass",
        "function", "tangent", "functionPoints", "region",
        "rotate", "reflect",
        "angleMark", "fill", "trim", "slider", "text",
        "solid", "section",
    ])

    static let builtins: [ToolWorkspace] = [
        common,
        allTools,
        ToolWorkspace(id: "builtin.basic", name: "简洁", tools: [
            "point", "segment", "line", "circle", "polygon", "midpoint", "intersection",
            "perpendicular", "parallel", "angleMark", "fill", "trim", "text",
        ]),
        ToolWorkspace(id: "builtin.plane", name: "平面几何", tools: [
            "point", "segment", "fixedSegment", "line", "ray", "vector", "vectorAt", "circle", "circleRadius", "circle3", "arc",
            "polygon", "regularPolygon", "midpoint", "divide", "intersection", "perpendicular", "parallel", "perpBisector", "angleBisector", "harmonic",
            "tangent", "translate", "rotate", "reflect", "centralSymmetry", "dilate", "angleMark", "fill", "trim", "text",
        ]),
        ToolWorkspace(id: "builtin.analytic", name: "函数与解析几何", tools: [
            "point", "segment", "line", "vector", "vectorAt", "circle", "circleRadius", "polygon", "intersection", "perpendicular", "parallel",
            "ellipse", "hyperbola", "parabola", "function", "tangent", "functionPoints", "region",
            "angleMark", "fill", "trim", "slider", "locus", "text",
        ]),
        ToolWorkspace(id: "builtin.solid", name: "立体几何", tools: [
            "point", "segment", "line", "polygon", "midpoint", "intersection", "perpendicular",
            "angleMark", "fill", "solid", "section", "text",
        ]),
    ]
}

/// 工作区列表。自带的也可以改名、改工具、删除：只记录和自带不同的部分，没改过的自带工作区跟着 App 更新
struct WorkspaceState: Codable, Equatable {
    var overrides: [String: ToolWorkspace] = [:]
    var deleted: Set<String> = []
    var custom: [ToolWorkspace] = []
    /// 自定义的排列顺序（id）；没列出的排在后面
    var order: [String] = []

    var list: [ToolWorkspace] {
        let items = ToolWorkspace.builtins.filter { !deleted.contains($0.id) }.map { overrides[$0.id] ?? $0 } + custom
        let rank = Dictionary(order.enumerated().map { ($1, $0) }, uniquingKeysWith: { a, _ in a })
        let sorted = items.enumerated().sorted { (rank[$0.element.id] ?? 10_000 + $0.offset) < (rank[$1.element.id] ?? 10_000 + $1.offset) }
        return sorted.map(\.element)
    }

    subscript(id: String) -> ToolWorkspace? { list.first { $0.id == id } }

    func isModified(_ id: String) -> Bool { overrides[id] != nil }
    var builtinsChanged: Bool { !overrides.isEmpty || !deleted.isEmpty }

    func uniqueName(_ name: String, excluding id: String? = nil) -> String {
        let t = name.trimmingCharacters(in: .whitespaces)
        let n = t.isEmpty ? "我的工作区" : t
        let used = Set(list.filter { $0.id != id }.map(\.name))
        guard used.contains(n) else { return n }
        var i = 2
        while used.contains("\(n) \(i)") { i += 1 }
        return "\(n) \(i)"
    }

    mutating func create(name: String, tools: [String]) -> String {
        let w = ToolWorkspace(id: "custom.\(UUID().uuidString)", name: uniqueName(name), tools: tools)
        custom.append(w)
        return w.id
    }

    mutating func update(_ id: String, _ body: (inout ToolWorkspace) -> Void) {
        guard var w = self[id] else { return }
        body(&w)
        w.id = id
        w.name = uniqueName(w.name, excluding: id)
        if let b = ToolWorkspace.builtins.first(where: { $0.id == id }) {
            overrides[id] = (w.name == b.name && Set(w.tools) == Set(b.tools)) ? nil : w
        } else if let i = custom.firstIndex(where: { $0.id == id }) {
            custom[i] = w
        }
    }

    /// 至少保留一个，删掉最后一个时返回 false
    @discardableResult
    mutating func delete(_ id: String) -> Bool {
        guard list.count > 1, let w = self[id] else { return false }
        if w.builtin {
            deleted.insert(id)
            overrides[id] = nil
        } else {
            custom.removeAll { $0.id == id }
        }
        order.removeAll { $0 == id }
        return true
    }

    /// 自带的全部还原；自己建的不动（重名的自带工作区会让出名字）
    mutating func restoreBuiltins() {
        overrides = [:]
        deleted = []
        for i in custom.indices {
            let name = custom[i].name
            if ToolWorkspace.builtins.contains(where: { $0.name == name }) { custom[i].name = uniqueName(name + " 自定义", excluding: custom[i].id) }
        }
    }

    /// 读取外部数据后：去掉不认识的工具、重复的 id，保证至少有一个工作区
    mutating func sanitize() {
        let known = Set(Tool.allCases.map(\.rawValue)), ids = Set(ToolWorkspace.builtins.map(\.id))
        func clean(_ w: ToolWorkspace) -> ToolWorkspace { var w = w; w.tools = w.tools.filter(known.contains); return w }
        var seen = Set<String>()
        custom = custom.filter { !$0.builtin && seen.insert($0.id).inserted }.map(clean)
        overrides = Dictionary(uniqueKeysWithValues: overrides.compactMap { id, w in
            guard ids.contains(id) else { return nil }
            var w = clean(w); w.id = id
            return (id, w)
        })
        deleted.formIntersection(ids)
        if list.isEmpty { deleted = [] }
    }
}

@MainActor
final class WorkspaceStore: ObservableObject {
    static let shared = WorkspaceStore()
    static let key = "workspaceState"

    @Published private(set) var state: WorkspaceState
    @Published var currentID: String {
        didSet { defaults.set(currentID, forKey: "toolWorkspace") }
    }
    private let defaults: UserDefaults

    /// 别的进程改过之后重新读取
    func reload() {
        let (st, id) = Self.stored(defaults)
        // 先切走再更新列表（见 change）
        if st[currentID] == nil { currentID = id }
        if st != state { state = st }
        if id != currentID { currentID = id }
    }

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        (state, currentID) = Self.stored(defaults)
    }

    private static func stored(_ defaults: UserDefaults) -> (WorkspaceState, String) {
        var st = WorkspaceState()
        if let data = defaults.data(forKey: key), let s = try? JSONDecoder().decode(WorkspaceState.self, from: data) {
            st = s
        } else if let data = defaults.data(forKey: "customToolWorkspaces"),   // 旧版只存自定义的
                  let list = try? JSONDecoder().decode([ToolWorkspace].self, from: data) {
            st.custom = list
        }
        st.sanitize()
        let id = defaults.string(forKey: "toolWorkspace") ?? ToolWorkspace.common.id
        return (st, st[id] != nil ? id : st.list[0].id)
    }

    var all: [ToolWorkspace] { state.list }
    var current: ToolWorkspace { state[currentID] ?? state.list[0] }

    func change(_ body: (inout WorkspaceState) -> Void) {
        var s = state
        body(&s)
        s.sanitize()
        guard s != state else { return }
        // 先切走再更新列表：否则菜单里的 Picker 会短暂指向不存在的选项，SwiftUI 可能把选择改成别的工作区
        if s[currentID] == nil { currentID = s.list[0].id }
        state = s
        if let data = try? JSONEncoder().encode(s) { defaults.set(data, forKey: Self.key) }
    }

    /// 右键菜单“隐藏这个工具”
    func hide(_ tool: Tool) {
        guard tool != .select else { return }
        let id = currentID
        change { $0.update(id) { $0.tools.removeAll { $0 == tool.rawValue } } }
    }
}
