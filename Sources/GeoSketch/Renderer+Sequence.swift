import AppKit
import GeoKernel

extension SketchRenderer {
    // MARK: 数列可视化

    /// 前 n 项和 Sₙ 与蛛网折线的对比色（对象本身偏红橙时自动换成蓝色，否则用橙红色）
    static func sequenceSecondaryColor(for primary: RGBA) -> RGBA {
        let isWarm = primary.r > 0.65 && primary.g < 0.55 && primary.b < 0.45
        return isWarm ? RGBA(0.13, 0.40, 0.85) : RGBA(0.88, 0.34, 0.14)
    }

    static let sequenceLimitBandFill = RGBA(0.14, 0.62, 0.34, 0.14)
    static let sequenceLimitLineColor = RGBA(0.12, 0.54, 0.28, 0.85)
    static let sequenceLimitEdgeColor = RGBA(0.14, 0.62, 0.34, 0.45)
    static let sequenceN0Color = RGBA(0.85, 0.22, 0.20, 0.88)

    private var hasVisibleXAxis: Bool {
        sketch.objects.contains { o in
            guard !o.hidden, case .axes(let spec) = o.definition else { return false }
            return spec.showXAxis
        }
    }

    func drawSequence(_ seq: SequenceGeom, of obj: GeoObject, style st: Style, selected: Bool, hovered: Bool, in ctx: some DrawingSurface) {
        let vp = viewport
        let extra: CGFloat = hovered ? 0.8 : 0
        let screenPad: CGFloat = 24
        let visRect = vp.bounds.insetBy(dx: -screenPad, dy: -screenPad)

        // 0. 自带的坐标轴
        let plan = SequencePlan.make(seq, object: obj, sketch: sketch, geometry: geometry, viewport: vp)
        if let axes = plan.axes { drawAxes(axes, style: SequencePlan.axesStyle, selected: false, in: ctx) }
        defer { drawSequenceNotes(plan, in: ctx) }

        // 1. 极限带（画在最底层，不遮挡点列与折线）
        if let band = seq.limitBand {
            drawSequenceLimitBand(band, style: seq.plotStyle, in: ctx)
        }

        // 2. 主图形
        switch seq.plotStyle {
        case .points, .polyline:
            if seq.plotStyle == .polyline, seq.terms.count >= 2 {
                let linePath = CGMutablePath()
                var started = false
                var prevN = 0
                for t in seq.terms {
                    let sp = vp.toScreen(Vec2(Double(t.n), t.value))
                    guard abs(sp.x) < 1e6, abs(sp.y) < 1e6 else { started = false; continue }
                    if !started || t.n != prevN + 1 {
                        linePath.move(to: sp)
                        started = true
                    } else {
                        linePath.addLine(to: sp)
                    }
                    prevN = t.n
                }
                var lineSt = st
                lineSt.lineWidth = max(0.8, st.lineWidth * 0.75)
                lineSt.color = RGBA(st.color.r, st.color.g, st.color.b, st.color.a * 0.75)
                stroke(linePath, style: lineSt, selected: selected, extra: extra, in: ctx)
            }
            // 批量收集所有可见圆点到单个 CGPath，2000 项一次绘制
            let r = CGFloat(max(1.5, st.pointSize)) + extra * 0.6
            let dotsPath = CGMutablePath()
            let haloPath = selected ? CGMutablePath() : nil
            for t in seq.terms {
                let sp = vp.toScreen(Vec2(Double(t.n), t.value))
                guard visRect.contains(sp) else { continue }
                dotsPath.addEllipse(in: CGRect(x: sp.x - r, y: sp.y - r, width: 2 * r, height: 2 * r))
                if let haloPath {
                    let hr = r + 3
                    haloPath.addEllipse(in: CGRect(x: sp.x - hr, y: sp.y - hr, width: 2 * hr, height: 2 * hr))
                }
            }
            if let haloPath, !haloPath.isEmpty {
                ctx.saveGState()
                ctx.addPath(haloPath)
                ctx.setFillColor(Self.accent.withAlpha(0.32))
                ctx.fillPath()
                ctx.restoreGState()
            }
            if !dotsPath.isEmpty {
                ctx.saveGState()
                ctx.addPath(dotsPath)
                ctx.setFillColor(st.color.cgColor)
                ctx.fillPath()
                ctx.restoreGState()
            }

        case .bars:
            let y0 = vp.toScreen(Vec2(0, 0)).y
            let halfWorld = 0.28
            let halfScreen = max(1.0, CGFloat(halfWorld * vp.scale))
            let fillPath = CGMutablePath()
            let borderPath = CGMutablePath()
            for t in seq.terms {
                let sx = vp.toScreen(Vec2(Double(t.n), 0)).x
                let sy = vp.toScreen(Vec2(Double(t.n), t.value)).y
                guard sx + halfScreen >= visRect.minX, sx - halfScreen <= visRect.maxX else { continue }
                guard abs(sy) < 1e6 else { continue }
                let loY = min(y0, sy), hiY = max(y0, sy)
                let rect = CGRect(x: sx - halfScreen, y: loY, width: 2 * halfScreen, height: max(0.5, hiY - loY))
                fillPath.addRect(rect)
                borderPath.addRect(rect)
            }
            if !fillPath.isEmpty {
                ctx.saveGState()
                if selected {
                    ctx.addPath(borderPath)
                    ctx.setStrokeColor(Self.accent.withAlpha(0.35))
                    ctx.setLineWidth(CGFloat(st.lineWidth) + 5)
                    ctx.strokePath()
                }
                ctx.addPath(fillPath)
                ctx.setFillColor(st.color.withAlpha(st.color.a * 0.30))
                ctx.fillPath()
                ctx.addPath(borderPath)
                ctx.setStrokeColor(st.color.withAlpha(st.color.a * 0.85))
                ctx.setLineWidth(CGFloat(min(1.5, max(0.8, st.lineWidth * 0.8))) + extra * 0.4)
                ctx.setLineDash(phase: 0, lengths: [])
                ctx.strokePath()
                ctx.restoreGState()
            }

        case .numberLine:
            let y0 = vp.toScreen(Vec2(0, 0)).y
            // 没有可见坐标系时在 y = 0 画一条浅灰参考数轴
            if !hasVisibleXAxis, plan.clip == nil, y0 >= visRect.minY, y0 <= visRect.maxY {
                ctx.saveGState()
                ctx.setStrokeColor(RGBA.gray.withAlpha(0.55))
                ctx.setLineWidth(1)
                ctx.setLineDash(phase: 0, lengths: [])
                ctx.move(to: CGPoint(x: vp.bounds.minX, y: y0))
                ctx.addLine(to: CGPoint(x: vp.bounds.maxX, y: y0))
                ctx.strokePath()
                ctx.restoreGState()
            }
            let r = CGFloat(max(2.0, st.pointSize)) + extra * 0.6
            let dotsPath = CGMutablePath()
            let haloPath = selected ? CGMutablePath() : nil
            for t in seq.terms {
                let sp = vp.toScreen(Vec2(t.value, 0))
                guard visRect.contains(sp) else { continue }
                dotsPath.addEllipse(in: CGRect(x: sp.x - r, y: sp.y - r, width: 2 * r, height: 2 * r))
                if let haloPath {
                    let hr = r + 3
                    haloPath.addEllipse(in: CGRect(x: sp.x - hr, y: sp.y - hr, width: 2 * hr, height: 2 * hr))
                }
            }
            if let haloPath, !haloPath.isEmpty {
                ctx.saveGState()
                ctx.addPath(haloPath)
                ctx.setFillColor(Self.accent.withAlpha(0.32))
                ctx.fillPath()
                ctx.restoreGState()
            }
            if !dotsPath.isEmpty {
                ctx.saveGState()
                ctx.addPath(dotsPath)
                ctx.setFillColor(st.color.cgColor)
                ctx.fillPath()
                if seq.terms.count <= 200 {
                    ctx.addPath(dotsPath)
                    ctx.setStrokeColor(RGBA.white.withAlpha(0.85))
                    ctx.setLineWidth(0.9)
                    ctx.strokePath()
                }
                ctx.restoreGState()
            }

        case .cobweb:
            // y = x 对角虚线
            let diag = LineGeom(p: .zero, q: Vec2(1, 1), kind: .line)
            let margin = 20 / vp.scale
            if let (a, b) = diag.clipped(to: plan.clip?.lo ?? vp.worldMin - Vec2(margin, margin), plan.clip?.hi ?? vp.worldMax + Vec2(margin, margin)) {
                ctx.saveGState()
                ctx.setStrokeColor(RGBA(0.45, 0.45, 0.50, 0.78).cgColor)
                ctx.setLineWidth(1.1)
                ctx.setLineDash(phase: 0, lengths: [5, 4])
                ctx.move(to: vp.toScreen(a))
                ctx.addLine(to: vp.toScreen(b))
                ctx.strokePath()
                ctx.restoreGState()
            }
            // y = g(x) 曲线
            if let fn = seq.cobwebFunc {
                let fnPath = CGMutablePath()
                for run in Self.cobwebCurve(fn, vp, clip: plan.clip) where run.count >= 2 {
                    fnPath.addLines(between: run)
                }
                stroke(fnPath, style: st, selected: selected, extra: extra, in: ctx)
            }
            // 蛛网折线（对比色 + 细方向箭头 + 首项圆点）
            if seq.cobwebPoints.count >= 2 {
                let cobColor = Self.sequenceSecondaryColor(for: st.color)
                let screenPts = seq.cobwebPoints.map { vp.toScreen($0) }
                let cobPath = CGMutablePath()
                var started = false
                for sp in screenPts {
                    guard abs(sp.x) < 1e6, abs(sp.y) < 1e6 else { started = false; continue }
                    if !started { cobPath.move(to: sp); started = true } else { cobPath.addLine(to: sp) }
                }
                var cobSt = Style(color: cobColor, lineWidth: max(1.1, st.lineWidth * 0.85))
                cobSt.dash = .solid
                stroke(cobPath, style: cobSt, selected: selected, extra: extra * 0.5, in: ctx)

                // 方向细箭头（前 40 段中足够长的段画中点小箭头，直观看出走向）
                let arrowPath = CGMutablePath()
                let maxArrows = min(screenPts.count - 1, 40)
                for i in 0..<maxArrows {
                    let p0 = screenPts[i], p1 = screenPts[i + 1]
                    guard visRect.contains(p0) || visRect.contains(p1) else { continue }
                    let dx = p1.x - p0.x, dy = p1.y - p0.y
                    let len = hypot(dx, dy)
                    guard len >= 18 else { continue }
                    let ux = dx / len, uy = dy / len
                    let nx = -uy, ny = ux
                    let tip = CGPoint(x: (p0.x + p1.x) / 2 + ux * 3, y: (p0.y + p1.y) / 2 + uy * 3)
                    let base = CGPoint(x: tip.x - ux * 6, y: tip.y - uy * 6)
                    arrowPath.move(to: CGPoint(x: base.x + nx * 3, y: base.y + ny * 3))
                    arrowPath.addLine(to: tip)
                    arrowPath.addLine(to: CGPoint(x: base.x - nx * 3, y: base.y - ny * 3))
                }
                if !arrowPath.isEmpty {
                    ctx.saveGState()
                    ctx.addPath(arrowPath)
                    ctx.setStrokeColor(cobColor.cgColor)
                    ctx.setLineWidth(max(1.1, CGFloat(st.lineWidth * 0.75)))
                    ctx.setLineDash(phase: 0, lengths: [])
                    ctx.strokePath()
                    ctx.restoreGState()
                }
                // 首项起点 (a₁, 0) 标实心点
                let startPt = screenPts[0]
                if visRect.contains(startPt) {
                    let r = CGFloat(max(3.0, st.pointSize))
                    ctx.saveGState()
                    ctx.setFillColor(cobColor.cgColor)
                    ctx.fillEllipse(in: CGRect(x: startPt.x - r, y: startPt.y - r, width: 2 * r, height: 2 * r))
                    ctx.restoreGState()
                }
            }
        }

        // 3. 前 n 项和 Sₙ（叠加空心点，非蛛网图模式）
        if seq.showPartialSums, seq.plotStyle != .cobweb, !seq.terms.isEmpty {
            let sumColor = Self.sequenceSecondaryColor(for: st.color)
            if seq.plotStyle == .polyline, seq.terms.count >= 2 {
                let sumLine = CGMutablePath()
                var started = false
                var prevN = 0
                for t in seq.terms {
                    let sp = vp.toScreen(Vec2(Double(t.n), t.partialSum))
                    guard abs(sp.x) < 1e6, abs(sp.y) < 1e6 else { started = false; continue }
                    if !started || t.n != prevN + 1 {
                        sumLine.move(to: sp)
                        started = true
                    } else {
                        sumLine.addLine(to: sp)
                    }
                    prevN = t.n
                }
                ctx.saveGState()
                ctx.addPath(sumLine)
                ctx.setStrokeColor(sumColor.withAlpha(0.65))
                ctx.setLineWidth(max(0.8, CGFloat(st.lineWidth * 0.7)))
                ctx.setLineDash(phase: 0, lengths: [4, 3])
                ctx.strokePath()
                ctx.restoreGState()
            }
            let r = CGFloat(max(2.0, st.pointSize)) + extra * 0.5
            let sumPath = CGMutablePath()
            for t in seq.terms {
                let w = seq.plotStyle == .numberLine ? Vec2(t.partialSum, 0) : Vec2(Double(t.n), t.partialSum)
                let sp = vp.toScreen(w)
                guard visRect.contains(sp) else { continue }
                sumPath.addEllipse(in: CGRect(x: sp.x - r, y: sp.y - r, width: 2 * r, height: 2 * r))
            }
            if !sumPath.isEmpty {
                ctx.saveGState()
                ctx.addPath(sumPath)
                ctx.setFillColor(RGBA.white.cgColor)
                ctx.fillPath()
                ctx.addPath(sumPath)
                ctx.setStrokeColor(sumColor.cgColor)
                ctx.setLineWidth(max(1.3, CGFloat(st.lineWidth * 0.85)))
                ctx.setLineDash(phase: 0, lengths: [])
                ctx.strokePath()
                ctx.restoreGState()
            }
        }
    }

