import AppKit
import GeoKernel

/// 把画板画进 CGContext（屏幕、缩略图、PDF、PNG 共用同一份绘制代码）
@MainActor
struct SketchRenderer {
    var sketch: Sketch
    var geometry: [UUID: Geometry]
    var viewport: Viewport
    var selection: Set<UUID> = []
    var hover: UUID? = nil
    var showHidden = false
    /// 每个对象的不透明度（视频渲染用：淡入淡出）
    var opacity: [UUID: Double] = [:]
    /// 已经算好的自动标签位置（没有就自己算）
    var layout: [UUID: CGPoint]?

    static let accent = RGBA(0.18, 0.52, 1.0)
    static let labelDefault = RGBA(0.1, 0.1, 0.12)

    /// 动态文本求值用的上下文
    var evalContext: EvalContext { EvalContext.of(sketch, geometry: geometry) }

    private var visibleObjects: [GeoObject] {
        sketch.objects.filter { !$0.hidden || showHidden }
    }

    func draw(in ctx: some DrawingSurface) {
        ctx.saveGState()
        ctx.setLineJoin(.round)
        ctx.setLineCap(.round)
        let objs = visibleObjects
        let context = evalContext
        // 分层：坐标轴 → 多边形 / 角标记 → 圆 / 线 / 函数 / 立体 → 点
        func alpha(_ o: GeoObject) -> Double { (o.hidden ? 0.3 : 1) * (opacity[o.id] ?? 1) }
        for layer in -1..<4 {
            for obj in objs where Self.layer(of: obj.kind) == layer && alpha(obj) > 0.002 {
                ctx.beginGroup(Self.groupName(obj))
                ctx.saveGState()
                ctx.setAlpha(alpha(obj))
                drawObject(obj, in: ctx)
                ctx.restoreGState()
                ctx.endGroup()
            }
        }
        let layout = layout ?? Self.autoLayout(sketch: sketch, geometry: geometry, viewport: viewport, context: context, showHidden: showHidden)
        for obj in objs where alpha(obj) > 0.002 {
            ctx.beginGroup(obj.kind == .text ? Self.groupName(obj) : Self.groupName(obj) + " 标注")
            ctx.saveGState()
            ctx.setAlpha(alpha(obj))
            drawLabel(obj, context: context, layout: layout, in: ctx)
            ctx.restoreGState()
            ctx.endGroup()
        }
        ctx.restoreGState()
    }

    /// 导出 SVG 时这个对象那一组的名字（在 Illustrator、Affinity 的图层里看到的）
    static func groupName(_ o: GeoObject) -> String {
        o.name.isEmpty ? o.kind.rawValue : o.name
    }

    static func layer(of kind: ObjectKind) -> Int {
        switch kind {
        case .image: return -1
        case .axes: return 0
        case .polygon, .angle: return 1
        case .line, .circle, .function, .solid, .conic, .arc, .locus: return 2
        case .point, .slider: return 3
        case .text: return 99 // 在标注阶段绘制
        }
    }

    // MARK: 对象

