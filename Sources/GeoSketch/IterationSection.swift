import SwiftUI
import GeoKernel

// MARK: - 迭代

struct IterationSection: View {
    @ObservedObject var editor: EditorModel
    let obj: GeoObject

    private func integerDepth(_ s: String) -> Int? {
        Int(s.trimmingCharacters(in: .whitespacesAndNewlines))
    }

    private func stepDepth(_ current: String, delta: Int) {
        let base: Int
        if let n = integerDepth(current) {
            base = n
        } else if let e = try? ExprParser.parse(current),
                  let v = try? e.evaluate(EvalContext(variables: editor.solved.variables)), v.isFinite {
            base = Int(floor(v + 1e-9))
        } else {
            base = 3
        }
        let next = min(IterationSpec.maxDepth, max(0, base + delta))
        editor.editIteration(obj.id, action: "迭代深度", coalesce: true) { $0.depth = "\(next)" }
    }

    var body: some View {
        if case .iteration(let spec) = obj.definition {
            let ig: IterationGeom? = {
                if case .iterationCopies(let g)? = editor.geometry[obj.id] { return g }
                return nil
            }()
            let sliders = editor.solved.variables.keys.sorted()

            Section("迭代") {
                HStack(spacing: 6) {
                    Text("深度")
                    LiveField(value: spec.depth) { text in
                        guard editor.iterationDepthError(text) == nil else { return }
                        editor.editIteration(obj.id, action: "迭代深度", coalesce: true) {
                            $0.depth = text.trimmingCharacters(in: .whitespacesAndNewlines)
                        }
                    }
                    .id("iter-depth-\(obj.id)")
                    Button("−") { stepDepth(spec.depth, delta: -1) }
                        .controlSize(.small)
                        .disabled((integerDepth(spec.depth) ?? 1) <= 0 && integerDepth(spec.depth) != nil)
                    Button("+") { stepDepth(spec.depth, delta: 1) }
                        .controlSize(.small)
                        .disabled((integerDepth(spec.depth) ?? 0) >= IterationSpec.maxDepth && integerDepth(spec.depth) != nil)
                }

                if !sliders.isEmpty {
                    HStack(spacing: 4) {
                        Text("滑块").font(.caption).foregroundStyle(.secondary)
                        ForEach(sliders.prefix(5), id: \.self) { name in
                            Button(name) {
                                editor.editIteration(obj.id, action: "迭代深度") { $0.depth = name }
                            }
                            .controlSize(.mini)
                        }
                    }
                }

                Toggle("只显示最后一层", isOn: Binding(
                    get: { spec.onlyLast },
                    set: { v in editor.editIteration(obj.id, action: "只显示最后一层") { $0.onlyLast = v } }
                ))
                Toggle("副本里也画点", isOn: Binding(
                    get: { spec.showPoints },
                    set: { v in editor.editIteration(obj.id, action: "副本里也画点") { $0.showPoints = v } }
                ))

                if let ig {
                    let countText = spec.onlyLast
                        ? "\(ig.visibleCopies.count) 份（第 \(ig.actualDepth) 层）"
                        : "\(ig.copies.count) 份（\(ig.actualDepth) 层）"
                    LabeledContent("当前份数", value: countText)
                    if let notice = ig.truncationNotice {
                        Text(notice)
                            .font(.caption)
                            .foregroundStyle(.orange)
                    }
                } else {
                    Text("当前深度或对应关系无效。")
                        .font(.caption)
                        .foregroundStyle(.red)
                }

                Text("深度可填数字（0～\(IterationSpec.maxDepth)）或滑块名字，拖动滑块时层数自动更新。")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            Section("对应（\(spec.maps.count) 组）") {
                ForEach(Array(spec.maps.enumerated()), id: \.offset) { idx, group in
                    HStack {
                        if spec.maps.count > 1 {
                            Text("\(idx + 1).").foregroundStyle(.secondary).monospacedDigit()
                        }
                        Text(editor.iterationMapSummary(group))
                            .font(.system(.callout, design: .monospaced))
                            .lineLimit(2)
                        Spacer()
                        if spec.maps.count > 1 {
                            Button {
                                editor.editIteration(obj.id, action: "删除迭代对应") { s in
                                    if s.maps.count > 1, s.maps.indices.contains(idx) {
                                        s.maps.remove(at: idx)
                                    }
                                }
                            } label: {
                                Image(systemName: "xmark.circle.fill").foregroundStyle(.secondary)
                            }
                            .buttonStyle(.borderless)
                            .help("删除这一组对应")
                        }
                    }
                }
            }
        }
    }
}
