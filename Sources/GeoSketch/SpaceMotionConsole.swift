import SwiftUI
import GeoKernel

/// 三维画板的运动控制台：和二维的同一个样子，浮在画布底部
struct SpaceMotionConsole: View {
    @ObservedObject var editor: SpaceEditorModel

    var body: some View {
        let tracks = editor.tracks, more = editor.movable
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 8) {
                Text("运动控制台").font(.headline)
                if editor.isPlaying {
                    Button { editor.stopMotion() } label: { Label("暂停", systemImage: "pause.fill") }
                    Button { editor.rewindMotion() } label: { Image(systemName: "backward.end.fill") }.help("停下并回到开头")
                } else {
                    Button { editor.playMotion() } label: { Label("播放", systemImage: "play.fill") }.help(tracks.isEmpty ? "还没加东西时，让视角绕图形转一圈" : "")
                }
                Spacer(minLength: 8)
                Button { editor.exportAnimation() } label: { Label("录制", systemImage: "record.circle") }
                    .help("录成 MP4 视频或 GIF 动图")
                Menu {
                    if !tracks.contains(where: { $0.target == nil }) { Button("视角转动") { editor.addTrack(nil) } }
                    if !more.isEmpty { Divider() }
                    ForEach(more) { o in Button("\(o.name)（\(o.definition.title)）") { editor.addTrack(o.id) } }
                } label: { Label("添加", systemImage: "plus") }
                .menuStyle(.borderlessButton).fixedSize()
                .disabled(more.isEmpty && tracks.contains { $0.target == nil })
                Button { editor.showMotion = false } label: { Image(systemName: "chevron.down") }.help("收起")
            }
            if tracks.isEmpty {
                Text("直接播放就是视角绕图形转一圈；点“添加”可以让别的动起来：滑块、线段和棱上的点、展开图也可以动。")
                    .font(.caption).foregroundStyle(.secondary).padding(.vertical, 2)
            }
            ForEach(tracks) { row($0) }
        }
        .buttonStyle(.borderless)
        .controlSize(.small)
        .padding(.horizontal, 10).padding(.vertical, 8)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 10))
        .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(Color.primary.opacity(0.12), lineWidth: 0.5))
        .frame(maxWidth: 560)
    }

    private func row(_ t: SpaceTrack) -> some View {
        HStack(spacing: 10) {
            Group {
                if t.target == nil { Text("视角") } else { Text(editor.trackName(t)).font(.system(.body, design: .serif).italic()) }
            }
            .lineLimit(1).frame(minWidth: 34, alignment: .leading)
            stepper("一趟", t.seconds, unit: "秒", step: 1, 0.5...60) { v in editor.editTrack(t) { $0.seconds = v } }
            if t.target == nil {
                stepper("转", t.sweep, unit: "°", step: 30, -1080...1080) { v in if v != 0 { editor.editTrack(t) { $0.sweep = v } } }
            }
            Picker("", selection: Binding(get: { t.mode }, set: { m in editor.editTrack(t) { $0.mode = m } })) {
                ForEach(SpaceTrack.Mode.allCases, id: \.self) { Text($0.title).tag($0) }
            }
            .pickerStyle(.segmented).labelsHidden().fixedSize()
            Spacer(minLength: 0)
            Button { editor.removeTrack(t) } label: { Image(systemName: "xmark") }.help("移出运动控制台")
        }
        .padding(.horizontal, 6).padding(.vertical, 3)
    }

    private func stepper(_ title: String, _ value: Double, unit: String, step: Double, _ range: ClosedRange<Double>, _ set: @escaping (Double) -> Void) -> some View {
        HStack(spacing: 4) {
            Text(title).foregroundStyle(.secondary)
            TextField("", value: Binding(get: { value }, set: { set(min(range.upperBound, max(range.lowerBound, $0))) }), format: .number.precision(.fractionLength(0...1)))
                .textFieldStyle(.roundedBorder).multilineTextAlignment(.trailing).frame(width: 46)
            Text(unit).foregroundStyle(.secondary)
            Stepper("", value: Binding(get: { value }, set: set), in: range, step: step).labelsHidden()
        }
        .fixedSize()
    }
}
