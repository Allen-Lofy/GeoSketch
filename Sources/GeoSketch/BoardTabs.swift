import AppKit
import GeoKernel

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
        showBar(window)
        // 已经显示出来了（SwiftUI 先开窗口后放内容）：自己并
        if window.isVisible { join(window) }
    }

    /// 只有一张画板时系统默认不显示标签栏，看不到 ＋；打开过也不会记到下次启动。所以每次都打开，除非用户在“显示”菜单里关掉了
    static let hiddenKey = "tabBarHidden"
    private static func showBar(_ window: NSWindow) {
        watchMenu()
        guard window.styleMask.contains(.titled) else { return }   // 没有标题栏的窗口（测试里的）没有标签栏
        Task { [weak window] in
            // 窗口还没显示出来时打开不了，等它一会儿
            for _ in 0..<50 {
                try? await Task.sleep(for: .milliseconds(100))
                guard let window else { return }
                guard window.isVisible else { continue }
                if !UserDefaults.standard.bool(forKey: hiddenKey), window.tabGroup?.isTabBarVisible != true { window.toggleTabBar(nil) }
                return
            }
        }
    }

    /// 用户用菜单（或它的快捷键）显示、隐藏标签栏：记住
    private static var watching = false
    private static func watchMenu() {
        guard !watching else { return }
        watching = true
        NotificationCenter.default.addObserver(forName: NSMenu.didSendActionNotification, object: nil, queue: .main) { n in
            guard (n.userInfo?["MenuItem"] as? NSMenuItem)?.action == #selector(NSWindow.toggleTabBar(_:)) else { return }
            MainActor.assumeIsolated { remember(NSApp.keyWindow ?? NSApp.mainWindow) }
        }
    }
    static func remember(_ window: NSWindow?) {
        guard let window, window.tabbingIdentifier == "GeoSketch.board", let g = window.tabGroup else { return }
        UserDefaults.standard.set(!g.isTabBarVisible, forKey: hiddenKey)
    }

    private static func join(_ window: NSWindow) {
        guard (window.tabbedWindows?.count ?? 1) < 2, !window.styleMask.contains(.fullScreen) else { return }
        let boards = NSDocumentController.shared.documents.flatMap(\.windowControllers).compactMap(\.window)
        guard let host = NSApp.orderedWindows.first(where: { $0 !== window && boards.contains($0) && $0.isVisible && !$0.isMiniaturized && $0.tabbingIdentifier == window.tabbingIdentifier }) else { return }
        host.addTabbedWindow(window, ordered: .above)
        window.makeKeyAndOrderFront(nil)
    }

    // MARK: 一次开几张画板（从 Word 导入题目）

    /// 依次开成标签页，排在 editor 那张的后面，最后停在第一张。titled：editor 这张自己的名字
    static func open(_ boards: [(title: String, sketch: Sketch)], from editor: EditorModel, titled: String?) {
        guard let open = editor.openBoard else { return }
        guard let here = OpenBoards.shared.editors.first(where: { $0.editor === editor })?.document, let window = window(of: here) else {
            boards.forEach { open($0.sketch) }
            return
        }
        if let titled { name(here, titled) }
        Task {
            var last = window, first: NSWindow? = titled == nil ? nil : window
            for b in boards {
                let old = Set(NSDocumentController.shared.documents.map(ObjectIdentifier.init))
                open(b.sketch)
                // 等这一张的窗口出来再开下一张，不然顺序会乱
                guard let (d, w) = await opened(besides: old) else { continue }
                name(d, b.title)
                d.updateChangeCount(.changeDone)   // 还没存过：关标签页时要问
                place(w, after: last)
                last = w
                if first == nil { first = w }
            }
            if let first { first.tabGroup?.selectedWindow = first }
        }
    }

    /// 新开一张有内容的画板。系统把它当成没改过的空文稿，关掉时不问就丢了，所以要标成改过
    static func openFilled(_ open: () -> Void) {
        let old = Set(NSDocumentController.shared.documents.map(ObjectIdentifier.init))
        open()
        Task { if let (d, _) = await opened(besides: old) { d.updateChangeCount(.changeDone) } }
    }

    private static func window(of d: NSDocument) -> NSWindow? { d.windowControllers.lazy.compactMap(\.window).first }

    private static func opened(besides old: Set<ObjectIdentifier>) async -> (NSDocument, NSWindow)? {
        for _ in 0..<60 {
            try? await Task.sleep(for: .milliseconds(50))
            if let d = NSDocumentController.shared.documents.first(where: { !old.contains(ObjectIdentifier($0)) }), let w = window(of: d), w.isVisible { return (d, w) }
        }
        return nil
    }

    private static func place(_ w: NSWindow, after last: NSWindow) {
        guard let g = last.tabGroup, let i = g.windows.firstIndex(of: last) else { return }
        if i + 1 < g.windows.count, g.windows[i + 1] === w { return }
        if g.windows.contains(w) { g.removeWindow(w) }
        guard let k = g.windows.firstIndex(of: last) else { return }
        g.insertWindow(w, at: k + 1)
    }

    /// 还没存过盘的画板先用题目的名字，存盘时也用它作文件名
    private static func name(_ d: NSDocument, _ title: String) {
        guard d.fileURL == nil else { return }
        d.displayName = title
        d.windowControllers.forEach { $0.synchronizeWindowTitleWithDocumentName() }
    }
}