    private func drawObject(_ obj: GeoObject, in ctx: some DrawingSurface) {
        guard let geo = geometry[obj.id] else { return }
        let st = obj.style
        let selected = selection.contains(obj.id)
        let hovered = hover == obj.id
        let extra: CGFloat = hovered ? 1 : 0

        switch geo {
        case .image(let a, let b):
            guard case .image(let spec) = obj.definition else { break }
            let rect = CGRect(from: viewport.toScreen(a), to: viewport.toScreen(b))
            if let img = ImageCache.image(spec.data) {
                ctx.saveGState()
                ctx.setAlpha((obj.hidden ? 0.3 : 1) * (opacity[obj.id] ?? 1) * spec.opacity)
                ctx.interpolationQuality = .high
                ctx.drawImage(img, in: rect)
                ctx.restoreGState()
            }
            if selected || hovered {
                ctx.setStrokeColor(Self.accent.withAlpha(selected ? 0.8 : 0.4))
                ctx.setLineWidth(1)
                ctx.stroke(rect)
            }

        case .axes:
            if case .axes(let spec) = obj.definition {
                drawAxes(spec, style: st, selected: selected || hovered, in: ctx)
            }

        case .polygon(let pts):
            let path = CGMutablePath()
            path.addLines(between: pts.map { viewport.toScreen($0) })
            path.closeSubpath()
            if st.fillOpacity > 0 {
                ctx.addPath(path)
                ctx.setFillColor(st.color.withAlpha(st.fillOpacity))
                ctx.fillPath()
            }
            stroke(path, style: st, selected: selected, extra: extra, in: ctx)

        case .fill(let f):
            let paths = f.loops.map { l -> CGPath in
                let p = CGMutablePath()
                p.addLines(between: l.map { viewport.toScreen($0) })
                p.closeSubpath()
                return p
            }
            if st.fillOpacity > 0, let first = paths.first {
                let all = paths.reduce(viewport.bounds) { $0.union($1.boundingBoxOfPath) }.insetBy(dx: -10, dy: -10)
                ctx.saveGState()
                ctx.addPath(first)
                ctx.clip()
                for p in paths.dropFirst() {
                    if f.op == .difference { ctx.addRect(all) }
                    ctx.addPath(p)
                    ctx.clip(using: .evenOdd)
                }
                ctx.setFillColor(st.color.withAlpha(st.fillOpacity))
                ctx.fill(all)
                ctx.restoreGState()
            }
            if selected || hovered || st.lineWidth > 0 {
                for p in paths { stroke(p, style: st, selected: selected, extra: extra, in: ctx) }
            }

        case .circle(let c, let r):
            let sc = viewport.toScreen(c)
            let sr = r * viewport.scale
            let rect = CGRect(x: sc.x - sr, y: sc.y - sr, width: 2 * sr, height: 2 * sr)
            let path = CGPath(ellipseIn: rect, transform: nil)
            if st.fillOpacity > 0 {
                ctx.addPath(path)
                ctx.setFillColor(st.color.withAlpha(st.fillOpacity))
                ctx.fillPath()
            }
            stroke(path, style: st, selected: selected, extra: extra, in: ctx)

        case .line(let l):
            // 坐标轴直线由坐标轴自己绘制，这里只在选中 / 悬停时高亮
            if case .axisLine = obj.definition {
                guard selected || hovered, let (a, b) = l.clipped(to: viewport.worldMin, viewport.worldMax) else { return }
                ctx.setStrokeColor(Self.accent.withAlpha(selected ? 0.45 : 0.3))
                ctx.setLineWidth(6)
                ctx.move(to: viewport.toScreen(a)); ctx.addLine(to: viewport.toScreen(b))
                ctx.strokePath()
                return
            }
            let margin = 20 / viewport.scale
            let lo = viewport.worldMin - Vec2(margin, margin)
            let hi = viewport.worldMax + Vec2(margin, margin)
            guard let (a, b) = l.clipped(to: lo, hi) else { return }
            let path = CGMutablePath()
            path.move(to: viewport.toScreen(a))
            if l.kind == .vector, let head = Self.vectorHead(from: viewport.toScreen(l.p), to: viewport.toScreen(l.q),
                                                             width: st.lineWidth, scale: st.arrowSize) {
                // 向量：杆子停在箭头里面，箭头单独填充
                path.addLine(to: head.shaftEnd)
                stroke(path, style: st, selected: selected, extra: extra, in: ctx)
                ctx.setFillColor(st.color.cgColor)
                ctx.addLines(between: head.polygon)
                ctx.closePath()
                ctx.fillPath()
            } else {
                path.addLine(to: viewport.toScreen(b))
                stroke(path, style: st, selected: selected, extra: extra, in: ctx)
            }

        case .point(let p):
            let sp = viewport.toScreen(p)
            let r = st.pointSize + extra
            if selected {
                ctx.setFillColor(Self.accent.withAlpha(0.35))
                ctx.fillEllipse(in: CGRect(x: sp.x - r - 4, y: sp.y - r - 4, width: 2 * r + 8, height: 2 * r + 8))
            }
            if !st.showDot {
                // 不画圆点的点：只在悬停时画个小圈，提示这里可以拖动
                if hovered {
                    ctx.setStrokeColor(Self.accent.withAlpha(0.8))
                    ctx.setLineWidth(1.2)
                    ctx.strokeEllipse(in: CGRect(x: sp.x - 5, y: sp.y - 5, width: 10, height: 10))
                }
                break
            }
            let rect = CGRect(x: sp.x - r, y: sp.y - r, width: 2 * r, height: 2 * r)
            ctx.setFillColor(st.color.cgColor)
            ctx.fillEllipse(in: rect)
            ctx.setStrokeColor(st.color.darker.cgColor)
            ctx.setLineWidth(1)
            ctx.strokeEllipse(in: rect)
            if obj.locked {
                // 固定点：中间画个白点区分
                ctx.setFillColor(.white)
                ctx.fillEllipse(in: rect.insetBy(dx: r * 0.55, dy: r * 0.55))
            }

        case .function(let f):
            let path = CGMutablePath()
            for run in Self.sample(f, viewport) where run.count >= 2 {
                path.addLines(between: run)
            }
            stroke(path, style: st, selected: selected, extra: extra, in: ctx)

        case .angle(let a):
            drawAngle(a, style: st, selected: selected, extra: extra, in: ctx)

        case .solid(let g):
            let spec: SolidSpec? = { if case .solid(let sp) = obj.definition { return sp }; return nil }()
            if !g.fill.isEmpty, st.fillOpacity > 0 {
                ctx.addLines(between: g.fill.map { viewport.toScreen($0) })
                ctx.closePath()
                ctx.setFillColor(st.color.withAlpha(st.fillOpacity))
                ctx.fillPath()
            }
            drawSolid(g, dashHidden: spec?.dashHidden ?? true, style: st, selected: selected, extra: extra, in: ctx)

        case .conic(let k):
            let path = CGMutablePath()
            if k.kind == .ellipse {
                let c = viewport.toScreen(k.center), sc = viewport.scale
                let u = k.axis * (k.a * sc), v = k.normal * (k.b * sc)
                path.addEllipse(in: CGRect(x: -1, y: -1, width: 2, height: 2),
                                transform: CGAffineTransform(a: u.x, b: u.y, c: v.x, d: v.y, tx: c.x, ty: c.y))
            } else {
                for run in k.samples(in: viewport.worldMin, viewport.worldMax, count: 500) where run.count >= 2 {
                    path.addLines(between: run.map { viewport.toScreen($0) })
                }
            }
            if k.kind == .ellipse, st.fillOpacity > 0 {
                ctx.addPath(path)
                ctx.setFillColor(st.color.withAlpha(st.fillOpacity))
                ctx.fillPath()
            }
            stroke(path, style: st, selected: selected, extra: extra, in: ctx)

        case .arc(let a):
            let c = viewport.toScreen(a.center), r = a.radius * viewport.scale
            let path = CGMutablePath()
            if a.sector {
                path.move(to: c)
                path.addLine(to: viewport.toScreen(a.startPoint))
                path.addArc(center: c, radius: r, startAngle: a.start, endAngle: a.start + a.sweep, clockwise: false)
                path.closeSubpath()
                if st.fillOpacity > 0 {
                    ctx.addPath(path)
                    ctx.setFillColor(st.color.withAlpha(st.fillOpacity))
                    ctx.fillPath()
                }
            } else {
                path.move(to: viewport.toScreen(a.startPoint))
                path.addArc(center: c, radius: r, startAngle: a.start, endAngle: a.start + a.sweep, clockwise: false)
            }
            stroke(path, style: st, selected: selected, extra: extra, in: ctx)

        case .polyline(let runs):
            let path = CGMutablePath()
            for run in runs where run.count >= 2 { path.addLines(between: run.map { viewport.toScreen($0) }) }
            stroke(path, style: st, selected: selected, extra: extra, in: ctx)

        case .slider(let sg):
            drawSlider(sg, name: obj.name, style: st, selected: selected || hovered, in: ctx)

        case .text, .undefined:
            break
        }
        // 线段上的等长标记
        if case .line(let l) = geo, l.kind.isFinite, st.marks > 0 {
            drawTicks(l, count: st.marks, style: st, in: ctx)
        }
    }

