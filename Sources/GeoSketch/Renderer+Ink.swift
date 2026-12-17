import AppKit
import GeoKernel

extension SketchRenderer {
    /// 荧光笔默认透明度与线宽倍数
    static let highlighterAlpha: Double = 0.35
    static func inkStrokeWidth(_ st: Style, highlighter: Bool) -> Double {
        highlighter ? st.lineWidth * 3 : st.lineWidth
    }

    /// 用相邻点中点构造平滑二次贝塞尔路径（屏幕坐标）
    static func smoothInkPath(_ pts: [CGPoint]) -> CGPath {
        let path = CGMutablePath()
        guard let first = pts.first else { return path }
        path.move(to: first)
        if pts.count == 2 {
            path.addLine(to: pts[1])
        } else if pts.count >= 3 {
            for i in 1..<(pts.count - 2) {
                let mid = CGPoint(x: (pts[i].x + pts[i + 1].x) / 2, y: (pts[i].y + pts[i + 1].y) / 2)
                path.addQuadCurve(to: mid, control: pts[i])
            }
            path.addQuadCurve(to: pts[pts.count - 1], control: pts[pts.count - 2])
        }
        return path
    }

    /// 绘制一笔手写批注（屏幕、导出、书写预览共用）
    static func drawInk(points: [Vec2], highlighter: Bool, style st: Style, viewport: Viewport,
                        selected: Bool, hovered: Bool, in ctx: some DrawingSurface) {
        let pts = points.map { viewport.toScreen($0) }
        guard !pts.isEmpty else { return }
        let w = CGFloat(inkStrokeWidth(st, highlighter: highlighter))
        let extra: CGFloat = hovered ? 1 : 0
        let color = st.color.withAlpha(highlighter ? st.color.a * highlighterAlpha : st.color.a)
        ctx.saveGState()
        ctx.setLineCap(.round)
        ctx.setLineJoin(.round)
        ctx.setLineDash(phase: 0, lengths: [])
        if pts.count == 1 {
            let r = max(1, (w + extra) / 2)
            let p = pts[0]
            if selected {
                ctx.setFillColor(Self.accent.withAlpha(0.35))
                ctx.fillEllipse(in: CGRect(x: p.x - r - 4, y: p.y - r - 4, width: 2 * r + 8, height: 2 * r + 8))
            }
            if w > 0 {
                ctx.setFillColor(color)
                ctx.fillEllipse(in: CGRect(x: p.x - r, y: p.y - r, width: 2 * r, height: 2 * r))
            }
        } else {
            let path = smoothInkPath(pts)
            if selected {
                ctx.addPath(path)
                ctx.setStrokeColor(Self.accent.withAlpha(0.35))
                ctx.setLineWidth(w + 7)
                ctx.strokePath()
            }
            if w > 0 {
                ctx.addPath(path)
                ctx.setStrokeColor(color)
                ctx.setLineWidth(w + extra)
                ctx.strokePath()
            }
        }
        ctx.restoreGState()
    }
}
