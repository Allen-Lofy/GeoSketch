import AppKit
import SwiftUI
import GeoKernel

/// 现在开着的二维画板：三维画板里“放进二维画板”要列出它们
@MainActor
final class OpenBoards: ObservableObject {
    static let shared = OpenBoards()
    struct Board: Identifiable, Equatable { let id: ObjectIdentifier, title: String }
    @Published private(set) var list: [Board] = []
    private let views = NSHashTable<CanvasNSView>.weakObjects()

    private init() {
        // 切换窗口时重列一次：改了名字、开关了窗口，点菜单前都会先切到三维画板
        for n in [NSWindow.didBecomeKeyNotification, NSWindow.willCloseNotification] {
            NotificationCenter.default.addObserver(forName: n, object: nil, queue: .main) { _ in
                DispatchQueue.main.async { OpenBoards.shared.refresh() }
            }
        }
    }

    func register(_ view: CanvasNSView) {
        views.add(view)
        refresh()
    }

    /// 窗口关掉以后，SwiftUI 可能还留着画布，所以以文稿的窗口为准
    private var open: [(view: CanvasNSView, title: String)] {
        NSDocumentController.shared.documents.flatMap { d in
            d.windowControllers.compactMap(\.window).compactMap { w in
                views.allObjects.first { $0.window === w }.map { ($0, d.displayName ?? w.title) }
            }
        }
    }

    /// 开着的二维画板和它们的文稿
    var editors: [(editor: EditorModel, document: NSDocument)] {
        NSDocumentController.shared.documents.flatMap { d in
            d.windowControllers.compactMap(\.window).compactMap { w in views.allObjects.first { $0.window === w }.map { ($0.editor, d) } }
        }
    }

    func refresh() {
        let now = open.map { Board(id: ObjectIdentifier($0.view), title: $0.title) }
        if now != list { list = now }
    }

    /// 把场景放进这个画板，并切到它的窗口
    func put(_ scene: SpaceEditorModel, into board: Board) {
        guard let v = open.first(where: { ObjectIdentifier($0.view) == board.id })?.view else {
            scene.status.message = "这个画板已经关掉了"
            return refresh()
        }
        guard SpaceFigure.put(scene, into: v.editor) else { return }
        v.window?.makeKeyAndOrderFront(nil)
        v.editor.focusCanvas()
    }
}

/// 三维画板“导出”菜单里的“放进二维画板”：没有开着的二维画板时直接新建一张
struct PutOnBoardMenu: View {
    @ObservedObject var editor: SpaceEditorModel
    @ObservedObject private var boards = OpenBoards.shared
    @Environment(\.newDocument) private var newDocument

    var body: some View {
        if boards.list.isEmpty {
            Button("放进新的二维画板") { create() }
        } else {
            Menu("放进二维画板") {
                Button("新的画板") { create() }
                Divider()
                ForEach(boards.list) { b in Button(b.title) { boards.put(editor, into: b) } }
            }
        }
    }

    private func create() {
        guard let s = SpaceFigure.flatSketch(editor) else { return }
        BoardTabs.openFilled { newDocument { SketchDocument(sketch: s) } }
    }
}
