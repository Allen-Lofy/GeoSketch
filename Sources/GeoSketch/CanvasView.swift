import AppKit
import SwiftUI
import Combine
import GeoKernel

/// 画布：负责事件转发和绘制，交互逻辑都在 EditorModel 里
final class CanvasNSView: NSView, NSMenuItemValidation {
    func validateMenuItem(_ item: NSMenuItem) -> Bool {
        switch item.action {
        case #selector(cut(_:)), #selector(delete(_:)): return !editor.selection.isEmpty
        case #selector(copy(_:)), #selector(selectAll(_:)): return !editor.sketch.objects.isEmpty
        case #selector(paste(_:)): return Clipboard.canPaste()
        default: return true
        }
    }

    let editor: EditorModel
    private var cancellables = Set<AnyCancellable>()
    private var trackingArea: NSTrackingArea?
    private var spaceDown = false

    init(editor: EditorModel) {
        self.editor = editor
        super.init(frame: .zero)
        wantsLayer = true
        clipsToBounds = true   // 超出画布的图形不要画到工具栏上
        ShortcutMonitor.register(self)
        registerForDraggedTypes([Clipboard.objectsType, Clipboard.officeType, .fileURL, .png, .tiff])
        editor.focusCanvas = { [weak self] in
            DispatchQueue.main.async { self?.window?.makeFirstResponder(self) }
        }
        editor.stopZooming = { [weak self] in self?.zoomLeft = 0; self?.zoomTimer?.invalidate(); self?.zoomTimer = nil }
        editor.objectWillChange
            .sink { [weak self] _ in self?.needsDisplay = true }
            .store(in: &cancellables)
        editor.settings.$value.map(\.latexMacros).removeDuplicates()
            .sink { [weak self] _ in self?.needsDisplay = true }
            .store(in: &cancellables)
        editor.canvasChanged
            .sink { [weak self] _ in self?.needsDisplay = true }
            .store(in: &cancellables)
        // 动画跟着屏幕刷新走（ProMotion 屏幕上也是每帧一步，不会时快时慢）
        editor.animationClock = { [weak self] on in self?.setAnimationClock(on) }
    }

    required init?(coder: NSCoder) { fatalError() }

    private var link: CADisplayLink?
    private func setAnimationClock(_ on: Bool) {
        if on, link == nil {
            let l = displayLink(target: self, selector: #selector(animationFrame(_:)))
            l.add(to: .main, forMode: .common)
            link = l
        } else if !on {
            link?.invalidate()
            link = nil
        }
    }
    @objc private func animationFrame(_ l: CADisplayLink) { editor.animationFrame() }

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
        let d = editor.display
        var r = SketchRenderer(sketch: d.sketch, geometry: d.geometry, viewport: editor.viewport,
                               selection: editor.shownHighlight(preview: d.preview), hover: editor.hover,
                               showHidden: editor.showHidden, showInk: editor.showInk,
                               pressedButton: editor.pressedButton, activeButtons: editor.activeButtons,
                               layout: d.preview == nil ? editor.labelLayout : nil)
        r.raster = true
        let scale = window?.backingScaleFactor ?? 2
        let t0 = CACurrentMediaTime()
        // 整个画一遍本来就很快（< 4 ms）时不用缓存：贴一张整屏的图也要 1 ms 左右
        if editor.changingContinuously, still.fullDrawTime > 0.004,
           let image = still.image(for: r, background: editor.sketch.background, size: bounds.size, scale: scale) {
            // 拖动、动画时：不变的对象用缓存的图，只重画变化的对象和全部标注
            ctx.interpolationQuality = .none
            ctx.draw(image, in: bounds)
            r.shapes = still.moving
        } else {
            still.reset(r)
            ctx.setFillColor(editor.sketch.background.cgColor)
            ctx.fill(bounds)
        }
        let full = r.shapes == nil
        r.draw(in: ctx)
        editor.drawOverlay(in: ctx)
        if full { still.fullDrawTime = CACurrentMediaTime() - t0 }
    }

