import SwiftUI
import AppKit
import Combine

final class AppDelegate: NSObject, NSApplicationDelegate {
    func applicationWillFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.regular)
    }
    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.activate(ignoringOtherApps: true)
        ShortcutMonitor.install()
        PreferencesSync.install()
        AppearanceSync.install()
    }
}

/// 设置里的外观：跟随系统，或固定浅色、深色（画布的底色由画板决定，不受影响）
@MainActor
enum AppearanceSync {
    private static var token: AnyCancellable?
    static func install() {
        token = SettingsStore.shared.$value.map(\.appearance).removeDuplicates().sink { a in
            MainActor.assumeIsolated {
                switch a {
                case .system: NSApp.appearance = nil
                case .light: NSApp.appearance = NSAppearance(named: .aqua)
                case .dark: NSApp.appearance = NSAppearance(named: .darkAqua)
                }
            }
        }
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
