import SwiftUI
import AppKit
import GeoKernel

/// 设置里的“反馈问题…”：填好描述，勾选附带的内容，看一眼要发送的正文，在浏览器里打开 GitHub 的新建 issue 页面
struct FeedbackSheet: View {
    @Environment(\.dismiss) private var dismiss
    @State private var form = Feedback.Form()
    /// 当前画板（附带构造脚本和截图用）；没有打开的画板时为 nil
    let sketch: Sketch?

    private var version: String { AppVersion.text.replacingOccurrences(of: "\n", with: "，") }
    private var system: String {
        let v = ProcessInfo.processInfo.operatingSystemVersion
        #if arch(arm64)
        let chip = "Apple 芯片"
        #else
        let chip = "Intel"
        #endif
        return "macOS \(v.majorVersion).\(v.minorVersion).\(v.patchVersion)（\(chip)）"
    }
    private var script: String? { sketch.flatMap(Feedback.script) }
    private let screenshotNote = "截图已复制到剪贴板：在这里粘贴（⌘V）就会上传。"
    private var preview: String { Feedback.body(form, version: version, system: system, script: script, screenshotNote: screenshotNote) }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("反馈问题").font(.headline)
            Text("会在浏览器里打开 GitHub 的新建 issue 页面，内容已经填好，需要登录 GitHub 后提交。issue 是公开的，所有人都能看到。")
                .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            Text("问题描述").font(.subheadline)
            TextEditor(text: $form.text)
                .font(.body).frame(minHeight: 90)
                .overlay(RoundedRectangle(cornerRadius: 5).stroke(Color.secondary.opacity(0.3)))
            TextField("联系方式（可选，例如邮箱；会公开）", text: $form.contact)
            Toggle("附带版本号（\(version)）", isOn: $form.version)
            Toggle("附带系统版本（\(system)）", isOn: $form.system)
            Toggle("附带当前图形的构造脚本", isOn: $form.script).disabled(script == nil)
            Toggle("附带当前图形的截图（复制到剪贴板，在 issue 里粘贴）", isOn: $form.screenshot).disabled(sketch?.objects.isEmpty ?? true)
            Text("将要发送的内容").font(.subheadline)
            ScrollView {
                Text(preview).font(.system(.caption, design: .monospaced)).textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading).padding(6)
            }
            .frame(height: 150)
            .background(Color.secondary.opacity(0.08)).clipShape(RoundedRectangle(cornerRadius: 5))
            HStack {
                Spacer()
                Button("取消") { dismiss() }.keyboardShortcut(.cancelAction)
                Button("在 GitHub 上提交") { submit() }
                    .keyboardShortcut(.defaultAction)
                    .disabled(form.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
        }
        .padding(16)
        .frame(width: 540)
    }

    private func submit() {
        if form.screenshot, let sketch, let png = Self.screenshot(sketch) {
            let pb = NSPasteboard.general
            pb.clearContents()
            pb.setData(png, forType: .png)
        }
        if let url = Feedback.url(form, version: version, system: system, script: script, screenshotNote: screenshotNote) {
            NSWorkspace.shared.open(url)
        }
        dismiss()
    }

    /// 整个画板的截图（白底）
    @MainActor static func screenshot(_ sketch: Sketch) -> Data? {
        let e = EditorModel(document: SketchDocument(sketch: sketch))
        e.viewSize = CGSize(width: 1200, height: 800)
        e.zoomToFit()
        return Exporter.pngData(e, scale: 2, opaque: true)
    }
}