    private let still = StillLayer()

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
        editor.modifiers = e.modifierFlags
        // ⌃ 单击等于右键；作图工具里 ⌃ 用来智能吸附，不弹菜单
        if e.modifierFlags.contains(.control), editor.tool == .select, editor.rotating == nil {
            showMenu(e)
            return
        }
        editor.mouseDown(at: point(e), clickCount: e.clickCount, shift: e.modifierFlags.contains(.shift),
                         command: e.modifierFlags.contains(.command), panning: spaceDown)
        updateCursor()
    }
    override func mouseDragged(with e: NSEvent) { editor.modifiers = e.modifierFlags; editor.mouseDragged(to: point(e)) }
    override func mouseUp(with e: NSEvent) { editor.mouseUp(at: point(e)); updateCursor() }

    /// 右键按下的位置；拖动了就是平移，没动就是单击
    private var rightPress: CGPoint?

    override func rightMouseDown(with e: NSEvent) {
        window?.makeFirstResponder(self)
        rightPress = point(e)
        startPan(e)
    }
    private func startPan(_ e: NSEvent) {
        editor.mouseDown(at: point(e), clickCount: 1, shift: false, panning: true)
        NSCursor.closedHand.set()
    }
    override func rightMouseDragged(with e: NSEvent) {
        if let p = rightPress, p.distance(to: point(e)) < 4 { return }
        rightPress = nil
        editor.mouseDragged(to: point(e))
    }
    override func rightMouseUp(with e: NSEvent) {
        editor.mouseUp(at: point(e))
        let clicked = rightPress != nil
        rightPress = nil
        guard clicked else { updateCursor(); return }
        if editor.rotating != nil { editor.cancelDragRotation() } else if !editor.stepBack() { showMenu(e) }
        updateCursor()
    }
    private func showMenu(_ e: NSEvent) {
        let menu = NSMenu(entries: editor.contextMenu(at: point(e)))
        NSMenu.popUpContextMenu(menu, with: e, for: self)
    }
    override func otherMouseDown(with e: NSEvent) { startPan(e) }
    override func otherMouseDragged(with e: NSEvent) { editor.mouseDragged(to: point(e)) }
    override func otherMouseUp(with e: NSEvent) { editor.mouseUp(at: point(e)); updateCursor() }

    override func mouseMoved(with e: NSEvent) {
        // 窗口会把所有鼠标移动都发给有焦点的视图，鼠标在侧栏上时也会发来：不理会，
        // 否则按画布外的坐标重新判断悬停，会把侧栏里指着的父子对象的高亮冲掉，来回闪
        guard bounds.contains(point(e)) else { return }
        editor.modifiers = e.modifierFlags
        editor.mouseMoved(to: point(e))
        updateCursor()
    }
    override func mouseExited(with e: NSEvent) { editor.mouseMoved(to: nil) }
    override func cursorUpdate(with event: NSEvent) { updateCursor() }

    /// CSS 的光标名 → 系统光标
    private static func cursor(_ name: String) -> NSCursor {
        if #available(macOS 15, *) {
            switch name {
            case "ew-resize": return .frameResize(position: .right, directions: .all)
            case "ns-resize": return .frameResize(position: .top, directions: .all)
            case "nesw-resize": return .frameResize(position: .topRight, directions: .all)
            case "nwse-resize": return .frameResize(position: .topLeft, directions: .all)
            default: break
            }
        }
        switch name {
        case "ew-resize": return .resizeLeftRight
        case "ns-resize": return .resizeUpDown
        case "nesw-resize", "nwse-resize": return .crosshair
        case "move", "grab": return .openHand
        default: return .arrow
        }
    }

    private func updateCursor() {
        if spaceDown { NSCursor.openHand.set(); return }
        if editor.freeTransform != nil { Self.cursor(editor.freeTransformCursor(at: editor.mouseScreen)).set(); return }
        switch editor.tool {
        case .select:
            if let h = editor.hover, let obj = editor.sketch[h], obj.kind == .button || (obj.kind != .axes && !obj.locked) {
                NSCursor.pointingHand.set()
            } else if editor.overAxisText {
                NSCursor.openHand.set()
            } else {
                NSCursor.arrow.set()
            }
        case .text: NSCursor.iBeam.set()
        default: NSCursor.crosshair.set()
        }
    }

    override func scrollWheel(with e: NSEvent) {
        // ⌘ 或 ⌥（和 Photoshop 一样）加滚动：缩放
        let zoomKey = !e.modifierFlags.intersection([.command, .option]).isEmpty
        if e.hasPreciseScrollingDeltas && !zoomKey {
            // 触控板双指：平移
            editor.pan(byScreen: CGSize(width: e.scrollingDeltaX, height: -e.scrollingDeltaY))
        } else if e.hasPreciseScrollingDeltas {
            // 触控板本身就是连续的
            editor.zoom(by: exp(e.scrollingDeltaY * 0.01), around: point(e))
        } else {
            // 鼠标滚轮一格一格的：分几帧走完，看起来是连续的
            smoothZoom(e.scrollingDeltaY * 0.08, around: point(e))
        }
    }

    /// 还没走完的缩放（对数），和缩放的中心
    private var zoomLeft = 0.0
    private var zoomAnchor = CGPoint.zero
    private var zoomTimer: Timer?

    private func smoothZoom(_ amount: Double, around p: CGPoint) {
        zoomLeft += amount
        zoomAnchor = p
        guard zoomTimer == nil else { return }
        let t = Timer(timeInterval: 1.0 / 120, repeats: true) { [weak self] t in
            MainActor.assumeIsolated {
                guard let self else { t.invalidate(); return }
                // 每帧走剩下的三成，最后一点一次走完
                let step = abs(self.zoomLeft) < 0.002 ? self.zoomLeft : self.zoomLeft * 0.3
                self.zoomLeft -= step
                self.editor.zoom(by: exp(step), around: self.zoomAnchor)
                if self.zoomLeft == 0 { t.invalidate(); self.zoomTimer = nil }
            }
        }
        RunLoop.main.add(t, forMode: .common)
        zoomTimer = t
    }

    override func magnify(with e: NSEvent) {
        editor.zoom(by: 1 + e.magnification, around: point(e))
    }

    // MARK: 键盘

    override func keyDown(with e: NSEvent) {
        let mods = e.modifierFlags.intersection([.command, .option, .control])
        switch e.keyCode {
        case 36, 76: // return / keypad enter
            if editor.freeTransform != nil { editor.finishFreeTransform(); return }
            if editor.confirmIterationSources() { return }
            break
        case 51, 117: // delete / forward delete
            editor.deleteSelection(); return
        case 53: // esc
            if editor.freeTransform != nil { editor.cancelFreeTransform() }
            else if editor.rotating != nil { editor.cancelDragRotation() }
            else if !editor.pending.isEmpty || editor.iterationDraft != nil { editor.cancelSession() }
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
        // 工具等快捷键由 ShortcutMonitor 在这之前处理
        super.keyDown(with: e)
    }

    override func flagsChanged(with e: NSEvent) {
        editor.modifiers = e.modifierFlags
        super.flagsChanged(with: e)
    }

    override func keyUp(with e: NSEvent) {
        if e.keyCode == 49 { spaceDown = false; updateCursor(); return }
        super.keyUp(with: e)
    }

    @objc func copy(_ sender: Any?) { FieldCommit.flush(); Clipboard.copy(editor) }
    @objc func cut(_ sender: Any?) { FieldCommit.flush(); Clipboard.cut(editor) }
    @objc func paste(_ sender: Any?) { FieldCommit.flush(); Clipboard.paste(editor) }

    // MARK: 拖放

    override func draggingEntered(_ s: NSDraggingInfo) -> NSDragOperation { Clipboard.canPaste(s.draggingPasteboard) ? .copy : [] }
    override func performDragOperation(_ s: NSDraggingInfo) -> Bool {
        Clipboard.paste(editor, from: s.draggingPasteboard, at: editor.viewport.toWorld(convert(s.draggingLocation, from: nil)))
    }

    @objc override func selectAll(_ sender: Any?) { editor.selectAll() }
    @objc func delete(_ sender: Any?) { editor.deleteSelection() }
}

