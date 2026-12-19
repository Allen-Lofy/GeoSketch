import AppKit
import GeoKernel
import Testing
@testable import GeoSketch

/// 三视图、展开图的界面部分：画成二维图形、工具、删除时恢复原来的立体
@MainActor @Suite struct SpaceFlatFigureTests {
    private func editor(_ script: String) throws -> SpaceEditorModel {
        let e = SpaceEditorModel(document: SketchDocument(sketch: Sketch()))
        e.viewSize = CGSize(width: 1000, height: 800)
        let b = try ConstructionScript.parseSpace(script)
        e.perform("测试") { $0.objects = b.scenes[0].objects }
        return e
    }
    private func segments(_ s: Sketch) -> [(Vec2, Vec2, DashStyle)] {
        let g = Solver.evaluate(s)
        return s.objects.compactMap { o in if case .line(let l)? = g[o.id] { return (l.p, l.q, o.style.dash) }; return nil }
    }

    @Test func boxViewsBecomePlainObjects() throws {
        let e = try editor("c = box(none, 3, 1, 2)")       // 长 3（左右）、宽 1（前后）、高 2
        let v = try #require(e.threeViews(only: []))
        #expect(abs(v.width - 3) < 1e-9 && abs(v.depth - 1) < 1e-9 && abs(v.height - 2) < 1e-9)
        var o = SpaceFlatFigure.Options()
        o.names = false
        let plain = SpaceFlatFigure.sketch(v, o)
        // 三个矩形，各四条边，端点都隐藏
        #expect(segments(plain).count == 12 && segments(plain).allSatisfy { $0.2 == .solid })
        #expect(!plain.objects.contains { $0.kind == .point && !$0.hidden })
        #expect(plain.objects.filter { $0.kind == .point }.count == 12)
        let sum = segments(plain).reduce(0) { $0 + $1.0.distance(to: $1.1) }
        #expect(abs(sum - 2 * (3 + 2 + 1 + 2 + 3 + 1)) < 1e-9)
        o = SpaceFlatFigure.Options(names: true, sizes: true, guides: true)
        let full = SpaceFlatFigure.sketch(v, o)
        let texts = full.objects.compactMap { $0.kind == .text ? $0.label.text : nil }
        #expect(texts.filter { $0.contains("视图") }.count == 3 && Set(["3", "1", "2"]).isSubset(of: Set(texts)))
        // 能存成文件再读回来
        let back = try JSONDecoder().decode(Sketch.self, from: JSONEncoder().encode(full))
        #expect(back == full)
    }

    /// 根式尺寸写成斜线分式
    @Test func rootDimensions() throws {
        let e = try editor("c = prism3(none, 3, 1.2, 2)")
        let s = SpaceFlatFigure.sketch(try #require(e.threeViews(only: [])), .init(names: false, sizes: true, guides: false))
        let texts = s.objects.compactMap { $0.kind == .text ? $0.label.text : nil }
        #expect(Set(texts) == ["6\\sqrt{3}/5", "2", "1.8"])
    }

    @Test func cylinderTopViewIsACircle() throws {
        let e = try editor("c = cylinder3(none, 1, 2)")
        let s = SpaceFlatFigure.sketch(try #require(e.threeViews(only: [])), .init())
        let g = Solver.evaluate(s)
        let r = s.objects.compactMap { o -> Double? in if case .circle(_, let r)? = g[o.id] { return r }; return nil }
        #expect(r.count == 1 && abs(r[0] - 1) < 1e-9)
    }

    @Test func threeViewsToolOpensTheSheet() throws {
        let empty = try editor("A = point3(0, 0, 0)")
        empty.tool = .threeViews
        #expect(empty.activeSheet == nil && empty.tool == .select && empty.status.message?.contains("没有立体") == true)
        let e = try editor("c = cube(none, 2)\nd = cube(none, 1, oy=3)")
        e.selection = [e.scene.objects[1].id]
        e.tool = .threeViews
        #expect(e.activeSheet?.id == "threeViews")
        let one = try #require(e.threeViews(only: e.threeViewSolids))
        #expect(abs(one.width - 1) < 1e-9)
    }

    @Test func netToolHidesAndRestoresTheSolid() throws {
        let e = try editor("c = cube(none, 2)\ns = sphere3(none, 1, oy=4)")
        let cube = e.scene.objects[0].id
        #expect(e.makeNet(e.scene.objects[1].id, playing: false) == nil && e.status.message?.contains("球面不能展开") == true)
        let net = try #require(e.makeNet(cube, playing: false))
        #expect(e.object(cube)?.hidden == true && e.selectedNet == net && e.netAmount(net) == 1)
        #expect(e.netPatterns(net).count == 11)
        e.setNet(net, pattern: 3)
        e.setNet(net, amount: 0.25)
        #expect(e.netPattern(net) == 3 && abs(e.netAmount(net) - 0.25) < 1e-9)
        #expect(e.makeNet(cube, playing: false) == net)           // 不重复作
        // 展开时坐标轴不伸缩；立体藏起来了，三视图照样画它
        let before = e.plan.axes
        e.setNet(net, amount: 1)
        #expect(e.plan.axes == before)
        e.setHidden(e.scene.objects[1].id, true)
        e.selection = []
        #expect(abs((e.threeViews(only: [])?.width ?? 0) - 2) < 1e-9)
        // 平面展开图：14 条边（7 条折痕有 5 条），面积是 24
        guard case .net(let n)? = e.geometry[net] else { Issue.record("没有展开图"); return }
        let flat = segments(SpaceFlatFigure.sketch(n))
        #expect(flat.filter { $0.2 == .dashed }.count == 5)
        #expect(abs(flat.filter { $0.2 == .solid }.reduce(0) { $0 + $1.0.distance(to: $1.1) } - 28) < 1e-6)   // 14 条棱长 2 的外轮廓
        e.selection = [net]
        e.deleteSelection()
        #expect(e.object(cube)?.hidden == false && e.object(net) == nil)
    }
}
