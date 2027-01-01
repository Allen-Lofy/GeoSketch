import SwiftUI
import GeoKernel

/// 工具栏的一栏：名字 + 若干组。展开时整栏的工具都显示；折叠时每组只显示一个，双击或长按换成同组别的（像 Ps）
struct ToolSection: Codable, Equatable, Identifiable {
    var id: String
    var name: String
    var groups: [[String]]
    var tools: [String] { groups.flatMap { $0 } }
}

extension Tool {
    /// 默认的分栏（和 Tool.groups 对应）里的分组：同一组的工具折叠时收在一起
    static let defaultFolds: [[[Tool]]] = [
        [[.select], [.point], [.segment, .fixedSegment], [.line, .ray], [.vector, .vectorAt], [.circle, .circleRadius, .circle3], [.arc],
         [.polygon, .regularPolygon]],
        [[.midpoint, .divide], [.intersection], [.perpendicular, .parallel], [.perpBisector, .angleBisector], [.triangleCenters],
         [.angleWithSize, .compass], [.harmonic]],
        [[.ellipse, .hyperbola, .parabola], [.function], [.tangent], [.functionPoints], [.region]],
        [[.freeTransform], [.translate, .rotate], [.reflect, .centralSymmetry], [.dilate, .invert, .matrix], [.iterate]],
        [[.angleMark], [.fill], [.trim], [.slider], [.locus], [.text, .ink], [.grid, .frame], [.custom]],
        [[.solid], [.section]],
    ]

    /// 按默认分栏、分组排好的工具栏（只放 tools 里有的；“选择”总在）
    static func defaultLayout(tools: Set<String>) -> [ToolSection] {
        let folds = defaultFolds
        var out = groups.indices.map { i in
            let g = (i < folds.count ? folds[i] : groups[i].map { [$0] })
                .map { $0.filter { $0 == .select || tools.contains($0.rawValue) }.map(\.rawValue) }
                .filter { !$0.isEmpty }
            return ToolSection(id: "s\(i)", name: groupTitles[i], groups: g)
        }
        for t in PluginRegistry.tools where tools.contains(t.rawValue) { placePlugin(t, into: &out) }
        return out
    }

    /// 插件工具放进这个插件自己的一栏：前几个各占一格，再多的收进最后一格
    static func placePlugin(_ t: Tool, into secs: inout [ToolSection]) {
        guard case .plugin(let id) = t, let e = PluginRegistry.entry(id) else { return }
        let sid = "plugin." + e.plugin.id
        if !secs.contains(where: { $0.id == sid }) { secs.append(ToolSection(id: sid, name: e.plugin.name, groups: [])) }
        let i = secs.firstIndex { $0.id == sid }!
        if secs[i].groups.count < 4 { secs[i].groups.append([t.rawValue]) } else { secs[i].groups[secs[i].groups.count - 1].append(t.rawValue) }
    }

    /// 默认在第几栏
    var defaultSection: Int { Tool.groups.firstIndex { $0.contains(self) } ?? 0 }
}

extension SpaceTool {
    /// 默认的分栏、分组（只放 tools 里有的；“选择”总在）
    static func defaultSections(tools: Set<String>) -> [ToolSection] {
        defaultLayout.enumerated().map { i, sec in
            ToolSection(id: "s\(i)", name: sec.name, groups: sec.groups
                .map { $0.filter { $0 == .select || tools.contains($0.rawValue) }.map(\.rawValue) }.filter { !$0.isEmpty })
        }
    }
}

/// 工具栏工作区：只显示一部分工具（类似 Photoshop 的“窗口 → 工作区”）。
/// 隐藏的工具快捷键仍然可用。sections 为 nil（旧数据、没改过排列的）时按默认分栏、分组排
struct ToolWorkspace: Codable, Identifiable, Equatable {
    var id: String
    var name: String
    var tools: [String]
    /// 自己排的分栏、分组（nil：默认排列）
    var sections: [ToolSection]? = nil
    var builtin: Bool { id.hasPrefix("builtin.") }
    var fixedSections: Int { id == "builtin.standard" ? 2 : 0 }
    func isFixed(_ raw: String) -> Bool {
        fixedSections > 0 && Self.standard.sections!.prefix(fixedSections).contains { $0.tools.contains(raw) }
    }

    func contains(_ t: Tool) -> Bool { t == .select || tools.contains(t.rawValue) }

    /// 三维画板的工具栏：只有一份，不在工作区列表里；编辑、保存和工作区一样，里面是 SpaceTool
    static let space = ToolWorkspace(id: "space", name: "三维工具栏", tools: SpaceTool.allCases.map(\.rawValue))
    var isSpace: Bool { id == Self.space.id }

    /// 能放进来的工具（插件工具另算）
    var catalog: [(id: String, title: String)] {
        isSpace ? SpaceTool.allCases.map { ($0.rawValue, $0.title) } : Tool.allCases.map { ($0.rawValue, $0.title) }
    }
    /// 编辑时可以选的，包括装了的插件里的工具
    var available: [(id: String, title: String)] { isSpace ? catalog : Tool.available.map { ($0.rawValue, $0.title) } }
    func isKnown(_ raw: String) -> Bool { isSpace ? SpaceTool(rawValue: raw) != nil : Tool.isKnown(raw) }
    var defaultTitles: [String] { isSpace ? SpaceTool.defaultLayout.map(\.name) : Tool.groupTitles }

