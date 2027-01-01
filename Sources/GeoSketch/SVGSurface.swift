import AppKit

/// 把画板“画”成 SVG：画板的绘制代码照常调用，这里把每一笔记成 SVG 元素。
///
/// 为了在 Illustrator、Affinity、Inkscape 里好改：
/// - 每个对象一组，组名就是对象名（A、AB、c……），标注另成一组“A 标注”；
/// - 线保持是描边（stroke），粗细、虚线（stroke-dasharray）、端点都照原样；
/// - 公式是轮廓路径，到哪里都一样；中文保持是文字，可以直接改；
/// - 坐标单位是 pt（和 PDF 一样大），y 轴向下。
final class SVGSurface: DrawingSurface {
    enum PathSegment {
        case move(CGPoint), line(CGPoint), quad(CGPoint, CGPoint), curve(CGPoint, CGPoint, CGPoint), close
    }

    private struct State {
        var ctm: CGAffineTransform
        var fill = CGColor(srgbRed: 0, green: 0, blue: 0, alpha: 1)
        var stroke = CGColor(srgbRed: 0, green: 0, blue: 0, alpha: 1)
        var lineWidth: CGFloat = 1
        var dash: (phase: CGFloat, lengths: [CGFloat]) = (0, [])
        var cap = CGLineCap.butt
        var join = CGLineJoin.miter
        var alpha: CGFloat = 1
        var clip: String?
    }

    private final class Group {
        let id: String?
        var body: [String] = []
        init(id: String?) { self.id = id }
    }

    private var state: State
    private var saved: [State] = []
    private var path = ""
    private var pathStart: CGPoint?
    /// 当前路径的结构（SVG 坐标），用来认出直线、多边形、圆这些基本形状
    private enum Seg { case m(CGPoint), l(CGPoint), c(CGPoint, CGPoint, CGPoint), q(CGPoint, CGPoint), z }
    private var segs: [Seg] = []
    /// 刚填充过、还没写出去的基本形状：紧接着描边同一个形状时合成一个元素（点、多边形）
    private var pending: (tag: String, geometry: [String], attrs: [String], clip: String?)?
    private var groups: [Group] = [Group(id: nil)]
    private var defs: [String] = []
    private var usedIDs: Set<String> = []
    private var clipCount = 0
    let size: CGSize
    var interpolationQuality = CGInterpolationQuality.high

    /// size：画面大小（pt）。画的时候坐标和 PDF 一样（y 向上），这里翻成 SVG 的 y 向下
    init(size: CGSize) {
        self.size = size
        state = State(ctm: CGAffineTransform(a: 1, b: 0, c: 0, d: -1, tx: 0, ty: size.height))
    }

    // MARK: 状态

    func saveGState() { saved.append(state) }
    func restoreGState() { if let s = saved.popLast() { state = s } }
    func setFillColor(_ c: CGColor) { state.fill = c }
    func setStrokeColor(_ c: CGColor) { state.stroke = c }
    func setLineWidth(_ w: CGFloat) { state.lineWidth = w }
    func setLineDash(phase: CGFloat, lengths: [CGFloat]) { state.dash = (phase, lengths) }
    func setLineCap(_ c: CGLineCap) { state.cap = c }
    func setLineJoin(_ j: CGLineJoin) { state.join = j }
    func setAlpha(_ a: CGFloat) { state.alpha = a }
    func translateBy(x: CGFloat, y: CGFloat) { state.ctm = CGAffineTransform(translationX: x, y: y).concatenating(state.ctm) }
    func scaleBy(x: CGFloat, y: CGFloat) { state.ctm = CGAffineTransform(scaleX: x, y: y).concatenating(state.ctm) }
    func concatenate(_ t: CGAffineTransform) { state.ctm = t.concatenating(state.ctm) }

    // MARK: 路径（加进来时就换算成 SVG 坐标）

    private func pt(_ p: CGPoint) -> CGPoint { p.applying(state.ctm) }
    private func append(_ cmd: String, _ ps: [CGPoint]) {
        path += cmd + ps.map { "\(Self.f($0.x)) \(Self.f($0.y))" }.joined(separator: " ")
    }

