import SwiftUI
import GeoKernel

/// 数值输入：按步长停靠的滑块 + 可直接输入的数值框 + 微调按钮。
/// 数值框支持表达式，例如 2.5、sqrt(2)、2pi、3/4；按回车或离开输入框生效。
struct NumberField: View {
    let title: String
    @Binding var value: Double
    /// 滑块范围
    var range: ClosedRange<Double>
    /// 滑块与微调按钮的步长
    var step: Double
    /// 输入框允许的范围（默认比滑块更宽）
    var limits: ClosedRange<Double>? = nil
    var unit: String = ""
    var decimals: Int = 2
    /// 单位换算的步长可能是无限小数，保留换算精度。
    var preservePrecision = false

    @State private var text = ""
    @State private var token = UUID()
    @FocusState private var focused: Bool

    private var allowed: ClosedRange<Double> { limits ?? range }

    var body: some View {
        // 名字太长、滑块放不下时，名字单独占一行（不然滑块被挤得只剩一个圆把手）
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 6) { name; controls }
            VStack(alignment: .leading, spacing: 4) {
                name
                HStack(spacing: 6) { controls }
            }
        }
        .onAppear { text = format(value) }
        .onChange(of: value) { _, v in if !focused { text = format(v) } }
        .onChange(of: focused) { _, f in
            if f {
                FieldCommit.begin(token, commit)
            } else if FieldCommit.isActive(token) {   // 已经由 flush 生效过的不再写一次（选中的对象可能换了）
                commit()
            } else {
                text = format(value)
            }
        }
        .onDisappear { FieldCommit.end(token) }
    }

    private var name: some View {
        MathText(title)
            .lineLimit(1)
            .fixedSize()
    }

    @ViewBuilder private var controls: some View {
        Slider(value: Binding(
            get: { min(max(value, range.lowerBound), range.upperBound) },
            set: { set(($0 / step).rounded() * step) }
        ), in: range)
        .labelsHidden()              // 表单会给空标签留一段空白
        .controlSize(.small)
        .frame(minWidth: 44, idealWidth: 44)
        TextField("", text: $text)
            .labelsHidden()          // 不然表单会给空标签留一行，数字框被挤到下面
            .textFieldStyle(.roundedBorder)
            .multilineTextAlignment(.trailing)
            .monospacedDigit()
            .frame(width: preservePrecision ? 68 : 54)
            .focused($focused)
            .onSubmit { commit(); FieldCommit.begin(token, commit) }   // 回车后还在输入框里
        if !unit.isEmpty { Text(unit).foregroundStyle(.secondary) }
        Stepper("", onIncrement: { set(snapped(value) + step) }, onDecrement: { set(snapped(value) - step) })
            .labelsHidden()
            .controlSize(.small)
    }

    /// 微调时先对齐到步长的整数倍（例如 3.29 → 3.5 / 3）
    private func snapped(_ v: Double) -> Double {
        let s = (v / step).rounded() * step
        return abs(s - v) < 1e-9 ? v : s - (s > v ? step : 0)
    }

    private func set(_ v: Double) {
        let c = min(max(v, allowed.lowerBound), allowed.upperBound)
        // 去掉浮点误差，例如 0.30000000000000004
        let clean = preservePrecision ? c : (c * 1e6).rounded() / 1e6
        value = clean
        if !focused { text = format(clean) }
    }

    private func commit() {
        FieldCommit.end(token)
        let t = text.trimmingCharacters(in: .whitespaces)
        // 换算后的显示值可能已经舍入，只看一眼再离开不能改变实际线宽。
        if preservePrecision && t == format(value) { text = t; return }
        if let e = try? ExprParser.parse(t), let v = try? e.evaluate(EvalContext()), v.isFinite {
            set(v)
        }
        text = format(value)
    }

    private func format(_ v: Double) -> String { AxesLayoutFormat.format(v, decimals: decimals) }
}
