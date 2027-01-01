import AppKit
import SwiftUI
import Testing
import WebKit
@testable import GeoKernel
@testable import GeoSketch

/// 放在屏幕外面，不会被系统挪回来
final class HiddenWindow: NSWindow {
    override func constrainFrameRect(_ r: NSRect, to screen: NSScreen?) -> NSRect { r }
}

/// 重排界面：新老用户的默认、工具名字和搜索、从面板拖进工具栏
@MainActor @Suite struct LayoutTests {
    private func stored(_ d: [String: Any], in u: UserDefaults) { u.set(try! JSONSerialization.data(withJSONObject: d), forKey: SettingsStore.key) }

    @Test func newUserStartsSimple() {
        let u = scratchDefaults(), w = WorkspaceStore(defaults: u), s = SettingsStore(defaults: u, live: false)
        #expect(w.currentID == "builtin.standard" && s.value.toolbarMode == .folded && s.value.toolNames && !s.value.toolbarMotion)
        s.save()
        // 存过设置以后再打开，还是“标准”，不会当成老用户
        #expect(WorkspaceStore(defaults: u).currentID == "builtin.standard")
    }

    @Test func oldUsersKeepTheirToolbar() {
        // 0.5.4：没换过工作区，工具栏展开，顶栏按钮都在
        var old = AppSettings.dictionary(AppSettings())!
        old["toolNames"] = nil; old["toolbarFolded"] = false
        for k in ["toolbarHelp", "toolbarMotion"] { old[k] = true }
        let a = scratchDefaults(); stored(old, in: a)
        var s = SettingsStore(defaults: a, live: false).value
        #expect(!s.toolbarFolded && s.toolNames && !s.toolbarHelp && !s.toolbarMotion && s.toolbarExport)
        #expect(WorkspaceStore(defaults: a).currentID == "builtin.common")
        // 折叠过的：加上名字
        old["toolbarFolded"] = true; stored(old, in: a)
        s = SettingsStore(defaults: a, live: false).value
        #expect(s.toolbarFolded && s.toolNames)
        // 更早，还没有折叠这一项
        old["toolbarFolded"] = nil; stored(old, in: a)
        #expect(!SettingsStore(defaults: a, live: false).value.toolbarFolded)
        // 新版里自己放出来的按钮留着
        var now = AppSettings(); now.toolbarMotion = true; now.toolNames = false
        #expect(AppSettings(merging: AppSettings.dictionary(now)!) == now)
        // 选过别的工作区的不变
        let b = scratchDefaults(); b.set("builtin.solid", forKey: "toolWorkspace")
        #expect(WorkspaceStore(defaults: b).currentID == "builtin.solid")
    }

    @Test func catalogHasEveryToolOnce() {
        let all = Tool.catalog.flatMap(\.tools).filter { !$0.isPlugin }
        #expect(Set(all) == Set(Tool.allCases).subtracting([.select]) && all.count == Set(all).count)
        #expect(Tool.allCases.allSatisfy { !$0.shortName.isEmpty && $0.shortName.count <= 5 && !$0.shortName.contains("（") })
        #expect(Set(Tool.allCases.map(\.shortName)).count == Tool.allCases.count)
    }

    @Test func search() {
        func first(_ q: String) -> [Tool] { Tool.search(q).first?.tools ?? [] }
        #expect(first("外接圆").contains(.triangleCenters) && first("外接圆").contains(.circle3))
        #expect(first("中垂线") == [.perpBisector] && first("垂直平分线") == [.perpBisector])
        #expect(first("圆").first == .circle && first("LATEX") == [.text] && first("正方体") == [.solid])
        #expect(first("圆 半径").contains(.circleRadius) && !first("圆 半径").contains(.arc))
        #expect(Tool.search("没有这个").isEmpty && Tool.search("  ").count == Tool.catalog.count)
    }

    @Test func placingTools() {
        let w = WorkspaceStore(defaults: scratchDefaults()); w.currentID = "builtin.basic"
        func cells() -> [[String]] { w.current.layout.flatMap(\.groups) }
        w.place("solid", after: "segment")
        let i = cells().firstIndex { $0.contains("segment") }!
        #expect(cells()[i + 1] == ["solid"] && w.state.isModified("builtin.basic"))
        // 同组里的拿出来单独一格；已经在的只挪位置
        w.place("line", after: "solid")
        #expect(cells()[i + 2] == ["line"] && cells()[i] == ["segment", "ray"] && cells().flatMap { $0 }.filter { $0 == "line" }.count == 1)
        // 没拖到工具上：回默认的一栏；选择、不认识的、拖到自己身上不动
        w.place("slider")
        #expect(w.current.tools.contains("slider"))
        let before = w.current
        w.place("select", after: "point"); w.place("没有"); w.place("point", after: "point"); w.place("slider")
        #expect(w.current == before)
        w.change { $0.restore("builtin.basic") }
        #expect(w.current == .basic)
    }

