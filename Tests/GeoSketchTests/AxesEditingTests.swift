import AppKit
import Testing
import Foundation
@testable import GeoKernel
@testable import GeoSketch

/// 坐标轴：原点和轴名能拖、能改字，两根轴分开定刻度，数列自带的坐标轴能变成可编辑的
@MainActor
struct AxesEditingTests {
    private func axes(_ e: EditorModel) throws -> (id: UUID, spec: AxesSpec) {
        let o = try #require(e.sketch.objects.first { $0.kind == .axes })
        guard case .axes(let s) = o.definition else { throw ExprError("没有坐标轴") }
        return (o.id, s)
    }
    private func box(_ e: EditorModel, _ part: AxisText) throws -> CGRect {
        let (id, s) = try axes(e)
        let plan = try #require(AxesPlan.make(s, style: e.sketch[id]!.style, viewport: e.viewport))
        let t = try #require(plan.texts.first { $0.part == part })
        return CGRect(origin: t.origin, size: t.box)
    }

    @Test(arguments: AxisText.allCases)
    func draggingMovesOnlyThatText(_ part: AxisText) throws {
        let e = try makeEditor("ax = axes()"), u = UndoManager()
        u.groupsByEvent = false
        e.undoManager = u
        u.beginUndoGrouping()
        let before = try box(e, part), p = CGPoint(x: before.midX, y: before.midY)
        e.mouseDown(at: p, clickCount: 1, shift: false, command: false, panning: false)
        #expect(e.selection == [try axes(e).id])
        e.mouseDragged(to: CGPoint(x: p.x - 20, y: p.y + 15))
        e.mouseUp(at: CGPoint(x: p.x - 20, y: p.y + 15))
        u.endUndoGrouping()
        let after = try box(e, part)
        #expect(abs(after.minX - before.minX + 20) < 1 && abs(after.minY - before.minY - 15) < 1)
        for o in AxisText.allCases where o != part { #expect(try axes(e).spec[style: o].offset == .zero) }
        e.undoManager?.undo()
        #expect(try box(e, part) == before)
        e.undoManager?.redo()
        e.undoManager = nil
        e.resetAxisTexts(try axes(e).id)
        #expect(try box(e, part) == before)
    }

    @Test func doubleClickEditsTheText() throws {
        let e = try makeEditor("ax = axes()")
        let b = try box(e, .origin), p = CGPoint(x: b.midX, y: b.midY)
        e.mouseDown(at: p, clickCount: 1, shift: false, command: false, panning: false); e.mouseUp(at: p)
        e.mouseDown(at: p, clickCount: 2, shift: false, command: false, panning: false); e.mouseUp(at: p)
        let req = try #require(e.editRequest)
        guard case .axisText(_, .origin) = req.target else { Issue.record("应打开原点的编辑窗口"); return }
        e.commitLabelEdit(req, text: "A(0,0)", fontSize: 18)
        #expect(try axes(e).spec.originLabel == "A(0,0)")
        #expect(try axes(e).spec.originStyle.size == 18)
        e.commitLabelEdit(req, text: " ", fontSize: 18)
        #expect(try !axes(e).spec.showOrigin)
    }

    /// 点在原点上时仍然先选点
    @Test func pointsStillWin() throws {
        let e = try makeEditor("ax = axes()\nP = point(-0.1, -0.1)")
        let p = e.viewport.toScreen(Vec2(-0.1, -0.1))
        e.mouseDown(at: p, clickCount: 1, shift: false, command: false, panning: false); e.mouseUp(at: p)
        #expect(e.selectedObjects.first?.name == "P")
    }

    @Test func axesHaveSeparateSteps() throws {
        let e = try makeEditor("ax = axes()"), id = try axes(e).id
        #expect(e.setAxisStep(id, axis: 0, "2"))
        #expect(e.setAxisStep(id, axis: 1, "1/2"))
        #expect(!e.setAxisStep(id, axis: 1, "abc") && !e.setAxisStep(id, axis: 1, "-1"))
        let s = try axes(e).spec
        #expect(s.tickStep == 2 && s.yTickStep == 0.5)
        let texts = try #require(AxesPlan.make(s, style: SequencePlan.axesStyle, viewport: e.viewport)).texts.map(\.latex)
        #expect(texts.contains("4") && texts.contains("\\frac{1}{2}") && texts.contains("\\frac{3}{2}"))
        #expect(e.setAxisStep(id, axis: 1, ""))
        // 纵轴空着是自动，和横轴无关；改横轴也不动纵轴
        let auto = AxesLayout.niceStep(45 / e.viewport.scale)
        #expect(AxesLayout.yStep(try axes(e).spec, scale: e.viewport.scale) == auto)
        #expect(e.setAxisStep(id, axis: 0, "3"))
        #expect(AxesLayout.yStep(try axes(e).spec, scale: e.viewport.scale) == auto)
    }

    /// π、e、分数照原样标；密了隔几个写一个，数字之间、和原点的字都不重叠
    @Test(arguments: [(#"\pi/2"#, #"\frac{3\pi}{2}"#), ("e", "2e"), ("1/7", #"\frac{4}{7}"#), (#"\sqrt{2}/2"#, #"\sqrt{2}"#),
                      ("113/335", #"\frac{226}{335}"#), (#"1+\sqrt{2}"#, #"2+2\sqrt{2}"#), (#"\ln 2"#, #"2\ln 2"#), (#"\frac{\sqrt{5}+1}{2}"#, #"1+\sqrt{5}"#),
                      ("π/2+1/3", #"\frac{2}{3}+\pi"#), ("355/113", #"\frac{710}{113}"#)])
    func exactSteps(_ input: String, _ label: String) throws {
        let e = try makeEditor("ax = axes()"), id = try axes(e).id
        for axis in 0...1 { #expect(e.setAxisStep(id, axis: axis, input)) }
        let s = try axes(e).spec
        // 框里就是输入的写法；存文件、导出脚本再读回来，式子还在
        #expect(AxisStep.fieldText(s.tickStep, s.tickText) == input)
        #expect(try JSONDecoder().decode(AxesSpec.self, from: JSONEncoder().encode(s)) == s)
        let script = ConstructionScript.export(e.sketch.objects)
        guard case .axes(let back)? = try ConstructionScript.parse(script).first?.definition else { Issue.record(); return }
        #expect(back.tickText == s.tickText && back.yTickText == s.yTickText && back.tickStep == s.tickStep, "\(script)")
        var seen = Set<String>()
        for scale in [18.0, 40, 90, 140, 400] as [Double] {
            let vp = Viewport(ViewState(center: Vec2(1, 0.5), scale: scale), size: CGSize(width: 900, height: 600))
            let plan = try #require(AxesPlan.make(s, style: SequencePlan.axesStyle, viewport: vp))
            let nums = plan.texts.filter { $0.part == nil }
            #expect(!nums.contains { $0.latex.contains(".") }, "不应出现小数：\(nums.map(\.latex))")
            seen.formUnion(nums.map(\.latex))
            let boxes = plan.texts.filter { $0.part == nil || $0.part == .origin }.map { CGRect(origin: $0.origin, size: $0.box).insetBy(dx: 1.5, dy: 1.5) }
            let clash = boxes.indices.contains { i in boxes[(i + 1)...].contains { $0.intersects(boxes[i]) } }
            #expect(!clash, "\(input) 在 \(scale) 倍下有数字重叠")
        }
        #expect(seen.contains(label))
    }

    /// 写小数就标小数，位数按写的来，不再截成四位；数值和式子对不上时听数值的
    @Test func decimalsKeepTheirDigits() throws {
        let e = try makeEditor("ax = axes()"), id = try axes(e).id
        #expect(e.setAxisStep(id, axis: 0, "0.12345"))
        var s = try axes(e).spec
        #expect(s.tickText.isEmpty && AxisStep.fieldText(s.tickStep, s.tickText) == "0.12345")
        #expect(AxesLayout.x(s, scale: 1000).text(3) == "0.37035")
        #expect(AxesLayout.x(s, scale: 1000).subdivides)
        #expect(e.setAxisStep(id, axis: 0, "1/3"))
        s = try axes(e).spec
        s.tickStep = 2
        #expect(AxesLayout.x(s, scale: 50).text(1) == "2")
    }

    /// 缩得很小时按整数倍画疏，写法仍然精确
    @Test func zoomedOutStaysExact() throws {
        var s = AxesSpec()
        s.setStep(axis: 0, 113.0 / 335, "113/335")
        for scale in [0.5, 3, 12, 30] as [Double] {
            let x = AxesLayout.x(s, scale: scale)
            #expect(x.step * scale >= 12 && !x.text(1).contains(".") && !x.text(-7).contains("."))
        }
    }

    /// 旧文件：纵轴空着是“和横轴一样”，π 开关换成间距 π/2，打开后样子不变
    @Test func oldFilesKeepTheirLook() throws {
        func load(_ json: String) throws -> AxesSpec { try JSONDecoder().decode(AxesSpec.self, from: Data(json.utf8)) }
        var s = try load(#"{"tickStep":1,"yTickStep":0}"#)
        #expect(s.tickStep == 1 && s.yTickStep == 1)
        s = try load(#"{"tickStep":0,"xPiTicks":true}"#)
        #expect(s.tickStep == .pi / 2 && s.yTickStep == 0)
        s = try load(#"{"tickStep":2,"yTickStep":0,"xPiTicks":true}"#)
        #expect(s.tickStep == .pi / 2 && s.yTickStep == 2)
        // 新文件里的 0 就是自动
        s = AxesSpec(); s.tickStep = 1
        let back = try JSONDecoder().decode(AxesSpec.self, from: JSONEncoder().encode(s))
        #expect(back == s && back.yTickStep == 0)
    }

    @Test func scriptAndFileKeepEverything() throws {
        var s = AxesSpec()
        s.yTickStep = 0.5; s.originLabel = "O'"; s.originStyle = .init(offset: Vec2(-4, 9), size: 18); s.yLabelStyle.offset = Vec2(3, 0)
        var k = Sketch(); _ = k.add(.axes(s), label: LabelSpec(visible: false))
        let back = try ConstructionScript.parse(ConstructionScript.export(k.objects))
        #expect(back.contains { $0.definition == .axes(s) })
        #expect(try JSONDecoder().decode(AxesSpec.self, from: try JSONEncoder().encode(s)) == s)
        // 旧文件没有字的大小：保持原来的
        var old = AxesSpec(); old.textScale = 1
        #expect(try JSONDecoder().decode(AxesSpec.self, from: Data("{}".utf8)) == old)
        s.textScale = 1; k.objects[0].definition = .axes(s)
        #expect(try ConstructionScript.parse(ConstructionScript.export(k.objects)).contains { $0.definition == .axes(s) })
    }

    /// 蛛网图自带的坐标轴 → 可编辑的坐标系：范围、轴名不变，图形不跑出去；能撤销
    @Test func sequenceAxesBecomeEditable() throws {
        let e = try makeEditor(#"a = sequence(recursive="a_n/2+1", first="1", N=20, style=cobweb)"#)
        let o = try #require(e.sketch.objects.first { $0.kind == .sequence }), u = UndoManager()
        u.groupsByEvent = false
        e.undoManager = u
        u.beginUndoGrouping()
        func plan() -> SequencePlan? {
            guard case .sequence(let g)? = e.geometry[o.id] else { return nil }
            return SequencePlan.make(g, object: o, sketch: e.sketch, geometry: e.geometry, viewport: e.viewport)
        }
        let own = try #require(plan()?.axes), clip = try #require(plan()?.clip)
        e.selection = [o.id]
        e.editAxes()
        u.endUndoGrouping()
        let (id, s) = try axes(e)
        #expect(e.selection == [id])
        #expect(s.xFinite && s.yFinite && s.xMax == own.xMax && s.yLabel == own.yLabel)
        #expect(plan()?.axes == nil)
        #expect(plan()?.clip?.hi == clip.hi && plan()?.clip?.lo == clip.lo)
        e.editAxes()      // 已经有了：只是选中
        #expect(e.sketch.objects.filter { $0.kind == .axes }.count == 1)
        e.undoManager?.undo()
        #expect(plan()?.axes != nil)
    }
}
