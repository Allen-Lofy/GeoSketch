import SwiftUI
import UniformTypeIdentifiers
import GeoKernel

/// 录什么：二维画板或三维场景
@MainActor
struct RecordSource {
    var size: CGSize
    /// 播放一遍多少秒
    var natural: (AnimationRecorder.Options) -> Double
    var record: (URL, AnimationRecorder.Options, @escaping (Double) -> Bool) async throws -> (frames: Int, seconds: Double, pixels: CGSize)
    var status: StatusModel
    var help: String
    /// 只有二维画板有
    var flat: EditorModel?
}

/// 导出动画（MP4、GIF）：画面就是现在画布上看到的范围
struct RecordVideoSheet: View {
    let source: RecordSource
    @Environment(\.dismiss) private var dismiss
    @AppStorage("videoGIF") private var gif = false
    @AppStorage("gifFPS") private var gifFPS = 20
    @AppStorage("gifScale") private var gifScale = 1.0
    @AppStorage("videoFPS") private var fps = 30
    @AppStorage("videoScale") private var scale = 2.0
    @AppStorage("videoAuto") private var auto = true
    @AppStorage("videoSeconds") private var seconds = 6.0
    @State private var natural: Double?
    @State private var onlyPlaying = false
    /// 从时间轴的开头录（⏮ 的位置）；关掉就从现在的位置录
    @State private var fromStart = true
    @State private var progress: Double?
    @State private var cancelled = false
    @State private var error: String?

    init(editor: EditorModel) {
        source = RecordSource(size: editor.viewSize,
                              natural: { AnimationRecorder.naturalDuration($0.fromStart && editor.timelineOrigin != nil ? editor.sketchAtTimelineStart : editor.sketch, size: editor.viewSize, options: $0) },
                              record: { url, o, step in
                                  try await AnimationRecorder.record(o.fromStart && editor.timelineOrigin != nil ? editor.sketchAtTimelineStart : editor.sketch,
                                                                     size: editor.viewSize, to: url, options: o, progress: step)
                              },
                              status: editor.status,
                              help: "先在运动控制台里设好快慢和方向。打开了“追踪”的点会留下痕迹。“播放一遍”：每个动画都转一圈或走一个来回，以最慢的那个为准。", flat: editor)
    }
    init(space: SpaceEditorModel) {
        let clip = SpaceClip(space)
        source = RecordSource(size: clip.size, natural: { _ in clip.length },
                              record: { url, o, step in try await AnimationRecorder.record(clip, to: url, options: o, progress: step) },
                              status: space.status, help: "先在运动控制台里设好快慢、方向和视角转多少度。“播放一遍”以最慢的那个为准。")
    }

    private var size: CGSize { source.size }
    private var objects: Set<UUID>? {
        if onlyPlaying, let e = source.flat, !e.animating.isEmpty { return e.animating }
        return nil
    }
    private var options: AnimationRecorder.Options {
        var o = AnimationRecorder.Options()
        o.gif = gif; o.fps = gif ? gifFPS : fps; o.scale = gif ? gifScale : scale; o.objects = objects
        if let e = source.flat { o.traced = e.traced; o.rate = e.animationRate }
        o.fromStart = fromStart
        o.seconds = auto ? nil : seconds
        return o
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("导出动画").font(.headline)
            Form {
                Picker("格式", selection: $gif) { Text("MP4 视频").tag(false); Text("GIF 动图").tag(true) }.pickerStyle(.segmented)
                Picker("时长", selection: $auto) {
                    Text("播放一遍" + (natural.map { "（约 \(AxesLayoutFormat.format($0, decimals: 1)) 秒）" } ?? "")).tag(true)
                    Text("自己定").tag(false)
                }
                .pickerStyle(.radioGroup)
                if !auto {
                    NumberField(title: "秒数", value: $seconds, range: 1...30, step: 1, limits: 0.5...AnimationRecorder.maxSeconds, unit: " 秒", decimals: 1)
                }
                if gif {
                    Picker("帧率", selection: $gifFPS) { ForEach(AnimationPlayback.gifRates, id: \.self) { Text("\($0) 帧 / 秒").tag($0) } }
                    Picker("清晰度", selection: $gifScale) {
                        Text("一半（\(pixels(0.5))）").tag(0.5)
                        Text("1 倍（\(pixels(1))，推荐）").tag(1.0)
                        Text("2 倍（\(pixels(2))）").tag(2.0)
                    }
                } else {
                    Picker("帧率", selection: $fps) { Text("30 帧 / 秒").tag(30); Text("60 帧 / 秒（更顺，文件大一倍）").tag(60) }
                    Picker("清晰度", selection: $scale) {
                        Text("1 倍（\(pixels(1))）").tag(1.0)
                        Text("2 倍（\(pixels(2))，推荐）").tag(2.0)
                    }
                }
                if source.flat?.timelineOrigin != nil {
                    Toggle("从开头录（运动控制台里 ⏮ 的位置）", isOn: $fromStart)
                }
                if source.flat?.animating.isEmpty == false {
                    Toggle("只录现在正在播的", isOn: $onlyPlaying)
                }
            }
            .formStyle(.grouped)
            .disabled(progress != nil)
            Text("画面就是画布上现在看到的范围；" + source.help + (gif ? "\nGIF 能直接放进 PPT、公众号，自动循环；时间长、画面大时文件会很大，短动画更合适。" : ""))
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
        natural = source.natural(o)
    }

    private func record() {
        error = nil
        let panel = NSSavePanel()
        panel.allowedContentTypes = [gif ? .gif : .mpeg4Movie]
        panel.nameFieldStringValue = gif ? "动画.gif" : "动画.mp4"
        panel.canCreateDirectories = true
        guard panel.runModal() == .OK, let url = panel.url else { return }
        let o = options
        progress = 0
        cancelled = false
        Task {
            do {
                let step = { (p: Double) in progress = p; return !cancelled }
                let r = try await source.record(url, o, step)
                source.status.message = "已导出 \(url.lastPathComponent)：\(AxesLayoutFormat.format(r.seconds, decimals: 1)) 秒，\(Int(r.pixels.width))×\(Int(r.pixels.height))"
                NSWorkspace.shared.activateFileViewerSelecting([url])
                dismiss()
            } catch {
                progress = nil
                self.error = "\(error)"
            }
        }
    }
}
