import Testing
import Foundation
import GeoKernel
@testable import GeoSketch

/// 插件里的程序：开头的注释、交给程序的内容、真的运行一次、写回画板
@MainActor
@Suite(.serialized)
struct PluginCommandTests {
    private func makeEditor(_ script: String, select: [String] = []) throws -> EditorModel {
        let e = EditorModel(document: SketchDocument(sketch: Sketch(objects: try ConstructionScript.parse(script))))
        e.viewSize = CGSize(width: 800, height: 600)
        e.undoManager = UndoManager()
        e.selection = Set(e.sketch.objects.filter { select.contains($0.name) }.map(\.id))
        return e
    }
    /// 运行一段程序，等它交回来
    private func run(_ code: String, on e: EditorModel, file: PluginInput.File? = nil) async throws -> PluginHost.Reply {
        let c = Plugin.Command(id: "test", code: code)
        try #require(c.problem == nil, "\(c.problem ?? "")")
        let input = try e.pluginInput(c, file)
        return await withCheckedContinuation { k in PluginHost.start(code, input) { k.resume(returning: $0) } }
    }

    @Test func headerIsRead() throws {
        let c = Plugin.Command(code: """
        // @name 导出  表格
        // @help 说明 文字
        // @author 某人
        // @version 1.2
        // @kind export CSV
        // @param n:int 5 3..20 边数
        // @param r "a b" 名字
        // @param k 实线|虚线 线型
        // @param t 1.5 0..
        function run(geo) {}
        // @param late 1
        """)
        #expect(c.problem == nil && c.name == "导出 表格" && c.help == "说明 文字" && c.author == "某人" && c.version == "1.2" && c.kind == .save("csv") && c.title == "导出 表格…")
        #expect(c.params.map(\.name) == ["n", "r", "k", "t"] && c.params.map(\.kind) == [.integer, .text, .choice, .number] && c.params[0].min == 3 && c.params[0].max == 20)
        #expect(c.params[0].shownTitle == "边数" && c.params[1].value == "a b" && c.params[2].options?.map(\.value) == ["实线", "虚线"] && c.params[3].min == 0 && c.params[3].max == nil)
        #expect(Plugin.Command(code: "// @name a\n// @kind import .csv txt\nfunction run(geo) {}").kind == .open(["csv", "txt"]))
        for bad in ["function run(g) {}", "// @name a", "// @name a\n// @what\nrun", "// @name a\n// @kind export\nrun", "// @name a\n// @kind export ../x\nrun", "// @name a\n// @param n\nrun",
                    "// @name a\n// @param n 5 6..9 数\nrun", "// @name a\n// @param n 1\n// @param n 2\nrun", "// @name a\n// @param 甲-乙 1\nrun", "// @name a\n// @param n:what 1\nrun", ""] {
            #expect(Plugin.Command(code: bad).problem != nil, "\(bad)")
        }
    }

    @Test func pluginFilesCarryPrograms() throws {
        let code = PluginGuide.sample
        // 单独的 .js
        let p = try Plugin.read(Data(code.utf8))
        #expect(p.name == "拟合直线" && p.programs.count == 1 && p.tools.isEmpty && p.id == "拟合直线")
        // 存成 .gsplugin 再读回来；手写时直接写一段文字
        let back = try Plugin.read(p.file())
        let text = String(decoding: try p.file(), as: UTF8.self)
        #expect(back.commands == p.commands && back.id == p.id && text.contains("\"format\" : 4"))
        let two = try Plugin.read(JSONEncoder().encode(["name": .string("两个"), "commands": .array([.string(code), .string(code)])] as [String: JSONValue]))
        #expect(two.programs.count == 2 && Set(two.programs.map(\.id)).count == 2)
        #expect(throws: Plugin.Failure.self) { try Plugin.read(Data(#"{"name":"x","commands":["没有名字"]}"#.utf8)) }
        #expect(throws: Plugin.Failure.self) { try Plugin.read(Data("随便写的".utf8)) }
        // 仓库
        let d = UserDefaults(suiteName: "plugin-commands")!; d.removePersistentDomain(forName: "plugin-commands")
        let s = PluginStore(defaults: d)
        s.install(p)
        #expect(s.commands.map(\.name) == ["拟合直线"] && PluginStore(defaults: d).commands == s.commands)
        s.setEnabled(p.id, false); #expect(s.commands.isEmpty); s.setEnabled(p.id, true)
        s.changeMyCommands { $0.append(p.programs[0]) }          // 自己写的和装的编号一样
        s.install(p)
        #expect(Set(s.commands.map(\.id)).count == 2)
        s.remove(p.id); s.changeMyCommands { $0.removeAll() }
        #expect(s.plugins.isEmpty)
    }

