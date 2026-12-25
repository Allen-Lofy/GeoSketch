import AppKit
import Foundation
import SwiftUI
import GeoKernel
import Testing
@testable import GeoSketch

@MainActor
@Suite(.serialized)
struct ProblemTests {
    /// 把 XML 装成 .docx
    private func docx(_ body: String, numbering: String? = nil, pictures: [String: Data] = [:]) throws -> Data {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: dir) }
        func put(_ name: String, _ d: Data) throws {
            let u = dir.appendingPathComponent(name)
            try FileManager.default.createDirectory(at: u.deletingLastPathComponent(), withIntermediateDirectories: true)
            try d.write(to: u)
        }
        try put("word/document.xml", Data("<?xml version=\"1.0\"?><w:document><w:body>\(body)</w:body></w:document>".utf8))
        if let numbering { try put("word/numbering.xml", Data("<w:numbering>\(numbering)</w:numbering>".utf8)) }
        for (n, d) in pictures { try put("word/media/" + n, d) }
        try put("word/_rels/document.xml.rels", Data(("<Relationships>" + pictures.keys.map { "<Relationship Id=\"r\($0)\" Target=\"media/\($0)\"/>" }.joined() + "</Relationships>").utf8))
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/usr/bin/zip"); p.arguments = ["-qr", "a.docx", "word"]; p.currentDirectoryURL = dir
        try p.run(); p.waitUntilExit()
        return try Data(contentsOf: dir.appendingPathComponent("a.docx"))
    }
    private func p(_ s: String) -> String { "<w:p><w:r><w:t xml:space=\"preserve\">\(s)</w:t></w:r></w:p>" }
    private func blip(_ n: String) -> String { "<w:p><w:r><mc:AlternateContent><mc:Choice><w:drawing><wp:inline><a:graphic><pic:pic><pic:blipFill><a:blip r:embed=\"r\(n)\"/></pic:blipFill></pic:pic></a:graphic></wp:inline></w:drawing></mc:Choice><mc:Fallback><w:pict><v:imagedata r:id=\"r\(n)\"/></w:pict></mc:Fallback></mc:AlternateContent></w:r></w:p>" }
    private func png(_ w: Int, _ h: Int) -> Data {
        let r = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: w, pixelsHigh: h, bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
        return r.representation(using: .png, properties: [:])!
    }

    @Test func wordFormulas() throws {
        func m(_ s: String) -> String { "<m:r><m:t>\(s)</m:t></m:r>" }
        func tex(_ s: String) throws -> String { OMML.latex(try MiniXML.parse("<m:oMath>\(s)</m:oMath>")) }
        #expect(try tex("<m:f><m:num>\(m("𝑥"))</m:num><m:den>\(m("2"))</m:den></m:f>") == "\\frac{x}{2}")
        #expect(try tex("<m:sSup><m:e>\(m("x"))</m:e><m:sup>\(m("2"))</m:sup></m:sSup>\(m("+sinθ≤π"))") == "x^{2}+\\sin \\theta\\le\\pi ")
        #expect(try tex("<m:rad><m:radPr><m:degHide m:val=\"1\"/></m:radPr><m:deg/><m:e>\(m("3"))</m:e></m:rad>") == "\\sqrt{3}")
        #expect(try tex("<m:d><m:dPr><m:begChr m:val=\"{\"/><m:endChr m:val=\"\"/></m:dPr><m:e><m:eqArr><m:e>\(m("x&=1"))</m:e><m:e>\(m("y&=2"))</m:e></m:eqArr></m:e></m:d>".replacingOccurrences(of: "&", with: "&amp;")) == "\\left\\{\\begin{aligned}x&=1\\\\y&=2\\end{aligned}\\right.")
        #expect(try tex("<m:acc><m:accPr><m:chr m:val=\"⃗\"/></m:accPr><m:e>\(m("AB"))</m:e></m:acc>") == "\\overrightarrow{AB}")
        #expect(try tex("<m:nary><m:naryPr><m:chr m:val=\"∑\"/></m:naryPr><m:sub>\(m("i=1"))</m:sub><m:sup>\(m("n"))</m:sup><m:e>\(m("i"))</m:e></m:nary>") == "\\sum_{i=1}^{n} i")
        #expect(try tex(m("2acosB=sinθ")) == "2a\\cos B=\\sin \\theta ")
        #expect(try tex(m("△ABC的面积")) == "\\triangle ABC\\text{的面积}")
        // 每一个都排得出来
        for s in ["\\left\\{\\begin{aligned}x&=1\\\\y&=2\\end{aligned}\\right.", "\\triangle ABC\\text{的面积}", "x^{2}+\\sin \\theta\\le\\pi", "^{\\circ}", "60^{\\circ}"] {
            #expect(LatexRenderer.shared.item(s, size: 16, color: .black, display: false).errorText == nil, "\(s)")
        }
    }

    @Test func problemsFromWord() throws {
        let sup = "<w:p><w:r><w:t>2. 已知 x</w:t></w:r><w:r><w:rPr><w:vertAlign w:val=\"superscript\"/></w:rPr><w:t>2</w:t></w:r><w:r><w:t>=4，</w:t></w:r><m:oMath><m:r><m:t>y=1</m:t></m:r></m:oMath><m:oMath><m:r><m:t>z</m:t></m:r></m:oMath></w:p>"
        let ole = "<w:p><w:r><w:t>3．求</w:t></w:r><w:r><w:object><v:shape><v:imagedata r:id=\"ra.wmf\"/></v:shape><o:OLEObject ProgID=\"Equation.DSMT4\"/></w:object></w:r></w:p>"
        let d = try docx(p("期中试卷") + p("一、选择题") + p("1、如图，AB=3.14，价格 $5") + blip("a.png") + p("A. 1") + sup + p("解：") + p("1. 先算") + p("5. 再算") + ole + p("二、解答题") + p("1. 新的一节") + "<w:p><w:del><w:r><w:t>删掉的</w:t></w:r></w:del></w:p>",
                         pictures: ["a.png": png(200, 100), "a.wmf": Data([0xD7, 0xCD, 0xC6, 0x9A])])
        let r = try DocxText.read(d)
        #expect(r.problems.map(\.title) == ["第 1 题", "第 2 题", "第 3 题", "第 1 题"] && r.lostFormulas == 1)
        #expect(r.problems[0].text == "1、如图，AB=3.14，价格 \\$5\n\nA. 1" && r.problems[0].pictures.count == 1)
        #expect(r.problems[1].text == "2. 已知 $x^{2}$=4，$y=1$ $z$\n解：\n1. 先算\n5. 再算")
        #expect(r.problems[2].text == "3．求〔公式〕" && r.problems[2].pictures.isEmpty && r.problems[3].text == "1. 新的一节")

        // 自动编号，和“例 1”“变式”
        let num = "<w:abstractNum w:abstractNumId=\"7\"><w:lvl w:ilvl=\"0\"><w:start w:val=\"1\"/><w:numFmt w:val=\"decimal\"/><w:lvlText w:val=\"%1.\"/></w:lvl><w:lvl w:ilvl=\"1\"><w:start w:val=\"1\"/><w:numFmt w:val=\"upperLetter\"/><w:lvlText w:val=\"%2.\"/></w:lvl></w:abstractNum><w:num w:numId=\"3\"><w:abstractNumId w:val=\"7\"/></w:num>"
        func n(_ s: String, _ l: Int) -> String { "<w:p><w:pPr><w:numPr><w:ilvl w:val=\"\(l)\"/><w:numId w:val=\"3\"/></w:numPr></w:pPr><w:r><w:t>\(s)</w:t></w:r></w:p>" }
        let auto = try DocxText.read(docx(n("甲", 0) + n("选项", 1) + n("选项", 1) + n("乙", 0) + n("选项", 1), numbering: num)).problems
        #expect(auto.map(\.text) == ["1. 甲\nA. 选项\nB. 选项", "2. 乙\nA. 选项"])
        let words = try DocxText.read(docx(p("【例1】甲") + p("1. 小步") + p("变式 1-2 乙") + p("第3题 丙"))).problems
        #expect(words.map(\.title) == ["例 1", "变式 1-2", "第 3 题"] && words[0].text.contains("小步"))
        // 没有题号：整篇一道。不是 Word 文档：报错
        #expect(try DocxText.read(docx(p("设函数") + p("求值"))).problems == [.init(title: "题目", text: "设函数\n求值", pictures: [])])
        #expect(throws: (any Error).self) { try DocxText.read(Data("abc".utf8)) }
        for k in stride(from: 0, to: d.count, by: 37) { var j = d; j[k] ^= 0x5A; _ = try? DocxText.read(j) }   // 坏文件不崩溃
    }

    @Test func eachProblemGetsABoard() throws {
        ProblemFeature.on = true; defer { ProblemFeature.on = false }
        let e = try makeEditor("")
        let undo = UndoManager(); undo.groupsByEvent = false; e.undoManager = undo
        var opened: [Sketch] = []
        e.openBoard = { opened.append($0) }
        let list = [DocxText.Problem(title: "第 1 题", text: "1. 甲", pictures: [png(200, 100), Data([1, 2])]), .init(title: "第 2 题", text: "2. 乙", pictures: [])]
        undo.beginUndoGrouping(); e.importProblems(list); undo.endUndoGrouping()
        #expect(e.sketch.problem == "1. 甲" && e.showsProblem && e.sketch.objects.map(\.kind) == [.image] && opened.map(\.problem) == ["2. 乙"])
        #expect(e.status.message?.contains("1 张图") == true)
        undo.undo()
        #expect(e.sketch.problem == nil && e.sketch.objects.isEmpty && !e.showsProblem)
        undo.redo()
        #expect(e.sketch.problem == "1. 甲")
        // 已经有内容的画板不动，都开新的
        e.importProblems(list)
        #expect(opened.count == 3 && e.sketch.objects.count == 1)
        // 改字、存盘再读
        undo.beginUndoGrouping(); e.setProblem("  \n"); undo.endUndoGrouping()
        #expect(e.sketch.problem == nil)
        undo.undo()
        let back = try JSONDecoder().decode(Sketch.self, from: JSONEncoder().encode(e.sketch))
        #expect(back.problem == "1. 甲")
        #expect(try JSONDecoder().decode(Sketch.self, from: Data("{}".utf8)).problem == nil && !String(decoding: JSONEncoder().encode(Sketch()), as: UTF8.self).contains("problem"))
        // 三维画板
        let sp = SpaceEditorModel(document: .fresh3D()); let u2 = UndoManager(); u2.groupsByEvent = false; sp.undoManager = u2
        u2.beginUndoGrouping(); sp.setProblem("三棱锥"); u2.endUndoGrouping()
        #expect(sp.showsProblem && sp.sketch.problem == "三棱锥")
        u2.undo()
        #expect(sp.sketch.problem == nil)
    }

    /// 题目功能收着的时候：选 Word 只把图放进来，已有的题目不显示也不丢
    @Test func hiddenFeature() throws {
        #expect(!ProblemFeature.on)
        let e = try makeEditor("")
        func put(_ d: Data) throws -> Bool {
            let u = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".docx")
            try d.write(to: u); defer { try? FileManager.default.removeItem(at: u) }
            return Clipboard.importFile(u, into: e)
        }
        #expect(try put(docx(p("1. 甲") + blip("a.png") + blip("b.png"), pictures: ["a.png": png(200, 100), "b.png": png(90, 90), "c.wmf": Data([1, 2, 3])])))
        #expect(e.wordImport == nil && e.sketch.problem == nil && e.sketch.objects.map(\.kind) == [.image, .image] && e.status.message?.contains("2 张图，还有 1 张") == true)
        // 并排，不互相盖住
        let boxes = e.sketch.objects.compactMap { o -> ClosedRange<Double>? in if case .image(let i) = o.definition { return i.lo.x...i.hi.x }; return nil }
        #expect(boxes.count == 2 && !boxes[0].overlaps(boxes[1]))
        #expect(try !put(docx(p("1. 甲"))) && e.status.message?.contains("文字暂时不能导入") == true)
        e.setProblem("题")
        #expect(!e.showsProblem && e.sketch.problem == "题")
    }

    /// 外接圆加一个辅助点 D：单击 A、B、C，D 自动摆在相同的相对位置
    @Test func helperPointsAreNotClicked() throws {
        let store = PluginStore.shared, before = (store.mine.tools, store.currentID), ws = WorkspaceStore.shared, w0 = (ws.state, ws.currentID)
        defer { store.changeMine { $0 = before.0 }; store.currentID = before.1; ws.replace(w0.0, current: w0.1) }
        store.changeMine { $0 = [] }
        let e = try makeEditor("A = (0, 0)\nB = (2, 0)\nD = (1, 1)\ns = segment(A, D)\nu = segment(B, D)")
        e.selection = Set(e.sketch.objects.filter { ["s", "u"].contains($0.name) }.map(\.id))
        e.makeToolFromSelection()
        var t = try #require(store.mine.tools.first)
        #expect(t.choices().map(\.name) == ["A", "B", "D"] && t.choices().allSatisfy(\.on) && t.placed == nil)
        t.setInput("D", false)
        #expect(t.inputs == ["A", "B"] && t.placed == ["D"])
        store.changeMine { $0 = [t] }
        #expect(e.hint.contains("0/2"))
        // 示例里 AB 向右长 2；这次向上长 4：D 转 90°、放大一倍
        for v in [Vec2(-3, -2), Vec2(-3, 2)] { let q = e.viewport.toScreen(v); e.mouseDown(at: q, clickCount: 1, shift: false, panning: false); e.mouseUp(at: q) }
        let free = e.sketch.objects.filter { $0.kind == .point }.suffix(3).compactMap { e.geometry[$0.id]?.asPoint }
        #expect(e.pending.isEmpty && free.contains { $0.distance(to: Vec2(-5, 0)) < 0.05 }, "\(free)")
        // 存成插件文件再读回来
        var f = Plugin(name: "x"); f.tools = [t]
        #expect(try Plugin.read(f.file()).tools == [t] && String(decoding: f.file(), as: UTF8.self).contains("\"format\" : 3"))
        // 勾回来；至少留一个
        t.setInput("D", true)
        #expect(t.inputs == ["A", "B", "D"] && t.placed == nil)
        for n in ["A", "B", "D"] { t.setInput(n, false) }
        #expect(t.inputs == ["D"] && t.placed == ["A", "B"])
        // 没写进 inputs 也没写成辅助点的，照旧报错
        t.placed = ["A"]
        #expect(throws: Plugin.Failure.self) { try t.objects() }
    }
}

