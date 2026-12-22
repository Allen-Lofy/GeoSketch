import SwiftUI
import GeoKernel

/// 运动控制台：画布底部的一条，可以收起（顶栏按钮、显示菜单、⌥⌘M）。
/// 上面一排管全部动画，下面每个对象一行：播放 / 暂停、快慢、方向、只播一次，“⋯”里是其余设置
struct MotionConsole: View {
    @ObservedObject var editor: EditorModel

    var body: some View {
        let objs = editor.motionObjects
        VStack(alignment: .leading, spacing: 6) {
            header(objs)
            if !objs.isEmpty {
                TimelineRow(editor: editor, timeline: editor.timeline)
                    // 速度、方向、哪些对象、画面变了：重新算时间轴的长度
                    .onChange(of: objs.map { "\($0.id)\(String(describing: $0.animation))" }.joined() + "\(editor.sketch.view)") { _, _ in editor.refreshTimelineLength() }
            }
            if objs.isEmpty {
                Text("选中线上、圆上、曲线上的点或滑块，点“添加所选”。")
                    .font(.caption).foregroundStyle(.secondary)
                    .padding(.vertical, 2)
            } else {
                ScrollView {
                    VStack(spacing: 4) {
                        ForEach(objs) { o in MotionRow(editor: editor, obj: o) }
                    }
                }
                .frame(maxHeight: min(CGFloat(objs.count) * 30, 150))
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 8)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 10))
        .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(Color.primary.opacity(0.12), lineWidth: 0.5))
        .frame(maxWidth: 640)
    }

    private func header(_ objs: [GeoObject]) -> some View {
        HStack(spacing: 8) {
            Text("运动控制台").font(.headline)
            if editor.animating.isEmpty {
                Button { editor.playAllMotion() } label: { Label("全部播放", systemImage: "play.fill") }
                    .disabled(objs.isEmpty)
                Button { editor.stepAnimations() } label: { Image(systemName: "forward.frame.fill") }
                    .help("单步").disabled(editor.pausedAnimations.isEmpty)
            } else {
                Button { editor.pauseAnimations() } label: { Label("全部暂停", systemImage: "pause.fill") }
                    .help("停在这里，可以撤销回播放前")
            }
            Menu {
                ForEach([0.25, 0.5, 1, 2, 4], id: \.self) { r in
                    Button { editor.animationRate = r } label: {
                        if editor.animationRate == r { Label(StatusBar.rateTitle(r), systemImage: "checkmark") } else { Text(StatusBar.rateTitle(r)) }
                    }
                }
            } label: { Text(StatusBar.rateTitle(editor.animationRate)).monospacedDigit() }
            .menuStyle(.borderlessButton).fixedSize().help("全部动画的速度")
            Button { editor.stopAllAnimations() } label: { Image(systemName: "stop.fill") }
                .help("停止").disabled(editor.animating.isEmpty && editor.pausedAnimations.isEmpty)
            Spacer(minLength: 8)
            Button { editor.activeSheet = .recordVideo } label: { Label("录制", systemImage: "record.circle") }
                .disabled(objs.isEmpty)
                .help("把动画录成 MP4 视频或 GIF 动图")
            Button { editor.addToMotionConsole(editor.animatableSelection.map(\.id)) } label: { Label("添加所选", systemImage: "plus") }
                .disabled(editor.animatableSelection.allSatisfy { $0.animation != nil })
                .help("把选中的点（线上、圆上、曲线上）或滑块加进来")
            Button { editor.showMotionConsole = false } label: { Image(systemName: "chevron.down") }
                .help("收起（顶栏的按钮或 ⌥⌘M 再打开）")
        }
        .buttonStyle(.borderless)
        .controlSize(.small)
    }
}

private struct MotionRow: View {
    @ObservedObject var editor: EditorModel
    let obj: GeoObject

