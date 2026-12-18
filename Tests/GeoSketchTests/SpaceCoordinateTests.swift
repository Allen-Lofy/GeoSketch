import AppKit
import GeoKernel
import Testing
@testable import GeoSketch

/// 建系、坐标、数量积、法向量
@MainActor @Suite struct SpaceCoordinateTests {
    private func cube() throws -> (SpaceEditorModel, [Vec3]) {
        let e = SpaceEditorModel(document: SketchDocument())
        e.viewSize = CGSize(width: 1000, height: 800)
        let id = e.insertSolid(kind: .cuboid, width: 2, depth: 2, height: 2, at: .zero)
        guard case .solid(let m)? = e.geometry[id] else { throw ExprError("没有立体") }
        e.selection = []
        return (e, m.vertices)
    }
    private func click(_ e: SpaceEditorModel, _ q: Vec3) {
        let p = e.view.project(q, in: e.viewSize).point
        e.mouseDown(at: p, shift: false, command: false)
        e.mouseUp(at: p)
    }
    private func frame(_ e: SpaceEditorModel) throws -> SpaceFrame {
        let o = try #require(e.scene.objects.last { $0.definition.kind == .axes })
        guard case .frame(let f)? = e.geometry[o.id] else { throw ExprError("坐标系未定义") }
        return f
    }

    @Test func clickingAVertexTwiceUsesItsEdges() throws {
        let (e, v) = try cube()
        e.tool = .frame
        click(e, v[0]); click(e, v[0])
        let f = try frame(e)
        #expect(f.origin.distance(to: v[0]) < 1e-9 && f.isRightHanded && f.ez.z > 0.999)
        // 课本的取法：AB、AD、AA₁ 为 x、y、z 轴，C₁ 是 (2, 2, 2)
        #expect(f.coordinates(of: v[1]).distance(to: Vec3(2, 0, 0)) < 1e-9)
        #expect(f.coordinates(of: v[6]).distance(to: Vec3(2, 2, 2)) < 1e-9)
        #expect(!e.scene.axes.showAxes)
        #expect(e.pending.isEmpty && e.draft.isEmpty)
    }

    @Test func threeClicksAndARefusal() throws {
        let (e, v) = try cube()
        e.tool = .frame
        click(e, v[0]); click(e, v[1])
        click(e, v[2])                     // ∠BAC 是 45°，不能作轴
        #expect(!e.scene.objects.contains { $0.definition.kind == .axes } && e.pending.count == 2)
        #expect(e.status.message?.contains("不垂直") == true)
        click(e, v[3])
        #expect(try frame(e).coordinates(of: v[6]).distance(to: Vec3(2, 2, 2)) < 1e-9)
    }

    @Test func rowsForPointsVectorsAndPlanes() throws {
        let e = SpaceEditorModel(document: SketchDocument(sketch: Sketch()))
        let b = try ConstructionScript.parseSpace("""
        A = point3(0, 0, 0)
        B = point3(2, 0, 0)
        D = point3(0, 2, 0)
        E = point3(0, 0, 2)
        F = frame3(A, B, D, E)
        u = vector3(A, B)
        v = vector3(D, E)
        w = vector3(B, E)
        p = polygon3(B, D, E)
        q = polygon3(A, B, D)
        """)
        e.updateScene { $0.objects = b.scenes[0].objects }
        func pick(_ n: String...) -> String {
            e.selection = Set(n.map { x in e.scene.objects.first { $0.name == x }!.id })
            return e.coordinateRows().map { $0.title + ($0.latex ?? $0.text) }.joined(separator: "\n")
        }
        #expect(pick("B").contains("B(2,\\,0,\\,0)"))
        #expect(pick("u", "v").contains("=0") && pick("u", "v").contains("垂直"))
        #expect(pick("v", "w").contains("=4") && pick("v", "w").contains("\\frac{1}{2}") && pick("v", "w").contains("60^\\circ"))
        let n = pick("p")
        #expect(n.contains("\\vec{n}=(1,\\,1,\\,1)") && n.contains("matrix") && n.contains("\\overrightarrow{BD}"))
        #expect(pick("u", "p").contains("\\frac{\\sqrt{3}}{3}"))     // 线面角的正弦
        #expect(pick("p", "q").contains("54.74"))
        #expect(pick("F").contains("E(0,\\,0,\\,2)"))
        // 标坐标、再改回来
        e.setShowsCoordinates(true)
        #expect(e.showsCoordinates)
        let label = e.scene.objects.first { $0.name == "E" }!.label.text!
        #expect(DynamicText.substitute(label, context: e.evalContext) == "E(0,0,2)")
        e.setShowsCoordinates(false)
        #expect(!e.showsCoordinates && e.scene.objects.first { $0.name == "E" }!.label.text == nil)
    }

    @Test func normalVectorFromAFaceOrAPoint() throws {
        let (e, v) = try cube()
        e.tool = .normalVector
        // 上底面中间
        click(e, (v[4] + v[6]) * 0.5)
        let o = try #require(e.scene.objects.last)
        guard case .normalVector(_, nil) = o.definition, case .line(_, let d, .vector)? = e.geometry[o.id] else { Issue.record("没有法向量"); return }
        #expect(d.distance(to: Vec3(0, 0, 1)) < 1e-9 && o.label.text == "\\vec{n}" && o.name == "n")
        e.tool = .select
        e.tool = .normalVector
        click(e, v[4]); click(e, (v[4] + v[6]) * 0.5)
        guard case .normalVector(_, .some) = e.scene.objects.last?.definition else { Issue.record("起点没有用上"); return }
    }
}
