import AppKit
import Testing
import GeoKernel
@testable import GeoSketch

@MainActor
@Suite struct Helper {
    let p = HelperTool.Preferences(defaults: scratchDefaults(), domain: "local.geosketch.unit-test")
    func call(_ r: [String: Any]) throws -> [String: Any] { try HelperTool.handle(r, preferences: p) }
    func message(_ r: [String: Any]) -> String {
        do { _ = try call(r); return "" } catch let e as HelperTool.Failure { return e.message } catch { return "\(error)" }
    }
    func json(_ t: String) throws -> Any { try JSONSerialization.jsonObject(with: JSONEncoder().encode(Sketch(objects: try ConstructionScript.parse(t)))) }

    @Test func catalogCoversEverySetting() {
        #expect(Set(AppSettings.catalog.map(\.key)) == Set(AppSettings.dictionary(AppSettings())!.keys).subtracting(["newGrid", "newFrame"]))   // 这两项是整个图形的样子，在属性栏里记
        #expect(AppSettings.catalog.count == Set(AppSettings.catalog.map(\.key)).count)
    }

    @Test func gridAndStylePreferences() throws {
        let changes: [String: Any] = ["alignmentGrid": ["enabled": true, "visible": false, "spacing": 0.5] as [String: Any],
                                      "creationStyles": ["point": ["hollow": true], "line": ["dash": "dashed"]] as [String: Any]]
        _ = try call(["op": "settings.set", "changes": changes])
        let v = SettingsStore.stored(p.defaults)
        #expect(v.alignmentGrid == AlignmentGrid(enabled: true, visible: false, spacing: 0.5))
        #expect(v.creationStyles.point?.hollow == true && v.creationStyles.line?.dash == .dashed)
        let bad: [String: Any] = ["enabled": true, "visible": true, "spacing": 0]
        #expect(message(["op": "settings.set", "changes": ["alignmentGrid": bad]]).contains("格距"))
        #expect(message(["op": "settings.set", "changes": ["creationStyles": ["point": ["pointSize": -2]]]]).contains("点大小"))
        #expect(p.settings.value == v)
        _ = try call(["op": "settings.set", "reset": ["alignmentGrid", "creationStyles"]])
        #expect(p.settings.value == AppSettings())
    }

    @Test func settings() throws {
        let out = try call(["op": "settings.set", "changes": ["labelLines": true, "newBackground": "#FFF0E0", "snapStrength": 2, "relationKey": "shift"]])
        #expect((out["changed"] as! [[String: Any]]).count == 4)
        let v = p.settings.value
        #expect(v.labelLines && v.snapStrength == 2 && v.relationKey == .shift && abs(v.newBackground.g - 240.0 / 255) < 1e-9)
        #expect(SettingsStore.stored(p.defaults) == v)                          // 存下来了
        #expect(message(["op": "settings.set", "changes": ["nope": 1]]).contains("没有 nope"))
        #expect(message(["op": "settings.set", "changes": ["labelLines": "yes"]]).contains("labelLines"))
        #expect(message(["op": "settings.set", "changes": ["relationKey": "command"]]).contains("不能相同"))
        #expect(message(["op": "settings.set", "changes": ["snapStrength": 99]]).contains("0.25"))
        #expect(message(["op": "settings.set", "changes": ["newBackground": "red"]]).contains("#RRGGBB"))
        #expect(p.settings.value == v)                                          // 出错时什么都不改
        _ = try call(["op": "settings.set", "reset": ["labelLines"]])
        #expect(!p.settings.value.labelLines && p.settings.value.snapStrength == 2)
        _ = try call(["op": "settings.set", "reset": ["all"]])
        #expect(p.settings.value == AppSettings())
    }

    @Test func runningAppReloads() throws {
        // 另一个进程（同一份偏好）改了之后，App 里的 store 重新读
        let s = SettingsStore(defaults: p.defaults), w = WorkspaceStore(defaults: p.defaults), k = ShortcutStore(defaults: p.defaults)
        _ = try call(["op": "settings.set", "changes": ["showCommandInput": true]])
        _ = try call(["op": "workspace.change", "action": "create", "name": "我的", "tools": ["point", "线段"], "use": true])
        _ = try call(["op": "shortcut.set", "action": "tool:divide", "combo": "Shift+Cmd+K"])
        s.reload(); w.reload(); k.reload()
        #expect(s.value.showCommandInput && w.current.name == "我的" && w.current.tools == ["point", "segment"])
        #expect(k.combo(Tool.divide)?.stored == KeyCombo(stored: "shift+cmd+k")?.stored)
        _ = try call(["op": "workspace.change", "action": "delete", "workspace": "我的"])
        w.reload()
        #expect(w.current.name != "我的" && w.all.contains { $0.id == w.currentID })
    }

