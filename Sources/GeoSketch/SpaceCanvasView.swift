import AppKit
import SwiftUI
import Combine
import GeoKernel

/// 三维画板的画布：事件转给 SpaceEditorModel，绘制用 SpaceRenderer
final class SpaceCanvasNSView: NSView, NSMenuItemValidation {
    let editor: SpaceEditorModel
    private var cancellables = Set<AnyCancellable>()
    private var trackingArea: NSTrackingArea?
    private var spaceDown = false

    init(editor: SpaceEditorModel) {
        self.editor = editor
        super.init(frame: .zero)
        wantsLayer = true
        clipsToBounds = true
        editor.objectWillChange.sink { [weak self] _ in self?.needsDisplay = true }.store(in: &cancellables)
        editor.canvasChanged.sink { [weak self] _ in self?.needsDisplay = true }.store(in: &cancellables)
    }

    required init?(coder: NSCoder) { fatalError() }

    override var isFlipped: Bool { false }
    override var acceptsFirstResponder: Bool { true }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        BoardTabs.adopt(window)
        DispatchQueue.main.async { [weak self] in
            guard let self, self.window != nil else { return }
            self.window?.makeFirstResponder(self)
            SceneLinks.shared.register(self)
        }
    }

    override func setFrameSize(_ newSize: NSSize) {
        super.setFrameSize(newSize)
        editor.viewSize = newSize
    }

    override func draw(_ dirtyRect: NSRect) {
        guard let ctx = NSGraphicsContext.current?.cgContext else { return }
        editor.viewSize = bounds.size
        ctx.setFillColor(NSColor.white.cgColor)
        ctx.fill(bounds)
        editor.drawCanvas(in: ctx)
    }

    // MARK: 鼠标

    override func updateTrackingAreas() {
        if let t = trackingArea { removeTrackingArea(t) }
        let t = NSTrackingArea(rect: bounds, options: [.mouseMoved, .mouseEnteredAndExited, .activeInKeyWindow, .inVisibleRect], owner: self)
        addTrackingArea(t)
        trackingArea = t
        super.updateTrackingAreas()
    }

    private func point(_ e: NSEvent) -> CGPoint { convert(e.locationInWindow, from: nil) }

    override func mouseDown(with e: NSEvent) {
        window?.makeFirstResponder(self)
        let f = e.modifierFlags
        editor.modifiers = f
        editor.mouseDown(at: point(e), clickCount: e.clickCount, shift: f.contains(.shift), command: f.contains(.command),
                         panning: spaceDown)
        updateCursor()
    }
    override func mouseDragged(with e: NSEvent) {
        editor.modifiers = e.modifierFlags
        editor.mouseDragged(to: point(e), shift: e.modifierFlags.contains(.shift))
        updateCursor()
    }
    override func mouseUp(with e: NSEvent) { editor.mouseUp(at: point(e)); updateCursor() }

    private var rightPress: CGPoint?
    override func rightMouseDown(with e: NSEvent) {
        rightPress = nil
        window?.makeFirstResponder(self)
        // 作图途中右键退回一步；否则右键拖动平移
        if editor.tool != .select, editor.stepBack() { return }
        rightPress = point(e)
        editor.mouseDown(at: point(e), right: true)
    }
    override func rightMouseDragged(with e: NSEvent) {
        let p = point(e)
        if let start = rightPress, hypot(start.x - p.x, start.y - p.y) < 4 { return }
        rightPress = nil
        editor.mouseDragged(to: p)
    }
    override func rightMouseUp(with e: NSEvent) {
        editor.mouseUp(at: point(e))
        guard let p = rightPress else { return }
        rightPress = nil
        NSMenu.popUpContextMenu(NSMenu(entries: editor.contextMenu(at: p)), with: e, for: self)
    }
    override func otherMouseDown(with e: NSEvent) { editor.mouseDown(at: point(e), panning: true) }
    override func otherMouseDragged(with e: NSEvent) { editor.mouseDragged(to: point(e)) }
    override func otherMouseUp(with e: NSEvent) { editor.mouseUp(at: point(e)) }

    override func mouseMoved(with e: NSEvent) {
        // 鼠标在侧栏上时窗口也会发来（见 CanvasNSView.mouseMoved）
        guard bounds.contains(point(e)) else { return }
        editor.modifiers = e.modifierFlags
        editor.mouseMoved(to: point(e))
        updateCursor()
    }
    override func mouseExited(with e: NSEvent) { editor.mouseMoved(to: nil) }

    override func scrollWheel(with e: NSEvent) {
        // 触控板双指滑动：平移；⌘ / ⌥ + 滚轮或鼠标滚轮：缩放（和二维画板一致）
        let p = point(e)
        if e.isSmoothWheel {
            editor.zoom(by: exp(e.scrollingDeltaY * 0.004), around: p)
        } else if e.hasPreciseScrollingDeltas, !e.modifierFlags.contains(.command), !e.modifierFlags.contains(.option) {
            editor.pan(byScreen: CGSize(width: e.scrollingDeltaX, height: -e.scrollingDeltaY))
        } else {
            let dy = e.hasPreciseScrollingDeltas ? e.scrollingDeltaY : e.scrollingDeltaY * 8
            editor.scroll(deltaY: dy, at: p)
        }
    }

    override func magnify(with e: NSEvent) { editor.zoom(by: 1 + e.magnification, around: point(e)) }

    override func rotate(with e: NSEvent) { editor.rotate(dx: Double(-e.rotation) * 2, dy: 0) }

    // MARK: 键盘

    override func keyDown(with e: NSEvent) {
        if e.keyCode == 49 { spaceDown = true; updateCursor(); return }          // 空格：按住拖动平移
        if e.keyCode == 53 {                                                     // Esc：手上没事了才退出“只看画布”
            if BoardPanels.shared.bare, editor.tool == .select, editor.selection.isEmpty, editor.pending.isEmpty { BoardPanels.shared.toggleBare() }
            else { editor.cancelSession() }
            return
        }
        if e.keyCode == 51 || e.keyCode == 117 { editor.deleteSelection(); return }
        if e.modifierFlags.intersection([.command, .control, .option]).isEmpty,
           let ch = e.charactersIgnoringModifiers?.lowercased(),
           let t = SpaceTool.allCases.first(where: { $0.defaultKey == ch }) {
            editor.tool = t
            return
        }
        super.keyDown(with: e)
    }

    override func flagsChanged(with e: NSEvent) {
        editor.modifiers = e.modifierFlags
        editor.refreshSnap()
        super.flagsChanged(with: e)
    }

    override func keyUp(with e: NSEvent) {
        if e.keyCode == 49 { spaceDown = false; updateCursor(); return }
        super.keyUp(with: e)
    }

    private func updateCursor() {
        if spaceDown { NSCursor.openHand.set(); return }
        switch editor.drag {
        case .rotate?: NSCursor.closedHand.set()
        case .pan?: NSCursor.closedHand.set()
        default:
            if editor.tool == .select, editor.hover != nil { NSCursor.pointingHand.set() } else { NSCursor.arrow.set() }
        }
    }

    // MARK: 菜单：拷贝、粘贴、删除、全选

    func validateMenuItem(_ item: NSMenuItem) -> Bool {
        switch item.action {
        case #selector(cut(_:)), #selector(delete(_:)): return !editor.selection.isEmpty
        case #selector(copy(_:)): return SpaceFigure.hasContent(editor.scene)
        case #selector(paste(_:)):
            return NSPasteboard.general.availableType(from: [Clipboard.objectsType, .string, .png]) != nil
        default: return true
        }
    }

    /// 选中了对象：拷贝这几个；什么都没选：拷贝整个场景
    @objc func copy(_ sender: Any?) { SpaceFigure.copy(editor) }
    @objc func cut(_ sender: Any?) {
        guard !editor.selection.isEmpty else { return }
        copy(sender)
        editor.deleteSelection()
    }
    @objc func paste(_ sender: Any?) {
        let pb = NSPasteboard.general
        let text = pb.string(forType: Clipboard.objectsType) ?? pb.data(forType: .png).flatMap { Clipboard.Fragment(png: $0)?.text }
            ?? pb.string(forType: .string)
        guard let text else { return }
        if !editor.paste(text), editor.status.message == nil { editor.status.message = "剪贴板里不是三维画板的内容" }
    }
    @objc func delete(_ sender: Any?) { editor.deleteSelection() }
    @objc override func selectAll(_ sender: Any?) {
        editor.selection = Set(editor.scene.objects.map(\.id))
    }
}

struct SpaceCanvasRepresentable: NSViewRepresentable {
    let editor: SpaceEditorModel
    func makeNSView(context: Context) -> SpaceCanvasNSView { SpaceCanvasNSView(editor: editor) }
    func updateNSView(_ v: SpaceCanvasNSView, context: Context) { v.needsDisplay = true }
}
