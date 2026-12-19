import AppKit
import Testing
import GeoKernel
@testable import GeoSketch

/// 适应画面（⌘0）：像 Photoshop 一样，图形连标注正好放满
@MainActor struct ZoomFitTests {
    /// 按过之后，这些点都在画面里，而且图形撑满了宽或高的大半
    private func fit(_ script: String, sees pts: [Vec2]) throws -> EditorModel {
        let e = try makeEditor(script)
        e.zoom(toPercent: 900); e.pan(byScreen: CGSize(width: 5000, height: 3000))
        e.run(.zoomFit)
        let r = pts.map { e.viewport.toScreen($0) }
        #expect(r.allSatisfy { e.viewport.bounds.contains($0) }, "\(script)")
        let once = e.sketch.view
        e.run(.zoomFit)      // 再按一次不动
        #expect(abs(e.sketch.view.scale / once.scale - 1) < 1e-6 && e.sketch.view.center.distance(to: once.center) * once.scale < 1)
        return e
    }

    @Test func smallAndBigFiguresFillTheCanvas() throws {
        for k in [0.2, 1, 80.0] {
            let e = try fit("A = (0, 0)\nB = (\(4 * k), 0)\nC = (\(k), \(3 * k))\nt = polygon(A, B, C)", sees: [.zero, Vec2(4 * k, 0), Vec2(k, 3 * k)])
            let a = e.viewport.toScreen(.zero), b = e.viewport.toScreen(Vec2(4 * k, 3 * k))
            #expect(max((b.x - a.x) / 1000, (b.y - a.y) / 800) > 0.75)
            for n in ["A", "B", "C"] {
                let r = try #require(SketchRenderer.labelRect(e.sketch[e.id(n)]!, geometry: e.geometry, viewport: e.viewport, context: e.evalContext, layout: e.labelLayout))
                #expect(e.viewport.bounds.contains(r), "\(n) 的标注出了画面")
            }
        }
    }

    @Test func endlessCurvesShowTheirKeyPoints() throws {
        _ = try fit(#"f = function("x^2-2x-15")"#, sees: [Vec2(-3, 0), Vec2(5, 0), Vec2(1, -16)])
        let s = try fit(#"f = function("sin(x)")"#, sees: [Vec2(-.pi, 0), Vec2(.pi, 0), Vec2(.pi / 2, 1)])
        #expect(s.zoomPercent > 60)                                   // 没有为了无数个零点缩得很小
        _ = try fit(#"f = function("1/x")"#, sees: [Vec2(1, 1), Vec2(-1, -1)])
        _ = try fit(#"k = implicit("x^2+y^2=4")"#, sees: [Vec2(2, 0), Vec2(-2, 0), Vec2(0, 2)])
        _ = try fit(#"k = conic(parabola, "1", "0", "0", "0")"#, sees: [.zero, Vec2(0.5, 1)])
        _ = try fit("A = (0, 0)\nB = (1, 0)\nl = line(A, B)", sees: [.zero, Vec2(1, 0)])
    }

    @Test func onePointOrNothingStaysAtFullSize() throws {
        let e = try fit("A = (30, 20)", sees: [Vec2(30, 20)])
        #expect(abs(e.zoomPercent - 100) < 1e-9)
        let blank = try makeEditor("")
        blank.zoom(toPercent: 700); blank.run(.zoomFit)
        #expect(blank.sketch.view == ViewState())
        // 有坐标系时原点也在画面里
        _ = try fit("ax = axes()\nA = (6, 4)", sees: [.zero, Vec2(6, 4)])
    }

    @Test func spaceKeepsTheAngle() throws {
        let e = SpaceEditorModel(document: SketchDocument(sketch: Sketch()))
        e.viewSize = CGSize(width: 1000, height: 800)
        let b = try ConstructionScript.parseSpace("A = point3(0, 0, 0)\nc = cube(A, 2)")
        e.perform("测试") { $0.objects = b.scenes[0].objects }
        e.rotate(dx: 40, dy: 12); e.zoom(by: 0.1)
        let v = e.view
        e.run(.zoomFit)
        #expect(e.view.yaw == v.yaw && e.view.pitch == v.pitch && e.view.scale > 3 * v.scale)
        let r = try #require(SpaceExportCore.contentRect(SpacePlan.build(e.scene, e.geometry, e.view, e.viewSize), size: e.viewSize))
        #expect(r.minX > -2 && r.minY > -2 && r.maxX < 1002 && r.maxY < 802)
        #expect(max(r.width / 1000, r.height / 800) > 0.97)
    }
}
