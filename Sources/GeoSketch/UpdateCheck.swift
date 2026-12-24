import SwiftUI
import AppKit
import CryptoKit

/// GitHub 上的一个发布版本
struct AppRelease: Equatable {
    var version: String
    var notes: String
    var page: URL
    /// Mac 的安装包；没有时只能去下载页
    var dmg: (url: URL, size: Int, sha256: String)?

    static func == (a: AppRelease, b: AppRelease) -> Bool { a.version == b.version && a.page == b.page }

    static let latest = URL(string: "https://api.github.com/repos/Allen-Lofy/GeoSketch/releases/latest")!

    /// GitHub 接口返回的 JSON
    init?(_ data: Data) {
        guard let j = try? JSONSerialization.jsonObject(with: data) as? [String: Any], let tag = j["tag_name"] as? String,
              let page = (j["html_url"] as? String).flatMap(URL.init(string:)), Self.trusted(page), j["draft"] as? Bool != true, j["prerelease"] as? Bool != true else { return nil }
        version = tag.hasPrefix("v") ? String(tag.dropFirst()) : tag
        notes = j["body"] as? String ?? ""
        self.page = page
        for a in j["assets"] as? [[String: Any]] ?? [] {
            guard let n = a["name"] as? String, n.hasSuffix(".dmg"), let u = (a["browser_download_url"] as? String).flatMap(URL.init(string:)), Self.trusted(u),
                  let d = a["digest"] as? String, d.hasPrefix("sha256:") else { continue }
            dmg = (u, a["size"] as? Int ?? 0, String(d.dropFirst(7)).lowercased())
        }
    }
    private static func trusted(_ u: URL) -> Bool { u.scheme == "https" && u.host == "github.com" && u.path.hasPrefix("/Allen-Lofy/GeoSketch/") }

    /// 0.4.10 比 0.4.9 新
    static func isNewer(_ a: String, than b: String) -> Bool {
        func parts(_ s: String) -> [Int] { s.split(separator: "-")[0].split(separator: ".").map { Int($0) ?? 0 } }
        guard !a.isEmpty, !b.isEmpty else { return false }
        var x = parts(a), y = parts(b)
        while x.count < y.count { x.append(0) }
        while y.count < x.count { y.append(0) }
        return y.lexicographicallyPrecedes(x)
    }
}

/// 检查更新：一天最多自动查一次，查到了只在窗口里显示一条提示，不弹窗；下载和安装都要用户点
@MainActor
final class UpdateChecker: ObservableObject {
    static let shared = UpdateChecker()

    enum State: Equatable {
        case idle, checking, upToDate
        case available(AppRelease)
        case downloading(AppRelease), installing(AppRelease)
        case ready(AppRelease)
        case failed(String, AppRelease?)

        var release: AppRelease? {
            switch self {
            case .available(let r), .downloading(let r), .installing(let r), .ready(let r): return r
            case .failed(_, let r): return r
            case .idle, .checking, .upToDate: return nil
            }
        }
    }
    @Published var state = State.idle
    /// 用户叉掉了这一次的提示
    @Published private(set) var hidden = false
    private let defaults: UserDefaults
    init(defaults: UserDefaults = .standard) { self.defaults = defaults }

    static var current: String { Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "" }
    private static let lastKey = "updateCheckedAt", skipKey = "updateSkipped"

    /// 顶上的提示条要不要显示
    var banner: AppRelease? {
        guard !hidden, case .available(let r) = state, defaults.string(forKey: Self.skipKey) != r.version else { return nil }
        return r
    }
    func hideBanner() { hidden = true }
    func skip(_ r: AppRelease) { defaults.set(r.version, forKey: Self.skipKey); hidden = true }

    /// 打开 App 时：设置里开着、离上次超过一天才查。连不上 GitHub 就算了，不打扰
    func checkQuietly() {
        guard SettingsStore.shared.value.checksUpdates, !Self.current.isEmpty, Bundle.main.infoDictionary?["GeoSketchDevBuild"] == nil,
              Date().timeIntervalSince1970 - defaults.double(forKey: Self.lastKey) > 86400 else { return }
        Task { await check(quietly: true) }
    }

    func check(quietly: Bool = false) async {
        guard state != .checking else { return }
        state = .checking
        var request = URLRequest(url: AppRelease.latest, timeoutInterval: 15)
        request.setValue("GeoSketch", forHTTPHeaderField: "User-Agent")   // 不带任何个人信息
        do {
            let (data, response) = try await URLSession.shared.data(for: request)
            guard (response as? HTTPURLResponse)?.statusCode == 200, let r = AppRelease(data) else { throw URLError(.badServerResponse) }
            defaults.set(Date().timeIntervalSince1970, forKey: Self.lastKey)
            state = AppRelease.isNewer(r.version, than: Self.current) ? .available(r) : .upToDate
        } catch {
            state = quietly ? .idle : .failed("连不上 GitHub，请检查网络，或者直接去下载页看看", nil)
        }
    }

