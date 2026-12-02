import AppKit
import Testing
import GeoKernel
@testable import GeoSketch

@MainActor
@Suite struct CreationLabels {
    @Test func settingsDecideLabels() throws {
        let e = try makeEditor("")
        e.tool = .segment
        e.click(0.3, 0.2); e.click(3.4, 0.7)
        #expect(e.sketch.objects.map(\.label.visible) == [true, true, false])
        #expect(e.sketch.objects.allSatisfy { $0.label.auto })
        e.settings.value.labelPoints = false
        e.settings.value.labelLines = true
        e.settings.value.labelCircles = true
        e.settings.value.labelAuto = false
        e.click(-3.3, 2.2); e.click(-1.2, 3.1)
        #expect(e.sketch.objects.suffix(3).map(\.label.visible) == [false, false, true])
        #expect(!e.sketch.objects.suffix(3).contains { $0.label.auto })
        e.tool = .circle
        e.click(-3.3, -2.2); e.click(-1.2, -3.1)
        #expect(e.sketch.objects.last!.kind == .circle && e.sketch.objects.last!.label.visible)
    }

    @Test func angleShowsDegrees() throws {
        let e = try makeEditor("A = (2, 0)\nV = (0, 0)\nB = (1, 2)")
        e.settings.value.labelAngles = true
        e.tool = .angleMark
        e.click(2, 0); e.click(0, 0); e.click(1, 2)
        let o = e.sketch.objects.last!
        #expect(o.kind == .angle && o.label.visible && o.label.text!.contains("angle(") && o.label.auto)
    }

    @Test func templatesScriptsAndExistingObjectsKeepTheirLabels() throws {
        let e = try makeEditor("A = (0, 0)")
        let before = e.sketch.objects[0].label
        e.settings.value.labelPoints = false
        #expect(e.runInput("B = (1, 1)"))
        #expect(e.sketch[e.id("B")]!.label.visible && !e.sketch[e.id("B")]!.label.auto)
        e.tool = .point
        e.click(3.3, 2.2)
        #expect(e.sketch[e.id("A")]!.label == before)
        let t = SketchTemplate(name: "t", category: "其他", objects: try ConstructionScript.parse("P = (4, 4)"), view: nil)
        e.insertTemplate(t)
        #expect(e.sketch[e.id("P")]!.label.visible && !e.sketch[e.id("P")]!.label.auto)
    }

    @Test func draggingLabelTurnsAutoOff() throws {
        let e = try makeEditor("")
        e.tool = .point
        e.click(1.3, 1.2)
        e.tool = .select
        let id = e.sketch.objects[0].id
        let r = SketchRenderer.labelRect(e.sketch[id]!, geometry: e.geometry, viewport: e.viewport, context: e.evalContext, layout: e.labelLayout)!
        let c = CGPoint(x: r.midX, y: r.midY)
        e.mouseDown(at: c, clickCount: 1, shift: false, panning: false)
        e.mouseDragged(to: CGPoint(x: c.x + 40, y: c.y + 30)); e.mouseUp(at: CGPoint(x: c.x + 40, y: c.y + 30))
        #expect(!e.sketch[id]!.label.auto)
        let q = SketchRenderer.labelRect(e.sketch[id]!, geometry: e.geometry, viewport: e.viewport, context: e.evalContext, layout: e.labelLayout)!
        #expect(abs(q.minX - r.minX - 40) < 0.01 && abs(q.minY - r.minY - 30) < 0.01)   // 从原处连续移动，不跳
        e.selection = []
        e.run(EditorCommand.resetLabels)
        #expect(e.sketch[id]!.label.auto)
    }