    func beginPath() { path = ""; pathStart = nil; segs = [] }
    func move(to p: CGPoint) { append("M", [pt(p)]); pathStart = p; segs.append(.m(pt(p))) }
    func addLine(to p: CGPoint) {
        if pathStart == nil { move(to: p); return }
        append("L", [pt(p)])
        segs.append(.l(pt(p)))
    }
    func addLines(between ps: [CGPoint]) {
        for (i, p) in ps.enumerated() { if i == 0 { move(to: p) } else { addLine(to: p) } }
    }
    func closePath() { path += "Z"; segs.append(.z) }
    func addRect(_ r: CGRect) {
        move(to: CGPoint(x: r.minX, y: r.minY))
        addLine(to: CGPoint(x: r.maxX, y: r.minY))
        addLine(to: CGPoint(x: r.maxX, y: r.maxY))
        addLine(to: CGPoint(x: r.minX, y: r.maxY))
        closePath()
    }
    func addEllipse(in r: CGRect) {
        // 四段三次贝塞尔
        let k: CGFloat = 0.5522847498, cx = r.midX, cy = r.midY, a = r.width / 2, b = r.height / 2
        move(to: CGPoint(x: cx + a, y: cy))
        addCurve(CGPoint(x: cx + a, y: cy + k * b), CGPoint(x: cx + k * a, y: cy + b), CGPoint(x: cx, y: cy + b))
        addCurve(CGPoint(x: cx - k * a, y: cy + b), CGPoint(x: cx - a, y: cy + k * b), CGPoint(x: cx - a, y: cy))
        addCurve(CGPoint(x: cx - a, y: cy - k * b), CGPoint(x: cx - k * a, y: cy - b), CGPoint(x: cx, y: cy - b))
        addCurve(CGPoint(x: cx + k * a, y: cy - b), CGPoint(x: cx + a, y: cy - k * b), CGPoint(x: cx + a, y: cy))
        closePath()
    }
    private func addCurve(_ c1: CGPoint, _ c2: CGPoint, _ p: CGPoint) {
        append("C", [pt(c1), pt(c2), pt(p)]); pathStart = pathStart ?? p
        segs.append(.c(pt(c1), pt(c2), pt(p)))
    }
    func addPath(_ p: CGPath) {
        for s in Self.segments(of: p) {
            switch s {
            case .move(let a): move(to: a)
            case .line(let a): addLine(to: a)
            case .quad(let c, let a): append("Q", [pt(c), pt(a)]); segs.append(.q(pt(c), pt(a)))
            case .curve(let c1, let c2, let a): addCurve(c1, c2, a)
            case .close: closePath()
            }
        }
    }
    func addArc(center c: CGPoint, radius r: CGFloat, startAngle s: CGFloat, endAngle e: CGFloat, clockwise: Bool) {
        // 和 Core Graphics 一样：y 向上时 clockwise=false 是逆时针
        var sweep = e - s
        if clockwise { while sweep > 0 { sweep -= 2 * .pi } } else { while sweep < 0 { sweep += 2 * .pi } }
        let n = max(1, Int(ceil(abs(sweep) / (.pi / 2) - 1e-9)))
        let step = sweep / CGFloat(n), k = 4 / 3 * tan(step / 4)
        func at(_ a: CGFloat) -> CGPoint { CGPoint(x: c.x + r * cos(a), y: c.y + r * sin(a)) }
        let first = at(s)
        if pathStart == nil { move(to: first) } else { addLine(to: first) }
        for i in 0..<n {
            let a0 = s + step * CGFloat(i), a1 = a0 + step
            let p0 = at(a0), p1 = at(a1)
            addCurve(CGPoint(x: p0.x - k * r * sin(a0), y: p0.y + k * r * cos(a0)),
                     CGPoint(x: p1.x + k * r * sin(a1), y: p1.y - k * r * cos(a1)), p1)
        }
    }

    // MARK: 画

    private static func boldPen(_ w: CGFloat) -> [String] { ["stroke-width=\"\(f(w))\"", "stroke-linejoin=\"round\""] }
    /// 填充，同色描一圈边（公式的字描粗）
    func fillPath(bold w: CGFloat, color: CGColor) {
        guard !path.isEmpty else { return }
        emit("path", ["d=\"\(path)\""] + paint("fill", color) + (w > 0 ? paint("stroke", color) + Self.boldPen(w * scale) : []))
        beginPath()
    }

    func fillPath(using rule: CGPathFillRule) {
        guard !path.isEmpty else { return }
        if let (tag, geo) = primitive() {
            if tag != "line" && tag != "polyline" {
                flush()
                pending = (tag, geo, paint("fill", state.fill), state.clip)
            }
        } else {
            var a = ["d=\"\(path)\""] + paint("fill", state.fill)
            if rule == .evenOdd { a.append("fill-rule=\"evenodd\"") }
            emit("path", a)
        }
        beginPath()
    }

