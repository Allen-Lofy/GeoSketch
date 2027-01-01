import AppKit
import SwiftUI
import Combine
import UniformTypeIdentifiers
import GeoKernel

extension EditorModel {
    // MARK: - 构造预览 / 框选框

    /// 画布上看得见的痕迹。only：只要这些点的（拷贝所选）
    func shownTraces(only: Set<UUID>? = nil) -> [(color: RGBA, points: [Vec2])] {
        traces.filter { $0.value.count >= 2 && only?.contains($0.key) ?? true }.sorted { $0.key.uuidString < $1.key.uuidString }
            .map { (sketch[$0.key]?.style.color ?? .blue, $0.value) }
    }

    /// 仅画在编辑层。缩得很小时按整倍数抽稀显示，保留实际格距和原点。
    private func drawAlignmentGrid(in ctx: CGContext) {
        let grid = prefs.alignmentGrid, vp = viewport
        let pixels = grid.spacing * vp.scale
        guard grid.enabled, grid.visible, pixels.isFinite, pixels > 0 else { return }
        let step = pixels * max(1, (8 / pixels).rounded(.up))
        let origin = vp.toScreen(.zero)
        ctx.saveGState()
        ctx.setStrokeColor(SketchRenderer.accent.withAlpha(0.16))
        ctx.setLineWidth(0.7)
        for x in stride(from: origin.x.truncatingRemainder(dividingBy: step), through: vp.size.width, by: step) {
            ctx.move(to: CGPoint(x: x, y: 0))
            ctx.addLine(to: CGPoint(x: x, y: vp.size.height))
        }
        for y in stride(from: origin.y.truncatingRemainder(dividingBy: step), through: vp.size.height, by: step) {
            ctx.move(to: CGPoint(x: 0, y: y))
            ctx.addLine(to: CGPoint(x: vp.size.width, y: y))
        }
        ctx.strokePath()
        ctx.restoreGState()
    }

