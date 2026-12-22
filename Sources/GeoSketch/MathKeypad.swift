import SwiftUI
import AppKit
import GeoKernel

// MARK: - 符号键盘

struct MathKeypad: View {
    @ObservedObject var focus: MathFocus
    var variable: String
    var sliders: [String]

    #if os(iOS)
    private static let key = CGSize(width: 60, height: 42)   // 手指点得准
    #else
    private static let key = CGSize(width: 50, height: 23)
    #endif

    private var rows: [[MathKeys.Key]] { MathKeys.rows(variable) }

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            ForEach(rows.indices, id: \.self) { r in
                HStack(spacing: 4) {
                    ForEach(rows[r], id: \.label) { k in key(k) }
                }
            }
            if !sliders.isEmpty {
                HStack(spacing: 4) {
                    Text("滑块").font(.caption).foregroundStyle(.secondary)
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 4) {
                            ForEach(sliders, id: \.self) { name in
                                key((name, name, "滑块 \(name)"))
                            }
                        }
                    }
                }
                .frame(width: Self.key.width * 5 + 16, height: Self.key.height)
            }
        }
    }

    private func key(_ k: MathKeys.Key) -> some View {
        Button {
            focus.insert(template: k.template)
        } label: {
            Text(k.label)
                .font(k.label.count > 3 ? .system(size: 11) : .system(size: Self.key.height > 30 ? 18 : 14, design: .serif))
                .frame(width: Self.key.width, height: Self.key.height)
                .contentShape(Rectangle())
        }
        .buttonStyle(KeyStyle())
        .focusable(false)
        .help(k.help.isEmpty ? k.template.replacingOccurrences(of: "#", with: "x") : k.help)
    }

    struct KeyStyle: ButtonStyle {
        func makeBody(configuration: Configuration) -> some View {
            configuration.label
                .background(RoundedRectangle(cornerRadius: 6)
                    .fill(configuration.isPressed ? Color.accentColor.opacity(0.25) : Color(nsColor: .controlBackgroundColor)))
                .overlay(RoundedRectangle(cornerRadius: 6).stroke(Color.primary.opacity(0.12)))
        }
    }
}
