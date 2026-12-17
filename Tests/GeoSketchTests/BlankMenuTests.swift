import Foundation
import Testing
import GeoKernel
@testable import GeoSketch

/// 右键画布空白处：填充这块区域、坐标系开关
@MainActor struct BlankMenuTests {
    private func action(_ m: [MenuEntry], _ path: [String]) -> (() -> Void)? {
        var list = m
        for (i, t) in path.enumerated() {
            guard let e = list.first(where: { $0.title.hasPrefix(t) }) else { return nil }
            if i == path.count - 1 { if case .action(let f) = e.kind { return f }; return nil }
            guard case .submenu(let s) = e.kind else { return nil }
            list = s
        }
        return nil
    }

    @Test func fillTheRegionUnderTheMouse() throws {
        let e = try makeEditor("A = (0, 0)\nB = (1, 0)\nc = circleRadius(A, \"1\")\nd = circleRadius(B, \"1\")")
        e.selection = []
        let m = e.contextMenu(at: e.point(0.5, 0))
        let f = try #require(action(m, ["填充这块区域"]))
        f()
        let fill = try #require(e.sketch.objects.last)
        guard case .fillRegion = fill.definition, case .fill(let g)? = e.geometry[fill.id] else { Issue.record(); return }
        #expect(abs(g.area - (2 * Double.pi / 3 - 3.0.squareRoot() / 2)) < 1e-9)
        // 点在外面：没有这一项
        e.selection = []
        #expect(action(e.contextMenu(at: e.point(5, 5)), ["填充这块区域"]) == nil)
    }

    @Test func axesSubmenu() throws {
        let e = try makeEditor("A = (1, 1)")
        e.selection = []
        do { let f = try #require(action(e.contextMenu(at: e.point(3, 3)), ["坐标系", "网格（无坐标轴）"])); f() }
        guard case .axes(let s)? = e.sketch.objects.first(where: { $0.kind == .axes })?.definition else { Issue.record(); return }
        #expect(s.showGrid && !s.showXAxis && !s.showYAxis)
        // 有坐标系了：打开 x 轴、关掉网格
        e.selection = []
        do { let f = try #require(action(e.contextMenu(at: e.point(3, 3)), ["坐标系", "x 轴"])); f() }
        e.selection = []
        do { let f = try #require(action(e.contextMenu(at: e.point(3, 3)), ["坐标系", "网格"])); f() }
        guard case .axes(let t)? = e.sketch.objects.first(where: { $0.kind == .axes })?.definition else { Issue.record(); return }
        #expect(t.showXAxis && !t.showGrid && e.sketch.objects.filter { $0.kind == .axes }.count == 1)
        // 隐藏 / 显示
        e.selection = []
        do { let f = try #require(action(e.contextMenu(at: e.point(3, 3)), ["坐标系", "隐藏坐标系"])); f() }
        #expect(!e.hasVisibleAxes)
    }
}
