import SwiftUI
import GeoKernel

// MARK: - 操作按钮

struct ButtonSection: View {
    @ObservedObject var editor: EditorModel
    let obj: GeoObject

    private func titleBinding(_ alt: Bool) -> Binding<String> {
        Binding(
            get: {
                guard case .button(let s)? = editor.sketch[obj.id]?.definition else { return "" }
                return alt ? s.altTitle : s.title
            },
            set: { v in
                editor.editButton(obj.id, action: "按钮标题", coalesce: true) { s in
                    if alt { s.altTitle = v } else { s.title = v }
                }
            }
        )
    }

    var body: some View {
        if case .button(let spec) = obj.definition {
            let enabled = spec.isEnabled(in: editor.sketch)
            Section("操作按钮") {
                LabeledContent("动作", value: spec.action.kindTitle)
                Text(spec.action.summary)
                    .font(.caption).foregroundStyle(.secondary)

                switch spec.action {
                case .toggle:
                    LabeledContent("标题") {
                        TextField("留空用默认，如“辅助线”", text: titleBinding(false))
                            .multilineTextAlignment(.trailing)
                    }
                    LabeledContent("隐藏时标题") {
                        TextField("可选（留空自动加前缀）", text: titleBinding(true))
                            .multilineTextAlignment(.trailing)
                    }
                    Text("只填标题（如“辅助线”）会自动加“显示 / 隐藏”前缀；两个都填则分别显示。")
                        .font(.caption).foregroundStyle(.secondary)

                case .animate:
                    LabeledContent("标题") {
                        TextField("留空用默认（开始）", text: titleBinding(false))
                            .multilineTextAlignment(.trailing)
                    }
                    LabeledContent("播放中标题") {
                        TextField("可选（留空自动变“停止”）", text: titleBinding(true))
                            .multilineTextAlignment(.trailing)
                    }

                case .move(_, _, let duration, let returnToOrigin):
                    LabeledContent("标题") {
                        TextField("留空用默认", text: titleBinding(false))
                            .multilineTextAlignment(.trailing)
                    }
                    if returnToOrigin {
                        LabeledContent("复原时标题") {
                            TextField("可选", text: titleBinding(true))
                                .multilineTextAlignment(.trailing)
                        }
                    }
                    NumberField(title: "移动时长", value: Binding(
                        get: {
                            if case .button(let s)? = editor.sketch[obj.id]?.definition,
                               case .move(_, _, let d, _) = s.action { return d }
                            return duration
                        },
                        set: { v in
                            editor.editButton(obj.id, action: "移动时长", coalesce: true) { s in
                                if case .move(let p, let t, _, let ret) = s.action {
                                    s.action = .move(point: p, target: t, duration: max(0, v), returnToOrigin: ret)
                                }
                            }
                        }
                    ), range: 0.1...5, step: 0.1, limits: 0...30, unit: " 秒", decimals: 1)
                    Toggle("再点一次回到原位", isOn: Binding(
                        get: { returnToOrigin },
                        set: { v in
                            editor.editButton(obj.id, action: "回到原位", coalesce: false) { s in
                                if case .move(let p, let t, let d, _) = s.action {
                                    s.action = .move(point: p, target: t, duration: d, returnToOrigin: v)
                                }
                            }
                        }
                    ))

                case .series(_, let simultaneous):
                    LabeledContent("标题") {
                        TextField("留空用默认（系列演示）", text: titleBinding(false))
                            .multilineTextAlignment(.trailing)
                    }
                    Picker("执行方式", selection: Binding(
                        get: { simultaneous },
                        set: { v in
                            editor.editButton(obj.id, action: "系列执行方式", coalesce: false) { s in
                                if case .series(let bs, _) = s.action {
                                    s.action = .series(buttons: bs, simultaneous: v)
                                }
                            }
                        }
                    )) {
                        Text("依次").tag(false)
                        Text("同时").tag(true)
                    }
                    .pickerStyle(.segmented)
                }

                NumberField(title: "字号", value: editor.binding(\.label.fontSize, fallback: 16, action: "按钮字号"),
                            range: 10...36, step: 1, limits: 9...72, decimals: 0)

                Button("点击测试") { editor.triggerButton(obj.id) }
                    .disabled(!enabled)
            }

            Section("目标") {
                switch spec.action {
                case .toggle(let targets), .animate(let targets):
                    targetList(targets, numbered: false)
                case .series(let buttons, _):
                    targetList(buttons, numbered: true)
                case .move(let p, let t, _, _):
                    moveTargetRow("移动的点", id: p)
                    moveTargetRow("目标点", id: t)
                    if !enabled {
                        Text("目标缺失或起点不是自由点，按钮已失效（显示为灰色）。")
                            .font(.caption).foregroundStyle(.secondary)
                    }
                }
            }
        }
    }

    @ViewBuilder
    private func targetList(_ ids: [UUID], numbered: Bool) -> some View {
        let valid = ids.compactMap { editor.sketch[$0] }
        if valid.isEmpty {
            Text("没有目标，按钮已失效（显示为灰色）。")
                .font(.caption).foregroundStyle(.secondary)
        } else {
            ForEach(Array(valid.enumerated()), id: \.element.id) { idx, target in
                HStack {
                    if numbered {
                        Text("\(idx + 1).").foregroundStyle(.secondary).monospacedDigit()
                    }
                    Text(target.name).fontWeight(.medium)
                    MathText(editor.sketch.describeMath(target), maxWidth: 190, dim: true).lineLimit(1)
                    Spacer()
                    Button {
                        editor.removeButtonTarget(obj.id, targetID: target.id)
                    } label: {
                        Image(systemName: "xmark.circle.fill").foregroundStyle(.secondary)
                    }
                    .buttonStyle(.borderless)
                    .help("从目标列表移除")
                }
                .contentShape(Rectangle())
                .onHover { on in
                    if on { editor.hover = target.id } else if editor.hover == target.id { editor.hover = nil }
                }
            }
        }
    }

    @ViewBuilder
    private func moveTargetRow(_ label: String, id: UUID?) -> some View {
        if let id, let target = editor.sketch[id] {
            HStack {
                Text(label).foregroundStyle(.secondary)
                Spacer()
                Text(target.name).fontWeight(.medium)
                Button {
                    editor.removeButtonTarget(obj.id, targetID: id)
                } label: {
                    Image(systemName: "xmark.circle.fill").foregroundStyle(.secondary)
                }
                .buttonStyle(.borderless)
                .help("移除")
            }
            .onHover { on in
                if on { editor.hover = id } else if editor.hover == id { editor.hover = nil }
            }
        } else {
            LabeledContent(label, value: "已删除")
                .foregroundStyle(.secondary)
        }
    }
}
