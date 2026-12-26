import SwiftUI
import AppKit
import GeoKernel

extension CurveInputPanel {
    /// 当前编辑或新建数列对应的对象名（新建默认 "a"）
    var currentSequenceName: String {
        editing.flatMap { editor.sketch[$0]?.name } ?? "a"
    }

    /// 递推阶数（1...4；通项模式为 1）
    var seqOrder: Int {
        guard seqMode == .recursive else { return 1 }
        return (try? SequenceSpec.preprocessRecursive(
            seqRecursiveExpr,
            name: currentSequenceName,
            existingVariables: Set(variables.keys)
        ).order) ?? 1
    }

    /// 数列输入区：
    /// 1. 通项/递推 + 项数 N + 起点；
    /// 2. 主表达式；
    /// 3. 递推时首项与阶数提示；
    /// 4. 画法 + 前 n 项和 + 极限带；
    /// 5. 极限带参数与 ε–N 说明。
    var sequenceFields: some View {
        let sym = SequenceSpec.baseSymbol(currentSequenceName)
        let order = seqOrder
        let styles = SequenceSpec.PlotStyle.available(for: seqMode, order: order)
        let effectiveStyle: SequenceSpec.PlotStyle = (seqStyle == .cobweb && !styles.contains(.cobweb)) ? .points : seqStyle
        let styleBinding = Binding<SequenceSpec.PlotStyle>(
            get: { effectiveStyle },
            set: { seqStyle = $0 }
        )
        let exprBinding = Binding<String>(
            get: { seqMode == .explicit ? seqExplicitExpr : seqRecursiveExpr },
            set: { if seqMode == .explicit { seqExplicitExpr = $0 } else { seqRecursiveExpr = $0 } }
        )
        let startIdx = parsedSeqStart ?? 1
        let limitNote = "$\\varepsilon$–$N$ 演示：带子宽 $2\\varepsilon$，从第 $N_0$ 项起全部落在带内；把 $\\varepsilon$ 拖小，$N_0$ 变大"

        return VStack(alignment: .leading, spacing: 7) {
            // 第一行：[通项 | 递推]、项数 N、起点
            HStack(spacing: 10) {
                Picker("", selection: $seqMode) {
                    ForEach(SequenceSpec.Mode.allCases, id: \.self) { Text($0.title).tag($0) }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .frame(width: 112)

                HStack(spacing: 4) {
                    MathText("项数 $N=$", size: 12).font(.callout).fixedSize()
                    MathField(text: $seqCount, placeholder: "20", focus: focus, fontSize: 13, onSubmit: commit, onCancel: cancel)
                        .frame(width: 64, height: 24)
                }
                HStack(spacing: 4) {
                    Text("起点").font(.callout).fixedSize()
                    MathField(text: $seqStartText, placeholder: "1", focus: focus, fontSize: 13, onSubmit: commit, onCancel: cancel)
                        .frame(width: 44, height: 24)
                }
                Spacer(minLength: 0)
            }

            // 第二行：主表达式输入框
            HStack(spacing: 8) {
                MathText(seqMode == .explicit ? "$\(sym)_n=$" : "$\(sym)_{n+1}=$", size: 15)
                    .fixedSize()
                    .frame(minWidth: 46, alignment: .trailing)
                exprField(seqMode == .explicit ? "seq-explicit" : "seq-recursive", exprBinding, autofocus: true)
                    .frame(maxWidth: .infinity)
                    .frame(height: visual ? 42 : 26)
            }

            // 第三行（仅递推）：首项与阶数提示
            if seqMode == .recursive {
                HStack(spacing: 8) {
                    MathText(SequenceSpec.initialTermsLabel(symbol: sym, start: startIdx, order: order), size: 12)
                        .font(.callout)
                        .fixedSize()
                    MathField(
                        text: $seqFirst,
                        placeholder: SequenceSpec.initialTermsPlaceholder(order: order),
                        focus: focus,
                        fontSize: 13,
                        onSubmit: commit,
                        onCancel: cancel
                    )
                    .frame(width: order > 1 ? 124 : 88, height: 24)
                    Text(SequenceSpec.orderHint(order: order))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                    Spacer(minLength: 0)
                }
            }

            // 第四行：画法、前 n 项和 Sₙ、极限带
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 8) {
                    stylePicker(styles: styles, selection: styleBinding)
                    sequenceOverlayToggles(effectiveStyle: effectiveStyle)
                    Spacer(minLength: 0)
                }
                VStack(alignment: .leading, spacing: 5) {
                    stylePicker(styles: styles, selection: styleBinding)
                    HStack(spacing: 10) {
                        sequenceOverlayToggles(effectiveStyle: effectiveStyle)
                        Spacer(minLength: 0)
                    }
                }
            }

            // 第五行（勾选极限带后）：L =、ε =、ε–N 演示说明
            if seqShowLimit {
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: 8) {
                        limitParameterFields
                        MathText(limitNote, size: 10, dim: true)
                            .font(.caption)
                            .fixedSize()
                        Spacer(minLength: 0)
                    }
                    VStack(alignment: .leading, spacing: 4) {
                        HStack(spacing: 10) {
                            limitParameterFields
                            Spacer(minLength: 0)
                        }
                        MathText(limitNote, size: 10, dim: true)
                            .font(.caption)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
            }
        }
    }

    private func stylePicker(
        styles: [SequenceSpec.PlotStyle],
        selection: Binding<SequenceSpec.PlotStyle>
    ) -> some View {
        Picker("画法", selection: selection) {
            ForEach(styles, id: \.self) { Text($0.title).tag($0) }
        }
        .pickerStyle(.segmented)
        .labelsHidden()
        .frame(width: styles.count >= 5 ? 252 : 204)
    }

    func frameSequence() {
        guard mode == .sequence, error == nil else { return }
        editor.frameSequencePreview(currentSequenceSpec)
    }

    /// 右栏：公式、前几项、这种图怎么看
    @ViewBuilder var sequenceSidebar: some View {
        preview(width: 258)
        let style = currentSequenceSpec.plotStyle
        if error == nil, let seq = SequenceSolver.solve(currentSequenceSpec, context: editor.evalContext, name: currentSequenceName) {
            sequencePreviewSection(seq)
        }
        VStack(alignment: .leading, spacing: 4) {
            Text("\(style.title)怎么看").font(.caption.weight(.medium)).foregroundStyle(.secondary)
            MathText(style.about, size: 10).font(.caption).lineSpacing(2).fixedSize(horizontal: false, vertical: true)
        }
    }

    @ViewBuilder
    private func sequenceOverlayToggles(effectiveStyle: SequenceSpec.PlotStyle) -> some View {
        if effectiveStyle != .cobweb {
            Toggle(isOn: $seqShowSums) { MathText("前 $n$ 项和 $S_n$", size: 12) }
                .toggleStyle(.checkbox)
                .font(.callout)
                .fixedSize()
        }
        Toggle("图上标注", isOn: $seqShowNotes)
            .toggleStyle(.checkbox)
            .font(.callout)
            .fixedSize()
            .help("标出各项和直线的名字、不动点；画板上没有坐标系时带一套坐标轴")
        Toggle("极限带", isOn: Binding(get: { seqShowLimit }, set: { on in
            // 打开时 L 还是默认的 0：按最后几项估一个极限填进去
            if on, seqLimit.trimmingCharacters(in: .whitespaces).isEmpty || seqLimit == "0",
               let est = SequenceSolver.estimatedLimit(currentSequenceSpec, context: editor.evalContext, name: currentSequenceName) {
                seqLimit = est
            }
            seqShowLimit = on
        }))
            .toggleStyle(.checkbox)
            .font(.callout)
            .fixedSize()
    }

    @ViewBuilder
    private var limitParameterFields: some View {
        HStack(spacing: 4) {
            MathText("$L=$", size: 12).font(.callout).fixedSize()
            MathField(text: $seqLimit, placeholder: "0", focus: focus, fontSize: 13, onSubmit: commit, onCancel: cancel)
                .frame(width: 64, height: 24)
        }
        HStack(spacing: 4) {
            MathText("$\\varepsilon=$", size: 12).font(.callout).fixedSize()
            MathField(text: $seqEps, placeholder: "0.1", focus: focus, fontSize: 13, onSubmit: commit, onCancel: cancel)
                .frame(width: 64, height: 24)
        }
    }

    var parsedSeqStart: Int? {
        let s = seqStartText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !s.isEmpty, let v = Int(s), abs(v) <= 10000 else { return nil }
        return v
    }

    var currentSequenceSpec: SequenceSpec {
        let styles = SequenceSpec.PlotStyle.available(for: seqMode, order: seqOrder)
        let effStyle: SequenceSpec.PlotStyle = (seqStyle == .cobweb && !styles.contains(.cobweb)) ? .points : seqStyle
        return SequenceSpec(
            mode: seqMode,
            expr: seqMode == .explicit ? seqExplicitExpr : seqRecursiveExpr,
            first: seqFirst,
            startIndex: parsedSeqStart ?? 1,
            count: seqCount,
            plotStyle: effStyle,
            showPartialSums: seqShowSums,
            showLimit: seqShowLimit,
            limitExpr: seqLimit,
            epsExpr: seqEps,
            showNotes: seqShowNotes
        )
    }
}

func subscriptDigits(_ n: Int) -> String {
    SequenceSpec.subscriptDigits(n)
}