    func strokePath() {
        guard !path.isEmpty else { return }
        if let (tag, geo) = primitive() {
            // 刚填充过同一个形状：合成一个既有填充又有描边的元素
            if let p = pending, p.tag == tag, p.geometry == geo, p.clip == state.clip {
                pending = nil
                write(tag, geo + p.attrs + strokeAttributes())
            } else {
                emit(tag, geo + ["fill=\"none\""] + strokeAttributes())
            }
        } else {
            emit("path", ["d=\"\(path)\"", "fill=\"none\""] + strokeAttributes())
        }
        beginPath()
    }

    /// 当前路径如果是直线、折线、多边形、矩形、圆、椭圆，给出 SVG 标签和几何属性
    private func primitive() -> (String, [String])? {
        guard case .m(let start)? = segs.first, !segs.dropFirst().contains(where: { if case .m = $0 { return true }; return false }) else { return nil }
        let body = segs.dropFirst()
        let closed: Bool = { if case .z? = body.last { return true }; return false }()
        let core = closed ? Array(body.dropLast()) : Array(body)
        func p(_ v: CGPoint) -> String { "\(Self.f(v.x)),\(Self.f(v.y))" }
        // 只有直线
        var pts = [start]
        for s in core { if case .l(let v) = s { pts.append(v) } else { pts = []; break } }
        if pts.count >= 2 {
            if closed, pts.count >= 2, pts.last.map({ $0.distance(to: start) < 0.01 }) == true { pts.removeLast() }
            if !closed {
                if pts.count == 2 {
                    return ("line", ["x1=\"\(Self.f(pts[0].x))\"", "y1=\"\(Self.f(pts[0].y))\"", "x2=\"\(Self.f(pts[1].x))\"", "y2=\"\(Self.f(pts[1].y))\""])
                }
                return ("polyline", ["points=\"\(pts.map(p).joined(separator: " "))\""])
            }
            guard pts.count >= 3 else { return nil }
            if pts.count == 4 {
                let xs = Set(pts.map { Self.f($0.x) }), ys = Set(pts.map { Self.f($0.y) })
                if xs.count == 2, ys.count == 2 {
                    let r = pts.reduce(CGRect.null) { $0.union(CGRect(origin: $1, size: .zero)) }
                    return ("rect", ["x=\"\(Self.f(r.minX))\"", "y=\"\(Self.f(r.minY))\"", "width=\"\(Self.f(r.width))\"", "height=\"\(Self.f(r.height))\""])
                }
            }
            return ("polygon", ["points=\"\(pts.map(p).joined(separator: " "))\""])
        }
        // 四段三次贝塞尔拼成的正放的椭圆（Core Graphics 和这里画椭圆都是这样）
        var curves: [(CGPoint, CGPoint, CGPoint)] = []
        for s in core { if case .c(let a, let b, let e) = s { curves.append((a, b, e)) } else { return nil } }
        guard curves.count == 4 else { return nil }
        let ends = [start] + curves.map(\.2)
        guard ends[4].distance(to: start) < 0.05 else { return nil }
        let c = CGPoint(x: (ends[0].x + ends[2].x) / 2, y: (ends[0].y + ends[2].y) / 2)
        let c2 = CGPoint(x: (ends[1].x + ends[3].x) / 2, y: (ends[1].y + ends[3].y) / 2)
        guard c.distance(to: c2) < 0.05 else { return nil }
        let v0 = CGPoint(x: ends[0].x - c.x, y: ends[0].y - c.y), v1 = CGPoint(x: ends[1].x - c.x, y: ends[1].y - c.y)
        // 两条半轴都要和坐标轴平行
        let aligned0 = abs(v0.y) < 0.05 || abs(v0.x) < 0.05, aligned1 = abs(v1.y) < 0.05 || abs(v1.x) < 0.05
        guard aligned0, aligned1 else { return nil }
        let rx = max(abs(v0.x), abs(v1.x)), ry = max(abs(v0.y), abs(v1.y))
        guard rx > 0.01, ry > 0.01 else { return nil }
        // 控制点在 0.5523 倍半轴处
        let k: CGFloat = 0.5522847498
        for i in 0..<4 {
            let a = ends[i], b = ends[i + 1], va = CGPoint(x: a.x - c.x, y: a.y - c.y), vb = CGPoint(x: b.x - c.x, y: b.y - c.y)
            let want1 = CGPoint(x: a.x + k * vb.x, y: a.y + k * vb.y), want2 = CGPoint(x: b.x + k * va.x, y: b.y + k * va.y)
            let tol = 0.01 * max(rx, ry) + 0.05
            guard curves[i].0.distance(to: want1) < tol, curves[i].1.distance(to: want2) < tol else { return nil }
        }
        if abs(rx - ry) < 0.02 {
            return ("circle", ["cx=\"\(Self.f(c.x))\"", "cy=\"\(Self.f(c.y))\"", "r=\"\(Self.f((rx + ry) / 2))\""])
        }
        return ("ellipse", ["cx=\"\(Self.f(c.x))\"", "cy=\"\(Self.f(c.y))\"", "rx=\"\(Self.f(rx))\"", "ry=\"\(Self.f(ry))\""])
    }

