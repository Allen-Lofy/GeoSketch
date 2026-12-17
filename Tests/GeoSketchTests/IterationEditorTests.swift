import AppKit
import Foundation
import Testing
import GeoKernel
@testable import GeoSketch

@MainActor
@Suite struct IterationEditorTests {
    private func screenPoint(_ e: EditorModel, _ name: String) throws -> CGPoint {
        let id = e.id(name)
        let w = try #require(e.geometry[id]?.asPoint)
        return e.viewport.toScreen(w)
    }

    @Test func onlyLastDrawsOnlyLastLevelCopies() throws {
        let script = """
        A = point(0, 0)
        B = point(6, 0)
        C = point(0, 6)
        tri = polygon(A, B, C)
        D = midpoint(A, B) [hidden]
        E = midpoint(B, C) [hidden]
        F = midpoint(C, A) [hidden]
        itAll = iterate([A, B, C] -> [A, D, F], [A, B, C] -> [D, B, E], [A, B, C] -> [F, E, C], depth=3)
        """
        let eAll = try makeEditor(script)
        let itAllID = eAll.id("itAll")
        let allCopies = SketchRenderer.renderableCopies(of: eAll.geometry[itAllID]!)
        // 第 1..3 层共 3 + 9 + 27 = 39 份
        #expect(allCopies.count == 39)

        let eLast = try makeEditor(script.replacingOccurrences(of: "depth=3)", with: "depth=3, onlyLast=true)"))
        let itLastID = eLast.id("itAll")
        let lastCopies = SketchRenderer.renderableCopies(of: eLast.geometry[itLastID]!)
        // onlyLast 只收集第 3 层的 27 份
        #expect(lastCopies.count == 27)
        #expect(lastCopies.allSatisfy { $0.level == 3 })

        // 实际走 SVG 绘制路径验证输出多边形数差异（39 份 vs 27 份，相差正好 12 个三角形）
        func renderSVG(_ e: EditorModel) -> String {
            let r = SketchRenderer(sketch: e.sketch, geometry: e.geometry, viewport: e.viewport)
            let svg = SVGSurface(size: e.viewSize)
            r.draw(in: svg)
            return svg.document()
        }
        let svgAll = renderSVG(eAll)
        let svgLast = renderSVG(eLast)
        let shapesAll = (svgAll.components(separatedBy: "<polygon ").count - 1) + (svgAll.components(separatedBy: "<path ").count - 1)
        let shapesLast = (svgLast.components(separatedBy: "<polygon ").count - 1) + (svgLast.components(separatedBy: "<path ").count - 1)
        #expect(shapesAll - shapesLast == 12)
    }

    @Test func tikzAndCetzExportIncludeIterationCopiesAndWarnCount() throws {
        let e = try makeEditor("""
        A = point(-4, -4)
        B = point(4, -4)
        C = point(4, 4)
        D = point(-4, 4)
        sq0 = polygon(A, B, C, D)
        E = midpoint(A, B)
        F = midpoint(B, C)
        G = midpoint(C, D)
        H = midpoint(D, A)
        sq1 = polygon(E, F, G, H)
        it = iterate([A, B, C, D] -> [E, F, G, H], depth=4)
        """)
        let r = SketchRenderer(sketch: e.sketch, geometry: e.geometry, viewport: e.viewport)
        let rect = try #require(TikZExporter.exportRect(r))
        let tikz = TikZExporter(sketch: e.sketch, geometry: e.geometry, viewport: e.viewport, rect: rect).export()
        #expect(tikz.iterationCopyCount == 4)
        #expect(tikz.code.contains("% it（迭代，4 份）"))
        // 第 4 层外正方形的顶点 (1,1) 和内正方形的顶点 (0,1) 都应出现在 TikZ 代码中
        #expect(tikz.code.contains("(1,1)"))
        #expect(tikz.code.contains("(0,1)"))

        let cetz = CeTZExporter(sketch: e.sketch, geometry: e.geometry, viewport: e.viewport, rect: rect).export()
        #expect(cetz.iterationCopyCount == 4)
        #expect(cetz.code.contains("// it（迭代，4 份）"))
        #expect(cetz.code.contains("(1, 1)"))

        // 谢尔宾斯基深度 5（onlyLast=true，243 份 >= 提示阈值）
        let eBig = try makeEditor("""
        A = point(-4, -3)
        B = point(4, -3)
        C = point(0, 4)
        tri = polygon(A, B, C)
        D = midpoint(A, B) [hidden]
        E = midpoint(B, C) [hidden]
        F = midpoint(C, A) [hidden]
        sierp = iterate([A, B, C] -> [A, D, F], [A, B, C] -> [D, B, E], [A, B, C] -> [F, E, C], depth=5, onlyLast=true)
        """)
        let rBig = SketchRenderer(sketch: eBig.sketch, geometry: eBig.geometry, viewport: eBig.viewport)
        let rectBig = try #require(TikZExporter.exportRect(rBig))
        let tikzBig = TikZExporter(sketch: eBig.sketch, geometry: eBig.geometry, viewport: eBig.viewport, rect: rectBig).export()
        #expect(tikzBig.iterationCopyCount == 243)
        #expect(tikzBig.iterationCopyCount >= IterationSpec.exportWarnCopies)
    }

