import SwiftUI
import AppKit
import GeoKernel

extension CurveInputPanel {
    /// 分段输入面板中的单段草稿（稳定 id 避免增删行时输入框失焦或错位）
    struct PieceDraft: Identifiable, Equatable {
        var id = UUID()
        var expr: String
        var lo: String
        var hi: String
        var loClosed: Bool
        var hiClosed: Bool

        init(id: UUID = UUID(), expr: String, lo: String = "", hi: String = "", loClosed: Bool = true, hiClosed: Bool = false) {
            self.id = id; self.expr = expr; self.lo = lo; self.hi = hi
            self.loClosed = loClosed; self.hiClosed = hiClosed
        }

        init(_ p: PiecewisePiece) {
            self.init(expr: p.expr, lo: p.lo, hi: p.hi, loClosed: p.loClosed, hiClosed: p.hiClosed)
        }

        var piece: PiecewisePiece {
            PiecewisePiece(expr: expr, lo: lo, hi: hi, loClosed: loClosed, hiClosed: hiClosed)
        }
    }

    /// 分段函数输入区：可滚动的段列表 + 添加一段 + 周期延拓与端点开关
    var piecewiseFields: some View {
        let hint = CurveAssistant.periodHint(currentPiecewiseSpec, variables: variables)
        return VStack(alignment: .leading, spacing: 5) {
            ScrollView(.vertical, showsIndicators: true) {
                VStack(alignment: .leading, spacing: 5) {
                    ForEach(Array(pieces.enumerated()), id: \.element.id) { idx, item in
                        pieceRow(index: idx, id: item.id)
                    }
                }
                .padding(.trailing, 4)
            }
            .frame(height: visual ? 94 : 68)

            HStack(spacing: 8) {
                Button {
                    addPiece()
                } label: {
                    Label("添加一段", systemImage: "plus")
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
                .focusable(false)
                if let h = hint {
                    Label(h.text, systemImage: h.fits ? "arrow.left.and.right" : "exclamationmark.triangle")
                        .font(.caption).foregroundStyle(h.fits ? Color.secondary : Color.orange)
                        .lineLimit(2).fixedSize(horizontal: false, vertical: true)
                        .help(h.text)
                }
                Spacer(minLength: 0)
            }

            HStack(spacing: 5) {
                Text("周期区间").fixedSize()
                bracket($period.loClosed, left: true)
                boundField($period.lo, "左端")
                Text(",").foregroundStyle(.secondary)
                boundField($period.hi, "右端")
                bracket($period.hiClosed, left: false)
                if let t = hint?.length {
                    Text("T = \(t)").foregroundStyle(.secondary).lineLimit(1)
                } else if hint == nil {
                    Text("留空不延拓").foregroundStyle(.secondary).lineLimit(1)
                }
            }
            .font(.callout)

            HStack(spacing: 5) {
                Text("延拓范围 从").fixedSize()
                boundField($period.rangeLo, "不限")
                Text("到")
                boundField($period.rangeHi, "不限")
                Spacer(minLength: 0)
                Toggle("端点画实心/空心点", isOn: $showEndpoints)
                    .toggleStyle(.checkbox)
                    .fixedSize()
            }
            .font(.callout)
        }
    }

    private func boundField(_ text: Binding<String>, _ placeholder: String) -> some View {
        MathField(text: text, placeholder: placeholder, focus: focus, fontSize: 12, onSubmit: commit, onCancel: cancel)
            .frame(width: 52, height: 24)
    }

    private func bracket(_ closed: Binding<Bool>, left: Bool) -> some View {
        Button(left ? (closed.wrappedValue ? "[" : "(") : (closed.wrappedValue ? "]" : ")")) {
            closed.wrappedValue.toggle()
        }
        .font(.system(size: 13, weight: .medium, design: .monospaced))
        .frame(width: 24, height: 24)
        .buttonStyle(.bordered)
        .controlSize(.small)
        .focusable(false)
        .help(left ? "切换左端点闭/开区间" : "切换右端点闭/开区间")
    }

    private func pieceBinding<T>(_ id: UUID, _ kp: WritableKeyPath<PieceDraft, T>, fallback: T) -> Binding<T> {
        Binding(
            get: { pieces.first { $0.id == id }?[keyPath: kp] ?? fallback },
            set: { val in
                if let i = pieces.firstIndex(where: { $0.id == id }) {
                    pieces[i][keyPath: kp] = val
                }
            }
        )
    }

    private func pieceRow(index: Int, id: UUID) -> some View {
        return HStack(spacing: 4) {
            exprField("piece-\(id.uuidString)", pieceBinding(id, \.expr, fallback: ""), autofocus: index == 0, fontSize: 15)
                .frame(minWidth: 110, maxWidth: .infinity)
                .frame(height: visual ? 36 : 26)

            bracket(pieceBinding(id, \.loClosed, fallback: true), left: true)
            boundField(pieceBinding(id, \.lo, fallback: ""), "-∞")
            Text(",").font(.callout).foregroundStyle(.secondary)
            boundField(pieceBinding(id, \.hi, fallback: ""), "+∞")
            bracket(pieceBinding(id, \.hiClosed, fallback: false), left: false)

            Button {
                removePiece(id)
            } label: {
                Image(systemName: "minus.circle")
                    .foregroundStyle(pieces.count > 1 ? Color.secondary : Color.secondary.opacity(0.3))
            }
            .buttonStyle(.borderless)
            .disabled(pieces.count <= 1)
            .focusable(false)
            .help("删除这一段")
        }
    }

    private func addPiece() {
        let prevHi = pieces.last?.hi.trimmingCharacters(in: .whitespaces) ?? ""
        let prevHiClosed = pieces.last?.hiClosed ?? false
        pieces.append(PieceDraft(expr: "x", lo: prevHi, hi: "", loClosed: !prevHiClosed, hiClosed: false))
    }

    private func removePiece(_ id: UUID) {
        guard pieces.count > 1 else { return }
        candidates["piece-\(id.uuidString)"] = nil
        pieces.removeAll { $0.id == id }
    }

    var currentPiecewiseSpec: PiecewiseSpec {
        period.spec(pieces.map(\.piece), showEndpoints: showEndpoints)
    }
}
