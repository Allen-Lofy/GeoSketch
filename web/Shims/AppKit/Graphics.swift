// 画图指令录制成一串数字，由网页在 Canvas 上回放（坐标 y 向上，和 Mac 一样）
@_exported import Foundation

public struct CGColor: Equatable, Sendable {
    public let r, g, b, a: Double
    public init(srgbRed r: Double, green g: Double, blue b: Double, alpha a: Double) { self.r = r; self.g = g; self.b = b; self.a = a }
    public static let white = CGColor(srgbRed: 1, green: 1, blue: 1, alpha: 1), black = CGColor(srgbRed: 0, green: 0, blue: 0, alpha: 1)
}
/// 图片由网页解码，保留原始文件供 SVG 和 EMF 嵌入；识图用的自己带着像素，画到的时候才交出去
public final class CGImage {
    public let width, height: Int
    /// 一行一行从上到下，RGBA
    public let pixels: [UInt8]
    public let source: Data?
    private var known: Int?
    public init(id: Int, width: Int, height: Int, source: Data? = nil) { self.source = source; known = id; pixels = []; self.width = width; self.height = height }
    public init(pixels: [UInt8], width: Int, height: Int) { source = nil; self.pixels = pixels; self.width = width; self.height = height }
    public var id: Int { if let known { return known }; let i = Self.keep(self); known = i; return i }
    nonisolated(unsafe) public static var keep: (CGImage) -> Int = { _ in -1 }, forget: (Int) -> Void = { _ in }
    deinit { if !pixels.isEmpty, let known { Self.forget(known) } }
    /// r 以左上角为原点
    public func cropping(to r: CGRect) -> CGImage? {
        let r = r.integral.intersection(CGRect(x: 0, y: 0, width: Double(width), height: Double(height)))
        guard !r.isNull, r.width >= 1, r.height >= 1, !pixels.isEmpty else { return nil }
        let x = Int(r.minX), w = Int(r.width), h = Int(r.height)
        var out: [UInt8] = []
        out.reserveCapacity(w * h * 4)
        for y in Int(r.minY)..<Int(r.minY) + h { out += pixels[(y * width + x) * 4..<(y * width + x + w) * 4] }
        return CGImage(pixels: out, width: w, height: h)
    }
}

public enum CGLineCap: Int, Sendable { case butt, round, square }
public enum CGLineJoin: Int, Sendable { case miter, round, bevel }
public enum CGPathFillRule: Int, Sendable { case winding, evenOdd }
public enum CGInterpolationQuality: Sendable { case high, none, low }
public enum CGPathDrawingMode: Sendable { case fill, stroke, fillStroke, eoFill }

enum Op {
    static let save = 0.0, restore = 1.0, move = 2.0, line = 3.0, close = 4.0, arc = 5.0, rect = 6.0, ellipse = 7.0, begin = 8.0, fill = 9.0, stroke = 10.0,
               clip = 11.0, fillColor = 12.0, strokeColor = 13.0, width = 14.0, dash = 15.0, cap = 16.0, join = 17.0, alpha = 18.0, translate = 19.0,
               scale = 20.0, math = 21.0, text = 22.0, image = 23.0, beginLayer = 24.0, endLayer = 25.0, arcT = 26.0, round = 27.0, concat = 28.0, quad = 29.0
}