    /// 工具栏实际的排列
    var layout: [ToolSection] {
        if let sections { return sections }
        if fixedSections > 0 { return standardLayout(from: Self.standard.sections!, tools: tools) }
        if isSpace { return SpaceTool.defaultSections(tools: Set(tools)) }
        // 自带的只增减过工具、没排过：照它自己的排法，多出来的放回默认的那一栏
        if let b = Self.builtins.first(where: { $0.id == id })?.sections {
            var w = self
            w.sections = b
            w.syncSections()
            return w.sections ?? []
        }
        return Tool.defaultLayout(tools: Set(tools))
    }
    /// 三维工具栏画出来的样子（空的栏不要）
    var spaceLayout: [(name: String, groups: [[SpaceTool]])] {
        layout.map { sec in (sec.name, sec.groups.map { $0.compactMap(SpaceTool.init(rawValue:)) }.filter { !$0.isEmpty }) }.filter { !$0.groups.isEmpty }
    }

    /// 换一种排列：去掉空组、重复的工具，“选择”总在；显示的工具跟着排列走
    mutating func setLayout(_ s: [ToolSection]) {
        var seen = Set<String>()
        var out = s.map { sec in
            ToolSection(id: sec.id, name: sec.name, groups: sec.groups.map { $0.filter { seen.insert($0).inserted } }.filter { !$0.isEmpty })
        }
        if !seen.contains(Tool.select.rawValue) {
            if out.isEmpty { out = [ToolSection(id: "s0", name: defaultTitles[0], groups: [])] }
            out[0].groups.insert([Tool.select.rawValue], at: 0)
        }
        sections = out
        tools = out.flatMap(\.tools)
    }

    /// 拖工具的去处：某一栏的某一组（插在 before 前面，nil 放最后）、某一栏的新分组、不放进工具栏
    enum LayoutTarget: Equatable { case group(Int, Int, before: String?), newGroup(Int), pool }

    /// 拖动一个工具（设置里的分栏编辑，Mac 和网页共用）
    mutating func moveTool(_ raw: String, to t: LayoutTarget) {
        guard isKnown(raw), !isFixed(raw) else { return }
        if raw == Tool.select.rawValue, t == .pool { return }   // “选择”总在
        var secs = layout
        for i in secs.indices { secs[i].groups = secs[i].groups.map { $0.filter { $0 != raw } } }
        switch t {
        case .group(let si, let gi, let before):
            guard secs.indices.contains(si), si >= fixedSections, secs[si].groups.indices.contains(gi),
                  raw != Tool.select.rawValue, !secs[si].groups[gi].contains(Tool.select.rawValue) else { return }
            if let b = before, let k = secs[si].groups[gi].firstIndex(of: b) { secs[si].groups[gi].insert(raw, at: k) }
            else { secs[si].groups[gi].append(raw) }
        case .newGroup(let si):
            guard secs.indices.contains(si), si >= fixedSections else { return }
            secs[si].groups.append([raw])
        case .pool:
            break
        }
        setLayout(secs)
    }

    mutating func editSections(_ body: (inout [ToolSection]) -> Void) {
        var secs = layout
        body(&secs)
        setLayout(secs)
    }

    mutating func renameSection(_ i: Int, _ name: String) { editSections { if $0.indices.contains(i) { $0[i].name = name } } }
    mutating func moveSection(_ i: Int, by d: Int) { editSections { if $0.indices.contains(i), $0.indices.contains(i + d) { $0.swapAt(i, i + d) } } }
    mutating func removeSection(_ i: Int) { editSections { if $0.indices.contains(i) { $0.remove(at: i) } } }
    mutating func addSection() {
        editSections { $0.append(ToolSection(id: "c" + String(UUID().uuidString.prefix(8)), name: "新分栏 \($0.count + 1)", groups: [])) }
    }

    /// 勾选 / 隐藏了工具之后：自己排过的分栏跟着增减（新加的放回它默认的那一栏、那一组）
    mutating func syncSections() {
        guard var secs = sections else { return }
        let want = Set(tools).union([Tool.select.rawValue])
        for i in secs.indices { secs[i].groups = secs[i].groups.map { $0.filter(want.contains) }.filter { !$0.isEmpty } }
        let have = Set(secs.flatMap(\.tools))
        for raw in tools where !have.contains(raw) {
            let d: Int, mates: Set<String>
            if isSpace {
                guard let t = SpaceTool(rawValue: raw), let i = SpaceTool.defaultLayout.firstIndex(where: { $0.groups.contains { $0.contains(t) } }) else { continue }
                d = i
                mates = Set(SpaceTool.defaultLayout[i].groups.first { $0.contains(t) }?.map(\.rawValue) ?? [])
            } else {
                guard let t = Tool(rawValue: raw) else { continue }
                if t.isPlugin { Tool.placePlugin(t, into: &secs); continue }
                d = t.defaultSection
                mates = Set(Tool.defaultFolds[d].first { $0.contains(t) }?.map(\.rawValue) ?? [])
            }
            let name = defaultTitles[d]
            var si = secs.firstIndex { $0.id == "s\(d)" } ?? secs.firstIndex { $0.name == name } ?? (secs.count - 1)
            if si < 0 { secs.append(ToolSection(id: "s\(d)", name: name, groups: [])); si = secs.count - 1 }
            // 和默认同组的工具已经在这栏里：并进那一组
            if let gi = secs[si].groups.firstIndex(where: { !mates.isDisjoint(with: $0) }) { secs[si].groups[gi].append(raw) }
            else { secs[si].groups.append([raw]) }
        }
        setLayout(secs)
    }