    private func strokeAttributes() -> [String] {
        let k = scale
        var a = paint("stroke", state.stroke) + ["stroke-width=\"\(Self.f(state.lineWidth * k))\""]
        switch state.cap { case .round: a.append("stroke-linecap=\"round\""); case .square: a.append("stroke-linecap=\"square\""); default: break }
        switch state.join { case .round: a.append("stroke-linejoin=\"round\""); case .bevel: a.append("stroke-linejoin=\"bevel\""); default: break }
        if !state.dash.lengths.isEmpty, state.dash.lengths.contains(where: { $0 > 0 }) {
            a.append("stroke-dasharray=\"\(state.dash.lengths.map { Self.f($0 * k) }.joined(separator: " "))\"")
            if state.dash.phase != 0 { a.append("stroke-dashoffset=\"\(Self.f(state.dash.phase * k))\"") }
        }
        return a
    }

    func fill(_ r: CGRect) { beginPath(); addRect(r); fillPath() }
    func stroke(_ r: CGRect) { beginPath(); addRect(r); strokePath() }
    func fillEllipse(in r: CGRect) { beginPath(); addEllipse(in: r); fillPath() }
    func strokeEllipse(in r: CGRect) { beginPath(); addEllipse(in: r); strokePath() }

    func clip(using rule: CGPathFillRule) {
        guard !path.isEmpty else { return }
        flush()
        clipCount += 1
        let id = "clip\(clipCount)"
        var a = ["d=\"\(path)\""]
        if rule == .evenOdd { a.append("clip-rule=\"evenodd\"") }
        // 嵌套的裁剪：新的裁剪区域本身也被上一层裁剪
        let outer = state.clip.map { " clip-path=\"url(#\($0))\"" } ?? ""
        defs.append("<clipPath id=\"\(id)\"\(outer)><path \(a.joined(separator: " "))/></clipPath>")
        state.clip = id
        beginPath()
    }
    func clip(to r: CGRect) { beginPath(); addRect(r); clip() }

    func drawImage(_ image: CGImage, in r: CGRect) {
        guard let url = Self.imageURL(image) else { return }
        // 图片的坐标 y 向下，r 是 y 向上的矩形
        let m = CGAffineTransform(a: r.width, b: 0, c: 0, d: -r.height, tx: r.minX, ty: r.maxY).concatenating(state.ctm)
        var a = ["width=\"1\"", "height=\"1\"", "preserveAspectRatio=\"none\"", "transform=\"\(Self.matrix(m))\"",
                 "xlink:href=\"\(url)\""]
        if state.alpha < 1 { a.append("opacity=\"\(Self.f(state.alpha))\"") }
        emit("image", a)
    }

    /// SVG 里中文用的字体（Mac 苹方，Windows 微软雅黑）。
    /// 只写一个名字：Affinity 把“A, B, serif”整串当成一个字体名，找不到就换成默认的无衬线体
    #if os(WASI)
    static let textFont = "Microsoft YaHei"
    #else
    static let textFont = "PingFang SC"
    #endif

