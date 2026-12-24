import Testing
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
        defer { store.changeMine { $0 = before.0 }; store.currentID = before.1 }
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
        #expect(store.mine.tools.count == 2 && store.current?.inputs.count == 3 && e.tool == .custom)
        e.selection = Set(e.sketch.objects.filter(\.definition.isFree).map(\.id))
        #expect(!e.canMakeTool)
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
    @Test func installerReplacesTheApp() throws {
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