    /// 标准模式的单栏固定部分单独排，自选沿用当前的分组
    func layout(single: Bool) -> [ToolSection] {
        guard single, fixedSections > 0 else { return layout }
        return Array(Self.standardSingle.dropLast()) + layout.dropFirst(fixedSections)
    }

    /// 保留自选的格子、顺序，没排过的新工具单独放一格
    private func standardLayout(from source: [ToolSection], tools: [String]) -> [ToolSection] {
        let fixed = Self.standard.sections!.prefix(fixedSections)
        var extra = Self.standard.sections!.last!
        var seen = Set(fixed.flatMap(\.tools))
        let wanted = Set(tools)
        extra.groups = source.flatMap(\.groups)
            .map { $0.filter { wanted.contains($0) && seen.insert($0).inserted } }.filter { !$0.isEmpty }
        for raw in tools where seen.insert(raw).inserted {
            // 一个插件的工具最多占四格，再多的收进第四格（和别的工作区一样）
            let owner = Self.owner(raw), mine = owner == nil ? [] : extra.groups.indices.filter { extra.groups[$0].allSatisfy { Self.owner($0) == owner } }
            if mine.count >= 4 { extra.groups[mine.last!].append(raw) } else { extra.groups.append([raw]) }
        }
        return Array(fixed) + [extra]
    }

    private static func owner(_ raw: String) -> String? {
        guard case .plugin(let id)? = Tool(rawValue: raw) else { return nil }
        return PluginRegistry.entry(id)?.plugin.id
    }

    mutating func normalizeStandard(tools: [String]) {
        let base = Self.standard
        name = base.name
        setLayout(standardLayout(from: sections ?? base.sections!, tools: tools))
    }

    static let allTools = ToolWorkspace(id: "builtin.all", name: "全部工具", tools: Tool.allCases.map(\.rawValue))

    // 除了“标准模式”，自带的几套按同一条规矩排，换来换去手感不变：
    // 1. 开头总是 选择、点、线段、向量、圆、多边形，结尾总是 角标记、填充、修剪、滑块、文本、手写；
    // 2. 同类的冷门工具收在常用的那个后面（折叠时在小三角里），每组第一个是最常用的；
    // 3. 折叠后都不超过 24 格，800 高的窗口里一屏放得下。
    // 栏的编号和默认分栏一致（s0…s5），以后加工具才知道放回哪一栏

    /// 一套自带的工作区：sections 里是（第几个默认分栏, 分组）
    private static func preset(_ id: String, _ name: String, _ sections: [(Int, [[Tool]])]) -> ToolWorkspace {
        let s = sections.map { i, g in ToolSection(id: "s\(i)", name: Tool.groupTitles[i], groups: g.map { $0.map(\.rawValue) }) }
        return ToolWorkspace(id: "builtin." + id, name: name, tools: s.flatMap(\.tools), sections: s)
    }

    /// 新用户用的这套（用户画的图）：双栏时右边一列画图形，左边一列画曲线，剪刀和选择在最上面。
    /// 尺规构造、变换不放进来，在菜单栏里（Tool.menus）
    static let standard: ToolWorkspace = {
        let main: [[Tool]] = [
            [.ellipse], [.point], [.hyperbola], [.segment, .fixedSegment], [.parabola], [.line, .ray],
            [.function], [.vector, .vectorAt], [.tangent], [.circle, .circleRadius, .circle3], [.functionPoints], [.arc],
            [.region], [.polygon, .regularPolygon], [.section], [.text, .ink], [.solid], [.fill, .angleMark],
        ]
        let s = [ToolSection(id: "s0a", name: "选择", groups: [[Tool.trim], [.select]].map { $0.map(\.rawValue) }),
                 ToolSection(id: "s0", name: "作图和曲线", groups: main.map { $0.map(\.rawValue) }),
                 ToolSection(id: "s4", name: "自选", groups: [[Tool.slider, .locus], [.custom]].map { $0.map(\.rawValue) })]
        return ToolWorkspace(id: "builtin.standard", name: "标准模式", tools: s.flatMap(\.tools), sections: s)
    }()
    static let standardSingle: [ToolSection] = {
        var s = preset("", "", [
            (0, [[.select], [.trim]]),
            (0, [[.point], [.segment, .fixedSegment], [.line, .ray], [.vector, .vectorAt], [.circle, .circleRadius, .circle3], [.arc], [.polygon, .regularPolygon]]),
            (2, [[.ellipse, .hyperbola, .parabola], [.function, .region], [.tangent, .functionPoints]]),
            (4, [[.text, .ink], [.fill, .angleMark], [.solid, .section]]),
        ]).sections!
        s[0].id = "s0a"; s[0].name = "选择"
        s[3].id = "s4a"
        return s + [standard.sections!.last!]
    }()