    // MARK: 向量箭头

    /// 向量的箭头（屏幕坐标）：与坐标轴箭头同形（带凹口），大小随线宽变化。
    /// shaftEnd 是杆子应该停下的位置（藏在箭头里面）。向量太短时返回 nil。
    static func vectorHead(from a: CGPoint, to tip: CGPoint, width: Double, scale: Double = 1) -> (polygon: [CGPoint], shaftEnd: CGPoint)? {
        let dx = tip.x - a.x, dy = tip.y - a.y
        let len = hypot(dx, dy)
        guard len > 1 else { return nil }
        let d = CGPoint(x: dx / len, y: dy / len), n = CGPoint(x: -d.y, y: d.x)
        let k = CGFloat(max(1, width / 1.5) * max(0.2, scale))
        let headLen = min(10 * k, len * 0.6), half = headLen * 0.4, notch = headLen * 0.25
        let base = CGPoint(x: tip.x - d.x * headLen, y: tip.y - d.y * headLen)
        let inner = CGPoint(x: base.x + d.x * notch, y: base.y + d.y * notch)
        let poly = [tip, CGPoint(x: base.x + n.x * half, y: base.y + n.y * half), inner,
                    CGPoint(x: base.x - n.x * half, y: base.y - n.y * half)]
        return (poly, CGPoint(x: inner.x + d.x * 1, y: inner.y + d.y * 1))
    }

    // MARK: 滑块

    /// 滑块轨道（屏幕坐标）：左端、长度
    static func sliderTrack(_ sg: SliderGeom, _ vp: Viewport) -> (start: CGPoint, length: CGFloat) {
        (vp.toScreen(sg.position), CGFloat(SliderGeom.screenLength))
    }

    private func drawSlider(_ sg: SliderGeom, name: String, style st: Style, selected: Bool, in ctx: some DrawingSurface) {
        let (p0, len) = Self.sliderTrack(sg, viewport)
        let knob = CGPoint(x: p0.x + len * CGFloat(sg.fraction), y: p0.y)
        ctx.saveGState()
        ctx.setLineDash(phase: 0, lengths: [])
        ctx.setLineCap(.round)
        ctx.setLineWidth(4)
        ctx.setStrokeColor(RGBA(0.75, 0.75, 0.78).cgColor)
        ctx.move(to: p0); ctx.addLine(to: CGPoint(x: p0.x + len, y: p0.y)); ctx.strokePath()
        ctx.setStrokeColor(st.color.cgColor)
        ctx.move(to: p0); ctx.addLine(to: knob); ctx.strokePath()
        if selected {
            ctx.setFillColor(Self.accent.withAlpha(0.3))
            ctx.fillEllipse(in: CGRect(x: knob.x - 11, y: knob.y - 11, width: 22, height: 22))
        }
        ctx.setFillColor(.white)
        ctx.fillEllipse(in: CGRect(x: knob.x - 7, y: knob.y - 7, width: 14, height: 14))
        ctx.setStrokeColor(st.color.cgColor)
        ctx.setLineWidth(2)
        ctx.strokeEllipse(in: CGRect(x: knob.x - 7, y: knob.y - 7, width: 14, height: 14))
        ctx.restoreGState()
        let decimals = sg.step > 0 ? max(0, Int(ceil(-log10(sg.step) - 1e-9))) : 2
        let text = "\(name)=\(AxesLayoutFormat.format(sg.value, decimals: min(4, decimals)))"
        let item = LatexRenderer.shared.item(text, size: 14, color: Self.labelDefault)
        LatexRenderer.shared.draw(item, at: CGPoint(x: p0.x, y: p0.y + 10), in: ctx)
    }

    // MARK: 函数 / 角 / 立体 / 等长标记

