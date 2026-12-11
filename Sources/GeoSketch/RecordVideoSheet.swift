import SwiftUI
import UniformTypeIdentifiers
import GeoKernel

/// 导出动画（MP4）：画面就是现在画布上看到的范围
struct RecordVideoSheet: View {
    @ObservedObject var editor: EditorModel
    @Environment(\.dismiss) private var dismiss
    @AppStorage("videoFPS") private var fps = 30
    @AppStorage("videoScale") private var scale = 2.0
    @AppStorage("videoAuto") private var auto = true
    @AppStorage("videoSeconds") private var seconds = 6.0
    @State private var natural: Double?
    @State private var onlyPlaying = false
    /// 从时间轴的开头录（⏮ 的位置）；关掉就从现在的位置录
    @State private var fromStart = true
    private var source: Sketch { fromStart && editor.timelineOrigin != nil ? editor.sketchAtTimelineStart : editor.sketch }
    @State private var progress: Double?
    @State private var cancelled = false
    @State private var error: String?

    private var size: CGSize { editor.viewSize }
    private var objects: Set<UUID>? {
        if onlyPlaying, !editor.animating.isEmpty { return editor.animating }
        return nil
    }
    private var options: AnimationRecorder.Options {
        var o = AnimationRecorder.Options()
        o.fps = fps; o.scale = scale; o.objects = objects
        o.traced = editor.traced; o.rate = editor.animationRate
        o.seconds = auto ? nil : seconds
        return o
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("导出动画（MP4）").font(.headline)
            Form {
                Picker("时长", selection: $auto) {
                    Text("播放一遍" + (natural.map { "（约 \(AxesLayoutFormat.format($0, decimals: 1)) 秒）" } ?? "")).tag(true)
                    Text("自己定").tag(false)
                }
                .pickerStyle(.radioGroup)
                if !auto {
                    NumberField(title: "秒数", value: $seconds, range: 1...30, step: 1, limits: 0.5...AnimationRecorder.maxSeconds, unit: " 秒", decimals: 1)
                }
                Picker("帧率", selection: $fps) { Text("30 帧 / 秒").tag(30); Text("60 帧 / 秒（更顺，文件大一倍）").tag(60) }
                Picker("清晰度", selection: $scale) {
                    Text("1 倍（\(pixels(1))）").tag(1.0)
                    Text("2 倍（\(pixels(2))，推荐）").tag(2.0)
                }
                if editor.timelineOrigin != nil {
                    Toggle("从开头录（运动控制台里 ⏮ 的位置）", isOn: $fromStart)
                }
                if !editor.animating.isEmpty {
                    Toggle("只录现在正在播的", isOn: $onlyPlaying)
                }
            }
            .formStyle(.grouped)
            .disabled(progress != nil)
            Text("画面就是画布上现在看到的范围；先在运动控制台里设好快慢和方向。打开了“追踪”的点会留下痕迹。“播放一遍”：每个动画都转一圈或走一个来回，以最慢的那个为准。")
                .font(.caption).foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            if let error { Text(error).font(.caption).foregroundStyle(.red) }
            if let progress {
                ProgressView(value: progress) { Text("正在录制… \(Int(progress * 100))%") }
            }
            HStack {
                Spacer()
                if progress != nil {
                    Button("取消") { cancelled = true }
                } else {
                    Button("取消") { dismiss() }.keyboardShortcut(.cancelAction)
                    Button("录制…") { record() }.keyboardShortcut(.defaultAction)
                }
            }
        }
        .padding(20)
        .frame(width: 440)
        .task { await estimate() }
        .onChange(of: onlyPlaying) { _, _ in Task { await estimate() } }
        .onChange(of: fromStart) { _, _ in Task { await estimate() } }
    }

    private func pixels(_ k: Double) -> String {
        var s = k
        if max(size.width, size.height) * s > 3840 { s = 3840 / max(size.width, size.height) }
        return "\(Int((size.width * s / 2).rounded()) * 2)×\(Int((size.height * s / 2).rounded()) * 2)"
    }

    private func estimate() async {
        await Task.yield()
        var o = options
        o.seconds = nil
        natural = AnimationRecorder.naturalDuration(source, size: size, options: o)
    }

    private func record() {
        error = nil
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.mpeg4Movie]
        panel.nameFieldStringValue = "动画.mp4"
        panel.canCreateDirectories = true
        guard panel.runModal() == .OK, let url = panel.url else { return }
        let sketch = source, o = options, size = size
        progress = 0
        cancelled = false
        Task {
            do {
                let r = try await AnimationRecorder.record(sketch, size: size, to: url, options: o) { p in
                    progress = p
                    return !cancelled
                }
                editor.status.message = "已导出 \(url.lastPathComponent)：\(AxesLayoutFormat.format(r.seconds, decimals: 1)) 秒，\(Int(r.pixels.width))×\(Int(r.pixels.height))"
                NSWorkspace.shared.activateFileViewerSelecting([url])
                dismiss()
            } catch {
                progress = nil
                self.error = "\(error)"
            }
        }
    }
}
