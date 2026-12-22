import Foundation
import Testing
@testable import GeoSketch
@testable import GeoKernel

/// 放大、缩小按钮和快捷键每档 10%；划条、点百分比按指定的比例
@MainActor
struct ZoomTests {
    @Test func stepsGoThroughFixedLevels() throws {
        let e = try makeEditor("A = (0, 0)")
        #expect(abs(e.zoomPercent - 100) < 1e-9)
        var ups: [Int] = []
        for _ in 0..<5 { e.zoomStep(true); ups.append(Int(e.zoomPercent.rounded())) }
        #expect(ups == [110, 120, 130, 140, 150])
        e.zoom(toPercent: 100)
        var downs: [Int] = []
        for _ in 0..<5 { e.zoomStep(false); downs.append(Int(e.zoomPercent.rounded())) }
        #expect(downs == [90, 80, 70, 60, 50])
    }

    /// 捏合、滚轮缩到不整齐的比例后，按钮跳到相邻的档位，所以总能回到 100%
    @Test func stepsSnapFromAnyZoom() throws {
        let e = try makeEditor("A = (0, 0)")
        e.zoom(toPercent: 137)
        e.zoomStep(true)
        #expect(Int(e.zoomPercent.rounded()) == 140)
        e.zoom(toPercent: 137)
        e.zoomStep(false)
        #expect(Int(e.zoomPercent.rounded()) == 130)
        e.zoomStep(false); e.zoomStep(false); e.zoomStep(false); e.zoomStep(true)
        #expect(Int(e.zoomPercent.rounded()) == 110)
    }

    /// 200%、1000% 以上间隔变大；来回走经过同样的档位
    @Test func stepsGrowWhenZoomedIn() {
        var up: [Double] = [180], down: [Double] = [2000]
        while up.last! < 400 { up.append(EditorModel.nextZoom(up.last!, up: true)) }
        #expect(up == [180, 190, 200, 250, 300, 350, 400])
        while down.last! > 900 { down.append(EditorModel.nextZoom(down.last!, up: false)) }
        #expect(down == [2000, 1500, 1000, 950, 900])
        #expect(EditorModel.nextZoom(250, up: false) == 200 && EditorModel.nextZoom(200, up: false) == 190)
        #expect(EditorModel.nextZoom(10, up: false) == 5 && EditorModel.nextZoom(5, up: true) == 10)
    }

    /// 三维画板用同一套档位，100% 按它自己的比例算
    @Test func spaceUsesSameSteps() {
        let s = SpaceEditorModel(document: .fresh3D())
        var got: [Int] = []
        s.run(.zoomIn); got.append(Int((s.view.scale / SpaceEditorModel.baseScale * 100).rounded()))
        s.run(.zoomOut); s.run(.zoomOut); got.append(Int((s.view.scale / SpaceEditorModel.baseScale * 100).rounded()))
        #expect(got == [110, 90])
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