    /// 在可见范围内采样函数图像，返回若干段折线（屏幕坐标），在间断处断开
    static func sample(_ f: FunctionGeom, _ vp: Viewport) -> [[CGPoint]] {
        var runs: [[CGPoint]] = []
        var cur: [CGPoint] = []
        let h = vp.size.height
        func flush() { if cur.count >= 2 { runs.append(cur) }; cur = [] }
        func push(_ p: Vec2?) {
            guard let p else { flush(); return }
            var sp = vp.toScreen(p)
            if let last = cur.last, abs(sp.y - last.y) > h * 1.5 {
                flush()   // 渐近线
            }
            sp.y = min(max(sp.y, -h * 4), h * 5)
            cur.append(sp)
        }
        if f.isGraph {
            let lo = max(vp.worldMin.x, f.tMin ?? -.infinity)
            let hi = min(vp.worldMax.x, f.tMax ?? .infinity)
            guard hi > lo else { return [] }
            let n = max(2, Int((hi - lo) * vp.scale / 1.5))
            var prev: (x: Double, p: Vec2)?
            for i in 0...n {
                let x = lo + (hi - lo) * Double(i) / Double(n)
                let p = f.point(at: x)
                // 跳跃间断（取整函数、小数部分……）：在跳跃处断开，不画竖线
                if let a = prev, let p, abs(p.y - a.p.y) * vp.scale > 3,
                   let (l, r) = jump(f, a.x, x, a.p.y, p.y, vp.scale) {
                    push(l)
                    flush()
                    push(r)
                }
                push(p)
                prev = p.map { (x, $0) }
            }
        } else if f.isBaseGraph {
            // 变换过的函数图像：按画面里看得见的那段取点
            guard let range = f.visibleRange(vp.worldMin, vp.worldMax) else { return [] }
            let a = range.lowerBound, b = range.upperBound
            let n = min(6000, max(2, Int((b - a) * vp.scale * (f.map?.scale ?? 1) / 1.5)))
            var last: Vec2?
            for i in 0...n {
                let p = f.point(at: a + (b - a) * Double(i) / Double(n))
                // 渐近线：任何方向上的大跳都断开
                if let l = last, let p, l.distance(to: p) * vp.scale > Double(h) * 1.5 { flush() }
                push(p)
                last = p
            }
        } else if let a = f.tMin, let b = f.tMax {
            let n = 800
            for i in 0...n { push(f.point(at: a + (b - a) * Double(i) / Double(n))) }
        }
        flush()
        return runs
    }

    /// 在 [x0, x1] 里二分找跳跃：区间缩到不足 1e-6 像素时两端的差仍然明显（> 1.5 像素），就是跳跃间断。
    /// 返回跳跃左、右两侧的点；连续（只是陡）的曲线返回 nil。
    static func jump(_ f: FunctionGeom, _ x0: Double, _ x1: Double, _ y0: Double, _ y1: Double, _ scale: Double) -> (Vec2, Vec2)? {
        var a = x0, b = x1, ya = y0, yb = y1
        for _ in 0..<60 {
            if (b - a) * scale < 1e-6 { break }
            let m = (a + b) / 2
            guard let pm = f.point(at: m) else { return nil }
            // 跳跃在差得多的那一半
            if abs(pm.y - ya) >= abs(yb - pm.y) { b = m; yb = pm.y } else { a = m; ya = pm.y }
        }
        guard abs(yb - ya) * scale > 1.5 else { return nil }
        return (Vec2(a, ya), Vec2(b, yb))
    }

    private func drawAngle(_ a: AngleGeom, style st: Style, selected: Bool, extra: CGFloat, in ctx: some DrawingSurface) {
        let c = viewport.toScreen(a.vertex)
        let r = CGFloat(a.radius)
        let fill = st.fillOpacity > 0 ? st.color.withAlpha(st.fillOpacity) : nil
        ctx.setLineDash(phase: 0, lengths: [])
        if a.isRight {
            // 直角：画小方框
            let s = r * 0.6
            let u = CGPoint(x: cos(a.start), y: sin(a.start))
            let w = CGPoint(x: cos(a.start + a.sweep), y: sin(a.start + a.sweep))
            let p1 = CGPoint(x: c.x + u.x * s, y: c.y + u.y * s)
            let p3 = CGPoint(x: c.x + w.x * s, y: c.y + w.y * s)
            let p2 = CGPoint(x: p1.x + w.x * s, y: p1.y + w.y * s)
            if let fill {
                ctx.setFillColor(fill)
                ctx.addLines(between: [c, p1, p2, p3]); ctx.closePath(); ctx.fillPath()
            }
            let path = CGMutablePath()
            path.addLines(between: [p1, p2, p3])
            stroke(path, style: Style(color: st.color, lineWidth: st.lineWidth), selected: selected, extra: extra, in: ctx)
            return
        }
        let clockwise = a.sweep < 0
        let end = a.start + a.sweep
        if let fill {
            ctx.setFillColor(fill)
            ctx.move(to: c)
            ctx.addArc(center: c, radius: r, startAngle: a.start, endAngle: end, clockwise: clockwise)
            ctx.closePath()
            ctx.fillPath()
        }
        let path = CGMutablePath()
        for i in 0..<max(1, st.marks) {
            let ri = r + CGFloat(i) * 3.5
            path.move(to: CGPoint(x: c.x + ri * cos(a.start), y: c.y + ri * sin(a.start)))
            path.addArc(center: c, radius: ri, startAngle: a.start, endAngle: end, clockwise: clockwise)
        }
        stroke(path, style: Style(color: st.color, lineWidth: st.lineWidth), selected: selected, extra: extra, in: ctx)
    }

    private func drawSolid(_ g: SolidGeometry, dashHidden: Bool, style st: Style, selected: Bool, extra: CGFloat, in ctx: some DrawingSurface) {
        let vp = viewport
        func arcPath(_ a: SolidGeometry.Arc, into path: CGMutablePath) {
            let c = vp.toScreen(a.center)
            let k = vp.scale
            let t = CGAffineTransform(a: a.u.x * k, b: a.u.y * k, c: a.v.x * k, d: a.v.y * k, tx: c.x, ty: c.y)
            let start = a.point(a.t0)
            let sp = vp.toScreen(start)
            path.move(to: sp)
            path.addArc(center: .zero, radius: 1, startAngle: a.t0, endAngle: a.t1, clockwise: false, transform: t)
        }
        let hidden = CGMutablePath(), visible = CGMutablePath()
        // 首尾相接的线段连成一条路径，曲线截口的虚线才连贯
        var lastEnd: (Bool, Vec2)?
        for s in g.segments {
            let p = s.visible ? visible : hidden
            if let (v, e) = lastEnd, v == s.visible, e.distance(to: s.a) < 1e-12 {
                p.addLine(to: vp.toScreen(s.b))
            } else {
                p.move(to: vp.toScreen(s.a)); p.addLine(to: vp.toScreen(s.b))
            }
            lastEnd = (s.visible, s.b)
        }
        for a in g.arcs { arcPath(a, into: a.visible ? visible : hidden) }
        if dashHidden {
            var hs = st
            hs.dash = .dashed
            hs.lineWidth = max(0.5, st.lineWidth * 0.85)
            stroke(hidden, style: hs, selected: selected, extra: extra, in: ctx)
        }
        stroke(visible, style: st, selected: selected, extra: extra, in: ctx)
    }

