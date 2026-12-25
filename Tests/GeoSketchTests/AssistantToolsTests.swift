import AppKit
import Testing
import Foundation
import GeoKernel
@testable import GeoSketch

/// AI 助手在画板上的全部工具：每个正常用一遍，再把每个参数换成乱七八糟的值、给一批极端的脚本。
/// 模型什么都可能写出来：不能崩、不能卡、画板不能坏，回答不能是空的
@MainActor
@Suite struct AssistantToolsTests {
    private static let templates = AssistantCanvas.Templates(list: { "三角形" }, get: { $0 == "三角形" ? "A = point(0, 0)" : nil })

    private func plane(_ script: String = "") throws -> EditorModel {
        let e = EditorModel(document: SketchDocument(sketch: Sketch(objects: try ConstructionScript.parse(script))))
        e.viewSize = CGSize(width: 800, height: 600)
        return e
    }

    private func space(_ script: String = "") throws -> SpaceEditorModel {
        let doc = SketchDocument.fresh3D()
        if !script.isEmpty { doc.sketch.space = try ConstructionScript.parseSpace(script) }
        let e = SpaceEditorModel(document: doc)
        e.viewSize = CGSize(width: 800, height: 600)
        return e
    }

    private static func names(_ tools: [[String: Any]]) -> [(String, [String: Any])] {
        tools.compactMap { t in
            guard let f = t["function"] as? [String: Any], let n = f["name"] as? String else { return nil }
            return (n, (f["parameters"] as? [String: Any])?["properties"] as? [String: Any] ?? [:])
        }
    }

    private func ok(_ b: any AssistantBoard, _ name: String, _ args: [String: Any] = [:], failed: Bool = false) throws -> AssistantBoard.Result {
        let r = try #require(b.execute(name, args), "没有工具 \(name)")
        #expect(r.failed == failed && !r.text.isEmpty, "\(name)：\(r.text)")
        return r
    }

    @Test func everyPlaneTool() throws {
        let e = try plane(), b = e.makeAssistantBoard()
        b.templates = Self.templates
        _ = b.begin("画")
        #expect(try ok(b, "canvas_edit", ["set": "A = point(0,0)\nB = point(4,0)\nC = point(0,3)\nt = polygon(A,B,C)\na = slider(-2,-5,5)\nax = axes()\nf = function(\"ax^2\")"]).text.contains("新增"))
        #expect(try ok(b, "canvas_edit", ["rename": [["from": "A", "to": "O"]], "set": "B = point(5,0)"]).text.contains("B"))
        _ = try ok(b, "canvas_edit", ["remove": ["O"]], failed: true)
        #expect(e.sketch.objects.contains { $0.name == "O" })
        #expect(try ok(b, "canvas_read").text.contains("polygon(O, B, C)"))
        #expect(try ok(b, "canvas_measure", ["expressions": ["len(O,B)"]]).text.contains("5"))
        _ = try ok(b, "canvas_measure")
        #expect(try ok(b, "canvas_look").png != nil)
        _ = try ok(b, "canvas_select", ["names": ["B"]]); #expect(e.selectedObjects.map(\.name) == ["B"])
        _ = try ok(b, "canvas_select", ["names": ["没有"]], failed: true)
        _ = try ok(b, "list_templates"); _ = try ok(b, "get_template", ["template": "三角形"]); _ = try ok(b, "get_template", ["template": "没有"], failed: true)
        _ = try ok(b, "canvas_edit", ["remove": ["O"], "cascade": true]); #expect(!e.sketch.objects.contains { $0.name == "t" })
        #expect(b.execute("没有这个工具", [:]) == nil)
        #expect(b.end())
    }

