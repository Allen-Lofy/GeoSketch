import SwiftUI

/// 画布上的“构造”“变换”浮窗：菜单里点“展开成浮窗”出来，按住左边拖到哪都行。网页版在 floats.js
struct FloatTools: View {
    let editor: EditorModel
    @ObservedObject private var panels = BoardPanels.shared

    var body: some View {
        GeometryReader { geo in   // 底下 30 是状态栏
            ForEach(panels.value.open, id: \.self) { name in
                if let m = Tool.menus.first(where: { $0.title == name }) { FloatBar(editor: editor, title: m.title, groups: m.groups, canvas: CGSize(width: geo.size.width, height: geo.size.height - (panels.bare ? 0 : 30))) }
            }
        }
    }
}

private struct FloatBar: View {
    let editor: EditorModel
    let title: String
    let groups: [[Tool]]
    let canvas: CGSize
    @ObservedObject private var panels = BoardPanels.shared
    @ObservedObject private var shortcuts = ShortcutStore.shared
    /// 只跟着正在用的工具变，不观察整个 editor：拖动图形时不用重建
    @State private var current: Tool?
    @State private var hovered: Tool?
    @State private var size = CGSize(width: 10, height: 10)
    @State private var drag: CGSize?

    var body: some View {
        let at = panels.origin(title, canvas: canvas, bar: size)
        // 拖着的时候也留在画布里
        let x = min(max(4, at.x + (drag?.width ?? 0)), max(4, canvas.width - size.width - 4))
        let y = min(max(4, at.y + (drag?.height ?? 0)), max(4, canvas.height - size.height - 4))
        bar.fixedSize()
            .onGeometryChange(for: CGSize.self) { $0.size } action: { size = $0 }
            .offset(x: x, y: y)
            .onReceive(editor.$tool) { current = $0 }
    }

    private var bar: some View {
        let rows = BoardPanels.rows(groups, fit: max(3, Int((canvas.width - 106) / 57)))
        return HStack(spacing: 2) {
            HStack(spacing: 6) {
                Grip().frame(width: 7, height: 21)
                Text(title).font(.system(size: 12)).foregroundStyle(.secondary)
            }
            .padding(.leading, 5).padding(.trailing, 7).frame(maxHeight: .infinity)
            .contentShape(Rectangle())
            .gesture(DragGesture(minimumDistance: 1, coordinateSpace: .global)
                .onChanged { drag = $0.translation }
                .onEnded { v in
                    let p = panels.origin(title, canvas: canvas, bar: size)
                    panels.put(title, at: CGPoint(x: p.x + v.translation.width, y: p.y + v.translation.height), canvas: canvas, bar: size)
                    drag = nil
                })
            .onHover { $0 ? NSCursor.openHand.push() : NSCursor.pop() }
            .help("按住拖动，放到画布上哪儿都行")
            VStack(alignment: .leading, spacing: 2) {
                ForEach(Array(rows.enumerated()), id: \.offset) { _, row in
                    HStack(spacing: 2) {
                        ForEach(Array(row.enumerated()), id: \.offset) { i, g in
                            if i > 0 { Divider().frame(height: 28).padding(.horizontal, 2) }
                            ForEach(g) { cell($0) }
                        }
                    }
                }
            }
            Button { panels.toggle(title) } label: { Image(systemName: "xmark").font(.system(size: 10, weight: .semibold)).frame(width: 24, height: 40).contentShape(Rectangle()) }
                .buttonStyle(.plain).foregroundStyle(.secondary).help("收起").accessibilityLabel("收起“\(title)”浮窗")
        }
        .padding(5)
        .background(.background, in: RoundedRectangle(cornerRadius: 12))
        .overlay(RoundedRectangle(cornerRadius: 12).stroke(.secondary.opacity(0.25)))
        .shadow(color: .black.opacity(drag == nil ? 0.15 : 0.25), radius: drag == nil ? 10 : 14, y: 4)
        .accessibilityElement(children: .contain).accessibilityLabel("“\(title)”浮窗")
    }

    private func cell(_ t: Tool) -> some View {
        let on = t == current, hot = hovered == t
        return Button { editor.use(t) } label: {
            VStack(spacing: 2) {
                ToolIcon(tool: t).frame(width: 22, height: 22)
                Text(t.menuName).font(.system(size: 11)).lineLimit(1).fixedSize()
            }
            .frame(width: 55, height: 46)
            .foregroundStyle(on || hot ? Color.accentColor : .primary)
            .background(RoundedRectangle(cornerRadius: 8).fill(Color.accentColor.opacity(on ? 0.18 : hot ? 0.10 : 0)))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(t.title + (shortcuts.combo(t).map { "（\($0.display)）" } ?? "")).accessibilityLabel(t.title)
        .onHover { if $0 { hovered = t } else if hovered == t { hovered = nil } }
    }
}

/// 两列小点：可以按住拖的地方
private struct Grip: View {
    var body: some View {
        Canvas { c, s in
            for x in [1.5, s.width - 1.5] { for y in stride(from: 2.0, through: s.height - 1, by: 4.5) { c.fill(Path(ellipseIn: CGRect(x: x - 1, y: y - 1, width: 2, height: 2)), with: .color(.secondary)) } }
        }
    }
}

/// 一条竖边：左右拖改宽度，双击回到原来的宽度
struct WidthGrip: View {
    let width: () -> CGFloat
    let set: (CGFloat) -> Void
    let reset: () -> Void
    @State private var from: CGFloat?
    @State private var inside = false

    var body: some View {
        Color.clear.frame(width: 9).contentShape(Rectangle())
            .overlay { Rectangle().fill(Color.accentColor.opacity(from != nil ? 0.9 : inside ? 0.5 : 0)).frame(width: 2) }
            .onHover { h in
                guard h != inside else { return }
                inside = h
                if h { NSCursor.resizeLeftRight.push() } else { NSCursor.pop() }
            }
            .onDisappear { if inside { NSCursor.pop() } }
            .gesture(DragGesture(minimumDistance: 1, coordinateSpace: .global)
                .onChanged { v in if from == nil { from = width() }; set(from! + v.translation.width) }
                .onEnded { _ in from = nil })
            .simultaneousGesture(TapGesture(count: 2).onEnded(reset))
            .help("拖动改宽度，双击恢复").accessibilityLabel("改输入区的宽度")
    }
}

/// 刚进“只看画布”时告诉怎么回来，几秒后自己消失
struct BareHint: View {
    @ObservedObject private var panels = BoardPanels.shared
    @State private var shows = false

    var body: some View {
        Group {
            if shows {
                Text("只看画布。按 Esc 或 \(ShortcutStore.shared.combo(.canvasOnly)?.display ?? "菜单“显示 → 退出只看画布”") 回来")
                    .font(.system(size: 13)).padding(.horizontal, 14).padding(.vertical, 8)
                    .background(.regularMaterial, in: Capsule()).padding(.top, 84)
                    .allowsHitTesting(false).transition(.opacity)
            }
        }
        .task(id: panels.bare) {
            shows = panels.bare
            guard shows else { return }
            try? await Task.sleep(for: .seconds(3))
            if !Task.isCancelled { withAnimation { shows = false } }
        }
    }
}