    /// “标准”：双栏和单栏是同一批工具；加上“构造”“变换”两个菜单，除了网格、坐标轴什么都点得到
    @Test func standardAndMenus() {
        let w = ToolWorkspace.standard, menus = Tool.menus.flatMap(\.groups).flatMap { $0 }, bar = w.layout.flatMap(\.tools)
        #expect(w.layout.map(\.id) == ["s0a", "s0", "s4"] && w.layout[0].groups == [["trim"], ["select"]])
        #expect(w.layout[1].groups.count == 18 && Set(bar).count == bar.count)
        #expect(w.layout(single: true).flatMap(\.tools).sorted() == bar.sorted() && w.layout(single: false) == w.layout)
        #expect(Set(menus).count == menus.count && Set(menus.map(\.menuName)).count == menus.count && !Tool.menus.contains { $0.groups.joined().map(\.menuName).contains($0.title) })
        #expect(Set(menus.map(\.rawValue) + bar) == Set(Tool.allCases.map(\.rawValue)).subtracting(["grid", "frame"]))
        // 固定格不动，改过的自选同时用在单双栏
        var st = WorkspaceState()
        st.update(w.id) { $0.setLayout($0.layout) }
        #expect(!st.isModified(w.id))
        st.update(w.id) { $0.moveTool("arc", to: .pool) }
        #expect(st[w.id] == w && !st.isModified(w.id))
        st.update(w.id) { $0.moveTool("locus", to: .pool) }
        #expect(st.isModified(w.id) && st[w.id]!.layout(single: true).last?.groups == [["slider"], ["custom"]])
        #expect(st[w.id]!.layout(single: true).dropLast() == ToolWorkspace.standardSingle.dropLast())
        var s = AppSettings()
        s.toolbarMode = .single; #expect(s.toolbarFolds && s.toolbarMode == .single && AppSettings(merging: AppSettings.dictionary(s)!) == s)
        s.toolbarMode = .expanded; #expect(!s.toolbarFolds && !s.toolbarSingle)
    }

    /// 系统菜单里的图标：每个都画出来了，不是空白的
    @Test func menuIcons() throws {
        let tools = Tool.menus.flatMap(\.groups).flatMap { $0 }, sheet = NSImage(size: CGSize(width: 24 * tools.count, height: 24))
        for t in tools {
            let i = try #require(ToolMenuIcon.image(t)), rep = NSBitmapImageRep(cgImage: try #require(i.cgImage(forProposedRect: nil, context: nil, hints: nil)))
            let inked = (0..<rep.pixelsWide).reduce(0) { n, x in n + (0..<rep.pixelsHigh).filter { (rep.colorAt(x: x, y: $0)?.alphaComponent ?? 0) > 0.5 }.count }
            #expect(i.isTemplate && i.size == CGSize(width: 18, height: 18) && inked > 20, "\(t)")
        }
        guard let dir = ProcessInfo.processInfo.environment["SHOTS"] else { return }
        sheet.lockFocus(); NSColor.white.setFill(); NSRect(origin: .zero, size: sheet.size).fill()
        for (k, t) in tools.enumerated() { ToolMenuIcon.image(t)?.draw(in: CGRect(x: 24 * k + 3, y: 3, width: 18, height: 18)) }
        sheet.unlockFocus()
        try sheet.tiffRepresentation!.write(to: URL(fileURLWithPath: dir + "/menu-icons.tiff"))
    }

