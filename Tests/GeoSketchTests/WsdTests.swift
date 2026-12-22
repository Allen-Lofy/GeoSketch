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
        ("点和线", "09f486626be6a2e56c26b967867ab95c032eb943f0d94c23aaf8d9d432808773",
         "a8aebacf45ebeeca678ce6da8aa50e7da211b67b2d8e7f2a0dc8f29e61919a23"),
        ("圆和弧", "7fcb2f96dd6642d42f50f97984b0ae44baf3e733fb9510108e5553815b24a0e4",
         "daeacd0aea9b15b4f8b75583af381c0941c66acf7da64b6426bacf2bd0dd4e7d"),
        ("多边形和文字", "877b1d1c038250451acd5a1d724386206a1ac1e1eeae92e0b8da41d9ac6a44ae",
         "a195dbb2efc641c916589eb700e1d901109053fa097f5661c57609c0d2a0b809"),
        ("坐标轴和函数", "1c2eab550aaa9e001fa1bdf0ca028dd8c6fe5f8bce211a27ca3f957594537b93",
         "2c97a36ad324504ec50e5a7a3a3b6c1d0f0d6add5d52222ed1ee7bb574d7438c"),
        ("各种写法", "b2af3e60426b468f8a4002989539cd59e69e364149e969d4a657c47b13a2f601",
         "c05bc76fd8fdd60fbae4a540ed2960cac043a0bb3d53d57b0fa7a2d5dd5e3930"),
        ("标注", "37bf15c95bbbaa77e71186dd7e3afe7ba9c0dc52a70a6fe0c7eaa273e0beb203",
         "34a96581117918921a1068b9a53f13696108d009bd7e991b20446c6e6ec9e907"),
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

    @Test func sameBytesAsWindows() throws {
        #expect(sha(Data(WsdData.fileHeader)) == "77a7ff309a46e90b2fe19ac7df3eb8cc0f2451cffd646f23a98bceaed9b373db")
        for r in Self.reference {
            let wsd = try #require(try WsdExport.convert(fixture(r.name))).data
            #expect(sha(wsd) == r.wsd, "\(r.name)：导出的字节和 C# 版不同")
            let json = try #require(WsdImport.objects(wsd))
            #expect(sha(Data(numbered(json).utf8)) == r.json, "\(r.name)：读回来的对象和 C# 版不同")
        }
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