    private func drawTicks(_ l: LineGeom, count: Int, style st: Style, in ctx: some DrawingSurface) {
        let a = viewport.toScreen(l.p), b = viewport.toScreen(l.q)
        let len = hypot(b.x - a.x, b.y - a.y)
        guard len > 1 else { return }
        let d = CGPoint(x: (b.x - a.x) / len, y: (b.y - a.y) / len)
        let n = CGPoint(x: -d.y, y: d.x)
        let m = CGPoint(x: (a.x + b.x) / 2, y: (a.y + b.y) / 2)
        let gap: CGFloat = 4, half: CGFloat = 5
        ctx.setStrokeColor(st.color.cgColor)
        ctx.setLineWidth(max(1, st.lineWidth * 0.9))
        ctx.setLineDash(phase: 0, lengths: [])
        for i in 0..<min(count, 4) {
            let off = (CGFloat(i) - CGFloat(min(count, 4) - 1) / 2) * gap
            let c = CGPoint(x: m.x + d.x * off, y: m.y + d.y * off)
            ctx.move(to: CGPoint(x: c.x - n.x * half, y: c.y - n.y * half))
            ctx.addLine(to: CGPoint(x: c.x + n.x * half, y: c.y + n.y * half))
        }
        ctx.strokePath()
    }

    private func stroke(_ path: CGPath, style st: Style, selected: Bool, extra: CGFloat, in ctx: some DrawingSurface) {
        if selected {
            if st.lineWidth <= 0 {
                // 无边框的多边形：选中时画一圈高亮
                ctx.addPath(path)
                ctx.setStrokeColor(Self.accent.withAlpha(0.6))
                ctx.setLineWidth(2)
                ctx.strokePath()
                return
            }
            ctx.addPath(path)
            ctx.setStrokeColor(Self.accent.withAlpha(0.35))
            ctx.setLineWidth(st.lineWidth + 7)
            ctx.setLineDash(phase: 0, lengths: [])
            ctx.strokePath()
        }
        guard st.lineWidth > 0 else { return }
        ctx.addPath(path)
        ctx.setStrokeColor(st.color.cgColor)
        ctx.setLineWidth(st.lineWidth + extra)
        Self.applyDash(st.dash, width: st.lineWidth, ctx)
        ctx.strokePath()
        ctx.setLineDash(phase: 0, lengths: [])
    }

    static func applyDash(_ dash: DashStyle, width: Double, _ ctx: some DrawingSurface) {
        let w = max(1, width / 1.5)
        switch dash {
        case .solid: ctx.setLineDash(phase: 0, lengths: [])
        case .dashed: ctx.setLineDash(phase: 0, lengths: [6 * w, 4 * w])
        case .dotted: ctx.setLineDash(phase: 0, lengths: [0.01, 3.5 * w])
        }
    }

    // MARK: 坐标轴

    private func drawAxes(_ spec: AxesSpec, style st: Style, selected: Bool, in ctx: some DrawingSurface) {
        guard let plan = AxesPlan.make(spec, style: st, viewport: viewport) else { return }
        func lines(_ ls: [AxesPlan.Line]) {
            for l in ls { ctx.move(to: l.a); ctx.addLine(to: l.b) }
            ctx.strokePath()
        }
        ctx.setStrokeColor(st.color.withAlpha(0.07))
        ctx.setLineWidth(0.5)
        lines(plan.minorGrid)
        ctx.setStrokeColor(st.color.withAlpha(0.2))
        ctx.setLineWidth(0.6)
        lines(plan.majorGrid)

        let color = selected ? Self.accent.cgColor : st.color.cgColor
        ctx.setStrokeColor(color)
        ctx.setFillColor(color)
        ctx.setLineWidth(st.lineWidth)
        lines(plan.axes)
        for a in plan.arrows {
            ctx.addLines(between: AxesPlan.arrowShape(tip: a.tip, dir: a.dir))
            ctx.closePath()
            ctx.fillPath()
        }
        lines(plan.ticks)
        for t in plan.texts {
            LatexRenderer.shared.draw(LatexRenderer.shared.item(t.latex, size: t.size, color: t.color), at: t.origin, in: ctx)
        }
    }

    // MARK: 标注

    private func drawLabel(_ obj: GeoObject, context: EvalContext, layout: [UUID: CGPoint], in ctx: some DrawingSurface) {
        guard let (item, origin) = Self.labelPlacement(obj, geometry: geometry, viewport: viewport, context: context, layout: layout) else { return }
        let rect = CGRect(origin: origin, size: item.size)
        if selection.contains(obj.id) || hover == obj.id {
            let path = CGPath(roundedRect: rect.insetBy(dx: -3, dy: -2), cornerWidth: 4, cornerHeight: 4, transform: nil)
            ctx.addPath(path)
            ctx.setFillColor(Self.accent.withAlpha(selection.contains(obj.id) ? 0.14 : 0.07))
            ctx.fillPath()
        }
        LatexRenderer.shared.draw(item, at: origin, in: ctx)
    }