    /// 窗口矮的时候怎么挤：都放得下就不滚动
    @Test func paletteFits() {
        let two = ToolWorkspace.standard.layout.map { ($0.groups.count + 1) / 2 }, one = ToolWorkspace.standard.layout(single: true).map(\.groups.count)
        func used(_ f: PaletteFit, _ r: [Int]) -> CGFloat { r.reduce(8) { $0 + CGFloat($1) * f.cell.height + CGFloat($1 - 1) * f.spacing } + CGFloat(r.count - 1) * 11 }
        let singleMin = CGFloat(one.reduce(0, +) * 28 + (one.count - 1) * 11 + 8)
        #expect(PaletteFit(rows: two, names: true, single: false, height: 0).cell.height == 46)
        for h in stride(from: 520.0, through: 1100, by: 10) {
            let a = PaletteFit(rows: two, names: true, single: false, height: h), b = PaletteFit(rows: one, names: true, single: true, height: h)
            #expect(a.names && used(a, two) <= h && b.cell.height >= 28, "\(h)")
            #expect((used(b, one) <= h) == (h >= singleMin), "\(h)")
        }
        #expect(used(PaletteFit(rows: one, names: true, single: true, height: singleMin), one) == singleMin)
        #expect(!PaletteFit(rows: one, names: true, single: true, height: 600).names && PaletteFit(rows: one, names: true, single: true, height: 1000).names)
    }

