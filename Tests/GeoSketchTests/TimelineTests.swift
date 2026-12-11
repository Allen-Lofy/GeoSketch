import Foundation
import Testing
import GeoKernel
@testable import GeoSketch

/// 运动控制台的时间轴：开头、长度、跳到任意时刻、从开头录
@MainActor struct TimelineTests {
    func editor() throws -> EditorModel {
        try makeEditor("""
        O = (0, 0)
        c = circleRadius(O, "2")
        P = pointOnCircle(c, 0) [anim]
        A = (-4, -3)
        B = (4, -3)
        s = segment(A, B)
        Q = pointOnLine(s, 0.5) [anim, animSpeed=2]
        """)
    }
    func angle(_ e: EditorModel) -> Double { if case .pointOnCircle(_, let a)? = e.sketch[e.id("P")]?.definition { return a }; return .nan }

    @Test func seekIsRepeatableAndMatchesPlaying() throws {
        let e = try editor()
        let u = UndoManager(); u.groupsByEvent = false; e.undoManager = u
        #expect(abs(e.refreshTimelineLength() - 2 * .pi) < 0.2)   // 一圈约 2π 秒（半径 100 点，每秒 100 点）
        e.startAnimations(Set(e.motionObjects.map(\.id)))
        for _ in 0..<30 { e.stepAnimations() }                       // 走 1 秒
        let played = angle(e)
        u.beginUndoGrouping(); e.pauseAnimations(); u.endUndoGrouping()
        u.beginUndoGrouping(); e.seekTimeline(0); u.endUndoGrouping()
        #expect(angle(e) == 0 && e.timelineTime == 0)                // 回到开头
        u.beginUndoGrouping(); e.seekTimeline(1); u.endUndoGrouping()
        #expect(abs(angle(e) - played) < 1e-6)                       // 跳到 1 秒和播放 1 秒一样
        #expect(abs(e.sketchAtTimelineStart.objects.count - e.sketch.objects.count) == 0)
        if case .pointOnCircle(_, let a)? = e.sketchAtTimelineStart[e.id("P")]?.definition { #expect(a == 0) }
        u.undo()                                                     // 撤销跳转
        #expect(angle(e) == 0)
    }

    @Test func settingTheStartAndManualEdits() throws {
        let e = try editor()
        e.seekTimeline(2)
        let here = angle(e)
        e.setTimelineStart()
        #expect(e.timelineTime == 0)
        e.seekTimeline(0)
        #expect(abs(angle(e) - here) < 1e-9)                         // 新的开头
        e.perform("移动") { $0[e.id("P")]?.definition = .pointOnCircle(circle: e.id("c"), angle: 3) }
        #expect(e.timelineOrigin == nil)                             // 手动改了会动的点：时间轴重新开始
    }

    @Test func bounceDirectionSurvivesPauseAndResume() throws {
        let e = try makeEditor("""
        k = slider(0.9, 0, 1, 0, 0, 3) [anim]
        """)
        let k = e.id("k")
        e.startAnimations([k])
        for _ in 0..<20 { e.stepAnimations() }                        // 撞到 1 往回走
        func v() -> Double { if case .slider(let x, _, _, _, _, _)? = e.sketch[k]?.definition { return x }; return .nan }
        let before = v()
        e.pauseAnimations(); e.resumeAnimations()
        e.stepAnimations()
        #expect(v() < before)                                        // 继续往回走，不会又朝 1 走
        e.stopAllAnimations()
    }
}

/// AI 助手：自己写系统提示词
@MainActor struct CustomPromptTests {
    @Test func customPromptReplacesTheGuideButKeepsTheReference() {
        let d = AssistantCanvas.defaultPrompt
        #expect(d.hasPrefix("你是 GeoSketch") && !d.contains("{others}") && !d.contains("下面是构造脚本的完整说明"))
        let def = AssistantCanvas.instructions(others: "X工具", custom: nil)
        #expect(def.contains("X工具") && def.contains(ConstructionScript.reference))
        let mine = AssistantCanvas.instructions(others: "X工具", custom: "  用英文回答。  ")
        #expect(mine.hasPrefix("用英文回答。") && mine.contains("X工具") && mine.contains(ConstructionScript.reference) && !mine.contains("你是 GeoSketch"))
        #expect(AssistantCanvas.instructions(others: "", custom: "   ") == AssistantCanvas.instructions(others: "", custom: nil))
    }
}