    /// MCP 整理分栏、分组：收成一格、拆开、整份重排、回到默认；写错了什么都不改
    @Test func workspaceLayout() throws {
        func change(_ r: [String: Any]) throws { _ = try call(["op": "workspace.change", "action": "update", "workspace": "常用"].merging(r) { $1 }) }
        func why(_ r: [String: Any]) -> String { message(["op": "workspace.change", "action": "update", "workspace": "常用"].merging(r) { $1 }) }
        var w: ToolWorkspace { p.workspaces.state["builtin.common"]! }
        func cell(_ t: String) -> [String] { w.layout.flatMap(\.groups).first { $0.contains(t) } ?? [] }
        try change(["group": ["线段", "向量", "调和点 / 调和线"], "folded": true])
        #expect(cell("vector") == ["segment", "vector", "harmonic", "line", "ray", "fixedSegment"] && w.tools.contains("harmonic") && p.settings.value.toolbarFolded)
        #expect(w.layout.map(\.name) == ToolWorkspace.common.layout.map(\.name))
        try change(["ungroup": ["向量"]])
        #expect(cell("vector") == ["vector"] && cell("segment") == ["segment", "harmonic", "line", "ray", "fixedSegment"])
        try change(["reset_layout": true, "remove": ["调和点 / 调和线"], "folded": false])
        #expect(w == .common && !p.settings.value.toolbarFolded)
        try change(["sections": [["name": "圆和线", "groups": [["circle", "circle3"], "线段", ["直线"]]], ["name": "曲线", "groups": [["function", "tangent"]]]]])
        #expect(w.sections?.map(\.name) == ["圆和线", "曲线"] && w.sections?[1].id == "s2")
        #expect(w.sections?[0].groups == [["select"], ["circle", "circle3"], ["segment"], ["line"]] && w.sections?[1].groups == [["function", "tangent"]])
        #expect(Set(w.tools) == ["select", "circle", "circle3", "segment", "line", "function", "tangent"])
        try change(["add": ["ellipse", "点"]])                                       // 加进来的回到默认的那一栏
        #expect(w.sections?[1].tools.contains("ellipse") == true && w.tools.contains("point"))
        let before = w
        #expect(why(["group": ["circle"]]).contains("两个以上") && why(["group": ["circle", "circle"]]).contains("两个以上") && why(["group": ["选择", "circle"]]).contains("单独"))
        #expect(why(["group": ["solid", "section"]]).contains("都不在") && why(["ungroup": ["section"]]).contains("不在"))
        #expect(why(["sections": [["name": "甲", "groups": [["circle"], ["circle"]]]]]).contains("两遍") && why(["sections": [["name": "甲"]]]).contains("groups"))
        #expect(why(["sections": [["groups": [["circle"]]]]]).contains("name") && why(["sections": "x"]).contains("sections") && why(["sections": [["name": "甲", "groups": [["选择"]]]]]).contains("至少"))
        #expect(why(["sections": [["name": "甲", "groups": [["circle"]]]], "add": ["点"]]).contains("不要再写") && why(["folded": "是"]).contains("folded"))
        #expect(w == before)
        // 新建时直接排好；插件工具不会丢
        _ = try call(["op": "workspace.change", "action": "create", "name": "上课", "sections": [["name": "常用", "groups": [["点", "线段"]]]]])
        #expect(p.workspaces.all.last?.sections?[0].groups == [["select"], ["point", "segment"]])
        p.workspaces.change { $0.update("builtin.common") { $0.tools.append("plugin:a.b"); $0.sections![0].groups.append(["plugin:a.b"]) } }
        try change(["sections": [["name": "circle", "groups": [["circle"]]]]])
        #expect(w.tools.contains("plugin:a.b") && w.tools.contains("circle") && !w.tools.contains("line"))
        let dump = try call(["op": "workspaces"])
        let one = (dump["workspaces"] as! [[String: Any]]).first { $0["id"] as? String == "builtin.common" }!
        #expect(((one["sections"] as! [[String: Any]])[0]["groups"] as! [[String]]) == [["select"], ["circle"]])
    }

