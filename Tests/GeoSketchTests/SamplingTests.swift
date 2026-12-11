import Foundation
import Testing
@testable import GeoSketch
@testable import GeoKernel

/// 函数图像的自适应采样
@MainActor struct SamplingTests {
    private let vp = Viewport(ViewState(center: .zero, scale: 50), size: CGSize(width: 1000, height: 600))

    private func graph(_ e: String) throws -> FunctionGeom {
        var s = Sketch()
        let id = s.add(.function(expr: e, xMin: nil, xMax: nil))
        guard case .function(let f)? = Solver.evaluate(s)[id] else { throw Failure() }
        return f
    }
    private struct Failure: Error {}
    private func onScreen(_ p: CGPoint) -> Bool { p.y >= 0 && p.y <= 600 }

    @Test func jumpsAreNotJoinedByVerticalLines() throws {
        let runs = SketchRenderer.sample(try graph("floor(x)"), vp)
        #expect(runs.count >= 18)   // −10 … 10 每一级一段
        for r in runs { for (a, b) in zip(r, r.dropFirst()) { #expect(abs(a.y - b.y) < 1) } }
    }

    @Test func asymptotesBreakTheCurve() throws {
        let runs = SketchRenderer.sample(try graph("tan(x)"), vp)
        #expect(runs.count >= 6)
        // 画面里的线段不会从上到下穿过整个画面（画面外的线段看不见，不管）
        for r in runs { for (a, b) in zip(r, r.dropFirst()) where onScreen(a) || onScreen(b) { #expect(abs(a.y - b.y) < 600) } }
    }

    @Test func domainBoundaryIsFoundExactly() throws {
        // √x 从 x = 0 开始：第一个点贴着原点（以前每 1.5 个屏幕点取一次，可能晚开始一截）
        let runs = SketchRenderer.sample(try graph("sqrt(x)"), vp)
        let origin = vp.toScreen(.zero)
        let first = runs.first!.first!
        #expect(abs(first.x - origin.x) < 0.01)
        // 起点附近很陡，也要连续
        #expect(abs(first.y - origin.y) < 0.5)
    }

    @Test func steepPartsAreSmooth() throws {
        // x^100 在 x = 1 附近几乎竖直：相邻两点在屏幕上的距离都不大，弧线不会被画成折角
        let runs = SketchRenderer.sample(try graph("x^100"), vp)
        #expect(!runs.isEmpty)
        for r in runs {
            for (a, b) in zip(r, r.dropFirst()) where onScreen(a) || onScreen(b) {
                #expect(hypot(a.x - b.x, a.y - b.y) <= 31)
            }
        }
    }

    @Test func straightLinesUseFewPoints() throws {
        let n = SketchRenderer.sample(try graph("2x+1"), vp).reduce(0) { $0 + $1.count }
        #expect(n <= 260)   // 1000 个屏幕点宽，每 4 个点一个
    }

    @Test func wildOscillationStaysBounded() throws {
        let n = SketchRenderer.sample(try graph("sin(1/x)"), vp).reduce(0) { $0 + $1.count }
        #expect(n < 45_000)
    }

    @Test func curvesFollowTheSameRules() throws {
        var s = Sketch()
        let id = s.add(.parametric(x: "cos(t)", y: "sin(t)", tMin: 0, tMax: 2 * .pi))
        guard case .function(let f)? = Solver.evaluate(s)[id] else { Issue.record(); return }
        let runs = SketchRenderer.sample(f, vp)
        #expect(runs.count == 1)
        let r = runs[0]
        // 单位圆在屏幕上半径 50：每个点都在圆上，首尾相接
        let o = vp.toScreen(.zero)
        for p in r { #expect(abs(hypot(p.x - o.x, p.y - o.y) - 50) < 1e-6) }
        #expect(hypot(r.first!.x - r.last!.x, r.first!.y - r.last!.y) < 1e-6)
    }
}

/// 函数图像的标签：缩小画面时不跑出画面
@MainActor struct FunctionLabelTests {
    @Test func labelsStayPutByDefault() throws {
        SketchRenderer.functionLabelsFollowView = false
        var s = Sketch()
        let id = s.add(.function(expr: "2x", xMin: nil, xMax: nil))
        guard case .function(let f)? = Solver.evaluate(s)[id] else { Issue.record(); return }
        // 缩放、平移时标注在曲线上的位置（世界坐标）不变
        var points: [Vec2] = []
        for (scale, cx) in [(80.0, 0.0), (20, 3), (8, -5)] {
            let vp = Viewport(ViewState(center: Vec2(cx, 0), scale: scale), size: CGSize(width: 1000, height: 600))
            points.append(vp.toWorld(SketchRenderer.labelAnchor(.function(f), vp)!))
        }
        #expect(points.allSatisfy { $0.distance(to: points[0]) < 1e-9 })
        #expect(abs(points[0].y - 2 * points[0].x) < 1e-9)   // 在曲线上
    }

    @Test func steepLineLabelStaysOnScreen() throws {
        SketchRenderer.functionLabelsFollowView = true
        defer { SketchRenderer.functionLabelsFollowView = false }
        var s = Sketch()
        let id = s.add(.function(expr: "2x", xMin: nil, xMax: nil))
        guard case .function(let f)? = Solver.evaluate(s)[id] else { Issue.record(); return }
        for scale in [80.0, 50, 20, 8] {   // 越来越小
            let vp = Viewport(ViewState(center: .zero, scale: scale), size: CGSize(width: 1000, height: 600))
            let p = SketchRenderer.labelAnchor(.function(f), vp)!
            #expect(p.y >= 0 && p.y <= 600, "缩放 \(scale)")
        }
    }
}
