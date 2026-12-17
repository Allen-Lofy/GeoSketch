import Foundation
import Testing
import GeoKernel
@testable import GeoSketch

/// 分段函数绘制采样、TikZ / CeTZ 导出、MathJax 排版与编辑交互测试
@MainActor struct PiecewiseEditorTests {
    @Test func samplingBreaksBetweenPieces() throws {
        let vp = Viewport(ViewState(center: .zero, scale: 50), size: CGSize(width: 800, height: 600))
        var s = Sketch()
        let id = s.add(.piecewise(PiecewiseSpec(pieces: PiecewiseSpec.defaultPieces)), name: "f")
        guard case .function(let f)? = Solver.evaluate(s)[id] else { Issue.record(); return }
        let runs = SketchRenderer.sample(f, vp)
        // 两段应严格断开，不会在 x=0 处把 (0,0) 和 (0,1) 连成竖线
        #expect(runs.count == 2)
        let leftEnd = vp.toWorld(runs[0].last!)
        let rightStart = vp.toWorld(runs[1].first!)
        #expect(abs(leftEnd.x - 0) < 1e-4 && abs(leftEnd.y - 0) < 1e-3)
        #expect(abs(rightStart.x - 0) < 1e-4 && abs(rightStart.y - 1) < 1e-3)
    }

    @Test func tikzAndCetzExportPiecesAndEndpoints() throws {
        let script = """
            ax = axes()
            f = piecewise("x^2", "", "0", "()", "2x+1", "0", "", "[)") [label="f(x)=\\begin{cases} x^2, & x<0 \\\\ 2x+1, & x\\ge 0 \\end{cases}"]
            """
        let e = try makeEditor(script)
        let r = SketchRenderer(sketch: e.sketch, geometry: e.geometry, viewport: e.viewport)
        let rect = try #require(TikZExporter.exportRect(r))

        let tikz = TikZExporter(sketch: e.sketch, geometry: e.geometry, viewport: e.viewport, rect: rect).export()
        // 两段各自生成 \draw[..., domain=..., samples=...] plot (\x, {...});
        let plotCount = tikz.code.components(separatedBy: "plot (\\x,").count - 1
        #expect(plotCount == 2)
        #expect(tikz.code.contains("domain="))
        #expect(tikz.code.contains("samples="))
        // 实心端点 \fill 与空心端点 \draw[fill=white
        #expect(tikz.code.contains("\\fill[") && tikz.code.contains("(0,1) circle[radius="))
        #expect(tikz.code.contains("\\draw[fill=white") && tikz.code.contains("(0,0) circle[radius="))
        #expect(tikz.preamble.contains("\\usepackage{amsmath}"))

        let cetz = CeTZExporter(sketch: e.sketch, geometry: e.geometry, viewport: e.viewport, rect: rect).export()
        #expect(cetz.code.contains("circle((0, 1), radius:"))
        #expect(cetz.code.contains("circle((0, 0), radius:") && cetz.code.contains("fill: white"))
        #expect(cetz.unknownCommands.isEmpty)
    }

    @Test func periodicRangeSamplingAndExport() throws {
        let e = try makeEditor(#"f = piecewise("x", "-8", "8", "()", period=(-1,1], range=[-1,2])"#)
        let r = SketchRenderer(sketch: e.sketch, geometry: e.geometry, viewport: e.viewport)
        guard case .function(let f)? = e.geometry[e.id("f")] else { Issue.record(); return }
        let runs = SketchRenderer.sample(f, e.viewport)
        #expect(runs.count == 2)
        #expect(runs.joined().allSatisfy { (-1.000001...2.000001).contains(e.viewport.toWorld($0).x) })
        let rect = try #require(TikZExporter.exportRect(r))
        let tikz = TikZExporter(sketch: e.sketch, geometry: e.geometry, viewport: e.viewport, rect: rect).export().code
        #expect(tikz.contains("domain=-1:1") && tikz.contains("domain=1:2"))
        #expect(tikz.contains("(-1,1) circle[radius=") && tikz.contains("(2,0) circle[radius="))
        #expect(tikz.contains("(1,-1) circle[radius=") && tikz.contains("(1,1) circle[radius="))
        let cetz = CeTZExporter(sketch: e.sketch, geometry: e.geometry, viewport: e.viewport, rect: rect).export().code
        #expect(cetz.contains("circle((-1, 1), radius:") && cetz.contains("circle((2, 0), radius:"))
        #expect(cetz.contains("circle((1, -1), radius:") && cetz.contains("circle((1, 1), radius:"))
    }

    @Test func mathJaxRendersCasesAndPeriodicLabel() throws {
        guard let engine = MathJaxEngine.shared else { return }
        let plain = PiecewiseSpec(pieces: PiecewiseSpec.defaultPieces).previewLatex()
        let periodic = PiecewiseSpec(
            pieces: [PiecewisePiece(expr: "x^2", lo: "0", hi: "2", loClosed: true, hiClosed: false)],
            period: "2"
        ).previewLatex()

        switch engine.formula(plain, display: false) {
        case .success(let f): #expect(f.width > 0 && !f.parts.isEmpty)
        case .failure(let err): Issue.record("MathJax 排版 cases 失败：\(err)")
        }

        // 检查中英分段器不会把 \begin{gathered}...\end{gathered} 拆断，且 MathJax 正常渲染
        let segs = LatexRenderer.segments(periodic)
        #expect(segs.count == 1)
        if case .math(let tex) = segs[0] {
            switch engine.formula(tex, display: false) {
            case .success(let f): #expect(f.width > 0 && !f.parts.isEmpty)
            case .failure(let err): Issue.record("MathJax 排版周期分段失败：\(err)")
            }
        } else {
            Issue.record("预期整个周期公式保持单个 math 片段")
        }
    }

    @Test func doubleClickPiecewiseOpensCurveInput() throws {
        let e = try makeEditor(#"f = piecewise("x^2", "", "0", "()", "2x+1", "0", "", "[)")"#)
        let fid = e.id("f")
        // 点击曲线第二段上的点 (1, 3) 两次打开编辑面板
        let p = e.point(1, 3)
        e.mouseDown(at: p, clickCount: 1, shift: false, panning: false)
        e.mouseUp(at: p)
        e.mouseDown(at: p, clickCount: 2, shift: false, panning: false)
        #expect(e.curveInput?.editing == fid)
        #expect(e.editRequest == nil)
    }
}