    /// 什么都教一点：平面、函数、圆锥曲线、立体都有。以前没换过工作区的人用的就是它，工具栏展开时别太长，专门的工具放进别的几套
    static let common = preset("common", "常用", [
        (0, [[.select], [.point], [.segment, .line, .ray, .fixedSegment], [.vector], [.circle, .circleRadius, .compass],
             [.polygon, .regularPolygon]]),
        (1, [[.midpoint, .divide, .triangleCenters], [.intersection], [.perpendicular, .perpBisector, .angleBisector], [.parallel]]),
        (2, [[.function], [.ellipse, .hyperbola, .parabola], [.tangent, .functionPoints], [.region]]),
        (3, [[.freeTransform], [.reflect, .rotate, .iterate]]),
        (4, [[.angleMark, .angleWithSize], [.fill], [.trim], [.slider], [.text], [.ink]]),
        (5, [[.solid, .section], [.grid, .frame, .custom]]),
    ])

    /// 刚上手：十六格
    static let basic = preset("basic", "简洁", [
        (0, [[.select], [.point], [.segment, .line, .ray], [.vector], [.circle, .circleRadius, .circle3], [.polygon, .regularPolygon]]),
        (1, [[.midpoint], [.intersection], [.perpendicular, .perpBisector, .angleBisector], [.parallel]]),
        (3, [[.freeTransform, .reflect, .rotate]]),
        (4, [[.angleMark], [.fill], [.trim], [.text], [.ink]]),
    ])

    static let plane = preset("plane", "平面几何", [
        (0, [[.select], [.point], [.segment, .line, .ray, .fixedSegment], [.vector, .vectorAt],
             [.circle, .circleRadius, .circle3, .arc, .compass], [.polygon, .regularPolygon]]),
        (1, [[.midpoint, .divide], [.intersection], [.perpendicular], [.parallel], [.perpBisector], [.angleBisector],
             [.triangleCenters], [.tangent, .harmonic]]),
        (3, [[.freeTransform], [.reflect, .centralSymmetry], [.rotate, .translate], [.dilate, .invert, .matrix, .iterate]]),
        (4, [[.angleMark, .angleWithSize], [.fill], [.trim], [.slider, .locus], [.text], [.ink]]),
    ])

    static let analytic = preset("analytic", "函数与解析几何", [
        (0, [[.select], [.point], [.segment, .line, .ray], [.vector, .vectorAt], [.circle, .circleRadius, .circle3], [.polygon]]),
        (2, [[.function], [.tangent, .functionPoints], [.ellipse], [.hyperbola], [.parabola], [.region]]),
        (1, [[.midpoint, .divide], [.intersection], [.perpendicular, .perpBisector], [.parallel]]),
        (3, [[.freeTransform], [.translate, .reflect, .centralSymmetry, .dilate]]),
        (4, [[.angleMark], [.fill], [.trim], [.slider, .locus], [.text], [.ink]]),
    ])

    static let solid = preset("solid", "立体几何", [
        (0, [[.select], [.point], [.segment, .line, .ray], [.vector], [.circle, .circleRadius], [.polygon]]),
        (5, [[.solid], [.section]]),
        (1, [[.midpoint, .divide], [.intersection], [.perpendicular], [.parallel]]),
        (3, [[.freeTransform], [.translate, .rotate, .reflect]]),
        (4, [[.angleMark], [.fill], [.trim], [.slider], [.text], [.ink]]),
    ])

    /// 自带的各套适合做什么（设置里、换工作区时显示）
    var note: String? {
        switch id {
        case "builtin.standard": return "画图形和画曲线各一列，位置固定；最下面一栏自己加。尺规构造、变换在菜单栏里"
        case "builtin.basic": return "刚上手：十六格，画简单图形够用"
        case "builtin.common": return "平面、函数、圆锥曲线、立体都有"
        case "builtin.plane": return "三角形和圆、四心、定角、几何变换、轨迹"
        case "builtin.analytic": return "函数图像、圆锥曲线、切线、定积分、滑块"
        case "builtin.solid": return "在平面画板上画直观图：立体图形、截面、辅助线"
        case "builtin.all": return "全部工具都在，可以从这里删减"
        case "builtin.pad": return "十一格放下全部工具，长按换同组的"
        default: return nil
        }
    }

    /// iPad 的常用栏：一格一组，单击用、双击或长按换同组的，十一格放下全部工具
    static let pad: ToolWorkspace = {
        let groups: [(String, [[Tool]])] = [
            ("选择", [[.select]]),
            ("作图", [[.point, .divide, .harmonic], [.segment, .line, .ray, .vector, .fixedSegment, .vectorAt],
                     [.circle, .circleRadius, .circle3, .arc, .compass], [.polygon, .regularPolygon, .solid, .section]]),
            ("构造", [[.midpoint, .intersection, .triangleCenters], [.perpendicular, .parallel, .perpBisector, .angleBisector, .tangent]]),
            ("曲线、变换", [[.function, .ellipse, .hyperbola, .parabola, .functionPoints, .region, .slider, .locus],
                           [.freeTransform, .translate, .rotate, .reflect, .centralSymmetry, .dilate, .invert, .matrix, .iterate]]),
            ("标注", [[.text, .angleMark, .angleWithSize, .fill, .trim, .grid, .frame, .custom], [.ink]]),
        ]
        let sections = groups.enumerated().map { i, g in ToolSection(id: "pad\(i)", name: g.0, groups: g.1.map { $0.map(\.rawValue) }) }
        return ToolWorkspace(id: "builtin.pad", name: "iPad 常用栏", tools: sections.flatMap(\.tools), sections: sections)
    }()