    /// 现成的 SVG 路径（网页版的公式由 MathJax 给出）：transform 把路径坐标变到当前坐标；
    /// stroke 为 nil 是填充；css 是 MathJax 给的颜色（\color），nil 用 color；clip 是路径坐标下的裁剪矩形
    func rawPath(_ d: String, transform: CGAffineTransform, stroke: CGFloat?, bold: CGFloat = 0, color: CGColor, css: String?,
                 clip: (rect: CGRect, transform: CGAffineTransform)?) {
        guard !d.isEmpty else { return }
        saveGState()
        if let c = clip {
            clipCount += 1
            let id = "clip\(clipCount)"
            let m = c.transform.concatenating(state.ctm)
            let outer = state.clip.map { " clip-path=\"url(#\($0))\"" } ?? ""
            defs.append("<clipPath id=\"\(id)\"\(outer)><rect x=\"\(Self.f(c.rect.minX))\" y=\"\(Self.f(c.rect.minY))\" width=\"\(Self.f(c.rect.width))\" height=\"\(Self.f(c.rect.height))\" transform=\"\(Self.matrix(m))\"/></clipPath>")
            state.clip = id
        }
        let m = transform.concatenating(state.ctm)
        var a = ["d=\"\(Self.escape(d))\"", "transform=\"\(Self.matrix(m))\""]
        let color = (color, css.map { ["\(stroke == nil ? "fill" : "stroke")=\"\(Self.escape($0))\""] + (state.alpha < 0.999 ? ["opacity=\"\(Self.f(state.alpha))\""] : []) }
            ?? paint(stroke == nil ? "fill" : "stroke", color))
        if let w = stroke { a += ["fill=\"none\"", "stroke-width=\"\(Self.f(w + bold))\""] }
        else if bold > 0 { a += (css.map { ["stroke=\"\(Self.escape($0))\""] } ?? paint("stroke", color.0)) + Self.boldPen(bold) }
        emit("path", a + color.1)
        restoreGState()
    }

    /// 文字：p 是基线左端（y 向上的坐标），保持为 SVG 文字，方便在别的软件里改
    func text(_ s: String, font: String, size: CGFloat, color: CGColor, at p: CGPoint) {
        guard !s.isEmpty else { return }
        var a = position(p) + ["font-family=\"\(Self.escape(font))\"", "font-size=\"\(Self.f(size))\""] + paint("fill", color)
        if s.hasPrefix(" ") || s.hasSuffix(" ") || s.contains("  ") { a.append("xml:space=\"preserve\"") }
        emit("text", a, content: Self.escape(s))
    }

    /// 文字的位置：只是平移时直接写 x、y（各软件都认得最好），否则写变换
    private func position(_ p: CGPoint) -> [String] {
        let m = CGAffineTransform(a: 1, b: 0, c: 0, d: -1, tx: p.x, ty: p.y).concatenating(state.ctm)
        if abs(m.a - 1) < 1e-6, abs(m.d - 1) < 1e-6, abs(m.b) < 1e-6, abs(m.c) < 1e-6 {
            return ["x=\"\(Self.f(m.tx))\"", "y=\"\(Self.f(m.ty))\""]
        }
        return ["transform=\"\(Self.matrix(m))\""]
    }

    // MARK: 简单的标注保持为文字

    /// 点名、下标、撇号、希腊字母、数字、度数这类简单的标注：在 SVG 里写成文字，
    /// 在 Illustrator、Affinity 里可以直接改字；复杂的公式仍是轮廓
    struct PlainLabel: Equatable {
        var main: String
        var italic: Bool
        var primes = ""
        var sub: String?
    }

    /// 接近 LaTeX 的字体：Mac 和 Windows 都有的 Times New Roman。同样只写一个名字（见 textFont）
    static let mathFont = "Times New Roman"

    static let greek: [String: String] = [
        "alpha": "α", "beta": "β", "gamma": "γ", "delta": "δ", "epsilon": "ϵ", "varepsilon": "ε", "zeta": "ζ", "eta": "η",
        "theta": "θ", "vartheta": "ϑ", "iota": "ι", "kappa": "κ", "lambda": "λ", "mu": "μ", "nu": "ν", "xi": "ξ", "pi": "π",
        "rho": "ρ", "sigma": "σ", "tau": "τ", "upsilon": "υ", "phi": "ϕ", "varphi": "φ", "chi": "χ", "psi": "ψ", "omega": "ω",
        "Gamma": "Γ", "Delta": "Δ", "Theta": "Θ", "Lambda": "Λ", "Xi": "Ξ", "Pi": "Π", "Sigma": "Σ", "Phi": "Φ", "Psi": "Ψ", "Omega": "Ω",
    ]