struct CanvasRepresentable: NSViewRepresentable {
    let editor: EditorModel

    func makeNSView(context: Context) -> CanvasNSView { CanvasNSView(editor: editor) }
    func updateNSView(_ v: CanvasNSView, context: Context) { v.needsDisplay = true }
}

/// 拖动、动画时不变的那部分画面。每一帧和上一帧比较，图形或样式变了的对象记为“在动”（只增不减）；
/// 其余对象的图形画进一张缓存的图，每帧直接贴上去，再在上面画在动的对象、全部标注（标注会互相避让，一直重画）。
/// 画面平移缩放、选择或悬停变了、又有对象开始动时重画缓存。在动的对象这时总在不动的对象上面，松手后恢复原来的层次
@MainActor
final class StillLayer {
    private struct Key: Equatable {
        var view: ViewState, size: CGSize, scale: CGFloat, background: RGBA
        var selection: Set<UUID>, hover: UUID?, showHidden: Bool, showInk: Bool
        var pressedButton: UUID?, activeButtons: Set<UUID>
    }
    private var key: Key?
    private var cached: CGImage?
    private var last: [UUID: (GeoObject, Geometry?)] = [:]
    private(set) var moving: Set<UUID> = []
    /// 上一次完整画一帧用的时间（秒）
    var fullDrawTime: Double = 0