    static let builtins: [ToolWorkspace] = onPad ? [pad] + desktop.filter { $0.id != standard.id } : desktop   // iPad 没有菜单栏，“标准”里缺的构造、变换没处找
    static let onPad: Bool = {
        #if os(iOS)
        return true
        #else
        return false
        #endif
    }()
    private static let desktop: [ToolWorkspace] = [standard, basic, common, plane, analytic, solid, allTools]
}

/// 工作区列表。自带的也可以改名、改工具、删除：只记录和自带不同的部分，没改过的自带工作区跟着 App 更新
struct WorkspaceState: Codable, Equatable {
    var overrides: [String: ToolWorkspace] = [:]
    var deleted: Set<String> = []
    var custom: [ToolWorkspace] = []
    /// 自定义的排列顺序（id）；没列出的排在后面
    var order: [String] = []
    /// 存的时候已有的工具；nil 是还没记这一项的旧数据。后来新增的工具由此认出来
    var knownTools: [String]? = nil
    /// 改过的三维工具栏；nil 是默认的。knownSpaceTools 是改的时候已有的三维工具
    var space: ToolWorkspace? = nil
    var knownSpaceTools: [String]? = nil

    var list: [ToolWorkspace] {
        let items = ToolWorkspace.builtins.filter { !deleted.contains($0.id) }.map { overrides[$0.id] ?? $0 } + custom
        let rank = Dictionary(order.enumerated().map { ($1, $0) }, uniquingKeysWith: { a, _ in a })
        let sorted = items.enumerated().sorted { (rank[$0.element.id] ?? 10_000 + $0.offset) < (rank[$1.element.id] ?? 10_000 + $1.offset) }
        return sorted.map(\.element)
    }

    var spaceBar: ToolWorkspace { space ?? .space }

    subscript(id: String) -> ToolWorkspace? { id == ToolWorkspace.space.id ? spaceBar : list.first { $0.id == id } }

    func isModified(_ id: String) -> Bool { id == ToolWorkspace.space.id ? space != nil : overrides[id] != nil }
    var builtinsChanged: Bool { !overrides.isEmpty || !deleted.isEmpty || space != nil }

    func uniqueName(_ name: String, excluding id: String? = nil) -> String {
        let t = name.trimmingCharacters(in: .whitespaces)
        let n = t.isEmpty ? "我的工作区" : t
        let used = Set(list.filter { $0.id != id }.map(\.name))
        guard used.contains(n) else { return n }
        var i = 2
        while used.contains("\(n) \(i)") { i += 1 }
        return "\(n) \(i)"
    }

    mutating func create(name: String, tools: [String], sections: [ToolSection]? = nil) -> String {
        let w = ToolWorkspace(id: "custom.\(UUID().uuidString)", name: uniqueName(name), tools: tools, sections: sections)
        custom.append(w)
        return w.id
    }

    mutating func update(_ id: String, _ body: (inout ToolWorkspace) -> Void) {
        guard var w = self[id] else { return }
        let before = w
        body(&w)
        w.id = id
        if w.fixedSections > 0 {
            let tools = w.tools == before.tools && w.sections != before.sections ? w.sections?.flatMap(\.tools) ?? w.tools : w.tools
            w.normalizeStandard(tools: tools)
            overrides[id] = w == .standard ? nil : w
            return
        }
        if w.tools != before.tools, w.sections != nil, Set(w.tools) != Set(w.sections!.flatMap(\.tools)) { w.syncSections() }
        if w.isSpace {
            let d = ToolWorkspace.space, all = Set(d.tools)
            w.name = d.name
            space = Set(w.tools).union([Tool.select.rawValue]) == all && (w.sections == nil || w.sections == d.layout) ? nil : w
            return
        }
        w.name = uniqueName(w.name, excluding: id)
        if let b = ToolWorkspace.builtins.first(where: { $0.id == id }) {
            let defaultOrder = w.sections == b.sections || w.sections == nil || (b.sections == nil && w.sections == Tool.defaultLayout(tools: Set(w.tools)))
            let same = Set(w.tools).subtracting([Tool.select.rawValue]) == Set(b.tools).subtracting([Tool.select.rawValue])
            overrides[id] = (w.name == b.name && same && defaultOrder) ? nil : w
        } else if let i = custom.firstIndex(where: { $0.id == id }) {
            custom[i] = w
        }
    }

    /// 至少保留一个，删掉最后一个时返回 false
    @discardableResult
    mutating func delete(_ id: String) -> Bool {
        guard list.count > 1, let w = self[id], !w.isSpace, w.fixedSections == 0 else { return false }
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
        space = nil
        giveWayToBuiltins()
    }

