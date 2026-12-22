import Foundation
import Testing
import GeoKernel
@testable import GeoSketch

@Suite @MainActor struct PlaneMapEditorTests {
    private func editor(_ script: String) throws -> EditorModel {
        let d = SketchDocument()
        d.sketch.objects = try ConstructionScript.parse(script)
        let e = EditorModel(document: d)
        e.viewSize = CGSize(width: 800, height: 600)
        return e
    }
    private func id(_ e: EditorModel, _ n: String) -> UUID { e.sketch.objects.first { $0.name == n }!.id }

    @Test func invertTool() throws {
        let e = try editor("O = point(0, 0)\nR = point(2, 0)\nw = circle(O, R)\nA = point(3, 1)\nB = point(3, -1)\ns = segment(A, B)")
        e.selection = [id(e, "s")]
        e.tool = .invert
        #expect(e.transformSources.count == 1)
        e.toolClick(at: e.viewport.toScreen(Vec2(0, 2)))
        let made = e.sketch.objects.last!
        #expect(made.kind == .arc, "\(made.definition)")
        #expect(e.selection == [made.id])
        #expect(Set(e.sketch.objects.map(\.name)).count == e.sketch.objects.count)
    }

    @Test func matrixToolAndEditing() throws {
        let e = try editor("O = point(0, 0)\nR = point(2, 0)\nw = circle(O, R)\nk = slider(1, 0, 3)")
        e.selection = [id(e, "w")]
        e.tool = .matrix
        guard case .matrix(let src)? = e.activeSheet else { Issue.record("没有打开面板"); return }
        #expect(e.matrixProblem(MatrixSpec("1", "2", "2", "4")) != nil)
        #expect(e.matrixProblem(MatrixSpec("1", "zz", "2", "4")) != nil)
        #expect(e.matrixProblem(MatrixSpec("1", "k", "0", "1")) == nil)
        e.commitMatrix(MatrixSpec("1", "k", "0", "1"), sources: src)
        let made = e.sketch.objects.last!
        #expect(made.kind == .conic && e.tool == .select)
        e.editMatrix(made.id, MatrixSpec("3", "0", "0", "1"))
        guard case .conic(let c)? = e.geometry[made.id] else { Issue.record("没有像"); return }
        #expect(abs(c.a - 6) < 1e-9 && abs(c.b - 2) < 1e-9)
        for p in MatrixSpec.presets { #expect(e.matrixProblem(p.spec) == nil) }
    }
}
