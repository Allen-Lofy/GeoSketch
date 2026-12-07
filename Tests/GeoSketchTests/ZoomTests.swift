import Foundation
import Testing
@testable import GeoSketch
@testable import GeoKernel

/// 放大、缩小按钮和快捷键按固定档位走；划条、点百分比按指定的比例
@MainActor
struct ZoomTests {
    @Test func stepsGoThroughFixedLevels() throws {
        let e = try makeEditor("A = (0, 0)")
        #expect(abs(e.zoomPercent - 100) < 1e-9)
        var ups: [Int] = []
        for _ in 0..<5 { e.zoomStep(true); ups.append(Int(e.zoomPercent.rounded())) }
        #expect(ups == [110, 125, 150, 175, 200])
        e.zoom(toPercent: 100)
        var downs: [Int] = []
        for _ in 0..<5 { e.zoomStep(false); downs.append(Int(e.zoomPercent.rounded())) }
        #expect(downs == [90, 75, 67, 50, 33])
    }

    /// 捏合、滚轮缩到不整齐的比例后，按钮跳到相邻的档位，所以总能回到 100%
    @Test func stepsSnapFromAnyZoom() throws {
        let e = try makeEditor("A = (0, 0)")
        e.zoom(toPercent: 137)
        e.zoomStep(true)
        #expect(Int(e.zoomPercent.rounded()) == 150)
        e.zoom(toPercent: 137)
        e.zoomStep(false)
        #expect(Int(e.zoomPercent.rounded()) == 125)
        e.zoomStep(false); e.zoomStep(false); e.zoomStep(true); e.zoomStep(true); e.zoomStep(true)
        #expect(Int(e.zoomPercent.rounded()) == 150)
    }

    /// 按百分比缩放时，画面中心不动；到了上限不再放大
    @Test func zoomToPercentKeepsCenterAndLimits() throws {
        let e = try makeEditor("A = (0, 0)")
        e.document.sketch.view.center = Vec2(3, -2)
        e.zoom(toPercent: 250)
        #expect(abs(e.zoomPercent - 250) < 1e-9)
        #expect(e.sketch.view.center.distance(to: Vec2(3, -2)) < 1e-9)
        e.zoom(toPercent: 10000)
        e.zoomStep(true)
        #expect(abs(e.zoomPercent - 10000) < 1e-6)
    }
}