    /// 标注锚点（屏幕坐标）
    static func labelAnchor(_ geo: Geometry, _ vp: Viewport) -> CGPoint? {
        switch geo {
        case .point(let p), .text(let p):
            return vp.toScreen(p)
        case .line(let l):
            switch l.kind {
            case .segment, .line, .vector: return vp.toScreen((l.p + l.q) / 2)
            case .ray: return vp.toScreen(l.p + l.direction.normalized * (60 / vp.scale))
            }
        case .circle(let c, let r):
            return vp.toScreen(c + Vec2(cos(.pi / 4), sin(.pi / 4)) * r)
        case .fill(let f):
            guard let l = f.loops.first, !l.isEmpty else { return nil }
            return vp.toScreen(l.reduce(.zero, +) / Double(l.count))
        case .polygon(let pts):
            guard !pts.isEmpty else { return nil }
            return vp.toScreen(pts.reduce(.zero, +) / Double(pts.count))
        case .function(let f):
            // 放在可见范围靠右的位置
            if f.isGraph {
                var x = vp.worldMax.x - 190 / vp.scale
                if let b = f.tMax { x = min(x, b) }
                if let a = f.tMin { x = max(x, a) }
                return f.point(at: x).map { vp.toScreen($0) }
            }
            guard let v = f.visibleRange(vp.worldMin, vp.worldMax) else { return nil }
            let a = v.lowerBound, b = v.upperBound
            return f.point(at: a + (b - a) * 0.8).map { vp.toScreen($0) }
        case .angle(let a):
            let mid = a.start + a.sweep / 2
            let r = (a.isRight ? a.radius * 0.6 * 1.4 : a.radius) + 6
            return CGPoint(x: vp.toScreen(a.vertex).x + r * cos(mid), y: vp.toScreen(a.vertex).y + r * sin(mid))
        case .conic(let k):
            let t: Double
            switch k.kind {
            case .ellipse: t = .pi / 4
            case .hyperbola: t = 0.5
            case .parabola: t = 3 * k.a
            }
            return k.point(at: t).map { vp.toScreen($0) }
        case .arc(let a):
            return vp.toScreen(a.point(at: a.start + a.sweep / 2))
        case .polyline(let runs):
            guard let run = runs.first, !run.isEmpty else { return nil }
            return vp.toScreen(run[run.count * 3 / 4])
        case .axes, .solid, .slider, .image, .undefined:
            return nil
        }
    }

    /// 标注的排版结果和左下角位置；nil 表示不显示
    /// layout：自动避让的结果（autoLayout）
    static func labelPlacement(_ obj: GeoObject, geometry: [UUID: Geometry], viewport vp: Viewport,
                               context: EvalContext, layout: [UUID: CGPoint] = [:]) -> (LatexRenderer.Item, CGPoint)? {
        guard obj.kind != .axes, let geo = geometry[obj.id], geo.isDefined else { return nil }
        let isText = obj.kind == .text
        if !isText && !obj.label.visible { return nil }
        let raw = isText ? (obj.label.text ?? "") : obj.labelLatex
        let latex = DynamicText.substitute(raw, context: context)
        guard !latex.isEmpty, let anchor = labelAnchor(geo, vp) else { return nil }
        let color = isText ? obj.style.color : (obj.label.color ?? labelDefault)
        let item = LatexRenderer.shared.item(latex, size: obj.label.fontSize, color: color, display: isText)
        if obj.label.auto, let origin = layout[obj.id] { return (item, origin) }
        return (item, CGPoint(x: anchor.x + obj.label.offset.x, y: anchor.y + obj.label.offset.y))
    }

    /// 立体图形顶点的标签先试的方向：连到它的所有线段 / 棱之间最大的空隙
    static func vertexLabelDirection(_ p: Vec2, geometry: [UUID: Geometry]) -> Vec2 {
        let tol = 1e-7 * max(1, p.length)
        var dirs: [Vec2] = []
        func consider(_ a: Vec2, _ b: Vec2) {
            if a.distance(to: p) < tol { dirs.append(b - a) } else if b.distance(to: p) < tol { dirs.append(a - b) }
        }
        var hasArcAround = false
        for g in geometry.values {
            switch g {
            case .solid(let sg):
                for s in sg.segments { consider(s.a, s.b) }
                if sg.arcs.contains(where: { $0.center.distance(to: p) < tol }) { hasArcAround = true }
            case .line(let l) where l.kind != .line:
                consider(l.p, l.q)
                if l.kind == .ray, l.p.distance(to: p) < tol { dirs.append(l.direction) }
            default:
                break
            }
        }
        // 圆心类的点（O、O₁）：放在右下方
        let fallback = hasArcAround ? Vec2(0.6, -1).normalized : Vec2(1, -1).normalized
        return LabelPlacement.freeDirection(dirs, fallback: fallback)
    }

