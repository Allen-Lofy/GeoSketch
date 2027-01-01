import AppKit
import CryptoKit
import Foundation
import Testing
import GeoKernel
@testable import GeoSketch

/// 导出、插入 EduEditor 文档（.wsd）
@MainActor @Suite struct WsdTests {
    /// Tests/wsd/*.tex 经 windows/TikzWsd.cs、SdeImport.cs 转换的结果：.wsd 的 SHA-256，读回来的 JSON 的 SHA-256。
    /// 改了 C# 那边要重新算：TikzWsd.Convert(tex) 的字节；ToObjectsFromWsd 的 JSON 把 id 按出现顺序换成 #0、#1…，-0 写成 0（.NET Framework 就是这样写的）
    static let reference: [(name: String, wsd: String, json: String)] = [
        ("各种写法", "5a1a80cfdd0909f7d857cd1d83388ff84a85a1a3a3d57d91fc8d79d6b9866a32",
         "1d5a87f2216ad4b4c92e79e44dfbd476288bc6fd92b462bc6f2af8c4f5026b5a"),
        ("圆和弧", "748703990a67be3da9857c1c9bf28bba5d756d80107b8a0af5121a71008a811f",
         "da74ac447478a35ff96153e23d0793040916fd5428d405267811880a69af68c3"),
        ("坐标轴和函数", "39da75a04267d2842cdc7f8b09bd70045de42544d743b613451570ec12d46548",
         "435af89ccec2d08f432d461db8c2cb31e16bf05e5a63794e9852ab0118d12616"),
        ("多边形和文字", "905d54d085831a29acb4777fe1b22dd89d92913f2e077e15a019bfe0b05b6e35",
         "6befd75a5615f9ba669ef6d8dbbc3f42dc386e655c99089ccf54ab398576b635"),
        ("标注", "3163207bb1fed9c2b95a34b9f4f36cc206b4498737c9d4f9ade8a439fdce21ef",
         "4123c76aed3f5a52f33eed8d3d6b388fe5e0255d412550f92a9266e835e30655"),
        ("点和填充", "bf89d191125b16c52706c85cc80a807dae2d03315939a846da498b722f3d10ec",
         "238739eb6a7100685d47892448a0258b4b7bb9a1fa47f5e58ebfac72285f93cd"),
        ("点和线", "2f0994fd77ab2c88cb7784a4b039099170299c0f5bbcb49681f10888bf366a62",
         "859355322a43d65800eee78c29c7e8ee943e55340797c2fd45af3b844f88a86e"),
        ("网格", "ccc0b5aca5a2e87fd944c5665bbdedc9bd3d2d0e1f6e819b798fda20f1669e81",
         "98697b4f10814c32f5796cc4a9df660ee849e1f2039b94a797c5971934ba37ae"),
        ("自带坐标轴", "85826c8eb1a1bb9802b6b1ab18dcbf7719b898cc41d83a2d2ae34516526dcff9",
         "088e74d2d2858183a8afbb520383606da884de7ad8e24ee7f5f2bc60ccfe381b"),
    ]

    private func sha(_ d: Data) -> String { SHA256.hash(data: d).map { String(format: "%02x", $0) }.joined() }
    private nonisolated func fixture(_ name: String) throws -> String {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
        return try String(contentsOf: root.appendingPathComponent("wsd/\(name).tex"), encoding: .utf8)
    }
    /// id 按出现的顺序编号
    private func numbered(_ json: String) -> String {
        var ids: [String] = []
        var out = ""
        var rest = Substring(json)
        while let r = rest.range(of: "[0-9A-F]{8}(-[0-9A-F]{4}){3}-[0-9A-F]{12}", options: .regularExpression) {
            let id = String(rest[r])
            if !ids.contains(id) { ids.append(id) }
            out += rest[..<r.lowerBound] + "#\(ids.firstIndex(of: id)!)"
            rest = rest[r.upperBound...]
        }
        return out + rest
    }

    @Test func eePhysicalScale() throws {
        let e = try makeEditor("A = (0,0)\nB = (1,1)\ns = segment(A,B)")
        let defaults = scratchDefaults()
        let baseline = try #require(try Exporter.wsd(e, defaults: defaults))
        #expect(e.prefs.eeImportUnit == 4000)
        for scale in [25.0, 50, 100] {
            e.document.sketch.view.scale = scale
            let drawing = try #require(TikZExporter.eeDrawing(e, documentFont: false))
            #expect(drawing.code.contains("x=28.3465bp"))
            let wsd = try #require(try Exporter.wsd(e, defaults: defaults))
            #expect(wsd.sizeMM == baseline.sizeMM)
            #expect(e.viewport.scale == scale)
        }
        e.document.sketch.view.scale = 50
        e.settings.value.mmPerUnit = 20
        e.settings.value.rulerUnit = .cm
        #expect(e.prefs.rulerFactor == 2 && e.prefs.eeImportUnit == 8000)
        let custom = try #require(TikZExporter.eeDrawing(e, documentFont: false))
        #expect(custom.code.contains("x=56.6929bp"))
        e.settings.value.fixedEEScale = false
        // 读旧图的开关只管读取，忘了关也不影响导出的比例
        let old = try #require(TikZExporter.eeDrawing(e, documentFont: false))
        #expect(old.code.contains("x=56.6929bp") && e.prefs.eeImportUnit == 4233.4)
    }

