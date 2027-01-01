import Foundation
import Testing
@testable import GeoSketch

@MainActor struct Batch27RulesTests {
    private let base = ToolWorkspace.standard

    private func oldStandard(_ edit: (inout [ToolSection]) -> Void = { _ in }) -> ToolWorkspace {
        var secs = base.layout
        let select = secs.removeFirst()
        secs[0].groups.insert(contentsOf: select.groups, at: 0)
        secs[1].name = Tool.groupTitles[4]
        edit(&secs)
        return ToolWorkspace(id: base.id, name: "旧名字", tools: secs.flatMap(\.tools), sections: secs)
    }

    @Test func fixedAndOptional() {
        let s = WorkspaceStore(defaults: scratchDefaults())
        #expect(s.current.name == "标准模式" && s.current.fixedSections == 2)
        s.beginManaging()
        s.place("arc", after: "custom")
        s.hide(.point)
        #expect(!s.move(["point"], to: .end(section: nil)))
        #expect(!s.move(["slider"], to: .end(section: 1)))
        #expect(!s.move(["slider"], to: .before("fill")))
        #expect(!s.move(["slider"], to: .after("angleMark")))
        #expect(!s.move(["slider"], to: .join("segment")))
        #expect(!s.step(["slider", "locus"], by: -1))
        #expect(!s.remove(["point", "slider"]))
        s.change { st in
            let deleted = st.delete(base.id)
            #expect(!deleted)
            st.update(base.id) {
                $0.moveTool("arc", to: .pool)
                $0.moveTool("grid", to: .newGroup(1))
                $0.moveTool("slider", to: .group(1, 0, before: nil))
                $0.name = "改名"
                $0.tools.removeAll { $0 == "circle" }
                $0.sections![0].groups.reverse()
            }
        }
        #expect(s.current == base && !s.canUndo && !s.canRestoreCurrent())
        s.place("midpoint", after: "angleMark")
        s.setShown(["test.extra"], true)
        #expect(s.current.layout.last?.groups == [["slider", "locus"], ["custom"], ["midpoint"], ["plugin:test.extra"]])
        #expect(s.step(["midpoint"], by: -2))
        #expect(s.remove(["slider", "locus", "custom", "midpoint", "plugin:test.extra"]))
        let empty = s.current
        #expect(empty.layout.count == 3 && empty.layout.last?.groups == [])
        #expect(empty.layout(single: true).last == empty.layout.last)
        #expect(Set(empty.layout(single: true).map(\.id)).count == empty.layout(single: true).count)
        #expect(empty.layout(single: true).dropLast() == ToolWorkspace.standardSingle.dropLast())
        #expect(s.canRestoreCurrent())
        s.restoreCurrent()
        #expect(s.current == base && !s.canRestoreCurrent())
        s.undoManaging()
        #expect(s.current == empty)
        s.undoManaging()
        #expect(s.current.layout.last?.groups == [["midpoint"], ["custom"], ["slider", "locus"], ["plugin:test.extra"]])
        s.endManaging()
        #expect(!s.canUndo)
        s.hide(.slider)
        #expect(!s.canUndo && s.current.layout.last?.groups.contains(["locus"]) == true)
        s.change { $0.update(base.id) { $0.setLayout([ToolSection(id: "x", name: "别的栏", groups: [["arc", "grid"], ["frame"]])]) } }
        #expect(s.current.layout.prefix(2) == base.layout.prefix(2))
        #expect(s.current.layout.last?.name == "自选" && s.current.layout.last?.groups == [["grid"], ["frame"]])
    }

    @Test func migrateOptionalAndName() throws {
        let d = scratchDefaults()
        var st = WorkspaceState()
        st.deleted.insert(base.id)
        st.overrides[base.id] = oldStandard { $0[1].groups = [["custom", "grid"], ["locus"]] }
        d.set(try JSONEncoder().encode(st), forKey: WorkspaceStore.key)
        d.set(base.id, forKey: "toolWorkspace")
        let s = WorkspaceStore(defaults: d)
        #expect(s.currentID == base.id && s.state.custom.isEmpty && !s.state.deleted.contains(base.id))
        #expect(s.current.name == base.name && s.current.layout.prefix(2) == base.layout.prefix(2))
        #expect(s.current.layout.last?.groups == [["custom", "grid"], ["locus"]])
        #expect(s.current.layout(single: true).last == s.current.layout.last)
        #expect(WorkspaceStore(defaults: d).state == s.state)
        st.overrides[base.id] = oldStandard()
        d.set(try JSONEncoder().encode(st), forKey: WorkspaceStore.key)
        s.reload()
        #expect(s.current == base && s.state.custom.isEmpty && !s.state.isModified(base.id))
        st.overrides[base.id]?.sections = nil
        d.set(try JSONEncoder().encode(st), forKey: WorkspaceStore.key)
        s.reload()
        #expect(s.current == base && s.state.custom.isEmpty)
        st.overrides[base.id]?.tools.append("plugin:old.extra")
        d.set(try JSONEncoder().encode(st), forKey: WorkspaceStore.key)
        s.reload()
        #expect(s.current.layout.last?.groups == [["slider", "locus"], ["custom"], ["plugin:old.extra"]])
    }