    /// 单栏：同组的工具展开在画布上面，点得到，不会点到下面的画布
    @Test func flyoutTakesClicks() async throws {
        struct Below: NSViewRepresentable {
            final class V: NSView { var hits = 0; override func mouseDown(with e: NSEvent) { hits += 1 } }
            let v: V
            func makeNSView(context: Context) -> V { v }
            func updateNSView(_ v: V, context: Context) {}
        }
        let set = SettingsStore.shared, ws = WorkspaceStore.shared, was = set.value, id = ws.currentID
        defer { set.value = was; ws.currentID = id }
        set.value = AppSettings(); set.value.toolbarSingle = true; set.value.toolNames = false; ws.currentID = "builtin.standard"
        let e = try makeEditor("A = (0,0)"), fly = PaletteFlyout(), below = Below.V()
        let host = NSHostingView(rootView: HStack(spacing: 0) { ToolPalette(editor: e, showsAll: .constant(false), flyout: fly); Below(v: below) })
        let win = HiddenWindow(contentRect: CGRect(x: -20000, y: -20000, width: 600, height: 760), styleMask: [.borderless], backing: .buffered, defer: false)
        win.isReleasedWhenClosed = false; win.contentView = host; win.level = NSWindow.Level(rawValue: -1); win.orderBack(nil)
        defer { win.close() }
        try await Task.sleep(for: .milliseconds(300))
        fly.enter("circle")
        for _ in 0..<100 where fly.open == nil { try await Task.sleep(for: .milliseconds(100)) }
        try await Task.sleep(for: .milliseconds(200))
        #expect(fly.open == "circle")
        if let dir = ProcessInfo.processInfo.environment["SHOTS"] {
            let rep = try #require(host.bitmapImageRepForCachingDisplay(in: host.bounds)); host.cacheDisplay(in: host.bounds, to: rep)
            try #require(rep.representation(using: .png, properties: [:])).write(to: URL(fileURLWithPath: dir + "/mac-flyout.png"))
        }
        // 从上往下找展开的那一排在哪，点第二个（过三点圆）
        func click(_ p: CGPoint) {
            for t in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
                if let ev = NSEvent.mouseEvent(with: t, location: p, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: win.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1) { win.sendEvent(ev) }
            }
        }
        for y in stride(from: 740.0, to: 20, by: -20) where e.tool != .circle3 && fly.open != nil {
            if host.hitTest(CGPoint(x: 140, y: y)) !== below { click(CGPoint(x: 140, y: y)); try await Task.sleep(for: .milliseconds(50)) }
        }
        #expect(e.tool == .circle3 && below.hits == 0)
        for _ in 0..<50 where fly.open != nil { try await Task.sleep(for: .milliseconds(100)) }
        try await Task.sleep(for: .milliseconds(300))
        #expect(fly.open == nil)
        click(CGPoint(x: 140, y: 400)); #expect(below.hits == 1)
    }

    @Test func guideShowsOnce() {
        let new = scratchDefaults(), old = scratchDefaults()
        #expect(GuideStep.pending(new) && !WorkspaceStore.usedBefore(new))
        old.set("1", forKey: HelpTopic.introShownKey)
        #expect(GuideStep.pending(old) && WorkspaceStore.usedBefore(old))
        GuideStep.markShown(old)
        #expect(!GuideStep.pending(old))
        // 老用户多一步问工作区；每步都有字；指的工具在工具栏里
        let steps = GuideStep.steps(asks: true), cells = Set(WorkspaceStore.shared.current.layout.flatMap(\.tools))
        #expect(steps.first?.id == .ask && GuideStep.steps(asks: false).map(\.id) == Array(steps.map(\.id).dropFirst()))
        #expect(steps.allSatisfy { !$0.title.isEmpty && $0.body.count > 15 && ($0.tool.isEmpty || cells.contains($0.tool)) })
        // 演示只是显示，不改当前工作区
        let ws = WorkspaceStore.shared, id = ws.currentID
        GuideStep.demo(2)
        #expect(ws.shown.name == "立体几何" && ws.shown.tools.contains(GuideStep.demoTool.rawValue) && ws.currentID == id)
        GuideStep.demo(0)
        #expect(ws.shown == ws.current && ToolWorkspace.solid.layout.flatMap(\.tools).contains(GuideStep.demoAfter.rawValue))
    }

    @Test func duplicating() {
        let w = WorkspaceStore(defaults: scratchDefaults()), was = w.current.layout
        #expect(w.duplicateCurrent() == "我的工作区" && !w.current.builtin && w.current.layout == was)
        #expect(w.duplicateCurrent() == "我的工作区 2" && w.all.count == ToolWorkspace.builtins.count + 2)
    }

    @Test func sidebar() throws {
        let u = scratchDefaults(), f = SidebarFolds(defaults: u)
        #expect(!f.isOpen(.label))
        f.toggle(.label); f.set(.measure, true); f.toggle(.label)
        #expect(!SidebarFolds(defaults: u).isOpen(.label) && SidebarFolds(defaults: u).isOpen(.measure))
        let e = try makeEditor("A = (0,0)\nB = (4,0)\ns = segment(A,B)")
        #expect(e.sidebarTitle == "画板")
        e.selection = [e.id("A")]
        #expect(e.sidebarTitle == "点 A" && e.stateSummary.isEmpty)
        e.edit([e.id("A")], action: "锁") { $0.locked = true; $0.label.visible = false }
        #expect(e.stateSummary == "已锁定" && e.labelSummary == "不显示")
        e.selection = [e.id("A"), e.id("B")]
        #expect(e.sidebarTitle == "选中了 2 个")
    }

    /// 整个窗口的样子（带顶栏）。只在 SHOTS 指了文件夹时画
    /// 输入区的几种样子：SHOTS=目录 swift test --filter inputPictures
    @Test func inputPictures() async throws {
        guard let dir = ProcessInfo.processInfo.environment["SHOTS"] else { return }
        let set = SettingsStore.shared, was = set.value, d = UserDefaults.standard, seen = d.string(forKey: GuideStep.key)
        GuideStep.markShown(); set.value = AppSettings()
        defer { set.value = was; if seen == nil { d.removeObject(forKey: GuideStep.key) }; d.removeObject(forKey: InputArea.openKey) }
        func shot(_ name: String, _ lines: String, size: CGSize = CGSize(width: 1280, height: 800), dark: Bool = false, _ act: (EditorModel, InputArea) -> Void) async throws {
            let doc = SketchDocument(sketch: InputBatch(lines, on: Sketch(objects: try ConstructionScript.parse("ax = axes()"))).sketch)
            let win = HiddenWindow(contentRect: CGRect(origin: CGPoint(x: -20000, y: -20000), size: size), styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView], backing: .buffered, defer: false)
            let host = NSHostingController(rootView: ContentView(document: doc)); host.sceneBridgingOptions = [.toolbars]
            win.isReleasedWhenClosed = false; win.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
            win.contentViewController = host; win.title = "未命名"; win.toolbarStyle = .unified; win.level = NSWindow.Level(rawValue: -1)
            win.setFrame(CGRect(origin: CGPoint(x: -20000, y: -20000), size: size), display: true); win.orderBack(nil)
            for _ in 0..<50 where EditorModel.current?.sketch != doc.sketch { try await Task.sleep(for: .milliseconds(100)) }
            let e = try #require(EditorModel.current), a = try #require(e.inputArea)
            a.isOpen = true
            try await Task.sleep(for: .milliseconds(200))
            act(e, a)
            try await Task.sleep(for: .milliseconds(1200))
            let v = try #require(win.contentView?.superview), rep = try #require(v.bitmapImageRepForCachingDisplay(in: v.bounds))
            v.cacheDisplay(in: v.bounds, to: rep)
            // 公式框是网页，上面那一下画不到：另外拍了贴上去
            let ctx = try #require(NSGraphicsContext(bitmapImageRep: rep))
            func webs(_ x: NSView) -> [WKWebView] { (x as? WKWebView).map { [$0] } ?? x.subviews.flatMap(webs) }
            for w in webs(v) {
                guard let img = try? await w.takeSnapshot(configuration: nil) else { continue }
                NSGraphicsContext.saveGraphicsState(); NSGraphicsContext.current = ctx
                var r = w.convert(w.bounds, to: v); if v.isFlipped { r.origin.y = v.bounds.height - r.maxY }
                img.draw(in: r); NSGraphicsContext.restoreGraphicsState()
            }
            try #require(rep.representation(using: .png, properties: [:])).write(to: URL(fileURLWithPath: dir + "/in-" + name + ".png"))
            win.close()
        }
        let many = "a=1\ny=ax^2-2x-1\ny=x-1\nP=(0,3)"
        try await shot("func", many) { _, a in a.open(a.written[1].id, edit: true) }
        try await shot("paste", "") { _, a in a.paste(many + "\nx^2/9+y^2/4=1\ny=sin x+2\ny=sqrt(x-1") }
        try await shot("conic", "x^2/9+y^2/4=1\n(x-2)^2+y^2=1\ny^2=4x\nx^3+y^3=3xy\nr=2cos(θ)") { _, a in a.open(a.written[0].id) }
        try await shot("square", "正方形ABCD") { e, a in a.open(a.written.first { $0.group == .shape }!.id) }
        try await shot("new", many, dark: true) { _, a in a.type(.new("y=sin(kx)")) }
        try await shot("piece", "", size: CGSize(width: 1024, height: 680)) { e, a in a.start(InputTemplate.all(in: e.sketch).first { $0.title == "分段函数" }!) }
        try await shot("seq", "a_{n+1}=a_n/2+1", size: CGSize(width: 1024, height: 680)) { _, a in a.press(a.written[0].id, "style", "cobweb"); a.press(a.written[0].id, "limit"); a.open(a.written[0].id) }
        try await shot("batch", "", size: CGSize(width: 1024, height: 680)) { _, a in a.batch = "" }
    }

    @Test func pictures() async throws {
        guard let dir = ProcessInfo.processInfo.environment["SHOTS"] else { return }
        let set = SettingsStore.shared, ws = WorkspaceStore.shared, was = set.value, id = ws.currentID
        let d = UserDefaults.standard, seen = d.string(forKey: GuideStep.key)
        GuideStep.markShown()
        defer { set.value = was; ws.currentID = id; if seen == nil { d.removeObject(forKey: GuideStep.key) } }
        func shot(_ name: String, _ size: CGSize, _ script: String, dark: Bool = false, select: String? = nil, guide: Guide? = nil, after: (EditorModel) -> Void = { _ in }) async throws {
            let flat = script != "3D"
            let doc = flat ? SketchDocument(sketch: Sketch(objects: try ConstructionScript.parse(script))) : .fresh3D()
            let host = NSHostingController(rootView: flat ? AnyView(ContentView(document: doc, guide: guide)) : AnyView(SpaceContentView(document: doc)))
            host.sceneBridgingOptions = [.toolbars]
            let win = HiddenWindow(contentRect: CGRect(origin: CGPoint(x: -20000, y: -20000), size: size), styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView], backing: .buffered, defer: false)
            win.isReleasedWhenClosed = false
            win.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
            win.contentViewController = host
            win.title = "未命名"; win.toolbarStyle = .unified; win.level = NSWindow.Level(rawValue: -1)
            win.setFrame(CGRect(origin: CGPoint(x: -20000, y: -20000), size: size), display: true)
            win.orderBack(nil)
            if !flat { try await Task.sleep(for: .milliseconds(800)) }
            for _ in 0..<50 where flat && EditorModel.current?.sketch != doc.sketch { try await Task.sleep(for: .milliseconds(100)) }
            if flat {
                let e = try #require(EditorModel.current)
                if let select { e.selection = [e.id(select)] }
                after(e)
            }
            try await Task.sleep(for: .milliseconds(guide == nil ? 700 : 4300))
            let v = try #require(win.contentView?.superview)
            let rep = try #require(v.bitmapImageRepForCachingDisplay(in: v.bounds))
            v.cacheDisplay(in: v.bounds, to: rep)
            try #require(rep.representation(using: .png, properties: [:])).write(to: URL(fileURLWithPath: dir + "/mac-" + name + ".png"))
            win.close()
        }
        let tri = "A = (-1,3)\nB = (-3,-1)\nC = (3,-1)\nt = polygon(A,B,C)\nk = circle3(A,B,C)"
        ws.currentID = "builtin.basic"; set.value = AppSettings()
        try await shot("blank", CGSize(width: 1280, height: 800), "")
        try await shot("3d", CGSize(width: 1280, height: 800), "3D")
        try await shot("tri", CGSize(width: 1280, height: 800), tri, select: "t")
        try await shot("dark", CGSize(width: 1280, height: 800), "ax = axes()\nf = function(\"x^2-2x-1\")", dark: true, select: "f")
        try await shot("point", CGSize(width: 1280, height: 800), tri, select: "A")
        let e = try makeEditor(tri)
        for (n, dark) in [("panel", false), ("panel-dark", true)] {
            let h = NSHostingView(rootView: ToolPanel(editor: e, isOpen: .constant(true)).frame(height: 640).padding(24))
            h.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
            h.frame = CGRect(x: 0, y: 0, width: 568, height: 688)
            let w = HiddenWindow(contentRect: h.frame.offsetBy(dx: -20000, dy: -20000), styleMask: [.borderless], backing: .buffered, defer: false)
            w.isReleasedWhenClosed = false; w.appearance = h.appearance; w.contentView = h; w.level = NSWindow.Level(rawValue: -1); w.orderBack(nil)
            try await Task.sleep(for: .milliseconds(500))
            let rep = try #require(h.bitmapImageRepForCachingDisplay(in: h.bounds))
            h.cacheDisplay(in: h.bounds, to: rep)
            try #require(rep.representation(using: .png, properties: [:])).write(to: URL(fileURLWithPath: dir + "/mac-" + n + ".png"))
            w.close()
        }
        for i in 0..<7 {
            let g = Guide()
            try await shot("guide\(i)", CGSize(width: 1280, height: 800), "", guide: g) { _ in g.start(asks: true); if i > 0 { g.go(i) } }
        }
        ws.currentID = "builtin.standard"; set.value = AppSettings()
        try await shot("std", CGSize(width: 1280, height: 800), tri)
        try await shot("std-small", CGSize(width: 1024, height: 680), tri, dark: true)
        set.value.toolbarSingle = true
        try await shot("one", CGSize(width: 1280, height: 800), tri)
        try await shot("one-tall", CGSize(width: 1440, height: 1100), tri)
        try await shot("one-3d", CGSize(width: 1280, height: 800), "3D")
        set.value = AppSettings()
        ws.currentID = "builtin.common"
        try await shot("common", CGSize(width: 1024, height: 680), tri)
        set.value.toolNames = false
        try await shot("icons", CGSize(width: 1280, height: 800), tri, select: "A")
        set.value.toolbarFolded = false
        try await shot("old", CGSize(width: 1280, height: 800), tri)
    }
}

