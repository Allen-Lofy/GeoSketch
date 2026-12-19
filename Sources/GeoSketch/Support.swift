import AppKit
import SwiftUI
import GeoKernel

// MARK: - 视口：世界坐标（数学坐标）与屏幕坐标（NSView，y 向上）互转

struct Viewport {
    var center: Vec2
    var scale: Double
    var size: CGSize

    init(_ v: ViewState, size: CGSize) {
        center = v.center
        scale = v.scale
        self.size = size
    }

    func toScreen(_ w: Vec2) -> CGPoint {
        CGPoint(x: size.width / 2 + (w.x - center.x) * scale,
                y: size.height / 2 + (w.y - center.y) * scale)
    }

    func toWorld(_ p: CGPoint) -> Vec2 {
        Vec2(center.x + (p.x - size.width / 2) / scale,
             center.y + (p.y - size.height / 2) / scale)
    }

    var bounds: CGRect { CGRect(origin: .zero, size: size) }
    var worldMin: Vec2 { toWorld(.zero) }
    var worldMax: Vec2 { toWorld(CGPoint(x: size.width, y: size.height)) }

    /// 把一条世界坐标中的直线换成屏幕坐标中的直线
    func toScreen(_ l: LineGeom) -> LineGeom {
        LineGeom(p: toScreen(l.p).vec, q: toScreen(l.q).vec, kind: l.kind)
    }
}

extension CGPoint {
    init(_ v: Vec2) { self.init(x: v.x, y: v.y) }
    var vec: Vec2 { Vec2(x, y) }
    func distance(to o: CGPoint) -> CGFloat { hypot(x - o.x, y - o.y) }
}

extension CGRect {
    init(from a: CGPoint, to b: CGPoint) {
        self.init(x: min(a.x, b.x), y: min(a.y, b.y), width: abs(a.x - b.x), height: abs(a.y - b.y))
    }
}

// MARK: - 颜色

extension RGBA {
    var cgColor: CGColor { CGColor(srgbRed: r, green: g, blue: b, alpha: a) }
    var nsColor: NSColor { NSColor(srgbRed: r, green: g, blue: b, alpha: a) }
    func withAlpha(_ alpha: Double) -> CGColor { CGColor(srgbRed: r, green: g, blue: b, alpha: a * alpha) }

    init(_ ns: NSColor) {
        let c = ns.usingColorSpace(.sRGB) ?? .black
        self.init(Double(c.redComponent), Double(c.greenComponent), Double(c.blueComponent), Double(c.alphaComponent))
    }

    var darker: RGBA { RGBA(r * 0.7, g * 0.7, b * 0.7, a) }
}

// MARK: - 坐标轴刻度

enum AxesLayout {
    /// 实际使用的刻度间距
    /// 按 π 标刻度时的间隔：π/2，挤了就 π、2π
    static func piStep(scale: Double) -> Double {
        for k in [0.5, 1, 2, 4] where k * .pi * scale >= 44 { return k * .pi }
        return 8 * .pi
    }

    /// 第 i 个刻度的写法（LaTeX）：\frac{\pi}{2}、\pi、\frac{3\pi}{2}、2\pi、-\pi……
    static func piLabel(_ i: Int, step: Double) -> String {
        // 以 π/2 为单位
        let halves = Int((Double(i) * step / (.pi / 2)).rounded())
        let sign = halves < 0 ? "-" : "", n = abs(halves)
        if n % 2 == 0 {
            let m = n / 2
            return sign + (m == 1 ? "\\pi" : "\(m)\\pi")
        }
        return sign + (n == 1 ? "\\frac{\\pi}{2}" : "\\frac{\(n)\\pi}{2}")
    }

    static func step(_ spec: AxesSpec, scale: Double) -> Double {
        let auto = niceStep(45 / scale)
        if spec.tickStep > 0 && spec.tickStep * scale >= 12 { return spec.tickStep }
        return auto
    }

    /// 横轴的刻度间距（按 π 标刻度时是 π/2、π……）
    static func xStep(_ spec: AxesSpec, scale: Double) -> Double {
        spec.xPiTicks && !spec.polar ? piStep(scale: scale) : step(spec, scale: scale)
    }

    /// 纵轴的刻度间距：没单独设就和横轴一样
    static func yStep(_ spec: AxesSpec, scale: Double) -> Double {
        if spec.yTickStep > 0 && spec.yTickStep * scale >= 12 && !spec.polar { return spec.yTickStep }
        return spec.yTickStep > 0 && !spec.polar ? niceStep(45 / scale) : step(spec, scale: scale)
    }

    static func niceStep(_ raw: Double) -> Double {
        guard raw > 0, raw.isFinite else { return 1 }
        let base = pow(10, floor(log10(raw)))
        for m in [1.0, 2.0, 5.0, 10.0] where m * base >= raw { return m * base }
        return 10 * base
    }

    static func format(_ v: Double) -> String {
        if abs(v - v.rounded()) < 1e-9 { return String(Int(v.rounded())) }
        var s = String(format: "%.4f", v)
        while s.hasSuffix("0") { s.removeLast() }
        if s.hasSuffix(".") { s.removeLast() }
        return s
    }
}

extension Vec2 {
    var cg: CGPoint { CGPoint(x: x, y: y) }
}
