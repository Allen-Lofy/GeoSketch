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
}