    /// 只还原一个（包括删掉的、三维工具栏）
    mutating func restore(_ id: String) {
        if id == ToolWorkspace.space.id { space = nil; return }
        overrides[id] = nil
        deleted.remove(id)
        // 别的自带工作区改成了这个名字：也让出来
        let name = self[id]?.name
        for k in overrides.keys where k != id && overrides[k]?.name == name { overrides[k]!.name = uniqueName(name! + " 自定义", excluding: k) }
        giveWayToBuiltins()
    }

    private mutating func giveWayToBuiltins() {
        let names = Set(list.filter(\.builtin).map(\.name))
        for i in custom.indices {
            let name = custom[i].name
            if names.contains(name) { custom[i].name = uniqueName(name + " 自定义", excluding: custom[i].id) }
        }
    }

    /// 更新 App 后新增的工具：自带工作区里有、但被自己改过排列的，补进它默认的那一栏（不补的话永远看不到）
    private mutating func adoptNewTools() {
        let all = Tool.allCases.map(\.rawValue)
        let known = Set(knownTools ?? all.filter { $0 != Tool.freeTransform.rawValue })
        knownTools = all
        if var w = space {
            let all = SpaceTool.allCases.map(\.rawValue), known = Set(knownSpaceTools ?? all)
            let fresh = all.filter { !known.contains($0) && !w.tools.contains($0) }
            if !fresh.isEmpty { w.tools += fresh; w.syncSections(); space = w }
        }
        for raw in all where !known.contains(raw) {
            for b in ToolWorkspace.builtins where b.fixedSections == 0 && b.tools.contains(raw) {
                guard var w = overrides[b.id], !w.tools.contains(raw) else { continue }
                w.tools.append(raw)
                w.syncSections()
                overrides[b.id] = w
            }
        }
    }

    /// 老标准的固定格没有变就收进自选，否则整套另存
    private mutating func migrateStandard() -> String? {
        let base = ToolWorkspace.standard
        guard var old = overrides[base.id] else { return nil }
        let fixed = base.layout.prefix(base.fixedSections).flatMap(\.groups)
        if old.sections == nil {
            let plugins = old.tools.filter { $0.hasPrefix(Tool.pluginPrefix) }
            old.sections = [ToolSection(id: "s0", name: "作图和曲线", groups: fixed),
                            ToolSection(id: "s4", name: Tool.groupTitles[4], groups: base.layout.last!.groups)]
            old.syncSections()
            let missing = plugins.filter { !old.tools.contains($0) }
            if !missing.isEmpty { old.editSections { $0[1].groups += missing.map { [$0] } } }
        }
        let same = old.layout.flatMap(\.groups).prefix(fixed.count).elementsEqual(fixed)
        overrides[base.id] = nil
        if same {
            old.normalizeStandard(tools: old.layout.flatMap(\.tools))
            if old != base { overrides[base.id] = old }
            return nil
        }
        return create(name: "我的工具栏", tools: old.tools, sections: old.sections)
    }

    /// 读取外部数据后去掉不认识的工具、重复的 id；返回旧标准另存后的 id
    @discardableResult
    mutating func sanitize() -> String? {
        adoptNewTools()
        let ids = Set(ToolWorkspace.builtins.map(\.id))
        func clean(_ w: ToolWorkspace) -> ToolWorkspace {
            var w = w
            w.tools = w.tools.filter(w.isKnown)
            if let s = w.sections { w.setLayout(s.map { ToolSection(id: $0.id, name: $0.name, groups: $0.groups.map { $0.filter(w.isKnown) }) }) }
            return w
        }
        if var w = space { w.id = ToolWorkspace.space.id; w.name = ToolWorkspace.space.name; space = clean(w) }
        knownSpaceTools = space == nil ? nil : SpaceTool.allCases.map(\.rawValue)
        var seen = Set<String>()
        custom = custom.filter { !$0.builtin && !$0.isSpace && seen.insert($0.id).inserted }.map(clean)
        overrides = Dictionary(uniqueKeysWithValues: overrides.compactMap { id, w in
            guard ids.contains(id) else { return nil }
            var w = clean(w); w.id = id
            return (id, w)
        })
        deleted.formIntersection(ids)
        deleted.remove(ToolWorkspace.standard.id)
        let migrated = migrateStandard()
        if list.isEmpty { deleted = [] }
        return migrated
    }
}

@MainActor
final class WorkspaceStore: ObservableObject {
    static let shared = WorkspaceStore()
    static let key = "workspaceState"

