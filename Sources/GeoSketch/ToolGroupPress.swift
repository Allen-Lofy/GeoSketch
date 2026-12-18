import SwiftUI

/// 折叠工具栏上一个图标的单击、双击、长按各做什么（二维、三维工具栏共用）。
/// 不用系统的双击手势：那样单击要等双击超时才算数，换工具会变慢。这里第一下照常选中，第二下再弹出同组工具
struct ToolGroupPress<Key: Equatable> {
    enum Action { case select, selectAndOpen, close }

    /// 两下隔多久以内算双击。系统设置里的间隔可能很长（最长好几秒），那样隔一会儿再点一下也会弹出来，所以封顶
    static func interval(system: TimeInterval) -> TimeInterval { min(system, 0.45) }

    private var last: (key: Key, time: TimeInterval)?
    private var closed: (key: Key, time: TimeInterval)?
    /// 这一下按下去时同组工具正开着：松手、长按都只是收起，不再弹出来
    private var closing = false

    /// 弹出的同组工具被收起（点别处时系统会先收起它，再把这一下交给图标）
    mutating func dismissed(_ key: Key, at time: TimeInterval) { closed = (key, time) }

    /// 按下图标。open：此刻正开着的那一组
    mutating func began(_ key: Key, open: Key?, at time: TimeInterval) {
        closing = open == key || (closed.map { $0.key == key && time - $0.time < 0.15 } ?? false)
    }

    /// 单击（松手）
    mutating func tap(_ key: Key, at time: TimeInterval, interval: TimeInterval) -> Action {
        if closing { closing = false; last = nil; return .close }
        // 认出双击后重新算，连点三下不会触发两次
        if let l = last, l.key == key, time >= l.time, time - l.time <= interval { last = nil; return .selectAndOpen }
        last = (key, time)
        return .select
    }

    /// 长按到时间了，返回要不要弹出
    mutating func longPress() -> Bool {
        last = nil
        defer { closing = false }
        return !closing
    }
}

/// 折叠工具栏图标的按压：单击选中，双击或长按弹出同组工具，弹开时再按一下收起
private struct ToolGroupGesture<Key: Equatable>: ViewModifier {
    let key: Key
    let title: String
    let folds: Bool
    @Binding var press: ToolGroupPress<Key>
    @Binding var flyout: Key?
    let select: () -> Void

    @State private var down = false
    /// 等着算长按的计时；弹出或收起以后这一次按压就用完了
    @State private var hold: Task<Void, Never>?
    @State private var used = false

    private var now: TimeInterval { ProcessInfo.processInfo.systemUptime }

    func body(content: Content) -> some View {
        content
            .gesture(DragGesture(minimumDistance: 0)
                .onChanged { v in
                    if !down { begin() }
                    if hypot(v.translation.width, v.translation.height) > 10 { hold?.cancel() }
                }
                .onEnded { v in
                    hold?.cancel()
                    down = false
                    // 按下后拖出图标再松手：不算点
                    let inside = CGRect(x: -3, y: -3, width: 40, height: 40).contains(v.location)
                    if !used, inside { tap() }
                })
            .accessibilityElement()
            .accessibilityLabel(title)
            .accessibilityAddTraits(.isButton)
            .accessibilityAction { select() }
    }

    private func begin() {
        down = true
        used = false
        press.began(key, open: flyout, at: now)
        hold?.cancel()
        guard folds else { return }
        hold = Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(180))
            guard !Task.isCancelled, down else { return }
            used = true
            flyout = press.longPress() ? key : nil
        }
    }

    private func tap() {
        switch press.tap(key, at: now, interval: ToolGroupPress<Key>.interval(system: NSEvent.doubleClickInterval)) {
        case .select: select()
        case .selectAndOpen: select(); if folds { flyout = key }
        case .close: flyout = nil
        }
    }
}

extension View {
    func toolGroupGesture<Key: Equatable>(_ key: Key, title: String, folds: Bool, press: Binding<ToolGroupPress<Key>>, flyout: Binding<Key?>,
                                          select: @escaping () -> Void) -> some View {
        modifier(ToolGroupGesture(key: key, title: title, folds: folds, press: press, flyout: flyout, select: select))
    }
}