    func drawOverlay(in ctx: CGContext) {
        let vp = viewport
        drawAlignmentGrid(in: ctx)
        if imageEdit != nil { drawPictureEdit(in: ctx) }
        defer { if prefs.rulerUnit != .off && !Self.hidesSnapText { drawRulers(in: ctx) } }
        // 追踪痕迹
        for t in shownTraces() { SketchRenderer.drawTrace(t.points, t.color, vp, in: ctx) }
        // 修剪：鼠标下面要删掉的那段（红色虚线）
        if tool == .trim, let pts = trimPreview, pts.count >= 2 {
            ctx.saveGState()
            ctx.addLines(between: pts.map { vp.toScreen($0) })
            ctx.setStrokeColor(RGBA(0.9, 0.2, 0.2).withAlpha(0.85))
            ctx.setLineWidth(3)
            ctx.setLineCap(.round)
            ctx.setLineDash(phase: 0, lengths: [6, 4])
            ctx.strokePath()
            ctx.restoreGState()
        }
        // 填充工具：鼠标下面那块区域
        if tool == .fill, let loops = fillPreview {
            let path = CGMutablePath()
            for l in loops { path.addLines(between: l.map { vp.toScreen($0) }); path.closeSubpath() }
            ctx.saveGState()
            ctx.addPath(path)
            ctx.setFillColor(SketchRenderer.accent.withAlpha(0.16))
            ctx.fillPath(using: .evenOdd)
            ctx.addPath(path)
            ctx.setStrokeColor(SketchRenderer.accent.withAlpha(0.7))
            ctx.setLineWidth(1.5)
            ctx.setLineDash(phase: 0, lengths: [5, 3])
            ctx.strokePath()
            ctx.restoreGState()
        }
        if let r = marquee {
            ctx.setFillColor(SketchRenderer.accent.withAlpha(0.08))
            ctx.fill(r)
            ctx.setStrokeColor(SketchRenderer.accent.withAlpha(0.6))
            ctx.setLineWidth(1)
            ctx.stroke(r)
        }
        if guides.x != nil || guides.y != nil {
            ctx.saveGState()
            ctx.setStrokeColor(RGBA(0.95, 0.35, 0.55).withAlpha(0.85))
            ctx.setLineWidth(1)
            ctx.setLineDash(phase: 0, lengths: [4, 3])
            if let x = guides.x {
                let sx = vp.toScreen(Vec2(x, 0)).x
                ctx.move(to: CGPoint(x: sx, y: 0)); ctx.addLine(to: CGPoint(x: sx, y: vp.size.height))
            }
            if let y = guides.y {
                let sy = vp.toScreen(Vec2(0, y)).y
                ctx.move(to: CGPoint(x: 0, y: sy)); ctx.addLine(to: CGPoint(x: vp.size.width, y: sy))
            }
            ctx.strokePath()
            ctx.restoreGState()
        }
        for p in axisHandles().map(\.handle.point) + imageCorners().map(\.point) {
            let r = CGRect(x: p.x - 5, y: p.y - 5, width: 10, height: 10)
            ctx.setFillColor(.white)
            ctx.fillEllipse(in: r)
            ctx.setStrokeColor(SketchRenderer.accent.cgColor)
            ctx.setLineWidth(2)
            ctx.strokeEllipse(in: r)
        }
        for p in visibleSolidHandles().map({ vp.toScreen($0.at) }) + circleHandles().map(\.point) {
            let r = CGRect(x: p.x - 4, y: p.y - 4, width: 8, height: 8)
            ctx.setFillColor(.white)
            ctx.fill(r)
            ctx.setStrokeColor(SketchRenderer.accent.cgColor)
            ctx.setLineWidth(1.5)
            ctx.stroke(r)
        }
        if let (s, ids) = rotationPreview {
            var only = s
            for i in only.objects.indices where !ids.contains(only.objects[i].id) { only.objects[i].hidden = true }
            ctx.saveGState()
            ctx.setAlpha(0.6)
            ctx.beginTransparencyLayer(auxiliaryInfo: nil)
            SketchRenderer(sketch: only, geometry: Solver.solve(only).geometry, viewport: vp, selection: ids).draw(in: ctx)
            ctx.endTransparencyLayer()
            ctx.restoreGState()
        }
        if let r = rotating, let c = geometry[r.center]?.asPoint {
            let q = vp.toScreen(c)
            ctx.setStrokeColor(SketchRenderer.accent.cgColor)
            ctx.setLineWidth(1.5)
            ctx.strokeEllipse(in: CGRect(x: q.x - 9, y: q.y - 9, width: 18, height: 18))
            if r.start != nil, let m = mouseScreen {
                ctx.setLineDash(phase: 0, lengths: [4, 3])
                ctx.move(to: q); ctx.addLine(to: m); ctx.strokePath()
                ctx.setLineDash(phase: 0, lengths: [])
            }
        }
        // 正在书写的手写批注预览
        if let stroke = activeInk {
            SketchRenderer.drawInk(points: stroke.points, highlighter: stroke.highlighter, style: stroke.style,
                                   viewport: vp, selected: false, hovered: false, in: ctx)
        }
        // 橡皮擦光标圆环
        if tool == .ink, prefs.inkMode == .eraser, showInk, let m = mouseScreen {
            let r: CGFloat = 9
            ctx.saveGState()
            ctx.setStrokeColor(RGBA(0.4, 0.4, 0.45, 0.85).cgColor)
            ctx.setFillColor(RGBA(1, 1, 1, 0.4).cgColor)
            ctx.setLineWidth(1.2)
            let rect = CGRect(x: m.x - r, y: m.y - r, width: 2 * r, height: 2 * r)
            ctx.fillEllipse(in: rect)
            ctx.strokeEllipse(in: rect)
            ctx.restoreGState()
        }
        drawFreeTransform(in: ctx)
        if let r = smart { drawSmart(r, in: ctx) }
        if tool == .iterate, let draft = iterationDraft { drawIterationOverlay(draft, in: ctx) }
        // 自定义工具只差最后一个点：先画出将要作的图形
        if let (s, g, made) = customToolPreview {
            var only = s
            for i in only.objects.indices where !made.contains(only.objects[i].id) { only.objects[i].hidden = true }
            ctx.saveGState()
            ctx.setAlpha(0.6)
            ctx.beginTransparencyLayer(auxiliaryInfo: nil)
            var r = SketchRenderer(sketch: only, geometry: g, viewport: vp)
            r.labels = false
            r.draw(in: ctx)
            ctx.endTransparencyLayer()
            ctx.restoreGState()
        }
        guard !pending.isEmpty, let m = mouseScreen else { return }
        let aim = smart == nil ? aim(at: m) : nil
        let mw = smart?.point ?? aim?.point ?? vp.toWorld(m)
        if let aim, aim.isAttached {
            // 吸在线、圆或交点上：在落点画个小圈
            let q = vp.toScreen(aim.point), dot = CGRect(x: q.x - 4.5, y: q.y - 4.5, width: 9, height: 9)
            ctx.setFillColor(.white)
            ctx.fillEllipse(in: dot)
            ctx.setStrokeColor(SketchRenderer.accent.cgColor)
            ctx.setLineWidth(1.8)
            ctx.strokeEllipse(in: dot)
        }
        let g = geometry
        let pts = pending.compactMap { g[$0]?.asPoint }
        ctx.saveGState()
        ctx.setStrokeColor(SketchRenderer.accent.withAlpha(0.8))
        ctx.setLineWidth(1.2)
        ctx.setLineDash(phase: 0, lengths: [5, 4])
        func strokeLine(_ l: LineGeom) {
            if let (a, b) = l.clipped(to: vp.worldMin, vp.worldMax) {
                ctx.move(to: vp.toScreen(a)); ctx.addLine(to: vp.toScreen(b)); ctx.strokePath()
            }
        }
        switch tool {
        case .segment, .line, .ray, .vector:
            if let a = pts.first, a != mw {
                strokeLine(LineGeom(p: a, q: mw, kind: tool == .ray ? .ray : tool == .line ? .line : .segment))
            }
        case .circle:
            if let c = pts.first {
                let r = c.distance(to: mw) * vp.scale, sc = vp.toScreen(c)
                ctx.strokeEllipse(in: CGRect(x: sc.x - r, y: sc.y - r, width: 2 * r, height: 2 * r))
            }
        case .circle3:
            if pts.count == 2, let (c, r) = GeoMath.circumcircle(pts[0], pts[1], mw) {
                let sr = r * vp.scale, sc = vp.toScreen(c)
                ctx.strokeEllipse(in: CGRect(x: sc.x - sr, y: sc.y - sr, width: 2 * sr, height: 2 * sr))
            } else if let a = pts.first {
                strokeLine(LineGeom(p: a, q: mw, kind: .segment))
            }
        case .polygon, .angleBisector, .midpoint, .perpBisector:
            let all = (pts + [mw]).map { vp.toScreen($0) }
            ctx.addLines(between: all)
            ctx.strokePath()
        case .perpendicular, .parallel:
            if let lid = pending.first(where: { sketch[$0]?.kind == .line }), let l = g[lid]?.asLine {
                let d = tool == .perpendicular ? l.direction.normalized.perp : l.direction.normalized
                strokeLine(LineGeom(p: mw, q: mw + d, kind: .line))
            }
        default:
            break
        }
        ctx.restoreGState()
    }

