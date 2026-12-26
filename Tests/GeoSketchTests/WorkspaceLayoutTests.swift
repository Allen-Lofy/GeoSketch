import Foundation
import Testing
import GeoKernel
@testable import GeoSketch

/// 工作区的分栏、分组：可以自己排；勾选 / 隐藏工具时跟着变；旧数据照常
@MainActor struct WorkspaceLayoutTests {
    private func store() -> WorkspaceStore {
        WorkspaceStore(defaults: scratchDefaults())
    }

    @Test func defaultLayoutFollowsToolGroups() {
        let w = ToolWorkspace.common
        let lay = w.layout
        #expect(lay.map(\.name) == Tool.groupTitles)
        #expect(lay[0].groups.first == ["select"])
        #expect(lay[0].groups.contains(["segment", "fixedSegment"]))          // 默认同组
        #expect(lay[4].groups.contains(["fill"]) && lay[4].groups.contains(["trim"]))
        #expect(Set(lay.flatMap(\.tools)) == Set(w.tools + ["select"]))
        // 每个工具都在某个默认组里
        let folded = Set(Tool.defaultFolds.flatMap { $0.flatMap { $0 } })
        #expect(Tool.allCases.allSatisfy(folded.contains))
    }

    @Test func oldDataWithoutSectionsDecodes() throws {
        let json = #"{"id":"custom.x","name":"旧的","tools":["point","segment"]}"#
        let w = try JSONDecoder().decode(ToolWorkspace.self, from: Data(json.utf8))
        #expect(w.sections == nil && w.layout.flatMap(\.tools) == ["select", "point", "segment"])
    }

    @Test func rearrangeThenHideAndShow() {
        let s = store()
        let id = ToolWorkspace.common.id
        s.change { st in st.update(id) { w in
            var secs = w.layout
            // 线段单独成组、放到新的一栏
            for i in secs.indices { secs[i].groups = secs[i].groups.map { $0.filter { $0 != "segment" && $0 != "circle" } } }
            secs.append(ToolSection(id: "mine", name: "我的", groups: [["segment", "circle"]]))
            w.setLayout(secs)
        } }
        var w = s.state[id]!
        #expect(w.sections?.last?.groups == [["segment", "circle"]] && s.state.isModified(id))
        #expect(!w.layout[0].tools.contains("segment"))
        // 右键隐藏：从排列里去掉
        s.hide(.circle)
        w = s.state[id]!
        #expect(w.sections?.last?.groups == [["segment"]] && !w.tools.contains("circle"))
        // 再勾回来：回到它默认的那一栏
        s.change { $0.update(id) { $0.tools.append("circle") } }
        w = s.state[id]!
        #expect(w.layout[0].tools.contains("circle") && w.sections?.last?.groups == [["segment"]])
        // 恢复默认排列：显示哪些工具不变
        s.change { $0.update(id) { $0.sections = nil } }
        #expect(s.state[id]!.layout[0].groups.contains(["segment", "fixedSegment"]))
    }

    @Test func selectAlwaysStaysAndDuplicatesDrop() {
        var w = ToolWorkspace(id: "custom.t", name: "t", tools: [])
        w.setLayout([ToolSection(id: "a", name: "A", groups: [["point", "point"], []]), ToolSection(id: "b", name: "B", groups: [["point", "line"]])])
        #expect(w.layout[0].groups == [["select"], ["point"]] && w.layout[1].groups == [["line"]])
        #expect(Set(w.tools) == ["select", "point", "line"])
    }

    @Test func persistsAndSurvivesSanitize() throws {
        let d = scratchDefaults()
        let s = WorkspaceStore(defaults: d)
        var nid = ""
        s.change { nid = $0.create(name: "排过的", tools: ["point"], sections: [ToolSection(id: "x", name: "X", groups: [["point", "bogusTool"]])]) }
        let again = WorkspaceStore(defaults: d)
        let w = try #require(again.state[nid])
        #expect(w.layout.map(\.name) == ["X"] && w.layout[0].groups == [["select"], ["point"]])   // 不认识的工具去掉
    }

    /// 三维工具栏：默认和原来一样；能拖、能隐藏；旧数据、新增的工具、导入导出、设置草稿都照常
    @Test func spaceToolbar() throws {
        let s = store(), id = ToolWorkspace.space.id
        #expect(s.state.spaceBar.spaceLayout.map(\.name) == SpaceTool.defaultLayout.map(\.name))
        #expect(s.state.spaceBar.spaceLayout.map(\.groups) == SpaceTool.defaultLayout.map(\.groups))
        #expect(Set(SpaceTool.defaultLayout.flatMap { $0.groups.flatMap { $0 } }) == Set(SpaceTool.allCases))
        #expect(!s.all.contains { $0.isSpace } && !s.state.builtinsChanged)
        s.hideSpace(.net); s.hideSpace(.select)
        #expect(!s.state.spaceBar.tools.contains("net") && s.state.spaceBar.layout[0].groups[0] == ["select"] && s.state.builtinsChanged)
        s.change { $0.update(id) { $0.moveTool("net", to: .newGroup(0)); $0.moveTool("circle", to: .newGroup(0)); $0.moveTool("ray", to: .pool); $0.name = "改名" } }
        var w = s.state[id]!
        #expect(w.name == "三维工具栏" && w.layout[0].groups.last == ["net"] && !w.tools.contains("ray") && !w.tools.contains("circle"))
        s.change { $0.update(id) { $0.tools.append("ray") } }                     // 回到线段那一组
        #expect(s.state[id]!.layout[0].groups.contains(["segment", "line", "ray"]))
        #expect(!s.state.list.isEmpty && s.current.id != id)
        // 换到另一台电脑、设置草稿
        w = s.state[id]!
        let set = SettingsStore(defaults: scratchDefaults()), keys = ShortcutStore(defaults: scratchDefaults()), b = store()
        try PreferencesFile.apply(PreferencesFile.encode(settings: set, shortcuts: keys, workspaces: s), settings: set, shortcuts: keys, workspaces: b)
        #expect(b.state.spaceBar == w)
        let session = SettingsSession(settings: set, shortcuts: keys, workspaces: b)
        session.reload()
        session.workspaces.change { $0.update(id) { $0.sections = nil } }
        #expect(session.dirty && b.state.spaceBar == w)
        session.save()
        #expect(b.state.space == nil)                                             // 工具全在、默认排列：就是没改过
        // 以后新增的三维工具：改过的工具栏里也会出现
        var st = s.state
        st.space!.tools.removeAll { $0 == "frame" }; st.space!.syncSections()
        st.knownSpaceTools = SpaceTool.allCases.map(\.rawValue).filter { $0 != "frame" }
        var later = st; later.sanitize()
        #expect(later.spaceBar.layout.first { $0.name == "角和坐标" }?.tools.contains("frame") == true)
        st.knownSpaceTools = SpaceTool.allCases.map(\.rawValue); st.sanitize()
        #expect(!st.spaceBar.tools.contains("frame"))                             // 自己隐藏的不会冒出来
        st.space!.tools.append("乱写"); st.space!.sections![0].groups.append(["乱写"]); st.sanitize()
        #expect(!st.spaceBar.tools.contains("乱写"))
        s.change { $0.restoreBuiltins() }
        #expect(s.state.space == nil)
    }
}
