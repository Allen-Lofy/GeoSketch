import SwiftUI
import GeoKernel

struct InkToolSection: View {
    @ObservedObject var editor: EditorModel
    @ObservedObject private var settings = SettingsStore.shared

    var body: some View {
        Section("笔") {
            Picker("模式", selection: $settings.value.inkMode) {
                ForEach(InkMode.allCases) { Text($0.title).tag($0) }
            }
            .pickerStyle(.segmented)
            if settings.value.inkMode != .eraser {
                HStack(spacing: 6) {
                    ForEach(InkColors.presets, id: \.name) { item in
                        let active = settings.value.currentInkColor == item.color
                        Button { settings.value.currentInkColor = item.color } label: {
                            Circle()
                                .fill(Color(nsColor: item.color.nsColor))
                                .frame(width: 20, height: 20)
                                .overlay(Circle().strokeBorder(active ? Color.accentColor : Color.primary.opacity(0.25), lineWidth: active ? 2.5 : 1))
                        }
                        .buttonStyle(.plain)
                        .help(item.name)
                    }
                    Spacer(minLength: 0)
                }
                ColorField("颜色", color: $settings.value.currentInkColor, allowsAlpha: false)
                Picker("粗细", selection: $settings.value.inkWidth) {
                    ForEach(InkWidth.allCases) { Text($0.title).tag($0) }
                }
                .pickerStyle(.segmented)
            } else {
                Text("拖过笔迹即可整笔删除；一次拖动算一步撤销。")
                    .font(.caption).foregroundStyle(.secondary)
            }
            if editor.hasInk {
                Toggle("显示手写批注", isOn: Binding(get: { editor.showInk }, set: { _ in editor.toggleShowInk() }))
                Button("清除所有手写批注", role: .destructive) { editor.clearAllInk() }
            }
        }
    }
}
