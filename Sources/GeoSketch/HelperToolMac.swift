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
        let f = try film(req), url = URL(fileURLWithPath: f.path)
        // 录完之前一直转着主循环
        var result: Result<(frames: Int, seconds: Double, pixels: CGSize), Error>?
        Task { @MainActor in
            do {
                result = .success(f.clip != nil ? try await AnimationRecorder.record(f.clip!, to: url, options: f.options)
                                                : try await AnimationRecorder.record(f.sketch, size: f.size, to: url, options: f.options))
            } catch { result = .failure(error) }
        }
        while result == nil { RunLoop.main.run(mode: .default, before: Date().addingTimeInterval(0.01)) }
        do { let r = try result!.get(); return f.reply(seconds: r.seconds, pixels: r.pixels) } catch { throw Failure(message: "\(error)") }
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