    /// 自动避让：安排所有“自动”标签的位置。没有这样的标签时不做任何计算
    static func autoLayout(sketch: Sketch, geometry: [UUID: Geometry], viewport vp: Viewport, context: EvalContext,
                           showHidden: Bool = false) -> [UUID: CGPoint] {
        func isVertex(_ o: GeoObject) -> Bool { if case .solidVertex = o.definition { return true }; return false }
        let objs = sketch.objects.filter { !$0.hidden || showHidden }
        guard objs.contains(where: { $0.label.auto && $0.label.visible && $0.kind != .text }) else { return [:] }

        var ob = LabelLayout.Obstacles(view: .init(x: 0, y: 0, w: vp.size.width, h: vp.size.height))
        var requests: [LabelLayout.Request] = []
        func path(_ pts: [CGPoint], closed: Bool = false, weight: Double = 1) {
            guard pts.count > 1 else { return }
            for i in 1..<pts.count { ob.segments.append(.init(pts[i - 1].vec, pts[i].vec, weight: weight)) }
            if closed { ob.segments.append(.init(pts[pts.count - 1].vec, pts[0].vec, weight: weight)) }
        }
        // 避让用的粗略采样：每 4 个屏幕点取一个
        func coarse(_ f: FunctionGeom) -> [[CGPoint]] {
            guard let v = f.visibleRange(vp.worldMin, vp.worldMax) else { return [] }
            let a = v.lowerBound, b = v.upperBound
            let n = f.isBaseGraph ? min(2000, max(8, Int((b - a) * vp.scale * (f.map?.scale ?? 1) / 4))) : 240
            var runs: [[CGPoint]] = [[]]
            for i in 0...n {
                let p = f.point(at: a + (b - a) * Double(i) / Double(n)).map { vp.toScreen($0) }
                if let p, abs(p.x) < 1e5, abs(p.y) < 1e5 {
                    if let last = runs.last?.last, abs(last.y - p.y) > vp.size.height { runs.append([]) }
                    runs[runs.count - 1].append(p)
                } else if runs.last?.isEmpty == false {
                    runs.append([])
                }
            }
            return runs
        }
        func ring(_ n: Int, _ at: (Double) -> Vec2) -> [CGPoint] { (0...n).map { vp.toScreen(at(Double($0) / Double(n))) } }
        for o in objs {
            guard let geo = geometry[o.id] else { continue }
            switch geo {
            case .point(let p):
                if o.style.showDot { ob.dots.append((vp.toScreen(p).vec, o.style.pointSize)) }
            case .line(let l):
                if case .axisLine = o.definition { break }
                if let (a, b) = l.clipped(to: vp.worldMin, vp.worldMax) { path([vp.toScreen(a), vp.toScreen(b)]) }
            case .circle(let c, let r):
                path(ring(72) { c + Vec2(cos(2 * .pi * $0), sin(2 * .pi * $0)) * r })
            case .polygon(let pts):
                if o.style.lineWidth > 0 { path(pts.map { vp.toScreen($0) }, closed: true) }
            case .function(let f):
                for run in coarse(f) { path(run) }
            case .conic(let k):
                for run in k.samples(in: vp.worldMin, vp.worldMax, count: 120) { path(run.map { vp.toScreen($0) }) }
            case .arc(let a):
                path(ring(48) { a.point(at: a.start + a.sweep * $0) })
                if a.sector { path([a.startPoint, a.center, a.endPoint].map { vp.toScreen($0) }) }
            case .polyline(let runs):
                for run in runs { path(run.map { vp.toScreen($0) }) }
            case .solid(let sg):
                for s in sg.segments { path([vp.toScreen(s.a), vp.toScreen(s.b)]) }
                for arc in sg.arcs { path(ring(32) { arc.point(arc.t0 + (arc.t1 - arc.t0) * $0) }) }
            case .angle(let a):
                let c = vp.toScreen(a.vertex)
                path((0...12).map { i in
                    let t = a.start + a.sweep * Double(i) / 12
                    return CGPoint(x: c.x + a.radius * cos(t), y: c.y + a.radius * sin(t))
                })
            case .slider(let sg):
                let (p0, len) = sliderTrack(sg, vp)
                ob.boxes.append(.init(x: p0.x - 8, y: p0.y - 8, w: len + 16, h: 34))
            case .axes:
                guard case .axes(let spec) = o.definition, let plan = AxesPlan.make(spec, style: o.style, viewport: vp) else { break }
                for l in plan.axes { path([l.a, l.b], weight: 0.5) }
                for t in plan.texts { ob.boxes.append(.init(x: t.origin.x, y: t.origin.y, w: t.box.width, h: t.box.height)) }
            case .text, .image, .fill, .undefined:
                break
            }
            guard o.kind != .axes, o.kind != .image, o.label.visible || o.kind == .text else { continue }
            if o.label.auto, o.kind != .text {
                let raw = DynamicText.substitute(o.labelLatex, context: context)
                guard geo.isDefined, !raw.isEmpty, let anchor = labelAnchor(geo, vp) else { continue }
                let size = LatexRenderer.shared.item(raw, size: o.label.fontSize, color: o.label.color ?? labelDefault).size
                var r = LabelLayout.Request(id: o.id, anchor: anchor.vec, size: Vec2(size.width, size.height),
                                            gap: o.kind == .point ? (o.style.showDot ? o.style.pointSize + 1 : 2) : 4)
                if o.kind == .point, o.style.showDot { r.clearance = 3 }
                if isVertex(o), case .point(let p) = geo {
                    r.prefer = vertexLabelDirection(p, geometry: geometry)
                    r.gap = o.style.pointSize + 1
                    r.margin = 2
                }
                if case .angle(let a) = geo {
                    r.direction = Vec2(cos(a.start + a.sweep / 2), sin(a.start + a.sweep / 2))
                    r.gap = 0
                }
                requests.append(r)
            } else if let r = labelRect(o, geometry: geometry, viewport: vp, context: context) {
                ob.boxes.append(.init(x: r.minX, y: r.minY, w: r.width, h: r.height))
            }
        }
        return LabelLayout.place(requests, around: ob).mapValues { CGPoint($0) }
    }

    static func labelRect(_ obj: GeoObject, geometry: [UUID: Geometry], viewport vp: Viewport,
                          context: EvalContext, layout: [UUID: CGPoint] = [:]) -> CGRect? {
        guard let (item, origin) = labelPlacement(obj, geometry: geometry, viewport: vp, context: context, layout: layout) else { return nil }
        return CGRect(origin: origin, size: item.size)
    }

    // MARK: 内容范围（导出裁剪 / 缩略图适配）