    static func plainLabel(_ latex: String) -> PlainLabel? {
        let s = latex.trimmingCharacters(in: .whitespaces)
        guard !s.isEmpty, s.count <= 24 else { return nil }
        // 数字：-2、3.5、60^\circ
        var num = s
        var degree = ""
        for d in ["^\\circ", "^{\\circ}", "°"] where num.hasSuffix(d) { num.removeLast(d.count); degree = "°" }
        if !num.isEmpty, num.allSatisfy({ $0.isASCII && ($0.isNumber || $0 == "." || $0 == "-") }),
           num.dropFirst().allSatisfy({ $0 != "-" }), num.contains(where: \.isNumber) {
            return PlainLabel(main: num.replacingOccurrences(of: "-", with: "−") + degree, italic: false)
        }
        // 字母（拉丁或希腊），可带撇号和下标：A、A_1、A'、B_{12}、\alpha
        var rest = Substring(s)
        var label: PlainLabel
        if rest.first == "\\" {
            let name = rest.dropFirst().prefix { $0.isLetter }
            guard let g = greek[String(name)] else { return nil }
            label = PlainLabel(main: g, italic: name.first?.isLowercase ?? true)
            rest = rest.dropFirst(1 + name.count)
        } else if let c = rest.first, c.isASCII, c.isLetter {
            label = PlainLabel(main: String(c), italic: true)
            rest = rest.dropFirst()
        } else { return nil }
        func primes() { while rest.first == "'" { label.primes += "′"; rest = rest.dropFirst() } }
        primes()
        if rest.first == "_" {
            rest = rest.dropFirst()
            var subText: Substring
            if rest.first == "{" {
                guard let close = rest.firstIndex(of: "}") else { return nil }
                subText = rest[rest.index(after: rest.startIndex)..<close]
                rest = rest[rest.index(after: close)...]
            } else {
                subText = rest.prefix(1)
                rest = rest.dropFirst()
            }
            guard !subText.isEmpty, subText.count <= 4, subText.allSatisfy({ $0.isASCII && ($0.isLetter || $0.isNumber) }) else { return nil }
            label.sub = String(subText)
            primes()
        }
        return rest.isEmpty ? label : nil
    }

    /// 写一个简单标注：p 是基线左端
    func label(_ l: PlainLabel, size: CGFloat, color: CGColor, at p: CGPoint) {
        var body = l.italic ? "<tspan font-style=\"italic\">\(Self.escape(l.main))</tspan>" : Self.escape(l.main)
        body += l.primes
        if let s = l.sub {
            // 下标：数字直立，字母斜体
            let italic = s.contains(where: \.isLetter) ? " font-style=\"italic\"" : ""
            body += "<tspan dy=\"\(Self.f(size * 0.22))\" font-size=\"\(Self.f(size * 0.7))\"\(italic)>\(Self.escape(s))</tspan>"
        }
        emit("text", position(p) + ["font-family=\"\(Self.mathFont)\"", "font-size=\"\(Self.f(size))\""] + paint("fill", color), content: body)
    }

    // MARK: 分组

    func beginGroup(_ name: String) {
        flush()
        var base = name.isEmpty ? "对象" : name
        // XML 的 id 不能以数字、横线开头，不能有空格以外的特殊字符
        base = String(base.map { $0.isLetter || $0.isNumber || "_-.".contains($0) ? $0 : "_" })
        if let c = base.first, !(c.isLetter || c == "_") { base = "_" + base }
        var id = base, n = 2
        while usedIDs.contains(id) { id = "\(base)-\(n)"; n += 1 }
        usedIDs.insert(id)
        groups.append(Group(id: id))
    }

    func endGroup() {
        flush()
        guard groups.count > 1, let g = groups.popLast() else { return }
        guard !g.body.isEmpty else { return }
        groups[groups.count - 1].body.append("<g id=\"\(g.id ?? "")\">\n" + g.body.joined(separator: "\n") + "\n</g>")
    }

    // MARK: 输出

