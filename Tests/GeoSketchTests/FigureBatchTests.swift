import AppKit
import GeoKernel
import Testing
@testable import GeoSketch

/// MCP 的批量出图和识图
@MainActor
struct FigureBatchTests {
    private func prefs() -> HelperTool.Preferences { .init(defaults: UserDefaults(suiteName: "geosketch.test.\(UUID().uuidString)")!, domain: "test") }
    private func json(_ script: String) throws -> Any {
        var s = Sketch()
        if ConstructionScript.isSpace(script) { s.space = try ConstructionScript.parseSpace(script) } else { s.objects = try ConstructionScript.parse(script) }
        return try JSONSerialization.jsonObject(with: JSONEncoder().encode(s))
    }
    private let page = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().appendingPathComponent("samples/scan-page.jpg").path

    @Test func dragChecksAreOptionalAndNonDestructive() async throws {
        guard let m = mcp() else { return }
        var item: [String: Any] = ["name": "定长", "script": "A=(0,0)\nB=(3,4)\ns=segment(A,B)", "check": ["len(A,B)=5"]]
        item["check"] = ["len(A,B)=5", "len(A,B)<6", "len(A,B)≥5"]
        let initial = try await m.run("draw_figures", ["figures": [item], "preview": false])
        #expect(initial.text.contains("检查全部通过"))
        item["check_drag"] = true
        let loose = try await m.run("draw_figures", ["figures": [item], "preview": false])
        #expect(loose.text.contains("试拖后"))
        item["script"] = "A=(0,0)\nk=circleRadius(A,\"5\") [hidden]\nB=pointOnCircle(k,0)\ns=segment(A,B)"
        let fixed = try await m.run("draw_figures", ["figures": [item], "preview": false])
        #expect(fixed.text.contains("检查全部通过"))
        item["script"] = "A=(0,0)\nB=(1,0)\nsquare(A,B,C,D)\nM=midpoint(A,B)"
        item["check"] = ["parallel(A,B,C,D)", "perpendicular(A,B,B,C)", "collinear(A,M,B)"]
        let square = try await m.run("draw_figures", ["figures": [item], "preview": false])
        #expect(square.text.contains("检查全部通过"))
        item["check"] = ["parallel(A,B,B,C)", "perpendicular(A,B,A,A)"]
        let bad = try await m.run("draw_figures", ["figures": [item], "preview": false])
        #expect(bad.text.contains("不成立") && bad.text.contains("点重合"))
    }