    @Test func migrateChangedFixed() throws {
        let d = scratchDefaults()
        let s = WorkspaceStore(defaults: d)
        var st = WorkspaceState()
        _ = st.create(name: "我的工具栏", tools: ["point"])
        let old = oldStandard {
            $0[0].groups.remove(at: 2)
            $0[0].groups.swapAt(2, 3)
            $0[0].groups.insert(["grid"], at: 3)
        }
        st.overrides[base.id] = old
        d.set(try JSONEncoder().encode(st), forKey: WorkspaceStore.key)
        s.reload()
        #expect(s.state[base.id] == base && !s.state.isModified(base.id))
        #expect(s.current.name == "我的工具栏 2" && s.current.layout == old.layout && s.state.custom.count == 2)
        let again = WorkspaceStore(defaults: d)
        #expect(again.currentID == s.currentID && again.state == s.state)
        let imported = WorkspaceStore(defaults: scratchDefaults())
        let json = try JSONSerialization.jsonObject(with: JSONEncoder().encode(st))
        let data = try JSONSerialization.data(withJSONObject: ["type": PreferencesFile.magic, "workspaces": json])
        let settings = SettingsStore(defaults: scratchDefaults(), live: false)
        try PreferencesFile.apply(data, settings: settings, shortcuts: ShortcutStore(defaults: scratchDefaults()), workspaces: imported)
        #expect(imported.current.name == s.current.name && imported.current.layout == old.layout)
        imported.replace(st, current: ToolWorkspace.common.id)
        #expect(imported.current == .common && imported.state.custom.count == 2)
    }

    @Test func eachFixedChangeMigrates() {
        let edits: [(inout [ToolSection]) -> Void] = [
            { $0[0].groups.remove(at: 3) },
            { $0[0].groups.swapAt(4, 5) },
            { $0[0].groups.insert(["grid"], at: 6) },
            { $0[0].groups[5].reverse() },
        ]
        for edit in edits {
            var st = WorkspaceState()
            let old = oldStandard(edit)
            st.overrides[base.id] = old
            let moved = st.sanitize()
            #expect(moved != nil && st.custom.count == 1 && st.custom.first?.layout == old.layout)
            let again = st
            let repeated = st.sanitize()
            #expect(repeated == nil && st == again)
        }
    }

    @Test func customAndSpaceManagement() throws {
        let s = WorkspaceStore(defaults: scratchDefaults())
        s.beginManaging()
        #expect(s.duplicateCurrent() == "我的工作区" && s.current.layout == base.layout)
        s.undoManaging()
        #expect(s.current == base && !s.canUndo && s.state.custom.isEmpty)
        let second = ToolSection(id: "b", name: "下一栏", groups: [["circle"]])
        var id = ""
        s.change {
            id = $0.create(name: "自定义", tools: ["select", "point", "arc", "circle"],
                           sections: [ToolSection(id: "a", name: "作图", groups: [["select"], ["point"], ["arc"]]), second])
        }
        s.currentID = id
        s.endManaging()
        s.beginManaging()
        let start = s.current
        #expect(!s.move(["select"], to: .join("point")) && !s.move(["point"], to: .join("select")))
        #expect(!s.remove(["select"]))
        #expect(s.move(["arc"], to: .join("circle")))
        #expect(s.current.layout[1].groups == [["circle", "arc"]])
        s.undoManaging()
        #expect(s.move(["arc"], to: .before("select")))
        #expect(s.step(["point"], by: 1))
        #expect(s.current.layout[1].groups == [["point"], ["circle"]])
        #expect(s.step(["circle"], by: -1))
        #expect(s.remove(["point"]))
        #expect(s.canRestoreCurrent())
        s.restoreCurrent()
        #expect(s.current == start && !s.canRestoreCurrent())
        s.currentID = base.id
        s.undoManaging()
        #expect(s.currentID == id && !s.current.tools.contains("point"))

        let space = s.state.spaceBar
        #expect(s.move(["net"], to: .before("select"), space: true))
        #expect(s.step(["net"], by: 1, space: true))
        #expect(!s.remove(["select"], space: true))
        #expect(s.remove(["net"], space: true))
        #expect(s.canRestoreCurrent(space: true))
        s.restoreCurrent(space: true)
        #expect(s.state.spaceBar == space && !s.canRestoreCurrent(space: true))
        s.undoManaging()
        #expect(!s.state.spaceBar.tools.contains("net") && s.currentID == id)
    }

    @Test func fiveToolsReturnToTheirOriginalPlaces() {
        let s = WorkspaceStore(defaults: scratchDefaults())
        s.currentID = ToolWorkspace.basic.id
        let original = s.current.layout
        let five = original.flatMap(\.groups).filter { $0.count == 1 && $0 != ["select"] }.prefix(5)
        #expect(five.count == 5)
        for cell in five { #expect(s.remove(cell)) }
        for (si, sec) in original.enumerated() {
            for gi in sec.groups.indices.reversed() where five.contains(sec.groups[gi]) {
                let spot: WorkspaceStore.Spot = gi + 1 < sec.groups.count ? .before(sec.groups[gi + 1][0]) : .end(section: si)
                #expect(s.move(sec.groups[gi], to: spot))
            }
        }
        #expect(s.current.layout == original && !s.canRestoreCurrent())
    }
}
