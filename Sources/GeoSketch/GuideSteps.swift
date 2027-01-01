import SwiftUI
import GeoKernel

/// 新引导的几步（Mac、网页共用文字）。界面在 GuideView.swift 和 app.js 的 startGuide。
/// 新用户、从旧版升级来的都看一次；看过记下来，以后再更新不会重来
struct GuideStep: Codable, Identifiable {
    enum Kind: String, Codable { case ask, tools, input, snap, tips, workspace, export }
    var id: Kind
    var title, body: String
    /// 高亮哪个工具（tools、tips）；工具栏里没有就不高亮
    var tool = ""

    static let key = "guideShown"
    /// 这一版引导的编号。以后只有另做了一套新引导才换
    static let edition = "layout-1"

    @MainActor
    static func pending(_ defaults: UserDefaults = .standard) -> Bool { defaults.string(forKey: key) != edition }
    @MainActor
    static func markShown(_ defaults: UserDefaults = .standard) { defaults.set(edition, forKey: key) }

    /// 示范输入区：三行，一行一个；圆点的颜色和真画出来的一样
    static let inputDemo: [(tex: String, color: UInt32)] = [("y=x^{2}-2x", 0x1F5FCF), (#"\frac{x^{2}}{9}+\frac{y^{2}}{4}=1"#, 0x8E3FBF), ("P=(0,3)", 0x1F5FCF)]

    /// asks：从旧版升级来的，先问要不要换成新的工作区
    @MainActor
    static func steps(asks: Bool) -> [GuideStep] {
        let s = SettingsStore.shared.value, ws = WorkspaceStore.shared.current, shown = Set(ws.layout.flatMap(\.tools))
        func first(_ l: [Tool]) -> String { (l.first { shown.contains($0.rawValue) } ?? .select).rawValue }
        var out: [GuideStep] = []
        if asks {
            out.append(.init(id: .ask, title: "界面重新排过了",
                             body: "工具栏可以换成“标准模式”：上面的工具位置固定，最下面一栏可以自己排。尺规构造和变换在菜单栏里。你现在用的“\(ws.name)”会留着，随时能换回来。"))
        }
        out += [
            .init(id: .tools, title: "选工具，到画布上点",
                  body: s.toolbarSingle ? "右下角有小三角的是一组：鼠标停在上面，右边展开同组的其他工具。" : s.toolbarFolded ? "右下角有小三角的是一组：长按或双击，换成同组的其他工具。" : "底部那一行会提示下一步点哪里。想让工具栏短一些，在“全部工具”里打开“同类收在一格”。", tool: first([.circle, .segment, .point])),
            .init(id: .input, title: "也可以直接写式子", body: "函数、圆锥曲线、参数方程、数列：点“输入”，一行写一个，回车就画出来；也能把好几行一起粘贴进来。"),
            .init(id: .snap, title: "点会自己吸过去",
                  body: "拖点时自动吸到网格和对齐线。按住 \(s.relationKey.name) 吸中点、垂足、平行；按住 \(s.directionKey.name) 吸水平、竖直和四心。不想吸就按住 \(s.pauseKey.name)。这些键在“设置 → 吸附”里能改。"),
            .init(id: .tips, title: "不会用？指着它停一下", body: "会出来用法和小图。所有工具的说明在“更多”（⋯）→“说明”里，可以搜。", tool: first(s.toolbarSingle ? [.point] : [.perpendicular, .midpoint, .segment])),
            .init(id: .workspace, title: "换工作区", body: "一套工作区就是一套工具。讲立体几何时换成“立体几何”，左边整套换掉，画好的图不变。少哪个工具，先点“管理工具栏”，再从这里拖到左边；不要的点 −。"),
            .init(id: .export, title: "放进试卷", body: "右上角的“导出”。打印前先打开“黑白（打印用）”，线条才是实的。直接按 ⌘C 也能贴进 Word。"),
        ]
        return out
    }

    /// 要不要问：以前用过，而且现在用的不是折叠的标准模式
    @MainActor
    static func asks(_ defaults: UserDefaults = .standard) -> Bool {
        WorkspaceStore.usedBefore(defaults) && !(WorkspaceStore.shared.currentID == ToolWorkspace.standard.id && SettingsStore.shared.value.toolbarFolds)
    }

    /// 同意换成新的：只换当前用哪套和折叠，原来那套不动
    @MainActor
    static func adopt() {
        WorkspaceStore.shared.currentID = ToolWorkspace.standard.id
        SettingsStore.shared.value.toolbarMode = .folded
        SettingsStore.shared.save()
    }

    /// 演示换工作区：工具栏临时显示成“立体几何”，再多一个工具。只是显示，不存
    @MainActor
    static func demo(_ stage: Int) {
        guard stage > 0 else { WorkspaceStore.shared.demo = nil; return }
        var w = ToolWorkspace.solid
        if stage > 1 { w.editSections { s in
            for i in s.indices { if let g = s[i].groups.firstIndex(where: { $0.contains(demoAfter.rawValue) }) { s[i].groups.insert([demoTool.rawValue], at: g + 1); return } }
        } }
        WorkspaceStore.shared.demo = w
    }
    static let demoTool = Tool.triangleCenters, demoAfter = Tool.parallel
}
