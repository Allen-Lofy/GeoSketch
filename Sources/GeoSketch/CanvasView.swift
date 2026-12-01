import AppKit
import SwiftUI
import Combine
import GeoKernel

/// 画布：负责事件转发和绘制，交互逻辑都在 EditorModel 里
final class CanvasNSView: NSView {
    let editor: EditorModel
    private var cancellables = Set<AnyCancellable>()
    private var trackingArea: NSTrackingArea?
    private var spaceDown = false

    init(editor: EditorModel) {
        self.editor = editor
        super.init(frame: .zero)
        wantsLayer = true
        editor.objectWillChange
            .sink { [weak self] _ in self?.needsDisplay = true }
            .store(in: &cancellables)
    }

    required init?(coder: NSCoder) { fatalError() }

    override var isFlipped: Bool { false }
    override var acceptsFirstResponder: Bool { true }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            self.window?.makeFirstResponder(self)
        }
    }

    override func setFrameSize(_ newSize: NSSize) {
        super.setFrameSize(newSize)
        editor.viewSize = newSize
    }

    override func draw(_ dirtyRect: NSRect) {
        guard let ctx = NSGraphicsContext.current?.cgContext else { return }
        editor.viewSize = bounds.size
        ctx.setFillColor(.white)
        ctx.fill(bounds)
        let d = editor.display
        let r = SketchRenderer(sketch: d.sketch, geometry: d.geometry, viewport: editor.viewport,
                               selection: d.preview.map { editor.highlighted.union([$0]) } ?? editor.highlighted, hover: editor.hover,
                               showHidden: editor.showHidden)
        r.draw(in: ctx)
        editor.drawOverlay(in: ctx)
    }

    // MARK: 鼠标

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let t = trackingArea { removeTrackingArea(t) }
        let t = NSTrackingArea(rect: .zero, options: [.mouseMoved, .mouseEnteredAndExited, .activeInKeyWindow, .inVisibleRect, .cursorUpdate],
                               owner: self, userInfo: nil)
        addTrackingArea(t)
        trackingArea = t
    }

    private func point(_ e: NSEvent) -> CGPoint { convert(e.locationInWindow, from: nil) }

    override func mouseDown(with e: NSEvent) {
        window?.makeFirstResponder(self)
        editor.mouseDown(at: point(e), clickCount: e.clickCount, shift: e.modifierFlags.contains(.shift), panning: spaceDown)
        updateCursor()
    }
    override func mouseDragged(with e: NSEvent) { editor.mouseDragged(to: point(e)) }
    override func mouseUp(with e: NSEvent) { editor.mouseUp(at: point(e)); updateCursor() }

    override func rightMouseDown(with e: NSEvent) {
        editor.mouseDown(at: point(e), clickCount: 1, shift: false, panning: true)
        NSCursor.closedHand.set()
    }
    override func rightMouseDragged(with e: NSEvent) { editor.mouseDragged(to: point(e)) }
    override func rightMouseUp(with e: NSEvent) { editor.mouseUp(at: point(e)); updateCursor() }
    override func otherMouseDown(with e: NSEvent) { rightMouseDown(with: e) }
    override func otherMouseDragged(with e: NSEvent) { rightMouseDragged(with: e) }
    override func otherMouseUp(with e: NSEvent) { rightMouseUp(with: e) }

    override func mouseMoved(with e: NSEvent) {
        editor.mouseMoved(to: point(e))
        updateCursor()
    }
    override func mouseExited(with e: NSEvent) { editor.mouseMoved(to: nil) }
    override func cursorUpdate(with event: NSEvent) { updateCursor() }

    private func updateCursor() {
        if spaceDown { NSCursor.openHand.set(); return }
        switch editor.tool {
        case .select:
            if let h = editor.hover, let obj = editor.sketch[h], obj.kind != .axes, !obj.locked {
                NSCursor.pointingHand.set()
            } else {
                NSCursor.arrow.set()
            }
        case .text: NSCursor.iBeam.set()
        default: NSCursor.crosshair.set()
        }
    }

    override func scrollWheel(with e: NSEvent) {
        if e.hasPreciseScrollingDeltas && !e.modifierFlags.contains(.command) {
            // 触控板双指：平移
            editor.pan(byScreen: CGSize(width: e.scrollingDeltaX, height: -e.scrollingDeltaY))
        } else {
            // 鼠标滚轮或 ⌘+滚动：缩放
            let dy = e.hasPreciseScrollingDeltas ? e.scrollingDeltaY : e.scrollingDeltaY * 8
            editor.zoom(by: exp(dy * 0.01), around: point(e))
        }
    }

    override func magnify(with e: NSEvent) {
        editor.zoom(by: 1 + e.magnification, around: point(e))
    }

    // MARK: 键盘

    override func keyDown(with e: NSEvent) {
        let mods = e.modifierFlags.intersection([.command, .option, .control])
        switch e.keyCode {
        case 51, 117: // delete / forward delete
            editor.deleteSelection(); return
        case 53: // esc
            if !editor.pending.isEmpty { editor.cancelSession() }
            else if editor.tool != .select { editor.tool = .select }
            else { editor.selection = [] }
            return
        case 49: // space
            if !e.isARepeat { spaceDown = true; updateCursor() }
            return
        case 123, 124, 125, 126: // 方向键微调
            guard mods.isEmpty else { break }
            let s: CGFloat = e.modifierFlags.contains(.shift) ? 10 : 1
            let d: CGSize = [123: CGSize(width: -s, height: 0), 124: CGSize(width: s, height: 0),
                             125: CGSize(width: 0, height: -s), 126: CGSize(width: 0, height: s)][e.keyCode]!
            editor.nudge(by: d)
            return
        default:
            break
        }
        if mods.isEmpty, let ch = e.charactersIgnoringModifiers?.lowercased().first,
           let tool = Tool.allCases.first(where: { $0.shortcut == ch }) {
            editor.tool = tool
            updateCursor()
            return
        }
        super.keyDown(with: e)
    }

    override func keyUp(with e: NSEvent) {
        if e.keyCode == 49 { spaceDown = false; updateCursor(); return }
        super.keyUp(with: e)
    }

    @objc override func selectAll(_ sender: Any?) { editor.selectAll() }
    @objc func delete(_ sender: Any?) { editor.deleteSelection() }
}

struct CanvasRepresentable: NSViewRepresentable {
    let editor: EditorModel

    func makeNSView(context: Context) -> CanvasNSView { CanvasNSView(editor: editor) }
    func updateNSView(_ v: CanvasNSView, context: Context) { v.needsDisplay = true }
}
