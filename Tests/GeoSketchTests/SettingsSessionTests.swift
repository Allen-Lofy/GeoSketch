import Foundation
import Testing
import GeoKernel
@testable import GeoSketch

/// 设置窗口：改动先放草稿，点“保存”才生效，只写改过的项
@MainActor struct SettingsSessionTests {
    private func live() -> (SettingsStore, ShortcutStore, WorkspaceStore) {
        let d = scratchDefaults()
        return (SettingsStore(defaults: d, live: false), ShortcutStore(defaults: d), WorkspaceStore(defaults: d))
    }

    @Test func draftDoesNotTouchLiveUntilSaved() {
        let (st, sc, ws) = live()
        let s = SettingsSession(settings: st, shortcuts: sc, workspaces: ws)
        #expect(!s.dirty)
        s.settings.value.snapGrid = false
        #expect(s.dirty && st.value.snapGrid)                    // 真正的设置没变
        s.save()
        #expect(!s.dirty && !st.value.snapGrid)
        // 还原：丢掉草稿
        s.settings.value.labelPoints = false
        s.reload()
        #expect(!s.dirty && s.settings.value.labelPoints && st.value.labelPoints)
    }

    @Test func saveOnlyWritesChangedFields() {
        let (st, sc, ws) = live()
        let s = SettingsSession(settings: st, shortcuts: sc, workspaces: ws)
        s.settings.value.snapGrid = false
        // 窗口开着时别处（AI 助手 / MCP）改了另一项
        st.value.labelLines = true
        s.save()
        #expect(!st.value.snapGrid && st.value.labelLines)       // 别处的改动没被草稿里的旧值盖掉
        #expect(s.settings.value.labelLines)                    // 保存后草稿跟上
    }

    @Test func shortcutsAndWorkspaces() {
        let (st, sc, ws) = live()
        let s = SettingsSession(settings: st, shortcuts: sc, workspaces: ws)
        let a = ShortcutAction.tool(.trim)
        _ = s.shortcuts.assign(KeyCombo("x", []), to: a)
        #expect(s.dirty && sc.combo(a) == nil)
        let id = ToolWorkspace.common.id   // 标准模式不能改名
        ws.currentID = id; s.workspaces.currentID = id
        s.workspaces.change { $0.update(id) { $0.name = "我的" } }
        #expect(ws.current.name != "我的")
        s.save()
        #expect(sc.combo(a) == KeyCombo("x", []) && ws.current.name == "我的" && !s.dirty)
    }

    @Test func saveButtonObservesNestedDrafts() {
        let (st, sc, ws) = live()
        let s = SettingsSession(settings: st, shortcuts: sc, workspaces: ws)
        let ai = AIConfigDraft(live: AIConfigStore(copying: AIConfig()))
        s.extras = [ai]
        var changes = 0
        let subscription = s.objectWillChange.sink { changes += 1 }
        defer { subscription.cancel() }
        s.workspaces.currentID = ToolWorkspace.allTools.id
        #expect(changes > 0 && s.dirty)
        changes = 0
        _ = s.shortcuts.assign(KeyCombo("x", []), to: .tool(.trim))
        #expect(changes > 0)
        changes = 0
        ai.store.value.customPrompt = "多画辅助线"
        #expect(changes > 0)
        changes = 0
        s.save()
        #expect(changes > 0 && !s.dirty)
    }

    @Test func aiDraftKeepsSystemPromptUntilSaved() {
        let liveAI = AIConfigStore(copying: AIConfig())
        let (st, sc, ws) = live()
        let s = SettingsSession(settings: st, shortcuts: sc, workspaces: ws)
        let ai = AIConfigDraft(live: liveAI)
        s.extras = [ai]
        ai.store.value.customPrompt = "多画辅助线"
        #expect(s.dirty && liveAI.value.customPrompt == nil)
        liveAI.value.confirms = !liveAI.value.confirms          // 别处改了另一项
        let other = liveAI.value.confirms
        s.save()
        #expect(liveAI.value.customPrompt == "多画辅助线" && liveAI.value.confirms == other && !s.dirty)
    }
}
