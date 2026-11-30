// 生成 1024×1024 的应用图标：swift Icon/render-icon.swift out.png
import AppKit

let size = 1024.0
let img = NSImage(size: NSSize(width: size, height: size), flipped: false) { rect in
    let ctx = NSGraphicsContext.current!.cgContext
    // 背景圆角矩形
    let bg = CGPath(roundedRect: rect.insetBy(dx: 100, dy: 100), cornerWidth: 185, cornerHeight: 185, transform: nil)
    ctx.addPath(bg)
    ctx.clip()
    let colors = [CGColor(srgbRed: 0.98, green: 0.97, blue: 0.94, alpha: 1), CGColor(srgbRed: 0.90, green: 0.92, blue: 0.96, alpha: 1)]
    let grad = CGGradient(colorsSpace: CGColorSpace(name: CGColorSpace.sRGB), colors: colors as CFArray, locations: [0, 1])!
    ctx.drawLinearGradient(grad, start: CGPoint(x: 0, y: size), end: CGPoint(x: 0, y: 0), options: [])
    // 网格
    ctx.setStrokeColor(CGColor(srgbRed: 0.2, green: 0.3, blue: 0.5, alpha: 0.1))
    ctx.setLineWidth(4)
    for i in stride(from: 160.0, through: 880, by: 80) {
        ctx.move(to: CGPoint(x: i, y: 100)); ctx.addLine(to: CGPoint(x: i, y: 924))
        ctx.move(to: CGPoint(x: 100, y: i)); ctx.addLine(to: CGPoint(x: 924, y: i))
    }
    ctx.strokePath()
    // 三角形 + 外接圆
    let a = CGPoint(x: 420, y: 760), b = CGPoint(x: 250, y: 330), c = CGPoint(x: 790, y: 330)
    let d = 2 * (a.x * (b.y - c.y) + b.x * (c.y - a.y) + c.x * (a.y - b.y))
    let ux = ((a.x*a.x + a.y*a.y) * (b.y - c.y) + (b.x*b.x + b.y*b.y) * (c.y - a.y) + (c.x*c.x + c.y*c.y) * (a.y - b.y)) / d
    let uy = ((a.x*a.x + a.y*a.y) * (c.x - b.x) + (b.x*b.x + b.y*b.y) * (a.x - c.x) + (c.x*c.x + c.y*c.y) * (b.x - a.x)) / d
    let r = hypot(a.x - ux, a.y - uy)
    ctx.setStrokeColor(CGColor(srgbRed: 0.13, green: 0.40, blue: 0.85, alpha: 1))
    ctx.setLineWidth(22)
    ctx.strokeEllipse(in: CGRect(x: ux - r, y: uy - r, width: 2 * r, height: 2 * r))
    ctx.setFillColor(CGColor(srgbRed: 0.72, green: 0.45, blue: 0.15, alpha: 0.18))
    ctx.move(to: a); ctx.addLine(to: b); ctx.addLine(to: c); ctx.closePath()
    ctx.fillPath()
    ctx.setStrokeColor(CGColor(srgbRed: 0.16, green: 0.18, blue: 0.24, alpha: 1))
    ctx.setLineWidth(20)
    ctx.setLineJoin(.round)
    ctx.move(to: a); ctx.addLine(to: b); ctx.addLine(to: c); ctx.closePath()
    ctx.strokePath()
    for p in [a, b, c] {
        ctx.setFillColor(CGColor(srgbRed: 0.13, green: 0.40, blue: 0.85, alpha: 1))
        ctx.fillEllipse(in: CGRect(x: p.x - 38, y: p.y - 38, width: 76, height: 76))
        ctx.setFillColor(.white)
        ctx.fillEllipse(in: CGRect(x: p.x - 16, y: p.y - 16, width: 32, height: 32))
    }
    return true
}
let rep = NSBitmapImageRep(data: img.tiffRepresentation!)!
try! rep.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: CommandLine.arguments[1]))