    /// 蛛网图的 y = g(x)（屏幕坐标）；自带坐标轴时只留坐标轴范围里的部分
    static func cobwebCurve(_ fn: FunctionGeom, _ vp: Viewport, clip: (lo: Vec2, hi: Vec2)?) -> [[CGPoint]] {
        let runs = sample(fn, vp)
        guard let clip else { return runs }
        let box = CGRect(from: vp.toScreen(clip.lo), to: vp.toScreen(clip.hi)).insetBy(dx: -1, dy: -1)
        return runs.flatMap { run in run.split { !box.contains($0) }.map(Array.init) }
    }

    /// 投影虚线、不动点、各项和直线的名字
    private func drawSequenceNotes(_ plan: SequencePlan, in ctx: some DrawingSurface) {
        ctx.saveGState()
        if !plan.guides.isEmpty {
            ctx.setStrokeColor(SequencePlan.guideColor.cgColor)
            ctx.setLineWidth(0.8)
            ctx.setLineDash(phase: 0, lengths: [3, 3])
            for g in plan.guides { ctx.move(to: g.a); ctx.addLine(to: g.b) }
            ctx.strokePath()
            ctx.setLineDash(phase: 0, lengths: [])
        }
        for d in plan.dots {
            ctx.setFillColor(d.color.cgColor)
            ctx.fillEllipse(in: CGRect(x: d.point.x - 3.5, y: d.point.y - 3.5, width: 7, height: 7))
        }
        for t in plan.texts {
            LatexRenderer.shared.draw(LatexRenderer.shared.item(t.latex, size: t.size, color: t.color), at: t.origin, in: ctx)
        }
        ctx.restoreGState()
    }

