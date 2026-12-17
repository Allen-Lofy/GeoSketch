import AppKit
import GeoKernel

extension SketchRenderer {
    // MARK: 操作按钮

    /// 用圆弧构造真圆角矩形路径（Mac / PDF / PNG / SVG / Web Canvas 全部一致）
    static func roundedRectPath(_ r: CGRect, radius: CGFloat) -> CGPath {
        let rad = min(radius, r.width / 2, r.height / 2)
        let p = CGMutablePath()
        guard rad > 0.1 else {
            p.addRect(r)
            return p
        }
        p.move(to: CGPoint(x: r.minX + rad, y: r.minY))
        p.addLine(to: CGPoint(x: r.maxX - rad, y: r.minY))
        p.addArc(center: CGPoint(x: r.maxX - rad, y: r.minY + rad), radius: rad, startAngle: -.pi / 2, endAngle: 0, clockwise: false)
        p.addLine(to: CGPoint(x: r.maxX, y: r.maxY - rad))
        p.addArc(center: CGPoint(x: r.maxX - rad, y: r.maxY - rad), radius: rad, startAngle: 0, endAngle: .pi / 2, clockwise: false)
        p.addLine(to: CGPoint(x: r.minX + rad, y: r.maxY))
        p.addArc(center: CGPoint(x: r.minX + rad, y: r.maxY - rad), radius: rad, startAngle: .pi / 2, endAngle: .pi, clockwise: false)
        p.addLine(to: CGPoint(x: r.minX, y: r.minY + rad))
        p.addArc(center: CGPoint(x: r.minX + rad, y: r.minY + rad), radius: rad, startAngle: .pi, endAngle: 3 * .pi / 2, clockwise: false)
        p.closeSubpath()
        return p
    }

    /// 按钮在屏幕上的矩形（使用屏幕尺寸，不随缩放变大变小；锚点为左上角）
    static func buttonRect(_ obj: GeoObject, sketch: Sketch, active: Bool, viewport vp: Viewport) -> CGRect {
        guard case .button(let spec) = obj.definition else { return .zero }
        let title = spec.displayTitle(in: sketch, active: active)
        let fontSize = max(9, obj.label.fontSize)
        let item = LatexRenderer.shared.plain(title, size: fontSize, color: Self.labelDefault)
        let padX = max(12, CGFloat(fontSize) * 0.8)
        let padY = max(6, CGFloat(fontSize) * 0.4)
        let w = max(56, item.size.width + padX * 2)
        let h = max(28, item.size.height + padY * 2)
        let tl = vp.toScreen(Vec2(spec.x, spec.y))
        return CGRect(x: tl.x, y: tl.y - h, width: w, height: h)
    }

    private static func mix(_ a: RGBA, _ b: RGBA, _ t: Double) -> RGBA {
        let u = min(1, max(0, t))
        return RGBA(a.r + (b.r - a.r) * u, a.g + (b.g - a.g) * u, a.b + (b.b - a.b) * u, a.a + (b.a - a.a) * u)
    }

    func drawButton(_ obj: GeoObject, spec: ButtonSpec, selected: Bool, hovered: Bool, pressed: Bool, active: Bool, in ctx: some DrawingSurface) {
        let enabled = spec.isEnabled(in: sketch)
        let baseRect = Self.buttonRect(obj, sketch: sketch, active: active, viewport: viewport)
        let rect = pressed && enabled ? baseRect.offsetBy(dx: 0, dy: -0.5) : baseRect
        let corner = min(8, rect.height * 0.28)
        let path = Self.roundedRectPath(rect, radius: corner)
        let st = obj.style

        let fillColor: RGBA
        let borderColor: RGBA
        let textColor: RGBA
        let borderWidth: CGFloat

        if enabled {
            let tint: Double = pressed ? 0.20 : (hovered ? (active ? 0.16 : 0.11) : (active ? 0.11 : 0.05))
            fillColor = Self.mix(.white, st.color, tint)
            let alpha: Double = pressed ? 0.92 : (hovered ? 0.72 : (active ? 0.65 : 0.40))
            borderColor = RGBA(st.color.r, st.color.g, st.color.b, st.color.a * alpha)
            borderWidth = (hovered || pressed || active) ? 1.25 : 1.0
            let lum = 0.299 * st.color.r + 0.587 * st.color.g + 0.114 * st.color.b
            textColor = lum > 0.78 ? Self.labelDefault : st.color
        } else {
            fillColor = RGBA(0.95, 0.95, 0.96)
            borderColor = RGBA(0.76, 0.76, 0.80)
            borderWidth = 1.0
            textColor = RGBA(0.56, 0.56, 0.60)
        }

        ctx.saveGState()
        ctx.setLineDash(phase: 0, lengths: [])
        if selected {
            let ring = Self.roundedRectPath(rect.insetBy(dx: -2.5, dy: -2.5), radius: corner + 2)
            ctx.addPath(ring)
            ctx.setStrokeColor(Self.accent.withAlpha(0.55))
            ctx.setLineWidth(2.5)
            ctx.strokePath()
        }
        ctx.addPath(path)
        ctx.setFillColor(fillColor.cgColor)
        ctx.fillPath()
        ctx.addPath(path)
        ctx.setStrokeColor(borderColor.cgColor)
        ctx.setLineWidth(borderWidth)
        ctx.strokePath()
        ctx.restoreGState()

        let title = spec.displayTitle(in: sketch, active: active)
        let fontSize = max(9, obj.label.fontSize)
        let item = LatexRenderer.shared.plain(title, size: fontSize, color: textColor)
        let origin = CGPoint(x: rect.midX - item.size.width / 2, y: rect.midY - item.size.height / 2)
        LatexRenderer.shared.draw(item, at: origin, in: ctx)
    }
}
