import Testing
@testable import GeoSketch

@Suite struct ToolGroupPressTests {
    @Test func secondTapOnSameGroupOpens() {
        var p = ToolGroupPress<String>()
        let hits = [10, 10.3, 10.5, 10.9].map { p.tap("线段", at: $0, interval: 0.5) }
        // 第三下重新算起
        #expect(hits == [.select, .selectAndOpen, .select, .selectAndOpen])
    }

    /// 系统双击间隔设得很长时，隔一秒再点不能算双击
    @Test func longSystemIntervalIsCapped() {
        #expect(ToolGroupPress<String>.interval(system: 1.8) == 0.45)
        #expect(ToolGroupPress<String>.interval(system: 0.25) == 0.25)
    }

    @Test func slowTapsOrDifferentGroupsOnlySelect() {
        var p = ToolGroupPress<String>()
        let hits = [("线段", 10), ("线段", 10.6), ("圆", 10.7), ("线段", 10.8), ("线段", 10.9)].map { p.tap($0.0, at: $0.1, interval: 0.5) }
        #expect(hits == [.select, .select, .select, .select, .selectAndOpen])
    }

    /// 弹开时再点图标只收起，按得慢也不会因为长按又弹出来
    @Test func pressingIconAgainCloses() {
        var p = ToolGroupPress<String>()
        p.began("线段", open: "线段", at: 10)
        let r1 = p.tap("线段", at: 10.1, interval: 0.5)
        #expect(r1 == .close)
        // 收起这一下不算进双击
        p.began("线段", open: nil, at: 10.3)
        let r2 = p.tap("线段", at: 10.4, interval: 0.5)
        #expect(r2 == .select)

        p.began("线段", open: "线段", at: 20)
        let r3 = p.longPress()
        #expect(!r3)
        p.began("线段", open: nil, at: 21)
        let r4 = p.longPress()
        #expect(r4)

        // 系统先收起、再轮到图标
        p.dismissed("线段", at: 30)
        p.began("线段", open: nil, at: 30.02)
        let r5 = p.longPress()
        #expect(!r5)
        // 收起的是别的组，这一组照常
        p.dismissed("圆", at: 40)
        p.began("线段", open: nil, at: 40.02)
        let r6 = p.longPress()
        #expect(r6)
    }
}
