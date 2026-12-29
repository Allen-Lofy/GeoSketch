import Foundation
import AppKit
import GeoKernel

/// 自由变换（⌘T，和 Photoshop 一样）：选中的图形外面出现一个框，拖角缩放、拖边拉伸、拖圆点旋转、拖框内移动
struct FreeTransform {
    /// 变换框的把手。scale 的 x、y 是 −1、0、1：左右、下上
    enum Handle: Equatable { case move, rotate, scale(x: Int, y: Int) }

    /// 框：中心、宽高、倾斜的角（弧度）
    struct Box: Equatable {
        var center: Vec2
        var size: Vec2
        var angle = 0.0

        func point(_ x: Double, _ y: Double) -> Vec2 {
            center + Vec2(size.x * x / 2, size.y * y / 2).rotated(by: angle)
        }
        /// 世界坐标在框自己的方向上的分量
        func local(_ v: Vec2) -> Vec2 { v.rotated(by: -angle) }
    }

    /// 选中的对象，和变换时一起动的对象（包括它们的父对象）
    var ids: Set<UUID>
    var targets: Set<UUID>
    /// 开始时的画板：每次都从它算起，不累积误差
    var base: Sketch
    var map = Similarity.identity
    var box: Box
    /// 宽、高各是原来的多少倍
    var factor = Vec2(1, 1)
    /// 数值框里宽、高是否一起改
    var linked = true
    /// 有没有能转的对象（三维场景、立体图形、文字转不了）
    var canRotate: Bool

    var isIdentity: Bool { map == .identity }
    var degrees: Double {
        let d = box.angle * 180 / .pi
        return d - (d / 360).rounded() * 360
    }
}

private extension Vec2 {
    func rotated(by a: Double) -> Vec2 { Vec2(x * cos(a) - y * sin(a), x * sin(a) + y * cos(a)) }
}

extension EditorModel {
    static let freeTransformAction = "自由变换"
    /// 框画在图形外面一点，把手不盖住顶点
    private static let boxMargin = 10.0
    private static let rotateArm = 26.0

    // MARK: 开始与结束

    /// 选了“自由变换”工具：变换选中的对象；什么都没选时变换整个图形
    func beginFreeTransform() {
        if !animating.isEmpty { pauseAnimations() }
        endContinuousChange()
        if selection.isEmpty {
            selection = Set(sketch.objects.filter { isListed($0) && !$0.hidden && !$0.definition.isBoundToCoordinates }.map(\.id))
        }
        let bound = selectedObjects.contains { $0.definition.isBoundToCoordinates }
        freeTransform = selection.isEmpty ? nil : makeFreeTransform(selection)
        hover = nil
        if freeTransform == nil, !selection.isEmpty || sketch.objects.contains(where: { isListed($0) }) {
            status.message = bound || selection.isEmpty ? "函数图像、方程曲线和坐标系按坐标画，不能变形；要看得大些或小些，缩放画面就行"
                : "所选的对象不能变形（锁定了，或者只有一个点）"
        } else if bound { status.message = "函数图像、方程曲线和坐标系按坐标画，不跟着变形" }
        objectWillChange.send()
    }

    private func makeFreeTransform(_ ids: Set<UUID>) -> FreeTransform? {
        let s = sketch
        let ids = ids.filter { s[$0].map { !$0.definition.isBoundToCoordinates } ?? false }
        let targets = ids.union(s.ancestors(of: ids.filter { s[$0]?.kind != .button })).filter { s[$0]?.locked == false }
        let movers = targets.compactMap { s[$0] }.filter { $0.definition.hasOwnSize && $0.kind != .slider && $0.kind != .button }
        guard !movers.isEmpty, let b = worldBounds(of: ids) ?? worldBounds(of: targets) else { return nil }
        let size = b.hi - b.lo
        guard max(size.x, size.y) * sketch.view.scale > 2 else { return nil }
        if ids.count == 1, let id = ids.first, case .image(let spec)? = s[id]?.definition, spec.space == nil {
            let box = FreeTransform.Box(center: spec.center, size: Vec2(spec.width, spec.height), angle: spec.radians)
            return FreeTransform(ids: ids, targets: targets, base: s, box: box, canRotate: true)
        }
        let rigid = movers.allSatisfy { [.image, .solid, .text].contains($0.kind) }
        return FreeTransform(ids: ids, targets: targets, base: s, box: .init(center: (b.lo + b.hi) / 2, size: size),
                             canRotate: !rigid || movers.count > 1)
    }

