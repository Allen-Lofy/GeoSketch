import AppKit
import GeoKernel

extension AxesSpec {
    func defaultSize(_ t: AxisText) -> Double { (t == .origin ? 14 : 16) * textScale }
    func size(_ t: AxisText) -> Double { self[style: t].size > 0 ? self[style: t].size : defaultSize(t) }
}

extension AxisText {
    var title: String {
        switch self {
        case .origin: return "原点标注"
        case .x: return "x 轴名称"
        case .y: return "y 轴名称"
        }
    }
}

/// 坐标轴要画的所有东西（屏幕坐标）。画布、PDF / PNG、TikZ、标签避让共用，保证一致
struct AxesPlan {
    struct Line { var a: CGPoint, b: CGPoint }
    struct Text { var latex: String, size: Double, color: RGBA, origin: CGPoint, box: CGSize, part: AxisText? = nil }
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

    static let numberColor = RGBA.black

    /// 坐标系，或者放在画板上的网格、坐标轴
    @MainActor
    static func make(for o: GeoObject, viewport vp: Viewport) -> AxesPlan? {
        switch o.definition {
        case .axes(let s): return make(s, style: o.style, viewport: vp)
        case .grid(let g): return make(g, style: o.style, viewport: vp)
        default: return nil
        }
    }

    /// 放在画板上的：把画面平移到以它的原点为 0，坐标轴的画法不变。网格线（minorGrid 细、majorGrid 粗）用对象自己的颜色、线宽、线型
    @MainActor
    static func make(_ g: GridSpec, style st: Style, viewport vp: Viewport) -> AxesPlan? {
        var local = vp
        local.center = vp.center - g.origin
        guard var plan = g.hasAxes ? make(g.axesSpec, style: st, viewport: local) : AxesPlan() else { return nil }
        for l in g.lines {
            let line = Line(a: vp.toScreen(l.a), b: vp.toScreen(l.b))
            if l.major { plan.majorGrid.append(line) } else { plan.minorGrid.append(line) }
        }
        let a = vp.toScreen(g.lo), b = vp.toScreen(g.hi)
        plan.handles = [Handle(axis: 2, upper: false, point: a), Handle(axis: 2, upper: true, point: b)]
        let own = CGRect(from: a, to: b).intersection(vp.bounds), drawn = plan.frame ?? .null
        plan.frame = drawn.isNull ? own : drawn.union(own)
        return plan
    }

    /// 网格线的笔：只有网格时就是对象的样式；画了坐标轴，网格淡一些、细一些
    static func pens(_ g: GridSpec, _ st: Style) -> (thin: Style, heavy: Style) {
        var thin = st
        thin.marks = 0
        if g.hasAxes { thin.color.a *= 0.35; thin.lineWidth *= 0.6 }
        var heavy = thin
        heavy.lineWidth *= 2
        return (thin, heavy)
    }

