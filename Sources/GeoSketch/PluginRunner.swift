import AppKit
import SwiftUI
import UniformTypeIdentifiers
import WebKit

/// Mac、iPad：插件程序在一个看不见的 WKWebView 里跑（页面见 PluginRuntime）。第一次用时才建，之后一直留着
@MainActor
private final class PluginRunner: NSObject, WKScriptMessageHandler, WKNavigationDelegate {
    static let shared = PluginRunner()
    private var web: WKWebView?
    private var ready = false
    private var job: PluginHost.Job?

    func run(_ j: PluginHost.Job) {
        job = j
        if web == nil { open() } else if ready { push() }
    }
    private func open() {
        let cfg = WKWebViewConfiguration()
        cfg.websiteDataStore = .nonPersistent()
        cfg.userContentController.add(self, name: "geo")
        let w = WKWebView(frame: CGRect(x: 0, y: 0, width: 10, height: 10), configuration: cfg)
        w.navigationDelegate = self
        ready = false
        web = w
        w.loadHTMLString(PluginRuntime.page, baseURL: nil)
    }
    private func push() {
        guard let j = job, let d = try? JSONEncoder().encode(j) else { return }
        web?.evaluateJavaScript("geoRun(\(String(decoding: d, as: UTF8.self)))", completionHandler: nil)
    }
    func userContentController(_ uc: WKUserContentController, didReceive m: WKScriptMessage) {
        guard let b = m.body as? [String: Any] else { return }
        switch b["geo"] as? String {
        case "ready": ready = true; push()
        case "result": job = nil; PluginHost.finish(b["id"] as? Int ?? 0, b["json"] as? String ?? "")
        default: break
        }
    }
    /// 除了那个空网页，哪里也不去
    func webView(_ w: WKWebView, decidePolicyFor a: WKNavigationAction, decisionHandler: @escaping @MainActor (WKNavigationActionPolicy) -> Void) {
        decisionHandler(a.request.url?.absoluteString == "about:blank" ? .allow : .cancel)
    }
    /// 内存用得太多时系统会关掉网页的进程
    func webViewWebContentProcessDidTerminate(_ w: WKWebView) {
        web = nil
        guard let j = job else { return }
        job = nil
        PluginHost.finish(j.id, #"{"error":"用的内存太多，已经停掉"}"#)
    }
}

extension PluginHost {
    static func platformRun(_ j: Job) { PluginRunner.shared.run(j) }

    static func save(_ name: String, _ data: Data) -> Bool {
        let panel = NSSavePanel()
        panel.allowedContentTypes = [UTType(filenameExtension: (name as NSString).pathExtension) ?? .data]
        panel.nameFieldStringValue = name
        panel.canCreateDirectories = true
        guard panel.runModal() == .OK, let url = panel.url else { return false }
        do { try data.write(to: url); return true } catch { NSAlert(error: error).runModal(); return false }
    }

    #if os(macOS)
    static func pick(_ types: [String], _ done: @escaping (String, Data) -> Void) {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = types.compactMap { UTType(filenameExtension: $0) }
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do { done(url.lastPathComponent, try Data(contentsOf: url)) } catch { NSAlert(error: error).runModal() }
    }
    #endif
}
