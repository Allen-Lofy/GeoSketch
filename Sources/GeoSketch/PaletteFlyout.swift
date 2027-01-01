import SwiftUI

/// 单栏工具栏：鼠标停在一格上，右边展开同组剩下的工具；移开收起。二维、三维工具栏共用
@MainActor
final class PaletteFlyout: ObservableObject {
    /// 展开着的是哪一格
    @Published private(set) var open: String?
    private var pending: Task<Void, Never>?

    func enter(_ id: String) {
        pending?.cancel()
        guard open != id else { return }
        // 已经开着一组：换到旁边的要快；第一次停一下再开，免得鼠标路过就弹
        after(open == nil ? 220 : 60) { $0.open = id }
    }
    /// 离开这一格或展开的那一排；晚一点收，来得及移过去
    func leave() { after(180) { $0.open = nil } }
    /// 移到展开的那一排上了
    func hold() { pending?.cancel() }
    func close() { pending?.cancel(); open = nil }

    private func after(_ ms: Int, _ act: @escaping @MainActor (PaletteFlyout) -> Void) {
        pending?.cancel()
        pending = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .milliseconds(ms))
            guard !Task.isCancelled, let self else { return }
            act(self)
        }
    }
}

struct FlyoutRow: PreferenceKey {
    struct Item {
        let position: Anchor<CGRect>
        let row: AnyView
    }
    static var defaultValue: Item? { nil }
    static func reduce(value: inout Item?, nextValue: () -> Item?) { value = nextValue() ?? value }
}

/// 展开的那一排：图标下面写名字
struct FlyoutTools<Tool: Hashable, Icon: View>: View {
    let tools: [Tool]
    let current: Tool
    let title: (Tool) -> String
    let help: (Tool) -> String
    @ViewBuilder let icon: (Tool) -> Icon
    let pick: (Tool) -> Void
    @State private var hovered: Tool?
    static var height: CGFloat { 54 }

    var body: some View {
        HStack(spacing: 2) {
            ForEach(tools, id: \.self) { t in
                let on = t == current, hot = hovered == t
                Button { pick(t) } label: {
                    VStack(spacing: 3) {
                        icon(t).frame(width: 22, height: 22)
                        Text(title(t)).font(.system(size: 11)).lineLimit(1).fixedSize()
                    }
                    .padding(.horizontal, 6).frame(minWidth: 52, minHeight: 46, maxHeight: 46)
                    .foregroundStyle(on || hot ? Color.accentColor : .primary)
                    .background(RoundedRectangle(cornerRadius: 7).fill(Color.accentColor.opacity(on ? 0.18 : hot ? 0.10 : 0)))
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain).help(help(t)).accessibilityLabel(help(t))
                .onHover { if $0 { hovered = t } else if hovered == t { hovered = nil } }
            }
        }
        .padding(4).frame(height: Self.height).fixedSize()
        .background(.background, in: RoundedRectangle(cornerRadius: 10))
        .overlay(RoundedRectangle(cornerRadius: 10).stroke(.secondary.opacity(0.25)))
        .shadow(color: .black.opacity(0.15), radius: 9, y: 4)
    }
}

extension View {
    /// 工具栏里的一格：row 不为空时，停在上面就展开
    func flyoutCell(_ id: String, _ flyout: PaletteFlyout, row: AnyView?) -> some View {
        onHover { inside in
            guard row != nil else { return }
            if inside { if NSEvent.pressedMouseButtons == 0 { flyout.enter(id) } } else { flyout.leave() }
        }
        .anchorPreference(key: FlyoutRow.self, value: .bounds) { row != nil && flyout.open == id ? .init(position: $0, row: row!) : nil }
    }

    /// 画在滚动区外面，不会被裁掉，盖在画布上
    func paletteFlyout(_ flyout: PaletteFlyout) -> some View {
        overlayPreferenceValue(FlyoutRow.self) { item in
            if let item {
                GeometryReader { geo in
                    let f = geo[item.position], h = FlyoutTools<Int, EmptyView>.height
                    item.row
                        .onHover { $0 ? flyout.hold() : flyout.leave() }
                        .offset(x: geo.size.width + 4, y: max(4, min(f.midY - h / 2, geo.size.height - h - 4)))
                }
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: NSWindow.didResignKeyNotification)) { _ in flyout.close() }
        .onDisappear { flyout.close() }
        .zIndex(1)
    }
}

/// 工具栏一格多大：窗口矮时先挤一挤，单栏再放不下就只留图标。放得下就不用滚动
struct PaletteFit: Equatable {
    var names: Bool
    var cell: CGSize
    var spacing: CGFloat

    /// rows：每一栏有几行；height：放工具的地方有多高，还没量到时是 0
    init(rows: [Int], names: Bool, single: Bool, height: CGFloat) {
        func need(_ cell: CGFloat, _ gap: CGFloat) -> CGFloat {
            rows.reduce(8) { $0 + CGFloat($1) * cell + CGFloat(max(0, $1 - 1)) * gap } + CGFloat(max(0, rows.count - 1)) * 11
        }
        func ok(_ cell: CGFloat, _ gap: CGFloat) -> Bool { height <= 0 || need(cell, gap) <= height }
        self.names = names
        if names {
            if ok(46, 1) { cell = CGSize(width: 52, height: 46); spacing = 1; return }
            if ok(41, 0) || !single { cell = CGSize(width: 52, height: ok(41, 0) ? 41 : 46); spacing = ok(41, 0) ? 0 : 1; return }
            self.names = false
        }
        if ok(34, 4) || !single { cell = CGSize(width: 34, height: 34); spacing = 4; return }
        // 单栏：从 34 往下挤，最小 28；再放不下就滚动
        let n = CGFloat(rows.reduce(0, +)), free = height - need(0, 0)
        cell = CGSize(width: 34, height: min(34, max(28, (free / max(1, n)).rounded(.down)))); spacing = 0
    }
}

/// 菜单里用的图标：系统菜单只认图片，画一次留着
@MainActor
enum ToolMenuIcon {
    private static var made: [Tool: NSImage] = [:]
    static func image(_ t: Tool) -> NSImage? {
        if let i = made[t] { return i }
        let r = ImageRenderer(content: ToolIcon(tool: t).frame(width: 18, height: 18).foregroundStyle(.black))
        r.scale = 2
        guard let i = r.nsImage else { return nil }
        i.isTemplate = true   // 跟着菜单的颜色变，选中时是白的
        made[t] = i
        return i
    }
}