    /// 完整地画了一帧（没有在拖动）：记下这一帧，丢掉缓存
    func reset(_ r: SketchRenderer) {
        cached = nil; key = nil; moving = []
        last = snapshot(r)
    }

    func image(for r: SketchRenderer, background: RGBA, size: CGSize, scale: CGFloat) -> CGImage? {
        guard r.opacity.isEmpty, size.width >= 1, size.height >= 1 else { return nil }
        let now = snapshot(r)
        var grew = false
        for (id, v) in now where !moving.contains(id) {
            if let old = last[id], old.0 == v.0, old.1 == v.1 { continue }
            moving.insert(id); grew = true
        }
        for id in last.keys where now[id] == nil && !moving.contains(id) { moving.insert(id); grew = true }
        last = now
        // 几乎全都在动（拖整个图形）就不用缓存了
        if moving.count * 4 > max(now.count, 1) * 3 { cached = nil; return nil }
        let k = Key(view: r.sketch.view, size: size, scale: scale, background: background, selection: r.selection, hover: r.hover, showHidden: r.showHidden, showInk: r.showInk, pressedButton: r.pressedButton, activeButtons: r.activeButtons)
        if let cached, !grew, k == key { return cached }
        let w = Int((size.width * scale).rounded()), h = Int((size.height * scale).rounded())
        guard let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0,
                                  space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue)
        else { return nil }
        ctx.scaleBy(x: scale, y: scale)
        ctx.setFillColor(background.cgColor)
        ctx.fill(CGRect(origin: .zero, size: size))
        var still = r
        still.shapes = Set(now.keys).subtracting(moving)
        still.labels = false
        still.draw(in: ctx)
        cached = ctx.makeImage()
        key = k
        return cached
    }

    private func snapshot(_ r: SketchRenderer) -> [UUID: (GeoObject, Geometry?)] {
        var out: [UUID: (GeoObject, Geometry?)] = [:]
        out.reserveCapacity(r.sketch.objects.count)
        for o in r.sketch.objects { out[o.id] = (o, r.geometry[o.id]) }
        return out
    }
}
