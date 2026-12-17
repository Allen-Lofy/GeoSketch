import AppKit
import GeoKernel

/// 坐标轴要画的所有东西（屏幕坐标）。画布、PDF / PNG、TikZ、标签避让共用，保证一致
struct AxesPlan {
    struct Line { var a: CGPoint, b: CGPoint }
    struct Text { var latex: String, size: Double, color: RGBA, origin: CGPoint, box: CGSize }
    struct Handle: Equatable { var axis: Int, upper: Bool, point: CGPoint }

    var minorGrid: [Line] = []
    var majorGrid: [Line] = []
    /// 极坐标网格的同心圆（和主网格一样的颜色）
    var circles: [(center: CGPoint, radius: CGFloat)] = []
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
        if spec.polar { return polar(spec, style: st, viewport: vp, step: step) }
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

    /// 极坐标系的半径（数学单位）：xMax，没设好时取 5
    static func polarRadius(_ spec: AxesSpec) -> Double { spec.xMax > 0 ? spec.xMax : 5 }

    /// 极坐标系：像一张极坐标纸，大小固定在画板上（半径 R = xMax）。每个刻度一个同心圆、每 15° 一条射线（30° 的深一些），
    /// 角度标在最外圈外面；极轴（x 轴正半轴）画到 R 外面一点，带刻度。打开 y 轴时再画一条竖直的 y 轴。
    /// 平移、缩放时这些都跟着画板走，不会变来变去
    @MainActor
    static func polar(_ spec: AxesSpec, style st: Style, viewport vp: Viewport, step: Double) -> AxesPlan? {
        let o = vp.toScreen(.zero)
        let sc = CGFloat(vp.scale)
        let px = CGFloat(step) * sc
        guard px >= 6 else { return nil }
        let R = polarRadius(spec)
        let rpx = CGFloat(R) * sc
        let n = Int((R / step + 1e-9).rounded(.down))
        guard n < 3000 else { return nil }
        var plan = AxesPlan()
        let tex = LatexRenderer.shared
        func text(_ s: String, _ size: Double, _ color: RGBA, _ at: (CGSize) -> CGPoint) {
            let box = tex.item(s, size: size, color: color).size
            plan.texts.append(Text(latex: s, size: size, color: color, origin: at(box), box: box))
        }
        if spec.showGrid {
            if n >= 1 { for k in 1...n { plan.circles.append((o, CGFloat(k) * px)) } }
            if abs(Double(n) * step - R) > 1e-9 { plan.circles.append((o, rpx)) }      // 最外圈
            for i in 0..<24 {
                let a = Double(i) * .pi / 12
                let l = Line(a: o, b: CGPoint(x: o.x + rpx * cos(a), y: o.y + rpx * sin(a)))
                if i % 2 == 0 { plan.majorGrid.append(l) } else { plan.minorGrid.append(l) }
            }
            if spec.showNumbers {
                for i in 1..<12 where !(spec.showYAxis && (i == 3 || i == 9)) {
                    let a = Double(i) * .pi / 6
                    let c = CGPoint(x: o.x + (rpx + 6) * cos(a), y: o.y + (rpx + 6) * sin(a))
                    // 标注框贴着圆外：沿方向往外推半个框
                    text(angleLabel(i), 13, numberColor) { b in
                        CGPoint(x: c.x - b.width / 2 + cos(a) * b.width / 2, y: c.y - b.height / 2 + sin(a) * b.height / 2)
                    }
                }
            }
        }
        let tipLen = rpx + max(px * 0.8, 18)
        func ticks(_ dir: CGPoint, from k0: Int, numbers: Bool) {
            guard n >= 1, k0 <= n else { return }
            for k in k0...n where k != 0 {
                let x = o.x + dir.x * CGFloat(k) * px, y = o.y + dir.y * CGFloat(k) * px
                if spec.showTicks { plan.ticks.append(Line(a: CGPoint(x: x, y: y), b: CGPoint(x: x + dir.y * 4, y: y + dir.x * 4))) }
                guard numbers, spec.showNumbers else { continue }
                let s = AxesLayout.format(Double(k) * step)
                if dir.x != 0 { text(s, 12, numberColor) { CGPoint(x: x - $0.width / 2, y: y - 5 - $0.height) } }
                else { text(s, 12, numberColor) { CGPoint(x: x - 6 - $0.width, y: y - $0.height / 2) } }
            }
        }
        // 极轴
        if spec.showXAxis {
            let tip = CGPoint(x: o.x + tipLen, y: o.y)
            plan.axes.append(Line(a: o, b: tip))
            if spec.showArrows { plan.arrows.append((tip, CGPoint(x: 1, y: 0))) }
            ticks(CGPoint(x: 1, y: 0), from: 1, numbers: true)
            if !spec.xLabel.isEmpty { text(spec.xLabel, 16, st.color) { CGPoint(x: tip.x - $0.width - 2, y: o.y + 8) } }
        }
        // y 轴（可选）：竖直穿过极点
        if spec.showYAxis {
            let tip = CGPoint(x: o.x, y: o.y + tipLen)
            plan.axes.append(Line(a: CGPoint(x: o.x, y: o.y - rpx), b: tip))
            if spec.showArrows { plan.arrows.append((tip, CGPoint(x: 0, y: 1))) }
            ticks(CGPoint(x: 0, y: 1), from: 1, numbers: true)
            ticks(CGPoint(x: 0, y: -1), from: 1, numbers: false)
            if !spec.yLabel.isEmpty { text(spec.yLabel, 16, st.color) { CGPoint(x: o.x + 8, y: tip.y - $0.height - 2) } }
        }
        if spec.showOrigin, spec.showXAxis || spec.showYAxis { text("O", 14, numberColor) { CGPoint(x: o.x - 5 - $0.width, y: o.y - 5 - $0.height) } }

        // 占的范围（导出时按它裁，不用整个画面）
        var r = CGRect(x: o.x - rpx, y: o.y - rpx, width: 2 * rpx, height: 2 * rpx)
        for l in plan.axes { r = r.union(CGRect(from: l.a, to: l.b)) }
        for t in plan.texts { r = r.union(CGRect(origin: t.origin, size: t.box)) }
        for a in plan.arrows { r = r.union(CGRect(x: a.tip.x - 5, y: a.tip.y - 5, width: 10, height: 10)) }
        plan.frame = r
        return plan
    }

    /// i·π/6 的写法：\frac{\pi}{6}、\frac{\pi}{2}、\pi、\frac{5\pi}{3}……
    static func angleLabel(_ i: Int) -> String {
        func gcd(_ a: Int, _ b: Int) -> Int { b == 0 ? a : gcd(b, a % b) }
        let g = gcd(i, 6), n = i / g, d = 6 / g
        let num = n == 1 ? "\\pi" : "\(n)\\pi"
        return d == 1 ? num : "\\frac{\(num)}{\(d)}"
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
