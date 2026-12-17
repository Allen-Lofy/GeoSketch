import AppKit
import Foundation
import Testing
import GeoKernel
@testable import GeoSketch

@MainActor
@Suite struct SequenceEditorTests {
    @Test func hitTestSelectsWholeSequence() throws {
        let e = try makeEditor("""
        a = sequence("1/n", N=10, style=points)
        """)
        let id = e.id("a")
        // 点击第 4 项 (4, 0.25) 应命中整个数列对象
        let p4 = e.viewport.toScreen(Vec2(4, 0.25))
        #expect(e.hitTest(p4) == id)
        // 点击第 1 项 (1, 1) 也命中同一个对象
        let p1 = e.viewport.toScreen(Vec2(1, 1))
        #expect(e.hitTest(p1) == id)
    }

    @Test func sliderAnimationUpdatesTermCount() throws {
        let e = try makeEditor("""
        k = slider(2, 1, 10, 1, -4, 3) [animDir=forward, animSpeed=2]
        a = sequence("1/n", N=k, style=points)
        """)
        let kID = e.id("k")
        let aID = e.id("a")
        guard case .sequence(let seq0)? = e.geometry[aID] else {
            Issue.record("初始数列求解失败")
            return
        }
        #expect(seq0.terms.count == 2)

        // 启动滑块动画并推进若干帧，使 k 从 2 增长超过 5
        e.toggleAnimation(kID)
        for _ in 0..<25 {
            e.recordingStep(dt: 1.0 / 30)
        }
        e.stopAllAnimations()

        guard case .sequence(let seq1)? = e.geometry[aID] else {
            Issue.record("动画后数列求解失败")
            return
        }
        #expect(seq1.terms.count > 2)
        #expect(seq1 != seq0)
    }

    @Test func tikzExportSmallPointwiseAndLargeForeach() throws {
        // 1. 少量项（≤ 50）：逐点写出，不使用 \foreach
        let eSmall = try makeEditor("""
        a = sequence("1/n", N=5, style=points, sums=true, limit="0", eps="0.3")
        """)
        let rSmall = SketchRenderer(sketch: eSmall.sketch, geometry: eSmall.geometry, viewport: eSmall.viewport)
        let rectSmall = try #require(TikZExporter.exportRect(rSmall))
        let tikzSmall = TikZExporter(sketch: eSmall.sketch, geometry: eSmall.geometry, viewport: eSmall.viewport, rect: rectSmall).export()
        #expect(!tikzSmall.code.contains("\\foreach"))
        #expect(tikzSmall.code.contains("(1,1)"))
        #expect(tikzSmall.code.contains("(2,0.5)"))
        #expect(tikzSmall.code.contains("N_0=4")) // 1/4 = 0.25 < 0.3
        #expect(tikzSmall.longSequenceTerms == 0)

        // 2. 多项通项（> 50）：使用 \foreach 配合通项公式
        let eLarge = try makeEditor("""
        a = sequence("1/n", N=80, style=points)
        """)
        let rLarge = SketchRenderer(sketch: eLarge.sketch, geometry: eLarge.geometry, viewport: eLarge.viewport)
        let rectLarge = try #require(TikZExporter.exportRect(rLarge))
        let tikzLarge = TikZExporter(sketch: eLarge.sketch, geometry: eLarge.geometry, viewport: eLarge.viewport, rect: rectLarge).export()
        #expect(tikzLarge.code.contains("\\foreach \\n in {1,...,80}"))
        #expect(tikzLarge.code.contains("(1/\\n)"))
        #expect(tikzLarge.longSequenceTerms == 0)

        // 3. 多项递推（> 50）：逐点导出并给出提示
        let eRec = try makeEditor("""
        b = sequence(recursive="a/2+1", first="1", N=60, style=points)
        """)
        let rRec = SketchRenderer(sketch: eRec.sketch, geometry: eRec.geometry, viewport: eRec.viewport)
        let rectRec = try #require(TikZExporter.exportRect(rRec))
        let tikzRec = TikZExporter(sketch: eRec.sketch, geometry: eRec.geometry, viewport: eRec.viewport, rect: rectRec).export()
        #expect(tikzRec.code.contains("提示"))
        #expect(tikzRec.longSequenceTerms == 60)

        // 4. CeTZ 与 SVG 导出均可正常生成内容
        let cetz = CeTZExporter(sketch: eSmall.sketch, geometry: eSmall.geometry, viewport: eSmall.viewport, rect: rectSmall).export()
        #expect(cetz.code.contains("circle((1, 1)"))
        let svg = SVGSurface(size: eSmall.viewSize)
        rSmall.draw(in: svg)
        #expect(svg.document().contains("<path"))
    }

    @Test func higherOrderRecursiveInEditor() throws {
        let e = try makeEditor("""
        f = sequence(recursive="a_n+a_{n-1}", first="1, 1", N=10, style=polyline)
        b = sequence(recursive="b_n/2+1", first="1", N=5, style=cobweb)
        """)
        let fID = e.id("f")
        let bID = e.id("b")
        guard case .sequence(let fib)? = e.geometry[fID],
              case .sequence(let recB)? = e.geometry[bID] else {
            Issue.record("编辑器中递推数列求解失败")
            return
        }
        #expect(fib.terms.map(\.value) == [1, 1, 2, 3, 5, 8, 13, 21, 34, 55])
        #expect(recB.cobwebFunc != nil)
        #expect(recB.terms.map(\.value) == [1, 1.5, 1.75, 1.875, 1.9375])
    }
}
