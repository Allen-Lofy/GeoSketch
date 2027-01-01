import AppKit
import Testing
import GeoKernel
@testable import GeoSketch

extension Array where Element == MenuEntry {
    /// 连同子菜单一起摊平
    var flattened: [MenuEntry] { flatMap { e -> [MenuEntry] in if case .submenu(let s) = e.kind { return [e] + s.flattened }; return [e] } }
}
@MainActor private func sub(_ m: [MenuEntry], _ t: String) -> [MenuEntry] { if case .submenu(let s)? = m.flattened.first(where: { $0.title.hasPrefix(t) })?.kind { return s }; return [] }
@MainActor private func fire(_ m: [MenuEntry], _ t: String) { if case .action(let f)? = m.flattened.first(where: { $0.title.hasPrefix(t) })?.kind { f() } else { Issue.record("没有 \(t)：\(m.map(\.title))") } }

@MainActor
@Suite struct Dividing {
    @Test func segmentFromContextMenu() throws {
        let e = try makeEditor("A = (-3, 0)\nB = (3, 0)\ns = segment(A, B)")
        e.selection = [e.id("s")]
        fire(sub(e.contextMenu(at: e.point(1, 0)), "等分"), "3 等分")
        #expect(e.selectedObjects.map { e.geometry[$0.id]!.asPoint! } == [Vec2(-1, 0), Vec2(1, 0)])
        e.selection = [e.id("s")]
        e.divide(.points(e.id("A"), e.id("B")), into: 3)                        // 再来一次不重复
        #expect(e.sketch.objects.count == 5)
        e.divide(.points(e.id("A"), e.id("B")), into: 2)
        #expect(e.sketch.objects.last!.definition == .midpoint(a: e.id("A"), b: e.id("B")))
        e.divide(.points(e.id("A"), e.id("B")), into: 7, only: 5)
        #expect(e.selection.count == 1 && e.geometry[e.selection.first!]!.asPoint!.distance(to: Vec2(-3 + 30.0 / 7, 0)) < 1e-9)
        e.divide(.points(e.id("A"), e.id("B")), into: 7, only: 9)               // 没有第 9 个
        #expect(e.selection.isEmpty && e.status.message!.contains("没有第 9 个"))
    }

