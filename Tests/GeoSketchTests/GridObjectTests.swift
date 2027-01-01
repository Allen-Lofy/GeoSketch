import Testing
import Foundation
import GeoKernel
@testable import GeoSketch

/// 放在画板上的网格、坐标轴；多边形默认样式；标签字号
@MainActor
struct GridObjectTests {
    private func editor(_ script: String = "") throws -> EditorModel {
        let e = try makeEditor(script)
        e.viewSize = CGSize(width: 800, height: 600)
        return e
    }
    private func spec(_ e: EditorModel) throws -> (UUID, GridSpec) {
        let o = try #require(e.sketch.objects.first { $0.kind == .grid })
        guard case .grid(let g) = o.definition else { throw CancellationError() }
        return (o.id, g)
    }

    @Test func gridSnapWhenCreatingAndSlidingOnAxes() throws {
        let e = try editor("ax = axes(grid=true, tickStep=1, yTickStep=0.5)")
        e.tool = .point
        e.toolClick(at: e.viewport.toScreen(Vec2(2.16, 0.04)))
        let id = try #require(e.selection.first)
        guard case .pointOnLine(let axis, _)? = e.sketch[id]?.definition else {
            Issue.record("吸附后应保留轴上的点"); return
        }
        #expect(e.geometry[id]?.asPoint == Vec2(2, 0))
        e.tool = .select
        let start = e.viewport.toScreen(Vec2(2, 0)), end = e.viewport.toScreen(Vec2(3.16, 0.6))
        e.mouseDown(at: start, clickCount: 1, shift: false, panning: false)
        e.mouseDragged(to: end); e.mouseUp(at: end)
        #expect(e.geometry[id]?.asPoint == Vec2(3, 0))
        #expect(e.sketch[id]?.definition == .pointOnLine(line: axis, t: 3))
        e.tool = .point
        e.toolClick(at: e.viewport.toScreen(Vec2(0.04, -1.63)))
        let y = try #require(e.selection.first)
        #expect(e.geometry[y]?.asPoint == Vec2(0, -1.5))
        e.settings.value.snapGrid = false
        e.toolClick(at: e.viewport.toScreen(Vec2(4.1, 0.04)))
        let raw = try #require(e.selection.first)
        #expect(try #require(e.geometry[raw]?.asPoint).distance(to: Vec2(4.1, 0)) < 1e-8)
    }

    @Test func frameDoesNotStealGridPoints() throws {
        for script in ["k = frame(0,0)\ng = grid(-2,-2,8,8,cell=0.8)", "g = grid(-2,-2,8,8,cell=0.8)\nk = frame(0,0)"] {
            let e = try editor(script)
            #expect(e.snap(Vec2(1.15, 1.16)).point.distance(to: Vec2(1.2, 1.2)) < 1e-8)
            #expect(e.snap(Vec2(1.15, 0.02)).point.distance(to: Vec2(1.2, 0)) < 1e-8)
        }
        let e = try editor("ax = axes(grid=false)\ng = grid(-2,-2,8,8,cell=0.5)")
        e.tool = .point
        e.toolClick(at: e.viewport.toScreen(Vec2(1.62, 0.02)))
        #expect(e.geometry[try #require(e.selection.first)]?.asPoint == Vec2(1.5, 0))
    }

    @Test func alignmentGridIsEditorOnly() throws {
        let e = try editor("A = (2,3)")
        let before = try #require(TikZExporter.eeDrawing(e, documentFont: false)).code
        let w = Vec2(-0.43, 1.56)
        #expect(!e.snap(w).snapped)
        e.settings.value.alignmentGrid = AlignmentGrid(enabled: true, spacing: 0.5)
        #expect(e.snap(w).point == Vec2(-0.5, 1.5))
        #expect(try #require(TikZExporter.eeDrawing(e, documentFont: false)).code == before)
        #expect(e.sketch.objects.count == 1)
        e.settings.value.alignmentGrid.visible = false
        #expect(e.snap(w).point == Vec2(-0.5, 1.5))
        e.modifiers = e.prefs.pauseKey.flag
        #expect(e.snap(w).point == w)
        e.modifiers = []
        e.settings.value.snapGrid = false
        #expect(e.snap(w).point == w)
    }

