import AppKit
import Testing
import GeoKernel
@testable import GeoSketch

@MainActor
@Suite struct Batch23 {
    private let base = """
        A = (0,0)
        B = (4,0)
        C = (4,3)
        D = (0,3)
        s = segment(A,B)
        l = line(A,C)
        r = ray(B,D)
        k = circle(A,B)
        h = circle(B,C)
        M = midpoint(A,B)
        """
    private func entry(_ items: [MenuEntry], _ title: String) throws -> MenuEntry {
        try #require(items.flattened.first { $0.title.hasPrefix(title) }, "\(title) 不在 \(items.map(\.title))")
    }

    private func run(_ items: [MenuEntry], _ title: String) throws {
        let item = try entry(items, title)
        guard item.enabled, case .action(let fire) = item.kind else { Issue.record("无法执行 \(title)"); return }
        fire()
    }

    private func menu(_ e: EditorModel, _ names: String) -> [MenuEntry] {
        e.selection = []
        for name in names { e.selection.insert(e.id(String(name))) }
        return e.contextMenu(at: e.point(-8, -4))
    }

    @Test func constructionAndUndo() throws {
        let e = try makeEditor(base)
        let undo = UndoManager()
        undo.groupsByEvent = false
        e.undoManager = undo
        let cases: [(String, String, ObjectKind)] = [
            ("A","测量坐标",.text), ("AB","连线段",.line), ("AB","过两点作直线",.line),
            ("AB","射线",.line), ("AB","向量",.line), ("AB","以 A 为圆心",.circle),
            ("ABC","作三角形",.polygon), ("ABC","过三点作圆",.circle), ("ABC","标 ∠",.angle),
            ("ABCD","作多边形",.polygon), ("ABCD","依次连线",.line),
            ("s","中点",.point), ("s","垂直平分线",.line), ("s","以此为直径",.circle),
            ("s","标出长度",.text), ("s","3 等分",.point), ("l","在此取一点",.point),
            ("r","在此取一点",.point), ("lr","交点",.point), ("lr","角平分线",.line), ("lr","标夹角",.angle),
            ("Cs","过点作垂线",.line), ("Cs","过点作平行线",.line), ("Cs","垂足",.point),
            ("Cs","关于此线",.point), ("Cs","测点到线",.text), ("k","正5边形",.polygon),
            ("kC","过点作切线",.line), ("kl","交点",.point), ("kh","交点",.point)
        ]
        for (names, title, kind) in cases {
            let before = e.sketch.objects
            let items = menu(e, names)
            undo.beginUndoGrouping()
            try run(items, title)
            undo.endUndoGrouping()
            let made = e.sketch.objects.dropFirst(before.count)
            #expect(made.contains { $0.kind == kind && !$0.hidden && e.geometry[$0.id] != .undefined }, "\(names) \(title)")
            #expect(e.sketch.isWellFormed)
            undo.undo()
            #expect(e.sketch.objects == before, "\(names) \(title)")
        }
    }

