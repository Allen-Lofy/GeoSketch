import AppKit
import SwiftUI
import Combine
import GeoKernel

/// 三维画板 → 二维画板：场景改了，放在开着的二维画板里的同一个场景跟着变
@MainActor
final class SceneLinks {
    static let shared = SceneLinks()
    private let sources = NSHashTable<SpaceCanvasNSView>.weakObjects()
    private var subscriptions: [ObjectIdentifier: AnyCancellable] = [:]
    /// 上次送出去的内容：只是转动、缩放、切换场景时不用再送
    private var sent: [ObjectIdentifier: [SpaceScene]] = [:]

    func register(_ view: SpaceCanvasNSView) {
        guard !sources.contains(view) else { return }
        sources.add(view)
        let key = ObjectIdentifier(view), editor = view.editor
        subscriptions[key] = editor.document.objectWillChange
            .throttle(for: .milliseconds(50), scheduler: RunLoop.main, latest: true)
            .sink { [weak self, weak editor, weak view] _ in
                MainActor.assumeIsolated {
                    guard let self, let editor, view?.window != nil else { self?.forget(key); return }
                    self.send(editor, key)
                }
            }
        send(editor, key)
    }
    private func forget(_ key: ObjectIdentifier) { subscriptions[key] = nil; sent[key] = nil }

    private func send(_ editor: SpaceEditorModel, _ key: ObjectIdentifier) {
        let scenes = editor.board.scenes
        guard scenes != sent[key] else { return }
        sent[key] = scenes
        let flats = OpenBoards.shared.editors
        guard !flats.isEmpty else { return }
        let ready = scenes.map { SpaceFigure.portable($0, size: editor.viewSize) }
        for (flat, document) in flats where flat.follow(ready) { document.updateChangeCount(.changeDone) }
    }

    /// 二维画板刚打开、撤销以后：和开着的三维画板对一遍
    func refresh(_ flat: EditorModel) {
        guard flat.hasFollowing else { return }
        for v in open { _ = flat.follow(v.editor.board.scenes.map { SpaceFigure.portable($0, size: v.editor.viewSize) }) }
    }

    private var open: [SpaceCanvasNSView] {
        let windows = Set(NSDocumentController.shared.documents.flatMap { $0.windowControllers.compactMap(\.window) }.map(ObjectIdentifier.init))
        return sources.allObjects.filter { v in v.window.map { windows.contains(ObjectIdentifier($0)) } ?? false }
    }

    /// 这个场景所在的三维画板开着就切过去
    func reveal(_ scene: UUID) -> Bool {
        guard let v = open.first(where: { $0.editor.board.scenes.contains { $0.id == scene } }),
              let i = v.editor.board.scenes.firstIndex(where: { $0.id == scene }) else { return false }
        v.editor.selectScene(i)
        v.window?.makeKeyAndOrderFront(nil)
        return true
    }
}