public class CGPath {
    public internal(set) var ops: [Double] = []
    var box = CGRect.null
    public init() {}
    public init(roundedRect r: CGRect, cornerWidth w: Double, cornerHeight: Double, transform: UnsafePointer<CGAffineTransform>?) {
        ops = [Op.round, r.minX, r.minY, r.width, r.height, min(w, r.width / 2, r.height / 2)]; box = r
    }
    public init(ellipseIn r: CGRect, transform: UnsafePointer<CGAffineTransform>?) { ops = [Op.ellipse, r.minX, r.minY, r.width, r.height]; box = r }
    public init(rect r: CGRect, transform: UnsafePointer<CGAffineTransform>?) { ops = [Op.rect, r.minX, r.minY, r.width, r.height]; box = r }
    public var isEmpty: Bool { ops.isEmpty }
    public var boundingBox: CGRect { box }
    public var boundingBoxOfPath: CGRect { box }
}
public final class CGMutablePath: CGPath {
    /// 直接给指令（PDF 用）
    public convenience init(raw: [Double]) { self.init(); ops = raw }
    private func grow(_ p: CGPoint) { box = box.union(CGRect(x: p.x, y: p.y, width: 0, height: 0)) }
    public func move(to p: CGPoint) { ops += [Op.move, p.x, p.y]; grow(p) }
    public func addLine(to p: CGPoint) { ops += [Op.line, p.x, p.y]; grow(p) }
    public func addQuadCurve(to p: CGPoint, control c: CGPoint) { ops += [Op.quad, c.x, c.y, p.x, p.y]; grow(c); grow(p) }
    public func addLines(between ps: [CGPoint]) { for (i, p) in ps.enumerated() { if i == 0 { move(to: p) } else { addLine(to: p) } } }
    public func closeSubpath() { ops.append(Op.close) }
    public func addRect(_ r: CGRect) { ops += [Op.rect, r.minX, r.minY, r.width, r.height]; box = box.union(r) }
    public func addEllipse(in r: CGRect) { ops += [Op.ellipse, r.minX, r.minY, r.width, r.height]; box = box.union(r) }
    public func addEllipse(in r: CGRect, transform t: CGAffineTransform) {
        let c = CGPoint(x: r.midX, y: r.midY)
        let k = CGAffineTransform(a: r.width / 2, b: 0, c: 0, d: r.height / 2, tx: c.x, ty: c.y).concatenating(t)
        move(to: CGPoint(x: 1, y: 0).applying(k))
        addArc(center: .zero, radius: 1, startAngle: 0, endAngle: 2 * .pi, clockwise: false, transform: k)
        closeSubpath()
    }
    public func addPath(_ p: CGPath) { ops += p.ops; box = box.union(p.box) }
    public func addArc(center c: CGPoint, radius r: Double, startAngle s: Double, endAngle e: Double, clockwise: Bool, transform t: CGAffineTransform = .identity) {
        if t == .identity { ops += [Op.arc, c.x, c.y, r, s, e, clockwise ? 1 : 0] }
        else { ops += [Op.arcT, t.a, t.b, t.c, t.d, t.tx, t.ty, c.x, c.y, r, s, e, clockwise ? 1 : 0] }
        for i in 0...8 { let a = s + (e - s) * Double(i) / 8; grow(CGPoint(x: c.x + r * cos(a), y: c.y + r * sin(a)).applying(t)) }
    }
}