    /// 智能吸附的预览：相关的线、吸到的位置、提示文字
    private func drawSmart(_ r: SmartSnap.Result, in ctx: CGContext) {
        let vp = viewport, color = RGBA(0.95, 0.35, 0.55)
        ctx.saveGState()
        ctx.setStrokeColor(color.withAlpha(0.85))
        ctx.setLineWidth(1.2)
        ctx.setLineDash(phase: 0, lengths: [5, 4])
        for l in r.guides {
            if let (a, b) = l.clipped(to: vp.worldMin, vp.worldMax) { ctx.move(to: vp.toScreen(a)); ctx.addLine(to: vp.toScreen(b)) }
        }
        ctx.strokePath()
        ctx.setLineDash(phase: 0, lengths: [])
        // 三角形的各个心
        for m in r.markers where m.point != r.point {
            let q = vp.toScreen(m.point), k: CGFloat = m.label.isEmpty ? 2 : 3.5
            ctx.setFillColor(m.label.isEmpty ? color.withAlpha(0.45) : CGColor.white)
            ctx.setLineWidth(1.4)
            let dot = CGRect(x: q.x - k, y: q.y - k, width: 2 * k, height: 2 * k)
            ctx.fillEllipse(in: dot)
            if !m.label.isEmpty {
                ctx.strokeEllipse(in: dot)
                Self.draw(NSAttributedString(string: m.label, attributes: [.font: NSFont.systemFont(ofSize: 10, weight: .semibold), .foregroundColor: color.nsColor]),
                          at: CGPoint(x: q.x + 5, y: q.y - 14), in: ctx)
            }
        }
        let c = vp.toScreen(r.point)
        ctx.setFillColor(.white)
        ctx.fillEllipse(in: CGRect(x: c.x - 5, y: c.y - 5, width: 10, height: 10))
        ctx.setLineWidth(2)
        ctx.strokeEllipse(in: CGRect(x: c.x - 5, y: c.y - 5, width: 10, height: 10))
        // 圆工具：先画出将要作的圆
        if makesCircle(r), case .center(let kind, let a, let b, _) = r.recipe, let pa = geometry[a]?.asPoint, let pb = geometry[b]?.asPoint {
            let R = (kind == .incenter ? LineGeom(p: pa, q: pb, kind: .line).distance(to: r.point) : pa.distance(to: r.point)) * vp.scale
            ctx.setLineWidth(1.2)
            ctx.setLineDash(phase: 0, lengths: [5, 4])
            ctx.strokeEllipse(in: CGRect(x: c.x - R, y: c.y - R, width: 2 * R, height: 2 * R))
        }
        ctx.restoreGState()
        if Self.hidesSnapText { return }
        let text = NSAttributedString(string: r.hint, attributes: [.font: NSFont.systemFont(ofSize: 11, weight: .medium), .foregroundColor: NSColor.white])
        let size = text.size()
        var box = CGRect(x: c.x + 12, y: c.y + 12, width: size.width + 10, height: size.height + 4)
        if box.maxX > vp.size.width { box.origin.x = c.x - 12 - box.width }
        if box.maxY > vp.size.height { box.origin.y = c.y - 12 - box.height }
        ctx.addPath(CGPath(roundedRect: box, cornerWidth: 4, cornerHeight: 4, transform: nil))
        ctx.setFillColor(color.withAlpha(0.95))
        ctx.fillPath()
        Self.draw(text, at: CGPoint(x: box.minX + 5, y: box.minY + 2), in: ctx)
    }

