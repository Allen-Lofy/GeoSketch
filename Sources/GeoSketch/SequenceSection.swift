import SwiftUI
import GeoKernel

// MARK: - 数列

struct SequenceSection: View {
    @ObservedObject var editor: EditorModel
    let obj: GeoObject

    private func evaluates(_ text: String) -> Bool {
        let t = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !t.isEmpty, let e = try? ExprParser.parse(t),
              let v = try? e.evaluate(editor.evalContext), v.isFinite else { return false }
        return true
    }

    var body: some View {
        if case .sequence(let spec) = obj.definition {
            let seq: SequenceGeom? = {
                if case .sequence(let g)? = editor.geometry[obj.id] { return g }
                return nil
            }()
            let order = spec.recursiveOrder(name: obj.name)
            let styles = SequenceSpec.PlotStyle.available(for: spec.mode, order: order)
            let effStyle = spec.effectiveStyle(name: obj.name)
            let sym = SequenceSpec.baseSymbol(obj.name)
            let sliders = editor.solved.variables.keys.sorted()

            Section("数列") {
                Picker("画法", selection: Binding(
                    get: { effStyle },
                    set: { v in editor.editSequence(obj.id, action: "数列画法") { $0.plotStyle = v } }
                )) {
                    ForEach(styles, id: \.self) { Text($0.title).tag($0) }
                }
                MathText(effStyle.about, size: 10, dim: true).font(.caption)
                Toggle("图上标注", isOn: Binding(
                    get: { spec.showNotes },
                    set: { v in editor.editSequence(obj.id, action: "图上标注") { $0.showNotes = v } }
                ))
                .help("标出各项和直线的名字、不动点；画板上没有坐标系时带一套坐标轴")
                Button("编辑坐标轴…") { editor.editAxes() }
                    .help("改范围、刻度、原点和轴名")

                LabeledContent {
                    LiveField(value: spec.count) { text in
                        let t = text.trimmingCharacters(in: .whitespacesAndNewlines)
                        guard evaluates(t) else { return }
                        editor.editSequence(obj.id, action: "数列项数", coalesce: true) { $0.count = t }
                    }
                    .multilineTextAlignment(.trailing)
                    .id("seq-count-\(obj.id)")
                } label: { MathText("项数 $N$") }

                if !sliders.isEmpty {
                    HStack(spacing: 4) {
                        Text("滑块").font(.caption).foregroundStyle(.secondary)
                        ForEach(sliders.prefix(5), id: \.self) { name in
                            Button(name) {
                                editor.editSequence(obj.id, action: "数列项数") { $0.count = name }
                            }
                            .controlSize(.mini)
                        }
                    }
                }

                if effStyle != .cobweb {
                    Toggle(isOn: Binding(
                        get: { spec.showPartialSums },
                        set: { v in editor.editSequence(obj.id, action: "显示前 n 项和") { $0.showPartialSums = v } }
                    )) { MathText("显示前 $n$ 项和 $S_n$") }
                }

                Toggle("极限带", isOn: Binding(
                    get: { spec.showLimit },
                    set: { v in
                        editor.editSequence(obj.id, action: "极限带") { s in
                            s.showLimit = v
                            if v && s.limitExpr.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { s.limitExpr = "0" }
                            if v && s.epsExpr.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { s.epsExpr = "0.1" }
                        }
                    }
                ))

                if spec.showLimit {
                    LabeledContent {
                        LiveField(value: spec.limitExpr) { text in
                            let t = text.trimmingCharacters(in: .whitespacesAndNewlines)
                            guard evaluates(t) else { return }
                            editor.editSequence(obj.id, action: "极限值 L", coalesce: true) { $0.limitExpr = t }
                        }
                        .multilineTextAlignment(.trailing)
                        .id("seq-lim-\(obj.id)")
                    } label: { MathText("极限 $L$") }
                    LabeledContent {
                        LiveField(value: spec.epsExpr) { text in
                            let t = text.trimmingCharacters(in: .whitespacesAndNewlines)
                            guard let e = try? ExprParser.parse(t),
                                  let v = try? e.evaluate(editor.evalContext), v.isFinite, v > 0 else { return }
                            editor.editSequence(obj.id, action: "容差 ε", coalesce: true) { $0.epsExpr = t }
                        }
                        .multilineTextAlignment(.trailing)
                        .id("seq-eps-\(obj.id)")
                    } label: { MathText("$\\varepsilon$") }
                }

                if let seq {
                    let items = seq.previewItems(limit: 5, decimals: 4)
                    if !items.isEmpty {
                        VStack(alignment: .leading, spacing: 3) {
                            Text("前 \(items.count) 项").font(.caption).foregroundStyle(.secondary)
                            ForEach(items, id: \.n) { item in
                                HStack {
                                    MathText("$\(sym)_{\(item.n)}=\(item.value)$", size: 11)
                                    Spacer()
                                    if spec.showPartialSums && effStyle != .cobweb {
                                        MathText("$S_{\(item.n)}=\(item.sum)$", size: 11, dim: true)
                                    }
                                }
                                .font(.system(.caption, design: .monospaced))
                            }
                        }
                    }
                    if let band = seq.limitBand {
                        LabeledContent {
                            MathText(band.n0.map { "第 $\($0)$ 项起落入带内" } ?? "前 $N$ 项里还没有全部落进带子", dim: true, tint: band.n0 == nil ? .orange : nil)
                        } label: { MathText("$N_0$") }
                    }
                    if let notice = seq.truncationNotice {
                        Text(notice).font(.caption).foregroundStyle(.orange)
                    }
                } else {
                    Text("当前数列定义无效或无法求值。").font(.caption).foregroundStyle(.red)
                }

                Text("在文本标注中可写 {{\(obj.name)(5)}} 取第 5 项，写 {{S_\(obj.name)(5)}} 取前 5 项和。")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
    }
}
