import AppKit
import SwiftUI
import Testing
@testable import GeoKernel
@testable import GeoSketch

/// 整块画板的样式：在编辑器里换、新画的跟着、设置里存
@MainActor @Suite struct BoardStyles {
    private let black = RGBA(0, 0, 0)
    private func draw(_ e: EditorModel, _ t: Tool, _ pts: [Vec2]) {
        e.tool = t
        for p in pts { let q = e.viewport.toScreen(p); e.mouseDown(at: q, clickCount: 1, shift: false, panning: false); e.mouseUp(at: q) }
    }

    @Test func switchingAndUndo() throws {
        let e = try makeEditor("A = (0,0)\nB = (4,0)\nf = function(\"x^2\")\ns = segment(A,B)")
        let undo = UndoManager(); undo.groupsByEvent = false; e.undoManager = undo
        let before = e.sketch
        undo.beginUndoGrouping(); e.applyStyle("print"); undo.endUndoGrouping()
        #expect(e.boardStyle.id == "print" && e.sketch.objects.allSatisfy { $0.kind == .point ? !$0.style.showDot : $0.style.color == black })
        undo.undo()
        #expect(e.sketch == before && e.boardStyle.id == StylePreset.plainID)
        e.applyStyle("没有这套")
        #expect(e.sketch == before)
    }

    /// 工具画的、脚本作的、粘贴的；多边形的边和填充
    @Test func newObjectsFollowTheBoard() throws {
        let e = try makeEditor("O = (9,9)")
        e.settings.value.snapGrid = false
        e.applyStyle("print")
        draw(e, .polygon, [Vec2(0, 0), Vec2(3, 0), Vec2(1, 2), Vec2(0, 0)])
        let p = try #require(e.sketch.objects.last { $0.kind == .polygon }), edges = e.edges(ofPolygon: p.id).compactMap { e.sketch[$0]?.style }
        #expect(p.style.fillOpacity == 0 && p.style.lineWidth == 0 && edges.count == 3 && edges.allSatisfy { $0.color == black && $0.lineWidth == 1.6 })
        #expect(e.runInput("k = circle(O, 2)") || e.runInput("k = circleRadius(O, \"2\")"))
        #expect(e.sketch.objects.last?.style.color == black && e.sketch.objects.last?.style.lineWidth == 1.6)
        #expect(e.sketch.objects.filter { $0.kind == .point }.allSatisfy { !$0.style.showDot })
        let f = Clipboard.Fragment(objects: [GeoObject(name: "Z", definition: .freePoint(x: 4, y: 4))])
        #expect(Clipboard.insert(f, into: e) && e.sketch.objects.last?.style.showDot == true)
        // 换回彩色：多边形的边回到设置里的颜色
        e.applyStyle(StylePreset.plainID)
        #expect(e.edges(ofPolygon: p.id).allSatisfy { e.sketch[$0]?.style.color == e.prefs.polygonColor } && e.sketch[p.id]?.style.fillOpacity == e.prefs.polygonFill)
    }

    /// 在画板上关掉圆点、改全部字号、“以后都这样”：记进这块画板的样式
    @Test func boardTweaks() throws {
        let e = try makeEditor("A = (0,0)\nB = (4,0)\ns = segment(A,B)")
        e.applyStyle("projector")
        e.setDots(false); e.setAllLabelSizes(33)
        e.perform("点") { $0.add(.freePoint(x: 1, y: 1)) }
        let q = try #require(e.sketch.objects.last)
        #expect(!q.style.showDot && q.label.fontSize == 33 && e.prefs.pointDots && !e.showsDots)
        e.edit([e.id("s")], action: "粗") { $0.style.lineWidth = 6; $0.style.dash = .dashed }
        e.rememberStyle(e.id("s"))
        #expect(e.boardStyle[.line].width == 6 && e.prefs.style("projector")?[.line].width == 6 && e.prefs.isStyleModified("projector") && e.prefs.creationStyles.line == nil)
        e.resetStyle(.line)
        #expect(!e.prefs.isStyleModified("projector") && e.boardStyle[.line] == StylePreset.projector[.line])
        // 再点一次：回到存着的那套
        e.applyStyle("projector")
        #expect(e.sketch.look?.preset == .projector)
    }