    /// 只叠在编辑画布上。零刻度对准数学原点，主刻度根据缩放疏密调整。
    private func drawRulers(in ctx: CGContext) {
        let vp = viewport, w = vp.size.width, h = vp.size.height
        let factor = prefs.rulerFactor, step = AxesLayout.niceStep(64 * factor / vp.scale)
        guard w > 100, h > 80, step.isFinite, step > 0 else { return }
        let ink = RGBA(0.23, 0.29, 0.38)
        func text(_ s: String) -> NSAttributedString {
            NSAttributedString(string: s, attributes: [.font: NSFont.systemFont(ofSize: 10, weight: .medium), .foregroundColor: ink.nsColor])
        }
        ctx.saveGState()
        ctx.setFillColor(RGBA(0.95, 0.96, 0.98, 0.94).cgColor)
        ctx.fill(CGRect(x: 0, y: h - 20, width: w, height: 20))
        ctx.fill(CGRect(x: 0, y: 0, width: 42, height: h - 20))
        ctx.setStrokeColor(ink.cgColor)
        ctx.setLineWidth(0.8)
        Self.draw(text(prefs.rulerUnit == .math ? "单位" : prefs.rulerUnit.rawValue), at: CGPoint(x: 9, y: h - 16), in: ctx)
        for horizontal in [true, false] {
            let lower = (horizontal ? vp.worldMin.x : vp.worldMin.y) * factor
            let spacing = step / 5
            let first = ceil(lower / spacing)
            let length = horizontal ? w : h
            let pixels = spacing * vp.scale / factor
            guard pixels.isFinite, pixels > 0, first.isFinite else { continue }
            for i in 0...Int(ceil(length / pixels)) {
                let index = first + Double(i)
                let pos = (index * spacing - lower) * vp.scale / factor
                guard horizontal ? pos > 44 : pos < h - 22 else { continue }
                let major = index.truncatingRemainder(dividingBy: 5) == 0
                let tick: CGFloat = major ? 6 : 3
                ctx.move(to: horizontal ? CGPoint(x: pos, y: h - 20) : CGPoint(x: 42, y: pos))
                ctx.addLine(to: horizontal ? CGPoint(x: pos, y: h - 20 + tick) : CGPoint(x: 42 - tick, y: pos))
                ctx.strokePath()
                if major {
                    let t = text(AxesLayoutFormat.format(index * spacing, decimals: 6))
                    let p = horizontal ? CGPoint(x: pos - t.size().width / 2, y: h - 14) : CGPoint(x: 34 - t.size().width, y: pos - 6)
                    if p.x >= (horizontal ? 42 : 0) { Self.draw(t, at: p, in: ctx) }
                }
            }
        }
        ctx.restoreGState()
    }

    /// 放大镜里只画记号，不重复写字
    static var hidesSnapText = false

    /// p 是左下角。UIKit 按 y 向下排字，翻过来再画
    private static func draw(_ s: NSAttributedString, at p: CGPoint, in ctx: CGContext) {
        #if os(iOS)
        ctx.saveGState()
        ctx.translateBy(x: p.x, y: p.y + s.size().height)
        ctx.scaleBy(x: 1, y: -1)
        UIGraphicsPushContext(ctx)
        s.draw(at: .zero)
        UIGraphicsPopContext()
        ctx.restoreGState()
        #else
        s.draw(at: p)
        #endif
    }
}
