import SwiftUI
import AppKit

final class AppDelegate: NSObject, NSApplicationDelegate {
    func applicationWillFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.regular)
    }
    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.activate(ignoringOtherApps: true)
        ShortcutMonitor.install()
        PreferencesSync.install()
    }
}

@main
struct GeoSketchApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) var appDelegate

    init() {
        // 发布版的 SwiftMath 字体在 Contents/Resources 里，先加载好（见 SwiftMathResources）
        SwiftMathResources.preload()
        // 开发用：--tikz-compare 时只做比对输出然后退出（见 CompareTool）
        HelperTool.runIfRequested()
        CompareTool.runIfRequested()
        VideoTool.runIfRequested()
        #if FILM
        FilmTool.runIfRequested()
        #endif
    }

    var body: some Scene {
        DocumentGroup(newDocument: { SketchDocument.fresh() }) { file in
            ContentView(document: file.document)
        }
        .defaultSize(width: 1240, height: 800)
        .commands { EditorCommands() }
    }
}