    @Test func useSelection() throws {
        let e = try makeEditor(base)
        let m = e.contextMenu(at: e.point(3, 0))
        #expect(m.first?.title == "线段 AB" && m.first?.enabled == false)
        #expect(m.filter { !$0.title.isEmpty }.count <= 14)
        #expect(m.contains { $0.title.hasPrefix("垂直平分线") })
        #expect(!m.contains { $0.title == "颜色" })
        for t in ["等长标记","设长度","图形变换","样式","标签","更多操作","删除"] { _ = try entry(m, t) }
        try run(m, "以此为边")
        guard case .valuePrompt(let prompt) = e.activeSheet else { Issue.record("应询问边数"); return }
        e.commitValuePrompt(prompt, value: "4")
        guard case .polygon(let points) = e.sketch.objects.last?.definition else { Issue.record("应作出正方形"); return }
        #expect(Array(points.prefix(2)) == [e.id("A"), e.id("B")] && points.count == 4)
        e.document.sketch[e.id("B")]?.definition = .freePoint(x: 0, y: 6)
        let vertices = points.compactMap { e.geometry[$0]?.asPoint }
        #expect(vertices.count == 4)
        for i in vertices.indices { #expect(abs(vertices[i].distance(to: vertices[(i+1)%vertices.count]) - 6) < 1e-8) }
        let fixed = try entry(menu(e, "M"), "设坐标")
        #expect(!fixed.enabled && fixed.title.contains("M"))
        try run(menu(e, "A"), "过此点作平行线")
        #expect(e.tool == .parallel && e.pending == [e.id("A")])
        #expect(e.stepBack())
        e.tool = .select
        try run(menu(e, "s"), "平移")
        #expect(e.tool == .translate && e.transformSources == [e.id("s")])
        e.tool = .select
        try run(menu(e, "s"), "旋转")
        #expect(e.tool == .rotate && e.transformSources == [e.id("s")])
    }

    @Test func objectSpecific() throws {
        let e = try makeEditor(base)
        let a = e.id("A"), b = e.id("B"), c = e.id("C")
        let rows: [(Definition,[String])] = [
            (.angleMark(a:a, vertex:b, c:c, radius:20), ["显示度数","角平分线","直角符号","弧的条数"]),
            (.function(expr:"x^2-1",xMin:nil,xMax:nil), ["编辑式子","零点","极值","与 x 轴","在此取一点"]),
            (.axes(AxesSpec()), ["刻度和间距","显示网格","显示数字"]),
            (.grid(GridSpec(origin:.zero)), ["刻度和间距","显示网格"]),
            (.slider(value:2,min:0,max:10,step:1,x:1,y:2), ["播放动画","范围和步长","动画方向"]),
            (.image(ImageSpec(center:.zero,width:3,height:2,data:Data())), ["编辑图片","角度","锁定当描图"]),
            (.text(x:0,y:0), ["编辑文本","字号","颜色"]),
            (.ink(InkSpec(points:[.zero,Vec2(1,1)])), ["颜色","粗细"]),
            (.button(ButtonSpec(action:.toggle(targets:[a]))), ["删除","更多操作"])
        ]
        for (def, titles) in rows {
            let id = e.document.sketch.add(def)
            e.selection = [id]
            let items = e.contextMenu(at: e.point(-8,-4))
            for title in titles { _ = try entry(items, title) }
            if case .angleMark = def { try run(items, "显示度数"); #expect(e.sketch[id]?.label.visible == true) }
            if case .grid = def { try run(items,"显示网格"); #expect(e.sketch[id]?.definition != def) }
            if case .text = def { try run(items,"编辑文本"); #expect(e.editRequest != nil) }
            e.document.sketch.objects.removeLast()
        }
    }

    @Test func spatial() throws {
        let e = SpaceEditorModel(document: SketchDocument.fresh3D())
        e.viewSize = CGSize(width: 800,height: 600)
        #expect(e.paste("A = point3(0,0,0)\nB = point3(4,0,0)\ns = segment3(A,B)"))
        let s = try #require(e.scene.objects.first { $0.name == "s" })
        e.selection = [s.id]
        let items = e.contextMenu(at: .zero)
        #expect(items.first?.title == "线段 AB")
        _ = try entry(items, "样式")
        let undo = UndoManager()
        undo.groupsByEvent = false
        e.undoManager = undo
        let old = e.scene.objects
        undo.beginUndoGrouping()
        try run(items, "中点")
        undo.endUndoGrouping()
        guard case .midpoint = e.scene.objects.last?.definition else { Issue.record("未生成空间中点"); return }
        undo.undo()
        #expect(e.scene.objects == old)
    }

    @Test func tipsFollowKeys() {
        for tool in Tool.allCases { #expect((1...25).contains(tool.help.summary.count), "\(tool.title)") }
        for tool in SpaceTool.allCases { #expect((1...25).contains(tool.briefUsage.count), "\(tool.title)") }
        let store = ShortcutStore(defaults:scratchDefaults())
        func key() -> String { ToolCard(.segment, shortcuts: store).key }
        let original = key(), custom = KeyCombo("j", [.option,.shift])
        #expect(store.assign(custom, to:.tool(.segment), replacing:true) == .done)
        #expect(key() == custom.display)
        store.assign(nil, to:.tool(.segment))
        #expect(key().isEmpty)
        store.restoreAll()
        #expect(key() == original)
        #expect(AppSettings(merging:[:]).toolCards)
        #expect(!AppSettings(merging:["toolCards":false]).toolCards)
    }
}