    /// 完整的 SVG 文件。metadata：GeoSketch 自己的图形数据，拖回 GeoSketch 可以继续编辑
    func document(background: CGColor? = nil, metadata: String? = nil) -> String {
        flush()
        while groups.count > 1 { endGroup() }
        var out = "<?xml version=\"1.0\" encoding=\"UTF-8\"?>\n"
        out += "<svg xmlns=\"http://www.w3.org/2000/svg\" xmlns:xlink=\"http://www.w3.org/1999/xlink\" version=\"1.1\" width=\"\(Self.f(size.width))pt\" height=\"\(Self.f(size.height))pt\" viewBox=\"0 0 \(Self.f(size.width)) \(Self.f(size.height))\">\n"
        if let metadata {
            out += "<metadata><geosketch xmlns=\"\(Self.namespace)\">\(Data(metadata.utf8).base64EncodedString())</geosketch></metadata>\n"
        }
        if !defs.isEmpty { out += "<defs>\n" + defs.joined(separator: "\n") + "\n</defs>\n" }
        if let bg = background {
            out += "<rect id=\"底色\" x=\"0\" y=\"0\" width=\"\(Self.f(size.width))\" height=\"\(Self.f(size.height))\" " + paint("fill", bg).joined(separator: " ") + "/>\n"
        }
        out += groups[0].body.joined(separator: "\n")
        out += "\n</svg>\n"
        return out
    }

    static let namespace = "https://github.com/Allen-Lofy/GeoSketch"

    /// 从 SVG 里取回 GeoSketch 的图形数据（没有就是 nil）
    static func metadata(in svg: String) -> String? {
        guard let a = svg.range(of: "<geosketch xmlns=\"\(namespace)\">"),
              let b = svg.range(of: "</geosketch>", range: a.upperBound..<svg.endIndex),
              let data = Data(base64Encoded: String(svg[a.upperBound..<b.lowerBound])) else { return nil }
        return String(data: data, encoding: .utf8)
    }

    // MARK: 工具

    /// 线宽跟着缩放（公式里的线是按 em 画的）
    private var scale: CGFloat { sqrt(abs(state.ctm.a * state.ctm.d - state.ctm.b * state.ctm.c)) }

    private func paint(_ kind: String, _ c: CGColor) -> [String] {
        let (r, g, b, a) = Self.rgba(c)
        var out = ["\(kind)=\"\(Self.hex(r, g, b))\""]
        let alpha = a * state.alpha
        if alpha < 0.999 { out.append("\(kind)-opacity=\"\(Self.f(alpha))\"") }
        return out
    }

    private func emit(_ tag: String, _ attrs: [String], content: String? = nil) {
        flush()
        write(tag, attrs, content: content)
    }

    private func write(_ tag: String, _ attrs: [String], clip: String?? = nil, content: String? = nil) {
        var a = attrs
        if let c = clip ?? state.clip { a.append("clip-path=\"url(#\(c))\"") }
        let open = "<\(tag) " + a.joined(separator: " ")
        groups[groups.count - 1].body.append(content.map { "\(open)>\($0)</\(tag)>" } ?? "\(open)/>")
    }

    /// 只填充、没有紧接着描边的形状：照常写出
    private func flush() {
        guard let p = pending else { return }
        pending = nil
        write(p.tag, p.geometry + p.attrs, clip: .some(p.clip))
    }

    static func f(_ v: CGFloat) -> String {
        let v = Double(v), r = v.isNaN ? 0 : (max(-1e9, min(1e9, v)) * 100).rounded() / 100
        if r == r.rounded() { return String(Int(r)) }
        var s = String(format: "%.2f", r)
        while s.hasSuffix("0") { s.removeLast() }
        return s == "-0" ? "0" : s
    }

    static func matrix(_ m: CGAffineTransform) -> String {
        // 缩放部分要多留几位：公式的路径以 1/1000 em 为单位，系数常常是 0.016 这样
        func g(_ v: CGFloat) -> String {
            var s = String(format: "%.6f", Double(v))
            while s.hasSuffix("0") { s.removeLast() }
            if s.hasSuffix(".") { s.removeLast() }
            return s == "-0" ? "0" : s
        }
        return "matrix(\(g(m.a)) \(g(m.b)) \(g(m.c)) \(g(m.d)) \(f(m.tx)) \(f(m.ty)))"
    }

    static func hex(_ r: Double, _ g: Double, _ b: Double) -> String {
        func h(_ v: Double) -> String { String(format: "%02x", Int((min(1, max(0, v)) * 255).rounded())) }
        return "#" + h(r) + h(g) + h(b)
    }

    static func escape(_ s: String) -> String {
        s.replacingOccurrences(of: "&", with: "&amp;").replacingOccurrences(of: "<", with: "&lt;")
            .replacingOccurrences(of: ">", with: "&gt;").replacingOccurrences(of: "\"", with: "&quot;")
    }
}
