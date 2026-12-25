import AppKit
import GeoKernel

/// MCP 服务另开一次 App 来画图、改设置：
///
///     GeoSketch --mcp-helper <请求.json> <结果.json>
extension HelperTool {
    static func runIfRequested() {
        let args = CommandLine.arguments
        guard let i = args.firstIndex(of: "--mcp-helper"), i + 2 < args.count else { return }
        var out: [String: Any]
        do {
            guard let req = try JSONSerialization.jsonObject(with: Data(contentsOf: URL(fileURLWithPath: args[i + 1]))) as? [String: Any] else { throw Failure(message: "请求格式不对") }
            out = try handle(req, preferences: Preferences())
            out["ok"] = true
        } catch let e as Failure { out = ["ok": false, "error": e.message] } catch { out = ["ok": false, "error": "\(error)"] }
        do {
            try JSONSerialization.data(withJSONObject: out).write(to: URL(fileURLWithPath: args[i + 2]))
            exit(0)
        } catch { exit(1) }
    }

    /// 设置、快捷键、工作区
    @MainActor
    struct Preferences {
        let defaults: UserDefaults
        let settings: SettingsStore, shortcuts: ShortcutStore, workspaces: WorkspaceStore
        /// 正在运行的 App 用的偏好域；改完通知它重新读取
        let domain: String

        init() {
            let env = ProcessInfo.processInfo.environment["GEOSKETCH_DEFAULTS"] ?? ""
            let bundle = Bundle.main.bundleIdentifier ?? ""
            if !env.isEmpty, let d = UserDefaults(suiteName: env) { self.init(defaults: d, domain: env) }
            else if bundle.hasPrefix("local.geosketch") { self.init(defaults: .standard, domain: bundle) }
            else { self.init(defaults: UserDefaults(suiteName: "local.geosketch") ?? .standard, domain: "local.geosketch") }
        }

        init(defaults: UserDefaults, domain: String) {
            self.defaults = defaults
            self.domain = domain
            settings = SettingsStore(defaults: defaults)
            shortcuts = ShortcutStore(defaults: defaults)
            workspaces = WorkspaceStore(defaults: defaults)
        }

        func publish() {
            defaults.synchronize()
            PreferencesSync.post(domain: domain)
        }
    }

    static func pixels(_ png: Data) -> (Int, Int)? { NSBitmapImageRep(data: png).map { ($0.pixelsWide, $0.pixelsHigh) } }
    static func pdf(_ e: EditorModel) -> Data? { Exporter.pdfData(e) }

    /// 只有 Mac 版有的：录动画、识图
    static func platform(_ op: String, _ req: [String: Any], _ p: @autoclosure () -> Preferences) throws -> [String: Any] {
        switch op {
        case "video": return try video(req, p())
        case "images.read": return FigureBatch.read(req)
        case "images.compare": return FigureBatch.compare(req, p())
        default: throw Failure(message: "不认识的操作 \(op)")
        }
    }

    // MARK: - 录 MP4

    static func video(_ req: [String: Any], _ p: Preferences) throws -> [String: Any] {
        guard let raw = req["sketch"], JSONSerialization.isValidJSONObject(raw),
              var s = try? JSONDecoder().decode(Sketch.self, from: JSONSerialization.data(withJSONObject: raw)) else { throw Failure(message: "图形数据读不出来") }
        guard let path = req["output"] as? String else { throw Failure(message: "缺少输出路径") }
        let w = min(3840, max(100, number(req["width"]) ?? 800)), h = min(3840, max(100, number(req["height"]) ?? 560))
        let size = CGSize(width: w, height: h), url = URL(fileURLWithPath: path)
        var o = AnimationRecorder.Options()
        o.gif = req["gif"] as? Bool ?? false
        o.fps = Int(min(60, max(1, number(req["fps"]) ?? (o.gif ? 20 : 30))))
        o.scale = min(4, max(0.25, number(req["scale"]) ?? (o.gif ? 1 : 2)))
        o.seconds = number(req["seconds"]).map { min(120, max(0.1, $0)) }
        /// 录完之前一直转着主循环
        func wait(_ body: @escaping @MainActor () async throws -> (frames: Int, seconds: Double, pixels: CGSize)) throws -> (frames: Int, seconds: Double, pixels: CGSize) {
            var result: Result<(frames: Int, seconds: Double, pixels: CGSize), Error>?
            Task { @MainActor in do { result = .success(try await body()) } catch { result = .failure(error) } }
            while result == nil { RunLoop.main.run(mode: .default, before: Date().addingTimeInterval(0.01)) }
            do { return try result!.get() } catch { throw Failure(message: "\(error)") }
        }
        if s.space != nil {
            let e = SpaceEditorModel(document: SketchDocument(sketch: s))
            e.viewSize = size
            if e.tracks.isEmpty { e.addTrack(nil) }
            if req["keepView"] as? Bool != true {
                e.zoomToFit()
                // 转起来占的地方比静止时大
                if e.tracks.contains(where: { $0.target == nil }) { var v = e.scene.view; v.scale *= 0.8; e.setView(v) }
            }
            let clip = SpaceClip(e), opts = o
            let r = try wait { try await AnimationRecorder.record(clip, to: url, options: opts) }
            var out: [String: Any] = ["seconds": r.seconds, "fps": o.fps, "size": [Int(r.pixels.width), Int(r.pixels.height)], "objects": e.tracks.map { e.trackName($0) }]
            if let d = AnimationRecorder.frameSheet(clip, seconds: r.seconds) { out["sheet"] = d.base64EncodedString() }
            return out
        }
        s.ensureAxisLines()
        if req["keepView"] as? Bool != true {
            let g = Solver.evaluate(s)
            if let fit = SketchRenderer.fittingView(for: s, geometry: g, size: size, padding: 50, including: FigureChecks.framing(s, g)) { s.view = fit }
        }
        func ids(_ key: String) -> Set<UUID>? {
            guard let names = req[key] as? [String] else { return nil }
            return Set(names.compactMap { n in s.objects.first { $0.name == n }?.id })
        }
        o.objects = ids("objects")
        o.traced = ids("trace") ?? []
        let objects = o.objects ?? AnimationRecorder.defaultObjects(s)
        let sketch = s, opts = o
        let r = try wait { try await AnimationRecorder.record(sketch, size: size, to: url, options: opts) }
        var out: [String: Any] = ["seconds": r.seconds, "fps": o.fps, "size": [Int(r.pixels.width), Int(r.pixels.height)],
                                  "objects": s.objects.filter { objects.contains($0.id) }.map(\.name)]
        if let sheet = AnimationRecorder.frameSheet(s, size: size, options: o, seconds: r.seconds) { out["sheet"] = sheet.base64EncodedString() }
        return out
    }
}

/// 别的进程（MCP）改了设置之后，让正在运行的 App 重新读取
@MainActor
enum PreferencesSync {
    nonisolated static let name = Notification.Name("local.geosketch.preferencesChanged")

    nonisolated static func post(domain: String) {
        DistributedNotificationCenter.default().postNotificationName(name, object: domain, userInfo: nil, deliverImmediately: true)
    }

    private static var token: NSObjectProtocol?

    static func install() {
        let domain = Bundle.main.bundleIdentifier ?? "local.geosketch"
        DistributedNotificationCenter.default().suspended = false
        token = DistributedNotificationCenter.default().addObserver(forName: name, object: domain, queue: .main) { _ in
            MainActor.assumeIsolated {
                UserDefaults.standard.synchronize()
                SettingsStore.shared.reload()
                ShortcutStore.shared.reload()
                WorkspaceStore.shared.reload()
            }
        }
    }
}