    @Test func savingFromTheBoard() throws {
        let e = try makeEditor("A = (0,0)\nB = (4,0)\nC = (1,3)\ns = segment(A,B) [color=#15803D, width=3]\nt = segment(B,C) [color=#15803D, width=3]\nu = segment(A,C)\nk = circle(A,B) [dash=dashed]")
        let id = e.saveBoardStyle(), p = try #require(e.prefs.style(id))
        #expect(p.name == "我的样式" && p[.line].width == 3 && p[.line].color?.hex == "15803D" && p[.circle].dash == .dashed && p[.curve] == Look())
        let n = try makeEditor("A = (0,0)\nB = (4,0)\ns = segment(A,B)")
        n.settings.value = e.settings.value
        n.applyStyle(id)
        #expect(n.sketch.objects.last?.style.lineWidth == 3)
    }

    @Test func settings() throws {
        var s = AppSettings()
        #expect(s.styles == StylePreset.builtins && s.freshLook == nil)
        let id = s.newStyle(from: .print), two = s.newStyle(from: .print)
        #expect(s.style(id)?.name == "试卷 副本" && s.style(two)?.name == "试卷 副本 2" && s.styles.count == 6)
        s.newLook = id
        #expect(s.freshLook?.preset.id == id)
        var p = StylePreset.color; p[.line].width = 3; s.saveStyle(p)
        #expect(s.isStyleModified("color"))
        let back = AppSettings(merging: AppSettings.dictionary(s)!)
        #expect(back == s)
        s.removeStyle(id); s.removeStyle("color")
        #expect(s.newLook == "color" && !s.isStyleModified("color") && s.freshLook == nil)
        // 写坏的
        let bad = AppSettings(merging: ["newLook": "没有", "stylePresets": [["id": "a", "name": "", "looks": ["line": ["width": 999], "x": [:]]], ["id": "a", "name": "重复", "looks": [:]]]])
        #expect(bad.newLook == "color" && bad.stylePresets.count == 1 && bad.style("a")?[.line].width == 20 && bad.style("a")?.name == "我的样式")
    }

    /// 自带模板换来换去都能还原
    @Test func templatesRoundTrip() {
        let base = AppSettings().baseStyle
        for t in BuiltinTemplates.all where !t.isSpace {
            var s = t.asSketch
            let old = s
            for p in StylePreset.builtins.dropFirst() { s.apply(p, base: base) }
            s.apply(.color, base: base)
            #expect(s == old, "\(t.name)")
        }
    }

    @Test func samplesParse() {
        for graph in [false, true] {
            let s = StyleSample.sketch(.color, base: AppSettings().baseStyle, graph: graph)
            #expect(s.objects.count > 4 && Solver.evaluate(s).values.allSatisfy { $0 != .undefined })
        }
    }

    @Test func scaling() {
        var p = StylePreset.color
        p.scaleWidths(1.5, base: .color); p.scalePoints(2, base: .color)
        #expect(p[.line].width == 3 && p[.curve].width == 3.9 && p[.point].size == 9 && p[.area] == Look())
        p.noFill()
        #expect(p[.polygon].fill == 0 && p[.angle].fill == 0)
        p.recolor(black)
        #expect(StyleClass.allCases.filter { $0 != .grid }.allSatisfy { p[$0].color == black })
        p.recolor(nil)
        #expect(p[.line].color == nil && p[.line].width == 3)
    }

    @Test func pictures() throws {
        guard let dir = ProcessInfo.processInfo.environment["SHOTS"] else { return }
        func shot(_ v: some View, _ size: CGSize, _ name: String, dark: Bool = false) throws {
            let h = NSHostingView(rootView: v.frame(width: size.width, height: size.height).background(Color(nsColor: .windowBackgroundColor)))
            h.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
            h.frame = CGRect(origin: .zero, size: size)
            let w = NSWindow(contentRect: h.frame, styleMask: [.borderless], backing: .buffered, defer: false)
            w.appearance = h.appearance; w.contentView = h
            h.layoutSubtreeIfNeeded()
            RunLoop.main.run(until: Date().addingTimeInterval(0.4))
            let rep = try #require(h.bitmapImageRepForCachingDisplay(in: h.bounds))
            h.cacheDisplay(in: h.bounds, to: rep)
            try #require(rep.representation(using: .png, properties: [:])).write(to: URL(fileURLWithPath: dir + "/" + name + ".png"))
        }
        let e = try makeEditor("A = (0,0)\nB = (4,0)\ns = segment(A,B)")
        e.applyStyle("print")
        try shot(PropertiesView(editor: e), CGSize(width: 280, height: 620), "inspector")
        let st = SettingsStore(defaults: scratchDefaults(), live: false)
        st.value.newLook = "print"
        _ = st.value.newStyle(from: .handout, name: "九年级讲义")
        try shot(StylePane(settings: st), CGSize(width: 750, height: 760), "pane")
        try shot(StylePane(settings: st), CGSize(width: 750, height: 2600), "pane-long")
    }
}
