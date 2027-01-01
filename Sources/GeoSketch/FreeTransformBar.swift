import SwiftUI
import GeoKernel

/// 自由变换时画布上方的数值条：宽、高的百分比，角度，取消和完成
struct FreeTransformBar: View {
    @ObservedObject var editor: EditorModel
    @State private var tick = 0

    var body: some View {
        let _ = tick
        if let ft = editor.freeTransform {
            HStack(spacing: 8) {
                field("宽", ft.factor.x * 100, "%") { editor.setFreeTransform(width: $0) }
                Button {
                    editor.freeTransform?.linked.toggle()
                    editor.objectWillChange.send()
                } label: {
                    Image(systemName: "link").foregroundStyle(ft.linked ? Color.accentColor : Color.secondary.opacity(0.5))
                }
                .buttonStyle(.borderless)
                .help(ft.linked ? "宽高一起改；单击可以分开改" : "宽高分开改；单击后一起改")
                field("高", ft.factor.y * 100, "%") { editor.setFreeTransform(height: $0) }
                if ft.canRotate {
                    Divider().frame(height: 16)
                    field("角度", ft.degrees, "°") { editor.setFreeTransform(degrees: $0) }
                }
                Divider().frame(height: 16)
                Button("取消") { editor.cancelFreeTransform() }.help("回到变换之前（Esc）")
                Button("完成") { FieldCommit.flush(); editor.finishFreeTransform() }.buttonStyle(.borderedProminent).help("保留结果（回车）")
            }
            .controlSize(.small)
            .font(.system(size: 12))
            .fixedSize()
            .padding(.horizontal, 12)
            .padding(.vertical, 7)
            .background(RoundedRectangle(cornerRadius: 9).fill(Color(nsColor: .windowBackgroundColor)))
            .overlay(RoundedRectangle(cornerRadius: 9).strokeBorder(Color.primary.opacity(0.12)))
            .shadow(color: .black.opacity(0.12), radius: 6, y: 2)
            .padding(.top, 10)
            .followsDrag(editor, $tick)
        }
    }

    private func field(_ title: String, _ value: Double, _ unit: String, _ set: @escaping (Double) -> Void) -> some View {
        HStack(spacing: 4) {
            Text(title).foregroundStyle(.secondary)
            SmallNumberBox(value: value, commit: set) { editor.focusCanvas() }
            Text(unit).foregroundStyle(.secondary)
        }
    }
}

/// 小数字框：回车或离开时生效，可以写算式
private struct SmallNumberBox: View {
    let value: Double
    let commit: (Double) -> Void
    let done: () -> Void
    @State private var text = ""
    @State private var token = UUID()
    @FocusState private var focused: Bool

    private var shown: String { AxesLayoutFormat.format(value, decimals: 1) }

    var body: some View {
        TextField("", text: $text)
            .labelsHidden()
            .textFieldStyle(.roundedBorder)
            .multilineTextAlignment(.trailing)
            .monospacedDigit()
            .frame(width: 52)
            .focused($focused)
            .onSubmit { apply(); done() }
            .onAppear { text = shown }
            .onChange(of: shown) { _, s in if !focused { text = s } }
            .onChange(of: focused) { _, f in
                if f { FieldCommit.begin(token, apply) } else if FieldCommit.isActive(token) { FieldCommit.end(token); apply() } else { text = shown }
            }
            .onDisappear { FieldCommit.end(token) }
    }

    private func apply() {
        if text != shown, let v = try? ExprParser.parse(text).evaluate(EvalContext(variables: [:])), v.isFinite { commit(v) }
        text = shown
    }
}