    private func worldBounds(of ids: Set<UUID>) -> (lo: Vec2, hi: Vec2)? {
        var s = sketch
        s.objects.removeAll { !ids.contains($0.id) || $0.kind == .slider || $0.kind == .button }
        return SketchRenderer.worldBounds(for: s, geometry: geometry, showInk: showInk)
    }

    /// 回车、点空白处：保留结果，回到选择工具
    func finishFreeTransform() {
        guard tool == .freeTransform else { return }
        if case .freeTransform = drag { drag = .none }
        tool = .select   // 换工具时变换就结束了
    }

    /// Esc：回到变换之前
    func cancelFreeTransform() {
        guard let ft = freeTransform else { return }
        finishFreeTransform()
        guard !ft.isIdentity else { return }
        let old = document.sketch
        var s = ft.base
        s.view = old.view
        document.sketch = s
        registerUndo(from: old, action: Self.freeTransformAction)
        status.message = "已恢复到变换之前"
    }

    /// 撤销、重做之后：按现在的图形重新定框
    func refreshFreeTransform() {
        guard let ft = freeTransform else { return }
        freeTransform = makeFreeTransform(ft.ids.filter { sketch.contains($0) })
        if freeTransform == nil { finishFreeTransform() }
    }

    // MARK: 应用

    private func apply(_ ft: FreeTransform) {
        var s = ft.base
        s.view = document.sketch.view
        let old = Solver.evaluate(ft.base)
        var attached: [(UUID, Vec2)] = []
        for i in s.objects.indices {
            let o = s.objects[i]
            if ft.targets.contains(o.id) {
                s.objects[i].definition = o.definition.mapped(by: ft.map)
                if o.definition.slidesOnCurve, let p = old[o.id]?.asPoint { attached.append((o.id, ft.map.apply(p))) }
            }
            // 填充区域记着点过的位置：围它的线都动了，它也跟着动
            if case .fillRegion(let curves, let seeds, let sides) = o.definition,
               curves.allSatisfy({ ft.targets.contains($0) || !s.ancestors(of: [$0]).isDisjoint(with: ft.targets) }) {
                s.objects[i].definition = .fillRegion(curves: curves, seeds: seeds.map(ft.map.apply), sides: sides)
            }
        }
        // 线上、圆上的点：移到变换后的位置。前面的点动了，后面的线可能跟着动，所以一个一个来
        for (id, p) in attached {
            let g = Solver.evaluate(s)
            slide(id, in: &s, geometry: g, to: p)
        }
        freeTransform = ft
        setSketchContinuously(s)
    }

    /// 数值框：宽、高的百分比和角度（度）。nil 表示不改
    func setFreeTransform(width: Double? = nil, height: Double? = nil, degrees: Double? = nil) {
        guard var ft = freeTransform else { return }
        let old = document.sketch
        var sx = width.map { max(1, abs($0)) / 100 / ft.factor.x } ?? 1
        var sy = height.map { max(1, abs($0)) / 100 / ft.factor.y } ?? 1
        if ft.linked {
            if width != nil { sy = sx } else if height != nil { sx = sy }
        }
        ft = scaled(ft, about: ft.box.center, sx: sx, sy: sy)
        if let d = degrees, ft.canRotate { ft = rotated(ft, by: (d - ft.degrees) * .pi / 180) }
        apply(ft)
        endContinuousChange()
        settleBox()
        registerUndo(from: old, action: Self.freeTransformAction)
        objectWillChange.send()
    }

    /// 方向键
    func nudgeFreeTransform(by d: Vec2) {
        guard let ft = freeTransform else { return }
        let old = document.sketch
        apply(moved(ft, by: d))
        endContinuousChange()
        registerUndo(from: old, action: Self.freeTransformAction)
    }

    private func moved(_ ft: FreeTransform, by d: Vec2) -> FreeTransform {
        var ft = ft
        ft.map = ft.map.then(.translation(d))
        ft.box.center += d
        return ft
    }

