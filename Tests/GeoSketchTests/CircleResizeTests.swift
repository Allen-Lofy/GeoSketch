import Foundation
import Testing
import GeoKernel
@testable import GeoSketch

/// 拖圆周上的方块改半径
@MainActor struct CircleResizeTests {
    private func resize(_ e: EditorModel, _ name: String, to r: Double) {
        e.selection = [e.id(name)]
        guard let h = e.circleHandles().first, let (c, _) = e.geometry[e.id(name)]?.asCircle else { Issue.record("没有把手"); return }
        let q = e.viewport.toScreen(c + Vec2(cos(.pi / 4), sin(.pi / 4)) * r)
        e.mouseDown(at: h.point, clickCount: 1, shift: false, panning: false)
        e.mouseDragged(to: CGPoint(x: (h.point.x + q.x) / 2, y: (h.point.y + q.y) / 2))
        e.mouseDragged(to: q)
        e.mouseUp(at: q)
    }
    private func radius(_ e: EditorModel, _ n: String) -> Double { e.geometry[e.id(n)]?.asCircle?.1 ?? -1 }

    @Test func everyKindOfCircleResizesAboutItsCenter() throws {
        let e = try makeEditor("O = (0, 0)\nc = circleRadius(O, \"2\")")
        resize(e, "c", to: 3.02)
        #expect(abs(radius(e, "c") - 3) < 1e-9)   // 靠近 3 吸上去

        let f = try makeEditor("O = (1, 1)\nA = (3, 1)\nc = circle(O, A)")
        resize(f, "c", to: 4)
        #expect(abs(radius(f, "c") - 4) < 1e-9)
        #expect(f.geometry[f.id("O")]?.asPoint == Vec2(1, 1))
        #expect(f.geometry[f.id("A")]!.asPoint!.distance(to: Vec2(5, 1)) < 1e-9)

        let g = try makeEditor("A = (2, 0)\nB = (0, 2)\nC = (-2, 0)\nc = circle3(A, B, C)")
        resize(g, "c", to: 1)
        #expect(abs(radius(g, "c") - 1) < 1e-9 && g.geometry[g.id("c")]!.asCircle!.0.length < 1e-9)
    }

    @Test func sliderRadiusMovesTheSlider() throws {
        let e = try makeEditor("r = slider(2, 0, 5, 0.5, -8, 6)\nO = (0, 0)\nc = circleRadius(O, \"r\")\nd = circleRadius(O, \"r/2\")")
        resize(e, "c", to: 3.4)
        #expect(abs(radius(e, "c") - 3.5) < 1e-9 && abs(radius(e, "d") - 1.75) < 1e-9)
        // 半径是算出来的：没有把手，拖圆还是平移
        e.selection = [e.id("d")]
        #expect(e.circleHandles().isEmpty)
    }

    @Test func draggingTheCircleItselfStillMovesIt() throws {
        let e = try makeEditor("O = (0, 0)\nc = circleRadius(O, \"2\")")
        e.settings.value.snapGrid = false; e.settings.value.snapAlign = false
        e.mouseDown(at: e.point(2, 0), clickCount: 1, shift: false, panning: false)
        e.mouseDragged(to: e.point(2.5, 1)); e.mouseDragged(to: e.point(3, 1)); e.mouseUp(at: e.point(3, 1))
        #expect(abs(radius(e, "c") - 2) < 1e-9 && e.geometry[e.id("O")]!.asPoint!.distance(to: Vec2(1, 1)) < 0.1)
    }
}

/// 自己排过的“常用”工作区更新后也能看到新工具；在新版里隐藏的不会再冒出来
@MainActor @Test func customizedWorkspacesAdoptNewTools() throws {
    var w = ToolWorkspace.common
    w.tools.removeAll { $0 == "freeTransform" }
    w.sections = Tool.defaultLayout(tools: Set(w.tools))
    var old = WorkspaceState()
    old.overrides[w.id] = w
    var s = try JSONDecoder().decode(WorkspaceState.self, from: JSONEncoder().encode(old))
    #expect(s.knownTools == nil)
    s.sanitize()
    #expect(s[w.id]?.contains(.freeTransform) == true)
    #expect(s[w.id]?.layout.first { $0.name == "变换" }?.tools.contains("freeTransform") == true)
    s.update(w.id) { $0.tools.removeAll { $0 == "freeTransform" } }
    s.sanitize()
    #expect(s[w.id]?.contains(.freeTransform) == false)
}

/// 数列图上的标注
@MainActor struct SequencePlanTests {
    private func plan(_ text: String, scale: Double = 50) throws -> SequencePlan {
        let e = try makeEditor(text)
        if let v = SketchRenderer.fittingView(for: e.sketch, geometry: e.geometry, size: e.viewSize, padding: 44) { e.document.sketch.view = v }
        let o = try #require(e.sketch.objects.first { $0.kind == .sequence })
        guard case .sequence(let q)? = e.geometry[o.id] else { Issue.record("不是数列"); return SequencePlan() }
        return SequencePlan.make(q, object: o, sketch: e.sketch, geometry: e.geometry, viewport: e.viewport)
    }

    @Test func cobwebNamesBothLinesTheTermsAndTheFixedPoint() throws {
        let p = try plan("a = sequence(recursive=\"a_n/2+1\", first=\"0.2\", N=10, style=cobweb)")
        let t = p.texts.map(\.latex)
        #expect(t.contains("y=x") && t.contains { $0.hasPrefix("y=") && $0 != "y=x" })
        #expect(t.contains("a_1") && t.contains("a_2"))
        #expect(t.contains { $0.contains("2,\\,2") } && p.dots.count == 1)
        #expect(p.axes?.xLabel == "a_n" && p.axes?.yLabel == "a_{n+1}")
    }

    @Test func axesComeOnlyWhenTheBoardHasNone() throws {
        #expect(try plan("a = sequence(\"1/n\", N=10)").axes?.xLabel == "n")
        #expect(try plan("ax = axes()\na = sequence(\"1/n\", N=10)").axes == nil)
        let off = try plan("a = sequence(\"1/n\", N=10, notes=false)")
        #expect(off.axes == nil && off.texts.isEmpty)
    }

    @Test func oldFilesStayAsTheyWere() throws {
        let old = #"{"mode":"explicit","expr":"1/n"}"#
        #expect(try JSONDecoder().decode(SequenceSpec.self, from: Data(old.utf8)).showNotes == false)
        #expect(SequenceSpec().showNotes)
    }

    @Test func fixedPointsSkipJumps() {
        #expect(SequencePlan.fixedPoints({ $0 * $0 }, -0.5, 2).count == 2)
        #expect(SequencePlan.fixedPoints({ abs($0 - 1) < 1e-12 ? nil : 1 / ($0 - 1) + $0 }, 0, 2).isEmpty)
    }
}
