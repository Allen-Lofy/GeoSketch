import AppKit
import GeoKernel

/// 新建、打开的画板开成现有窗口里的标签页，不再另弹窗口。
/// 用系统自带的窗口标签：拖出去就是单独的窗口，“窗口”菜单里有合并、移到新窗口
@MainActor
enum BoardTabs {
    /// 已给未存盘文稿定下的名字（自动编号、题目导入、手动改名）；防止 SwiftUI 把标题刷回“未命名”
    private static let named = NSMapTable<NSDocument, NSString>.weakToStrongObjects()
    /// 已经处理过初始起名的文稿（含打开的文件、.ggb、已编号的）
    private static let handled = NSHashTable<NSDocument>.weakObjects()
    /// 观察窗口标题变化，不用轮询
    private static let titleObservers = NSMapTable<NSWindow, NSKeyValueObservation>.weakToStrongObjects()
    private static var guarding = false

    /// 没存过盘的新画板的名字：“图纸 1”“图纸 2”…，取没在用的最小正整数
    nonisolated static func freeName(_ used: [String]) -> String {
        let set = Set(used)
        var n = 1
        while set.contains("图纸 \(n)") { n += 1 }
        return "图纸 \(n)"
    }

    /// 还没存成文件的画板可以改名
    static func canRename(_ window: NSWindow?) -> Bool {
        guard let window, let d = document(of: window) else { return false }
        return d.fileURL == nil
    }

    /// 弹出小窗口改没存过盘的画板的名字；已经存成文件的不弹，在状态栏提示
    static func askName(_ window: NSWindow?) {
        guard let window, let d = document(of: window) else { return }
        guard d.fileURL == nil else {
            notify(window, "已经存成文件，在访达里或用“文件 → 重新命名”改名")
            return
        }
        let alert = NSAlert()
        alert.messageText = "给画板改名"
        alert.informativeText = "存盘时会用它作为默认文件名。"
        alert.addButton(withTitle: "确定")
        alert.addButton(withTitle: "取消")
        let field = NSTextField(frame: NSRect(x: 0, y: 0, width: 260, height: 24))
        field.stringValue = d.displayName ?? window.title
        field.placeholderString = "输入画板名字"
        field.lineBreakMode = .byTruncatingTail
        alert.accessoryView = field
        alert.window.initialFirstResponder = field
        alert.beginSheetModal(for: window) { response in
            guard response == .alertFirstButtonReturn else { return }
            let title = field.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !title.isEmpty else { return }
            MainActor.assumeIsolated {
                name(d, title)
                OpenBoards.shared.refresh()
            }
        }
        alert.window.makeFirstResponder(field)
        field.selectText(nil)
    }

    /// 画布进窗口时调用（这时窗口还没显示出来，系统显示它时会并进现有窗口）
    static func adopt(_ window: NSWindow?) {
        guard let window, window.tabbingMode != .preferred else { return }
        window.tabbingMode = .preferred
        // 二维、三维画板可以并在一起
        window.tabbingIdentifier = "GeoSketch.board"
        watchTitle(window)
        if !nameIfNeeded(window) {
            // SwiftUI 有时在视图进窗口后才把文稿挂上：下一轮主线程再补一次
            DispatchQueue.main.async { [weak window] in if let window { _ = nameIfNeeded(window) } }
        }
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

    /// 还没存过盘的画板先用指定名字（题目导入、手动改名），存盘时也用它作文件名
    static func name(_ d: NSDocument, _ title: String) {
        guard d.fileURL == nil else { return }
        handled.add(d)
        named.setObject(title as NSString, forKey: d)
        if let w = window(of: d) { watchTitle(w) }
        applyName(d, title)
    }

    // MARK: 起名和标题保持

    private static func document(of window: NSWindow) -> NSDocument? {
        if let d = window.windowController?.document as? NSDocument { return d }
        return NSDocumentController.shared.document(for: window)
    }

    /// 首次进窗口时给没存过盘、还没起过名的画板分配“图纸 N”
    @discardableResult
    private static func nameIfNeeded(_ window: NSWindow) -> Bool {
        guard let d = document(of: window) else { return false }
        guard !handled.contains(d) else { return true }
        handled.add(d)
        guard d.fileURL == nil, isUntitled(d) else { return true }
        let title = freeName(usedNames(excluding: d))
        named.setObject(title as NSString, forKey: d)
        applyName(d, title)
        return true
    }

    private static func applyName(_ d: NSDocument, _ title: String) {
        guarding = true
        defer { guarding = false }
        d.displayName = title
        d.windowControllers.forEach { $0.synchronizeWindowTitleWithDocumentName() }
        for w in d.windowControllers.compactMap(\.window) where w.title != title { w.title = title }
    }

    private static func watchTitle(_ window: NSWindow) {
        guard titleObservers.object(forKey: window) == nil else { return }
        let obs = window.observe(\.title, options: [.new]) { w, _ in
            if Thread.isMainThread {
                MainActor.assumeIsolated { syncTitle(w) }
            } else {
                DispatchQueue.main.async { [weak w] in if let w { syncTitle(w) } }
            }
        }
        titleObservers.setObject(obs, forKey: window)
    }

    private static func syncTitle(_ window: NSWindow) {
        guard !guarding, let d = document(of: window) else { return }
        if d.fileURL != nil {
            // 存成文件后由系统跟着文件名走，不再干涉
            named.removeObject(forKey: d)
            return
        }
        if let expected = named.object(forKey: d) as String? {
            let title = window.title
            // SwiftUI 的 DocumentGroup 有时会把标题刷回“未命名”：补回去
            if title != expected, isDefaultName(title, draft: d.defaultDraftName()) || d.displayName == expected {
                applyName(d, expected)
            } else if let cur = d.displayName, !cur.isEmpty, cur != expected, !isDefaultName(cur, draft: d.defaultDraftName()) {
                named.setObject(cur as NSString, forKey: d)
            }
        } else if !handled.contains(d) {
            _ = nameIfNeeded(window)
        }
    }

    private static func usedNames(excluding d: NSDocument) -> [String] {
        var names: [String] = []
        for doc in NSDocumentController.shared.documents where doc !== d {
            if let n = doc.displayName, !n.isEmpty { names.append(n) }
            if let url = doc.fileURL {
                let stem = url.deletingPathExtension().lastPathComponent
                if !stem.isEmpty { names.append(stem) }
            }
            if let t = window(of: doc)?.title, !t.isEmpty { names.append(t) }
        }
        return names
    }

    private static func isUntitled(_ d: NSDocument) -> Bool {
        guard d.fileURL == nil else { return false }
        return isDefaultName(d.displayName ?? "", draft: d.defaultDraftName())
    }

    private static func isDefaultName(_ name: String, draft: String) -> Bool {
        if name.isEmpty { return true }
        for base in [draft, "未命名", "Untitled"] where !base.isEmpty {
            if name == base { return true }
            if name.hasPrefix(base + " "), Int(name.dropFirst(base.count + 1)) != nil { return true }
        }
        return false
    }

    private static func notify(_ window: NSWindow, _ message: String) {
        func walk(_ v: NSView) -> Bool {
            if let c = v as? CanvasNSView { c.editor.status.message = message; return true }
            if let s = v as? SpaceCanvasNSView { s.editor.status.message = message; return true }
            return v.subviews.contains(where: walk)
        }
        if let root = window.contentView { _ = walk(root) }
    }
}
