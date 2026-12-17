import AppKit
import GeoKernel

extension SketchRenderer {
    func drawPiecewiseEndpoints(_ f: FunctionGeom, style st: Style, extra: CGFloat, in ctx: some DrawingSurface) {
        if case .piecewise(let pw) = f.form, pw.showEndpoints,
           let range = f.visibleRange(viewport.worldMin, viewport.worldMax) {
            let r = CGFloat(max(3.5, st.lineWidth * 1.25)) + extra * 0.5
            let sw = CGFloat(max(1.5, st.lineWidth * 0.85)) + extra * 0.3
            ctx.saveGState()
            ctx.setLineDash(phase: 0, lengths: [])
            for ep in pw.visibleEndpoints(in: range, variables: f.variables, map: f.map) {
                let sp = viewport.toScreen(ep.point)
                let rect = CGRect(x: sp.x - r, y: sp.y - r, width: 2 * r, height: 2 * r)
                if ep.closed {
                    ctx.setFillColor(st.color.cgColor)
                    ctx.fillEllipse(in: rect)
                } else {
                    ctx.setFillColor(RGBA.white.cgColor)
                    ctx.fillEllipse(in: rect)
                    ctx.setStrokeColor(st.color.cgColor)
                    ctx.setLineWidth(sw)
                    ctx.strokeEllipse(in: rect)
                }
            }
            ctx.restoreGState()
        }
    }
}