    private func rotated(_ ft: FreeTransform, by a: Double) -> FreeTransform {
        var ft = ft
        ft.map = ft.map.then(.rotation(about: ft.box.center, radians: a))
        ft.box.angle += a
        return ft
    }

    private func scaled(_ ft: FreeTransform, about anchor: Vec2, sx: Double, sy: Double) -> FreeTransform {
        var ft = ft
        let t = Similarity.stretch(about: anchor, angle: ft.box.angle, sx: sx, sy: sy)
        ft.map = ft.map.then(t)
        ft.box.center = t.apply(ft.box.center)
        ft.box.size = Vec2(ft.box.size.x * sx, ft.box.size.y * sy)
        ft.factor = Vec2(ft.factor.x * sx, ft.factor.y * sy)
        return ft
    }

    /// 单向拉伸时圆还是圆，图形不一定正好填满框：松手后把框贴回图形
    private func settleBox() {
        guard var ft = freeTransform, abs(ft.box.angle) < 1e-9, abs(ft.factor.x - ft.factor.y) > 1e-9,
              let b = worldBounds(of: ft.ids) ?? worldBounds(of: ft.targets) else { return }
        ft.box.center = (b.lo + b.hi) / 2
        ft.box.size = b.hi - b.lo
        freeTransform = ft
    }

    // MARK: 鼠标

    /// 画在屏幕上的框（比图形大一圈）
    private func screenBox(_ ft: FreeTransform) -> FreeTransform.Box {
        let vp = viewport
        return .init(center: vp.toScreen(ft.box.center).vec, size: ft.box.size * vp.scale + Vec2(1, 1) * (2 * Self.boxMargin), angle: ft.box.angle)
    }

    /// 把手和它在屏幕上的位置。图形很扁时不画中间的，免得挤在一起
    func freeTransformHandles() -> [(handle: FreeTransform.Handle, point: CGPoint)] {
        guard let ft = freeTransform else { return [] }
        let b = screenBox(ft)
        var out: [(handle: FreeTransform.Handle, point: CGPoint)] = []
        func add(_ x: Int, _ y: Int) { out.append((.scale(x: x, y: y), b.point(Double(x), Double(y)).cg)) }
        for (x, y) in [(-1, -1), (1, -1), (1, 1), (-1, 1)] { add(x, y) }
        let flatX = ft.box.size.x * viewport.scale < 2, flatY = ft.box.size.y * viewport.scale < 2
        if b.size.y >= 40, !flatX { add(-1, 0); add(1, 0) }
        if b.size.x >= 40, !flatY { add(0, -1); add(0, 1) }
        if ft.canRotate {
            let up = (b.point(0, 1) - b.center).normalized
            out.append((.rotate, (b.point(0, 1) + up * Self.rotateArm).cg))
        }
        return out
    }

    func freeTransformHandle(at p: CGPoint) -> FreeTransform.Handle? {
        guard let ft = freeTransform else { return nil }
        if let h = freeTransformHandles().filter({ $0.point.distance(to: p) <= 10 }).min(by: { $0.point.distance(to: p) < $1.point.distance(to: p) }) {
            return h.handle
        }
        let b = screenBox(ft), q = b.local(p.vec - b.center)
        return abs(q.x) <= b.size.x / 2 && abs(q.y) <= b.size.y / 2 ? .move : nil
    }

    /// 按在框上：开始拖。按在别的图形上：改成变换它；空白处：结束
    func freeTransformMouseDown(at p: CGPoint, clickCount: Int) {
        if let ft = freeTransform, let h = freeTransformHandle(at: p), !(clickCount == 2 && h == .move) {
            drag = .freeTransform(handle: h, start: viewport.toWorld(p), from: ft, base: document.sketch)
        } else if clickCount == 1, let id = hitTest(p), freeTransform?.targets.contains(id) != true {
            freeTransform = nil
            selection = [id]
            beginFreeTransform()
        } else {
            finishFreeTransform()
        }
    }