    /// 真的画板：一堆常见构造，自动标签不压线、不互相重叠
    @Test func realSketchHasNoCollisions() throws {
        let e = try makeEditor("""
        A = (-3, -2)
        B = (3, -2)
        C = (-1, 3)
        a = segment(B, C)
        b = segment(A, C)
        c0 = segment(A, B)
        k0 = circle3(A, B, C)
        u = perpendicularBisector(A, B)
        v = perpendicularBisector(B, C)
        O = intersection(u, v)
        k = circle(O, A)
        M = midpoint(A, B)
        N = midpoint(B, C)
        m = segment(O, M)
        f = function("x^2/3-1")
        """)
        e.run(EditorCommand.resetLabels)
        #expect(e.sketch.objects.filter { $0.kind == .point }.allSatisfy { $0.label.auto })
        let boxes = e.sketch.objects.filter { $0.kind == .point }.map {
            SketchRenderer.labelRect($0, geometry: e.geometry, viewport: e.viewport, context: e.evalContext, layout: e.labelLayout)!
        }
        let lines = e.geometry.values.compactMap { $0.asLine }.map { (e.viewport.toScreen($0.p).vec, e.viewport.toScreen($0.q).vec) }
        for (i, r) in boxes.enumerated() {
            let b = LabelLayout.Box(x: r.minX + 1, y: r.minY + 1, w: r.width - 2, h: r.height - 2)
            for l in lines { #expect(b.length(of: l.0, l.1) < 0.5) }
            for q in boxes.dropFirst(i + 1) { #expect(!r.insetBy(dx: 1, dy: 1).intersects(q)) }
        }
    }

    @Test func layoutIsFastEnough() throws {
        var script = "f = function(\"sin(x)\")\ng = function(\"x^2/4\")\n"
        for i in 0..<40 { script += "P\(i) = (\(Double(i % 8) - 4), \(Double(i / 8) - 2))\n" }
        for i in 0..<39 { script += "s\(i) = segment(P\(i), P\(i + 1))\n" }
        let e = try makeEditor(script)
        e.run(EditorCommand.resetLabels)
        _ = e.geometry
        func once() -> Double {
            let t = Date()
            _ = SketchRenderer.autoLayout(sketch: e.sketch, geometry: e.geometry, viewport: e.viewport, context: e.evalContext)
            return Date().timeIntervalSince(t) * 1000
        }
        _ = once()                                                  // 第一次要排版 LaTeX，之后有缓存
        let best = (0..<5).map { _ in once() }.min()!
        print("autoLayout ms:", best)
        #expect(best < 60)                                          // 调试版也不能太慢（发布版约为几分之一）
    }
}

@MainActor
@Suite struct FiniteAxes {
    func axes(_ e: EditorModel) -> AxesSpec { if case .axes(let s) = e.sketch[e.id("ax")]!.definition { return s }; fatalError() }
    func plan(_ e: EditorModel) -> AxesPlan { AxesPlan.make(axes(e), style: e.sketch[e.id("ax")]!.style, viewport: e.viewport)! }

    @Test func infiniteFillsTheView() throws {
        let e = try makeEditor("ax = axes()")
        let p = plan(e)
        #expect(p.axes[0].a.x == 0 && p.axes[0].b.x == 999 && p.frame == nil && p.handles.isEmpty)
        #expect(SketchRenderer(sketch: e.sketch, geometry: e.geometry, viewport: e.viewport).contentBounds() == e.viewport.bounds)
    }

    @Test func finiteStaysInRange() throws {
        let e = try makeEditor("ax = axes(xMin=-2, xMax=3.5, yMin=-1, yMax=2.5)")
        let p = plan(e)
        #expect(p.axes[0].a == e.point(-2, 0) && p.axes[0].b == e.point(3.5, 0))
        #expect(p.axes[1].a == e.point(0, -1) && p.axes[1].b == e.point(0, 2.5))
        let x0 = e.point(-2, 0).x, x1 = e.point(3.5, 0).x, y0 = e.point(0, -1).y, y1 = e.point(0, 2.5).y
        for l in p.majorGrid + p.minorGrid + p.ticks {
            for q in [l.a, l.b] { #expect(q.x >= x0 - 0.01 && q.x <= x1 + 4.01 && q.y >= y0 - 0.01 && q.y <= y1 + 4.01) }
        }
        #expect(Set(p.texts.map(\.latex)) == ["-2", "-1", "1", "2", "3", "x", "y", "O"])
        // 导出只裁到坐标系大小
        let b = SketchRenderer(sketch: e.sketch, geometry: e.geometry, viewport: e.viewport).contentBounds()!
        #expect(b.width < 330 && b.height < 230, "\(b) \(x0) \(x1)")
        #expect(b.minX <= x0 && b.maxX >= x1, "\(b) \(x0) \(x1)")
    }

    @Test func oneAxisFinite() throws {
        let e = try makeEditor("ax = axes(yMin=-1, yMax=2)")
        let p = plan(e)
        #expect(p.axes[0].b.x == 999 && p.axes[1].b == e.point(0, 2) && p.frame == nil)
    }

    @Test func originOutsideRangeAndOffScreenEnds() throws {
        let e = try makeEditor("ax = axes(xMin=1, xMax=30, yMin=-1, yMax=2)")
        let p = plan(e)
        #expect(!p.texts.contains { $0.latex == "O" || $0.latex == "x" })   // 原点不在范围内；右端在画面外
        #expect(p.arrows.count == 1)
        e.document.sketch.view.center = Vec2(500, 500)                       // 整个坐标系都看不见
        #expect(plan(e).axes.isEmpty && plan(e).majorGrid.isEmpty)
    }

    @Test func dragEnds() throws {
        let e = try makeEditor("ax = axes(xMin=-2, xMax=3, yMin=-1, yMax=2)")
        let u = UndoManager(); u.groupsByEvent = false
        e.undoManager = u
        func drag(_ x0: Double, _ y0: Double, _ x1: Double, _ y1: Double) {
            e.mouseDown(at: e.point(x0, y0), clickCount: 1, shift: false, panning: false)
            e.mouseDragged(to: e.point(x1, y1))
            u.beginUndoGrouping(); e.mouseUp(at: e.point(x1, y1)); u.endUndoGrouping()
        }
        drag(3, 0, 4.1, 0.6)                                  // 没选中坐标轴时不动端点
        #expect(axes(e).xMax == 3)
        e.selection = [e.id("ax")]
        #expect(e.axisHandles().count == 4)
        drag(3, 0, 4.1, 0.6)
        #expect(axes(e).xMax == 4 && e.selection == [e.id("ax")])   // 吸附到半格
        drag(0, 2, 0.4, 3.45)
        #expect(axes(e).yMax == 3.5)
        u.undo()
        #expect(axes(e).yMax == 2 && axes(e).xMax == 4)
        drag(-2, 0, 9, 0)                                     // 拖过另一端：停在它前面
        #expect(axes(e).xMin < axes(e).xMax)
    }

    @Test func boundsFromTextFields() throws {
        let e = try makeEditor("ax = axes()")
        let id = e.id("ax")
        e.setAxisFinite(id, axis: 0, true)
        let s = axes(e)
        #expect(s.xFinite && !s.yFinite && s.xMin < -5 && s.xMax > 5 && s.xMin >= e.viewport.worldMin.x && s.xMax <= e.viewport.worldMax.x)
        #expect(e.setAxisBound(id, axis: 0, upper: true, "2\\pi"))
        #expect(abs(axes(e).xMax - 2 * .pi) < 1e-9)
        #expect(!e.setAxisBound(id, axis: 0, upper: true, "-100") && !e.setAxisBound(id, axis: 0, upper: true, "2+"))
        e.setAxisFinite(id, axis: 0, false)
        #expect(!axes(e).xFinite)
    }

    @Test func hitTestAndSnapRespectRange() throws {
        let e = try makeEditor("ax = axes(xMin=-2, xMax=2, yMin=-2, yMax=2)")
        #expect(e.hitTest(e.point(1.5, 0)) == e.id("ax"))
        #expect(e.hitTest(e.point(6, 0)) == nil)
    }

    @Test func newAxesSetting() throws {
        let e = try makeEditor("")
        e.settings.value.axesFinite = true
        e.insertTemplate(SketchTemplate(name: "t", category: "其他", objects: try ConstructionScript.parse("ax = axes()"), view: nil))
        #expect(axes(e).xFinite && axes(e).yFinite)
    }

    @Test func tikzUsesTheSamePlan() throws {
        let e = try makeEditor("ax = axes(xMin=-2, xMax=3.5, yMin=-1, yMax=2.5)")
        let r = SketchRenderer(sketch: e.sketch, geometry: e.geometry, viewport: e.viewport)
        let code = TikZExporter(sketch: e.sketch, geometry: e.geometry, viewport: e.viewport, rect: TikZExporter.exportRect(r)!).export().code
        #expect(code.contains("(-2,0) -- (3.5,0)") && code.contains("(0,-1) -- (0,2.5)"))
    }
}

@MainActor
@Suite struct Background {
    func corner(_ data: Data) -> NSColor {
        let rep = NSBitmapImageRep(data: data)!
        return rep.colorAt(x: 1, y: 1)!
    }

    @Test func undoAndCoalesce() throws {
        let e = try makeEditor("A = (0, 0)")
        let u = UndoManager(); u.groupsByEvent = false
        e.undoManager = u
        u.beginUndoGrouping()
        for k in 0..<5 { e.setBackground(RGBA(0, 0, Double(k) / 5)) }
        u.endUndoGrouping()
        u.undo()
        #expect(e.sketch.background == .white && e.sketch.objects.count == 1)
        u.redo()
        #expect(e.sketch.background == RGBA(0, 0, 0.8))
    }

    @Test func pngFollowsSettings() throws {
        let e = try makeEditor("A = (0, 0)\nB = (3, 2)\ns = segment(A, B)")
        e.setBackground(RGBA(1, 0, 0))
        let red = corner(Exporter.pngData(e)!)
        #expect(red.redComponent > 0.98 && red.greenComponent < 0.02 && red.alphaComponent == 1)
        e.settings.value.exportBackground = false
        #expect(corner(Exporter.pngData(e)!).alphaComponent == 0)
        e.settings.value.exportBackground = true
        e.setBackground(.white)                               // 白色就是透明底
        #expect(corner(Exporter.pngData(e)!).alphaComponent == 0)
    }

    @Test func pdfAndTikZ() throws {
        let e = try makeEditor("A = (0, 0)\nB = (3, 2)\ns = segment(A, B)")
        func tikz(_ on: Bool) -> String {
            let r = SketchRenderer(sketch: e.sketch, geometry: e.geometry, viewport: e.viewport)
            var o = TikZExporter.Options(); o.background = on
            return TikZExporter(sketch: e.sketch, geometry: e.geometry, viewport: e.viewport, rect: TikZExporter.exportRect(r)!, options: o).export().code
        }
        #expect(!tikz(true).contains("底色"))
        e.setBackground(RGBA(0.9, 0.95, 1))
        #expect(tikz(true).contains("底色") && !tikz(false).contains("底色"))
        func pixel() -> NSColor {
            let img = NSImage(data: Exporter.pdfData(e)!)!
            let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: 20, pixelsHigh: 20, bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true,
                                       isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
            NSGraphicsContext.saveGraphicsState()
            NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
            img.draw(in: NSRect(x: 0, y: 0, width: 20, height: 20))
            NSGraphicsContext.restoreGraphicsState()
            return rep.colorAt(x: 1, y: 1)!
        }
        #expect(pixel().alphaComponent > 0.99)
        e.settings.value.exportBackground = false
        #expect(pixel().alphaComponent == 0)
    }

    @Test func freshDocumentAndSettingsDecode() {
        let d = scratchDefaults(), s = SettingsStore(defaults: d)
        s.value.newBackground = RGBA(0.1, 0.2, 0.3)
        #expect(SettingsStore.stored(d).newBackground == RGBA(0.1, 0.2, 0.3))
        #expect(AppSettings(merging: ["newBackground": "坏的", "labelLines": true]).newBackground == .white)
    }
}