    @Test func pointStyleRoundTripAndExport() throws {
        let e = try editor("A = (1,2) [hollow=true, outline=red, size=6]")
        let a = try #require(e.sketch.objects.first)
        #expect(a.style.pointOutline == .red && a.style.hollow)
        #expect(a.style.pointFill(on: .gray) == .gray)
        let again = try editor(ConstructionScript.export(e.sketch.objects))
        #expect(again.sketch.objects.first?.style == a.style)
        let data = try JSONEncoder().encode(e.sketch)
        #expect(try JSONDecoder().decode(Sketch.self, from: data).objects == e.sketch.objects)
        let old = try JSONDecoder().decode(Style.self, from: Data(#"{"color":{"r":1,"g":0,"b":0,"a":1}}"#.utf8))
        #expect(!old.hollow && old.pointOutline == .black)
        let ee = try #require(TikZExporter.eeDrawing(e, documentFont: false)).code
        #expect(ee.contains("circle[radius=") && !ee.contains("ee point="))
        #expect(try Exporter.wsd(e, defaults: scratchDefaults()) != nil)
    }

    @Test func mixedPointAndLineSelection() throws {
        let e = try editor("A=(1,2)\nB=(2,4)\ns=segment(A,B)")
        e.selection = [e.id("A"), e.id("s")]
        e.pointStyleBinding(\.hollow, fallback: false, action: "空心点").wrappedValue = true
        e.pointStyleBinding(\.pointOutline, fallback: .black, action: "外圈颜色").wrappedValue = .red
        #expect(e.sketch[e.id("A")]?.style.hollow == true)
        #expect(e.sketch[e.id("A")]?.style.pointOutline == .red)
        for name in ["s", "B"] {
            let style = try #require(e.sketch[e.id(name)]?.style)
            #expect(!style.hollow && style.pointOutline == .black)
        }
    }

    @Test func pointAndLineDefaultsPersistIndependently() throws {
        let defaults = scratchDefaults()
        let e = try editor("A=(1,2) [hollow=true, outline=red, size=6]\nB=(3,4)\ns=segment(A,B) [color=red, width=3, dash=dotted]")
        e.settings = SettingsStore(defaults: defaults)
        let a = try #require(e.sketch.objects.first), s = try #require(e.sketch.objects.last)
        e.rememberStyle(a.id); e.rememberStyle(s.id)
        let fresh = try editor()
        fresh.settings = SettingsStore(defaults: defaults)
        fresh.tool = .segment
        for p in [Vec2.zero, Vec2(2, 3)] { fresh.toolClick(at: fresh.viewport.toScreen(p)) }
        #expect(fresh.sketch.objects.filter { $0.kind == .point }.map(\.style) == [a.style, a.style])
        #expect(fresh.sketch.objects.last?.style == s.style)
        fresh.performKeepingLabels("粘贴") { $0.add(.freePoint(x: 3, y: 4)) }
        #expect(fresh.sketch.objects.last?.style.hollow == false)
        fresh.resetStyle(.point)
        #expect(fresh.prefs.creationStyles.line == s.style && fresh.prefs.creationStyles.point == nil)
        #expect(fresh.sketch.objects.first?.style == a.style)
    }

    @Test func scriptAndFileRoundTrip() throws {
        let script = """
            g = grid(1, 2, 8, 6, cell=0.5, major=5)
            k = frame(-3, 1, 10, 8, cell=1, cellY=2, left=2, down=1, lines=true, numbers=false, xLabel="t", originDx=4)
            """
        let e = try editor(script)
        #expect(e.sketch.objects.map(\.kind) == [.grid, .grid])
        guard case .grid(let a) = e.sketch.objects[0].definition, case .grid(let b) = e.sketch.objects[1].definition else { Issue.record("不是网格"); return }
        #expect(a.lo == Vec2(1, 2) && a.hi == Vec2(5, 5) && a.major == 5 && !a.hasAxes)
        #expect(b.lo == Vec2(-5, -1) && b.hi == Vec2(5, 15) && b.showGrid && b.axes.xLabel == "t" && !b.axes.showNumbers)
        let again = try editor(ConstructionScript.export(e.sketch.objects))
        #expect(again.sketch.objects.map(\.definition) == e.sketch.objects.map(\.definition))
        let data = try JSONEncoder().encode(e.sketch)
        #expect(try JSONDecoder().decode(Sketch.self, from: data).objects == e.sketch.objects)
        // 不算画板自己的坐标系
        #expect(!e.hasVisibleAxes)
    }

    @Test func toolPlacesDragsAndResizes() throws {
        let e = try editor()
        e.tool = .grid
        let p = e.viewport.toScreen(Vec2(-2, -2))
        e.mouseDown(at: p, clickCount: 1, shift: false, panning: false); e.mouseUp(at: p)
        var (id, g) = try spec(e)
        #expect(g.lo == Vec2(-2, -2) && g.columns == 8 && g.rows == 6 && e.tool == .select && e.selection == [id])
        // 右上角的圆点：按整格增减
        let corner = e.viewport.toScreen(g.hi), to = e.viewport.toScreen(Vec2(1.2, 0.9))
        e.mouseDown(at: corner, clickCount: 1, shift: false, panning: false); e.mouseDragged(to: to); e.mouseUp(at: to)
        (id, g) = try spec(e)
        #expect(g.columns == 3 && g.rows == 3 && g.lo == Vec2(-2, -2))
        // 拖格线移动
        let line = e.viewport.toScreen(Vec2(-1, -1.5)), there = CGPoint(x: line.x + CGFloat(e.viewport.scale), y: line.y)
        e.mouseDown(at: line, clickCount: 1, shift: false, panning: false); e.mouseDragged(to: there); e.mouseUp(at: there)
        (id, g) = try spec(e)
        #expect(g.lo.distance(to: Vec2(-1, -2)) < 1e-9 && g.columns == 3)
        // 作图时吸附到格点
        #expect(e.snap(Vec2(0.03, -0.97)).point.distance(to: Vec2(0, -1)) < 1e-9)
        e.setGridCells(id, columns: 5)
        #expect(try spec(e).1.columns == 5)
        e.rememberGrid(id)
        #expect(e.prefs.newGrid.spec.columns == 5)
    }

    @Test func exportsWithEveryFormat() throws {
        let e = try editor("g = grid(-3, -2, 4, 3) [color=#d93333]\nk = frame(3, 0, 4, 4)")
        let r = SketchRenderer(sketch: e.sketch, geometry: e.geometry, viewport: e.viewport)
        let rect = try #require(TikZExporter.exportRect(r))
        let lo = e.viewport.toScreen(Vec2(-3, -2))
        #expect(abs(rect.minX - lo.x) < 30)
        let tikz = TikZExporter(sketch: e.sketch, geometry: e.geometry, viewport: e.viewport, rect: rect, options: .init(settings: e.settings)).export().code
        #expect(tikz.contains("% 网格 g") && tikz.contains("% 坐标轴 k") && tikz.contains("(-3,-2) -- (-3,1)"))
        // 拷贝到 EduEditor 时坐标轴换成它自带的，网格照画
        let ee = try #require(TikZExporter.eeDrawing(e, documentFont: false)).tex(standalone: false)
        #expect(ee.contains("% 坐标轴 k") && ee.contains("\\eeaxes[") && ee.contains("] (3,0) ("))
        let wsd = try #require(try Exporter.wsd(e, defaults: scratchDefaults()))
        #expect(wsd.data.count > WsdData.fileHeader.count + 9 * 60)
    }

    @Test func polygonDefaultsAndLabelSizes() throws {
        let e = try editor()
        e.settings.value.polygonColor = .blue
        e.settings.value.polygonDash = .dashed
        e.settings.value.polygonFill = 0.4
        e.settings.value.labelSize = 20
        e.tool = .polygon
        for v in [Vec2(0, 0), Vec2(3, 0), Vec2(1, 2), Vec2(0, 0)] {
            let p = e.viewport.toScreen(v)
            e.mouseDown(at: p, clickCount: 1, shift: false, panning: false); e.mouseUp(at: p)
        }
        let poly = try #require(e.sketch.objects.first { $0.kind == .polygon })
        #expect(poly.style.color == .blue && poly.style.fillOpacity == 0.4 && poly.style.lineWidth == 0)
        #expect(e.sketch.objects.filter { $0.kind == .line }.allSatisfy { $0.style.dash == .dashed && $0.style.color == .blue && $0.style.lineWidth == Style.standardWidth })
        #expect(e.sketch.objects.filter { $0.kind == .point }.allSatisfy { $0.label.fontSize == 20 } && e.commonLabelSize == 20)
        e.setAllLabelSizes(12)
        #expect(e.commonLabelSize == 12 && e.prefs.labelSize == 20)
        e.settings.value.polygonColor = .red
        e.rememberPolygonStyle(poly.id)
        #expect(e.prefs.polygonColor == .blue && e.prefs.polygonDash == .dashed)
    }

    /// 靠近画面右上角单击：整格挪回来，网格完整地在画面里
    @Test func gridStaysInsideTheView() throws {
        let e = try makeEditor("P = (0, 0)")
        e.tool = .grid
        let p = CGPoint(x: e.viewSize.width - 40, y: 40)
        e.mouseDown(at: p, clickCount: 1, shift: false, panning: false); e.mouseUp(at: p)
        guard case .grid(let g)? = e.sketch.objects.last?.definition else { Issue.record("没有网格"); return }
        let vp = e.viewport
        #expect(g.hi.x <= vp.worldMax.x + 1e-9 && g.hi.y <= vp.worldMax.y + 1e-9 && g.lo.x >= vp.worldMin.x - 1e-9 && g.lo.y >= vp.worldMin.y - 1e-9)
    }
}
