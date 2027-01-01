import Testing
import AppKit
import Foundation
import CryptoKit
import GeoKernel
@testable import GeoSketch

@MainActor
@Suite(.serialized) struct PluginTests {
    private let circum = Plugin.Tool(name: "外接圆", inputs: ["A", "B", "C"], script: """
        A = (0, 0)
        B = (4, 0)
        C = (1, 3)
        O = triangleCenter(A, B, C, circumcenter)
        c = circle(O, A)
        """)

    @Test func pluginFilesAreChecked() throws {
        var p = Plugin(name: "几何工具")
        #expect(throws: Plugin.Failure.self) { try Plugin.read(p.file()) }           // 空的
        p.tools = [circum]
        #expect(try Plugin.read(p.file()) == p)
        func reads(_ t: Plugin.Tool) -> Bool { var q = p; q.tools = [t]; return (try? Plugin.read(q.file())) != nil }
        #expect(!reads(.init(name: "x", inputs: ["Z"], script: circum.script)))       // 没有这个已知对象
        #expect(!reads(.init(name: "x", inputs: ["A", "B"], script: circum.script)))   // C 没有来历
        #expect(!reads(.init(name: "x", inputs: ["A"], script: "A = nothing(1)")))     // 脚本有错
        #expect(!reads(.init(name: "x", inputs: ["A"], script: "A = (0, 0)")))         // 什么也没作
        #expect((try? Plugin.read(Data("{}".utf8))) == nil && (try? Plugin.read(Data(count: Plugin.sizeLimit + 1))) == nil)
        // 手写的文件：只写必要的几项
        let hand = Data(#"{"name":"中点","tools":[{"name":"中点圆","inputs":["A","B"],"script":"A=(0,0)\nB=(2,0)\nM=midpoint(A,B)\nc=circle(M,A)"}]}"#.utf8)
        #expect(try Plugin.read(hand).tools[0].name == "中点圆")
    }

    @Test func storeKeepsMineAndInstalled() throws {
        let d = scratchDefaults(), s = PluginStore(defaults: d)
        s.changeMine { $0.append(circum) }
        var p = Plugin(name: "别人的"); p.tools = [.init(name: "t", inputs: ["A"], script: "A=(0,0)")]
        s.install(p); s.install(p)
        #expect(s.installed.count == 1 && s.tools.count == 2 && s.current?.name == "t")
        #expect(PluginStore(defaults: d).plugins == s.plugins)
        s.remove(p.id)
        #expect(s.tools == [circum] && s.current == circum && s.isMine(circum))
    }

    @Test func customToolBuildsTheFigureOnClickedPoints() throws {
        let store = PluginStore.shared, before = (store.mine.tools, store.currentID)
        let ws = WorkspaceStore.shared, w0 = (ws.state, ws.currentID)
        defer { store.changeMine { $0 = before.0 }; store.currentID = before.1; ws.replace(w0.0, current: w0.1) }
        ws.currentID = ToolWorkspace.common.id   // 标准模式里放进“自选”，不单独成栏
        store.changeMine { $0 = [circum] }
        store.currentID = circum.id
        let e = try makeEditor("P = (-3, 0)")
        e.tool = .custom
        #expect(e.hint.contains("选点 A"))
        for v in [Vec2(-3, 0), Vec2(1, 0), Vec2(-1, 3)] {
            let p = e.viewport.toScreen(v)
            e.mouseDown(at: p, clickCount: 1, shift: false, panning: false); e.mouseUp(at: p)
        }
        // P 直接当作 A；新作两个点、圆心和圆
        #expect(e.sketch.objects.filter { $0.kind == .point }.count == 4 && e.pending.isEmpty)
        let c = try #require(e.sketch.objects.first { $0.kind == .circle })
        guard case .circle(let center, let r)? = e.geometry[c.id] else { Issue.record("没有圆"); return }
        #expect(abs(center.distance(to: Vec2(1, 0)) - r) < 1e-9 && abs(center.distance(to: Vec2(-3, 0)) - r) < 1e-9)
        // 再把它存成工具：自由点是已知
        e.selection = [c.id]
        #expect(e.canMakeTool)
        e.makeToolFromSelection()
        let made = store.mine.tools[1]
        #expect(store.mine.tools.count == 2 && made.inputs.count == 3 && e.tool == .plugin(made.id) && e.customTool == made)
        // 工具栏上多了按钮
        #expect(ws.current.contains(.plugin(made.id)) && ws.current.layout.last?.name == "我的工具")
        e.selection = Set(e.sketch.objects.filter(\.definition.isFree).map(\.id))
        #expect(!e.canMakeTool)
    }

    private let scaled = Plugin.Tool(name: "定长圆", inputs: ["A", "B"], script: """
        A = (0, 0)
        B = (4, 0)
        c = circleRadius(A, "@r")
        d = circleRadius(B, "@r2/2") [dash=@线型]
        t = text(0, 2) [label="@说明"]
        """, params: [.init(name: "r", title: "半径", value: "2", min: 0, max: 10), .init(name: "r2", kind: .integer, value: "3"),
                      .init(name: "线型", kind: .choice, value: "solid", options: [.init(title: "实线", value: "solid"), .init(title: "虚线", value: "dashed")]),
                      .init(name: "说明", kind: .text, value: "圆")])

    @Test func parametersFillTheScript() throws {
        let t = scaled
        #expect(try t.filled(["r": "-0.5+1", "线型": "dashed"]).contains("circleRadius(A, \"(-0.5+1)\")") && t.filled().contains("\"3/2\""))
        let all = try t.objects(["线型": "dashed", "说明": "a\"b \\frac{1}{2}"]).all
        #expect(all.first { $0.name == "d" }?.style.dash == .dashed && all.contains { $0.label.text == "a\"b \\frac{1}{2}" })
        for bad in [["r": "11"], ["r": "1\")"], ["r": "a+"], ["r2": "1.5"], ["r2": "a"], ["线型": "x"]] { #expect(throws: Plugin.Failure.self, "\(bad)") { try t.objects(bad) } }
        // 值填在哪儿就停在哪儿：换行、引号出不去
        #expect(try t.objects(["说明": "x\")\nZ = (9, 9)"]).all.count == 5)
        // 参数存在本机；填回默认值就不记
        let d = scratchDefaults(), s = PluginStore(defaults: d)
        s.changeMine { $0 = [t] }
        let r = t.params![0]
        #expect(s.setValue(t, r, "99") != nil && s.value(t, r) == "2")
        #expect(s.setValue(t, r, "5") == nil && PluginStore(defaults: d).value(t, r) == "5")
        let (made, known) = try s.objects(t)
        #expect(made.contains { $0.definition == .circleRadius(center: known[0].id, radius: "5") })
        #expect(s.setValue(t, r, "k") == nil && s.setValue(t, r, "2") == nil && s.values.isEmpty)
    }

    @Test func newFileFields() throws {
        var p = Plugin(name: "带参数"); p.tools = [scaled]
        p.tools[0].icon = "M4 4h16v16H4z m4 4l8 8M12 4c4 0 8 4 8 8s-4 8-8 8q-8 0-8-8t8-8"
        #expect(try String(decoding: p.file(), as: UTF8.self).contains("\"format\" : 2") && Plugin.read(p.file()).tools == p.tools)
        func fails(_ f: (inout Plugin) -> Void) -> Bool { var q = p; f(&q); return (try? Plugin.read(q.file())) == nil }
        #expect(fails { $0.tools[0].icon = "<script>" } && fails { $0.tools[0].icon = "L4 4" } && fails { $0.tools[0].params![0].name = "a b" } && fails { $0.tools[0].params![1].name = "r" })
        #expect(fails { $0.tools[0].params![2].options!.append(.init(title: "坏的", value: "oops")) })
        do { _ = try Plugin.read(Data(#"{"format":9,"name":"x","tools":"新写法"}"#.utf8)); Issue.record("应该读不了") } catch { #expect(error.localizedDescription.contains("更新的 GeoSketch")) }
        // 手写的：不写编号，装两次还是同一个；默认值写成数字；有选项就是选择
        let hand = Data(#"{"name":"手写","author":"群友","tools":[{"name":"圆，1","inputs":["A"],"script":"A=(0,0)\nc=circleRadius(A,\"@r\")","params":[{"name":"r","value":2.5}]}]}"#.utf8)
        let a = try Plugin.read(hand), b = try Plugin.read(hand)
        #expect(a == b && !a.tools[0].id.contains("，") && a.tools[0].params![0].value == "2.5")
        // 滑块可以放在工具里，不算没有来历
        #expect(try Plugin.Tool(name: "x", inputs: ["A"], script: "A=(0,0)\nk=slider(1,0,5)\nc=circleRadius(A,\"k\")").objects().all.count == 3)
    }

    @Test func slidersBecomeParameters() throws {
        let store = PluginStore.shared, before = (store.mine.tools, store.currentID), ws = WorkspaceStore.shared, w0 = (ws.state, ws.currentID)
        defer { store.changeMine { $0 = before.0 }; store.currentID = before.1; ws.replace(w0.0, current: w0.1) }
        store.changeMine { $0 = [] }
        let e = try makeEditor("""
            r = slider(2, 0, 9)
            O = (0, 0)
            c = circleRadius(O, "2r+1") [label="{{r}}"]
            P = point("x(O)+r", "0")
            """)
        e.selection = Set(e.sketch.objects.filter { ["c", "P"].contains($0.name) }.map(\.id))
        e.makeToolFromSelection()
        let t = try #require(store.mine.tools.first), q = try #require(t.params?.first)
        #expect(t.params?.count == 1 && q.shownTitle == "r" && q.value == "2" && q.max == 9 && !t.script.contains("slider") && t.inputs == ["O"])
        #expect(store.setValue(t, q, "4") == nil)
        let at = e.viewport.toScreen(Vec2(5, 1))
        e.mouseDown(at: at, clickCount: 1, shift: false, panning: false); e.mouseUp(at: at)
        guard case .circle(let c, let r)? = e.geometry[e.sketch.objects.last { $0.kind == .circle }!.id] else { Issue.record("没有圆"); return }
        #expect(c.distance(to: Vec2(5, 1)) < 0.2 && r == 9)
        #expect(e.geometry[e.sketch.objects.last { if case .computedPoint = $0.definition { return true }; return false }!.id]?.asPoint?.distance(to: Vec2(c.x + 4, 0)) ?? 9 < 1e-9)
        e.removeMyTool(t.id)
        #expect(e.tool == .custom && !ws.current.contains(.plugin(t.id)) && Tool(rawValue: "plugin:" + t.id) == nil)
    }

    /// 吸附着“水平”画的等腰直角三角形做成工具：只选 A、B，B 沿水平方向定大小；隐藏的辅助点不用选
    @Test func toolFromSnappedFigure() throws {
        let store = PluginStore.shared, ws = WorkspaceStore.shared
        let mine = store.mine.tools, id = store.currentID, before = (ws.state, ws.currentID)
        defer { store.changeMine { $0 = mine }; store.currentID = id; ws.replace(before.0, current: before.1) }
        for axes in [false, true] {
            store.changeMine { $0 = [] }
            let e = try makeEditor((axes ? "ax = axes()\n" : "") + "A = (1, 1)")
            let a = e.id("A"), scale = e.viewport.scale
            func press(_ x: Double, _ y: Double, _ keys: NSEvent.ModifierFlags = []) {
                let p = e.viewport.toScreen(Vec2(x, y))
                e.modifiers = keys
                e.mouseMoved(to: p)
                e.mouseDown(at: p, clickCount: 1, shift: false, panning: false); e.mouseUp(at: p)
                e.modifiers = []
            }
            e.tool = .segment
            press(1, 1)
            press(3.53, 1 + 5 / scale, .command)
            let b = try #require(e.sketch.objects.last { $0.kind == .point && !$0.hidden }).id
            var b2: UUID!
            e.perform("旋转") { s in
                b2 = s.add(.transformed(source: b, transform: .rotate(center: a, angle: "90"), kind: .point))
                for (p, q) in [(a, b2!), (b, b2!)] { s.add(.lineThrough(a: p, b: q, kind: .segment)) }
            }
            e.selection = Set(e.sketch.objects.filter { $0.kind == .line && !$0.hidden }.map(\.id)).subtracting(e.sketch.objects.filter { if case .axisLine = $0.definition { return true }; return false }.map(\.id))
            #expect(e.canMakeTool)
            e.makeToolFromSelection()
            let t = try #require(store.mine.tools.first)
            #expect(t.inputs == ["A", e.sketch[b]!.name] && !t.script.contains("axes("), "\(t.inputs)")
            // 0.5.0 存坏的工具：不用重做
            var old = t
            old.inputs = try t.objects().all.filter { $0.kind == .point && $0.definition.isFree }.map(\.name)
            #expect(old.inputs.count == 3)
            #expect(try old.objects().inputs.map(\.name) == t.inputs)
            store.changeMine { $0 = [old] }
            for round in 0..<2 {
                let y = -2 - Double(round), points = e.sketch.objects.filter { $0.kind == .point && !$0.hidden }.count, helpers = e.sketch.objects.filter(SmartSnap.isHelper).count
                press(-3.3, y)
                // 只差一个点：先看到将要作的三角形，画板没有变
                let revision = e.document.revision
                e.mouseMoved(to: e.viewport.toScreen(Vec2(-1.2, y + 0.3)))
                let look = try #require(e.customToolPreview)
                #expect(look.made.filter { look.sketch[$0]?.kind == .line && look.sketch[$0]?.hidden == false }.count == 3 && e.document.revision == revision)
                press(-1.2, y + 0.3)
                #expect(e.pending.isEmpty && e.toolParts.isEmpty)
                #expect(e.sketch.objects.filter { $0.kind == .point && !$0.hidden }.count == points + 3)
                // 只多一条过新点的水平线；基准线第二次不再加
                #expect(e.sketch.objects.filter(SmartSnap.isHelper).count <= helpers + (axes && round == 0 ? 4 : 1))
                let p = e.sketch.objects.filter { $0.kind == .point && !$0.hidden }.suffix(3).compactMap { e.geometry[$0.id]?.asPoint }
                #expect(abs(p[1].y - p[0].y) < 1e-9 && abs(p[1].x + 1.2) < 0.2, "\(p)")                 // 水平，大小由单击决定
                #expect(abs((p[1] - p[0]).dot(p[2] - p[0])) < 1e-9 && abs((p[1] - p[0]).length - (p[2] - p[0]).length) < 1e-9)
            }
        }
    }

    /// 装、停用、移除：工具栏、快捷键、设置都跟着走
    @Test func installingAPlugin() throws {
        let store = PluginStore.shared, ws = WorkspaceStore.shared, st = SettingsStore.shared, keys = ShortcutStore.shared, used = ws.currentID
        defer { ws.currentID = used }
        ws.currentID = ToolWorkspace.common.id
        let before = (store.currentID, ws.state, ws.currentID, st.value, keys.overrides)
        defer {
            for id in ["test.p"] { store.remove(id) }
            store.currentID = before.0; ws.replace(before.1, current: before.2); st.value = before.3; keys.load(before.4, save: true)
        }
        var t = scaled; t.id = "test.t"; t.shortcut = "shift+cmd+9"
        var u = circum; u.id = "test.u"; u.shortcut = "v"           // 选择工具在用，让开
        var p = Plugin(name: "测试"); p.id = "test.p"; p.version = "1"; p.tools = [t, u]
        p.preset = .init(settings: ["labelSize": .int(21), "polygonDash": .string("dashed"), "returnToSelect": .bool(true), "labelLines": .bool(true)], macros: "\\newcommand{\\zz}{Z}",
                         shortcuts: ["tool:harmonic": "shift+cmd+8", "tool:nothing": "k", "cmd:zoomIn": "cmd+q"],
                         workspace: .init(name: "测试工作区", sections: [.init(id: "a", name: "甲", groups: [["segment"], ["plugin:test.t"], ["乱写"]])]))
        let e = try makeEditor("P = (0, 0)"), raw = Tool.plugin("test.t").rawValue
        let plan = try PluginPlan(p.file())
        #expect(plan.replacing == nil && plan.changes.count == 6, "\(plan.changes)")
        #expect(plan.changes.contains { $0.contains("20 → 21") } && plan.changes.contains { $0.contains("实线 → 虚线") } && plan.changes.contains { $0.contains("测试工作区") } && !plan.changes.contains { $0.contains("自动回到选择") })
        // 只装工具
        _ = try plan.install(into: e, preset: false)
        #expect(e.tool == .plugin("test.t") && st.value == before.3 && ws.currentID == before.2 && ws.current.tools.contains(raw) && ws.state["builtin.all"]!.tools.contains(raw))
        #expect(ws.current.layout.last?.name == "测试" && ws.current.layout.last?.groups.count == 2)
        // 标准模式：进“自选”，固定的部分不动；一个插件最多占四格
        ws.currentID = ToolWorkspace.standard.id
        ws.show(["test.t", "test.u"])
        #expect(ws.current.layout.dropLast() == ToolWorkspace.standard.layout.dropLast() && ws.current.layout.last!.groups.suffix(2) == [[raw], [Tool.plugin("test.u").rawValue]])
        ws.currentID = ToolWorkspace.common.id
        #expect(keys.combo(.plugin("test.t")) == KeyCombo("9", [.shift, .command]) && keys.combo(.plugin("test.u")) == nil && keys.combo(.select) == KeyCombo("v"))
        #expect(keys.assign(KeyCombo("7", [.shift, .command]), to: .tool(.plugin("test.u"))) == .done)
        // 停用：按钮、快捷键没了，位置和设过的快捷键留着
        e.setPluginEnabled("test.p", false)
        #expect(Tool(rawValue: raw) == nil && e.tool == .custom && ws.current.tools.contains(raw) && keys.action(for: KeyCombo("9", [.shift, .command])) == nil)
        #expect(ws.current.layout.flatMap(\.tools).compactMap(Tool.init(rawValue:)).allSatisfy { !$0.isPlugin })
        #expect(WorkspaceStore().state.list.contains { $0.tools.contains(raw) } && PluginStore().off == ["test.p"])   // 重新打开 App 也一样
        e.setPluginEnabled("test.p", true)
        #expect(Tool(rawValue: raw) == .plugin("test.t") && keys.combo(.plugin("test.u")) == KeyCombo("7", [.shift, .command]))
        // 更新，连预设一起；少了的工具从工具栏拿掉
        p.version = "2"; p.tools = [t]
        let next = try PluginPlan(p.file())
        #expect(next.replacing?.version == "1" && next.about.contains("现在是 1"))
        _ = try next.install(into: e, preset: true)
        #expect(st.value.labelSize == 21 && st.value.polygonDash == .dashed && st.value.labelLines && st.value.returnToSelect == before.3.returnToSelect && st.value.latexMacros.contains("zz"))
        #expect(ws.current.name == "测试工作区" && ws.current.tools == ["select", "segment", raw] && keys.combo(.harmonic) == KeyCombo("8", [.shift, .command]))
        #expect(!ws.state[before.2]!.tools.contains("plugin:test.u") && store.installed.filter { $0.id == "test.p" }.count == 1)
        #expect(try PluginPlan(p.file()).changes.count == 1)        // 再装一次：只剩工作区
        // 导出自己的样式和工作区：别人的工具不带
        let mine = try Plugin.read(e.exportedPlugin(name: "我的", templates: false, styles: true, workspace: true))
        #expect(mine.preset?.settings?["labelSize"] == .int(21) && mine.preset?.workspace?.sections.flatMap(\.tools) == ["select", "segment"])
        e.removePlugin("test.p")
        #expect(ws.all.allSatisfy { !$0.tools.contains(raw) } && e.tool == .custom)
    }

    /// 编号存在用户的工作区、快捷键里，不能变
    @Test func builtinToolNames() {
        #expect(Set(Tool.allCases.map(\.rawValue)).count == Tool.allCases.count && Tool.allCases.allSatisfy { Tool(rawValue: $0.rawValue) == $0 && !$0.rawValue.isEmpty })
        #expect(Set(Tool.groups.flatMap { $0 }) == Set(Tool.allCases) && Tool.vectorAt.rawValue == "vectorAt" && Tool.perpBisector.rawValue == "perpBisector")
    }

    @Test func updateInfoAndVersions() throws {
        #expect(AppRelease.isNewer("0.4.10", than: "0.4.9") && AppRelease.isNewer("0.5", than: "0.4.9") && !AppRelease.isNewer("0.4.2", than: "0.4.2") && !AppRelease.isNewer("0.4.2", than: "0.4.10"))
        func json(_ host: String) -> Data {
            Data(#"{"tag_name":"v0.4.3","html_url":"https://github.com/Allen-Lofy/GeoSketch/releases/tag/v0.4.3","body":"说明","assets":[{"name":"GeoSketch-Windows-0.4.3.zip"},{"name":"GeoSketch-0.4.3.dmg","size":25,"digest":"sha256:AB","browser_download_url":"https://\#(host)/Allen-Lofy/GeoSketch/releases/download/v0.4.3/GeoSketch-0.4.3.dmg"}]}"#.utf8)
        }
        let r = try #require(AppRelease(json("github.com")))
        #expect(r.version == "0.4.3" && r.dmg?.sha256 == "ab" && AppRelease(json("example.com"))?.dmg == nil && AppRelease(Data("{}".utf8)) == nil)
    }

    #if os(macOS)
    /// 用一个假的 App 和安装包走一遍：核对、换掉、旧的移走
    @Test nonisolated func installerReplacesTheApp() throws {
        let fm = FileManager.default, dir = fm.temporaryDirectory.appendingPathComponent("geosketch-update-\(UUID().uuidString)")
        defer { try? fm.removeItem(at: dir) }
        func run(_ t: String, _ a: [String]) throws { let p = Process(); p.executableURL = URL(fileURLWithPath: t); p.arguments = a; p.standardOutput = FileHandle.nullDevice; p.standardError = FileHandle.nullDevice; try p.run(); p.waitUntilExit(); #expect(p.terminationStatus == 0) }
        func app(_ at: URL, _ version: String, id: String = "local.geosketch.fake") throws {
            let c = at.appendingPathComponent("Contents")
            try fm.createDirectory(at: c.appendingPathComponent("MacOS"), withIntermediateDirectories: true)
            try fm.copyItem(atPath: "/usr/bin/true", toPath: c.appendingPathComponent("MacOS/Fake").path)
            NSDictionary(dictionary: ["CFBundleIdentifier": id, "CFBundleShortVersionString": version, "CFBundleExecutable": "Fake", "CFBundlePackageType": "APPL"]).write(to: c.appendingPathComponent("Info.plist"), atomically: true)
            try run("/usr/bin/codesign", ["--force", "-s", "-", at.path])
        }
        func version(_ u: URL) -> String? { NSDictionary(contentsOf: u.appendingPathComponent("Contents/Info.plist"))?["CFBundleShortVersionString"] as? String }
        let target = dir.appendingPathComponent("Fake.app"), src = dir.appendingPathComponent("src"), dmg = dir.appendingPathComponent("new.dmg")
        try app(target, "1.0"); try app(src.appendingPathComponent("Fake.app"), "1.1")
        try run("/usr/bin/hdiutil", ["create", "-quiet", "-srcfolder", src.path, "-volname", "Fake", "-format", "UDZO", dmg.path])
        let sha = SHA256.hash(data: try Data(contentsOf: dmg)).map { String(format: "%02x", $0) }.joined()
        #expect(throws: AppInstaller.Failure.self) { try AppInstaller.install(dmg: dmg, sha256: "00", version: "1.1", over: target, trash: false) }
        #expect(throws: AppInstaller.Failure.self) { try AppInstaller.install(dmg: dmg, sha256: sha, version: "1.2", over: target, trash: false) }
        #expect(version(target) == "1.0")
        try AppInstaller.install(dmg: dmg, sha256: sha, version: "1.1", over: target, trash: false)
        #expect(version(target) == "1.1")
        #expect(try fm.contentsOfDirectory(atPath: dir.path).sorted() == ["Fake.app", "new.dmg", "src"])
    }
    #endif
}