    /// 绘制极限带（y = L 虚线、2ε 半透明带子、N₀ 竖直虚线与标注）
    private func drawSequenceLimitBand(_ band: SequenceLimitBand, style: SequenceSpec.PlotStyle, in ctx: some DrawingSurface) {
        let vp = viewport
        ctx.saveGState()
        if style == .numberLine {
            // 数轴模式：在 x ∈ [L - ε, L + ε] 画竖直带子与 x = L 虚线
            let xLo = vp.toScreen(Vec2(band.limit - band.epsilon, 0)).x
            let xHi = vp.toScreen(Vec2(band.limit + band.epsilon, 0)).x
            let xMid = vp.toScreen(Vec2(band.limit, 0)).x
            let y0 = vp.toScreen(Vec2(0, 0)).y
            let halfH: CGFloat = 28
            let bandRect = CGRect(x: min(xLo, xHi), y: y0 - halfH, width: abs(xHi - xLo), height: 2 * halfH)
            ctx.setFillColor(Self.sequenceLimitBandFill.cgColor)
            ctx.fill(bandRect)
            ctx.setStrokeColor(Self.sequenceLimitEdgeColor.cgColor)
            ctx.setLineWidth(0.9)
            ctx.setLineDash(phase: 0, lengths: [4, 3])
            ctx.move(to: CGPoint(x: xLo, y: y0 - halfH)); ctx.addLine(to: CGPoint(x: xLo, y: y0 + halfH))
            ctx.move(to: CGPoint(x: xHi, y: y0 - halfH)); ctx.addLine(to: CGPoint(x: xHi, y: y0 + halfH))
            ctx.strokePath()
            ctx.setStrokeColor(Self.sequenceLimitLineColor.cgColor)
            ctx.setLineWidth(1.2)
            ctx.setLineDash(phase: 0, lengths: [6, 4])
            ctx.move(to: CGPoint(x: xMid, y: y0 - halfH - 8)); ctx.addLine(to: CGPoint(x: xMid, y: y0 + halfH + 8))
            ctx.strokePath()
            let limText = "L=\(AxesLayoutFormat.format(band.limit, decimals: 3))"
            let item = LatexRenderer.shared.item(limText, size: 12, color: Self.sequenceLimitLineColor)
            LatexRenderer.shared.draw(item, at: CGPoint(x: xMid - item.size.width / 2, y: y0 + halfH + 10), in: ctx)
            if let n0 = band.n0 {
                let n0Item = LatexRenderer.shared.item("N_0=\(n0)", size: 12, color: Self.sequenceN0Color)
                LatexRenderer.shared.draw(n0Item, at: CGPoint(x: xMid - n0Item.size.width / 2, y: y0 - halfH - n0Item.size.height - 6), in: ctx)
            }
        } else {
            // 平面直角坐标系：水平带子 y ∈ [L - ε, L + ε]
            let yLo = vp.toScreen(Vec2(0, band.limit - band.epsilon)).y
            let yHi = vp.toScreen(Vec2(0, band.limit + band.epsilon)).y
            let yMid = vp.toScreen(Vec2(0, band.limit)).y
            let bandRect = CGRect(x: vp.bounds.minX, y: min(yLo, yHi), width: vp.bounds.width, height: abs(yHi - yLo))
            ctx.setFillColor(Self.sequenceLimitBandFill.cgColor)
            ctx.fill(bandRect)
            ctx.setStrokeColor(Self.sequenceLimitEdgeColor.cgColor)
            ctx.setLineWidth(0.9)
            ctx.setLineDash(phase: 0, lengths: [4, 3])
            ctx.move(to: CGPoint(x: vp.bounds.minX, y: yLo)); ctx.addLine(to: CGPoint(x: vp.bounds.maxX, y: yLo))
            ctx.move(to: CGPoint(x: vp.bounds.minX, y: yHi)); ctx.addLine(to: CGPoint(x: vp.bounds.maxX, y: yHi))
            ctx.strokePath()
            // y = L 水平虚线
            ctx.setStrokeColor(Self.sequenceLimitLineColor.cgColor)
            ctx.setLineWidth(1.2)
            ctx.setLineDash(phase: 0, lengths: [6, 4])
            ctx.move(to: CGPoint(x: vp.bounds.minX, y: yMid)); ctx.addLine(to: CGPoint(x: vp.bounds.maxX, y: yMid))
            ctx.strokePath()
            let limItem = LatexRenderer.shared.item("L=\(AxesLayoutFormat.format(band.limit, decimals: 3))", size: 12, color: Self.sequenceLimitLineColor)
            if yMid >= vp.bounds.minY - 20 && yMid <= vp.bounds.maxY + 20 {
                LatexRenderer.shared.draw(limItem, at: CGPoint(x: vp.bounds.maxX - limItem.size.width - 8, y: yMid + 4), in: ctx)
            }
            // N₀ 竖直虚线与标注
            if style != .cobweb, let n0 = band.n0 {
                let xN0 = vp.toScreen(Vec2(Double(n0), 0)).x
                if xN0 >= vp.bounds.minX - 20 && xN0 <= vp.bounds.maxX + 20 {
                    ctx.setStrokeColor(Self.sequenceN0Color.cgColor)
                    ctx.setLineWidth(1.2)
                    ctx.setLineDash(phase: 0, lengths: [5, 3])
                    ctx.move(to: CGPoint(x: xN0, y: vp.bounds.minY))
                    ctx.addLine(to: CGPoint(x: xN0, y: vp.bounds.maxY))
                    ctx.strokePath()
                    let n0Item = LatexRenderer.shared.item("N_0=\(n0)", size: 12, color: Self.sequenceN0Color)
                    let labelY = min(vp.bounds.maxY - n0Item.size.height - 6, max(vp.bounds.minY + 6, max(yLo, yHi) + 6))
                    LatexRenderer.shared.draw(n0Item, at: CGPoint(x: xN0 + 4, y: labelY), in: ctx)
                }
            }
        }
        ctx.restoreGState()
    }
}
