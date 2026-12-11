import Foundation
import Testing
import GeoKernel
@testable import GeoSketch

/// 第 9 批：播放、暂停、撤销
@MainActor struct AnimationEditorTests {
    @Test func pausingRecordsOneUndoStepBackToBeforePlaying() throws {
        let e = try makeEditor("""
        O = (0, 0)
        c = circleRadius(O, "2")
        P = pointOnCircle(c, 0)
        """)
        let u = UndoManager(); u.groupsByEvent = false
        e.undoManager = u
        let p = e.id("P")
        e.startAnimations([p])
        for _ in 0..<10 { e.stepAnimations() }
        guard case .pointOnCircle(_, let a)? = e.sketch[p]?.definition else { Issue.record(); return }
        #expect(a > 0.2)                      // 中速：半径 2 = 100 点，每秒约 1 弧度，10 × 1/30 秒
        #expect(!u.canUndo)                   // 播放中还没记撤销
        u.beginUndoGrouping(); e.pauseAnimations(); u.endUndoGrouping()
        #expect(e.animating.isEmpty && e.pausedAnimations == [p])
        #expect(u.canUndo && u.undoActionName == "动画")
        u.undo()
        guard case .pointOnCircle(_, let back)? = e.sketch[p]?.definition else { Issue.record(); return }
        #expect(back == 0)
    }

    @Test func stepWhilePausedMovesAndStaysPaused() throws {
        let e = try makeEditor("""
        k = slider(0, 0, 4, 0, 0, 3)
        """)
        let k = e.id("k")
        e.startAnimations([k]); e.pauseAnimations()
        e.stepAnimations()
        guard case .slider(let v, _, _, _, _, _)? = e.sketch[k]?.definition else { Issue.record(); return }
        #expect(abs(v - 4.0 / 4 / 30) < 1e-9)   // 4 秒一趟，1/30 秒
        #expect(e.animating.isEmpty && e.pausedAnimations == [k])
    }

    @Test func onceFinishesByItself() throws {
        let e = try makeEditor("""
        k = slider(0, 0, 1, 0, 0, 3) [animDir=forward, animOnce, animSpeed=4]
        """)
        let k = e.id("k")
        e.startAnimations([k])
        for _ in 0..<40 where !e.animating.isEmpty { e.stepAnimations() }
        #expect(e.animating.isEmpty)
        guard case .slider(let v, _, _, _, _, _)? = e.sketch[k]?.definition else { Issue.record(); return }
        #expect(v == 1)
    }

    @Test func autoplayStartsMarkedObjects() throws {
        let e = try makeEditor("""
        k = slider(0, 0, 1, 0, 0, 3) [autoplay]
        m = slider(0, 0, 1, 0, 0, 2)
        """)
        e.startAutoplay()
        #expect(e.animating == [e.id("k")])
        e.stopAllAnimations()
    }

    /// 给轨迹的驱动点放动画：轨迹形状不变，沿用上次算好的（不重新取点，虚线不会闪）
    @Test func locusStaysPutWhileItsDriverAnimates() throws {
        let e = try makeEditor("""
        k = conic(ellipse, "4", "2.5", "0", "0")
        F = (3, 0)
        P = pointOnCurve(k, 0.8)
        M = midpoint(F, P)
        L = locus(M, P)
        """)
        let before = e.geometry[e.id("L")]
        e.startAnimations([e.id("P")])
        for _ in 0..<5 { e.stepAnimations() }
        #expect(e.geometry[e.id("L")] == before)
        #expect(e.geometry[e.id("M")] != nil)
        e.stopAllAnimations()
    }

    /// 播放时面板不跟着每帧刷新，画布照样重画
    @Test func panelDoesNotRefreshEveryFrameWhilePlaying() throws {
        let e = try makeEditor("""
        k = slider(0, 0, 4, 0, 0, 3)
        """)
        var panel = 0, canvas = 0
        let a = e.objectWillChange.sink { _ in panel += 1 }
        let b = e.canvasChanged.sink { _ in canvas += 1 }
        e.startAnimations([e.id("k")])
        panel = 0; canvas = 0
        for _ in 0..<10 { e.stepAnimations() }
        #expect(canvas >= 10 && panel == 0)
        e.stopAllAnimations()
        #expect(panel > 0)
        _ = (a, b)
    }

    /// 运动控制台：加进来的存在文件里（脚本里只写 anim），移出就去掉；播放中改设置面板会刷新
    @Test func motionConsoleMembership() throws {
        let e = try makeEditor("""
        O = (0, 0)
        c = circleRadius(O, "2")
        P = pointOnCircle(c, 0)
        Q = pointOnCircle(c, 1) [anim]
        """)
        let p = e.id("P"), q = e.id("Q")
        #expect(e.motionObjects.map(\.id) == [q])
        #expect(ConstructionScript.export(e.sketch.objects).contains("[anim]"))
        e.addToMotionConsole([p, e.id("O")])           // O 不能动，不加
        #expect(e.showMotionConsole && Set(e.motionObjects.map(\.id)) == [p, q])
        var panel = 0
        let sub = e.objectWillChange.sink { _ in panel += 1 }
        e.playAllMotion()
        e.stepAnimations()
        panel = 0
        e.animationBinding(p, \.speed).wrappedValue = 2.5
        #expect(panel > 0)                              // 播放中改速度：面板刷新
        #expect(e.sketch[p]?.animation?.speed == 2.5)
        e.removeFromMotionConsole(p)
        #expect(e.motionObjects.map(\.id) == [q] && !e.animating.contains(p))
        e.stopAllAnimations()
        _ = sub
    }
}