    /// 可见内容在屏幕上的包围盒；含坐标轴时返回整个视图
    func contentBounds() -> CGRect? {
        var rect: CGRect?
        func add(_ r: CGRect) { rect = rect.map { $0.union(r) } ?? r }
        let context = evalContext
        let layout = Self.autoLayout(sketch: sketch, geometry: geometry, viewport: viewport, context: context)
        for obj in visibleObjects where !obj.hidden {
            // 作图用的轴线自己不画
            if case .axisLine = obj.definition { continue }
            guard let geo = geometry[obj.id] else { continue }
            switch geo {
            case .axes:
                guard case .axes(let spec) = obj.definition,
                      let frame = AxesPlan.make(spec, style: obj.style, viewport: viewport)?.frame else { return viewport.bounds }
                if !frame.isNull { add(frame) }
            case .point(let p):
                let s = viewport.toScreen(p), r = obj.style.pointSize + 1
                add(CGRect(x: s.x - r, y: s.y - r, width: 2 * r, height: 2 * r))
            case .line(let l):
                if let (a, b) = l.clipped(to: viewport.worldMin, viewport.worldMax) {
                    add(CGRect(from: viewport.toScreen(a), to: viewport.toScreen(b)))
                }
            case .circle(let c, let r):
                let s = viewport.toScreen(c), sr = r * viewport.scale
                add(CGRect(x: s.x - sr, y: s.y - sr, width: 2 * sr, height: 2 * sr))
            case .fill(let f):
                for p in f.loops.first ?? [] { add(CGRect(origin: viewport.toScreen(p), size: .zero)) }
            case .polygon(let pts):
                for p in pts { add(CGRect(origin: viewport.toScreen(p), size: .zero)) }
            case .function(let f):
                for run in Self.sample(f, viewport) {
                    for p in run where viewport.bounds.contains(p) { add(CGRect(origin: p, size: .zero)) }
                }
            case .angle(let a):
                let c = viewport.toScreen(a.vertex), r = a.radius + 8
                add(CGRect(x: c.x - r, y: c.y - r, width: 2 * r, height: 2 * r))
            case .solid(let g):
                for p in g.outlinePoints + g.fill { add(CGRect(origin: viewport.toScreen(p), size: .zero).insetBy(dx: -2, dy: -2)) }
            case .conic(let k):
                for run in k.samples(in: viewport.worldMin, viewport.worldMax, count: 120) {
                    for w in run {
                        let p = viewport.toScreen(w)
                        if viewport.bounds.contains(p) { add(CGRect(origin: p, size: .zero)) }
                    }
                }
            case .arc(let a):
                for i in 0...24 { add(CGRect(origin: viewport.toScreen(a.point(at: a.start + a.sweep * Double(i) / 24)), size: .zero)) }
                if a.sector { add(CGRect(origin: viewport.toScreen(a.center), size: .zero)) }
            case .polyline(let runs):
                for run in runs { for w in run { add(CGRect(origin: viewport.toScreen(w), size: .zero)) } }
            case .slider(let sg):
                let (p0, len) = Self.sliderTrack(sg, viewport)
                add(CGRect(x: p0.x - 8, y: p0.y - 8, width: len + 16, height: 34))
            case .image(let a, let b):
                add(CGRect(from: viewport.toScreen(a), to: viewport.toScreen(b)))
            case .text, .undefined: break
            }
            if let lr = Self.labelRect(obj, geometry: geometry, viewport: viewport, context: context, layout: layout) { add(lr) }
        }
        return rect
    }

    /// 让所有有限对象适配到给定尺寸的视口
    static func fittingView(for sketch: Sketch, geometry: [UUID: Geometry], size: CGSize, padding: CGFloat = 24, including extra: [Vec2] = []) -> ViewState? {
        var lo = Vec2(.infinity, .infinity), hi = Vec2(-.infinity, -.infinity)
        func add(_ p: Vec2) {
            lo = Vec2(min(lo.x, p.x), min(lo.y, p.y)); hi = Vec2(max(hi.x, p.x), max(hi.y, p.y))
        }
        for obj in sketch.objects where !obj.hidden {
            switch geometry[obj.id] {
            case .point(let p)?, .text(let p)?: add(p)
            case .circle(let c, let r)?: add(c - Vec2(r, r)); add(c + Vec2(r, r))
            case .polygon(let pts)?: pts.forEach(add)
            case .fill(let f)?: f.loops.first?.forEach(add)
            case .line(let l)? where l.kind.isFinite: add(l.p); add(l.q)
            case .solid(let g)?: (g.outlinePoints + g.fill).forEach(add)
            case .angle(let a)?: add(a.vertex)
            case .conic(let k)? where k.kind == .ellipse:
                k.samples(in: .zero, .zero, count: 72).flatMap { $0 }.forEach(add)
            case .conic(let k)?:
                add(k.center); k.foci.forEach(add)
            case .arc(let a)?:
                for i in 0...16 { add(a.point(at: a.start + a.sweep * Double(i) / 16)) }
            case .polyline(let runs)?: runs.flatMap { $0 }.forEach(add)
            case .slider(let sg)?: add(sg.position)
            case .image(let a, let b)?: add(a); add(b)
            case .axes?:
                guard case .axes(let spec) = obj.definition else { break }
                if spec.xFinite { add(Vec2(spec.xMin, 0)); add(Vec2(spec.xMax, 0)) }
                if spec.yFinite { add(Vec2(0, spec.yMin)); add(Vec2(0, spec.yMax)) }
            default: break
            }
        }
        extra.forEach(add)
        guard lo.x.isFinite, hi.x.isFinite else { return nil }
        let w = max(hi.x - lo.x, 1e-6), h = max(hi.y - lo.y, 1e-6)
        let scale = min((size.width - 2 * padding) / w, (size.height - 2 * padding) / h)
        return ViewState(center: (lo + hi) / 2, scale: max(2, min(scale, 2000)))
    }
}