    var body: some View {
        let playing = editor.animating.contains(obj.id)
        let spec = obj.animation ?? AnimationSpec()
        let slider = Animator.isSlider(obj.definition)
        let around = !slider && editor.animatesAround(obj)
        let dir = spec.direction ?? (around ? .forward : .bounce)
        HStack(spacing: 8) {
            Circle().fill(Color(nsColor: obj.style.color.nsColor)).frame(width: 8, height: 8)
            Button { editor.selection = [obj.id] } label: {
                Text(obj.name).font(.system(.body, design: .serif).italic()).lineLimit(1).frame(minWidth: 28, alignment: .leading)
            }
            .help("选中 \(obj.name)")
            Button { editor.toggleAnimation(obj.id) } label: { Image(systemName: playing ? "pause.fill" : "play.fill").frame(width: 16) }
                .help(playing ? "暂停" : "播放")
            Menu {
                ForEach(AnimationSpec.presets, id: \.title) { p in
                    Button(p.title) { set(\.speed, p.speed, "动画速度") }
                }
                Divider()
                ForEach([0.25, 0.5, 0.75, 1.5, 2, 3, 4], id: \.self) { v in
                    Button("× " + AxesLayoutFormat.format(v, decimals: 2)) { set(\.speed, v, "动画速度") }
                }
            } label: { Text(speedTitle(spec.speed)) }
            .menuStyle(.borderlessButton).fixedSize().help("快慢（中速：点每秒在屏幕上走约 100 点，滑块 4 秒一趟）")
            Menu {
                ForEach(AnimationSpec.Direction.allCases, id: \.self) { d in
                    Button { set(\.direction, d, "动画方向") } label: {
                        if d == dir { Label(editor.directionTitle(d, around: around), systemImage: "checkmark") } else { Text(editor.directionTitle(d, around: around)) }
                    }
                }
            } label: { Text(editor.directionTitle(dir, around: around)) }
            .menuStyle(.borderlessButton).fixedSize()
            Toggle("一次", isOn: Binding(get: { spec.once }, set: { set(\.once, $0, "只播放一次") }))
                .toggleStyle(.button)
                .help(around && dir != .bounce ? "只播放一次：转一圈就停" : dir == .bounce ? "只播放一次：走一个来回就停" : "只播放一次：走到头就停")
            Spacer(minLength: 4)
            Menu {
                Toggle("打开文件时自动播放", isOn: Binding(get: { spec.autoplay }, set: { set(\.autoplay, $0, "自动播放") }))
                if let f = SliderFields(obj.definition) {
                    Menu("动画范围") {
                        let lo = min(f.min, f.max), hi = max(f.min, f.max)
                        Button("整个滑块（\(fmt(lo)) ~ \(fmt(hi))）") { set(\.from, nil, "动画范围"); set(\.to, nil, "动画范围") }
                        Button("前一半（\(fmt(lo)) ~ \(fmt((lo + hi) / 2))）") { set(\.from, lo, "动画范围"); set(\.to, (lo + hi) / 2, "动画范围") }
                        Button("后一半（\(fmt((lo + hi) / 2)) ~ \(fmt(hi))）") { set(\.from, (lo + hi) / 2, "动画范围"); set(\.to, hi, "动画范围") }
                        Text("其他范围在滑块的属性里填")
                    }
                }
                Divider()
                Button("移出运动控制台") { editor.removeFromMotionConsole(obj.id) }
            } label: { Image(systemName: "ellipsis.circle") }
            .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
        }
        .buttonStyle(.borderless)
        .controlSize(.small)
        .padding(.horizontal, 6)
        .padding(.vertical, 3)
        .background(editor.selection.contains(obj.id) ? Color.accentColor.opacity(0.12) : Color.clear, in: RoundedRectangle(cornerRadius: 6))
    }

    private func set<T>(_ kp: WritableKeyPath<AnimationSpec, T>, _ v: T, _ action: String) {
        editor.animationBinding(obj.id, kp, action: action).wrappedValue = v
    }
    private func speedTitle(_ v: Double) -> String {
        if let p = AnimationSpec.presets.first(where: { abs($0.speed - v) < 1e-9 }) { return p.title }
        return "× " + AxesLayoutFormat.format(v, decimals: 2)
    }
    private func fmt(_ v: Double) -> String { AxesLayoutFormat.format(v, decimals: 3) }
}

/// 时间轴：回到开头、进度条（拖动跳到任意时刻）、时间、设为开头。
/// 长度是“播放一遍”；一直循环的动画，进度条走到头从左边重新开始
private struct TimelineRow: View {
    let editor: EditorModel
    @ObservedObject var timeline: EditorModel.Timeline
    @State private var dragging: Double?

    var body: some View {
        let length = max(timeline.length, 0.1)
        let shown = dragging ?? displayed(timeline.time, length)
        HStack(spacing: 8) {
            Button { editor.seekTimeline(0) } label: { Image(systemName: "backward.end.fill") }
                .help("回到开头")
            Slider(value: Binding(get: { shown }, set: { v in
                dragging = v
                editor.seekTimeline(v)
            }), in: 0...length) { editing in
                if editing { editor.beginScrub() } else { editor.endScrub(); dragging = nil }
            }
            .controlSize(.small)
            Text(fmt(shown) + " / " + fmt(length) + " 秒")
                .font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                .frame(minWidth: 84, alignment: .trailing)
            Button("设为开头") { editor.setTimelineStart() }
                .help("把现在的位置当作开头：⏮ 回到这里，录视频从这里开始")
        }
        .buttonStyle(.borderless)
        .controlSize(.small)
        .onAppear { editor.refreshTimelineLength() }
    }

    /// 循环的动画走过一遍以后，进度条从头再走
    private func displayed(_ t: Double, _ length: Double) -> Double {
        t <= length ? t : t.truncatingRemainder(dividingBy: length)
    }
    private func fmt(_ v: Double) -> String { String(format: "%.1f", v) }
}
