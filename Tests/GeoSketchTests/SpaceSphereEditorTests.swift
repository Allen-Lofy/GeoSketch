import AppKit
import GeoKernel
import Testing
@testable import GeoSketch

/// 外接球、内切球、补形的工具和属性栏
@MainActor @Suite struct SpaceSphereEditorTests {
    private func editor(_ script: String) throws -> SpaceEditorModel {
        let e = SpaceEditorModel(document: SketchDocument(sketch: Sketch()))
        e.viewSize = CGSize(width: 1000, height: 800)
        let b = try ConstructionScript.parseSpace(script)
        e.perform("测试") { $0.objects = b.scenes[0].objects; $0.axes.showAxes = false }
        return e
    }
    private func click(_ e: SpaceEditorModel, _ q: Vec3) {
        let p = e.view.project(q, in: e.viewSize).point
        e.mouseMoved(to: p)
        e.mouseDown(at: p, shift: false, command: false)
        e.mouseUp(at: p)
    }
    private static let corner = """
    P = point3(0, 0, 0)
    A = point3(1, 0, 0)
    B = point3(0, 2, 0)
    C = point3(0, 0, 3)
    g = polygon3(A, B, C) [fill=0, width=0]
    c = pyramidFrom(g, P)
    """
    private func latex(_ e: SpaceEditorModel) -> String { e.sphereRows().map { $0.latex ?? $0.text }.joined(separator: "\n") }

    @Test func clickingASolidMakesSphereAndCenter() throws {
        let e = try editor("c = cube(none, 2)")
        e.tool = .circumsphere
        click(e, Vec3(1, 0.3, 1.2))       // 前面的面上
        let s = try #require(e.scene.objects.first { if case .circumsphere = $0.definition { return true }; return false })
        #expect(e.selection == [s.id])
        #expect(e.scene.objects.map(\.name).contains("O"))
        #expect(latex(e).contains("2R=\\sqrt{2^2+2^2+2^2}=2\\sqrt{3}") && latex(e).contains("=12\\pi"))
        #expect(e.status.message?.contains("R = √3") == true)
        // 再点一次不重复作；一步撤销
        let n = e.scene.objects.count
        click(e, Vec3(1, 0.3, 1.2))
        #expect(e.scene.objects.count == n && e.selection == [s.id])
        e.tool = .insphere
        click(e, Vec3(1, 0.3, 1.2))
        #expect(latex(e).contains("=1") && latex(e).contains("4\\pi r^2=4\\pi"))
        // 同心，不再叠一个 O
        #expect(e.scene.objects.filter { !$0.hidden && $0.definition.kind == .point }.count == 1)
    }

    @Test func fourPointsAndCoplanarRefusal() throws {
        let e = try editor("A = point3(1,0,0)\nB = point3(0,2,0)\nC = point3(0,0,3)\nP = point3(0,0,0)\nQ = point3(1,2,0)")
        let v = [Vec3(0, 0, 0), Vec3(1, 0, 0), Vec3(0, 2, 0)]
        e.tool = .circumsphere
        v.forEach { click(e, $0) }
        click(e, Vec3(1, 2, 0))
        #expect(e.status.message == "四个点在同一个平面上，连不成三棱锥" && e.pending.count == 3)
        click(e, Vec3(0, 0, 3))
        #expect(e.pending.isEmpty && latex(e).contains("\\sqrt{14}"))
        // 拖动一个点，跟着变；变成共面就说明原因
        let c = try #require(e.scene.objects.first { $0.name == "C" })
        e.edit([c.id], action: "移动") { $0.definition = .point(x: "1", y: "1", z: "0") }
        #expect(latex(e).contains("现在画不出来"))
    }

    @Test func completionAndReasons() throws {
        let e = try editor(Self.corner)
        let body = try #require(e.scene.objects.last)
        e.tool = .completion
        #expect(e.makeSphere([body.id]))
        #expect(latex(e).contains("两两垂直") && latex(e).contains("\\sqrt{14}"))
        e.tool = .insphere
        #expect(e.makeSphere([body.id]))
        let box = try editor("c = box(none, 1, 2, 3)\nd = cylinder3(none, 1, 3, oy=5)\ns = sphere3(none, 1, oy=-5)")
        for (name, tool, want) in [("c", SpaceTool.insphere, "只有正方体"), ("d", .insphere, "圆柱的高等于底面直径"), ("s", .circumsphere, "本身就是球"), ("c", .completion, "补不成")] {
            let o = try #require(box.scene.objects.first { $0.name == name }), n = box.scene.objects.count
            box.tool = tool
            #expect(!box.makeSphere([o.id]))
            #expect(box.status.message?.contains(want) == true && box.scene.objects.count == n)
        }
    }

    /// 球罩着图形也不挡手：里面的面、棱照样点得到，点球的轮廓才选中球
    @Test func sphereDoesNotBlockClicks() throws {
        let e = try editor("c = cube(none, 2)")
        let cube = e.scene.objects[0].id
        e.tool = .circumsphere
        #expect(e.makeSphere([cube]))
        let sphere = try #require(e.selection.first)
        e.tool = .select
        #expect(e.hitTest(e.view.project(Vec3(1, 0.3, 1.2), in: e.viewSize).point) == cube)
        // 轮廓最低的一点，离正方体远
        let low = try #require(e.plan.lines.filter { $0.id == sphere && $0.source == .contour }.flatMap(\.segments).min { $0.a.y < $1.a.y })
        #expect(e.hitTest(low.a) == sphere)
    }

    @Test func drawingRadii() throws {
        let e = try editor(Self.corner)
        let body = try #require(e.scene.objects.last)
        for (tool, label) in [(SpaceTool.circumsphere, "R"), (.insphere, "r")] {
            e.tool = tool
            #expect(e.makeSphere([body.id]))
            let sphere = try #require(e.selection.first)
            guard case .solid(let m)? = e.geometry[sphere], let ball = m.ball else { Issue.record("没有球"); return }
            #expect(e.canDrawRadius)
            e.drawRadius()
            #expect(!e.canDrawRadius)
            let s = try #require(e.scene.objects.last { $0.label.text == label })
            guard case .line(let p, let d, .segment)? = e.geometry[s.id] else { Issue.record("没有半径"); return }
            #expect(p.distance(to: ball.center) < 1e-9 && abs(d.length - ball.radius) < 1e-9)
        }
        #expect(Set(e.scene.objects.map(\.name)).count == e.scene.objects.count)
    }

    @Test func previewOnHover() throws {
        let e = try editor("c = cube(none, 2)")
        e.tool = .circumsphere
        e.mouseMoved(to: e.view.project(Vec3(1, 0.3, 1.2), in: e.viewSize).point)
        guard case .solid(let m)? = e.preview.first else { Issue.record("没有预览"); return }
        #expect(m.ball != nil)
    }

    @Test func exportsToTikZ() throws {
        let e = try editor(Self.corner)
        e.tool = .circumsphere
        #expect(e.makeSphere([try #require(e.scene.objects.last).id]))
        let t = try #require(SpaceExportCore.tikz(e))
        // 球只有轮廓和赤道，不该有上千个面片
        #expect(t.components(separatedBy: "\\fill[").count < 20)
        #expect(t.contains("(O)"))
    }
}