    /// 说明里的例子、构造脚本都要真的能用
    @Test func guideWorks() async throws {
        let blocks = PluginGuide.text.components(separatedBy: "```")
        let js = try #require(blocks.first { $0.hasPrefix("js\n") }).dropFirst(3)
        let c = Plugin.Command(code: String(js))
        #expect(c.problem == nil && c.params.count == 4, "\(c.problem ?? "")")
        let script = try #require(blocks.first { $0.hasPrefix("\nA = (0, 0)") })
        let e = try makeEditor("C = (1, 3)")
        #expect(try e.applyScript(script + "\nq = segment(A, C) [color=red, width=2, dash=dashed, label=\"P_1\"]\nw = circle(A, C) [fill=0.2, showLabel=false, hidden]", action: "试").broken.isEmpty)
        let doc = try String(contentsOf: URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent().appendingPathComponent("docs/插件说明.md"), encoding: .utf8)
        #expect(doc.contains(PluginGuide.text.components(separatedBy: "\n").dropFirst(4).joined(separator: "\n")), "docs/插件说明.md 要和 PluginGuide 一致")
    }

    @Test func sampleDrawsAndUndoes() async throws {
        let e = try makeEditor("A = (0, 1)\nB = (1, 3)\nC = (2, 5)", select: ["A", "B", "C"]), before = e.sketch
        let r = try await run(PluginGuide.sample, on: e)
        #expect(r.error == nil && r.script == "f = function(\"2*x+(1)\")" && r.message == "斜率约为 2.000", "\(r)")
        e.finishPlugin(Plugin.Command(id: "test", code: PluginGuide.sample), r)
        #expect(e.sketch.objects.count == 4 && e.status.message == "斜率约为 2.000" && e.selection.count == 1)
        e.undoManager?.undo()
        #expect(e.sketch == before)
        // 名字用过了
        let again = try makeEditor("A = (0, 1)\nf = (1, 3)", select: ["A", "f"])
        #expect(try await run(PluginGuide.sample, on: again).script?.hasPrefix("f1 = ") == true)
        // 没选点：程序自己说明原因
        e.selection = []
        let none = try await run(PluginGuide.sample, on: e)
        #expect(none.error == "先选中两个以上的点")
        e.finishPlugin(Plugin.Command(id: "test", code: PluginGuide.sample), none)
        #expect(PluginStore.shared.problems["test"]?.contains("先选中") == true && e.sketch == before)
        PluginStore.shared.problems["test"] = nil
    }

