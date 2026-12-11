import AppKit
import GeoKernel

/// 坐标轴要画的所有东西（屏幕坐标）。画布、PDF / PNG、TikZ、标签避让共用，保证一致
struct AxesPlan {
    struct Line { var a: CGPoint, b: CGPoint }
    struct Text { var latex: String, size: Double, color: RGBA, origin: CGPoint, box: CGSize }
    struct Handle: Equatable { var axis: Int, upper: Bool, point: CGPoint }

    var minorGrid: [Line] = []
    var majorGrid: [Line] = []
    var axes: [Line] = []
    var arrows: [(tip: CGPoint, dir: CGPoint)] = []
    var ticks: [Line] = []
    var texts: [Text] = []
    /// 有限延伸的轴的端点，可以拖动
    var handles: [Handle] = []
    /// 有限时占的范围；伸到画面边缘时为 nil
    var frame: CGRect?

    static let numberColor = RGBA(0.25, 0.25, 0.28)

    @MainActor
    static func make(_ spec: AxesSpec, style st: Style, viewport vp: Viewport) -> AxesPlan? {
        let w = vp.size.width, h = vp.size.height
        let step = AxesLayout.step(spec, scale: vp.scale)
        let lo = vp.worldMin, hi = vp.worldMax
        let o = vp.toScreen(.zero)
        // 实际画的范围（世界坐标），有限的轴和画面取交集
        let x0 = spec.xFinite ? max(lo.x, spec.xMin) : lo.x, x1 = spec.xFinite ? min(hi.x, spec.xMax) : hi.x
        let y0 = spec.yFinite ? max(lo.y, spec.yMin) : lo.y, y1 = spec.yFinite ? min(hi.y, spec.yMax) : hi.y
        func multiples(_ s: Double, _ a: Double, _ b: Double) -> [Int]? {
            guard b >= a else { return [] }
            let i = Int(ceil(a / s - 1e-9)), j = Int(floor(b / s + 1e-9))
            guard j - i < 2000 else { return nil }
            return j >= i ? Array(i...j) : []
        }
        // 横轴按 π 标刻度时：间隔取 π/2、π 或 2π 里屏幕上不挤的那个
        let xStep = spec.xPiTicks ? AxesLayout.piStep(scale: vp.scale) : step
        guard let ix = multiples(xStep, x0, x1), let iy = multiples(step, y0, y1) else { return nil }
        var plan = AxesPlan()
        let sx0 = vp.toScreen(Vec2(x0, 0)).x, sx1 = vp.toScreen(Vec2(x1, 0)).x
        let sy0 = vp.toScreen(Vec2(0, y0)).y, sy1 = vp.toScreen(Vec2(0, y1)).y

        if spec.showGrid, x1 > x0, y1 > y0 {
            func vertical(_ x: Double) -> Line { let s = vp.toScreen(Vec2(x, 0)).x; return Line(a: CGPoint(x: s, y: sy0), b: CGPoint(x: s, y: sy1)) }
            func horizontal(_ y: Double) -> Line { let s = vp.toScreen(Vec2(0, y)).y; return Line(a: CGPoint(x: sx0, y: s), b: CGPoint(x: sx1, y: s)) }
            let minor = step / 5
            if minor * vp.scale >= 9, let mx = multiples(minor, x0, x1), let my = multiples(minor, y0, y1) {
                plan.minorGrid = (spec.xPiTicks ? [] : mx.filter { $0 % 5 != 0 }.map { vertical(Double($0) * minor) })
                    + my.filter { $0 % 5 != 0 }.map { horizontal(Double($0) * minor) }
            }
            plan.majorGrid = ix.map { vertical(Double($0) * xStep) } + iy.map { horizontal(Double($0) * step) }
        }

        let showX = spec.showXAxis && o.y >= 0 && o.y <= h && x1 > x0
        let showY = spec.showYAxis && o.x >= 0 && o.x <= w && y1 > y0
        let tex = LatexRenderer.shared
        func text(_ s: String, _ size: Double, _ color: RGBA, _ at: (CGSize) -> CGPoint) {
            let box = tex.item(s, size: size, color: color).size
            plan.texts.append(Text(latex: s, size: size, color: color, origin: at(box), box: box))
        }

        if showX {
            let tip = spec.xFinite ? sx1 : w - 1
            // 有限的轴，右端在画面外时不画箭头和名字
            let tipVisible = !spec.xFinite || spec.xMax <= hi.x
            plan.axes.append(Line(a: CGPoint(x: spec.xFinite ? sx0 : 0, y: o.y), b: CGPoint(x: tip, y: o.y)))
            if spec.showArrows, tipVisible { plan.arrows.append((CGPoint(x: tip, y: o.y), CGPoint(x: 1, y: 0))) }
            for i in ix where i != 0 {
                let x = vp.toScreen(Vec2(Double(i) * xStep, 0)).x
                guard x < (spec.xFinite ? (spec.showArrows && tipVisible ? tip - 9 : tip + 0.5) : w - 22) else { continue }
                if spec.showTicks { plan.ticks.append(Line(a: CGPoint(x: x, y: o.y), b: CGPoint(x: x, y: o.y + 4))) }
                if spec.showNumbers {
                    let s = spec.xPiTicks ? AxesLayout.piLabel(i, step: xStep) : AxesLayout.format(Double(i) * xStep)
                    text(s, spec.xPiTicks ? 15 : 12, numberColor) { CGPoint(x: x - $0.width / 2, y: o.y - 5 - $0.height) }   // 分数小一号，字号放大一点
                }
            }
            if !spec.xLabel.isEmpty, tipVisible {
                text(spec.xLabel, 16, st.color) { CGPoint(x: tip + 1 - $0.width - 6, y: o.y + 8) }
            }
        }
        if showY {
            let tip = spec.yFinite ? sy1 : h - 1
            let tipVisible = !spec.yFinite || spec.yMax <= hi.y
            plan.axes.append(Line(a: CGPoint(x: o.x, y: spec.yFinite ? sy0 : 0), b: CGPoint(x: o.x, y: tip)))
            if spec.showArrows, tipVisible { plan.arrows.append((CGPoint(x: o.x, y: tip), CGPoint(x: 0, y: 1))) }
            for i in iy where i != 0 {
                let y = vp.toScreen(Vec2(0, Double(i) * step)).y
                guard y < (spec.yFinite ? (spec.showArrows && tipVisible ? tip - 9 : tip + 0.5) : h - 22) else { continue }
                if spec.showTicks { plan.ticks.append(Line(a: CGPoint(x: o.x, y: y), b: CGPoint(x: o.x + 4, y: y))) }
                if spec.showNumbers {
                    text(AxesLayout.format(Double(i) * step), 12, numberColor) { CGPoint(x: o.x - 6 - $0.width, y: y - $0.height / 2) }
                }
            }
            if !spec.yLabel.isEmpty, tipVisible {
                text(spec.yLabel, 16, st.color) { CGPoint(x: o.x + 8, y: tip + 1 - $0.height - 6) }
            }
        }
        let originInX = !spec.xFinite || (spec.xMin <= 0 && spec.xMax >= 0)
        if showX && spec.showOrigin && originInX {
            text(showY ? "O" : "0", showY ? 14 : 12, numberColor) {
                CGPoint(x: showY ? o.x - 5 - $0.width : o.x - $0.width / 2, y: o.y - 5 - $0.height)
            }
        }

        if spec.xFinite, spec.showXAxis {
            plan.handles.append(Handle(axis: 0, upper: false, point: vp.toScreen(Vec2(spec.xMin, 0))))
            plan.handles.append(Handle(axis: 0, upper: true, point: vp.toScreen(Vec2(spec.xMax, 0))))
        }
        if spec.yFinite, spec.showYAxis {
            plan.handles.append(Handle(axis: 1, upper: false, point: vp.toScreen(Vec2(0, spec.yMin))))
            plan.handles.append(Handle(axis: 1, upper: true, point: vp.toScreen(Vec2(0, spec.yMax))))
        }

        let usesX = spec.showXAxis || spec.showGrid, usesY = spec.showYAxis || spec.showGrid
        if (!usesX || spec.xFinite) && (!usesY || spec.yFinite) {
            var r: CGRect?
            func add(_ c: CGRect) { r = r.map { $0.union(c) } ?? c }
            for l in plan.axes + plan.majorGrid { add(CGRect(from: l.a, to: l.b)) }
            for t in plan.texts { add(CGRect(origin: t.origin, size: t.box)) }
            for a in plan.arrows { add(CGRect(x: a.tip.x, y: a.tip.y, width: 0, height: 0).insetBy(dx: -a.dir.y * 4 - 0.5, dy: -a.dir.x * 4 - 0.5)) }
            plan.frame = r ?? .null
        }
        return plan
    }

    /// 箭头的形状
    static func arrowShape(tip: CGPoint, dir: CGPoint) -> [CGPoint] {
        let len: CGFloat = 10, half: CGFloat = 4
        let base = CGPoint(x: tip.x - dir.x * len, y: tip.y - dir.y * len)
        let n = CGPoint(x: -dir.y, y: dir.x)
        return [tip, CGPoint(x: base.x + n.x * half, y: base.y + n.y * half),
                CGPoint(x: base.x + dir.x * 2.5, y: base.y + dir.y * 2.5),
                CGPoint(x: base.x - n.x * half, y: base.y - n.y * half)]
    }
}
