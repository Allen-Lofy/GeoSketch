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
    /// 一根轴实际的刻度：间距、每个数字的写法和字号
    struct Labels {
        /// 一格多长（数学单位）
        let step: Double
        private let exact: AxisStep?
        /// 一格是设定间距的几倍（设得太密时画疏一些）
        private let times: Int
        private let places: Int
        /// 字的大小（倍数）
        var textScale = 1.0

        /// 没设就自动；设得太密时画疏一些：有精确写法的取它的整数倍，小数的用自动
        init(_ v: Double, _ exact: AxisStep?, scale: Double) {
            var (step, base, k) = (v, exact, 1)
            if v <= 0 || (v * scale < 12 && exact == nil) { (step, base) = (AxesLayout.niceStep(45 / scale), nil) }
            else if v * scale < 12, let q = exact?.q {
                if let n = AxisStep.skips(q).first(where: { v * Double($0) * scale >= 30 }) { (step, k) = (v * Double(n), n) }
                else { (step, base) = (AxesLayout.niceStep(45 / scale), nil) }
            }
            (self.step, self.exact, times) = (step, base, k)
            places = AxisStep.places(step)
        }

        private func gcd(_ a: Int, _ b: Int) -> Int { b == 0 ? a : gcd(b, a % b) }
        /// 分数会缩小一号，字号放大一点
        var size: Double { (exact.map { $0.latex(times)?.contains("\\frac") == true ? 15 : 13 } ?? 12) * textScale }
        func text(_ i: Int) -> String { exact?.latex(i * times) ?? AxesLayoutFormat.format(Double(i) * step, decimals: places) }
        /// 整格是小数时才画五等分的细网格
        var subdivides: Bool { exact == nil }

        /// 每隔几个写一个数字才不会挤在一起。extent 为一个数字沿轴占的长度，spacing 为一格的长度（像素）
        func skip(_ indices: [Int], spacing: Double, gap: Double, extent: (String) -> Double) -> Int {
            let q = exact.map { $0.q / gcd($0.q, times) } ?? 1, all = AxisStep.skips(q)
            for k in all {
                let room = spacing * Double(k) - gap
                // 连最窄的字都放不下时不用一个个量
                if room < 5 { continue }
                if indices.allSatisfy({ $0 == 0 || $0 % k != 0 || extent(text($0)) <= room }) { return k }
            }
            return all.last ?? 1
        }
    }

    /// 横轴（极坐标为半径）的刻度
    static func x(_ spec: AxesSpec, scale: Double) -> Labels { sized(Labels(spec.tickStep, spec.xExact, scale: scale), spec) }
    /// 纵轴的刻度，和横轴互不相干
    static func y(_ spec: AxesSpec, scale: Double) -> Labels { sized(Labels(spec.polar ? spec.tickStep : spec.yTickStep, spec.yExact, scale: scale), spec) }
    private static func sized(_ l: Labels, _ spec: AxesSpec) -> Labels { var l = l; l.textScale = spec.textScale; return l }
    static func xStep(_ spec: AxesSpec, scale: Double) -> Double { x(spec, scale: scale).step }
    static func yStep(_ spec: AxesSpec, scale: Double) -> Double { y(spec, scale: scale).step }

    static func niceStep(_ raw: Double) -> Double {
        guard raw > 0, raw.isFinite else { return 1 }
        let base = pow(10, floor(log10(raw)))
        for m in [1.0, 2.0, 5.0, 10.0] where m * base >= raw { return m * base }
        return 10 * base
    }
}

extension Vec2 {
    var cg: CGPoint { CGPoint(x: x, y: y) }
}
