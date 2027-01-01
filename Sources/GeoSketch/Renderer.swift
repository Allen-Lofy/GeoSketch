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
    /// 是否显示手写批注（屏幕、导出统一跟随）
    var showInk = true
    /// 是否绘制操作按钮（画布上默认显示；导出时按“导出时包含按钮”设置控制，默认关）
    var showButtons = true
    /// 当前被按下的操作按钮（绘制按下反馈）
    var pressedButton: UUID? = nil
    /// 处于激活态的操作按钮（动画播放中 / 移动已到位可复原 / 系列运行中）
    var activeButtons: Set<UUID> = []
    /// 每个对象的不透明度（视频渲染用：淡入淡出）
    var opacity: [UUID: Double] = [:]
    /// 已经算好的自动标签位置（没有就自己算）
    var layout: [UUID: CGPoint]?
    /// 只画哪些对象的图形（nil：全部）。画布拖动时分两次画：不变的对象画进缓存，变化的每帧重画（见 CanvasNSView）
    var shapes: Set<UUID>?
    /// 追踪留下的痕迹（导出时带上；画布上由叠加层画）
    var traces: [(color: RGBA, points: [Vec2])] = []
    /// 画不画标注
    var labels = true
    /// 画到屏幕上的位图时为 true：长直线分块画、网格逐条画，CoreGraphics 只处理线条附近的像素，快很多。
    /// 导出 PDF、SVG 时不能这样（文件里会多出很多裁剪和小路径）
    var raster = false
    /// 正在编辑的画布：不画圆点的点，画个淡色小点
    var editing = false

    static let accent = RGBA(0.18, 0.52, 1.0)
    static let labelDefault = RGBA.black

    /// 动态文本求值用的上下文
    var evalContext: EvalContext { EvalContext.of(sketch, geometry: geometry) }

    private var visibleObjects: [GeoObject] {
        sketch.objects.filter { (!$0.hidden || showHidden) && ($0.kind != .ink || showInk) && ($0.kind != .button || showButtons) }
    }

    static func drawTrace(_ pts: [Vec2], _ color: RGBA, _ vp: Viewport, in ctx: some DrawingSurface) {
        guard pts.count >= 2 else { return }
        ctx.saveGState()
        ctx.setStrokeColor(color.withAlpha(0.55))
        ctx.setLineWidth(1.8)
        ctx.setLineJoin(.round)
        ctx.addLines(between: pts.map { vp.toScreen($0) })
        ctx.strokePath()
        ctx.restoreGState()
    }

    func draw(in ctx: some DrawingSurface) {
        ctx.saveGState()
        ctx.setLineJoin(.round)
        ctx.setLineCap(.round)
        let objs = visibleObjects
        let context = evalContext
        // 分层：图片 → 坐标轴 → 荧光笔 → 多边形 / 角标记 → 圆 / 线 / 函数 / 立体 → 点 / 滑块 → 钢笔批注
        func alpha(_ o: GeoObject) -> Double { (o.hidden ? 0.3 : 1) * (opacity[o.id] ?? 1) }
        for layer in Self.layerRange {
            for obj in objs where Self.layer(of: obj) == layer && alpha(obj) > 0.002 && shapes.map({ $0.contains(obj.id) }) ?? true {
                ctx.beginGroup(Self.groupName(obj))
                ctx.saveGState()
                ctx.setAlpha(alpha(obj))
                drawObject(obj, in: ctx)
                ctx.restoreGState()
                ctx.endGroup()
            }
        }
        for t in traces { Self.drawTrace(t.points, t.color, viewport, in: ctx) }
        guard labels else { ctx.restoreGState(); return }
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

    static let layerRange = -1...6

    static func layer(of obj: GeoObject) -> Int {
        if case .ink(let spec) = obj.definition {
            // 荧光笔画在几何图形下面，钢笔画在几何图形上面
            return spec.highlighter ? 1 : 5
        }
        return layer(of: obj.kind)
    }

    static func layer(of kind: ObjectKind) -> Int {
        switch kind {
        case .image: return -1
        case .axes, .grid: return 0
        case .polygon, .angle: return 2
        case .line, .circle, .function, .solid, .conic, .arc, .locus, .iteration, .sequence: return 3
        case .point, .slider: return 4
        case .ink: return 5
        case .button: return 6
        case .text: return 99 // 在标注阶段绘制
        }
    }

    // MARK: 对象

    private func drawObject(_ obj: GeoObject, in ctx: some DrawingSurface) {
        guard let geo = geometry[obj.id] else { return }
        let selected = selection.contains(obj.id)
        let hovered = hover == obj.id
        drawGeometry(geo, of: obj, selected: selected, hovered: hovered, in: ctx)
    }

    func drawGeometry(_ geo: Geometry, of obj: GeoObject, selected: Bool, hovered: Bool, in ctx: some DrawingSurface) {
        let st = obj.style
        let extra: CGFloat = hovered ? 1 : 0

        switch geo {
        case .image(let g):
            let corners = g.corners.map(viewport.toScreen)
            ctx.saveGState()
            ctx.setAlpha((obj.hidden ? 0.3 : 1) * (opacity[obj.id] ?? 1) * g.opacity)
            if case .image(let spec) = obj.definition, spec.space != nil {
                SpaceFigure.draw(spec, in: CGRect(from: corners[0], to: corners[2]), ctx: ctx)
            } else if let img = ImageCache.composite(g) {
                // 将单位正方形映射到图片的实际四角。屏幕、矢量和位图导出共用同一个变换。
                let a = corners[0], b = corners[1], d = corners[3]
                ctx.concatenate(CGAffineTransform(a: b.x - a.x, b: b.y - a.y, c: d.x - a.x, d: d.y - a.y, tx: a.x, ty: a.y))
                ctx.interpolationQuality = .high
                ctx.drawImage(img, in: CGRect(x: 0, y: 0, width: 1, height: 1))
            }
            ctx.restoreGState()
            if selected || hovered {
                ctx.setStrokeColor(Self.accent.withAlpha(selected ? 0.8 : 0.4))
                ctx.setLineWidth(1)
                ctx.beginPath()
                ctx.addLines(between: corners)
                ctx.closePath()
                ctx.strokePath()
            }

        case .axes:
            if case .axes(let spec) = obj.definition {
                drawAxes(spec, style: st, selected: selected || hovered, in: ctx)
            }

        case .grid(let a, let b):
            guard case .grid(let spec) = obj.definition, let plan = AxesPlan.make(spec, style: st, viewport: viewport) else { break }
            let pens = AxesPlan.pens(spec, st)
            for (lines, pen) in [(plan.minorGrid, pens.thin), (plan.majorGrid, pens.heavy)] where !lines.isEmpty && pen.lineWidth > 0 {
                let path = CGMutablePath()
                for l in lines { path.move(to: l.a); path.addLine(to: l.b) }
                stroke(path, style: pen, selected: false, extra: 0, in: ctx)
            }
            var rest = plan
            (rest.minorGrid, rest.majorGrid) = ([], [])
            drawAxes(rest, style: st, selected: selected || hovered, in: ctx)
            if selected || hovered {
                ctx.saveGState()
                ctx.setStrokeColor(Self.accent.withAlpha(selected && !spec.hasAxes ? 0.8 : 0.4))
                ctx.setLineWidth(1)
                if spec.hasAxes { ctx.setLineDash(phase: 0, lengths: [4, 3]) }   // 坐标轴：虚线框出范围，角上的手柄才看得出属于谁
                ctx.stroke(CGRect(from: viewport.toScreen(a), to: viewport.toScreen(b)))
                ctx.restoreGState()
            }

        case .polygon(let pts):
            let path = CGMutablePath()
            path.addLines(between: pts.map { viewport.toScreen($0) })
            path.closeSubpath()
            if st.fillOpacity > 0 { paintFill(path, style: st, in: ctx) }
            stroke(path, style: st, selected: selected, extra: extra, in: ctx)

        case .fill(let f):
            let paths = f.loops.map { l -> CGPath in
                let p = CGMutablePath()
                p.addLines(between: l.map { viewport.toScreen($0) })
                p.closeSubpath()
                return p
            }
            if st.fillOpacity > 0, f.op == .region {
                // 填充工具：几块面（含洞）按奇偶规则一起填
                let all = CGMutablePath()
                for p in paths { all.addPath(p) }
                paintFill(all, rule: .evenOdd, style: st, in: ctx)
            } else if st.fillOpacity > 0, let first = paths.first {
                let all = paths.reduce(viewport.bounds) { $0.union($1.boundingBoxOfPath) }.insetBy(dx: -10, dy: -10)
                ctx.saveGState()
                ctx.addPath(first)
                ctx.clip()
                for p in paths.dropFirst() {
                    if f.op == .difference { ctx.addRect(all) }
                    ctx.addPath(p)
                    ctx.clip(using: .evenOdd)
                }
                if st.pattern == .solid {
                    ctx.setFillColor(st.color.withAlpha(st.fillOpacity))
                    ctx.fill(all)
                } else {
                    // 结果总在第一个图形里面，图案只铺到它的范围
                    drawPattern(st, in: first.boundingBoxOfPath, ctx: ctx)
                }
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
            if st.fillOpacity > 0 { paintFill(path, style: st, in: ctx) }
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
                if raster {
                    tiled(viewport.toScreen(a), viewport.toScreen(b), width: st.lineWidth + extra + (selected ? 7 : 0), in: ctx) {
                        stroke(path, style: st, selected: selected, extra: extra, in: ctx)
                    }
                } else {
                    stroke(path, style: st, selected: selected, extra: extra, in: ctx)
                }
            }

        case .point(let p):
            let sp = viewport.toScreen(p)
            let r = st.pointSize + extra
            if selected {
                ctx.setFillColor(Self.accent.withAlpha(0.35))
                ctx.fillEllipse(in: CGRect(x: sp.x - r - 4, y: sp.y - r - 4, width: 2 * r + 8, height: 2 * r + 8))
            }
            if !st.showDot {
                if editing {
                    // 编辑时的淡色小点，方便找到和拖动；导出没有
                    ctx.setFillColor(Self.accent.withAlpha(0.45))
                    ctx.fillEllipse(in: CGRect(x: sp.x - 2.5, y: sp.y - 2.5, width: 5, height: 5))
                }
                // 悬停时画个小圈，提示这里可以拖动
                if hovered {
                    ctx.setStrokeColor(Self.accent.withAlpha(0.8))
                    ctx.setLineWidth(1.2)
                    ctx.strokeEllipse(in: CGRect(x: sp.x - 5, y: sp.y - 5, width: 10, height: 10))
                }
                break
            }
            let rect = CGRect(x: sp.x - r, y: sp.y - r, width: 2 * r, height: 2 * r)
            ctx.setFillColor(st.pointFill(on: sketch.background).cgColor)
            ctx.fillEllipse(in: rect)
            ctx.setStrokeColor(st.pointOutline.cgColor)
            ctx.setLineWidth(1)
            ctx.strokeEllipse(in: rect)
            if obj.locked && !st.hollow {
                // 固定点：中间画个白点区分
                ctx.setFillColor(.white)
                ctx.fillEllipse(in: rect.insetBy(dx: r * 0.55, dy: r * 0.55))
            }

        case .implicit(let f):
            let path = CGMutablePath()
            for run in Self.sample(f, viewport) { path.addLines(between: run) }
            stroke(path, style: st, selected: selected, extra: extra, in: ctx)

        case .function(let f):
            let path = CGMutablePath()
            for run in Self.sample(f, viewport) where run.count >= 2 {
                path.addLines(between: run)
            }
            stroke(path, style: st, selected: selected, extra: extra, in: ctx)
            drawPiecewiseEndpoints(f, style: st, extra: extra, in: ctx)

        case .angle(let a):
            drawAngle(Self.rightAngleShown(a, st), style: st, selected: selected, extra: extra, in: ctx)

        case .solid(let g):
            let spec: SolidSpec? = { if case .solid(let sp) = obj.definition { return sp }; return nil }()
            if !g.fill.isEmpty, st.fillOpacity > 0 {
                let path = CGMutablePath()
                path.addLines(between: g.fill.map { viewport.toScreen($0) })
                path.closeSubpath()
                paintFill(path, style: st, in: ctx)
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
            if k.kind == .ellipse, st.fillOpacity > 0 { paintFill(path, style: st, in: ctx) }
            stroke(path, style: st, selected: selected, extra: extra, in: ctx)

        case .arc(let a):
            let c = viewport.toScreen(a.center), r = a.radius * viewport.scale
            let path = CGMutablePath()
            if a.sector {
                path.move(to: c)
                path.addLine(to: viewport.toScreen(a.startPoint))
                path.addArc(center: c, radius: r, startAngle: a.start, endAngle: a.start + a.sweep, clockwise: false)
                path.closeSubpath()
                if st.fillOpacity > 0 { paintFill(path, style: st, in: ctx) }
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
            // 写了标注（LaTeX）就用它，比如变量叫 t、显示成 θ
            drawSlider(sg, name: obj.label.text.flatMap { $0.isEmpty ? nil : $0 } ?? obj.name, style: st, selected: selected || hovered, in: ctx)

        case .ink(let pts):
            let hl: Bool = { if case .ink(let s) = obj.definition { return s.highlighter }; return false }()
            Self.drawInk(points: pts, highlighter: hl, style: st, viewport: viewport, selected: selected, hovered: hovered, in: ctx)

        case .button:
            if case .button(let spec) = obj.definition {
                drawButton(obj, spec: spec, selected: selected, hovered: hovered,
                           pressed: pressedButton == obj.id, active: activeButtons.contains(obj.id), in: ctx)
            }

        case .iterationCopies:
            drawIterationCopies(geo, selected: selected, hovered: hovered, in: ctx)

        case .sequence(let seq):
            drawSequence(seq, of: obj, style: st, selected: selected, hovered: hovered, in: ctx)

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

    /// 滑块名是希腊字母的拼写（omega、varphi……）时显示成字母本身
    static func greekName(_ name: String) -> String {
        let map: [String: String] = [
            "alpha": "α", "beta": "β", "gamma": "γ", "delta": "δ", "epsilon": "ε", "varepsilon": "ε", "zeta": "ζ", "eta": "η",
            "theta": "θ", "vartheta": "ϑ", "lambda": "λ", "mu": "μ", "nu": "ν", "xi": "ξ", "rho": "ρ", "sigma": "σ", "tau": "τ",
            "phi": "φ", "varphi": "φ", "chi": "χ", "psi": "ψ", "omega": "ω", "Omega": "Ω", "Delta": "Δ", "Phi": "Φ", "Lambda": "Λ",
        ]
        return map[name] ?? name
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
        let decimals = sg.step > 0 ? max(0, Int(limited: ceil(-log10(sg.step) - 1e-9))) : 2
        let text = "\(Self.greekName(name))=\(AxesLayoutFormat.format(sg.value, decimals: min(4, decimals)))"
        let item = LatexRenderer.shared.item(text, size: 14, color: Self.labelDefault)
        LatexRenderer.shared.draw(item, at: CGPoint(x: p0.x, y: p0.y + 10), in: ctx)
    }

    // MARK: 函数 / 角 / 立体 / 等长标记

    static func sample(_ f: ImplicitGeom, _ vp: Viewport) -> [[CGPoint]] {
        f.samples(in: vp.worldMin, vp.worldMax, pixel: 1 / vp.scale).map { $0.map { vp.toScreen($0) } }
    }

    /// 在可见范围内采样函数图像，返回若干段折线（屏幕坐标），在间断处断开。
    /// 自适应：先每 4 个屏幕点取一个，再在弯得厉害、线段太长、定义域边界的地方对半细分
    /// （思路参考 GeoGebra 的 CurveSegmentPlotter：按屏幕上的距离和弯曲程度决定要不要再分）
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
        if case .piecewise(let pw) = f.form {
            guard let range = f.visibleRange(vp.worldMin, vp.worldMax) else { return [] }
            let segs = pw.visibleSegments(in: range)
            let scaleFactor = f.map?.scale ?? 1
            for seg in segs {
                let lo = max(seg.lo ?? range.lowerBound, range.lowerBound)
                let hi = min(seg.hi ?? range.upperBound, range.upperBound)
                guard hi > lo + 1e-12 else { continue }
                let steps = min(4000, max(2, Int(limited: (hi - lo) * vp.scale * scaleFactor / 4)))
                let eval: (Double) -> Vec2? = { f.piecewiseSegmentPoint(seg, at: $0) }
                let samples = adaptive(lo, hi, steps: steps, visible: vp.bounds, eval, screen: { vp.toScreen($0) })
                if f.isGraph {
                    var prev: (x: Double, p: Vec2)?
                    for s in samples {
                        let p = s.p
                        if s.rough, let a = prev, let p, abs(p.y - a.p.y) * vp.scale > 1.5,
                           let (l, r) = jump(eval, a.x, s.t, a.p.y, p.y, vp.scale) {
                            push(l)
                            flush()
                            push(r)
                        }
                        push(p)
                        prev = p.map { (s.t, $0) }
                    }
                } else {
                    var last: Vec2?
                    for s in samples {
                        if let l = last, let p = s.p, l.distance(to: p) * vp.scale > Double(h) * 1.5 { flush() }
                        push(s.p)
                        last = s.p
                    }
                }
                flush()
            }
            return runs
        }
        if f.isGraph {
            let lo = max(vp.worldMin.x, f.tMin ?? -.infinity)
            let hi = min(vp.worldMax.x, f.tMax ?? .infinity)
            guard hi > lo else { return [] }
            let samples = adaptive(lo, hi, steps: min(20000, max(2, Int(limited: (hi - lo) * vp.scale / 4))), visible: vp.bounds, { f.point(at: $0) }, screen: { vp.toScreen($0) })
            var prev: (x: Double, p: Vec2)?
            for s in samples {
                let p = s.p
                // 细分到头还连不上的地方，才可能是跳跃间断（取整函数、小数部分……）：在跳跃处断开，不画竖线
                if s.rough, let a = prev, let p, abs(p.y - a.p.y) * vp.scale > 1.5,
                   let (l, r) = jump(f, a.x, s.t, a.p.y, p.y, vp.scale) {
                    push(l)
                    flush()
                    push(r)
                }
                push(p)
                prev = p.map { (s.t, $0) }
            }
        } else if f.isBaseGraph {
            // 变换过的函数图像：按画面里看得见的那段取点
            guard let range = f.visibleRange(vp.worldMin, vp.worldMax) else { return [] }
            let a = range.lowerBound, b = range.upperBound
            let n = min(4000, max(2, Int(limited: (b - a) * vp.scale * (f.map?.scale ?? 1) / 4)))
            var last: Vec2?
            for s in adaptive(a, b, steps: n, visible: vp.bounds, { f.point(at: $0) }, screen: { vp.toScreen($0) }) {
                // 渐近线：任何方向上的大跳都断开
                if let l = last, let p = s.p, l.distance(to: p) * vp.scale > Double(h) * 1.5 { flush() }
                push(s.p)
                last = s.p
            }
        } else if let a = f.tMin, let b = f.tMax {
            for s in adaptive(a, b, steps: 400, visible: vp.bounds, { f.point(at: $0) }, screen: { vp.toScreen($0) }) { push(s.p) }
        }
        flush()
        return runs
    }

    struct CurveSample { var t: Double; var p: Vec2?; var rough: Bool }

    /// 自适应取点：[a, b] 先分成 steps 段，每段在需要时对半细分（最多 maxDepth 层）。
    /// 需要细分：中点离两端连线超过 0.25 个屏幕点、这一段长过 30 个屏幕点、或者有的点没有定义（找定义域的边界）。
    /// rough：细分到头还没满足的那一段（可能是跳跃间断或渐近线）
    /// visible：画面（屏幕坐标）。整段都在画面同一侧外面的不再细分
    static func adaptive(_ a: Double, _ b: Double, steps: Int, maxDepth: Int = 14, cap: Int = 40_000, visible: CGRect? = nil,
                         _ point: (Double) -> Vec2?, screen: (Vec2) -> CGPoint) -> [CurveSample] {
        let box = visible.map { $0.insetBy(dx: -$0.width * 0.25, dy: -$0.height * 0.25) }
        func outside(_ ps: CGPoint...) -> Bool {
            guard let box else { return false }
            return ps.allSatisfy { $0.y < box.minY } || ps.allSatisfy { $0.y > box.maxY }
                || ps.allSatisfy { $0.x < box.minX } || ps.allSatisfy { $0.x > box.maxX }
        }
        func scr(_ p: Vec2?) -> CGPoint? { p.flatMap { $0.isFinite ? screen($0) : nil } }
        func needsSplit(_ pa: CGPoint?, _ pm: CGPoint?, _ pb: CGPoint?) -> Bool {
            guard let pa, let pm, let pb else { return !(pa == nil && pm == nil && pb == nil) }
            if outside(pa, pm, pb) { return false }
            let dx = pb.x - pa.x, dy = pb.y - pa.y
            let len2 = dx * dx + dy * dy
            let mx = pm.x - pa.x, my = pm.y - pa.y
            // 中点到弦（线段）的距离
            var dev: Double
            if len2 < 1e-24 { dev = (mx * mx + my * my).squareRoot() } else {
                let u = max(0, min(1, (mx * dx + my * dy) / len2))
                let ex = mx - u * dx, ey = my - u * dy
                dev = (ex * ex + ey * ey).squareRoot()
            }
            if !dev.isFinite { dev = .infinity }
            // 不分的话，这一段就是一条长为 |pa pb| 的直线
            return dev > 0.25 || len2 > 30 * 30
        }
        var out: [CurveSample] = []
        out.reserveCapacity(steps * 2)
        // 返回：结束在 b 的那一小段是否细分到头还没满足
        func refine(_ ta: Double, _ pa: Vec2?, _ sa: CGPoint?, _ tb: Double, _ pb: Vec2?, _ sb: CGPoint?, _ depth: Int) -> Bool {
            let tm = (ta + tb) / 2
            let pm = point(tm), sm = scr(pm)
            guard needsSplit(sa, sm, sb) else { return false }
            if depth >= maxDepth || out.count >= cap { return true }
            let r = refine(ta, pa, sa, tm, pm, sm, depth + 1)
            out.append(CurveSample(t: tm, p: pm, rough: r))
            return refine(tm, pm, sm, tb, pb, sb, depth + 1)
        }
        let n = max(1, steps)
        var ta = a, pa = point(a)
        out.append(CurveSample(t: a, p: pa, rough: false))
        var sa = scr(pa)
        for i in 1...n {
            let tb = a + (b - a) * Double(i) / Double(n)
            let pb = point(tb), sb = scr(pb)
            let r = refine(ta, pa, sa, tb, pb, sb, 0)
            out.append(CurveSample(t: tb, p: pb, rough: r))
            ta = tb; pa = pb; sa = sb
        }
        return out
    }

    /// 在 [x0, x1] 里二分找跳跃：区间缩到不足 1e-6 像素时两端的差仍然明显（> 1.5 像素），就是跳跃间断。
    /// 返回跳跃左、右两侧的点；连续（只是陡）的曲线返回 nil。
    static func jump(_ f: FunctionGeom, _ x0: Double, _ x1: Double, _ y0: Double, _ y1: Double, _ scale: Double) -> (Vec2, Vec2)? {
        jump({ f.point(at: $0) }, x0, x1, y0, y1, scale)
    }

    static func jump(_ eval: (Double) -> Vec2?, _ x0: Double, _ x1: Double, _ y0: Double, _ y1: Double, _ scale: Double) -> (Vec2, Vec2)? {
        var a = x0, b = x1, ya = y0, yb = y1
        for _ in 0..<60 {
            if (b - a) * scale < 1e-6 { break }
            let m = (a + b) / 2
            guard let pm = eval(m) else { return nil }
            // 跳跃在差得多的那一半
            if abs(pm.y - ya) >= abs(yb - pm.y) { b = m; yb = pm.y } else { a = m; ya = pm.y }
        }
        guard abs(yb - ya) * scale > 1.5 else { return nil }
        return (Vec2(a, ya), Vec2(b, yb))
    }

    // MARK: 填充（纯色或图案）

    /// 填一块区域。纯色直接填；斜线、交叉线、点等图案先按区域裁剪，再在范围里画线。
    /// 图案的线固定在画布原点上，拖动、平移时不会“游动”；“填充”透明度控制线的深浅（0.25 以上为实线）
    private func paintFill(_ path: CGPath, rule: CGPathFillRule = .winding, style st: Style, in ctx: some DrawingSurface) {
        if st.pattern == .solid {
            ctx.addPath(path)
            ctx.setFillColor(st.color.withAlpha(st.fillOpacity))
            ctx.fillPath(using: rule)
            return
        }
        ctx.saveGState()
        ctx.addPath(path)
        ctx.clip(using: rule)
        drawPattern(st, in: path.boundingBoxOfPath, ctx: ctx)
        ctx.restoreGState()
    }

    /// 图案线条的间距（屏幕点）
    static let patternSpacing: CGFloat = 6

    private func drawPattern(_ st: Style, in rect: CGRect, ctx: some DrawingSurface) {
        let o = viewport.toScreen(.zero)
        let r = rect.intersection(viewport.bounds.insetBy(dx: -20, dy: -20))
        guard !r.isNull, r.width > 0, r.height > 0 else { return }
        let color = st.color.withAlpha(Self.patternAlpha(st.fillOpacity))
        let pieces = Self.patternSegments(st.pattern, in: r, origin: o)
        for seg in pieces {
            switch seg {
            case .line(let a, let b):
                ctx.move(to: a); ctx.addLine(to: b)
            case .dot:
                break
            }
        }
        ctx.setLineDash(phase: 0, lengths: [])
        ctx.setLineCap(.butt)
        ctx.setStrokeColor(color)
        ctx.setLineWidth(Self.patternLineWidth)
        ctx.strokePath()
        ctx.setFillColor(color)
        for seg in pieces {
            if case .dot(let p) = seg {
                let d = Self.patternDotRadius
                ctx.fillEllipse(in: CGRect(x: p.x - d, y: p.y - d, width: 2 * d, height: 2 * d))
            }
        }
    }

    static let patternLineWidth: CGFloat = 0.7
    static let patternDotRadius: CGFloat = 0.9

    /// 图案的深浅：默认的 0.25 及以上画成实线，更小时按比例变淡
    static func patternAlpha(_ fillOpacity: Double) -> CGFloat { CGFloat(min(1, max(0, fillOpacity) * 4)) }

    enum PatternPiece { case line(CGPoint, CGPoint), dot(CGPoint) }

    /// 铺满矩形 r 的图案线（画板的屏幕坐标，y 向上），以 origin 为基准对齐
    static func patternSegments(_ p: FillPattern, in r: CGRect, origin o: CGPoint) -> [PatternPiece] {
        let s = patternSpacing
        var out: [PatternPiece] = []
        func family(_ dx: CGFloat, _ dy: CGFloat) {
            let len = hypot(dx, dy), d = CGPoint(x: dx / len, y: dy / len)
            let n = CGPoint(x: -d.y, y: d.x)
            let corners = [CGPoint(x: r.minX, y: r.minY), CGPoint(x: r.maxX, y: r.minY),
                           CGPoint(x: r.minX, y: r.maxY), CGPoint(x: r.maxX, y: r.maxY)]
            let proj = corners.map { ($0.x - o.x) * n.x + ($0.y - o.y) * n.y }
            let lo = Int(limited: (proj.min()! / s).rounded(.down)), hi = Int(limited: (proj.max()! / s).rounded(.up))
            guard hi - lo < 4000 else { return }
            let c = CGPoint(x: r.midX, y: r.midY), half = hypot(r.width, r.height) / 2 + 1
            for k in lo...hi {
                let b = CGPoint(x: o.x + n.x * CGFloat(k) * s, y: o.y + n.y * CGFloat(k) * s)
                let t = (c.x - b.x) * d.x + (c.y - b.y) * d.y
                let m = CGPoint(x: b.x + d.x * t, y: b.y + d.y * t)
                out.append(.line(CGPoint(x: m.x - d.x * half, y: m.y - d.y * half),
                                 CGPoint(x: m.x + d.x * half, y: m.y + d.y * half)))
            }
        }
        switch p {
        case .solid: break
        case .hatch: family(1, 1)           // ／（画板坐标 y 向上）
        case .backHatch: family(1, -1)      // ＼
        case .crossHatch: family(1, 1); family(1, -1)
        case .horizontal: family(1, 0)
        case .vertical: family(0, 1)
        case .dots:
            // 错开排列的点
            let i0 = Int(limited: ((r.minX - o.x) / s).rounded(.down), 1e9) - 1, i1 = Int(limited: ((r.maxX - o.x) / s).rounded(.up), 1e9) + 1
            let j0 = Int(limited: ((r.minY - o.y) / s).rounded(.down), 1e9) - 1, j1 = Int(limited: ((r.maxY - o.y) / s).rounded(.up), 1e9) + 1
            guard Double(i1 - i0) * Double(j1 - j0) < 40000 else { break }
            for j in j0...j1 {
                let shift: CGFloat = j % 2 == 0 ? 0 : s / 2
                for i in i0...i1 {
                    let q = CGPoint(x: o.x + CGFloat(i) * s + shift, y: o.y + CGFloat(j) * s)
                    if r.insetBy(dx: -2, dy: -2).contains(q) { out.append(.dot(q)) }
                }
            }
        }
        return out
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
        // [改动] 弧可能超过 180°（角标记也按方向画）：拆成 ≤180° 的几段，SVG 导出和画布都能画
        let parts = max(1, Int(ceil(abs(a.sweep) / (.pi * 0.98))))
        let end = a.start + a.sweep
        if let fill {
            ctx.setFillColor(fill)
            ctx.move(to: c)
            for k in 0..<parts {
                let s0 = a.start + a.sweep * Double(k) / Double(parts)
                let s1 = a.start + a.sweep * Double(k + 1) / Double(parts)
                ctx.addArc(center: c, radius: r, startAngle: s0, endAngle: s1, clockwise: clockwise)
            }
            ctx.closePath()
            ctx.fillPath()
        }
        let path = CGMutablePath()
        for i in 0..<max(1, st.marks) {
            let ri = r + CGFloat(i) * 3.5
            for k in 0..<parts {
                let s0 = a.start + a.sweep * Double(k) / Double(parts)
                let s1 = a.start + a.sweep * Double(k + 1) / Double(parts)
                path.move(to: CGPoint(x: c.x + ri * CGFloat(cos(s0)), y: c.y + ri * CGFloat(sin(s0))))
                path.addArc(center: c, radius: ri, startAngle: s0, endAngle: s1, clockwise: clockwise)
            }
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

    func stroke(_ path: CGPath, style st: Style, selected: Bool, extra: CGFloat, in ctx: some DrawingSurface) {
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

    /// 斜着的长直线：CoreGraphics 处理一笔时要走遍它的外接矩形（斜线几乎是整个画面），
    /// 所以按 64 点的方块裁剪、只在直线经过的方块里各画一次（实测快 5–8 倍）。方块的边落在整像素上，接缝看不出来
    private func tiled(_ a: CGPoint, _ b: CGPoint, width: CGFloat, in ctx: some DrawingSurface, _ draw: () -> Void) {
        let dx = abs(b.x - a.x), dy = abs(b.y - a.y)
        guard min(dx, dy) > 96 else { draw(); return }
        let tile: CGFloat = 64, pad = width / 2 + 2
        // 一列一列地算直线在这一列里的上下范围，一个方块都不漏（只擦过一角的也要画，不然线上会缺一小截）
        let (p, q) = a.x <= b.x ? (a, b) : (b, a), k = (q.y - p.y) / (q.x - p.x)
        guard max(dx, dy) < tile * 4000 else { draw(); return }     // 伸到很远的地方：不值得一格一格画
        for i in Int(limited: ((p.x - pad) / tile).rounded(.down))...Int(limited: ((q.x + pad) / tile).rounded(.down)) {
            let x0 = max(p.x, CGFloat(i) * tile - pad), x1 = min(q.x, CGFloat(i + 1) * tile + pad)
            guard x0 <= x1 else { continue }
            let y0 = p.y + k * (x0 - p.x), y1 = p.y + k * (x1 - p.x)
            for j in Int(limited: ((min(y0, y1) - pad) / tile).rounded(.down))...Int(limited: ((max(y0, y1) + pad) / tile).rounded(.down)) {
                ctx.saveGState()
                ctx.clip(to: CGRect(x: CGFloat(i) * tile, y: CGFloat(j) * tile, width: tile, height: tile))
                draw()
                ctx.restoreGState()
            }
        }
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

    func drawAxes(_ spec: AxesSpec, style st: Style, selected: Bool, in ctx: some DrawingSurface) {
        guard let plan = AxesPlan.make(spec, style: st, viewport: viewport) else { return }
        drawAxes(plan, style: st, selected: selected, in: ctx)
    }

    private func drawAxes(_ plan: AxesPlan, style st: Style, selected: Bool, in ctx: some DrawingSurface) {
        func lines(_ ls: [AxesPlan.Line]) {
            // 画到屏幕时逐条画：整组一起画要处理整个画面的像素（网格慢一倍）
            if raster { for l in ls { ctx.move(to: l.a); ctx.addLine(to: l.b); ctx.strokePath() }; return }
            for l in ls { ctx.move(to: l.a); ctx.addLine(to: l.b) }
            ctx.strokePath()
        }
        ctx.setStrokeColor(st.color.withAlpha(0.07))
        ctx.setLineWidth(0.5)
        lines(plan.minorGrid)
        ctx.setStrokeColor(st.color.withAlpha(0.2))
        ctx.setLineWidth(0.6)
        lines(plan.majorGrid)
        for (index, c) in plan.circles.enumerated() {
            if selected && index == plan.circles.count - 1 {
                ctx.setStrokeColor(Self.accent.cgColor)
                ctx.setLineWidth(st.lineWidth)
            }
            ctx.strokeEllipse(in: CGRect(x: c.center.x - c.radius, y: c.center.y - c.radius, width: 2 * c.radius, height: 2 * c.radius))
        }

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

    static func polygonLabels(_ obj: GeoObject, sketch: Sketch, geometry: [UUID: Geometry], viewport vp: Viewport)
        -> [(key: Int, item: LatexRenderer.Item, rect: CGRect, latex: String)] {
        guard obj.polygonInfo != nil, let poly = PolygonEdit(sketch, obj.id, geometry) else { return [] }
        let size = obj.label.fontSize
        return poly.annotations(scale: vp.scale, font: size).map { label in
            let item = LatexRenderer.shared.item(label.latex, size: size, color: obj.label.color ?? labelDefault, display: false)
            let p = vp.toScreen(label.position)
            let origin = CGPoint(x: p.x - item.size.width / 2, y: p.y - item.size.height / 2)
            return (label.key, item, CGRect(origin: origin, size: item.size), label.latex)
        }
    }

    private func drawLabel(_ obj: GeoObject, context: EvalContext, layout: [UUID: CGPoint], in ctx: some DrawingSurface) {
        for label in Self.polygonLabels(obj, sketch: sketch, geometry: geometry, viewport: viewport) {
            LatexRenderer.shared.draw(label.item, at: label.rect.origin, in: ctx)
        }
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
    /// 设置：90° 的角自动画直角符号（见 AppSettings.rightAngleSymbol）
    nonisolated(unsafe) static var rightAngleSymbol = true

    /// 按设置和角标记自己的选择决定 90° 的角画不画成直角符号
    static func rightAngleShown(_ a: AngleGeom, _ st: Style) -> AngleGeom {
        var a = a
        a.isRight = a.isRight && (st.rightAngle ?? rightAngleSymbol)
        return a
    }

    /// 设置：函数图像的标注跟着画面移动（见 AppSettings.functionLabelsFollowView）
    nonisolated(unsafe) static var functionLabelsFollowView = false

    /// 函数图像标注的默认位置：和画面无关的固定一点，取曲线上离 (3, 2) 最近的点（右上方，一般函数都经过这一带附近）。
    /// 缩放、平移时不动；曲线本身变了（滑块、拖动）才跟着变
    static func fixedFunctionAnchor(_ f: FunctionGeom) -> Vec2? {
        var lo: Double, hi: Double
        if f.isBaseGraph {
            lo = -6; hi = 6
            if f.isGraph { lo = max(lo, f.tMin ?? lo); hi = min(hi, f.tMax ?? hi) }
        } else if let a = f.tMin, let b = f.tMax {
            lo = a; hi = b
        } else {
            return nil
        }
        guard hi > lo else { return f.point(at: lo) }
        let target = Vec2(3, 2)
        var best: (p: Vec2, d: Double)?
        for i in 0...480 {
            guard let p = f.point(at: lo + (hi - lo) * Double(i) / 480), p.isFinite else { continue }
            let d = p.distance(to: target)
            if best == nil || d < best!.d { best = (p, d) }
        }
        return best?.p
    }

    /// 自动避让的函数标注：定义域离原点很远、很宽时，离 (3, 2) 最近的点是曲线的一头，或挤在原点旁边。
    /// 这时按曲线自己的范围取靠右上的一点。同样和画面无关；拖过的标注不走这里，位置不变
    static func ownFunctionAnchor(_ f: FunctionGeom) -> Vec2? {
        guard !functionLabelsFollowView, f.isGraph, let lo = f.tMin, let hi = f.tMax, hi > lo, lo.isFinite, hi.isFinite,
              hi - lo > 24 || lo > 5 || hi < -5 else { return nil }
        let pts = (0...240).compactMap { f.point(at: lo + (hi - lo) * Double($0) / 240) }.filter(\.isFinite)
        guard let top = pts.map(\.y).max(), let bottom = pts.map(\.y).min() else { return nil }
        let h = max(top - bottom, 1e-9)
        func far(_ p: Vec2) -> Double { hypot((p.x - lo) / (hi - lo) - 0.82, ((p.y - bottom) / h - 0.72) * 0.6) }
        return pts.min { far($0) < far($1) }
    }

    /// 圆弧、角标记的标注朝哪边放：角平分线的方向（屏幕坐标 y 向上，和世界坐标同向）
    static func radialDirection(_ geo: Geometry) -> Vec2? {
        switch geo {
        case .arc(let a): let m = a.start + a.sweep / 2; return Vec2(cos(m), sin(m))
        case .angle(let a): let m = a.start + a.sweep / 2; return Vec2(cos(m), sin(m))
        default: return nil
        }
    }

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
        case .implicit(let f) where !functionLabelsFollowView:
            return f.closestPoint(to: Vec2(3, 2), within: 12).map { vp.toScreen($0) }
        case .implicit(let f):
            let target = CGPoint(x: vp.size.width * 0.82, y: vp.size.height * 0.72)
            return sample(f, vp).joined().min { $0.distance(to: target) < $1.distance(to: target) }
        case .function(let f) where !functionLabelsFollowView:
            return fixedFunctionAnchor(f).map { vp.toScreen($0) }
        case .function(let f):
            // 放在画面里离右上方一个固定点最近的曲线上的点：缩放、平移时标签沿曲线平滑地走，不会跳，也不会跑出画面
            let w = vp.size.width, h = vp.size.height
            let target = CGPoint(x: w * 0.82, y: h * 0.72)   // 屏幕坐标 y 向上
            func inside(_ p: CGPoint) -> Bool { p.x >= 20 && p.x <= w - 40 && p.y >= 30 && p.y <= h - 30 }
            var lo: Double, hi: Double
            if f.isGraph {
                lo = vp.worldMin.x; hi = vp.worldMax.x
                if let a = f.tMin { lo = max(lo, a) }
                if let b = f.tMax { hi = min(hi, b) }
            } else if let v = f.visibleRange(vp.worldMin, vp.worldMax) {
                lo = v.lowerBound; hi = v.upperBound
            } else if let a = f.tMin, let b = f.tMax {
                lo = a; hi = b
            } else {
                return nil
            }
            guard hi > lo else { return nil }
            func at(_ t: Double) -> CGPoint? { f.point(at: t).map { vp.toScreen($0) } }
            func dist(_ p: CGPoint) -> Double { hypot(p.x - target.x, p.y - target.y) }
            let n = 400
            var best: (t: Double, d: Double)?
            for i in 0...n {
                let t = lo + (hi - lo) * Double(i) / Double(n)
                guard let p = at(t), inside(p) else { continue }
                if best == nil || dist(p) < best!.d { best = (t, dist(p)) }
            }
            guard var (t, _) = best else { return at(lo + (hi - lo) * 0.8) }
            // 在相邻两个采样之间细化，移动更平滑
            var a = max(lo, t - (hi - lo) / Double(n)), b = min(hi, t + (hi - lo) / Double(n))
            for _ in 0..<30 {
                let m1 = a + (b - a) / 3, m2 = b - (b - a) / 3
                let d1 = at(m1).flatMap { inside($0) ? dist($0) : nil } ?? .infinity
                let d2 = at(m2).flatMap { inside($0) ? dist($0) : nil } ?? .infinity
                if d1 < d2 { b = m2 } else { a = m1 }
            }
            if let p = at((a + b) / 2), inside(p) { t = (a + b) / 2; return p }
            return at(t)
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
        case .sequence(let seq):
            switch seq.plotStyle {
            case .points, .polyline, .bars:
                guard !seq.terms.isEmpty else { return nil }
                let t = seq.terms[seq.terms.count * 3 / 4]
                return vp.toScreen(Vec2(Double(t.n), t.value))
            case .numberLine:
                guard let t = seq.terms.first else { return nil }
                return vp.toScreen(Vec2(t.value, 0))
            case .cobweb:
                if let p = seq.cobwebPoints.dropFirst().first ?? seq.cobwebPoints.first {
                    return vp.toScreen(p)
                }
                return seq.cobwebFunc.flatMap { labelAnchor(.function($0), vp) }
            }
        case .axes, .grid, .solid, .slider, .image, .ink, .button, .iterationCopies, .undefined:
            return nil
        }
    }

    /// 标注的排版结果和左下角位置；nil 表示不显示
    /// layout：自动避让的结果（autoLayout）
    static func labelPlacement(_ obj: GeoObject, geometry: [UUID: Geometry], viewport vp: Viewport,
                               context: EvalContext, layout: [UUID: CGPoint] = [:]) -> (LatexRenderer.Item, CGPoint)? {
        guard obj.kind != .axes, obj.kind != .grid, let geo = geometry[obj.id], geo.isDefined else { return nil }
        let isText = obj.kind == .text
        if !isText && !obj.label.visible { return nil }
        let raw = isText ? (obj.label.text ?? "") : obj.labelLatex
        let latex = DynamicText.substitute(raw, context: context)
        guard !latex.isEmpty, let anchor = labelAnchor(geo, vp) else { return nil }
        let color = isText ? obj.style.color : (obj.label.color ?? labelDefault)
        let item = LatexRenderer.shared.item(latex, size: obj.label.fontSize, color: color, display: isText)
        if obj.label.auto, let origin = layout[obj.id] { return (item, origin) }
        // 圆弧、角标记：沿角平分线放在弧的外侧（不然角度过了 90° 标注会压到角里面、绕着乱转）。
        // 拖过的标注按拖动的距离（offset 和默认值的差）挪
        if let dir = radialDirection(geo) {
            let o = LabelPlacement.boxOrigin(at: anchor.vec, dir: dir, size: (item.size.width, item.size.height), gap: { if case .arc = geo { return 4.0 }; return 0 }())
            let d = obj.label.offset - ConstructionScript.defaultLabel(for: obj.definition).offset
            return (item, CGPoint(x: o.x + d.x, y: o.y + d.y))
        }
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
        var dirs: [UUID: Vec2] = [:]
        return autoLayout(sketch: sketch, geometry: geometry, viewport: vp, context: context, showHidden: showHidden, previous: nil, directions: &dirs)
    }

    /// previous：上一帧各标签的方向（拖动、动画时传，标签不碰到东西就不换边）；directions：这一帧用的方向
    static func autoLayout(sketch: Sketch, geometry: [UUID: Geometry], viewport vp: Viewport, context: EvalContext,
                           showHidden: Bool, previous: [UUID: Vec2]?, directions: inout [UUID: Vec2]) -> [UUID: CGPoint] {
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
            let n = f.isBaseGraph ? min(2000, max(8, Int(limited: (b - a) * vp.scale * (f.map?.scale ?? 1) / 4))) : 240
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
            case .implicit(let f):
                for run in sample(f, vp) { path(run) }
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
            case .button:
                let r = buttonRect(o, sketch: sketch, active: false, viewport: vp)
                ob.boxes.append(.init(x: r.minX, y: r.minY, w: r.width, h: r.height))
            case .axes, .grid:
                guard let plan = AxesPlan.make(for: o, viewport: vp) else { break }
                for l in plan.axes { path([l.a, l.b], weight: 0.5) }
                for t in plan.texts { ob.boxes.append(.init(x: t.origin.x, y: t.origin.y, w: t.box.width, h: t.box.height)) }
            case .text, .image, .fill, .ink, .iterationCopies, .sequence, .undefined:
                break
            }
            guard o.kind != .axes, o.kind != .grid, o.kind != .image, o.kind != .ink, o.kind != .button, o.kind != .iteration, o.label.visible || o.kind == .text else { continue }
            if o.label.auto, o.kind != .text {
                let raw = DynamicText.substitute(o.labelLatex, context: context)
                var own: CGPoint?
                if case .function(let f) = geo { own = ownFunctionAnchor(f).map { vp.toScreen($0) } }
                guard geo.isDefined, !raw.isEmpty, let anchor = own ?? labelAnchor(geo, vp) else { continue }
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
                if case .arc(let a) = geo {
                    r.direction = Vec2(cos(a.start + a.sweep / 2), sin(a.start + a.sweep / 2))
                    r.gap = 4
                }
                r.previous = previous?[o.id]
                r.frame = pathNormal(o, anchor, sketch: sketch, geometry: geometry, viewport: vp)
                requests.append(r)
            } else if let r = labelRect(o, geometry: geometry, viewport: vp, context: context) {
                ob.boxes.append(.init(x: r.minX, y: r.minY, w: r.width, h: r.height))
            }
        }
        for o in sketch.objects where o.polygonInfo != nil && (!o.hidden || showHidden) {
            for label in polygonLabels(o, sketch: sketch, geometry: geometry, viewport: vp) {
                let r = label.rect
                ob.boxes.append(.init(x: r.minX, y: r.minY, w: r.width, h: r.height))
            }
        }
        return LabelLayout.place(requests, around: ob, directions: &directions).mapValues { CGPoint($0) }
    }

    /// 圆上、曲线上的点：所在路径在这一点的法线（屏幕坐标，单位向量）。圆、圆弧朝外；其他曲线取切线转 90°。
    /// 不是“圆上的点”但实际落在某个圆、圆弧上的点（旋转出来的点、交点等）也按那个圆算
    static func pathNormal(_ o: GeoObject, _ anchor: CGPoint, sketch: Sketch, geometry: [UUID: Geometry], viewport vp: Viewport) -> Vec2? {
        let curve: UUID, t: Double
        switch o.definition {
        case .pointOnCircle(let c, let a): curve = c; t = a
        case .pointOnCurve(let c, let u): curve = c; t = u
        case .solidVertex: return nil
        default:
            guard case .point(let p)? = geometry[o.id] else { return nil }
            for c in sketch.objects where !c.hidden && c.id != o.id {
                let center: Vec2, radius: Double
                switch geometry[c.id] {
                case .circle(let ce, let r)?: center = ce; radius = r
                case .arc(let a)?: center = a.center; radius = a.radius
                default: continue
                }
                // 看起来在圆上就算（离圆周不到 2 像素）：文件里的点常有一点点误差
                guard radius > 1e-9, abs(p.distance(to: center) - radius) * vp.scale < 2 else { continue }
                let d = anchor.vec - vp.toScreen(center).vec
                return d.length > 1e-9 ? d.normalized : nil
            }
            return nil
        }
        guard let g = geometry[curve], case .point(let p)? = geometry[o.id] else { return nil }
        let a = anchor.vec
        switch g {
        case .circle(let c, _):
            let d = a - vp.toScreen(c).vec
            return d.length > 1e-9 ? d.normalized : nil
        case .arc(let arc):
            let d = a - vp.toScreen(arc.center).vec
            return d.length > 1e-9 ? d.normalized : nil
        default:
            guard let tan = GeoMath.tangents(of: g, through: p, knownParameter: t).first else { return nil }
            let d = vp.toScreen(p + tan.direction * (1 / max(vp.scale, 1e-9))).vec - a
            return d.length > 1e-9 ? Vec2(-d.y, d.x).normalized : nil
        }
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
        for t in traces where t.points.count >= 2 {
            let p = t.points.map(viewport.toScreen), xs = p.map(\.x), ys = p.map(\.y)
            add(CGRect(x: xs.min()!, y: ys.min()!, width: xs.max()! - xs.min()!, height: ys.max()! - ys.min()!).insetBy(dx: -1, dy: -1))
        }
        for obj in visibleObjects where !obj.hidden {
            // 作图用的轴线自己不画
            if case .axisLine = obj.definition { continue }
            guard let geo = geometry[obj.id] else { continue }
            switch geo {
            case .axes:
                guard case .axes(let spec) = obj.definition,
                      let frame = AxesPlan.make(spec, style: obj.style, viewport: viewport)?.frame else { return viewport.bounds }
                if !frame.isNull { add(frame) }
            case .grid:
                if let frame = AxesPlan.make(for: obj, viewport: viewport)?.frame, !frame.isNull { add(frame.insetBy(dx: -1, dy: -1)) }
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
            case .implicit(let f):
                for run in Self.sample(f, viewport) {
                    for p in run where viewport.bounds.contains(p) { add(CGRect(origin: p, size: .zero)) }
                }
            case .function(let f):
                for run in Self.sample(f, viewport) {
                    for p in run where viewport.bounds.contains(p) { add(CGRect(origin: p, size: .zero)) }
                }
                if case .piecewise(let pw) = f.form, pw.showEndpoints,
                   let range = f.visibleRange(viewport.worldMin, viewport.worldMax) {
                    let r = CGFloat(max(3.5, obj.style.lineWidth * 1.25)) + 1
                    for ep in pw.visibleEndpoints(in: range, variables: f.variables, map: f.map) {
                        let p = viewport.toScreen(ep.point)
                        if viewport.bounds.contains(p) { add(CGRect(x: p.x - r, y: p.y - r, width: 2 * r, height: 2 * r)) }
                    }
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
                for w in PolylineExtent.core(runs) { add(CGRect(origin: viewport.toScreen(w), size: .zero)) }
            case .slider(let sg):
                let (p0, len) = Self.sliderTrack(sg, viewport)
                add(CGRect(x: p0.x - 8, y: p0.y - 8, width: len + 16, height: 34))
            case .image(let g):
                // 三维场景的顶点名、轴名会伸出图的范围
                if case .image(let s) = obj.definition, s.space != nil {
                    add(CGRect(from: viewport.toScreen(s.lo), to: viewport.toScreen(s.hi)).insetBy(dx: -22, dy: -20))
                } else {
                    for p in g.corners { add(CGRect(origin: viewport.toScreen(p), size: .zero)) }
                }
            case .ink(let pts):
                let hl: Bool = { if case .ink(let s) = obj.definition { return s.highlighter }; return false }()
                let pad = CGFloat(Self.inkStrokeWidth(obj.style, highlighter: hl) / 2 + 1)
                for w in pts {
                    let s = viewport.toScreen(w)
                    add(CGRect(x: s.x - pad, y: s.y - pad, width: 2 * pad, height: 2 * pad))
                }
            case .button:
                add(Self.buttonRect(obj, sketch: sketch, active: activeButtons.contains(obj.id), viewport: viewport))
            case .iterationCopies:
                let copies = Self.renderableCopies(of: geo)
                let byId = Dictionary(sketch.objects.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
                for copy in copies {
                    for item in copy.items {
                        let srcObj = byId[item.sourceID]
                        addItemBounds(item.geometry, style: srcObj?.style ?? obj.style, add: add)
                    }
                }
            case .sequence(let seq):
                let pad = CGFloat(max(4.0, obj.style.pointSize + 2))
                let plan = SequencePlan.make(seq, object: obj, sketch: sketch, geometry: geometry, viewport: viewport)
                if let a = plan.axes, let f = AxesPlan.make(a, style: SequencePlan.axesStyle, viewport: viewport)?.frame, !f.isNull { add(f) }
                for t in plan.texts { add(CGRect(origin: t.origin, size: t.box)) }
                switch seq.plotStyle {
                case .points, .polyline, .bars:
                    let y0 = viewport.toScreen(Vec2(0, 0)).y
                    for t in seq.terms {
                        let sp = viewport.toScreen(Vec2(Double(t.n), t.value))
                        if viewport.bounds.contains(sp) {
                            add(CGRect(x: sp.x - pad, y: sp.y - pad, width: 2 * pad, height: 2 * pad))
                            if seq.plotStyle == .bars {
                                add(CGRect(x: sp.x - pad, y: min(sp.y, y0), width: 2 * pad, height: abs(sp.y - y0)))
                            }
                        }
                        if seq.showPartialSums {
                            let ss = viewport.toScreen(Vec2(Double(t.n), t.partialSum))
                            if viewport.bounds.contains(ss) {
                                add(CGRect(x: ss.x - pad, y: ss.y - pad, width: 2 * pad, height: 2 * pad))
                            }
                        }
                    }
                case .numberLine:
                    for t in seq.terms {
                        let sp = viewport.toScreen(Vec2(t.value, 0))
                        if viewport.bounds.contains(sp) {
                            add(CGRect(x: sp.x - pad, y: sp.y - pad, width: 2 * pad, height: 2 * pad))
                        }
                        if seq.showPartialSums {
                            let ss = viewport.toScreen(Vec2(t.partialSum, 0))
                            if viewport.bounds.contains(ss) {
                                add(CGRect(x: ss.x - pad, y: ss.y - pad, width: 2 * pad, height: 2 * pad))
                            }
                        }
                    }
                case .cobweb:
                    for w in seq.cobwebPoints {
                        let sp = viewport.toScreen(w)
                        if viewport.bounds.contains(sp) {
                            add(CGRect(x: sp.x - pad, y: sp.y - pad, width: 2 * pad, height: 2 * pad))
                        }
                    }
                    if let fn = seq.cobwebFunc {
                        for run in Self.cobwebCurve(fn, viewport, clip: plan.clip) {
                            for p in run where viewport.bounds.contains(p) { add(CGRect(origin: p, size: .zero)) }
                        }
                    }
                }
            case .text, .undefined: break
            }
            for label in Self.polygonLabels(obj, sketch: sketch, geometry: geometry, viewport: viewport) { add(label.rect) }
            if let lr = Self.labelRect(obj, geometry: geometry, viewport: viewport, context: context, layout: layout) { add(lr) }
        }
        return rect
    }

    private func addItemBounds(_ geo: Geometry, style st: Style, add: (CGRect) -> Void) {
        switch geo {
        case .point(let p):
            let s = viewport.toScreen(p), r = st.pointSize + 1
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
        case .implicit(let f):
            for run in Self.sample(f, viewport) {
                for p in run where viewport.bounds.contains(p) { add(CGRect(origin: p, size: .zero)) }
            }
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
            for w in PolylineExtent.core(runs) { add(CGRect(origin: viewport.toScreen(w), size: .zero)) }
        default: break
        }
    }

    /// 让所有有限对象适配到给定尺寸的视口
    static func fittingView(for sketch: Sketch, geometry: [UUID: Geometry], size: CGSize, padding: CGFloat = 24, including extra: [Vec2] = [], showInk: Bool = true) -> ViewState? {
        guard let (lo, hi) = worldBounds(for: sketch, geometry: geometry, including: extra, showInk: showInk) else { return nil }
        let w = max(hi.x - lo.x, 1e-6), h = max(hi.y - lo.y, 1e-6)
        let scale = min((size.width - 2 * padding) / w, (size.height - 2 * padding) / h)
        return ViewState(center: (lo + hi) / 2, scale: max(2, min(scale, 2000)))
    }

    /// 图形在世界坐标里的范围（不算无限长的线和函数图像）
    static func worldBounds(for sketch: Sketch, geometry: [UUID: Geometry], including extra: [Vec2] = [], showInk: Bool = true) -> (lo: Vec2, hi: Vec2)? {
        var lo = Vec2(.infinity, .infinity), hi = Vec2(-.infinity, -.infinity)
        func add(_ p: Vec2) {
            lo = Vec2(min(lo.x, p.x), min(lo.y, p.y)); hi = Vec2(max(hi.x, p.x), max(hi.y, p.y))
        }
        for obj in sketch.objects where !obj.hidden && (obj.kind != .ink || showInk) {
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
            case .polyline(let runs)?: PolylineExtent.core(runs).forEach(add)
            case .slider(let sg)?: add(sg.position)
            case .button(let bg)?: add(bg.position)
            case .image(let g)?: g.corners.forEach(add)
            case .ink(let pts)?: pts.forEach(add)
            case .iterationCopies(let ig)?:
                func addGeom(_ g: Geometry) {
                    switch g {
                    case .point(let p), .text(let p): add(p)
                    case .circle(let c, let r): add(c - Vec2(r, r)); add(c + Vec2(r, r))
                    case .polygon(let pts): pts.forEach(add)
                    case .fill(let f): f.loops.first?.forEach(add)
                    case .line(let l) where l.kind.isFinite: add(l.p); add(l.q)
                    case .solid(let sg): (sg.outlinePoints + sg.fill).forEach(add)
                    case .angle(let a): add(a.vertex)
                    case .conic(let k) where k.kind == .ellipse:
                        k.samples(in: .zero, .zero, count: 72).flatMap { $0 }.forEach(add)
                    case .conic(let k): add(k.center); k.foci.forEach(add)
                    case .arc(let a): for i in 0...16 { add(a.point(at: a.start + a.sweep * Double(i) / 16)) }
                    case .polyline(let runs): PolylineExtent.core(runs).forEach(add)
                    default: break
                    }
                }
                for copy in ig.visibleCopies {
                    for item in copy.items { addGeom(item.geometry) }
                }
            case .grid(let a, let b)?: add(a); add(b)
            case .axes?:
                guard case .axes(let spec) = obj.definition else { break }
                if spec.xFinite { add(Vec2(spec.xMin, 0)); add(Vec2(spec.xMax, 0)) }
                if spec.yFinite { add(Vec2(0, spec.yMin)); add(Vec2(0, spec.yMax)) }
            case .sequence(let seq)?:
                if let f = SequencePlan.ownFrame(obj.id, in: sketch, geometry: geometry) { add(f.lo); add(f.hi); break }
                switch seq.plotStyle {
                case .points, .polyline, .bars:
                    for t in seq.terms {
                        add(Vec2(Double(t.n), t.value))
                        if seq.plotStyle == .bars { add(Vec2(Double(t.n), 0)) }
                        if seq.showPartialSums { add(Vec2(Double(t.n), t.partialSum)) }
                    }
                case .numberLine:
                    for t in seq.terms {
                        add(Vec2(t.value, 0))
                        if seq.showPartialSums { add(Vec2(t.partialSum, 0)) }
                    }
                case .cobweb:
                    seq.cobwebPoints.forEach(add)
                }
            default: break
            }
        }
        extra.forEach(add)
        guard lo.x.isFinite, hi.x.isFinite else { return nil }
        return (lo, hi)
    }
}
