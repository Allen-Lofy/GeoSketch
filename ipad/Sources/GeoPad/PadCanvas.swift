import SwiftUI
import UIKit
import Combine
import GeoKernel

/// 画布上的临时状态，给浮在上面的界面用
@MainActor
final class PadState: ObservableObject {
    /// 拇指键：按住，或者连点两下锁定
    @Published var thumbDown = false
    @Published var thumbLocked = false
    var thumb: Bool { thumbDown || thumbLocked }
    /// 正在瞄准的落点（y 向上）；手指按住时显示放大镜
    @Published var aim: CGPoint?
    @Published var loupe = false
    /// 手指正在画布上拖：浮在对象旁边的操作条先收起
    @Published var busy = false
    @Published var showInspector = false
    @Published var inspectorTab = 0
    @Published var showAll = false
    /// 弹出同组工具的那一格
    @Published var flyout: String?
}

/// 原生画布。一根手指作图、拖对象、平移；两根手指缩放平移、轻点撤销，三指轻点重做；长按弹出菜单。
/// 交互逻辑都在共用的 EditorModel 里，这里只把触摸翻译成它认识的按下、拖动、松开
final class PadCanvasView: UIView, UIContextMenuInteractionDelegate {
    let editor: EditorModel
    let state: PadState
    private var cancellables = Set<AnyCancellable>()
    private let still = StillLayer()
    private var link: CADisplayLink?
    private let loupe = LoupeView()
    /// 放大镜下面的小标签：吸到的是什么（重心、中点……）
    private let loupeTag = PaddedLabel()