    @Test func interactiveCreationMultiGroupAndHitTest() throws {
        let e = try makeEditor("""
        A = point(-4, -3)
        B = point(4, -3)
        C = point(0, 4)
        tri = polygon(A, B, C)
        D = midpoint(A, B)
        E = midpoint(B, C)
        F = midpoint(C, A)
        """)
        e.tool = .iterate
        #expect(!e.canAdvanceIteration)

        // ① 依次点原象点 A, B, C
        for name in ["A", "B", "C"] {
            let pt = try screenPoint(e, name)
            e.mouseDown(at: pt, clickCount: 1, shift: false, command: false, panning: false)
            e.mouseUp(at: pt)
        }
        #expect(e.canAdvanceIteration)
        #expect(e.confirmIterationSources())
        #expect(!e.canAdvanceIteration)
        #expect(e.hint.contains("A 的象点是？"))

        // ② 第 1 组：A->A, B->D, C->F
        for name in ["A", "D", "F"] {
            let pt = try screenPoint(e, name)
            e.mouseDown(at: pt, clickCount: 1, shift: false, command: false, panning: false)
            e.mouseUp(at: pt)
        }
        guard case .iteration? = e.activeSheet else { Issue.record("未弹出新建迭代窗口"); return }

        // ③ 点“再加一组对应”配第 2 组：A->D, B->B, C->E
        e.addIterationGroup(depth: "2", onlyLast: true)
        #expect(e.activeSheet == nil)
        #expect(e.hint.contains("第 2 组"))
        for name in ["D", "B", "E"] {
            let pt = try screenPoint(e, name)
            e.mouseDown(at: pt, clickCount: 1, shift: false, command: false, panning: false)
            e.mouseUp(at: pt)
        }
        guard case .iteration? = e.activeSheet else { Issue.record(); return }

        // 完成创建
        e.commitIterationDraft(depth: "2", onlyLast: true)
        let iterObj = try #require(e.sketch.objects.first { $0.kind == .iteration })
        #expect(e.selection == [iterObj.id])
        guard case .iterationCopies(let ig)? = e.geometry[iterObj.id] else { Issue.record(); return }
        #expect(ig.actualDepth == 2)
        // 2 组对应深度 2：第 1 层 2 份、第 2 层 4 份
        #expect(ig.visibleCopies.count == 4)

        // 命中测试：点击副本边上的点（例如第 2 层最左下小三角形上边中点，在 A 和 F 的四分之一处附近）应命中迭代对象
        e.tool = .select
        e.selection = []
        let copyTri = try #require(ig.visibleCopies.first?.items.first { $0.sourceID == e.id("tri") })
        guard case .polygon(let pts) = copyTri.geometry else { Issue.record(); return }
        let edgeMid = e.viewport.toScreen((pts[0] + pts[1]) / 2)
        // 选一个不与原图边重合的副本边（pts[1] 到 pts[2] 是斜边，不在大三角形边上）
        let innerEdgeMid = e.viewport.toScreen((pts[1] + pts[2]) / 2)
        _ = edgeMid
        let hit = e.hitTest(innerEdgeMid)
        #expect(hit == iterObj.id)
    }

    @Test func draftSolveWhileDraggingAndCompleteOnEnd() throws {
        let e = try makeEditor("""
        A = point(-4, -3)
        B = point(4, -3)
        C = point(0, 4)
        tri = polygon(A, B, C)
        D = midpoint(A, B) [hidden]
        E = midpoint(B, C) [hidden]
        F = midpoint(C, A) [hidden]
        sierp = iterate([A, B, C] -> [A, D, F], [A, B, C] -> [D, B, E], [A, B, C] -> [F, E, C], depth=6, onlyLast=false)
        """)
        let itID = e.id("sierp")
        // 初始正常求解：6 层累计 3+9+27+81+243+729 = 1092 份
        guard case .iterationCopies(let full0)? = e.geometry[itID] else { Issue.record(); return }
        #expect(full0.actualDepth == 6 && full0.copies.count == 1092)

        // 模拟拖动原图顶点 A：触发草稿降层（<= 300 份，停在第 4 层 120 份）
        var moved = e.sketch
        moved[e.id("A")]?.definition = .freePoint(x: -3.5, y: -3)
        e.setSketchContinuously(moved)
        guard case .iterationCopies(let draft)? = e.geometry[itID] else { Issue.record(); return }
        #expect(draft.actualDepth == 4 && draft.copies.count == 120)
        #expect(!draft.truncated)

        // 松手补全：回到完整的 6 层 1092 份
        e.endContinuousChange()
        guard case .iterationCopies(let full1)? = e.geometry[itID] else { Issue.record(); return }
        #expect(full1.actualDepth == 6 && full1.copies.count == 1092)
    }
}