    /// 三维工具栏：和工作区同样的写法，只有一份，不能改名、删除、切换
    @Test func spaceToolbarLayout() throws {
        func change(_ r: [String: Any], _ who: String = "三维工具栏") throws -> [String: Any] { try call(["op": "workspace.change", "action": "update", "workspace": who].merging(r) { $1 }) }
        func why(_ r: [String: Any]) -> String { message(["op": "workspace.change", "action": "update", "workspace": "三维工具栏"].merging(r) { $1 }) }
        var w: ToolWorkspace { p.workspaces.state.spaceBar }
        func cell(_ t: String) -> [String] { w.layout.flatMap(\.groups).first { $0.contains(t) } ?? [] }
        let plain = p.workspaces.all
        let out = try change(["group": ["外接球", "内切球", "completion"]])
        #expect(cell("insphere") == ["circumsphere", "insphere", "completion"] && out["only"] as? String == "space" && (out["text"] as! String).contains("三维工具栏"))
        _ = try change(["ungroup": ["平面（过三点）"], "remove": ["net", "三视图"]], "space")
        #expect(cell("plane") == ["plane"] && cell("planePatch") == ["planePatch"] && !w.tools.contains("net") && !w.tools.contains("threeViews"))
        _ = try change(["add": ["net"]])                                        // 放回原来那一栏
        #expect(w.layout.first { $0.name == "球和视图" }?.tools.contains("net") == true)
        _ = try change(["sections": [["name": "点线面", "groups": [["点"], ["线段", "直线"]]], ["name": "立体", "groups": ["solid", ["截面"]]]]])
        #expect(w.sections?.map(\.name) == ["点线面", "立体"] && w.sections?[0].groups == [["select"], ["point"], ["segment", "line"]])
        #expect(w.spaceLayout.map(\.groups) == [[[.select], [.point], [.segment, .line]], [[.solid], [.section]]])
        let before = w
        #expect(why(["add": ["圆"]]).contains("三维工具里没有“圆”") && why(["add": ["circle"]]).contains("三维工具里没有"))
        #expect(why(["name": "x"]).contains("不能改名") && why(["use": true]).contains("只有一份") && why(["tools": [String]()]).contains("至少"))
        #expect(message(["op": "workspace.change", "action": "delete", "workspace": "三维工具栏"]).contains("不能删除"))
        #expect(message(["op": "workspace.change", "action": "update", "workspace": "常用", "add": ["planePatch"]]).contains("没有“planePatch”"))
        #expect(w == before && p.workspaces.all == plain)                        // 平面的工作区不受影响
        // 正在运行的 App 重新读得到；只恢复这一个，别的不动
        let live = WorkspaceStore(defaults: p.defaults)
        #expect(live.state.spaceBar == before)
        _ = try change(["remove": ["点"]], "常用")
        _ = try call(["op": "workspace.change", "action": "restore", "workspace": "三维工具栏"])
        #expect(p.workspaces.state.space == nil && !p.workspaces.state["builtin.common"]!.tools.contains("point"))
        _ = try call(["op": "workspace.change", "action": "restore", "workspace": "常用"])
        #expect(p.workspaces.all == plain)
        _ = try call(["op": "workspace.change", "action": "delete", "workspace": "简洁"])
        _ = try call(["op": "workspace.change", "action": "restore", "workspace": "简洁"])
        #expect(p.workspaces.all == plain)
        _ = try call(["op": "workspace.change", "action": "create", "name": "我的", "tools": ["点"]])
        #expect(message(["op": "workspace.change", "action": "restore", "workspace": "我的"]).contains("自己建的"))
        // 每个三维工具都写得出来
        for t in SpaceTool.allCases where t != .select { #expect(try HelperTool.tools([t.title], for: .space) == [t.rawValue]) }
    }

    @Test func workspaces() throws {
        _ = try call(["op": "workspace.change", "action": "update", "workspace": "常用", "add": ["locus"], "remove": ["点"], "name": "日常"])
        let w = p.workspaces.state["builtin.common"]!
        #expect(w.name == "日常" && w.tools.contains("locus") && !w.tools.contains("point"))
        #expect(message(["op": "workspace.change", "action": "update", "workspace": "日常", "add": ["飞行"]]).contains("没有“飞行”"))
        #expect(message(["op": "workspace.change", "action": "update", "workspace": "没有的"]).contains("没有“没有的”"))
        #expect(message(["op": "workspace.change", "action": "create", "name": "空", "tools": [String]()]).contains("至少"))
        #expect(message(["op": "workspace.change", "action": "x"]).contains("action"))
        _ = try call(["op": "workspace.change", "action": "restore"])
        #expect(p.workspaces.state["builtin.common"] == .common)
        for x in p.workspaces.all where x.fixedSections == 0 { _ = try call(["op": "workspace.change", "action": "delete", "workspace": x.id]) }
        #expect(p.workspaces.all == [.standard])
        #expect(message(["op": "workspace.change", "action": "delete", "workspace": "标准模式"]).contains("固定"))
    }

    @Test func standardModeRules() throws {
        let base = ToolWorkspace.standard
        func request(_ args: [String: Any]) -> [String: Any] {
            ["op": "workspace.change", "action": "update", "workspace": "标准"].merging(args) { $1 }
        }
        let failure = "标准模式上面的部分是固定的，不能改。可以在“自选”里加减工具，或者先用 create 另建一套再改"
        for args: [String: Any] in [
            ["name": "换名字"], ["action": "delete"], ["remove": ["点"], "add": ["grid"]], ["tools": ["slider"]],
            ["group": ["slider", "circle"]], ["ungroup": ["fixedSegment"]],
            ["sections": [[String: Any]]()],
            ["sections": [["name": "作图和曲线", "groups": [["point"]]]]],
            ["sections": [["name": "自选", "groups": [["point", "custom"]]]]],
        ] { #expect(message(request(args)) == failure) }
        #expect(p.workspaces.state[base.id] == base)
        _ = try call(request(["add": ["grid", "frame"], "remove": ["locus"], "use": true]))
        #expect(p.workspaces.currentID == base.id)
        #expect(p.workspaces.current.layout.last?.groups == [["slider"], ["custom"], ["grid"], ["frame"]])
        _ = try call(request(["group": ["grid", "frame"]]))
        #expect(p.workspaces.current.layout.last?.groups.last == ["grid", "frame"])
        let sections = base.layout.prefix(2).map { ["name": $0.name, "groups": $0.groups] as [String: Any] }
        _ = try call(request(["sections": sections + [["name": "自选", "groups": [["frame"], ["grid"]]]]]))
        #expect(p.workspaces.current.layout.last?.groups == [["frame"], ["grid"]])
        let out = try call(request(["sections": [["name": "自选", "groups": [[String]]()]]]))
        let items = try #require(out["workspaces"] as? [[String: Any]])
        let standard = try #require(items.first { $0["id"] as? String == base.id })
        #expect(standard["fixed"] as? [String] == base.layout.prefix(2).flatMap(\.tools))
        #expect(p.workspaces.current.layout.last?.groups == [])
        _ = try call(request(["action": "restore"]))
        #expect(p.workspaces.current == base)
    }

    @Test func shortcuts() throws {
        #expect(message(["op": "shortcut.set", "action": "tool:nope", "combo": "x"]).contains("没有"))
        #expect(message(["op": "shortcut.set", "action": "tool:divide", "combo": "cmd+q"]) != "")
        let taken = p.shortcuts.combo(Tool.segment)!.stored
        #expect(message(["op": "shortcut.set", "action": "tool:divide", "combo": taken]).contains("已经用于"))
        _ = try call(["op": "shortcut.set", "action": "tool:divide", "combo": taken, "replace": true])
        #expect(p.shortcuts.combo(Tool.divide)?.stored == taken && p.shortcuts.combo(Tool.segment) == nil)
        _ = try call(["op": "shortcut.set", "action": "tool:divide", "combo": ""])
        #expect(p.shortcuts.combo(Tool.divide) == nil)
        #expect(message(["op": "shortcut.set", "action": "tool:divide", "combo": "hyper+k"]).contains("写得不对"))
        _ = try call(["op": "shortcut.set", "restoreAll": true])
        #expect(p.shortcuts.combo(Tool.segment)?.stored == taken)
    }

    @Test func rendering() throws {
        let sketch = try json("A = (0, 0)\nB = (4, 0)\nC = (1, 3)\np = polygon(A, B, C)")
        let png = try call(["op": "render", "sketch": sketch, "format": "png", "opaque": true])
        let rep = NSBitmapImageRep(data: Data(base64Encoded: png["data"] as! String)!)!
        #expect(rep.pixelsWide > 500 && rep.colorAt(x: 2, y: 2)!.alphaComponent == 1)
        let clear = try call(["op": "render", "sketch": sketch, "format": "png", "embed": true])
        let data = Data(base64Encoded: clear["data"] as! String)!
        #expect(NSBitmapImageRep(data: data)!.colorAt(x: 2, y: 2)!.alphaComponent == 0)
        let pb = NSPasteboard(name: .init("geosketch.test.\(UUID().uuidString)"))
        pb.clearContents(); pb.setData(data, forType: .png)
        let e = try makeEditor("")
        #expect(Clipboard.paste(e, from: pb) && e.sketch.objects.contains { $0.kind == .polygon })   // 导出的 PNG 能拖回来编辑
        #expect((Data(base64Encoded: try call(["op": "render", "sketch": sketch, "format": "pdf"])["data"] as! String)!.prefix(4)) == Data("%PDF".utf8))
        #expect((try call(["op": "render", "sketch": sketch, "format": "tikz"])["text"] as! String).contains("tikzpicture"))
        #expect(message(["op": "render", "sketch": try json(""), "format": "png"]).contains("空"))
        #expect(message(["op": "render", "sketch": "x", "format": "png"]).contains("读不出来"))
        #expect(message(["op": "zzz"]).contains("不认识"))
    }

    @Test func framing() throws {
        func view(_ t: String) throws -> Viewport {
            let s = Sketch(objects: try ConstructionScript.parse(t)), g = Solver.evaluate(s), size = CGSize(width: 800, height: 560)
            return Viewport(SketchRenderer.fittingView(for: s, geometry: g, size: size, padding: 60, including: FigureChecks.framing(s, g))!, size: size)
        }
        func sees(_ v: Viewport, _ p: Vec2) -> Bool { v.bounds.insetBy(dx: 20, dy: 20).contains(v.toScreen(p)) }
        // 坐标系 + 抛物线 + 一个点：不能只对着那个点
        let a = try view("ax = axes()\nf = function(\"x^2-2x\")\nA = pointOnCurve(f, 2.5)")
        #expect(sees(a, .zero) && sees(a, Vec2(1, -1)) && sees(a, Vec2(-4, 3)))
        // 有限定义域：整条都看见
        let b = try view("f = function(\"x^2\", xMin=-3, xMax=3)")
        #expect(sees(b, Vec2(3, 9)) && sees(b, Vec2(-3, 9)) && sees(b, .zero) && b.scale > 25)
        // 有渐近线：不会被拉得很远
        let c = try view("f = function(\"1/x\", xMin=-4, xMax=4)")
        #expect(c.scale > 10)
        // 纯图形：和以前一样贴着内容
        let d = try view("A = (100, 100)\nB = (104, 103)\ns = segment(A, B)")
        #expect(sees(d, Vec2(104, 103)) && d.scale > 80)
    }

    @Test func rendersAtFileScaleAndReportsClashes() throws {
        // 文件自己的缩放：超出屏幕的部分也画全
        var s = Sketch(objects: try ConstructionScript.parse("A = (-20, 0)\nB = (20, 0)\ns = segment(A, B)"))
        s.view = ViewState(center: Vec2(100, 100), scale: 50)
        let raw = try JSONSerialization.jsonObject(with: JSONEncoder().encode(s))
        let out = try call(["op": "render", "sketch": raw, "format": "png", "keepScale": true, "scale": 1])
        let rep = NSBitmapImageRep(data: Data(base64Encoded: out["data"] as! String)!)!
        #expect(rep.pixelsWide > 2000 && rep.pixelsWide < 2100)
        let c = try call(["op": "render", "sketch": try json("A = (0, 0)\nB = (0.01, 0)\nC = (5, 5)"), "format": "png"])
        #expect((c["clashes"] as? [String])?.count == 1)
    }
}
