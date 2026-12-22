import AppKit

/// 新建、打开的画板开成现有窗口里的标签页，不再另弹窗口。
/// 用系统自带的窗口标签：拖出去就是单独的窗口，“窗口”菜单里有合并、移到新窗口
@MainActor
enum BoardTabs {
    /// 画布进窗口时调用（这时窗口还没显示出来，系统显示它时会并进现有窗口）
    static func adopt(_ window: NSWindow?) {
        guard let window, window.tabbingMode != .preferred else { return }
        window.tabbingMode = .preferred
        // 二维、三维画板可以并在一起
        window.tabbingIdentifier = "GeoSketch.board"
        // 已经显示出来了（SwiftUI 先开窗口后放内容）：自己并
        if window.isVisible { join(window) }
    }

    private static func join(_ window: NSWindow) {
        guard (window.tabbedWindows?.count ?? 1) < 2, !window.styleMask.contains(.fullScreen) else { return }
        let boards = NSDocumentController.shared.documents.flatMap(\.windowControllers).compactMap(\.window)
        guard let host = NSApp.orderedWindows.first(where: { $0 !== window && boards.contains($0) && $0.isVisible && !$0.isMiniaturized && $0.tabbingIdentifier == window.tabbingIdentifier }) else { return }
        host.addTabbedWindow(window, ordered: .above)
        window.makeKeyAndOrderFront(nil)
    }
}