    /// 下载、核对、换掉现在的 App；成功后等用户点“重新打开”
    func install(_ r: AppRelease) async {
        guard let dmg = r.dmg else { return }
        state = .downloading(r)
        do {
            let (file, _) = try await URLSession.shared.download(from: dmg.url)
            state = .installing(r)
            let target = Bundle.main.bundleURL
            try await Task.detached { try AppInstaller.install(dmg: file, sha256: dmg.sha256, version: r.version, over: target) }.value
            state = .ready(r)
        } catch {
            state = .failed((error as? AppInstaller.Failure)?.text ?? "下载没有完成：\(error.localizedDescription)", r)
        }
    }

    /// 退出（有没存的画板会先问），然后打开新版
    func relaunch() {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/bin/sh")
        p.arguments = ["-c", "while kill -0 \"$1\" 2>/dev/null; do sleep 0.3; done; open \"$2\"", "sh", "\(ProcessInfo.processInfo.processIdentifier)", Bundle.main.bundlePath]
        try? p.run()
        NSApp.terminate(nil)
    }
}

/// 用安装包（.dmg）里的 App 换掉现在这一个。旧的放进废纸篓
enum AppInstaller {
    struct Failure: Error { let text: String }

    static func install(dmg: URL, sha256: String, version: String, over target: URL, trash: Bool = true) throws {
        let fm = FileManager.default
        let digest = SHA256.hash(data: try Data(contentsOf: dmg, options: .mappedIfSafe)).map { String(format: "%02x", $0) }.joined()
        guard digest == sha256 else { throw Failure(text: "下载的文件和发布的不一样，没有安装。请再试一次") }
        guard target.pathExtension == "app", !target.path.contains("/AppTranslocation/"), fm.isWritableFile(atPath: target.deletingLastPathComponent().path) else {
            throw Failure(text: "没有权限换掉现在的 App，请到下载页下载，再拖进“应用程序”")
        }
        // 临时文件夹和 App 放在一起：同一个磁盘上换过去是一步完成的
        let work = try fm.url(for: .itemReplacementDirectory, in: .userDomainMask, appropriateFor: target, create: true)
        defer { try? fm.removeItem(at: work) }
        let image = work.appendingPathComponent("a.dmg"), mount = work.appendingPathComponent("mount"), fresh = work.appendingPathComponent(target.lastPathComponent)
        try fm.copyItem(at: dmg, to: image)
        try run("/usr/bin/hdiutil", ["attach", image.path, "-nobrowse", "-readonly", "-noautoopen", "-quiet", "-mountpoint", mount.path], "打不开安装包")
        defer { try? run("/usr/bin/hdiutil", ["detach", mount.path, "-force", "-quiet"], "") }
        guard let app = try fm.contentsOfDirectory(at: mount, includingPropertiesForKeys: nil).first(where: { $0.pathExtension == "app" }) else { throw Failure(text: "安装包里没有 App") }
        func info(_ u: URL, _ k: String) -> String? { (NSDictionary(contentsOf: u.appendingPathComponent("Contents/Info.plist"))?[k]) as? String }
        guard info(app, "CFBundleIdentifier") == info(target, "CFBundleIdentifier"), info(app, "CFBundleShortVersionString") == version else { throw Failure(text: "安装包里的 App 不对，没有安装") }
        try run("/usr/bin/ditto", [app.path, fresh.path], "复制新版没有完成")
        try run("/usr/bin/codesign", ["--verify", "--deep", fresh.path], "新版的签名不完整，没有安装")
        if trash { try fm.trashItem(at: target, resultingItemURL: nil) } else { try fm.removeItem(at: target) }
        try fm.moveItem(at: fresh, to: target)
    }

    private static func run(_ tool: String, _ args: [String], _ message: String) throws {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: tool)
        p.arguments = args
        p.standardOutput = FileHandle.nullDevice; p.standardError = FileHandle.nullDevice
        try p.run()
        p.waitUntilExit()
        guard p.terminationStatus == 0 else { throw Failure(text: message) }
    }
}

/// 画布上方的一条提示
struct UpdateBanner: View {
    @ObservedObject private var updates = UpdateChecker.shared

    var body: some View {
        if let r = updates.banner {
            HStack(spacing: 10) {
                Text("GeoSketch \(r.version) 可以更新了").font(.callout)
                Button("看看") { updates.hideBanner(); UpdateWindow.show() }.controlSize(.small)
                Button { updates.hideBanner() } label: { Image(systemName: "xmark") }.buttonStyle(.plain).foregroundStyle(.secondary).accessibilityLabel("关闭").help("这次不看")
            }
            .padding(.horizontal, 12).padding(.vertical, 6)
            .background(.regularMaterial, in: Capsule())
            .overlay(Capsule().strokeBorder(Color.primary.opacity(0.12)))
            .padding(8)
        }
    }
}