    @Test func inputDescribesTheBoard() async throws {
        let e = try makeEditor("A = (0, 0)\nB = (3, 4)\ns = segment(A, B)\nc = circleRadius(A, 2)\nt = polygon(A, B, C)\nC = (3, 0)\nf = function(\"x^2\")\na = slider(2, 0, 5)".replacingOccurrences(of: "t = polygon(A, B, C)\nC = (3, 0)", with: "C = (3, 0)\nt = polygon(A, B, C)"), select: ["f", "s"])
        let r = try await run("""
        // @name x
        // @param n:int 3 边数
        // @param w a*2 宽
        // @param k 甲|乙
        function run(geo) {
          const s = geo.find("s"), c = geo.find("c"), t = geo.find("t"), f = geo.find("f"), a = geo.find("a")
          const y = f.points.find(p => Math.abs(p[0]) < 0.05)
          return [s.length, s.type, s.points[1], c.radius, t.points.length, f.expression, f.points.length, Math.abs(y[1]) < 0.01, a.value, geo.params.n, geo.params.w, geo.params.k,
            geo.selection.length, geo.selected("line").length, geo.view.xmax > geo.view.xmin, geo.find("A").free, geo.find("s").free, s.script, geo.num(1e-7), geo.num(-0.5)].join("|")
        }
        """, on: e)
        #expect(r.text == "5|segment|3,4|2|3|x^2|401|true|2|3|4|甲|2|1|true|true|false|s = segment(A, B)|0.000000100|-0.5", "\(r)")
    }

    @Test func exportsAndImports() async throws {
        let e = try makeEditor("A = (0, 0)\nB = (3, 4)\ns = segment(A, B) [dash=dashed]\nT = text(1, 1) [label=\"\\text{说明}\"]")
        let out = Plugin.Command(id: "test", code: """
        // @name 导出
        // @kind export txt
        function run(geo) {
          const l = geo.shapes.find(s => s.type === "line" && s.object === "s")
          return [Math.round(Math.hypot(l.x2 - l.x1, l.y2 - l.y1)), l.strokeDasharray.length > 0, l.stroke.startsWith("#"), geo.shapes.some(s => s.type === "text" && s.text.includes("说明")), geo.size.width > 0, geo.svg.includes("metadata")].join()
        }
        """)
        let r = try await run(out.code, on: e)
        #expect(r.text == "\(Int((5 * e.sketch.view.scale).rounded())),true,true,true,true,false", "\(r)")
        // 二进制
        #expect(try await run("// @name b\n// @kind export bin\nfunction run() { return new Uint8Array([1, 2, 255]) }", on: e).base64 == "AQL/")
        // GBK 的表格；名字撞了自动改名，已有的不动
        let csv = Plugin.Command(id: "test", code: """
        // @name 导入
        // @kind import csv
        function run(geo) {
          const rows = geo.file.text.trim().split(/\\r?\\n/).slice(1).map(l => l.split(","))
          return rows.map(([n, x, y]) => `${n} = (${x}, ${y})`).join("\\n")
        }
        """)
        let gbk = Data([0xC3, 0xFB, 0xD7, 0xD6]) + Data(",x,y\r\nA,7,8\r\nQ,1,2\r\n".utf8)
        let i = try await run(csv.code, on: e, file: .init(name: "a.csv", base64: gbk.base64EncodedString()))
        #expect(i.text == "A = (7, 8)\nQ = (1, 2)", "\(i)")
        e.finishPlugin(csv, i)
        #expect(e.sketch.objects.count == 6 && e.geometry[e.sketch.objects[0].id] == .point(Vec2(0, 0)) && Set(e.sketch.objects.map(\.name)).count == 6)
    }