public final class CGContext {
    public var ops: [Double] = []
    /// 指令里用到的文字（按出现顺序）
    public var strings: [String] = []
    /// 指令里用到的图片：画完之前不能丢
    public private(set) var images: [Int: CGImage] = [:]
    public var interpolationQuality = CGInterpolationQuality.high
    /// 画成位图时的大小（像素）
    public let width, height: Int
    public init(width: Int = 0, height: Int = 0) { self.width = width; self.height = height }
    public func saveGState() { ops.append(Op.save) }
    public func restoreGState() { ops.append(Op.restore) }
    public func setFillColor(_ c: CGColor) { ops += [Op.fillColor, c.r, c.g, c.b, c.a] }
    public func setStrokeColor(_ c: CGColor) { ops += [Op.strokeColor, c.r, c.g, c.b, c.a] }
    public func setLineWidth(_ w: Double) { ops += [Op.width, w] }
    public func setLineDash(phase: Double, lengths: [Double]) { ops += [Op.dash, phase, Double(lengths.count)] + lengths }
    public func setLineCap(_ c: CGLineCap) { ops += [Op.cap, Double(c.rawValue)] }
    public func setLineJoin(_ j: CGLineJoin) { ops += [Op.join, Double(j.rawValue)] }
    public func setAlpha(_ a: Double) { ops += [Op.alpha, a] }
    public func translateBy(x: Double, y: Double) { ops += [Op.translate, x, y] }
    public func scaleBy(x: Double, y: Double) { ops += [Op.scale, x, y] }
    public func concatenate(_ t: CGAffineTransform) { ops += [Op.concat, t.a, t.b, t.c, t.d, t.tx, t.ty] }
    public func beginPath() { ops.append(Op.begin) }
    public func move(to p: CGPoint) { ops += [Op.move, p.x, p.y] }
    public func addLine(to p: CGPoint) { ops += [Op.line, p.x, p.y] }
    public func addLines(between ps: [CGPoint]) { for (i, p) in ps.enumerated() { if i == 0 { move(to: p) } else { addLine(to: p) } } }
    public func addRect(_ r: CGRect) { ops += [Op.rect, r.minX, r.minY, r.width, r.height] }
    public func addEllipse(in r: CGRect) { ops += [Op.ellipse, r.minX, r.minY, r.width, r.height] }
    public func addPath(_ p: CGPath) { ops += p.ops }
    public func addArc(center c: CGPoint, radius r: Double, startAngle s: Double, endAngle e: Double, clockwise: Bool) { ops += [Op.arc, c.x, c.y, r, s, e, clockwise ? 1 : 0] }
    public func closePath() { ops.append(Op.close) }
    public func fillPath(using r: CGPathFillRule = .winding) { ops += [Op.fill, Double(r.rawValue)] }
    public func strokePath() { ops.append(Op.stroke) }
    public func clip(using r: CGPathFillRule = .winding) { ops += [Op.clip, Double(r.rawValue)] }
    public func clip(to r: CGRect) { addRect(r); clip() }
    public func drawPath(using m: CGPathDrawingMode) {
        switch m {
        case .fill: fillPath()
        case .eoFill: fillPath(using: .evenOdd)
        case .stroke: strokePath()
        case .fillStroke: ops += [Op.fill, 2]; strokePath()   // 2：填完保留路径
        }
    }
    public func fill(_ r: CGRect) { beginPath(); addRect(r); fillPath() }
    public func stroke(_ r: CGRect) { beginPath(); addRect(r); strokePath() }
    public func stroke(_ r: CGRect, width: Double) { setLineWidth(width); stroke(r) }
    public func fillEllipse(in r: CGRect) { beginPath(); addEllipse(in: r); fillPath() }
    public func strokeEllipse(in r: CGRect) { beginPath(); addEllipse(in: r); strokePath() }
    public func draw(_ i: CGImage, in r: CGRect) { images[i.id] = i; ops += [Op.image, Double(i.id), r.minX, r.minY, r.width, r.height] }
    public func beginTransparencyLayer(auxiliaryInfo: [String: Any]?) { ops.append(Op.beginLayer) }
    public func endTransparencyLayer() { ops.append(Op.endLayer) }
    /// 公式：基线左端在 p；id 由网页排版时给出
    public func math(_ id: Int, size: Double, bold: Double = 0, color c: CGColor, at p: CGPoint) { ops += [Op.math, Double(id), p.x, p.y, size, c.r, c.g, c.b, c.a, bold] }
    /// 普通文字：基线左端在 p；style 0 正文字体，1 界面字体，2 界面中粗
    public func text(_ s: String, size: Double, style: Int, bold: Double = 0, color c: CGColor, at p: CGPoint) {
        ops += [Op.text, Double(strings.count), p.x, p.y, size, Double(style), c.r, c.g, c.b, c.a, bold]
        strings.append(s)
    }
    nonisolated(unsafe) public static var current: CGContext?
}

// MARK: 文字测量（网页提供）

/// 宽、基线以上、基线以下
public struct TextMetrics { public var width, above, below: Double; public init(_ w: Double, _ a: Double, _ b: Double) { width = w; above = a; below = b } }
public enum WebText {
    /// 普通文字；style 同 CGContext.text
    nonisolated(unsafe) public static var measure: (String, Double, Int) -> TextMetrics = { s, z, _ in TextMetrics(Double(s.count) * z * 0.6, z * 0.8, z * 0.2) }
    /// 公式：编号（出错为 nil 和错误文字）、以 em 为单位的尺寸
    nonisolated(unsafe) public static var math: (String, Bool) -> (id: Int, m: TextMetrics, error: String?) = { _, _ in (0, TextMetrics(0, 0, 0), nil) }
}

// MARK: AppKit 里共用代码碰到的几样