/// 多边形的数：公式写法，和点开后框里预填的式子
@MainActor @Suite struct PolygonFieldTests {
    @Test func exactInFields() throws {
        let e = try makeEditor("A_1 = (-1,3)\nB = (-3,-1)\nC = (3,-1)\nt = polygon(A_1,B,C)\nP = (0,0)\nQ = (0.5,0)\nR = (0,1/3)\nu = polygon(P,Q,R)")
        let p = try #require(PolygonEdit(e.sketch, e.id("t"), e.geometry)), q = try #require(PolygonEdit(e.sketch, e.id("u"), e.geometry))
        #expect(p.tex(0) == "2\\sqrt{5}" && p.expression(0) == "2*sqrt(5)" && p.texName(0) == "A_{1}B" && p.texName(~1) == "\\angle B")
        #expect(p.expression(1) == "6" && p.tex(~2) == "45^\\circ" && p.expression(~2) == "45")
        for (x, k) in [(p, ~0), (p, 2), (q, 0), (q, 1), (q, 2), (q, ~1)] {
            let v = try ExprParser.parse(x.expression(k)).evaluate(EvalContext())
            #expect(abs(v - x.value(k)) < 1e-8, "\(x.expression(k))")
        }
        // 从画布上双击内角：右栏那一栏自己展开
        SidebarFolds.shared.set(.angles, false)
        e.beginPolygonEdit(p, ~2)
        #expect(e.polygonInput?.value == "45" && SidebarFolds.shared.isOpen(.angles))
        SidebarFolds.shared.set(.angles, false)
    }
}
