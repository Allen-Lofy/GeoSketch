import AppKit
import Testing
import GeoKernel
@testable import GeoSketch

/// 三维模板：存、放进场景、放进二维画板、编辑
@MainActor
@Suite struct SpaceTemplates {
    private func board(_ script: String = "", size: CGSize = CGSize(width: 800, height: 600)) throws -> SpaceEditorModel {
        let e = SpaceEditorModel(document: SketchDocument.fresh3D())
        e.viewSize = size
        if !script.isEmpty { #expect(e.paste(script)) }
        e.selection = []
        return e
    }
    private let script = """
    A = point3(0, 0, 0)
    c = cube(A, 2)
    t = slider(1, 0, 2, 0.1, 20, 30)
    P = point3(0, 0, "t")
    B = point3(3, 1, 0)
    """

    @Test func savesSelectionWithParentsAndSurvivesTheLibrary() throws {
        let e = try board(script)
        let id = { (n: String) in e.scene.objects.first { $0.name == n }!.id }
        e.updateScene { $0.motion = [SpaceTrack(target: id("t"), seconds: 3), SpaceTrack(seconds: 5)] }
        e.selection = [id("P")]
        let part = e.makeTemplate(name: "高", wholeSketch: false, category: "立体几何")
        #expect(Set(part.space!.objects.map(\.name)) == ["t", "P"] && part.space!.motion.count == 2 && part.objects.isEmpty)
        e.selection = [id("B")]
        #expect(e.makeTemplate(name: "", wholeSketch: false, category: "").space!.motion.map(\.target) == [nil])
        let whole = e.makeTemplate(name: "全部", wholeSketch: true, category: "我的")
        #expect(whole.count == 5)

        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: dir) }
        let lib = TemplateLibrary(base: dir)
        try lib.save(whole)
        #expect(lib.userTemplates().first?.space == whole.space)
        let c = lib.categories()
        #expect(c.contains("我的") && c.suffix(2) == BuiltinTemplates.spaceCategories[...])
        // 改内置的，再恢复
        var b = try #require(BuiltinTemplates.space("dihedral"))
        b.space!.objects.removeLast()
        try lib.save(b)
        #expect(lib.isModified(b.id) && lib.all().first { $0.id == b.id }?.count == b.count)
        try lib.delete(b)
        #expect(lib.all().first { $0.id == b.id }?.count == b.count + 1)
        // 以前存的平面模板照旧能读
        let old = #"{"id":"\#(UUID().uuidString)","name":"旧","category":"其他","objects":[],"createdAt":"2026-01-01T00:00:00Z"}"#
        #expect(try !TemplateLibrary.decoder.decode(SketchTemplate.self, from: Data(old.utf8)).isSpace)
    }

    @Test func insertingTwiceKeepsEverythingApart() throws {
        let a = try board(script)
        let t0 = a.scene.objects.first { $0.name == "t" }!.id
        a.updateScene { $0.motion = [SpaceTrack(target: t0, seconds: 3), SpaceTrack(seconds: 5)]; $0.view.yaw = 20; $0.axes.showTicks = true }
        let t = a.makeTemplate(name: "图", wholeSketch: true, category: "其他")
        let e = try board()
        e.insertTemplate(t)
        // 空场景：视角、坐标轴、动画一起用
        #expect(e.view.yaw == a.view.yaw && e.scene.axes.showTicks && e.scene.tracks.count == 2)
        e.insertTemplate(t)
        let s = e.scene
        #expect(s.objects.count == 10 && Set(s.objects.map(\.id)).count == 10 && Set(s.objects.map(\.name)).count == 10)
        #expect(s.tracks.count == 3)      // 视角只留一条
        #expect(s.objects.allSatisfy { $0.definition.kind == .slider || e.geometry[$0.id] != .undefined })
        // 第二份在右边，不和第一份重叠
        let boxes = s.objects.filter { $0.definition.kind == .solid }.compactMap { o -> ClosedRange<Double>? in
            guard case .solid(let m)? = e.geometry[o.id] else { return nil }
            let y = m.vertices.map(\.y)
            return y.min()!...y.max()!
        }
        #expect(boxes.count == 2 && !boxes[0].overlaps(boxes[1]), "\(boxes)")
    }

    @Test func textKeepsItsPlaceInAnotherWindow() throws {
        let a = try board("A = point3(0, 0, 0)\nB = point3(0, 2, 0)")
        a.commitLabelEdit(LabelEditRequest(target: .newText(Vec2(400, 400))), text: "甲", fontSize: 16)
        let t = a.makeTemplate(name: "字", wholeSketch: true, category: "其他")
        let e = try board(size: CGSize(width: 1200, height: 900))
        e.insertTemplate(t)
        func gap(_ m: SpaceEditorModel) -> CGPoint {
            let p = m.plan.points[0].position
            guard case .text(let x, let y)? = m.scene.objects.first(where: { $0.definition.kind == .text })?.definition else { return .zero }
            return CGPoint(x: x - p.x, y: y - p.y)
        }
        #expect(abs(gap(a).x - gap(e).x) < 0.01 && abs(gap(a).y - gap(e).y) < 0.01, "\(gap(a)) \(gap(e))")
        // 打开来编辑
        let d = SpaceEditorModel(document: SketchDocument(sketch: t.asSketch))
        d.viewSize = CGSize(width: 1000, height: 700)
        d.settleTemplate(t)
        #expect(abs(gap(a).x - gap(d).x) < 0.01 && abs(gap(a).y - gap(d).y) < 0.01)
        let back = d.makeTemplate(name: "字", wholeSketch: true, category: "其他").space!.objects.last!.definition
        guard case .text(let x, let y) = back, case .text(let u, let v) = t.space!.objects.last!.definition else { Issue.record("不是文本"); return }
        #expect(abs(x - u) < 1e-9 && abs(y - v) < 1e-9)
    }

    @Test func flatBoardGetsAnEmbeddedFigure() throws {
        let e = EditorModel(document: SketchDocument(sketch: Sketch()))
        e.viewSize = CGSize(width: 900, height: 600)
        for t in BuiltinTemplates.space { e.insertTemplate(t) }
        let specs = e.sketch.objects.compactMap { o -> ImageSpec? in if case .image(let s) = o.definition { return s }; return nil }
        #expect(specs.count == BuiltinTemplates.space.count)
        #expect(specs.allSatisfy { $0.space?.axes.showGrid == false && $0.follow == nil && $0.width > 1 && $0.height > 1 })
        #expect(Set(specs.compactMap { $0.space?.id }).count == specs.count)
        // 反过来，平面的放不进三维
        let s = try board()
        s.insertTemplate(BuiltinTemplates.all[5])
        #expect(s.scene.objects.isEmpty && s.status.message?.contains("二维画板") == true)
    }

    @Test func thumbnailsAreDrawn() throws {
        for t in BuiltinTemplates.space {
            let i = TemplateStore.render(t, size: CGSize(width: 330, height: 220))
            let c = try #require(i.cgImage(forProposedRect: nil, context: nil, hints: nil))
            #expect(c.width == 990)
            let r = NSBitmapImageRep(cgImage: c)
            var dark = 0
            for x in stride(from: 0, to: 990, by: 9) { for y in stride(from: 0, to: 660, by: 9) { if (r.colorAt(x: x, y: y)?.brightnessComponent ?? 1) < 0.9 { dark += 1 } } }
            #expect(dark > 20, "\(t.name) \(dark)")
        }
    }
}