    /// docs/插件示例 里的都能用
    @Test func examplesWork() async throws {
        let dir = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent().appendingPathComponent("docs/插件示例")
        let files = try FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil).filter { $0.pathExtension == "js" }
        #expect(files.count == 3)
        for f in files { #expect(try Plugin.read(Data(contentsOf: f)).programs[0].name == f.deletingPathExtension().lastPathComponent.precomposedStringWithCanonicalMapping) }
        func code(_ n: String) throws -> String { try String(contentsOf: dir.appendingPathComponent(n + ".js"), encoding: .utf8) }
        let e = try makeEditor("A = (-1, 2)\nB = (0, 1)\nC = (1, 2)\nD = (2, 5)", select: ["A", "B", "C", "D"])
        let fit = try await run(code("拟合曲线"), on: e)
        #expect(fit.message == "R² = 1.0000", "\(fit)")
        e.finishPlugin(Plugin.Command(id: "test", code: try code("拟合曲线")), fit)
        guard case .function(let g)? = e.geometry[e.sketch.objects.last!.id], let q = g.point(at: 3) else { Issue.record("没有作出曲线"); return }
        #expect(abs(q.y - 10) < 1e-6)
        let out = try await run(code("导出坐标表"), on: e)
        #expect(out.text == "\u{feff}名字,x,y\nA,-1,2\nB,0,1\nC,1,2\nD,2,5\n", "\(out)")
        let back = try await run(code("表格描点"), on: e, file: .init(name: "a.csv", base64: Data(out.text!.utf8).base64EncodedString()))
        #expect(back.script == "A1 = (-1, 2)\nB1 = (0, 1)\nC1 = (1, 2)\nD1 = (2, 5)", "\(back)")
    }

    /// 写错、死循环、想联网：都要停得下来、说得清楚，下一次还能用
    @Test func badProgramsAreContained() async throws {
        let e = try makeEditor("A = (0, 0)"), before = e.sketch
        let old = PluginHost.limit
        PluginHost.limit = 700
        defer { PluginHost.limit = old }
        func r(_ body: String) async throws -> PluginHost.Reply { try await run("// @name x\n" + body, on: e) }
        let loop = try await r("function run() { for (;;) {} }")
        #expect(loop.error?.contains("还没算完") == true)
        let deep = try await r("function run() {\n  return 甲.乙\n}")
        #expect(deep.line == 3 && deep.error != nil, "\(deep)")
        let syntax = try await r("function run( {\n}")
        #expect(syntax.error != nil && syntax.line.map { $0 <= 3 } != false, "\(syntax)")
        #expect(try await r("function run() {}").error?.contains("return") == true)
        #expect(try await r("const run = 3").error?.contains("function run") == true)
        #expect(try await r("async function run() { await new Promise(() => {}) }").error?.contains("还没算完") == true)
        // 出不去：每一样都要失败
        let out = try await r("""
        async function run() {
          const open = []
          const tryIt = async (n, f) => { try { await f(); open.push(n) } catch {} }
          await tryIt("fetch", () => fetch("https://example.com/"))
          await tryIt("本机", () => fetch("http://127.0.0.1:8765/"))
          await tryIt("文件", () => fetch("file:///etc/hosts"))
          await tryIt("xhr", () => { const x = new XMLHttpRequest(); x.open("GET", "https://example.com/", false); x.send() })
          await tryIt("import", () => importScripts("https://example.com/a.js"))
          await tryIt("socket", () => new Promise((ok, no) => { const s = new WebSocket("wss://example.com/"); s.onopen = ok; s.onerror = no }))
          await tryIt("db", () => new Promise((ok, no) => { const d = indexedDB.open("x"); d.onsuccess = ok; d.onerror = no }))
          await tryIt("eval", () => eval("1"))
          for (const n of ["window", "document", "localStorage", "webkit"]) if (typeof globalThis[n] !== "undefined") open.push(n)
          return "通的：" + open.join()
        }
        """)
        #expect(out.text == "通的：" || out.error?.contains("还没算完") == true, "\(out)")
        #expect(try await r("function run() { return '好' }").text == "好")
        // 交回来的脚本有错：画板不变
        let c = Plugin.Command(id: "test", code: "// @name x\nfunction run() {}")
        for bad in ["B = 乱写(", "B = midpoint(没有, A)", "A = midpoint(A, A)"] {
            e.finishPlugin(c, .init(script: bad))
            #expect(e.sketch == before && PluginStore.shared.problems["test"] != nil, "\(bad)")
        }
        e.finishPlugin(c, .init(script: "  "))
        #expect(e.sketch == before)
        PluginStore.shared.problems["test"] = nil
    }
}