    func dragFreeTransform(_ handle: FreeTransform.Handle, start: Vec2, from ft: FreeTransform, to p: CGPoint) {
        let w = viewport.toWorld(p), shift = modifiers.contains(.shift), centered = modifiers.contains(.option)
        var next = ft
        switch handle {
        case .move:
            var d = w - start
            if shift { if abs(d.x) > abs(d.y) { d.y = 0 } else { d.x = 0 } }
            next = moved(ft, by: d)
        case .rotate:
            let a = start - ft.box.center, b = w - ft.box.center
            guard a.length > 1e-12, b.length > 1e-12 else { return }
            // 取整到 1°，⇧ 取整到 15°
            let step = shift ? 15.0 : 1.0
            let want = ft.degrees + (atan2(b.y, b.x) - atan2(a.y, a.x)) * 180 / .pi
            next = rotated(ft, by: ((want / step).rounded() * step - ft.degrees) * .pi / 180)
        case .scale(let x, let y):
            let size = ft.box.size, d = ft.box.local(w - start) * (centered ? 2 : 1)
            let gx = d.x * Double(x), gy = d.y * Double(y)
            var sx = 1.0, sy = 1.0
            if x != 0, y != 0, !shift {
                // 角：等比，鼠标位移在对角线上的分量
                let k = 1 + (gx * size.x + gy * size.y) / max(size.lengthSquared, 1e-300)
                sx = k; sy = k
            } else {
                if x != 0, size.x > 1e-12 { sx = 1 + gx / size.x }
                if y != 0, size.y > 1e-12 { sy = 1 + gy / size.y }
            }
            // 百分比取整；不能翻过去，也不能小得看不见
            func tidy(_ s: Double, _ f: Double) -> Double { s == 1 ? 1 : max(0.01, (s * f * 100).rounded() / 100) / f }
            let equal = sx == sy
            sx = tidy(sx, ft.factor.x)
            sy = equal ? sx : tidy(sy, ft.factor.y)
            let anchor = centered ? ft.box.center : ft.box.point(-Double(x), -Double(y))
            next = scaled(ft, about: anchor, sx: sx, sy: sy)
        }
        apply(next)
    }

    func endFreeTransformDrag(base: Sketch) {
        endContinuousChange()
        settleBox()
        registerUndo(from: base, action: Self.freeTransformAction)
    }

    /// 光标：网页版用 CSS 的名字，Mac 版换成对应的系统光标
    func freeTransformCursor(at p: CGPoint?) -> String {
        guard let ft = freeTransform, let p else { return "default" }
        var h = freeTransformHandle(at: p)
        if case .freeTransform(let dragging, _, _, _) = drag { h = dragging }
        switch h {
        case .move?: return "move"
        case .rotate?: return "grab"
        case .scale(let x, let y)?:
            let a = atan2(Double(y), Double(x)) + ft.box.angle
            let k = Int((a / (.pi / 4)).rounded())
            return ["ew-resize", "nesw-resize", "ns-resize", "nwse-resize"][((k % 4) + 4) % 4]
        case nil: return "default"
        }
    }

    // MARK: 画

    func drawFreeTransform(in ctx: CGContext) {
        guard let ft = freeTransform else { return }
        let b = screenBox(ft), accent = SketchRenderer.accent
        ctx.saveGState()
        ctx.setStrokeColor(accent.withAlpha(0.9))
        ctx.setLineWidth(1.2)
        let corners = [b.point(-1, -1), b.point(1, -1), b.point(1, 1), b.point(-1, 1)].map(\.cg)
        ctx.addLines(between: corners + [corners[0]])
        ctx.strokePath()
        let handles = freeTransformHandles()
        if let r = handles.first(where: { $0.handle == .rotate }) {
            ctx.move(to: b.point(0, 1).cg)
            ctx.addLine(to: r.point)
            ctx.strokePath()
        }
        ctx.setFillColor(.white)
        ctx.setLineWidth(1.6)
        for h in handles {
            let k: CGFloat = h.handle == .rotate ? 5.5 : 4.5
            let r = CGRect(x: h.point.x - k, y: h.point.y - k, width: 2 * k, height: 2 * k)
            if h.handle == .rotate {
                ctx.fillEllipse(in: r); ctx.strokeEllipse(in: r)
            } else {
                ctx.fill(r); ctx.stroke(r)
            }
        }
        ctx.restoreGState()
    }
}

extension Definition {
    /// 附着在线、圆、曲线上的点：位置由参数决定
    var slidesOnCurve: Bool {
        switch self {
        case .pointOnLine, .pointOnCircle, .pointOnCurve: return true
        default: return false
        }
    }
}