    /// 打开“跟随画板缩放”：100% 时和固定大小一模一样，放大一倍就大一倍；字号、线宽不变
    @Test func eeFollowsZoom() throws {
        let e = try makeEditor("A = (0,0)\nB = (1,1)\ns = segment(A,B)")
        func out(_ zoom: Double, follow: Bool) throws -> (code: String, size: CGSize) {
            e.document.sketch.view.scale = zoom; e.settings.value.eeFollowZoom = follow
            let d = try #require(TikZExporter.eeDrawing(e, documentFont: false)), w = try #require(try Exporter.wsd(e, defaults: scratchDefaults()))
            return (d.code, w.sizeMM)
        }
        let fixed = try out(50, follow: false), same = try out(50, follow: true)
        #expect(!AppSettings().eeFollowZoom && fixed.code == same.code && fixed.size == same.size)
        let double = try out(100, follow: true), half = try out(25, follow: true)
        #expect(double.code.contains("x=56.6929bp") && half.code.contains("x=14.1732bp"))
        #expect(double.size.width > fixed.size.width + 8 && half.size.width < fixed.size.width - 3)
        func style(_ s: String) -> [String] { s.components(separatedBy: "ee l").dropFirst().map { String($0.prefix(14)) } }
        #expect(style(double.code) == style(fixed.code) && !style(fixed.code).isEmpty)
    }

    @Test func eePointAndCircleAtCustomScales() throws {
        let e = try makeEditor("A = (0,0)\nB = (1,1)\nk = circle(A,B)")
        for mm in [1.0, 10, 20, 100] {
            e.settings.value.mmPerUnit = mm
            let wsd = try #require(try Exporter.wsd(e, defaults: scratchDefaults()))
            let json = try #require(WsdImport.objects(wsd.data, unit: e.prefs.eeImportUnit))
            let fragment = try #require(Clipboard.Fragment(text: json))
            #expect(fragment.objects.filter { $0.kind == .circle }.count == 1)
            #expect(Set(fragment.objects.filter { $0.kind == .point }.map(\.name)) == ["A", "B"])
        }
    }

