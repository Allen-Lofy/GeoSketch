import AppKit

/// 画图的目标。屏幕、PDF、PNG 用 CGContext，导出 SVG 用 SVGSurface；画板的绘制代码只认这些方法，
/// 所以 SVG 和屏幕上画出来的一模一样。（网页版的 CGContext 是录制指令的替身，也满足这个协议）
protocol DrawingSurface: AnyObject {
    func saveGState()
    func restoreGState()
    func setFillColor(_ c: CGColor)
    func setStrokeColor(_ c: CGColor)
    func setLineWidth(_ w: CGFloat)
    func setLineDash(phase: CGFloat, lengths: [CGFloat])
    func setLineCap(_ c: CGLineCap)
    func setLineJoin(_ j: CGLineJoin)
    func setAlpha(_ a: CGFloat)
    func translateBy(x: CGFloat, y: CGFloat)
    func scaleBy(x: CGFloat, y: CGFloat)
    func concatenate(_ t: CGAffineTransform)
    func beginPath()
    func move(to p: CGPoint)
    func addLine(to p: CGPoint)
    func addLines(between ps: [CGPoint])
    func addRect(_ r: CGRect)
    func addEllipse(in r: CGRect)
    func addPath(_ p: CGPath)
    func addArc(center: CGPoint, radius: CGFloat, startAngle: CGFloat, endAngle: CGFloat, clockwise: Bool)
    func closePath()
    func fillPath(using rule: CGPathFillRule)
    func strokePath()
    func clip(using rule: CGPathFillRule)
    func clip(to r: CGRect)
    func fill(_ r: CGRect)
    func stroke(_ r: CGRect)
    func fillEllipse(in r: CGRect)
    func strokeEllipse(in r: CGRect)
    var interpolationQuality: CGInterpolationQuality { get set }
    func drawImage(_ image: CGImage, in r: CGRect)
    /// SVG 里把一个对象的图形放进一组（名字是对象名），其他目标什么都不做
    func beginGroup(_ name: String)
    func endGroup()
}

extension DrawingSurface {
    func fillPath() { fillPath(using: .winding) }
    func clip() { clip(using: .winding) }
    func beginGroup(_ name: String) {}
    func endGroup() {}
}

extension CGContext: DrawingSurface {
    func drawImage(_ image: CGImage, in r: CGRect) { draw(image, in: r) }
}