    @Test func drawsManyFiguresAndFiles() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let flat = "A = point(0,0)\nB = point(4,0)\nC = point(1,3)\np = polygon(A,B,C)", space = "A = point3(0,0,0)\nc = cube(A, 2)"
        var items: [[String: Any]] = []
        for (n, t) in [("平面", flat), ("立体", space)] {
            let files = Dictionary(uniqueKeysWithValues: ["png", "pdf", "svg", "tikz", "geosketch"].map { ($0, dir.appendingPathComponent("\(n).\($0)").path) })
            items.append(["name": n, "sketch": try json(t), "files": files])
        }
        items.append(["name": "空的", "sketch": try json("")])
        let r = try HelperTool.handle(["op": "figures", "items": items, "style": "plain"], preferences: prefs())
        let out = try #require(r["items"] as? [[String: Any]])
        #expect(out.count == 3 && out[0]["error"] == nil && out[1]["error"] == nil && out[2]["error"] != nil)
        #expect((r["sheets"] as? [String])?.count == 1)
        #expect(try FileManager.default.contentsOfDirectory(atPath: dir.path).count == 10)
        // PNG 里带着图形数据；存下的画板和图一样是讲义的样子
        #expect(Clipboard.Fragment(png: try Data(contentsOf: dir.appendingPathComponent("平面.png")))?.objects.count == 4)
        let saved = try JSONDecoder().decode(Sketch.self, from: Data(contentsOf: dir.appendingPathComponent("平面.geosketch")))
        #expect(saved.objects.first?.style.color == .ink)
    }

    @Test func textbookStyleFixesCommonSlips() throws {
        var s = Sketch(objects: try ConstructionScript.parse("A = point(0,3)\nD1 = point(0,0)\nC = point(4,0)\nr = angleMark(A,D1,C)\nq = angleMark(C,D1,A)\nE12 = point(2,2) [labelDx=20]\nF = point(5,5) [label=\"F′\"]"))
        let ids = Set(s.objects.map(\.id))
        TextbookStyle.apply(to: &s, created: ids)
        TextbookStyle.finish(&s, created: ids, axes: [])
        let g = Solver.evaluate(s)
        for n in ["r", "q"] {
            guard case .angle(let a)? = g[s.objects.first { $0.name == n }!.id] else { Issue.record("没有角"); continue }
            #expect(a.isRight && abs(a.sweep - .pi / 2) < 1e-9)
        }
        #expect(s.objects.first { $0.name == "D1" }?.labelLatex == "D_1")
        #expect(s.objects.first { $0.name == "E12" }?.labelLatex == "E_{12}")
        #expect(s.objects.first { $0.name == "F" }?.labelLatex == "F'")
        #expect(s.objects.first { $0.name == "A" }?.label.auto == true && s.objects.first { $0.name == "E12" }?.label.auto == false)
    }

    /// 配图样式默认不画网格和刻度，但脚本里明写了的要画
    @Test func writtenGridAndTicksStay() throws {
        func axes(_ t: String, _ style: String = "plain") throws -> AxesSpec? {
            guard case .flat(let e) = FigureBatch.Figure(Sketch(objects: try ConstructionScript.parse(t)), size: CGSize(width: 640, height: 460), style: style,
                                                         settings: prefs().settings, keep: ConstructionScript.writtenAxisParts(t)) else { return nil }
            for o in e.sketch.objects { if case .axes(let a) = o.definition { return a } }
            return nil
        }
        for style in ["plain", "rich"] {
            let bare = try #require(try axes("ax = axes()\nA = (1,1)", style)), grid = try #require(try axes("ax = axes(grid=true)\nA = (1,1)", style))
            #expect(!bare.showGrid && !bare.showTicks && grid.showGrid && !grid.showTicks)
            let ticks = try #require(try axes("ax = axes(ticks=true, numbers=true)\nA = (1,1)", style))
            #expect(!ticks.showGrid && ticks.showTicks && ticks.showNumbers)
            #expect(try axes("ax = axes(xAxis=false, yAxis=false)", style)?.showGrid == true)          // 说明书里“只要网格”的写法
            #expect(try axes("ax = axes(xAxis=false, yAxis=false, grid=false)", style)?.showGrid == false)
        }
    }

    /// 批量测试里模型真的犯过的错：都要报出来，正常的图不误报
    @Test func reportsLikelySlips() throws {
        func slips(_ t: String) throws -> [String] {
            guard case .flat(let e) = FigureBatch.Figure(Sketch(objects: try ConstructionScript.parse(t)), size: CGSize(width: 640, height: 460), style: "plain", settings: prefs().settings) else { return [] }
            return FigureChecks.slips(e)
        }
        let angle = "A = point(0,0)\nB = point(4,0)\nC = point(3,2)\nb = segment(A,B)\nk = angleMark(B,A,C)"
        #expect(try slips(angle).first?.contains("AC") == true)
        #expect(try slips(angle + "\nc = segment(A,C)").isEmpty)
        #expect(try slips("A = point(0,0)\nB = point(4,0)\nC = point(3,2)\np = polygon(A,B,C)\nk = angleMark(B,A,C)").isEmpty)
        #expect(try slips("ax = axes()\nA = point(1,0) [hidden]\nO1 = point(0,0) [hidden]\nP = point(1,2)\ns = segment(O1,P)\nk = angleMark(A,O1,P)").isEmpty)      // 坐标轴当边
        func hyperbola(_ from: String) -> String { "ax = axes()\nf = function(\"4/x\", \(from), 4.8)\ng = function(\"x+3\", -1, 2)\nB = intersection(f, g, 0)" }
        #expect(try slips(hyperbola("0.95")).count == 1)
        #expect(try slips(hyperbola("0.6")).isEmpty && slips(hyperbola("1")).isEmpty)
        #expect(try slips("S = solid(cuboid, width=3, depth=3, height=3)\ns = segment(A, C_1)").first?.contains("angle=30") == true)
        #expect(try slips("S = solid(cuboid, width=3, depth=3, height=3, angle=30)\ns = segment(A, C_1)").isEmpty)
    }

    /// 圆柱、圆锥里面的线是虚线，母线和上底面里的是实线；数轴的数字留着
    @Test func hiddenLinesInRoundSolidsAndNumberLines() throws {
        guard case .flat(let e) = FigureBatch.Figure(Sketch(objects: try ConstructionScript.parse("""
        S = solid(cylinder, radius=2, height=4)
        A = surfacePoint(S, pi, 1)
        B = surfacePoint(S, 0, 1)
        P = surfacePoint(S, -pi/3, 0)
        Q = surfacePoint(S, -pi/3, 1)
        R = surfacePoint(S, pi/3, 1)
        T = surfacePoint(S, pi/3, 0)
        inside = segment(A, P)
        top = segment(A, B)
        front = segment(P, Q)
        back = segment(R, T)
        axis = segment(O, O_1)
        """)), size: CGSize(width: 640, height: 460), style: "plain", settings: prefs().settings) else { return }
        func dash(_ n: String) -> DashStyle? { e.sketch.objects.first { $0.name == n }?.style.dash }
        #expect(dash("inside") == .dashed && dash("back") == .dashed && dash("axis") == .dashed)
        #expect(dash("top") == .solid && dash("front") == .solid)
        guard case .flat(let n) = FigureBatch.Figure(Sketch(objects: try ConstructionScript.parse("ax = axes(yAxis=false, tickStep=1)\nA = point(-2,0)")), size: CGSize(width: 640, height: 460), style: "plain", settings: prefs().settings),
              case .axes(let a)? = n.sketch.objects.first?.definition else { Issue.record("没有坐标轴"); return }
        #expect(a.showNumbers && a.showTicks)
    }

    // MARK: 识图：一页歪着拍的“试卷”，上面有四张图。走真正的 geosketch-mcp（计算在另一个进程里，不占主线程）

    private final class Here {}
    private func mcp() -> MCPClient? {
        let bin = Bundle(for: Here.self).bundleURL.deletingLastPathComponent().appendingPathComponent("geosketch-mcp")
        return FileManager.default.isExecutableFile(atPath: bin.path) ? MCPClient(executable: bin) : nil
    }

    @Test func splitsThePageIntoFigures() async throws {
        guard let m = mcp() else { return }
        let r = try await m.run("read_images", ["images": [["path": page]]])
        #expect(!r.failed && r.pngs.count == 1)
        #expect(r.text.components(separatedBy: "box=[").count - 1 == 4)
        #expect(r.text.contains("triangle") && r.text.contains("pyramid"))
        // 三角形的 B 在左下角
        let first = r.text.components(separatedBy: "\n").first { $0.hasPrefix("1 ") } ?? ""
        #expect(first.contains(" B(0.") && first.contains(", 0."))
        #expect(try await m.run("read_images", ["images": [["path": "/没有/这个.png"]]]).failed)
    }

    private let triangle = """
    A = point(3.5,6.2)
    B = point(0.9,0.85)
    C = point(9.1,0.85)
    c = segment(A,B)
    a = segment(B,C)
    b = segment(C,A)
    D = foot(A,B,C)
    h = segment(A,D)
    r = angleMark(A,D,C)
    """

    /// 每个脚本：没对上的、多出来的百分比，整行说明
    private func compare(_ scripts: [String], _ box: [Double]) async throws -> [(missing: Int, extra: Int, line: String)]? {
        guard let m = mcp() else { return nil }
        let r = try await m.run("compare_images", ["pairs": scripts.map { ["image": page, "box": box, "script": $0] }])
        #expect(!r.failed && r.pngs.count == 1)
        return r.text.components(separatedBy: "\n").prefix(scripts.count).map { l in
            let n = l.components(separatedBy: "%").dropLast().map { Int($0.split(separator: " ").last ?? "") ?? -1 }
            return (n.first ?? -1, n.count > 1 ? n[1] : -1, l)
        }
    }

    @Test func comparisonFindsMissingAndExtraLines() async throws {
        let median = "\nE = midpoint(A,C)\nm = segment(B,E)"
        guard let r = try await compare([triangle + median + "\nF = intersection(h,m)", triangle, triangle + median + "\nX = midpoint(A,B)\nz = segment(X,C)"], [33, 10.2, 66, 26.6]) else { return }
        #expect(r[0].missing < 5 && r[0].extra < 5 && r[0].line.contains("线条一致") && !r[0].line.contains("对齐") && !r[0].line.contains("好像还有字母"), "\(r[0].line)")
        #expect(r[1].missing > 10 && r[1].extra < 5 && r[1].line.contains("原图有、你没画"), "\(r[1].line)")      // 漏了中线
        #expect(r[2].extra > 10 && r[2].missing < 5 && r[2].line.contains("你画了、原图没有"), "\(r[2].line)")    // 多画了一条
    }

    @Test func functionsAreAlignedBeforeComparing() async throws {
        let ax = "ax = axes(xMin=-2.6,xMax=3.6,yMin=-2.4,yMax=3.6)\n"
        guard let r = try await compare([ax + "f = function(\"x^2-2x-1\",-1.25,3.25)", ax + "f = function(\"-x^2+2x+1\",-1,3)"], [54.8, 54.4, 80.2, 71.9]) else { return }
        #expect(r[0].line.contains("对齐后比的") && r[0].extra < 5, "\(r[0].line)")
        #expect(r[1].extra > 20, "\(r[1].line)")
    }

    @Test func batchKeepsGoodFiguresAndRefusesToOverwrite() async throws {
        guard let m = mcp() else { return }
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: dir) }
        let good: [String: Any] = ["name": "好的", "script": "A = point(0,0)\nB = point(3,4)\ns = segment(A,B)", "check": ["len(A,B)=5"]]
        let bad: [String: Any] = ["name": "错的", "script": "A = point(0)\nB = circl(A)"], off: [String: Any] = ["name": "数据不对", "script": "A = point(0,0)\nB = point(3,3)", "check": ["len(A,B)=5"]]
        let r = try await m.run("draw_figures", ["figures": [good, bad, off], "output_dir": dir.path])
        #expect(!r.failed && r.pngs.count == 1 && r.text.contains("画好 2 张") && r.text.contains("第 1 行") && r.text.contains("第 2 行") && r.text.contains("左边是 4.2426"))
        #expect(try FileManager.default.contentsOfDirectory(atPath: dir.path).sorted() == ["好的.png", "数据不对.png"].sorted())
        // 自己刚写的可以直接重画；一模一样的不重画；别人的文件不覆盖
        var again = good; again["script"] = "A = point(0,0)\nB = point(4,3)\ns = segment(A,B)"
        #expect(!(try await m.run("draw_figures", ["figures": [again], "output_dir": dir.path])).failed)
        #expect(try await m.run("draw_figures", ["figures": [again], "output_dir": dir.path]).text.contains("完全一样"))
        try Data("我的".utf8).write(to: dir.appendingPathComponent("别人的.png"))
        var other = good; other["name"] = "别人的"
        let kept = try await m.run("draw_figures", ["figures": [other], "output_dir": dir.path])
        #expect(kept.failed && kept.text.contains("文件已存在"))
        #expect(try Data(contentsOf: dir.appendingPathComponent("别人的.png")) == Data("我的".utf8))
        // 脚本文件
        let file = dir.appendingPathComponent("图.txt")
        try "=== 甲\nA = point(0,0)\nT = text(0,0) [label=\"\\frac{1}{2}\"]\n=== 乙\nA = point3(0,0,0)\nc = cube(A,2)".write(to: file, atomically: true, encoding: .utf8)
        #expect(try await m.run("draw_figures", ["file": file.path]).text.contains("画好 2 张"))
    }

    /// 每个读写文件的工具都要认得三维画板、新的格式（内核加了东西，MCP 不能落下）
    @Test func everyFileToolHandlesSpaceBoards() async throws {
        let bin = Bundle(for: Here.self).bundleURL.deletingLastPathComponent().appendingPathComponent("geosketch-mcp")
        guard FileManager.default.isExecutableFile(atPath: bin.path) else { return }
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let m = MCPClient(executable: bin, environment: ["GEOSKETCH_HOME": dir.appendingPathComponent("home").path])
        let path = dir.appendingPathComponent("a.geosketch").path, script = "A = point3(0,0,0)\nc = cube(A,2)\nt = slider(1,0,2,0.1,20,30)\nP = point3(0,0,\"t\")"
        func run(_ n: String, _ a: [String: Any], _ want: String) async throws {
            let r = try await m.run(n, a)
            #expect(!r.failed && r.text.contains(want), "\(n)：\(r.text.prefix(300))")
        }
        try await run("create_sketch", ["path": path, "script": script], "4 个对象")
        try await run("read_sketch", ["path": path], "cube(A, 2)")
        try await run("measure", ["path": path, "expressions": ["volume(c)"]], "= 8")
        try await run("edit_objects", ["path": path, "set": "c = cube(A,3)"], "修改：c")
        try await run("set_animation", ["path": path, "objects": [["name": "t", "seconds": 0.3], ["name": "视角", "seconds": 0.3, "degrees": 90]]], "转 90°")
        try await run("update_sketch", ["path": path, "script": script], "4 个对象")
        try await run("read_sketch", ["path": path], "动画：t")       // 整份改写后动画还在
        try await run("preview", ["path": path], "4 个对象")
        for (f, e) in [("png", "png"), ("pdf", "pdf"), ("svg", "svg"), ("tikz", "tex")] { try await run("export_figure", ["path": path, "format": f, "output": dir.appendingPathComponent("a.\(e)").path], "已导出") }
        for e in ["mp4", "gif"] { try await run("export_animation", ["path": path, "output": dir.appendingPathComponent("a.\(e)").path, "seconds": 0.2, "width": 200, "height": 150], "已导出") }
        // 平面和三维不能混
        #expect(try await m.run("update_sketch", ["path": path, "script": "A = point(0,0)"]).failed)
        // 模板库也一样
        try await run("create_template", ["name": "甲", "script": script], "已新建三维模板“甲”（分类：立体几何）")
        try await run("get_template", ["template": "甲"], "cube(A, 2)")
        try await run("list_templates", [:], "甲  [三维，自己的]  4 个对象")
        try await run("set_animation", ["template": "甲", "objects": [["name": "t", "seconds": 0.3]]], "已修改")
        try await run("edit_objects", ["template": "甲", "set": "c = cube(A,3)", "rename": [["from": "P", "to": "Q"]]], "修改：c")
        try await run("measure", ["template": "甲", "expressions": ["volume(c)", "z(Q)"]], "volume(c) = 27\nz(Q) = 1")
        try await run("update_template", ["template": "甲", "script": script, "name": "乙"], "4 个对象")
        try await run("preview", ["template": "乙"], "4 个对象")
        try await run("export_figure", ["template": "乙", "format": "svg", "output": dir.appendingPathComponent("t.svg").path], "已导出")
        try await run("export_animation", ["template": "乙", "output": dir.appendingPathComponent("t.gif").path, "seconds": 0.2, "width": 200, "height": 150], "动的对象：t")   // 改写后动画还在
        try await run("draw_figures", ["figures": [["name": "二", "template": "二面角"], ["name": "乙", "template": "乙"]]], "画好 2 张")
        try await run("edit_objects", ["template": "二面角", "remove": ["k"]], "delete_template 恢复默认")
        try await run("delete_template", ["template": "二面角"], "已恢复默认")
        #expect(try await m.run("update_template", ["template": "乙", "script": "A = point(0,0)"]).failed)
        #expect(try await m.run("create_template", ["name": "x", "script": "scene(\"一\")\nA = point3(0,0,0)\nscene(\"二\")\nB = point3(0,0,0)"]).text.contains("一个模板只能存一个场景"))
    }
}

