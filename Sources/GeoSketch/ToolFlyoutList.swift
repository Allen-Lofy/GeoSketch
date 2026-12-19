import SwiftUI

/// 折叠工具栏弹出的同组工具（二维、三维共用）。悬停的一行变成强调色，工具栏上的图标也先换成它，松开或移走就还原
struct ToolFlyoutList<T: Hashable, Icon: View>: View {
    let tools: [T]
    let current: T
    @Binding var preview: T?
    let title: (T) -> String
    let shortcut: (T) -> String?
    @ViewBuilder let icon: (T) -> Icon
    let pick: (T) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            ForEach(tools, id: \.self) { t in
                let hot = preview == t
                Button { pick(t) } label: {
                    HStack(spacing: 8) {
                        icon(t).frame(width: 18, height: 18)
                        Text(title(t)).lineLimit(1)
                        Spacer(minLength: 12)
                        if let s = shortcut(t) {
                            Text(s).font(.caption).foregroundStyle(hot ? AnyShapeStyle(Color.white.opacity(0.85)) : AnyShapeStyle(.secondary))
                        }
                    }
                    .foregroundStyle(hot ? Color.white : Color.primary)
                    .padding(.horizontal, 8).padding(.vertical, 5)
                    .background(RoundedRectangle(cornerRadius: 5).fill(hot ? Color.accentColor : (t == current ? Color.accentColor.opacity(0.18) : .clear)))
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .onHover { inside in
                    if inside { preview = t } else if preview == t { preview = nil }
                }
            }
        }
        .padding(6)
        .onDisappear { preview = nil }
    }
}
