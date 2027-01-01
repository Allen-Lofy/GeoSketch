@_exported import Combine

@MainActor public struct Binding<Value> {
    private let get: () -> Value, set: (Value) -> Void
    public init(get: @escaping () -> Value, set: @escaping (Value) -> Void) { self.get = get; self.set = set }
    public var wrappedValue: Value { get { get() } nonmutating set { set(newValue) } }
}

// MARK: 工具图标：画成 SVG

public struct Angle { let deg: Double; public static func degrees(_ d: Double) -> Angle { Angle(deg: d) } }
public struct Color { let css: String
    public static let blue = Color(css: "var(--tip-point)")
    public static let primary = Color(css: "currentColor"), red = Color(css: "#d93832")
    var alpha = 1.0
    public func opacity(_ a: Double) -> Color { Color(css: css, alpha: a) } }
public struct Path {
    var d = ""
    public init() {}
    public init(ellipseIn r: CGRect) {
        let a = r.width / 2, b = r.height / 2
        d = "M\(n(r.minX)) \(n(r.midY))a\(n(a)) \(n(b)) 0 1 0 \(n(2 * a)) 0a\(n(a)) \(n(b)) 0 1 0 \(n(-2 * a)) 0z"
    }
    public mutating func move(to p: CGPoint) { d += "M\(n(p.x)) \(n(p.y))" }
    public mutating func addLine(to p: CGPoint) { d += "L\(n(p.x)) \(n(p.y))" }
    public mutating func addLines(_ ps: [CGPoint]) { for (i, p) in ps.enumerated() { if i == 0 { move(to: p) } else { addLine(to: p) } } }
    public mutating func addCurve(to p: CGPoint, control1 a: CGPoint, control2 b: CGPoint) { d += "C\(n(a.x)) \(n(a.y)) \(n(b.x)) \(n(b.y)) \(n(p.x)) \(n(p.y))" }
    public mutating func addQuadCurve(to p: CGPoint, control a: CGPoint) { d += "Q\(n(a.x)) \(n(a.y)) \(n(p.x)) \(n(p.y))" }
    public mutating func addArc(center c: CGPoint, radius r: Double, startAngle s: Angle, endAngle e: Angle, clockwise: Bool) {
        func at(_ a: Double) -> CGPoint { CGPoint(x: c.x + r * cos(a * .pi / 180), y: c.y + r * sin(a * .pi / 180)) }
        var sweep = (clockwise ? s.deg - e.deg : e.deg - s.deg).truncatingRemainder(dividingBy: 360)
        if sweep < 0 { sweep += 360 }
        let a = at(s.deg), b = at(e.deg)
        d += "M\(n(a.x)) \(n(a.y))A\(n(r)) \(n(r)) 0 \(sweep > 180 ? 1 : 0) \(clockwise ? 0 : 1) \(n(b.x)) \(n(b.y))"
    }
    public mutating func closeSubpath() { d += "z" }
}
private func n(_ v: Double) -> String { let r = (v * 100).rounded() / 100; return r == r.rounded() ? "\(Int(r))" : "\(r)" }
public struct StrokeStyle {
    public enum Cap { case butt, round }
    public enum Join { case miter, round }
    let w: Double, cap: Cap, join: Join, dash: [Double]
    public init(lineWidth: Double, lineCap: Cap = .butt, lineJoin: Join = .miter, dash: [Double] = []) { w = lineWidth; cap = lineCap; join = lineJoin; self.dash = dash }
}
public struct Text {
    let s: String
    var size = 10.0
    public init(_ s: String) { self.s = s }
    public struct Font { let size: Double
        public enum Weight { case regular, medium, semibold }
        public enum Design { case serif, monospaced }
        public static func system(size: Double, weight: Weight = .regular, design: Design = .serif) -> Font { Font(size: size) } }
    public func font(_ f: Font) -> Text { var t = self; t.size = f.size; return t }
    public func italic() -> Text { self }
}
public struct GraphicsContext {
    public enum Shading { case foreground, color(Color) }
    public var svg = ""
    public init() {}
    private func paint(_ s: Shading, _ kind: String) -> String {
        guard case .color(let c) = s else { return "\(kind)=\"currentColor\"" }
        return "\(kind)=\"\(c.css)\"" + (c.alpha < 1 ? " \(kind)-opacity=\"\(c.alpha)\"" : "")
    }
    public mutating func stroke(_ p: Path, with s: Shading, lineWidth w: Double) { stroke(p, with: s, style: StrokeStyle(lineWidth: w)) }
    public mutating func stroke(_ p: Path, with s: Shading, style t: StrokeStyle) {
        svg += "<path d=\"\(p.d)\" fill=\"none\" \(paint(s, "stroke")) stroke-width=\"\(t.w)\""
            + (t.cap == .round ? " stroke-linecap=\"round\"" : "") + (t.join == .round ? " stroke-linejoin=\"round\"" : "")
            + (t.dash.isEmpty ? "" : " stroke-dasharray=\"\(t.dash.map { "\($0)" }.joined(separator: " "))\"") + "/>"
    }
    public mutating func fill(_ p: Path, with s: Shading) { svg += "<path d=\"\(p.d)\" \(paint(s, "fill"))/>" }
    public mutating func draw(_ t: Text, at p: CGPoint) {
        svg += "<text x=\"\(n(p.x))\" y=\"\(n(p.y + t.size * 0.34))\" font-size=\"\(t.size)\" font-family=\"Georgia,serif\" font-style=\"italic\" text-anchor=\"middle\" fill=\"currentColor\">\(t.s)</text>"
    }
}