    init(editor: EditorModel, state: PadState) {
        self.editor = editor
        self.state = state
        super.init(frame: .zero)
        isMultipleTouchEnabled = true
        contentMode = .redraw
        clipsToBounds = true
        isAccessibilityElement = true
        accessibilityLabel = "画布"
        EditorModel.alwaysSmart = true
        addInteraction(UIContextMenuInteraction(delegate: self))
        addGestureRecognizer(UIHoverGestureRecognizer(target: self, action: #selector(hovered(_:))))
        let scroll = UIPanGestureRecognizer(target: self, action: #selector(scrolled(_:)))
        scroll.allowedScrollTypesMask = .all
        scroll.allowedTouchTypes = []
        addGestureRecognizer(scroll)
        loupe.canvas = self
        loupe.isHidden = true
        addSubview(loupe)
        loupeTag.isHidden = true
        addSubview(loupeTag)

        for p in [editor.objectWillChange.map { _ in () }.eraseToAnyPublisher(), editor.canvasChanged.map { _ in () }.eraseToAnyPublisher()] {
            p.sink { [weak self] in self?.refresh() }.store(in: &cancellables)
        }
        editor.settings.$value.removeDuplicates().sink { [weak self] _ in self?.refresh() }.store(in: &cancellables)
        state.$thumbDown.combineLatest(state.$thumbLocked).sink { [weak self] d, l in self?.thumbChanged(d || l) }.store(in: &cancellables)
        editor.animationClock = { [weak self] on in self?.setClock(on) }
        editor.focusCanvas = { [weak self] in self?.window?.endEditing(true) }
    }
    required init?(coder: NSCoder) { fatalError() }

    private func refresh() {
        setNeedsDisplay()
        if !loupe.isHidden { loupe.setNeedsDisplay() }
    }
    private func setClock(_ on: Bool) {
        link?.invalidate()
        link = nil
        guard on else { return }
        let l = CADisplayLink(target: self, selector: #selector(frameTick))
        l.preferredFrameRateRange = CAFrameRateRange(minimum: 60, maximum: 120, preferred: 120)
        l.add(to: .main, forMode: .common)
        link = l
    }
    @objc private func frameTick() { editor.animationFrame() }

    override func layoutSubviews() {
        super.layoutSubviews()
        if editor.viewSize != bounds.size, bounds.width > 0 { editor.viewSize = bounds.size; setNeedsDisplay() }
    }

    // MARK: 绘制

    override func draw(_ rect: CGRect) {
        guard let ctx = UIGraphicsGetCurrentContext() else { return }
        ctx.translateBy(x: 0, y: bounds.height)
        ctx.scaleBy(x: 1, y: -1)   // 共用的绘制代码 y 向上
        render(in: ctx, cached: true)
    }

    func render(in ctx: CGContext, cached: Bool) {
        let d = editor.display
        var r = SketchRenderer(sketch: d.sketch, geometry: d.geometry, viewport: editor.viewport,
                               selection: editor.shownHighlight(preview: d.preview), hover: editor.hover,
                               showHidden: editor.showHidden, showInk: editor.showInk,
                               pressedButton: editor.pressedButton, activeButtons: editor.activeButtons,
                               layout: d.preview == nil ? editor.labelLayout : nil)
        r.raster = true
        r.editing = true
        let t0 = CACurrentMediaTime()
        if cached, editor.changingContinuously, still.fullDrawTime > 0.004,
           let image = still.image(for: r, background: editor.sketch.background, size: bounds.size, scale: contentScaleFactor) {
            ctx.interpolationQuality = .none
            ctx.draw(image, in: bounds)
            r.shapes = still.moving
        } else {
            if cached { still.reset(r) }
            ctx.setFillColor(editor.sketch.background.cgColor)
            ctx.fill(bounds)
        }
        let full = r.shapes == nil
        r.draw(in: ctx)
        editor.drawOverlay(in: ctx)
        if full, cached { still.fullDrawTime = CACurrentMediaTime() - t0 }
    }

    // MARK: 触摸

    private enum Mode {
        case idle
        /// 刚按下，还不知道是点还是拖
        case waiting(start: CGPoint)
        /// 作图工具：按着移动来瞄准，松手落点
        case aiming
        /// 交给 EditorModel 处理的拖动
        case dragging
        case panning(last: CGPoint)
        case two
    }
    private var mode = Mode.idle
    private var first: UITouch?
    private var touches: [UITouch] = []
    private var pinch: (center: CGPoint, distance: CGFloat)?
    private var gesture: (start: TimeInterval, moved: CGFloat, fingers: Int) = (0, 0, 0)
    /// 用过 Apple Pencil 以后，手写时手指只负责平移
    private var pencilSeen = false

    private func point(_ t: UITouch) -> CGPoint { let p = t.location(in: self); return CGPoint(x: p.x, y: bounds.height - p.y) }
    private static let slop: CGFloat = 7

    override func touchesBegan(_ new: Set<UITouch>, with event: UIEvent?) {
        window?.endEditing(true)
        state.flyout = nil
        state.showAll = false
        if touches.isEmpty { gesture = (new.map(\.timestamp).min() ?? 0, 0, new.count) }   // 两根手指可能同时落下
        touches += new
        if touches.count == 1, let t = touches.first { begin(t); return }
        switch mode {
        case .dragging: return   // 已经拖着对象了，后来的手指（多半是手掌）不算
        case .aiming: endAim()
        default: break
        }
        mode = .two
        pinch = nil
        gesture = (gesture.start, gesture.moved, max(gesture.fingers, touches.count))
        state.busy = true
    }

    private func begin(_ t: UITouch) {
        first = t
        let p = point(t), pencil = t.type == .pencil
        if pencil { pencilSeen = true }
        EditorModel.reach = pencil ? 1.2 : t.type == .indirectPointer ? 1 : 2
        EditorModel.snapScale = 1
        gesture = (t.timestamp, 0, 1)
        applyThumb()
        if editor.tool == .ink, editor.rotating == nil {
            if pencilSeen, t.type == .direct { mode = .panning(last: p); return }
            press(p, count: 1)
        } else if editor.rotating != nil || editor.tool == .select || editor.tool == .freeTransform {
            mode = .waiting(start: p)
        } else {
            mode = .aiming
            state.aim = p
            editor.mouseMoved(to: p)
            if t.type == .direct {
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.13) { [weak self] in
                    guard let self, case .aiming = self.mode, self.first === t else { return }
                    self.showLoupe(true)
                }
            }
        }
    }

    private func press(_ p: CGPoint, count: Int) {
        mode = .dragging
        state.busy = true
        let multi = state.thumb && editor.tool == .select
        editor.mouseDown(at: p, clickCount: count, shift: multi, panning: false)
    }

    /// 按在能拖的东西上（对象、标注、各种控制点）；不是的话一根手指拖动就是平移画布
    private func grabs(_ p: CGPoint) -> Bool {
        if editor.imageEdit != nil || editor.rotating != nil || editor.freeTransform != nil { return true }
        if let id = editor.hitTest(p) { return editor.sketch[id]?.kind != .axes || editor.axisText(at: p) != nil || editor.axisHandle(at: p) != nil }
        return editor.hitLabel(p) != nil || editor.axisText(at: p) != nil || editor.axisHandle(at: p) != nil || editor.circleHandle(at: p) != nil
            || editor.solidHandle(at: p) != nil || editor.imageCorners().contains { $0.point.distance(to: p) <= 9 * EditorModel.reach }
    }

    override func touchesMoved(_ changed: Set<UITouch>, with event: UIEvent?) {
        if case .two = mode { pinchMoved(); return }
        guard let t = first, changed.contains(t) else { return }
        let p = point(t)
        switch mode {
        case .waiting(let start):
            guard start.distance(to: p) > Self.slop else { return }
            if state.thumb || grabs(start) {
                press(start, count: 1)
                editor.mouseDragged(to: p)
            } else {
                mode = .panning(last: p)
                state.busy = true
            }
        case .aiming:
            state.aim = p
            editor.mouseMoved(to: p)
            if t.type == .direct, !state.loupe, t.timestamp - gesture.start > 0.06 { showLoupe(true) }
            placeLoupe()
        case .dragging:
            // 手写：两帧之间的点也要，线条才顺
            for c in editor.tool == .ink ? event?.coalescedTouches(for: t) ?? [t] : [t] { editor.mouseDragged(to: point(c)) }
        case .panning(let last):
            editor.pan(byScreen: CGSize(width: p.x - last.x, height: p.y - last.y))
            mode = .panning(last: p)
        default: break
        }
    }

    override func touchesEnded(_ ended: Set<UITouch>, with event: UIEvent?) { finish(ended, cancelled: false) }
    override func touchesCancelled(_ ended: Set<UITouch>, with event: UIEvent?) { finish(ended, cancelled: true) }

    private func finish(_ ended: Set<UITouch>, cancelled: Bool) {
        touches.removeAll { ended.contains($0) }
        if case .two = mode {
            pinch = nil
            guard touches.isEmpty else { return }
            mode = .idle
            state.busy = false
            let now = ended.map(\.timestamp).max() ?? 0
            if !cancelled, now - gesture.start < 0.35, gesture.moved < 18 { tapped(fingers: gesture.fingers) }
            return
        }
        guard let t = first, ended.contains(t) else { return }
        let p = point(t)
        first = nil
        let was = mode
        mode = .idle
        switch was {
        case .waiting where !cancelled:
            press(p, count: t.tapCount)
            mode = .idle
            editor.mouseUp(at: p)
        case .aiming:
            endAim()
            if !cancelled {
                editor.mouseDown(at: p, clickCount: 1, shift: false, panning: false)
                editor.mouseUp(at: p)
            }
        case .dragging:
            if cancelled, editor.pictureDrag != nil { editor.pictureDrag = nil; editor.canvasChanged.send() }
            else { editor.mouseUp(at: p) }
        default: break
        }
        if t.type != .indirectPointer {
            editor.mouseMoved(to: nil)
            // 作到一半：预览停在最后点的地方，看得见已经选了哪些
            if !editor.pending.isEmpty { editor.mouseScreen = p }
        }
        state.busy = false
    }

    private func tapped(fingers: Int) {
        guard let u = editor.undoManager else { return }
        let redo = fingers >= 3
        guard redo ? u.canRedo : u.canUndo else { editor.status.message = redo ? "没有可以重做的" : "没有可以撤销的"; return }
        let name = redo ? u.redoActionName : u.undoActionName
        if redo { u.redo() } else { u.undo() }
        editor.status.message = (redo ? "已重做" : "已撤销") + (name.isEmpty ? "" : "：" + name)
    }

    private func pinchMoved() {
        guard touches.count >= 2 else { return }
        let a = point(touches[0]), b = point(touches[1])
        let now = (center: CGPoint(x: (a.x + b.x) / 2, y: (a.y + b.y) / 2), distance: max(20, a.distance(to: b)))
        if let old = pinch {
            gesture.moved += old.center.distance(to: now.center) + abs(old.distance - now.distance)
            // 轻点的小抖动不算缩放
            if gesture.moved > 10 {
                editor.pan(byScreen: CGSize(width: now.center.x - old.center.x, height: now.center.y - old.center.y))
                editor.zoom(by: now.distance / old.distance, around: now.center)
            }
        }
        pinch = now
    }

    // MARK: 拇指键、放大镜

    private func thumbChanged(_ on: Bool) { applyThumb(on) }
    /// 作图时按住拇指键 = 暂停吸附
    private func applyThumb(_ on: Bool? = nil) {
        let on = on ?? state.thumb
        editor.modifiers = on && editor.tool != .select ? [editor.prefs.pauseKey.flag] : []
        if case .aiming = mode, let p = state.aim { editor.mouseMoved(to: p) }
    }

    private func endAim() {
        #if DEBUG
        // 调试截图用：松手后放大镜留着（SIMCTL_CHILD_GEO_KEEP_LOUPE=1 xcrun simctl launch …）
        if ProcessInfo.processInfo.environment["GEO_KEEP_LOUPE"] != nil { state.aim = nil; return }
        #endif
        state.aim = nil
        showLoupe(false)
    }
    private func showLoupe(_ on: Bool) {
        state.loupe = on
        loupe.isHidden = !on
        if !on { loupeTag.isHidden = true }
        // 放大镜里看得清：吸附、点选的范围按放大后算，不再按手指那么宽
        if on {
            EditorModel.reach = 0.9
            EditorModel.snapScale = 0.6
        } else {
            EditorModel.snapScale = 1
        }
        if on, let p = state.aim { editor.mouseMoved(to: p) }
        placeLoupe()
    }
    private func placeLoupe() {
        guard !loupe.isHidden, let a = state.aim else { return }
        let s = LoupeView.side, y = bounds.height - a.y
        // 放在手指上方；太靠上时放到旁边
        var c = CGPoint(x: a.x, y: y - 112)
        if c.y < s / 2 + 8 { c = CGPoint(x: a.x + (a.x > bounds.midX ? -120 : 120), y: max(y, s / 2 + 8)) }
        c.x = min(max(c.x, s / 2 + 8), bounds.width - s / 2 - 8)
        loupe.frame = CGRect(x: c.x - s / 2, y: c.y - s / 2, width: s, height: s)
        let (target, snapped, what) = landing(a)
        (loupe.target, loupe.snapped) = (target, snapped)
        loupe.setNeedsDisplay()
        loupeTag.text = what
        loupeTag.isHidden = what == nil
        if let what, !what.isEmpty {
            let size = loupeTag.sizeThatFits(CGSize(width: 260, height: 30))
            var x = c.x - size.width / 2
            x = min(max(x, 8), bounds.width - size.width - 8)
            loupeTag.frame = CGRect(x: x, y: c.y + s / 2 + 6, width: size.width, height: size.height)
        }
    }

    /// 松手会落在哪里：智能吸附、已有的点、线和交点、网格。第三项是给放大镜标签的说明
    private func landing(_ p: CGPoint) -> (CGPoint, Bool, String?) {
        if let m = editor.smart { return (editor.viewport.toScreen(m.point), true, Self.short(m.hint)) }
        guard ![.fill, .trim, .select].contains(editor.tool) else { return (p, false, editor.snapPaused ? "不吸附" : nil) }
        let l = editor.landing(at: p), q = editor.viewport.toScreen(l.point)
        switch l.kind {
        case .existing(let id):
            let name = editor.sketch[id]?.name ?? ""
            return (q, true, name.isEmpty ? "已有的点" : "点 " + name)
        case .smart(let m): return (q, true, Self.short(m.hint))
        case .attached(let def):
            if case .intersection = def { return (q, true, "交点") }
            let name = def.dependencies.first.flatMap { editor.sketch[$0]?.name } ?? ""
            return (q, true, name.isEmpty ? "在线上" : "在 \(name) 上")
        case .free:
            if editor.snapPaused { return (p, false, "不吸附") }
            return (q, q.distance(to: p) > 1e-6, nil)
        }
    }
    /// “△ABC 的重心” → 太长时只留“重心”这类
    static func short(_ hint: String) -> String {
        hint.count <= 14 ? hint : (hint.components(separatedBy: "的").last ?? hint)
    }

    // MARK: 触控板、鼠标

    @objc private func hovered(_ g: UIHoverGestureRecognizer) {
        guard touches.isEmpty else { return }
        let p = g.location(in: self)
        EditorModel.reach = 1
        editor.mouseMoved(to: g.state == .ended || g.state == .cancelled ? nil : CGPoint(x: p.x, y: bounds.height - p.y))
    }
    @objc private func scrolled(_ g: UIPanGestureRecognizer) {
        let d = g.translation(in: self)
        g.setTranslation(.zero, in: self)
        if !g.modifierFlags.intersection([.command, .alternate]).isEmpty {
            let p = g.location(in: self)
            editor.zoom(by: exp(d.y * 0.01), around: CGPoint(x: p.x, y: bounds.height - p.y))
        } else { editor.pan(byScreen: CGSize(width: d.x, height: -d.y)) }
    }

    // MARK: 长按菜单

    func contextMenuInteraction(_ i: UIContextMenuInteraction, configurationForMenuAtLocation l: CGPoint) -> UIContextMenuConfiguration? {
        guard editor.tool == .select, editor.rotating == nil, touches.count <= 1 else { return nil }
        if case .waiting = mode {} else if !touches.isEmpty { return nil }
        EditorModel.reach = 2
        let p = CGPoint(x: l.x, y: bounds.height - l.y)
        let entries = editor.contextMenu(at: p)
        guard !entries.isEmpty else { return nil }
        menuPoint = l
        return UIContextMenuConfiguration(actionProvider: { _ in Self.menu(entries) })
    }
    private var menuPoint = CGPoint.zero
    /// 不要系统那种把整块画布抬起来的效果
    private func emptyPreview() -> UITargetedPreview? {
        guard window != nil else { return nil }
        let v = UIView(frame: CGRect(x: 0, y: 0, width: 2, height: 2)), par = UIPreviewParameters()
        v.backgroundColor = .clear
        par.backgroundColor = .clear
        par.shadowPath = UIBezierPath()
        return UITargetedPreview(view: v, parameters: par, target: UIPreviewTarget(container: self, center: menuPoint))
    }
    func contextMenuInteraction(_ i: UIContextMenuInteraction, configuration: UIContextMenuConfiguration, highlightPreviewForItemWithIdentifier id: any NSCopying) -> UITargetedPreview? { emptyPreview() }
    func contextMenuInteraction(_ i: UIContextMenuInteraction, configuration: UIContextMenuConfiguration, dismissalPreviewForItemWithIdentifier id: any NSCopying) -> UITargetedPreview? { emptyPreview() }

    /// 分隔线变成内联的小组
    static func menu(_ entries: [MenuEntry], title: String = "") -> UIMenu {
        var groups: [[UIMenuElement]] = [[]]
        for e in entries {
            switch e.kind {
            case .separator: groups.append([])
            case .submenu(let items): groups[groups.count - 1].append(menu(items, title: e.title))
            case .action(let f):
                // 标题里的快捷键（⌘L）在这里没用
                let title = e.title.firstIndex(of: "（").flatMap { i in e.title[i...].contains { "⌘⇧⌥⌃⌫".contains($0) } ? String(e.title[..<i]) : nil } ?? e.title
                let a = UIAction(title: title) { _ in f() }
                if !e.enabled { a.attributes = .disabled }
                if title == "删除" { a.attributes = .destructive }
                a.state = e.checked ? .on : .off
                if let c = e.swatch { a.image = UIImage(systemName: "circle.fill")?.withTintColor(c.nsColor, renderingMode: .alwaysOriginal) }
                groups[groups.count - 1].append(a)
            }
        }
        let full = groups.filter { !$0.isEmpty }
        return UIMenu(title: title, children: full.count == 1 ? full[0] : full.map { UIMenu(options: .displayInline, children: $0) })
    }
}

/// 落点放大镜：手指挡住的地方放大两倍显示在上方
final class LoupeView: UIView {
    static let side: CGFloat = 128
    weak var canvas: PadCanvasView?
    /// 正中对着的位置（画布坐标，y 向上）
    var target = CGPoint.zero
    var snapped = false
    private static let zoom: CGFloat = 2

    init() {
        super.init(frame: CGRect(x: 0, y: 0, width: Self.side, height: Self.side))
        isUserInteractionEnabled = false
        backgroundColor = .clear
        layer.cornerRadius = Self.side / 2
        layer.borderWidth = 2
        layer.borderColor = UIColor.tintColor.cgColor
        layer.masksToBounds = true
    }
    required init?(coder: NSCoder) { fatalError() }

    override func draw(_ rect: CGRect) {
        guard let ctx = UIGraphicsGetCurrentContext(), let canvas else { return }
        let h = Self.side / 2
        ctx.translateBy(x: h, y: h)
        ctx.scaleBy(x: Self.zoom, y: -Self.zoom)
        ctx.translateBy(x: -target.x, y: -target.y)
        EditorModel.hidesSnapText = true
        canvas.render(in: ctx, cached: false)
        EditorModel.hidesSnapText = false
        // 落点
        let color = (snapped ? UIColor.systemPink : UIColor.tintColor).cgColor
        ctx.setStrokeColor(color)
        ctx.setLineWidth(1)
        ctx.strokeEllipse(in: CGRect(x: target.x - 5, y: target.y - 5, width: 10, height: 10))
        ctx.setFillColor(color)
        ctx.fillEllipse(in: CGRect(x: target.x - 1.2, y: target.y - 1.2, width: 2.4, height: 2.4))
    }
}

struct PadCanvas: UIViewRepresentable {
    let editor: EditorModel
    let state: PadState
    func makeUIView(context: Context) -> PadCanvasView { PadCanvasView(editor: editor, state: state) }
    func updateUIView(_ v: PadCanvasView, context: Context) { v.setNeedsDisplay() }
}

/// 带内边距的胶囊标签
final class PaddedLabel: UILabel {
    override init(frame: CGRect) {
        super.init(frame: frame)
        font = .systemFont(ofSize: 13, weight: .medium)
        textColor = .white
        backgroundColor = UIColor.systemPink
        textAlignment = .center
        layer.cornerRadius = 11
        layer.masksToBounds = true
        isUserInteractionEnabled = false
    }
    required init?(coder: NSCoder) { fatalError() }
    override func sizeThatFits(_ size: CGSize) -> CGSize {
        let s = super.sizeThatFits(size)
        return CGSize(width: s.width + 18, height: 22)
    }
}
