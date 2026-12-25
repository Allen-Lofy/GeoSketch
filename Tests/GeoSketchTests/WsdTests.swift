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
        ("各种写法", "8d60ab64ea19d964df222efb9e932623e1a7278190cba77c8bdd83abe786c439",
         "8aff3902e09e43e24e9a47a15760e93f37d060c4d1e019dc0cd62a879db28d78"),
        ("圆和弧", "93a484a45802c11f92c8f569c9f6119419a8d4ad644c38ebb5bd961ff24d444b",
         "4572d681163ec9407ec878b2e9b6367b00f588354737e5361a25c3b488b96bf6"),
        ("坐标轴和函数", "02f7faa769e65e0e73e95e2e947902a21b37e875003ff067be4fe58e4d42ae0e",
         "2c97a36ad324504ec50e5a7a3a3b6c1d0f0d6add5d52222ed1ee7bb574d7438c"),
        ("多边形和文字", "567139670df3b960ae14db2270db61e9ddf14fbdb1f83355a5369270804742ef",
         "1b088bd3172895e428419ae89f776fa734ba4a83e778e002a69c95440697461e"),
        ("标注", "769e5e4dc983a9d2c923627df57bfe8bca58f4329a6459ef961b1d02eed61aac",
         "34a96581117918921a1068b9a53f13696108d009bd7e991b20446c6e6ec9e907"),
        ("点和填充", "1639306b4a9b7204d79f9fd3a8b1c362c73f29d96bc5989fa333921994e20985",
         "a54973f5dba7f2faed6ac8d5aaa108e80e155d82db8b9ac1efc0af2c7efaec84"),
        ("点和线", "98708c8ae21912c95e7591ed55a697e5b08e2702963be1be919edc453eda2701",
         "a8aebacf45ebeeca678ce6da8aa50e7da211b67b2d8e7f2a0dc8f29e61919a23"),
    ]

    private func sha(_ d: Data) -> String { SHA256.hash(data: d).map { String(format: "%02x", $0) }.joined() }
    private func fixture(_ name: String) throws -> String {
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

    @Test func eeOriginLabel() throws {
        let e = try makeEditor("ax = axes()\nA = (1,1)")
        var spec = AxesSpec()
        spec.originLabel = "Q"
        func copy() throws -> String {
            e.document.sketch.objects[0].definition = .axes(spec)
            let before = e.sketch
            let drawing = try #require(TikZExporter.eeDrawing(e, documentFont: false, originOnly: true))
            #expect(e.sketch == before)
            return drawing.code
        }
        let original = try copy()
        #expect(original.contains("circle[radius=0.496bp]") && original.contains("$Q$"))
        spec.originStyle.offset = Vec2(-20, -15)
        let moved = try copy()
        #expect(original != moved && moved.contains("$Q$"))
        spec.showOrigin = false
        let hidden = try copy()
        #expect(!hidden.contains("$Q$") && !hidden.contains("circle[radius=0.496bp]"))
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
    @Test func damagedFiles() throws {
        let wsd = [UInt8](try #require(try WsdExport.convert(fixture("圆和弧"))).data), start = WsdData.fileHeader.count + 14
        for i in start..<wsd.count {
            var bad = wsd
            bad[i] = 0xff
            _ = WsdImport.objects(Data(bad[(start - 60)...]))
            _ = WsdImport.objects(Data(wsd[(start - 60)..<i]))
        }
    }
}