public struct NSColor: Equatable, Sendable {
    public var redComponent, greenComponent, blueComponent, alphaComponent: Double
    public init(srgbRed r: Double, green g: Double, blue b: Double, alpha a: Double) { redComponent = r; greenComponent = g; blueComponent = b; alphaComponent = a }
    public static let white = NSColor(srgbRed: 1, green: 1, blue: 1, alpha: 1), black = NSColor(srgbRed: 0, green: 0, blue: 0, alpha: 1)
    public enum Space { case sRGB }
    public func usingColorSpace(_ s: Space) -> NSColor? { self }
    public var cgColor: CGColor { CGColor(srgbRed: redComponent, green: greenComponent, blue: blueComponent, alpha: alphaComponent) }
}
public struct NSFont: Sendable {
    public enum Weight: Sendable { case regular, medium, semibold, bold }
    public let size: Double, weight: Weight
    public static func systemFont(ofSize s: Double, weight: Weight = .regular) -> NSFont { NSFont(size: s, weight: weight) }
}
public struct NSAttributedString {
    public enum Key: Hashable { case font, foregroundColor }
    let string: String, font: NSFont, color: NSColor
    public init(string s: String, attributes a: [Key: Any]) {
        string = s; font = a[.font] as? NSFont ?? .systemFont(ofSize: 12); color = a[.foregroundColor] as? NSColor ?? .black
    }
    private var style: Int { font.weight == .regular ? 1 : 2 }
    private var metrics: TextMetrics { WebText.measure(string, font.size, style) }
    public func size() -> CGSize { let m = metrics; return CGSize(width: m.width, height: m.above + m.below) }
    /// 画进正在录制的画布；p 为左下角
    public func draw(at p: CGPoint) { CGContext.current?.text(string, size: font.size, style: style, color: color.cgColor, at: CGPoint(x: p.x, y: p.y + metrics.below)) }
}
public enum NSSound { public static func beep() {} }
public final class NSHapticFeedbackManager {
    public enum Pattern { case alignment }
    public enum Time { case now }
    public static let defaultPerformer = NSHapticFeedbackManager()
    public func perform(_ p: Pattern, performanceTime: Time) {}
}
public enum NSEvent {
    public struct ModifierFlags: OptionSet, Hashable, Sendable {
        public let rawValue: UInt
        public init(rawValue: UInt) { self.rawValue = rawValue }
        public static let shift = ModifierFlags(rawValue: 1 << 17), control = ModifierFlags(rawValue: 1 << 18), option = ModifierFlags(rawValue: 1 << 19), command = ModifierFlags(rawValue: 1 << 20)
    }
}

/// 剪贴板：网页在粘贴事件里把内容放进来，拷贝后再取走
public final class NSPasteboard {
    public struct PasteboardType: Hashable, Sendable, RawRepresentable {
        public var rawValue: String
        public init(_ s: String) { rawValue = s }
        public init(rawValue: String) { self.rawValue = rawValue }
        public static let png = PasteboardType("public.png"), tiff = PasteboardType("public.tiff"), fileURL = PasteboardType("public.file-url"), string = PasteboardType("public.utf8-plain-text")
    }
    nonisolated(unsafe) public static let general = NSPasteboard()
    public var items: [PasteboardType: Data] = [:]
    public init() {}
    public func clearContents() { items = [:] }
    @discardableResult public func setString(_ s: String, forType t: PasteboardType) -> Bool { items[t] = Data(s.utf8); return true }
    @discardableResult public func setData(_ d: Data?, forType t: PasteboardType) -> Bool { items[t] = d; return true }
    public func data(forType t: PasteboardType) -> Data? { items[t] }
    public func string(forType t: PasteboardType) -> String? { items[t].map { String(decoding: $0, as: UTF8.self) } }
    public func availableType(from ts: [PasteboardType]) -> PasteboardType? { ts.first { items[$0] != nil } }
    public enum ReadingOption: Hashable { case urlReadingFileURLsOnly }
    public func readObjects(forClasses: [Any], options: [ReadingOption: Any]?) -> [Any]? { [] }
}
public final class NSURL { }
public final class NSOpenPanel {
    public enum Response { case OK, cancel }
    public var allowedContentTypes: [Any] = [], message = "", url: URL?
    public init() {}
    public func runModal() -> Response { .cancel }
}