@MainActor
enum UpdateWindow {
    private static var window: NSWindow?
    /// 用户点了“检查更新…”或提示条
    static func show() {
        if window == nil {
            let w = NSWindow(contentRect: .zero, styleMask: [.titled, .closable], backing: .buffered, defer: false)
            w.title = "软件更新"
            w.isReleasedWhenClosed = false
            w.contentViewController = NSHostingController(rootView: UpdateView())
            w.center()
            window = w
        }
        window?.makeKeyAndOrderFront(nil)
    }
    static func close() { window?.close() }
}

struct UpdateView: View {
    @ObservedObject private var updates = UpdateChecker.shared
    @ObservedObject private var settings = SettingsStore.shared

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text(title).font(.title3.weight(.semibold))
            if let r = updates.state.release {
                ScrollView {
                    VStack(alignment: .leading, spacing: 6) { ForEach(Array(lines(r.notes).enumerated()), id: \.offset) { $1 } }
                        .frame(maxWidth: .infinity, alignment: .leading).padding(12).textSelection(.enabled)
                }
                .frame(height: 260)
                .background(Color(nsColor: .textBackgroundColor), in: RoundedRectangle(cornerRadius: 6))
                .overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(Color.primary.opacity(0.1)))
            }
            HStack(spacing: 8) {
                if case .checking = updates.state { ProgressView().controlSize(.small) }
                if case .downloading = updates.state { ProgressView().controlSize(.small) }
                if case .installing = updates.state { ProgressView().controlSize(.small) }
                if case .failed(let t, _) = updates.state { Text(t).font(.callout).foregroundStyle(.red).fixedSize(horizontal: false, vertical: true) }
            }
            HStack {
                Toggle("每天自动检查一次", isOn: $settings.value.checksUpdates)
                    .help("只向 GitHub 查询最新版本号，不发送任何个人信息")
                Spacer()
                buttons
            }
        }
        .padding(20)
        .frame(width: 520)
        .task { if updates.state.release == nil { await updates.check() } }
    }

    private var title: String {
        switch updates.state {
        case .idle, .checking: return "正在检查更新…"
        case .upToDate: return "已经是最新版（\(UpdateChecker.current)）"
        case .available(let r): return "有新版本 \(r.version)，现在是 \(UpdateChecker.current)"
        case .downloading(let r): return "正在下载 \(r.version)" + (r.dmg.map { "（\($0.size / 1_000_000) MB）" } ?? "") + "…"
        case .installing(let r): return "正在安装 \(r.version)…"
        case .ready(let r): return "\(r.version) 装好了，重新打开后生效"
        case .failed: return "没有完成"
        }
    }

    @ViewBuilder private var buttons: some View {
        switch updates.state {
        case .available(let r):
            Button("跳过这一版") { updates.skip(r); UpdateWindow.close() }
            Button("下载页") { NSWorkspace.shared.open(r.page) }
            if r.dmg != nil { Button("下载并安装") { Task { await updates.install(r) } }.keyboardShortcut(.defaultAction) }
        case .ready:
            Button("以后再说") { UpdateWindow.close() }
            Button("重新打开") { updates.relaunch() }.keyboardShortcut(.defaultAction)
        case .failed(_, let r):
            Button("下载页") { NSWorkspace.shared.open(r?.page ?? URL(string: "https://github.com/Allen-Lofy/GeoSketch/releases/latest")!) }
            Button("再试一次") { Task { if let r { await updates.install(r) } else { await updates.check() } } }.keyboardShortcut(.defaultAction)
        case .upToDate: Button("好") { UpdateWindow.close() }.keyboardShortcut(.defaultAction)
        default: EmptyView()
        }
    }

    /// 更新说明是 Markdown：标题、列表、加粗够用了
    private func lines(_ s: String) -> [Text] {
        s.replacingOccurrences(of: "\r", with: "").split(separator: "\n").map { line in
            var t = line.trimmingCharacters(in: .whitespaces)
            let heading = t.hasPrefix("#")
            if heading { t = String(t.drop { $0 == "#" || $0 == " " }) } else if t.hasPrefix("- ") || t.hasPrefix("* ") { t = "•  " + t.dropFirst(2) }
            let rich = (try? AttributedString(markdown: t, options: .init(interpretedSyntax: .inlineOnlyPreservingWhitespace))) ?? AttributedString(t)
            return heading ? Text(rich).font(.headline) : Text(rich).font(.callout)
        }
    }
}