/// AI 画的函数图：没写范围的坐标轴盖住整段曲线；有渐近线的不跟着拉长
@MainActor @Test func axesCoverTheCurve() throws {
    func axes(_ t: String) throws -> AxesSpec {
        guard case .flat(let e) = FigureBatch.Figure(Sketch(objects: try ConstructionScript.parse("ax = axes()\n" + t)), size: CGSize(width: 640, height: 460), style: "plain", settings: SettingsStore.shared),
              case .axes(let a)? = e.sketch.objects.first(where: { $0.kind == .axes })?.definition else { throw CancellationError() }
        return a
    }
    let line = try axes("f = function(\"0.5x\", xMin=0, xMax=100)")
    #expect(line.xMax > 100 && line.xMax < 125 && line.yMax > 50 && line.xMin > -20)
    let two = try axes("f = function(\"0.5x\", xMin=0, xMax=100)\ng = function(\"60-0.4x\", xMin=0, xMax=100)")
    #expect(two.xMax > 100 && two.yMax > 60)
    let growth = try axes("f = function(\"exp(x)\", xMin=-3, xMax=4)")
    #expect(growth.yMax > 54 && growth.xMax > 4)
    let small = try axes("f = function(\"x^2\", xMin=-2, xMax=2)")
    #expect(small.yMax < 6 && small.xMax < 4)
    for t in ["tan(x)", "1/x"] {
        let a = try axes("f = function(\"\(t)\", xMin=\(t == "1/x" ? 0.05 : -1.5), xMax=\(t == "1/x" ? 4 : 1.5))")
        #expect(a.yMax < 12 && a.yMin > -12, "\(t) 的坐标轴被渐近线拉长了")
    }
    for (left, right) in [(-1.0, 1.0), (-2.0, 2.0), (-4.0, 4.0), (0.001, 4.0), (0.1, 4.0)] {
        let script = "ax = axes()\nf = function(\"2/x\", \(left), \(right))"
        guard case .flat(let e) = FigureBatch.Figure(Sketch(objects: try ConstructionScript.parse(script)), size: CGSize(width: 640, height: 460), style: "plain", settings: SettingsStore.shared) else { throw CancellationError() }
        #expect(e.viewport.scale > 30)
        let wsd = try #require(try Exporter.wsd(e, defaults: scratchDefaults()))
        #expect(wsd.sizeMM.height < 160)
    }
    let far = try axes("f = function(\"100/x\", xMin=0.5, xMax=50)")
    #expect(far.xMax > 50 && far.yMax > 20 && far.yMax < 100)
}
