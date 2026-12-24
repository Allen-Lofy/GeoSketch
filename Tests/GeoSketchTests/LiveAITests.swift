import Foundation
import Testing
import GeoKernel
@testable import GeoSketch

/// 真的调用 DeepSeek：GEOSKETCH_LIVE_AI=密钥文件的路径 swift test --filter LiveAITests
/// 结果（对话、脚本、视频）写到 GEOSKETCH_LIVE_OUT 文件夹
@MainActor struct LiveAITests {
    static let keyFile = ProcessInfo.processInfo.environment["GEOSKETCH_LIVE_AI"]
    static let out = ProcessInfo.processInfo.environment["GEOSKETCH_LIVE_OUT"] ?? NSTemporaryDirectory()

    @Test(.enabled(if: keyFile != nil), .timeLimit(.minutes(6)))
    func deepseekMakesUnitCircleSineVideo() async throws {
        let raw = try String(contentsOfFile: Self.keyFile!, encoding: .utf8)
        let key = try #require(raw.range(of: #"sk-[A-Za-z0-9]+"#, options: .regularExpression).map { String(raw[$0]) })
        let store = AIConfigStore(url: URL(fileURLWithPath: Self.out).appendingPathComponent("ai-test.json"))
        let p = AIProvider.with("deepseek")
        store.value.provider = "deepseek"
        store.value.entries["deepseek"] = AIConfig.Entry(key: key, model: p.model, baseURL: p.baseURL, vision: false)
        defer { try? FileManager.default.removeItem(at: URL(fileURLWithPath: Self.out).appendingPathComponent("ai-test.json")) }
        let e = EditorModel(document: SketchDocument(sketch: Sketch()))
        e.settings = SettingsStore(defaults: scratchDefaults())
        e.viewSize = CGSize(width: 1000, height: 640)
        let a = Assistant(store: store, mcp: nil)
        a.draft = "做一个单位圆与正弦曲线的动画：左边单位圆上一点随角度 θ 转动，右边同步画出 y = sin θ，横轴按 π 标刻度。做好后录成视频给我。"
        a.send(e)
        let start = Date()
        while a.busy, Date().timeIntervalSince(start) < 330 { try await Task.sleep(nanoseconds: 200_000_000) }
        var log: [String] = []
        var video: URL?
        for i in a.items {
            switch i.kind {
            case .user(let t, _): log.append("用户：" + t)
            case .reply(let t): log.append("助手：" + t)
            case .step(let t): log.append("步骤：" + t)
            case .error(let t): log.append("出错：" + t)
            case .video(let u): log.append("视频：" + u.path); video = u
            case .reasoning(let t): log.append("思考：" + t)
            case .reasoningNote(let t): log.append("提示：" + t)
            }
        }
        log.append("\n最后的脚本：\n" + ConstructionScript.export(e.sketch.objects))
        let dir = URL(fileURLWithPath: Self.out)
        try log.joined(separator: "\n").write(to: dir.appendingPathComponent("deepseek-log.txt"), atomically: true, encoding: .utf8)
        if let video {
            let dst = dir.appendingPathComponent("deepseek.mp4")
            try? FileManager.default.removeItem(at: dst)
            try FileManager.default.copyItem(at: video, to: dst)
        }
        var s = e.sketch; s.view = e.sketch.view
        try JSONEncoder().encode(s).write(to: dir.appendingPathComponent("deepseek.geosketch"))
        #expect(video != nil)
    }

    /// 三维画板：几道题同时画，图和对话存到 GEOSKETCH_LIVE_OUT，人工看
    @Test(.enabled(if: keyFile != nil), .timeLimit(.minutes(4)))
    func deepseekDrawsInSpace() async throws {
        let raw = try String(contentsOfFile: Self.keyFile!, encoding: .utf8)
        let key = try #require(raw.range(of: #"sk-[A-Za-z0-9]+"#, options: .regularExpression).map { String(raw[$0]) })
        let dir = URL(fileURLWithPath: Self.out), file = dir.appendingPathComponent("ai-space.json"), p = AIProvider.with("deepseek")
        let store = AIConfigStore(url: file)
        defer { try? FileManager.default.removeItem(at: file) }
        store.value.provider = "deepseek"
        store.value.entries["deepseek"] = AIConfig.Entry(key: key, model: p.model, baseURL: p.baseURL, vision: false)
        let asks = SpaceEditorModel.assistantExamples + ["底面半径 1、高 2 的圆锥和它的外接球，标出球心", "正三棱柱 ABC-A₁B₁C₁，M 是 CC₁ 的中点，作平面 A₁BM 的截面，建立空间直角坐标系"]
        let jobs = asks.map { q -> (SpaceEditorModel, Assistant) in
            let e = SpaceEditorModel(document: SketchDocument.fresh3D()), a = Assistant(store: store, mcp: nil)
            e.viewSize = CGSize(width: 900, height: 640)
            a.draft = q
            a.send(e)
            return (e, a)
        }
        let start = Date()
        var took = [Double?](repeating: nil, count: jobs.count)
        while took.contains(where: { $0 == nil }), Date().timeIntervalSince(start) < 200 {
            try await Task.sleep(nanoseconds: 200_000_000)
            for (i, j) in jobs.enumerated() where !j.1.busy && took[i] == nil { took[i] = Date().timeIntervalSince(start) }
        }
        for (i, (e, a)) in jobs.enumerated() {
            let log = a.items.map { i -> String in
                switch i.kind {
                case .user(let t, _): return "用户：" + t
                case .reply(let t): return "助手：" + t
                case .step(let t): return "步骤：" + t
                case .error(let t): return "出错：" + t
                case .video(let u): return "视频：" + u.path
                case .reasoning, .reasoningNote: return ""
                }
            }
            try (log + ["用时 \(took[i].map { String(Int($0)) } ?? "超时") 秒", ConstructionScript.export(e.board)]).joined(separator: "\n")
                .write(to: dir.appendingPathComponent("space-\(i + 1).txt"), atomically: true, encoding: .utf8)
            try SpaceExporter.pngData(e, scale: 1, opaque: true)?.write(to: dir.appendingPathComponent("space-\(i + 1).png"))
            a.stop()
            #expect(!e.scene.objects.isEmpty)
        }
    }
}