    @Test func targets() throws {
        let e = try makeEditor("A = (-3, 0)\nB = (3, 0)\ns = segment(A, B)\nl = line(A, B)\nk = circle(A, B)\nC = (0, 2)\na = arc(A, B, C)")
        func t(_ n: String...) -> DivideTarget? { e.selection = Set(n.map(e.id)); return e.divideTarget }
        #expect(t("s") == .points(e.id("A"), e.id("B")) && t("A", "C") == .points(e.id("A"), e.id("C")))
        #expect(t("k") == .curve(e.id("k")) && t("a") == .curve(e.id("a")) && t("l") == nil && t("A") == nil && t("s", "k") == nil)
        e.divide(.curve(e.id("k")), into: 6)
        #expect(e.selection.count == 5)                                         // 起点 B 已经有了
        for o in e.selectedObjects { #expect(abs(e.geometry[o.id]!.asPoint!.distance(to: Vec2(-3, 0)) - 6) < 1e-9) }
    }

    @Test func tool() throws {
        let e = try makeEditor("A = (-3, 0)\nB = (3, 0)\ns = segment(A, B)")
        e.tool = .divide
        e.click(1.1, 0)
        if case .divide(.points)? = e.activeSheet {} else { Issue.record("应弹出等分面板") }
        e.activeSheet = nil
        e.click(-3, 0); e.click(0.4, 2.2)                                       // 依次两点，第二个新建
        if case .divide(.points(let a, _))? = e.activeSheet { #expect(a == e.id("A")) } else { Issue.record() }
        #expect(e.pending.isEmpty)
    }
}

@MainActor
@Suite struct Filling {
    let script = "O = (0, 0)\nA = (3, 0)\nk = circle(O, A) [fill=0.2, color=blue]\nP = (-1, -1)\nQ = (1, -1)\nR = (1, 1)\nT = (-1, 1)\np = polygon(P, Q, R, T)"

    @Test func fromContextMenuWithMixedSelection() throws {
        let e = try makeEditor(script)
        e.marqueeSelect(-4, -4, 4, 4)                                           // 连点带边一起选
        let m = e.contextMenu(at: e.point(3, 0))
        fire(sub(m, "填充"), "挖空填充")
        let f = e.sketch.objects.last!
        #expect(f.definition == .fillArea(op: .difference, shapes: [e.id("k"), e.id("p")]) && e.selection == [f.id])
        #expect(e.sketch[e.id("k")]!.style.fillOpacity == 0 && e.sketch[e.id("p")]!.style.fillOpacity == 0)   // 挖掉的地方是空的
        #expect(e.hitTest(e.point(2, 0.3)) == f.id)
        let area = e.measurements(for: f)
        #expect(area.count == 1 && abs(area[0].value - (9 * .pi - 4)) < 1e-9)
        // 颜色和透明度能在右键改
        let menu = e.contextMenu(at: e.point(2, 0.3))
        fire(sub(menu, "填充"), "50%"); fire(sub(menu, "颜色"), "红")
        #expect(e.sketch[f.id]!.style.fillOpacity == 0.5 && e.sketch[f.id]!.style.color == .red)
    }

    @Test func needsTwoClosedShapes() throws {
        let e = try makeEditor(script)
        e.selection = [e.id("k"), e.id("A")]
        #expect(!e.contextMenu(at: e.point(3, 0)).flattened.contains { $0.title.hasPrefix("挖空") })
        e.run(EditorCommand.fillHoles)
        #expect(e.sketch.objects.count == 8 && e.status.message!.contains("至少两个"))
    }

    @Test func undoRestoresFills() throws {
        let e = try makeEditor(script)
        let u = UndoManager(); u.groupsByEvent = false
        e.undoManager = u
        let before = e.sketch.objects
        e.selection = [e.id("k"), e.id("p")]
        u.beginUndoGrouping(); e.run(EditorCommand.fillHoles); u.endUndoGrouping()
        u.undo()
        #expect(e.sketch.objects == before)
    }

    func pixel(_ e: EditorModel, _ x: Double, _ y: Double) -> NSColor {
        let w = 1000, h = 800
        let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        SketchRenderer(sketch: e.sketch, geometry: e.geometry, viewport: e.viewport).draw(in: ctx)
        let p = e.point(x, y)
        return NSBitmapImageRep(cgImage: ctx.makeImage()!).colorAt(x: Int(p.x), y: h - 1 - Int(p.y))!
    }

    @Test func rendering() throws {
        let e = try makeEditor(script)
        e.selection = [e.id("k"), e.id("p")]
        e.run(EditorCommand.fillHoles)
        #expect(abs(pixel(e, 2, 0.7).alphaComponent - 0.3) < 0.02)               // 环里有颜色
        #expect(pixel(e, 0.5, 0.3).alphaComponent == 0 && pixel(e, 3.6, 2).alphaComponent == 0)   // 洞里、外面没有
        let t = try makeEditor(script)
        t.selection = [t.id("k"), t.id("p")]
        t.run(EditorCommand.fillCommon)
        t.edit([t.id("k"), t.id("p")], action: "") { $0.style.fillOpacity = 0 }
        #expect(abs(pixel(t, 0.5, 0.3).alphaComponent - 0.3) < 0.02 && pixel(t, 2, 0.7).alphaComponent == 0)
    }

    @Test func overlappingHolesRender() throws {
        let e = try makeEditor(script + "\nX = (0.5, 0.5)\nY = (2, 0.5)\nm = circle(X, Y)")
        e.selection = [e.id("k"), e.id("p"), e.id("m")]
        e.run(EditorCommand.fillHoles)
        #expect(pixel(e, 0.7, 0.7).alphaComponent == 0)                          // 两个洞重叠处仍是空的（不是奇偶填充）
        #expect(pixel(e, -2, 0.5).alphaComponent > 0.2)
    }

    @Test func copyPasteAndTikZ() throws {
        let e = try makeEditor(script)
        e.selection = [e.id("k"), e.id("p")]
        e.run(EditorCommand.fillHoles)
        let r = SketchRenderer(sketch: e.sketch, geometry: e.geometry, viewport: e.viewport)
        let code = TikZExporter(sketch: e.sketch, geometry: e.geometry, viewport: e.viewport, rect: TikZExporter.exportRect(r)!).export().code
        #expect(code.contains("even odd rule") && code.contains("circle[radius=3]") && code.contains("\\end{scope}"))
        let pb = NSPasteboard(name: .init("geosketch.test.\(UUID().uuidString)"))
        Clipboard.copy(e, to: pb)
        let t = try makeEditor("")
        #expect(Clipboard.paste(t, from: pb) && t.sketch.objects.contains { if case .fillArea = $0.definition { return true }; return false })
    }
}

@MainActor
@Suite struct Rotating {
    let script = "O = (0, 0)\nA = (3, 0)\nB = (4, 1)\ns = segment(A, B)"

    @Test func keepsOriginalAndMarksAngle() throws {
        let e = try makeEditor(script)
        e.settings.value.rotateMarksAngle = true
        e.commitTransformParam(rotate: true, sources: [e.id("s")], center: e.id("O"), value: "60")
        let mark = e.sketch.objects.last!
        #expect(mark.kind == .angle && mark.label.visible && mark.label.text == "60^\\circ")
        guard case .angle(let a)? = e.geometry[mark.id] else { Issue.record(); return }
        #expect(abs(a.sweep - .pi / 3) < 1e-9 && e.geometry[e.id("A")]!.asPoint! == Vec2(3, 0))
        let n = e.sketch.objects.filter { $0.kind == .angle }.count
        e.commitTransformParam(rotate: true, sources: [e.id("s")], center: e.id("O"), value: "270")   // 超过平角不标
        #expect(e.sketch.objects.filter { $0.kind == .angle }.count == n && e.sketch.isWellFormed)
    }

    @Test func sliderAngleLabelFollows() throws {
        let e = try makeEditor(script + "\na = slider(30, 0, 90, 1, -4, -4)")
        e.settings.value.rotateMarksAngle = true
        e.commitTransformParam(rotate: true, sources: [e.id("A")], center: e.id("O"), value: "a")
        let t = e.sketch.objects.last!.label.text!
        #expect(DynamicText.substitute(t, context: e.evalContext) == "30^\\circ")
        e.document.sketch[e.id("a")]!.definition = .slider(value: 45, min: 0, max: 90, step: 1, x: -4, y: -4)
        #expect(DynamicText.substitute(t, context: e.evalContext) == "45^\\circ")
    }

    @Test func rotationByNamedAngle() throws {
        let e = try makeEditor(script + "\nC = (1, 1)\nang1 = angleMark(A, O, C)\na = slider(1, 0, 5, 1, 0, 0)")
        e.settings.value.rotateMarksAngle = true
        #expect(e.rotationAngles.map(\.name) == ["ang1"])
        #expect(EditorModel.insertingAngle("ang1", into: "90-") == "90-ang1")
        #expect(e.rotationInput("90-ang1").preview == "= 45°")
        #expect(e.rotationInput("90-").error != nil)
        #expect(e.rotationInput("90-ang2").error != nil)
        #expect(e.rotationInput("9°0").error != nil)
        e.commitTransformParam(rotate: true, sources: [e.id("A")], center: e.id("O"), value: "90-ang1")
        let image = try #require(e.selection.first)
        let label = try #require(e.sketch.objects.last?.label.text)
        func check(_ degrees: Double) throws {
            let p = try #require(e.geometry[image]?.asPoint)
            let rad = degrees * .pi / 180
            #expect(p.distance(to: Vec2(3 * cos(rad), 3 * sin(rad))) < 1e-9)
            let renderer = SketchRenderer(sketch: e.sketch, geometry: e.geometry, viewport: e.viewport)
            #expect(DynamicText.substitute(label, context: renderer.evalContext) == "\(Int(degrees))^\\circ")
        }
        try check(45)
        e.document.sketch[e.id("C")]!.definition = .freePoint(x: 1, y: sqrt(3))
        try check(30)
        e.editTransformValue(image, "90-unknown")
        try check(30)
        e.editTransformValue(image, "180-ang1")
        let p = try #require(e.geometry[image]?.asPoint)
        #expect(p.distance(to: Vec2(-1.5, 1.5 * sqrt(3))) < 1e-9)
    }

    @Test func inPlaceWithAngleExpression() throws {
        let e = try makeEditor(script + "\nC = (1, 1)\nang1 = angleMark(A, O, C)")
        e.settings.value.rotateKeepsOriginal = false
        #expect(e.rename(e.id("ang1"), to: "α"))
        #expect(e.rotationAngles.map(\.name) == ["α"])
        #expect(e.rotationInput("90-angle(A,O,C)").preview == "= 45°")
        e.commitTransformParam(rotate: true, sources: [e.id("B")], center: e.id("O"), value: "90°−α")
        let p = try #require(e.geometry[e.id("B")]?.asPoint)
        #expect(p.distance(to: Vec2(3 / sqrt(2), 5 / sqrt(2))) < 1e-9)
    }

    @Test func inPlace() throws {
        let e = try makeEditor(script + "\nf = function(\"x^2\")")
        e.settings.value.rotateKeepsOriginal = false
        let n = e.sketch.objects.count
        let u = UndoManager(); u.groupsByEvent = false
        e.undoManager = u
        u.beginUndoGrouping()
        e.commitTransformParam(rotate: true, sources: [e.id("s")], center: e.id("O"), value: "90")
        u.endUndoGrouping()
        #expect(e.sketch.objects.count == n && e.geometry[e.id("A")]!.asPoint!.distance(to: Vec2(0, 3)) < 1e-9)
        u.undo()
        #expect(e.geometry[e.id("A")]!.asPoint! == Vec2(3, 0))
        e.undoManager = nil
        e.commitTransformParam(rotate: true, sources: [e.id("f")], center: e.id("O"), value: "90")    // 函数：换成像，原来的藏起来
        #expect(e.sketch[e.id("f")]!.hidden && e.sketch.objects.last!.kind == .function && e.selection == [e.sketch.objects.last!.id])
        guard case .function(let g)? = e.geometry[e.sketch.objects.last!.id] else { Issue.record(); return }
        #expect(g.point(at: 2)!.distance(to: Vec2(-4, 2)) < 1e-9)
    }

    @Test func dragToRotate() throws {
        let e = try makeEditor(script)
        e.beginDragRotation(sources: [e.id("s")], center: e.id("O"))
        #expect(e.hint.contains("拖动") && e.tool == .select)
        e.mouseDown(at: e.point(3, 0), clickCount: 1, shift: false, panning: false)
        e.mouseDragged(to: e.point(2.1, 2))
        #expect(e.shownDegrees == 45 && e.rotationPreview != nil)               // 43.6° 吸附到 45°
        e.mouseDragged(to: e.point(0, 3))
        e.mouseUp(at: e.point(0, 3))
        #expect(e.rotating == nil)
        let img = e.sketch.objects.last { $0.kind == .line }!
        #expect(e.geometry[img.id]!.asLine!.p.distance(to: Vec2(0, 3)) < 1e-9 && e.geometry[e.id("A")]!.asPoint! == Vec2(3, 0))
    }

    @Test func dragPastFullTurnPauseAndCancel() throws {
        let e = try makeEditor(script)
        e.beginDragRotation(sources: [e.id("s")], center: e.id("O"))
        e.mouseDown(at: e.point(3, 0), clickCount: 1, shift: false, panning: false)
        for d in stride(from: 10.0, through: 200, by: 10) { e.mouseDragged(to: e.point(3 * cos(d * .pi / 180), 3 * sin(d * .pi / 180))) }
        #expect(abs(e.shownDegrees - 200) < 3)                                  // 转过半圈不会跳成负的
        e.modifiers = .option
        e.mouseDragged(to: e.point(3 * cos(196.0 * .pi / 180), 3 * sin(196.0 * .pi / 180)))
        #expect(e.shownDegrees == 196)
        let n = e.sketch.objects.count
        e.cancelDragRotation()
        #expect(e.rotating == nil && e.sketch.objects.count == n)
        e.modifiers = []
        e.beginDragRotation(sources: [e.id("s")], center: e.id("O"))
        e.mouseDown(at: e.point(3, 0), clickCount: 1, shift: false, panning: false)
        e.mouseUp(at: e.point(3, 0))                                            // 没拖动：什么都不做
        #expect(e.sketch.objects.count == n && e.rotating == nil)
        e.beginDragRotation(sources: [e.id("s")], center: e.id("O"))
        e.tool = .point                                                         // 换工具就取消
        #expect(e.rotating == nil)
    }

    @Test func fromContextMenuAndFunctionsAreClickable() throws {
        let e = try makeEditor(script + "\nf = function(\"x^2/4+2\")")
        e.selection = [e.id("s")]
        let m = e.contextMenu(at: e.point(3.5, 0.5))
        fire(m, "旋转…")
        #expect(e.tool == .rotate && e.transformSources == [e.id("s")])
        e.click(0, 0)
        if case .transformParam(true, let src, let c)? = e.activeSheet { #expect(src == [e.id("s")] && c == e.id("O")) } else { Issue.record() }
        e.activeSheet = nil
        e.tool = .select
        e.selection = []
        e.tool = .translate
        e.click(2, 3)
        #expect(e.transformSources == [e.id("f")])
        e.click(0.1, -3); e.click(1.1, -3)
        let img = e.sketch.objects.last { $0.kind == .function }!
        guard case .function(let g)? = e.geometry[img.id] else { Issue.record(); return }
        guard case .transformed(_, .translate(let va, let vb), _) = img.definition else { Issue.record("\(img.definition)"); return }
        let v = e.geometry[vb]!.asPoint! - e.geometry[va]!.asPoint!
        #expect(v.length > 0.5 && g.point(at: 0)!.distance(to: Vec2(0, 2) + v) < 1e-9)
        // 画得出来、点得中、框得住、导得出
        #expect(!SketchRenderer.sample(g, e.viewport).isEmpty)
        e.tool = .select
        #expect(e.hitTest(e.point(3, 3)) == img.id || e.hitTest(e.point(1, 2)) == img.id)
        e.marqueeSelect(-9.9, -7.9, 9.9, 7.9)
        #expect(e.selection.contains(img.id))
        #expect(Exporter.pngData(e) != nil)
    }

    @Test func emptyAndLineOnlyMenus() throws {
        let e = try makeEditor("ax = axes()\nT = text(1, 1) [label=\"x\"]")
        e.selection = [e.id("T")]
        let m = e.contextMenu(at: e.point(1.05, 1.05))
        #expect(!m.contains { $0.title.hasPrefix("旋转") || $0.title == "等分" })
        e.run(EditorCommand.divide); e.selection = []; e.run(EditorCommand.rotate)
        #expect(e.tool == .select)
    }
}

@MainActor
@Suite struct FillingSegments {
    // 用户的图：线段围成的三角形和圆，部分重叠
    let script = "A = (-3, 0)\nB = (-5, -4)\nC = (2, -4)\nc = segment(A, B)\na = segment(B, C)\nb = segment(C, A)\nD = (3, 1)\nG = (-3, 1)\nk = circle(D, G)"

    @Test func noOverlap() throws {
        let e = try makeEditor(script.replacingOccurrences(of: "G = (-3, 1)", with: "G = (1, 1)"))
        e.marqueeSelect(-9, -7, 9, 7)
        let before = e.sketch
        e.fill(.intersection)
        #expect(e.sketch == before && e.status.message!.contains("没有公共部分") && e.selection.count == 9)
    }

    @Test func triangleOfSegmentsAndCircle() throws {
        let e = try makeEditor(script)
        e.marqueeSelect(-9, -7, 9, 7)
        let m = e.contextMenu(at: e.point(-1.5, -3))                             // 三角形里面的空白处
        #expect(e.selection.count == 9)
        fire(sub(m, "填充"), "填充公共部分")
        let f = e.sketch.objects.last!
        guard case .fillArea(.intersection, let ids) = f.definition, case .fill(let g)? = e.geometry[f.id] else { Issue.record(); return }
        let helper = ids.first { $0 != e.id("k") }!
        #expect(SmartSnap.isHelper(e.sketch[helper]!) && g.area > 1 && e.sketch.shapeName(helper).sorted() == ["A", "B", "C"])
        #expect(!e.sketch.describe(f).contains("辅助") && e.sketch.isWellFormed)
        // 再填一次不再建新的辅助多边形
        let n = e.sketch.objects.count
        e.marqueeSelect(-9, -7, 9, 7)
        fire(sub(e.contextMenu(at: e.point(-8, 6)), "填充"), "挖空填充：k 挖去 ABC")
        #expect(e.sketch.objects.count == n + 1)
        guard case .fillArea(.difference, let d) = e.sketch.objects.last!.definition else { Issue.record(); return }
        #expect(d.first == e.id("k"))
        // 反过来
        e.selection = Set(["a", "b", "c", "k"].map(e.id))
        fire(sub(e.contextMenu(at: e.point(-8, 6)), "填充"), "挖空填充：ABC 挖去 k")
        guard case .fillArea(.difference, let r) = e.sketch.objects.last!.definition, case .fill(let h)? = e.geometry[e.sketch.objects.last!.id] else { Issue.record(); return }
        #expect(r.last == e.id("k") && abs(h.area + g.area - 14) < 1e-6)          // 三角形面积 14
        // 拖动顶点跟着变
        e.document.sketch[e.id("A")]!.definition = .freePoint(x: -5, y: 0)
        guard case .fill(let h2)? = e.geometry[e.sketch.objects.last!.id] else { Issue.record(); return }
        #expect(h2.area != h.area)
    }

    @Test func oneOpenChainIsNotEnough() throws {
        let e = try makeEditor(script)
        e.selection = Set(["a", "b", "k"].map(e.id))                             // 少一条边
        #expect(!e.contextMenu(at: e.point(-8, 6)).flattened.contains { $0.title.hasPrefix("挖空") })
        e.selection = Set(["a", "b", "c"].map(e.id))                             // 只有一个图形
        #expect(e.fillableCount == 1)
    }

    @Test func containedShapeHasNoReverse() throws {
        let e = try makeEditor("O = (0, 0)\nK = (5, 0)\nk = circle(O, K)\nA = (0, 1)\nB = (-1, -1)\nC = (1, -1)\nc = segment(A, B)\na = segment(B, C)\nb = segment(C, A)")
        e.selection = Set(["a", "b", "c", "k"].map(e.id))
        let before = e.sketch
        #expect(sub(e.contextMenu(at: e.point(-8, 6)), "填充").filter { $0.title.hasPrefix("挖空") }.count == 1)
        #expect(e.sketch == before)                                              // 只打开菜单不会建东西
        fire(sub(e.contextMenu(at: e.point(-8, 6)), "填充"), "挖空填充")
        #expect(e.hitTest(e.point(3, 2)) == e.sketch.objects.last!.id && e.hitTest(e.point(0, 0.1), kinds: [.polygon]) == nil)
    }
}