    @Test func everySpaceTool() throws {
        let e = try space(), b = e.makeAssistantBoard()
        b.templates = Self.templates
        _ = b.begin("画")
        _ = try ok(b, "canvas_edit", ["set": "O = point3(0,0,0)\nc = cube(O, 2)\nP = point3(3,0,0)\ns = segment3(O, P)"])
        _ = try ok(b, "canvas_edit", ["rename": [["from": "P", "to": "Q"]], "set": "Q = point3(4,0,0)"])
        _ = try ok(b, "canvas_edit", ["remove": ["O"]], failed: true)
        #expect(try ok(b, "canvas_read").text.contains("cube(O, 2)"))
        #expect(try ok(b, "canvas_measure", ["expressions": ["volume(c)", "dist(O,Q)"]]).text.contains("8"))
        _ = try ok(b, "canvas_measure")
        #expect(try ok(b, "canvas_look").png != nil)
        _ = try ok(b, "canvas_select", ["names": ["Q"]]); #expect(e.selectedNames == ["Q"])
        _ = try ok(b, "canvas_motion", ["objects": [["name": "视角", "seconds": 4, "degrees": -180]]]); #expect(!e.tracks.isEmpty)
        _ = try ok(b, "canvas_motion", ["objects": [["name": "视角", "remove": true]]]); #expect(e.tracks.isEmpty)
        _ = try ok(b, "canvas_motion", ["objects": [["name": "没有"]]], failed: true)
        _ = try ok(b, "list_templates")
        #expect(b.end())
    }

    /// 乱填：每个参数一次换掉一个
    @Test(arguments: [false, true]) func junkArguments(solid: Bool) throws {
        let junk: [Any] = [NSNull(), "", "乱写 {", 0, -1, 1e300, true, [Any](), [1], [NSNull()], [String: Any](), [[String: Any]()], [""], ["name": "视角"], [["name": "视角", "seconds": 1e300, "degrees": -1e300]], [["name": "视角", "seconds": -1, "degrees": 0]], [["from": "A", "to": "A"]], [["from": "A", "to": "1 +"]], [["from": "A", "to": ""]], [["from": 1]]]
        let e: any AssistantHost = solid ? try space("A = point3(0,0,0)\nc = cube(A, 2)") : try plane("A = point(0,0)\nB = point(1,2)\ns = segment(A,B)")
        let b = e.makeAssistantBoard()
        b.templates = Self.templates
        _ = b.begin("改")
        var n = 0
        for (name, props) in Self.names(type(of: b).tools(vision: true, templates: true)) where name != "canvas_record" {
            for args in [[:]] + props.keys.sorted().flatMap({ k in junk.map { [k: $0] } }) {
                let r = try #require(b.execute(name, args), "没有工具 \(name)")
                #expect(!r.text.isEmpty, "\(name) \(args)")
                n += 1
            }
        }
        #expect(n > 100)
        // 画板没有坏，还能接着用
        _ = try ok(b, "canvas_edit", ["set": solid ? "Z = point3(1,1,1)" : "Z = point(1,1)"])
        _ = try ok(b, "canvas_look")
        _ = b.end()
    }

    static let wild: [String] = [
        "f = function(\"" + String(repeating: "(", count: 3000) + "x" + String(repeating: ")", count: 3000) + "\")",
        "f = function(\"" + String(repeating: "-", count: 9000) + "x\")", "f = function(\"" + String(repeating: "1+", count: 1900) + "x\")",
        "f = function(\"10^300*x\")", "f = function(\"1/0\")", "f = function(\"\")", "f = function(\"tan(1/x)\")", "a = slider(5, 5, -5)", "a = slider(1e300, -1e300, 1e300, 1e-300)",
        "ax = axes(xStep=0, yStep=0)", "ax = axes(xStep=1e-12)", "ax = axes(xMin=5, xMax=-5)", "ax = axes(polar=true, xStep=1e-9)", "g = grid(columns=3, rows=3, cell=1e300)", "g = grid(columns=4, rows=4, major=1e300, left=1e300)",
        "A = point(1e300, -1e300)\nB = point(0, 0)\nc = circle(A, B)", "A = point(-1e9, 1e9)\nB = point(1e9, -1e9)\nC = point(1e9, 1e9)\np = polygon(A, B, C) [pattern=hatch]", "A = point(0, 0)\nB = point(0, 0)\nl = line(A, B)\nm = perpendicular(l, A)",
        "A = point(0, 0)\nB = point(1e-300, 0)\nc = circle(A, B)", "A = point(0, 0) [label=\"\\frac{\"]", "T = text(0, 0) [label=\"{{1/0}} {{没有}} {{10^300}}\"]", "s = sequence(\"n^n^n\", N=50)", "s = sequence(\"1/n\", N=1000000000)", "A = ", "没有这个(1)",
    ]
    static let wildSpace: [String] = [
        "O = point3(0,0,0)\nc = cube(O, 0)", "O = point3(0,0,0)\nc = cube(O, -2)", "O = point3(0,0,0)\nc = cube(O, 1e300)", "O = point3(1e300,0,0)\nP = point3(0,0,1e300)\ns = segment3(O, P)", "O = point3(0,0,0)\nP = point3(1e-300,0,0)\nl = line3(O, P)",
        "s = surface3(\"1/(x-x)\")", "s = surface3(\"10^300*x*y\")", "O = point3(0,0,0)\nv = pyramid3(O, 0, 1, 1)", "O = point3(0,0,0)\nv = prism3(O, 100000, 1, 1)", "view(1e300, 1e300)", "view(0, 0, scale=0)", "axes3(length=1e300)", "A = point(0,0)",
    ]