    /// 坐标轴写成 EE 自带的：一格的长度跟着比例走，放大多少 (1,1) 都在刻度上；EE 不画的刻度、改过位置的字照常画
    @Test func eeNativeAxes() throws {
        let e = try makeEditor("ax = axes()\nA = (1,1)")
        func out(_ change: (inout AxesSpec) -> Void = { _ in }) throws -> (line: String, code: String) {
            var spec = AxesSpec()
            change(&spec)
            e.document.sketch.objects[0].definition = .axes(spec)
            let before = e.sketch
            let code = try #require(TikZExporter.eeDrawing(e, documentFont: false)).code
            #expect(e.sketch == before)
            return (code.split(separator: "\n").first { $0.hasPrefix("\\eeaxes") }.map(String.init) ?? "", code)
        }
        let plain = try out()
        for part in ["ticks=1", "numbers=1", "grid=", "minor=", "xstep=1", "ystep=1", "arrows=1", "(0,0)", "{O}|{x}|{y};"] { #expect(plain.line.contains(part), "\(part)：\(plain.line)") }
        #expect(!plain.code.contains("{$O$}") && !plain.code.contains("{$1$}") && plain.code.components(separatedBy: "\\node").count == 2)
        // 拖过的 O 留在原来的地方
        let moved = try out { $0.originStyle.offset = Vec2(-20, -15) }
        #expect(moved.line.contains("{}|{x}|{y}") && moved.code.contains("{$O$}"))
        #expect(try out { $0.showOrigin = false }.line.contains("{}|{x}|{y}"))
        #expect(try out { $0.showGrid = false; $0.showNumbers = false; $0.showArrows = false }.line.contains("[gsInk, ticks=1, xstep=1, ystep=1]"))
        // 小数、分数的刻度 EE 写不好：照画，读回来还是坐标轴的刻度
        let half = try out { $0.tickStep = 2.5 }
        #expect(!half.line.contains("ticks") && half.line.contains("xstep=2.5, ystep=1") && half.code.contains("{$2.5$}"))
        // 有限的轴两端的刻度，EE 不画，补上
        let finite = try out { $0.showGrid = false; $0.xFinite = true; $0.yFinite = true; $0.xMin = -3; $0.xMax = 3.5; $0.yMin = -2; $0.yMax = 2.7 }
        #expect(finite.line.contains("(-3,-2) (3.5,2.7)") && finite.code.contains("{$-3$}") && finite.code.contains("{$-2$}") && !finite.code.contains("{$-1$}"))
        // 极坐标和只有一根轴的没有对应的写法
        #expect(try out { $0.polar = true }.line.isEmpty && out { $0.showYAxis = false }.line.isEmpty)
    }

    /// 跟随缩放拷到 EE 再读回来，坐标不变，坐标轴还是坐标轴
    @Test func axesRoundTrip() throws {
        for (zoom, mm, decimal) in [(50.0, 10.0, false), (100, 10, false), (56.5, 10, false), (50, 7.5, false), (25, 20, false), (50, 10, true)] {
            let e = try makeEditor("ax = axes()\nA = (1,1)\nB = (-2,0.5)\nk = circle(A,B)")
            e.document.sketch.view.scale = zoom
            if decimal, case .axes(var s) = e.sketch.objects[0].definition { s.tickStep = 2.5; e.document.sketch.objects[0].definition = .axes(s) }
            e.settings.value.eeFollowZoom = true
            e.settings.value.mmPerUnit = mm
            let wsd = try #require(try Exporter.wsd(e, defaults: scratchDefaults()))
            #expect(wsd.skipped.isEmpty)
            let json = try #require(WsdImport.objects(wsd.data, unit: e.prefs.eeImportUnit)), f = try #require(Clipboard.Fragment(text: json))
            #expect(f.fixed == true && f.objects.filter { $0.kind == .axes }.count == 1)
            let t = try makeEditor("Z = (9, 9)")
            #expect(Clipboard.insert(f, into: t, at: Vec2(3, 4)))
            for (name, want) in [("A", Vec2(1, 1)), ("B", Vec2(-2, 0.5))] {
                guard let o = t.sketch.objects.first(where: { $0.name == name }), case .point(let p)? = t.geometry[o.id] else { Issue.record("\(zoom) \(mm)：没有点 \(name)，有 \(t.sketch.objects.map(\.name))"); continue }
                #expect((p - want).length < 2e-3, "\(zoom)：\(name) 成了 \(p)")
            }
            guard case .axes(let spec)? = t.sketch.objects.first(where: { $0.kind == .axes })?.definition else { Issue.record("没有坐标轴"); continue }
            #expect(t.sketch.objects.allSatisfy { $0.kind != .text } && spec.showTicks && spec.tickStep == (decimal ? 2.5 : zoom == 25 ? 2 : 1), "\(zoom) \(mm) \(spec.tickStep)")
            #expect(spec.xLabel == "x" && spec.originLabel == "O" && spec.showNumbers && spec.xFinite)
        }
    }

    /// 网格、放在画板上的坐标轴：在 EE 里各是一个对象，读回来还是能编辑的网格
    @Test func gridRoundTrip() throws {
        let e = try makeEditor("A = (0,0)\ng = grid(-3, -2, 4, 3) [color=#d93333]\nh = grid(3, -3, 5, 6)\nk = frame(3, 4, 4, 4)")
        func set(_ name: String, _ change: (inout GridSpec) -> Void) throws {
            let i = try #require(e.document.sketch.objects.firstIndex { $0.name == name })
            guard case .grid(var g) = e.document.sketch.objects[i].definition else { throw WsdExport.Failure(reason: name) }
            change(&g)
            e.document.sketch.objects[i].definition = .grid(g)
        }
        try set("h") { $0.cell = Vec2(0.5, 0.75); $0.major = 2; ($0.left, $0.right) = (1, 4) }
        try set("k") { $0.showGrid = true }
        func grids(_ s: Sketch) -> [GridSpec] { s.objects.compactMap { if case .grid(let g) = $0.definition { return g }; return nil } }
        e.document.sketch.view = ViewState(center: Vec2(1, 1), scale: 40)
        let wsd = try #require(try Exporter.wsd(e, defaults: scratchDefaults()))
        let json = try #require(WsdImport.objects(wsd.data, unit: e.prefs.eeImportUnit)), f = try #require(Clipboard.Fragment(text: json))
        let old = grids(e.sketch), new = grids(Sketch(objects: f.objects))
        #expect(f.fixed == nil && new.count == 3 && !f.objects.contains { $0.kind == .line })
        let a = try #require(f.objects.first { $0.name == "A" })
        guard case .freePoint(let x, let y) = a.definition, new.count == 3 else { return }
        for (o, n) in zip([old[2], old[0], old[1]], new) {
            #expect((o.origin + Vec2(x, y) - n.origin).length < 2e-3 && (o.cell - n.cell).length < 2e-3, "\(n)")
            let had: [Int] = [o.left, o.right, o.down, o.up, o.major], has: [Int] = [n.left, n.right, n.down, n.up, n.major]
            #expect(had == has)
            #expect(o.showGrid == n.showGrid && o.hasAxes == n.hasAxes && o.axes.xLabel == n.axes.xLabel)
        }
    }

    /// EE 2.0.8 自己拷出来的“网格.tex”：路径换了省字节的写法
    @Test func gridsWrittenByEduEditor() throws {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
        let data = try Data(contentsOf: root.appendingPathComponent("wsd/EE 拷出的网格.sde"))
        let json = try #require(WsdImport.objects(data)), f = try #require(Clipboard.Fragment(text: json))
        let grids = f.objects.compactMap { o -> GridSpec? in if case .grid(let g) = o.definition { return g }; return nil }
        #expect(grids.map(\.major) == [0, 3] && grids.map(\.columns) == [2, 6] && grids.map(\.rows) == [2, 4] && grids.map(\.hasAxes) == [true, false])
        #expect(grids.last?.cell == Vec2(0.5, 0.75) && f.objects.filter { $0.kind == .line }.count == 5)
    }

    /// EE 2.0.8 自己拷出来的各种图形：矩形、椭圆、正多边形、曲线、扇形、转过的、带箭头的、组合
    @Test func shapesWrittenByEduEditor() throws {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
        let data = try Data(contentsOf: root.appendingPathComponent("wsd/EE 拷出的图形.sde"))
        let json = try #require(WsdImport.objects(data, unit: 4000)), f = try #require(Clipboard.Fragment(text: json))
        let s = Sketch(objects: f.objects), solved = Solver.solve(s)
        #expect(s.isWellFormed && s.objects.allSatisfy { solved.geometry[$0.id]?.isDefined == true })
        func count(_ test: (Definition) -> Bool) -> Int { f.objects.filter { test($0.definition) }.count }
        // 有一条两头都带箭头，分成两条
        #expect(count { if case .lineThrough(_, _, .vector) = $0 { return true }; return false } == 3)
        #expect(count { if case .arc(_, _, _, true) = $0 { return true }; return false } == 1 && count { $0.kind == .arc } == 4)
        #expect(count { $0.kind == .ink } == 2 && count { $0.kind == .conic } == 2 && count { $0.kind == .circle } == 3 && count { $0.kind == .line } == 46)
        // 第一个矩形 8000 × 5000；转过 0.5 弧度的矩形四个角都在离中心一样远的地方
        let points = f.objects.compactMap { o -> Vec2? in if case .freePoint(let x, let y) = o.definition { return Vec2(x, y) }; return nil }
        #expect(points.prefix(3) == [Vec2(0.5, -0.5), Vec2(2.5, -0.5), Vec2(2.5, -1.75)])
        #expect(points.filter { abs(($0 - Vec2(1.5, -5.625)).length - (1 + 0.625 * 0.625).squareRoot()) < 1e-3 }.count == 4)
    }

    /// EE 2.0.8 用自己的工具画的坐标轴、数轴、刻度文字、星形、弹簧、同心圆，加上几条拼出来的（半虚椭圆、弯的表面、光线）
    @Test func scalesWrittenByEduEditor() throws {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
        let data = try Data(contentsOf: root.appendingPathComponent("wsd/EE 数轴和弹簧.sde"))
        let json = try #require(WsdImport.objects(data, unit: 4000)), f = try #require(Clipboard.Fragment(text: json))
        let s = Sketch(objects: f.objects), solved = Solver.solve(s)
        #expect(s.isWellFormed && s.objects.allSatisfy { solved.geometry[$0.id]?.isDefined == true })
        func count(_ test: (Definition) -> Bool) -> Int { f.objects.filter { test($0.definition) }.count }
        // 坐标轴两条、数轴一条、光线两段各两个
        #expect(count { if case .lineThrough(_, _, .vector) = $0 { return true }; return false } == 7)
        #expect(count { $0.kind == .line } == 85 && count { $0.kind == .circle } == 7 && count { $0.kind == .arc } == 1 && count { $0.kind == .ink } == 2)
        // 半虚椭圆：只有上半边是虚线
        let halves = f.objects.filter { if case .parametric = $0.definition { return true }; return false }
        #expect(halves.map(\.style.dash) == [.solid, .solid, .dashed, .solid])
        let numbers = f.objects.filter { $0.kind == .text }.map { $0.label.text ?? "" }
        #expect(numbers == [-2, -1, 0, 1, 2, 3, 2, 1, 0, -1, -2, -3].map { "\\text{\($0)}".replacingOccurrences(of: "-", with: "−") })
    }

    /// 折线拐角处的圆弧：半径按夹角折算；放不下时不弯。导管是一圈带子，墙是一圈轮廓
    @Test func ribbonsLikeEduEditor() throws {
        func m(_ kind: Int, _ p: [WsdRecords.Point], _ n: [Double]) throws -> WsdMarks { try #require(WsdMarks(kind, p, n, 0)) }
        let right: [WsdRecords.Point] = [(0, 0), (4000, 0), (4000, 4000)]
        let a = try m(0x4705, right, [1000])
        #expect(a.arcs.count == 1 && a.lines.count == 2)
        #expect(abs(a.arcs[0].start.x - 3000) < 1e-6 && abs(a.arcs[0].end.y - 1000) < 1e-6 && abs(a.arcs[0].center.y - 1000) < 1e-6)
        // 60° 的角：半径是 60/90 那么大
        let sharp = try m(0x4705, [(0, 0), (4000, 0), (2000, 2000 * 3.0.squareRoot())], [900])
        #expect(abs(hypot(sharp.arcs[0].start.x - sharp.arcs[0].center.x, sharp.arcs[0].start.y - sharp.arcs[0].center.y) - 600) < 1e-6)
        #expect(try m(0x4705, right, [9000]).arcs.isEmpty && m(0x4705, right, [9000]).lines.count == 1)
        let tube = try m(0x4489, right, [1000, 400])
        #expect(tube.arcs.count == 2 && tube.lines.count == 6)
        #expect(try m(0x4488, right, [400]).lines[0].map(\.x).max() == 4200)
    }

    /// 尺寸标注按 EE 默认的样式：够宽时文字在中间、两头有箭头；窄了箭头翻到外面；再窄文字也出去
    @Test func dimensionsLikeEduEditor() throws {
        func row(_ width: Double, _ text: String) throws -> WsdDimensions {
            var item = WsdDimensions.Item(text: text, end: (width, 0))
            item.level = -3000
            return try #require(WsdDimensions(0x8001, [(0, 0)], [], .init(items: [item])))
        }
        var d = try row(9000, "225")
        #expect(d.labels[0].at == (4500, -3000) && d.strokes.count == 3 && d.strokes[2].start && d.strokes[2].end)
        // 界线从点外 252 起，超出标注线 500
        #expect(d.strokes[0].points[0].y == -3500 && d.strokes[0].points[1].y == -252)
        d = try row(2000, "5")
        #expect(d.labels[0].at.x == 1000 && !d.strokes[2].start && d.strokes.count == 5)
        d = try row(800, "2")
        #expect(d.labels[0].at.x > 800 + 1200)
        #expect(WsdDimensions(0x800c, [(0, 0)], [], .init()) == nil && WsdDimensions(0x8001, [], [], .init()) == nil)
        // 拼好的记录：各种标注、分段线、导管、墙、火柴人
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
        let data = try Data(contentsOf: root.appendingPathComponent("wsd/EE 标注和导管.sde"))
        let json = try #require(WsdImport.objects(data, unit: 4000)), f = try #require(Clipboard.Fragment(text: json))
        let s = Sketch(objects: f.objects), solved = Solver.solve(s)
        #expect(s.isWellFormed && s.objects.allSatisfy { solved.geometry[$0.id]?.isDefined == true })
        func count(_ kind: ObjectKind) -> Int { f.objects.filter { $0.kind == kind }.count }
        #expect(count(.text) == 31 && count(.arc) == 9 && count(.circle) == 7)
        #expect(f.objects.filter { $0.kind == .text }.prefix(7).map { $0.label.text ?? "" } == ["2", "4", "6", "8", "8.88888", "22.5", "∅6.0"].map { "\\text{\($0)}" })
    }

    /// 没有名字的圆点留着，线的端点藏起来
    @Test func unnamedDotsStayVisible() throws {
        let tex = "\\begin{tikzpicture}[x=30bp, y=30bp]\n\\filldraw[fill=black, draw=black, ee point=4] (1,1) circle[radius=2bp];\n\\draw[line width=0.8bp] (3,0) -- (6,2);\n\\end{tikzpicture}"
        let wsd = try #require(try WsdExport.convert(tex))
        let json = try #require(WsdImport.objects(wsd.data)), f = try #require(Clipboard.Fragment(text: json))
        let points = f.objects.filter { $0.kind == .point }
        #expect(points.filter { !$0.hidden }.count == 1 && points.count == 3 && points.allSatisfy { !$0.label.visible })
    }

    /// 刻度从原点数，离两头不到 5 mm 的不画；高低看标志
    @Test func ticksLikeEduEditor() throws {
        func heights(_ flag: Int, step: Double = 400) throws -> [Double] {
            try #require(WsdMarks(0x5002, [(10000, 5000), (1000, 21000)], [400, step], flag)).lines.map { $0[1].y - $0[0].y }
        }
        // 每格 1 mm 时大刻度在 6000…18000，每 4000 一条
        #expect(try heights(1) == [400, 400, 400, 400] && heights(3) == [800, 800, 800, 800] && heights(0) == [])
        #expect(try heights(5).count == 40 && heights(5).filter { $0 == 400 }.count == 8)
        #expect(try heights(9).count == 8 && heights(9).filter { $0 == 200 }.count == 4)
        #expect(try heights(13).filter { $0 == 300 }.count == 4 && heights(13).filter { $0 == 200 }.count == 32)
        #expect(try heights(5, step: 0) == [])
        // 多出来的小数舍去；竖着的向上变大
        func numbers(_ kind: Int, _ first: Double, _ more: Double) -> [String]? { WsdMarks(kind, [(0, 0), (-8000, 8000)], [0, 400, first, more], 0)?.labels.map(\.text) }
        #expect(numbers(0x600a, 3, 50) == ["−0.9", "−0.4", "0", "0.5", "1"])
        #expect(numbers(0x600a, 250, 25) == ["2", "2.25", "2.5", "2.75", "3"])
        #expect(numbers(0x600b, 0, 100) == ["2", "1", "0", "−1", "−2"])
        // 化学键：单、双、三，波浪，虚楔形
        func bond(_ type: Int) -> [[WsdRecords.Point]]? { WsdMarks(0x6010, [(0, 0), (4000, 0)], [100], type)?.lines }
        #expect(bond(0)?.count == 1 && bond(1)?.map { $0[0].y } == [-500, 500] && bond(2)?.count == 3 && bond(15)?.count == 6)
        #expect(WsdMarks(0x6010, [(0, 0), (4000, 0)], [100], 10)?.curves.first?.count == 16)
        #expect(WsdMarks(0x4701, [(0, 0), (1, 1)], [], 0) == nil && WsdMarks(0x5002, [], [], 0) == nil)
    }

    /// 一组里的几段连成一条，后一段的起点不算数；标志说封闭的自动连上最后一条，开着的不连
    @Test func joinsLikeEduEditor() throws {
        func lines(closed: Bool) throws -> Int {
            var b = [UInt8](repeating: 0, count: 101)
            func put(_ v: Int, _ n: Int) { for i in 0..<n { b.append(UInt8(truncatingIfNeeded: v >> (8 * i))) } }
            [(40000, 4), (30000, 4), (1, 4), (0x330f, 2), (closed ? 0x4_0710cf : 0x4_0700cf, 4), (0xffff, 2), (0xff00_0000, 4), (0, 4), (80, 4), (0, 1), (1, 2), (2, 4)].forEach { put($0.0, $0.1) }
            for p in [[4000, 4000, 8000, 4000], [8000, 8000, 4000, 9000]] {
                [(0x4701, 2), (0, 1), (2, 2)].forEach { put($0.0, $0.1) }
                p.forEach { put($0, 4) }
            }
            put(0x64, 1)
            b += [UInt8](repeating: 0, count: 60)
            let json = try #require(WsdImport.objects(Data(b), unit: 4000)), f = try #require(Clipboard.Fragment(text: json))
            #expect(f.objects.filter { $0.kind == .point }.count == 3)
            return f.objects.filter { $0.kind == .line }.count
        }
        #expect(try lines(closed: true) == 3)
        #expect(try lines(closed: false) == 2)
    }

    /// EE 的 π 刻度：一格 π/2 时间距另乘 π/2，读回来刻度仍是 π
    @Test func piAxesFromEduEditor() throws {
        var b = [UInt8](repeating: 0, count: 101)
        func put(_ v: Int, _ n: Int) { for i in 0..<n { b.append(UInt8(truncatingIfNeeded: v >> (8 * i))) } }
        [(40000, 4), (30000, 4), (1, 4), (0x320b, 2), (0x4_0700b7, 4), (0xffff, 2), (0x5006, 2), (0, 1), (3, 2)].forEach { put($0.0, $0.1) }
        for v in [10000, 20000, 2000, 5000, 38000, 28000] { put(v, 4) }
        for (flags, inc) in [(1 << 1 | 1 << 8, 0x8001_0002), (1 << 8, 10000)] { put(flags, 2); put(40, 2); put(10, 4); put(inc, 4) }
        put(0, 1)
        b += [UInt8](repeating: 0, count: 6 + 8 + 6 + 3 + 12 + 4 + 1 + 8 + 2 + 24 + 1)
        [(0xff01, 4), (0, 4), (80, 4), (0x400, 2), (0x302, 2)].forEach { put($0.0, $0.1) }
        b += [UInt8](repeating: 0, count: 60)
        let json = try #require(WsdImport.objects(Data(b), unit: 4000)), f = try #require(Clipboard.Fragment(text: json))
        guard case .axes(let spec)? = f.objects.first?.definition else { Issue.record("没有坐标轴"); return }
        #expect(spec.xExact?.latex(1) == "\\frac{\\pi}{2}" && spec.yTickStep == 1 && spec.xMax == 7 && spec.yMin == -2)
        #expect(f.objects[0].style.color == RGBA(0, 0, 0, 1))
    }

    @Test func sameBytesAsWindows() throws {
        #expect(sha(Data(WsdData.fileHeader)) == "77a7ff309a46e90b2fe19ac7df3eb8cc0f2451cffd646f23a98bceaed9b373db")
        for r in Self.reference {
            let wsd = try #require(try WsdExport.convert(fixture(r.name))).data
            #expect(sha(wsd) == r.wsd, "\(r.name)：导出的字节和 C# 版不同")
            let json = try #require(WsdImport.objects(wsd))
            #expect(sha(Data(numbered(json).utf8)) == r.json, "\(r.name)：读回来的对象和 C# 版不同")
        }
    }

    /// 点写成 EduEditor 自己的点（33 字节）；填充用填充色；线宽、字号按设置
    @Test func nativePointsFillsAndPrintSizes() throws {
        let e = try makeEditor("""
            A = (0, 0) [color=#2166d9]
            B = (4, 0)
            C = (1, 3)
            p = polygon(A, B, C) [color=#d93333, fill=0.3, dash=dashed]
            """)
        func bytes() throws -> [UInt8] { [UInt8](try #require(try Exporter.wsd(e, defaults: scratchDefaults())).data) }
        let plain = try bytes()
        // 标签：Times New Roman 斜体 9 磅，EduEditor 认成自带的“几何”样式
        func label(_ b: [UInt8], _ size: [UInt8]) -> Int { b.ranges(of: [0x4a, 0, 0x22, 0, 0x90, 0, 2, 0, 0, 0] + size + [0, 0, 0, 0]).count }
        #expect(label(plain, [0x84, 3]) == 1 && plain.count > WsdData.fileHeader.count + 6)
        let point: [UInt8] = [0x09, 0x31, 0x05, 0, 0, 4, 0xff, 0xff, 1, 0x60, 0, 1, 0]
        #expect(plain.ranges(of: point).count == 3)
        #expect(plain.ranges(of: [0x01, 0xff, 0x33, 0x33, 0xd9, 76, 0x64] as [UInt8]).count == 1)
        e.settings.value.wsdLineWidth = 0.35
        e.settings.value.eeLabelSize = 14
        let sized = try bytes()
        #expect(sized.count == plain.count && label(sized, [0x78, 5]) == 1)
        // 0.5.0 存下来的默认值换成新的，改过的留着
        #expect(AppSettings(merging: ["wsdLabelSize": 10.5]).eeLabelSize == 9 && AppSettings(merging: ["wsdLabelSize": 12.0]).eeLabelSize == 12)
        let json = try #require(WsdImport.objects(Data(sized), unit: e.prefs.eeImportUnit))
        let f = try #require(Clipboard.Fragment(text: json))
        #expect(Set(f.objects.filter { $0.kind == .point && !$0.hidden }.map(\.name)) == ["A", "B", "C"])
        // 普通 TikZ 不带这些选项
        let r = SketchRenderer(sketch: e.sketch, geometry: e.geometry, viewport: e.viewport)
        let rect = try #require(TikZExporter.exportRect(r))
        #expect(!TikZExporter(sketch: e.sketch, geometry: e.geometry, viewport: e.viewport, rect: rect, options: .init(settings: e.settings)).export().code.contains("ee "))
    }

    /// 和 .NET 的 ToString("0.######") 相同
    @Test func numbers() {
        for (v, s) in [(0, "0"), (-0.0, "0"), (1, "1"), (-2.5, "-2.5"), (0.1234565, "0.123457"), (0.0000004, "0"), (-0.0000004, "0"), (0.0000005, "0.000001"),
                       (9.9999996, "10"), (0.9999994, "0.999999"), (123456789, "123456789"), (1e16, "10000000000000000"), (1.0 / 3, "0.333333")] {
            #expect(WsdImport.number(v) == s)
        }
    }

    /// 导出再插入：形状、位置、线型、颜色都在，能撤销
    @Test func roundTrip() throws {
        let e = try makeEditor("""
            A = (0, 0)
            B = (3, 0)
            C = (1, 2)
            s = segment(A, B) [dash=dashed, color=red]
            t = segment(B, C) [dash=dotted]
            k = circle(C, A)
            a = arc(A, B, C)
            T = text(-2, 3) [label="\\\\text{图①}"]
            """)
        let r = try #require(try Exporter.wsd(e, defaults: scratchDefaults()))
        #expect(r.skipped.isEmpty)
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("geosketch-\(UUID().uuidString).WSD")
        defer { try? FileManager.default.removeItem(at: url) }
        try r.data.write(to: url)

        let t = try makeEditor("Z = (0, 0)")
        let undo = UndoManager()
        undo.groupsByEvent = false
        t.undoManager = undo
        undo.beginUndoGrouping()
        #expect(Clipboard.importFile(url, into: t))
        undo.endUndoGrouping()
        #expect(t.status.message == "已把 \(url.lastPathComponent) 里的图形还原成可编辑对象")

        func point(_ n: String) throws -> Vec2 {
            guard case .point(let p)? = t.geometry[t.id(n)] else { throw WsdExport.Failure(reason: "没有点 \(n)") }
            return p
        }
        let a = try point("A"), b = try point("B"), c = try point("C")
        #expect((b - a - Vec2(3, 0)).length < 1e-3 && (c - a - Vec2(1, 2)).length < 1e-3)
        let lines = t.sketch.objects.filter { $0.kind == .line }
        #expect(lines.map(\.style.dash) == [.dashed, .dotted])
        let red = try #require(e.sketch[e.id("s")]).style.color
        #expect(abs(lines[0].style.color.r - red.r) < 0.01 && abs(lines[0].style.color.g - red.g) < 0.01)
        guard case .circle(let center, let radius)? = t.geometry[t.id("c1")] else { Issue.record("没有圆"); return }
        #expect((center - c).length < 1e-3 && abs(radius - 5.0.squareRoot()) < 1e-3)
        guard case .arc(let arc)? = t.geometry[t.id("a1")], case .arc(let old)? = e.geometry[e.id("a")] else { Issue.record("没有弧"); return }
        #expect(abs(arc.radius - old.radius) < 1e-3 && abs(arc.sweep - old.sweep) < 1e-3 && abs(arc.start - old.start) < 1e-3)
        #expect(t.sketch.objects.first { $0.kind == .text }?.label.text == "\\text{图①}")

        undo.undo()
        #expect(t.sketch.objects.map(\.name) == ["Z"])
    }

    /// 多边形的描边是闭合的；离左上角很远的文字位置不变（坐标是 32 位）
    @Test func closedPolygonsAndFarText() throws {
        let wsd = try #require(try WsdExport.convert(#"""
            \begin{tikzpicture}[x=30bp, y=30bp]
            \draw (0,0) -- (3,0) -- (1,2) -- cycle;
            \draw (0,-1) -- (40,-1);
            \node at (39, 1) {远处的文字};
            \end{tikzpicture}
            """#))
        #expect(wsd.skipped.isEmpty)
        let e = try makeEditor("Z = (0, 0)")
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("geosketch-\(UUID().uuidString).wsd")
        defer { try? FileManager.default.removeItem(at: url) }
        // 本例是旧版 30 bp 图，按旧比例读回。
        e.settings.value.fixedEEScale = false
        try wsd.data.write(to: url)
        #expect(Clipboard.importFile(url, into: e))
        var lines: [LineGeom] = []
        for o in e.sketch.objects { if case .line(let l)? = e.geometry[o.id] { lines.append(l) } }
        #expect(lines.count == 4)      // 三角形三条，长线一条
        let long = try #require(lines.max { $0.direction.length < $1.direction.length })
        let text = try #require(e.sketch.objects.first { $0.kind == .text })
        guard case .text(let x, _) = text.definition else { Issue.record("不是文字"); return }
        #expect(abs(x - min(long.p.x, long.q.x) - 39) < 1.5)
    }

    @Test func failuresAreExplained() throws {
        // 写不进去的内容要说出来
        let ellipse = try makeEditor("A = (-1, 0)\nB = (1, 0)\nC = (0, 2)\ne = ellipse(A, B, C)")
        #expect(try Exporter.wsd(ellipse, defaults: scratchDefaults())?.skipped == ["椭圆"])
        let empty = try makeEditor("A = (0, 0)")
        empty.document.sketch.objects = []
        #expect(try Exporter.wsd(empty, defaults: scratchDefaults()) == nil)
        // 分段函数写成 plot (\x, …)，C# 版也转不了
        let piecewise = try makeEditor(#"f = piecewise("x^2", "", "0", "()", "2x+1", "0", "", "[)")"#)
        #expect(throws: WsdExport.Failure.self) { try Exporter.wsd(piecewise, defaults: scratchDefaults()) }

        let e = try makeEditor("Z = (0, 0)")
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("geosketch-\(UUID().uuidString).wsd")
        defer { try? FileManager.default.removeItem(at: url) }
        try Data(WsdData.fileHeader).write(to: url)
        #expect(!Clipboard.importFile(url, into: e) && e.sketch.objects.count == 1)
        #expect(e.status.message == "\(url.lastPathComponent) 里没有可识别的图形")
    }

    /// 截断、改坏的文件不能让程序崩溃
    @Test nonisolated func damagedFiles() throws {
        let wsd = [UInt8](try #require(try WsdExport.convert(fixture("圆和弧"))).data), start = WsdData.fileHeader.count + 14
        // 每个字节坏一次、截断一次：几千次，分到各个核上跑
        DispatchQueue.concurrentPerform(iterations: wsd.count - start) { k in
            let i = start + k
            var bad = wsd
            bad[i] = 0xff
            _ = WsdImport.objects(Data(bad[(start - 60)...]))
            _ = WsdImport.objects(Data(wsd[(start - 60)..<i]))
        }
    }

    /// 拷到 EE、拷贝为 PDF：只要所选的；什么都没选才是整个画板。文件导出仍是整个画板
    @Test func copiesOnlySelection() throws {
        let e = try makeEditor("ax = axes()\nA = point(-2, 0) [label=\"A\"]\nB = point(2, 0) [label=\"B\"]\ns = segment(A, B)\nO = point(0, 3) [label=\"Q\"]\nc = circle(O, 1)")
        func code(_ names: [String]) throws -> String {
            e.selection = Set(e.sketch.objects.filter { names.contains($0.name) }.map(\.id))
            return try #require(TikZExporter.eeDrawing(e, documentFont: false, only: Clipboard.sourceIDs(e))).tex(standalone: false)
        }
        let whole = try #require(TikZExporter.eeDrawing(e, documentFont: false)).tex(standalone: false)
        let all = try code([]), circle = try code(["c"]), segment = try code(["s", "A"])
        #expect(all == whole && all.contains("circle") && all.contains("eeaxes") && all.contains("$B$"))
        #expect(circle.contains("circle") && !circle.contains("eeaxes") && !circle.contains("$A$") && !circle.contains("$Q$"))
        #expect(segment.contains("$A$") && !segment.contains("$B$") && !segment.contains("$Q$") && !segment.contains("eeaxes"))
        #expect(try !WsdExport.convert(circle)!.data.isEmpty)
        // TikZ、CeTZ 窗口
        let ids = Clipboard.sourceIDs(e)     // 线段和 A
        let part = try #require(TikZExporter.sheet(e, percent: 60, documentFont: false, only: ids)), full = try #require(TikZExporter.sheet(e, percent: 60, documentFont: false))
        for (p, f) in [(part.export().code, full.export().code), (part.cetz.export().code, full.cetz.export().code)] {
            #expect(f.contains("circle")); #expect(f.contains("Q") && f.contains("$B$"))
            #expect(p.contains("$A$") && !p.contains("$B$") && !p.contains("$Q$"))
        }
        #expect(e.sketch.objects.allSatisfy { !$0.hidden })                      // 画板本身不动
        // PDF
        let pb = NSPasteboard(name: .init("geosketch-test-\(UUID().uuidString)")); defer { pb.releaseGlobally() }
        func size() throws -> CGSize {
            Exporter.copyToPasteboard(e, to: pb)
            let d = try #require(pb.data(forType: .pdf))
            return try #require(CGPDFDocument(CGDataProvider(data: d as CFData)!)?.page(at: 1)).getBoxRect(.mediaBox).size
        }
        e.selection = []; let big = try size(); #expect(e.status.message!.contains("整个画板"))
        e.selection = [e.sketch.objects.last!.id]; let small = try size(); #expect(e.status.message!.contains("所选的 1 个"))
        #expect(small.width < big.width * 0.7 && small.height < big.height * 0.7)
    }
}