    @MainActor
    static func make(_ spec: AxesSpec, style st: Style, viewport vp: Viewport) -> AxesPlan? {
        let w = vp.size.width, h = vp.size.height
        let xNumbers = AxesLayout.x(spec, scale: vp.scale), yNumbers = AxesLayout.y(spec, scale: vp.scale)
        let xStep = xNumbers.step, yStep = yNumbers.step
        let lo = vp.worldMin, hi = vp.worldMax
        let o = vp.toScreen(.zero)
        if spec.polar { return polar(spec, style: st, viewport: vp, numbers: xNumbers) }
        // 实际画的范围（世界坐标），有限的轴和画面取交集
        let x0 = spec.xFinite ? max(lo.x, spec.xMin) : lo.x, x1 = spec.xFinite ? min(hi.x, spec.xMax) : hi.x
        let y0 = spec.yFinite ? max(lo.y, spec.yMin) : lo.y, y1 = spec.yFinite ? min(hi.y, spec.yMax) : hi.y
        func multiples(_ s: Double, _ a: Double, _ b: Double) -> [Int]? {
            guard b >= a else { return [] }
            let i = Int(limited: ceil(a / s - 1e-9)), j = Int(limited: floor(b / s + 1e-9))
            guard j - i < 2000 else { return nil }
            return j >= i ? Array(i...j) : []
        }
        guard let ix = multiples(xStep, x0, x1), let iy = multiples(yStep, y0, y1) else { return nil }
        var plan = AxesPlan()
        let sx0 = vp.toScreen(Vec2(x0, 0)).x, sx1 = vp.toScreen(Vec2(x1, 0)).x
        let sy0 = vp.toScreen(Vec2(0, y0)).y, sy1 = vp.toScreen(Vec2(0, y1)).y

        if spec.showGrid, x1 > x0, y1 > y0 {
            func vertical(_ x: Double) -> Line { let s = vp.toScreen(Vec2(x, 0)).x; return Line(a: CGPoint(x: s, y: sy0), b: CGPoint(x: s, y: sy1)) }
            func horizontal(_ y: Double) -> Line { let s = vp.toScreen(Vec2(0, y)).y; return Line(a: CGPoint(x: sx0, y: s), b: CGPoint(x: sx1, y: s)) }
            let minorX = xStep / 5, minorY = yStep / 5
            if xNumbers.subdivides, minorX * vp.scale >= 9, let mx = multiples(minorX, x0, x1) {
                plan.minorGrid += mx.filter { $0 % 5 != 0 }.map { vertical(Double($0) * minorX) }
            }
            if yNumbers.subdivides, minorY * vp.scale >= 9, let my = multiples(minorY, y0, y1) {
                plan.minorGrid += my.filter { $0 % 5 != 0 }.map { horizontal(Double($0) * minorY) }
            }
            plan.majorGrid = ix.map { vertical(Double($0) * xStep) } + iy.map { horizontal(Double($0) * yStep) }
        }

        let showX = spec.showXAxis && o.y >= 0 && o.y <= h && x1 > x0
        let showY = spec.showYAxis && o.x >= 0 && o.x <= w && y1 > y0
        let tex = LatexRenderer.shared
        func text(_ s: String, _ size: Double, _ color: RGBA, _ at: (CGSize) -> CGPoint) {
            let box = tex.item(s, size: size, color: color).size
            plan.texts.append(Text(latex: s, size: size, color: color, origin: at(box), box: box))
        }
        /// 原点、轴名：能拖动，字号能改
        func named(_ t: AxisText, _ s: String, _ size: Double, _ color: RGBA, _ at: (CGSize) -> CGPoint) {
            guard !s.trimmingCharacters(in: .whitespaces).isEmpty else { return }
            let st = spec[style: t], size = st.size > 0 ? st.size : size * spec.textScale
            text(s, size, color) { let p = at($0); return CGPoint(x: p.x + st.offset.x, y: p.y + st.offset.y) }
            plan.texts[plan.texts.count - 1].part = t
        }
        // 原点的字先占好位置：密的刻度数字碰到它就不写
        let originInX = !spec.xFinite || (spec.xMin <= 0 && spec.xMax >= 0)
        if showX && spec.showOrigin && originInX {
            named(.origin, showY || spec.originLabel != "O" ? spec.originLabel : "0", showY ? 14 : 12, numberColor) {
                CGPoint(x: showY ? o.x - 5 - $0.width : o.x - $0.width / 2, y: o.y - 5 - $0.height)
            }
        }
        let originBox = plan.texts.first.map { CGRect(origin: $0.origin, size: $0.box).insetBy(dx: 1.5, dy: 1.5) }
        func number(_ s: String, _ size: Double, _ at: (CGSize) -> CGPoint) {
            text(s, size, numberColor, at)
            guard let t = plan.texts.last else { return }
            let box = CGRect(origin: t.origin, size: t.box)
            // 碰到原点的字、另一根轴的数字（分数高，原点左下角容易撞）就不写
            if originBox?.intersects(box) == true || plan.texts.dropLast().contains(where: { $0.part == nil && CGRect(origin: $0.origin, size: $0.box).intersects(box.insetBy(dx: 1.5, dy: 1.5)) }) { plan.texts.removeLast() }
        }

        if showX {
            let tip = spec.xFinite ? sx1 : w - 1
            // 有限的轴，右端在画面外时不画箭头和名字
            let tipVisible = !spec.xFinite || spec.xMax <= hi.x
            plan.axes.append(Line(a: CGPoint(x: spec.xFinite ? sx0 : 0, y: o.y), b: CGPoint(x: tip, y: o.y)))
            if spec.showArrows, tipVisible { plan.arrows.append((CGPoint(x: tip, y: o.y), CGPoint(x: 1, y: 0))) }
            let skip = !spec.showNumbers ? 1 : xNumbers.skip(ix, spacing: xStep * vp.scale, gap: 6) { Double(tex.item($0, size: xNumbers.size, color: numberColor).size.width) }
            for i in ix where i != 0 {
                let x = vp.toScreen(Vec2(Double(i) * xStep, 0)).x
                guard x < (spec.xFinite ? (spec.showArrows && tipVisible ? tip - 9 : tip + 0.5) : w - 22) else { continue }
                if spec.showTicks { plan.ticks.append(Line(a: CGPoint(x: x, y: o.y), b: CGPoint(x: x, y: o.y + 4))) }
                if spec.showNumbers, i % skip == 0 {
                    number(xNumbers.text(i), xNumbers.size) { CGPoint(x: x - $0.width / 2, y: o.y - 5 - $0.height) }
                }
            }
            if tipVisible {
                named(.x, spec.xLabel, 16, st.color) { CGPoint(x: tip + 1 - $0.width - 6, y: o.y + 8) }
            }
        }
        if showY {
            let tip = spec.yFinite ? sy1 : h - 1
            let tipVisible = !spec.yFinite || spec.yMax <= hi.y
            plan.axes.append(Line(a: CGPoint(x: o.x, y: spec.yFinite ? sy0 : 0), b: CGPoint(x: o.x, y: tip)))
            if spec.showArrows, tipVisible { plan.arrows.append((CGPoint(x: o.x, y: tip), CGPoint(x: 0, y: 1))) }
            let skip = !spec.showNumbers ? 1 : yNumbers.skip(iy, spacing: yStep * vp.scale, gap: 2) { Double(tex.item($0, size: yNumbers.size, color: numberColor).size.height) }
            for i in iy where i != 0 {
                let y = vp.toScreen(Vec2(0, Double(i) * yStep)).y
                guard y < (spec.yFinite ? (spec.showArrows && tipVisible ? tip - 9 : tip + 0.5) : h - 22) else { continue }
                if spec.showTicks { plan.ticks.append(Line(a: CGPoint(x: o.x, y: y), b: CGPoint(x: o.x + 4, y: y))) }
                if spec.showNumbers, i % skip == 0 {
                    number(yNumbers.text(i), yNumbers.size) { CGPoint(x: o.x - 6 - $0.width, y: y - $0.height / 2) }
                }
            }
            if tipVisible {
                named(.y, spec.yLabel, 16, st.color) { CGPoint(x: o.x + 8, y: tip + 1 - $0.height - 6) }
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

    /// 绘制和鼠标命中共用同一组有限轴线，避免沿用直角坐标系的无限延伸范围。
    struct PolarLayout {
        let origin: CGPoint
        let radius: CGFloat
        let spacing: CGFloat
        let count: Int
        var axes: [Line] = []

        init?(_ spec: AxesSpec, viewport vp: Viewport, step: Double) {
            let r = polarRadius(spec)
            spacing = CGFloat(step * vp.scale)
            guard spacing >= 6, r / step < 3000 else { return nil }
            count = Int(limited: (r / step + 1e-9).rounded(.down))
            guard count < 3000 else { return nil }
            let o = vp.toScreen(.zero)
            origin = o
            radius = CGFloat(r * vp.scale)
            let tip = radius + max(spacing * 0.8, 18)
            if spec.showXAxis {
                // 单独显示 x 轴时为正向极轴；叠加 y 轴时显示完整的直角坐标系。
                let start = spec.showYAxis ? CGPoint(x: o.x - radius, y: o.y) : o
                axes.append(Line(a: start, b: CGPoint(x: o.x + tip, y: o.y)))
            }
            if spec.showYAxis {
                axes.append(Line(a: CGPoint(x: o.x, y: o.y - radius), b: CGPoint(x: o.x, y: o.y + tip)))
            }
        }
    }

    @MainActor
    static func polar(_ spec: AxesSpec, style st: Style, viewport vp: Viewport, numbers: AxesLayout.Labels) -> AxesPlan? {
        let step = numbers.step
        guard let layout = PolarLayout(spec, viewport: vp, step: step) else { return nil }
        let o = layout.origin, rpx = layout.radius, px = layout.spacing, n = layout.count
        var plan = AxesPlan()
        plan.axes = layout.axes
        let tex = LatexRenderer.shared
        func text(_ s: String, _ size: Double, _ color: RGBA, _ at: (CGSize) -> CGPoint) {
            let box = tex.item(s, size: size, color: color).size
            plan.texts.append(Text(latex: s, size: size, color: color, origin: at(box), box: box))
        }
        /// 原点、轴名：能拖动，字号能改
        func named(_ t: AxisText, _ s: String, _ size: Double, _ color: RGBA, _ at: (CGSize) -> CGPoint) {
            guard !s.trimmingCharacters(in: .whitespaces).isEmpty else { return }
            let st = spec[style: t], size = st.size > 0 ? st.size : size * spec.textScale
            text(s, size, color) { let p = at($0); return CGPoint(x: p.x + st.offset.x, y: p.y + st.offset.y) }
            plan.texts[plan.texts.count - 1].part = t
        }
        if spec.showGrid {
            if n >= 1 { for k in 1...n { plan.circles.append((o, CGFloat(k) * px)) } }
            if abs(Double(n) * step - polarRadius(spec)) > 1e-9 { plan.circles.append((o, rpx)) }      // 最外圈
            for i in 0..<24 {
                let a = Double(i) * .pi / 12
                let u = (CGFloat(cos(a)), CGFloat(sin(a)))
                let l = Line(a: o, b: CGPoint(x: o.x + rpx * u.0, y: o.y + rpx * u.1))
                if i % 2 == 0 { plan.majorGrid.append(l) } else { plan.minorGrid.append(l) }
            }
            if spec.showNumbers {
                for i in 1..<12 where !(spec.showYAxis && (i == 3 || i == 9)) {
                    let a = Double(i) * .pi / 6
                    let u = (CGFloat(cos(a)), CGFloat(sin(a)))
                    let c = CGPoint(x: o.x + (rpx + 6) * u.0, y: o.y + (rpx + 6) * u.1)
                    // 标注框贴着圆外：沿方向往外推半个框
                    text(angleLabel(i), 13 * spec.textScale, numberColor) { b in
                        CGPoint(x: c.x - b.width / 2 + u.0 * b.width / 2, y: c.y - b.height / 2 + u.1 * b.height / 2)
                    }
                }
            }
        }
        func ticks(_ dir: CGPoint, from k0: Int) {
            guard n >= 1, k0 <= n else { return }
            let skip = !spec.showNumbers ? 1 : numbers.skip(Array(k0...n), spacing: Double(px), gap: dir.x != 0 ? 6 : 2) {
                let b = tex.item($0, size: numbers.size, color: numberColor).size
                return Double(dir.x != 0 ? b.width : b.height)
            }
            for k in k0...n where k != 0 {
                let x = o.x + dir.x * CGFloat(k) * px, y = o.y + dir.y * CGFloat(k) * px
                if spec.showTicks { plan.ticks.append(Line(a: CGPoint(x: x, y: y), b: CGPoint(x: x + dir.y * 4, y: y + dir.x * 4))) }
                guard spec.showNumbers, k % skip == 0 else { continue }
                let s = numbers.text(k)
                if dir.x != 0 { text(s, numbers.size, numberColor) { CGPoint(x: x - $0.width / 2, y: y - 5 - $0.height) } }
                else { text(s, numbers.size, numberColor) { CGPoint(x: x - 6 - $0.width, y: y - $0.height / 2) } }
            }
        }
        for line in plan.axes {
            let tip = line.b
            let horizontal = line.a.y == tip.y
            let dir = horizontal ? CGPoint(x: 1, y: 0) : CGPoint(x: 0, y: 1)
            if spec.showArrows { plan.arrows.append((tip, dir)) }
            ticks(dir, from: horizontal && !spec.showYAxis ? 1 : -n)
            if horizontal {
                named(.x, spec.xLabel, 16, st.color) { CGPoint(x: tip.x - $0.width - 2, y: o.y + 8) }
            } else {
                named(.y, spec.yLabel, 16, st.color) { CGPoint(x: o.x + 8, y: tip.y - $0.height - 2) }
            }
        }
        if spec.showOrigin, spec.showXAxis || spec.showYAxis { named(.origin, spec.originLabel, 14, numberColor) { CGPoint(x: o.x - 5 - $0.width, y: o.y - 5 - $0.height) } }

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