    /// 极端的脚本：画进开着的画板，再看图、量、读
    @Test func wildScripts() throws {
        for (solid, list) in [(false, Self.wild), (true, Self.wildSpace)] {
            for s in list {
                let e: any AssistantHost = solid ? try space() : try plane(), b = e.makeAssistantBoard()
                _ = b.begin("画")
                let start = Date()
                for (name, args) in [("canvas_edit", ["set": s]), ("canvas_look", [:]), ("canvas_measure", [:]), ("canvas_read", [:])] as [(String, [String: Any])] {
                    #expect(b.execute(name, args)?.text.isEmpty == false, "\(name)：\(s.prefix(60))")
                }
                _ = b.end()
                #expect(Date().timeIntervalSince(start) < 20, "太慢：\(s.prefix(60))")
            }
        }
    }

    /// 走完整的对话：录动画、对照图片、参数不是 JSON、没有的工具，每个调用都有回答
    @Test(arguments: [false, true]) func wholeConversation(solid: Bool) async throws {
        let store = AIConfigStore(url: FileManager.default.temporaryDirectory.appendingPathComponent("geosketch-ai-\(UUID().uuidString)/AI.json"))
        store.value.entry.key = "k"
        func call(_ n: String, _ a: String) -> [String: Any] { ["id": "c\(UUID())", "type": "function", "function": ["name": n, "arguments": a]] }
        let move = solid ? call("canvas_motion", #"{"objects":[{"name":"视角","seconds":1}]}"#) : call("canvas_edit", #"{"set":"a = slider(1,0,2) [anim=true]"}"#)
        let calls = [call("canvas_record", #"{"seconds":0.2}"#), move, call("canvas_record", #"{"seconds":0.2}"#), call("canvas_compare", #"{"image":1e300}"#), call("canvas_edit", #"{"set":"#),
                     call("canvas_edit", "[1]"), call("没有这个", "{}"), call("", ""), call("canvas_read", "")]
        var seen: [[String: Any]] = [], step = 0
        let e: any AssistantHost = solid ? try space("O = point3(0,0,0)\nc = cube(O, 2)") : try plane("A = point(0,0)\nB = point(1,1)\ns = segment(A,B)")
        let a = Assistant(store: store, mcp: nil) { m, _, _ in
            await MainActor.run { seen = m; step += 1; return step == 1 ? .init(calls: calls) : .init(text: "好了") }
        }
        a.draft = "录一段"
        a.send(e)
        for _ in 0..<6000 where a.busy { try await Task.sleep(nanoseconds: 5_000_000) }
        try #require(!a.busy)
        let out = seen.filter { $0["role"] as? String == "tool" }.map { $0["content"] as? String ?? "" }
        #expect(out.count == calls.count && out.allSatisfy { !$0.isEmpty })
        #expect(out.contains { $0.hasPrefix("已录好") } && !out.contains { $0.contains("operation") } && out[3].contains("没有第") && out[4].contains("JSON") && out[5].contains("JSON") && out[6].contains("没有工具"), "\(out)")
    }
}