/// 题目栏、导入弹窗、工具属性栏都排得出来。设了 GEOSKETCH_SHOTS=目录 就顺便存成图片，给人看
@MainActor
@Suite(.serialized)
struct ProblemViewTests {
    private func render(_ name: String, _ size: CGSize, _ view: some View) throws {
        let h = NSHostingView(rootView: view.frame(width: size.width, height: size.height).background(Color(nsColor: .windowBackgroundColor)).environment(\.colorScheme, .light))
        h.frame = CGRect(origin: .zero, size: size)
        let w = NSWindow(contentRect: h.frame, styleMask: [.borderless], backing: .buffered, defer: false)   // 不显示出来
        w.appearance = NSAppearance(named: .aqua)
        w.contentView = h
        h.layoutSubtreeIfNeeded()
        RunLoop.main.run(until: Date().addingTimeInterval(0.3))
        let r = try #require(h.bitmapImageRepForCachingDisplay(in: h.bounds))
        h.cacheDisplay(in: h.bounds, to: r)
        if let dir = ProcessInfo.processInfo.environment["GEOSKETCH_SHOTS"] { try r.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: dir + "/\(name).png")) }
    }

    @Test func viewsLayOut() throws {
        ProblemFeature.on = true; defer { ProblemFeature.on = false }
        let text = "1. 如图，在 $\\triangle ABC$ 中，角 $A,B,C$ 的对边分别为 $a,b,c$，已知 $a\\cos B+b\\cos A=\\frac{c}{2\\cos C}$，且 $c=\\sqrt{7}$。\n（1）求角 $C$ 的大小；\n（2）若 $\\triangle ABC$ 的面积为 $\\frac{3\\sqrt{3}}{2}$，求 $\\triangle ABC$ 的周长。\n$$\\left\\{\\begin{aligned}x+y&=1\\\\x-y&=3\\end{aligned}\\right.$$"
        let e = try makeEditor("A = (0, 0)\nB = (3, 0)\nD = (1, 2)\ns = polygon(A, B, D)")
        try render("空", CGSize(width: 310, height: 420), ProblemPanel(host: e, importWord: {}))
        e.setProblem(text)
        try render("题目", CGSize(width: 310, height: 620), ProblemPanel(host: e, importWord: {}))
        let list = [DocxText.Problem(title: "第 1 题", text: text, pictures: [Data()]), .init(title: "第 2 题", text: "2. 已知圆 $x^{2}+y^{2}=4$，直线 $l:y=kx+1$ 与圆交于 $M,N$ 两点。", pictures: []), .init(title: "第 3 题", text: "3. 解不等式 〔公式〕。", pictures: [])]
        try render("导入", CGSize(width: 500, height: 520), WordImportSheet(editor: e, word: WordImport(name: "周测.docx", result: .init(problems: list, lostFormulas: 1))))
        let store = PluginStore.shared, before = (store.mine.tools, store.currentID), ws = WorkspaceStore.shared, w0 = (ws.state, ws.currentID)
        defer { store.changeMine { $0 = before.0 }; store.currentID = before.1; ws.replace(w0.0, current: w0.1) }
        store.changeMine { $0 = [] }
        e.selection = Set(e.sketch.objects.filter { $0.name == "s" }.map(\.id))
        e.makeToolFromSelection()
        store.changeMine { $0[0].setInput("D", false) }
        try render("工具", CGSize(width: 290, height: 620), Form { CustomToolSection(editor: e) }.formStyle(.grouped))
    }

    /// 一张画板也有标签栏；用户关掉以后不再打开
    @Test func tabBarShows() async throws {
        let d = UserDefaults.standard, key = BoardTabs.hiddenKey, old = d.object(forKey: key)
        defer { d.set(old, forKey: key) }
        d.removeObject(forKey: key)
        func window() async throws -> NSWindow {
            let w = NSWindow(contentRect: CGRect(x: -9000, y: -9000, width: 600, height: 400), styleMask: [.titled, .resizable], backing: .buffered, defer: false)
            w.isReleasedWhenClosed = false
            BoardTabs.adopt(w)   // 和真的一样：先放进内容，后显示
            w.orderBack(nil)     // 在屏幕外面
            try await Task.sleep(for: .milliseconds(400))
            return w
        }
        let w = try await window()
        #expect(w.tabGroup?.isTabBarVisible == true)
        w.toggleTabBar(nil)
        BoardTabs.remember(w)
        #expect(d.bool(forKey: key))
        w.close()
        let v = try await window()
        #expect(v.tabGroup?.isTabBarVisible != true)
        v.toggleTabBar(nil)
        BoardTabs.remember(v)
        #expect(!d.bool(forKey: key))
        v.toggleTabBar(nil)
        v.close()
    }
}
