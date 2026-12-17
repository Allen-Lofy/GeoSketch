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
        #expect(lay[4].groups.contains(["fill", "trim"]))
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
}