    @Published private(set) var state: WorkspaceState
    @Published private(set) var managing = false
    private var managingStart: WorkspaceState?
    private var managingUndo: [(state: WorkspaceState, id: String)] = []
    /// 打开设置时先选中哪个（三维工具栏右键菜单用）
    @Published var focus: String?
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
        // 记下来：新用户存过设置以后，下次打开不会被当成老用户
        if defaults.string(forKey: "toolWorkspace") == nil { defaults.set(currentID, forKey: "toolWorkspace") }
    }

    /// 没选过工作区的：以前用过的人保持“常用”，新用户从“标准”开始
    private static func first(_ defaults: UserDefaults) -> ToolWorkspace {
        if ToolWorkspace.onPad { return .pad }
        return usedBefore(defaults) ? .common : .standard
    }
    /// 以前打开过 GeoSketch
    static func usedBefore(_ defaults: UserDefaults = .standard) -> Bool {
        [SettingsStore.key, Self.key, "customToolWorkspaces", HelpTopic.introShownKey].contains { defaults.object(forKey: $0) != nil }
    }

    private static func stored(_ defaults: UserDefaults) -> (WorkspaceState, String) {
        var st = WorkspaceState()
        var decoded: WorkspaceState?
        if let data = defaults.data(forKey: key), let s = try? JSONDecoder().decode(WorkspaceState.self, from: data) {
            st = s; decoded = s
        } else if let data = defaults.data(forKey: "customToolWorkspaces"),   // 旧版只存自定义的
                  let list = try? JSONDecoder().decode([ToolWorkspace].self, from: data) {
            st.custom = list
        }
        let migrated = st.sanitize()
        var id = defaults.string(forKey: "toolWorkspace") ?? first(defaults).id
        if let decoded, decoded != st, let data = try? JSONEncoder().encode(st) {
            defaults.set(data, forKey: key)
        }
        if id == ToolWorkspace.standard.id, let migrated {
            id = migrated
            defaults.set(id, forKey: "toolWorkspace")
        }
        return (st, st[id] != nil ? id : st.list[0].id)
    }

    var all: [ToolWorkspace] { state.list }
    var current: ToolWorkspace { state[currentID] ?? state.list[0] }
    /// 工具栏现在显示的：引导里演示换工作区时临时是另一套，不存
    @Published var demo: ToolWorkspace?
    var shown: ToolWorkspace { demo ?? current }

    func change(_ body: (inout WorkspaceState) -> Void) {
        var s = state
        body(&s)
        replace(s, current: currentID)
    }

    private func apply(_ s: WorkspaceState, current id: String) {
        // 先切走再更新列表：否则菜单里的 Picker 会短暂指向不存在的选项，SwiftUI 可能把选择改成别的工作区
        if s[currentID] == nil { currentID = id }
        if s != state {
            state = s
            if let data = try? JSONEncoder().encode(s) { defaults.set(data, forKey: Self.key) }
        }
        if currentID != id { currentID = id }
    }

    /// 设置窗口点“保存”：整个换成草稿里的
    func replace(_ s: WorkspaceState, current: String) {
        var s = s
        let migrated = s.sanitize()
        let requested = current == ToolWorkspace.standard.id ? migrated ?? current : current
        let id = s[requested] != nil ? requested : (s[currentID] != nil ? currentID : s.list[0].id)
        if managing, s != state { managingUndo.append((state, currentID)) }
        apply(s, current: id)
    }

    func beginManaging() {
        guard !managing else { return }
        managingStart = state
        managing = true
    }

    func endManaging() {
        managingStart = nil
        managingUndo.removeAll()
        managing = false
    }

    var canUndo: Bool { !managingUndo.isEmpty }

    func undoManaging() {
        guard let last = managingUndo.popLast() else { return }
        apply(last.state, current: last.id)
    }

    func restoreCurrent(space: Bool = false) {
        guard canRestoreCurrent(space: space) else { return }
        let w = space ? state.spaceBar : current
        change { st in
            if w.builtin || space { st.restore(w.id) }
            else if let start = managingStart?[w.id] { st.update(w.id) { $0 = start } }
        }
    }

    func canRestoreCurrent(space: Bool = false) -> Bool {
        let w = space ? state.spaceBar : current
        if w.builtin || space { return state.isModified(w.id) }
        guard let start = managingStart?[w.id] else { return false }
        return w.name != start.name || w.layout != start.layout
    }

    /// 放在某个工具的前后、并进同一格，或放在一栏的末尾
    enum Spot: Equatable { case before(String), after(String), join(String), end(section: Int?) }

    /// 整格搬动，也可以从全部工具里加进来
    @discardableResult
    func move(_ raws: [String], to spot: Spot, space: Bool = false) -> Bool {
        let w = space ? state.spaceBar : current
        let moving = Set(raws), select = Tool.select.rawValue
        guard !moving.isEmpty, moving.count == raws.count,
              raws.allSatisfy(w.isKnown), !raws.contains(where: w.isFixed),
              !moving.contains(select) || raws.count == 1 else { return false }
        var secs = w.layout
        for i in secs.indices { secs[i].groups = secs[i].groups.map { $0.filter { !moving.contains($0) } }.filter { !$0.isEmpty } }
        switch spot {
        case .end(let section):
            guard let last = secs.indices.last else { return false }
            let si = section.flatMap { secs.indices.contains($0) ? $0 : nil } ?? last
            guard si >= w.fixedSections else { return false }
            secs[si].groups.append(raws)
        case .before(let raw), .after(let raw), .join(let raw):
            guard !w.isFixed(raw), let si = secs.firstIndex(where: { $0.tools.contains(raw) }),
                  let gi = secs[si].groups.firstIndex(where: { $0.contains(raw) }) else { return false }
            if case .join = spot {
                guard !moving.contains(select), !secs[si].groups[gi].contains(select) else { return false }
                secs[si].groups[gi] += raws
            } else {
                secs[si].groups.insert(raws, at: gi + (spot == .after(raw) ? 1 : 0))
            }
        }
        return saveLayout(secs, for: w)
    }

    /// 栏内两格对调，越过栏边时插进另一栏
    @discardableResult
    func step(_ raws: [String], by n: Int, space: Bool = false) -> Bool {
        let w = space ? state.spaceBar : current
        var secs = w.layout
        let cells = secs.indices.flatMap { si in secs[si].groups.indices.map { (section: si, group: $0) } }
        guard n != 0, let i = cells.firstIndex(where: { secs[$0.section].groups[$0.group] == raws }) else { return false }
        let a = cells[i]
        guard a.section >= w.fixedSections else { return false }
        let adjacent = a.section + (n > 0 ? 1 : -1)
        let crosses = n == -a.group - 1 || n == secs[a.section].groups.count - a.group
        if crosses, secs.indices.contains(adjacent), adjacent >= w.fixedSections, secs[adjacent].groups.isEmpty {
            secs[a.section].groups.remove(at: a.group)
            secs[adjacent].groups.append(raws)
            return saveLayout(secs, for: w)
        }
        let (j, overflow) = i.addingReportingOverflow(n)
        guard !overflow, cells.indices.contains(j) else { return false }
        let b = cells[j]
        guard b.section >= w.fixedSections else { return false }
        if a.section == b.section { secs[a.section].groups.swapAt(a.group, b.group) }
        else {
            secs[a.section].groups.remove(at: a.group)
            secs[b.section].groups.insert(raws, at: b.group + (n < 0 ? 1 : 0))
        }
        return saveLayout(secs, for: w)
    }

    @discardableResult
    func remove(_ raws: [String], space: Bool = false) -> Bool {
        let w = space ? state.spaceBar : current
        let removing = Set(raws)
        guard !removing.contains(Tool.select.rawValue), !raws.contains(where: w.isFixed),
              !removing.isDisjoint(with: w.tools) else { return false }
        if w.sections == nil {
            change { $0.update(w.id) { $0.tools.removeAll(where: removing.contains) } }
            return state[w.id] != w
        }
        let secs = w.layout.map { sec in
            ToolSection(id: sec.id, name: sec.name, groups: sec.groups.map { $0.filter { !removing.contains($0) } }.filter { !$0.isEmpty })
        }
        return saveLayout(secs, for: w)
    }

    /// 前面那一格（收成一格用）；没有、是固定的、是“选择”时没有
    func cell(before raws: [String], space: Bool = false) -> [String]? {
        let w = space ? state.spaceBar : current, cells = w.layout.flatMap(\.groups)
        guard let i = cells.firstIndex(of: raws), i > 0, !cells[i - 1].contains(Tool.select.rawValue), !cells[i - 1].contains(where: w.isFixed) else { return nil }
        return cells[i - 1]
    }

    /// 一格里的几个工具拆成一个一格
    @discardableResult
    func split(_ raws: [String], space: Bool = false) -> Bool {
        let w = space ? state.spaceBar : current
        guard raws.count > 1, !raws.contains(where: w.isFixed) else { return false }
        return saveLayout(w.layout.map { sec in
            ToolSection(id: sec.id, name: sec.name, groups: sec.groups.flatMap { $0 == raws ? $0.map { [$0] } : [$0] })
        }, for: w)
    }

    private func saveLayout(_ sections: [ToolSection], for w: ToolWorkspace) -> Bool {
        guard sections != w.layout else { return false }
        change { $0.update(w.id) { $0.setLayout(sections) } }
        return state[w.id] != w
    }

    // MARK: 插件工具

    /// 把插件工具放上工具栏：现在用的工作区，和“全部工具”
    func show(_ ids: [String]) {
        guard !ids.isEmpty else { return }
        for w in Set([currentID, ToolWorkspace.allTools.id]) { setShown(ids, true, in: w) }
    }
    func setShown(_ ids: [String], _ on: Bool, in workspace: String? = nil) {
        let raws = ids.map { Tool.plugin($0).rawValue }
        change { $0.update(workspace ?? currentID) { w in
            if on { w.tools += raws.filter { !w.tools.contains($0) } } else { w.tools.removeAll(where: raws.contains) }
        } }
    }
    /// 工具删掉了：从所有工作区里拿走
    func forget(_ ids: [String]) {
        guard !ids.isEmpty else { return }
        for w in all { setShown(ids, false, in: w.id) }
    }
    /// 插件带的工作区：同一个插件再装时换掉上次的
    func adopt(_ l: Plugin.Preset.Layout, plugin: String) {
        let id = "custom.plugin." + plugin
        change { st in
            var w = ToolWorkspace(id: id, name: st.uniqueName(l.name, excluding: id), tools: [])
            w.setLayout(l.sections)
            if let i = st.custom.firstIndex(where: { $0.id == id }) { st.custom[i] = w } else { st.custom.append(w) }
        }
        if state[id] != nil { currentID = id }
    }

    func hideSpace(_ tool: SpaceTool) {
        remove([tool.rawValue], space: true)
    }

    /// 右键菜单“隐藏这个工具”
    func hide(_ tool: Tool) {
        remove([tool.rawValue])
    }
}
