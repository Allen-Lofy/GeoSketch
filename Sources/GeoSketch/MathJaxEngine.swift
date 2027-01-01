import Foundation
import AppKit
import CoreText
import JavaScriptCore
import GeoKernel

/// 用 MathJax 排版 LaTeX（和 Windows 版同一个引擎，样子和 LaTeX 一致）。
///
/// MathJax 跑在系统自带的 JavaScriptCore 里，不需要浏览器：把公式排成 SVG，再拆成路径交给 Core Graphics 画，
/// 屏幕、PDF、PNG 都是矢量。组件放在 Contents/Resources/MathJax（开发时在仓库的 Resources/MathJax）。
/// 加载失败时 `shared` 为 nil，LatexRenderer 直接显示 LaTeX 原文。
@MainActor
final class MathJaxEngine {
    static let shared: MathJaxEngine? = MathJaxEngine()

    /// 一个公式：坐标单位是 1/1000 em，y 轴向下（和 SVG 一样）
    struct Formula {
        struct Part {
            enum Shape {
                case fill(CGPath)
                case stroke(CGPath, width: CGFloat)
                case text(String, size: CGFloat)
            }
            let shape: Shape
            let transform: CGAffineTransform
            /// 裁剪：transform 下的矩形（MathJax 用嵌套的 svg 截掉拉长的箭头、括号多出来的部分）
            let clip: (rect: CGRect, transform: CGAffineTransform)?
            /// \color、\colorbox 指定的颜色；nil 用标注的颜色
            var color: CGColor? = nil
        }
        var parts: [Part] = []
        /// 以 em 为单位
        var width = 0.0, above = 0.0, below = 0.0
    }

    enum Failure: Error { case tex(String) }

    private let context: JSContext
    private let render: JSValue
    private var cache: [String: Result<Formula, Failure>] = [:]

    private init?() {
        guard let root = Self.resourceRoot(), let ctx = JSContext() else { return nil }
        context = ctx
        // 组件之间用 require 同步加载，路径形如 “//../../es5/core.js” 或 “[mathjax]/input/tex-full.js”
        let load: @convention(block) (String) -> JSValue? = { [weak ctx] name in
            var path = name
            if let r = path.range(of: "es5/") { path = String(path[r.upperBound...]) }
            else if path.hasPrefix("[mathjax]/") { path = String(path.dropFirst(10)) }
            if !path.hasSuffix(".js") { path += ".js" }
            guard let src = try? String(contentsOf: root.appendingPathComponent(path), encoding: .utf8) else { return nil }
            return ctx?.evaluateScript(src)
        }
        ctx.setObject(load, forKeyedSubscript: "geoLoad" as NSString)
        // 和 Windows 版（web/site/index.html）的配置保持一致。
        // 另外补上原来 SwiftMath 认、MathJax 不认的：\bm、å ß 这类文本字母、displaylines / eqalign 环境。
        // physics（\abs、\dv…）、cancel、extpfeil 也打开；physics 改掉的 \div、\Re、\Im 改回原样（÷、ℜ、ℑ），
        // esvect 的 \vv 和 extarrows 的长箭头用宏补上（长箭头见下面的 extarrows）
        ctx.evaluateScript("""
            var console = {log: function(){}, warn: function(){}, error: function(){}};
            var setTimeout = function(f){ Promise.resolve().then(f); return 0 }, clearTimeout = function(){};
            var MathJax = {
              loader: {load: ['input/tex-full', 'output/svg', 'adaptors/liteDOM'], require: function(f){ return geoLoad(f) }},
              startup: {typeset: false, adaptor: 'liteAdaptor'},
              tex: {
                packages: {'[-]': ['autoload','require','mhchem','bussproofs','unicode','verb','noerrors','noundefined'], '[+]': ['physics','cancel','extpfeil']},
                macros: {
                  bm: ['\\\\boldsymbol{#1}', 1],
                  div: '\\\\mathbin{÷}', Re: '\\\\mathrm{ℜ}', Im: '\\\\mathrm{ℑ}', vv: ['\\\\overrightarrow{#1}', 1],
                  aa: '\\\\text{å}', AA: '\\\\text{Å}', angstrom: '\\\\text{Å}', ae: '\\\\text{æ}', AE: '\\\\text{Æ}',
                  o: '\\\\text{ø}', O: '\\\\text{Ø}', oe: '\\\\text{œ}', OE: '\\\\text{Œ}', ss: '\\\\text{ß}',
                  cc: '\\\\text{ç}', CC: '\\\\text{Ç}', lbar: '\\\\text{ƛ}', upquote: '\\\\text{\\x27}'
                },
                environments: {displaylines: ['\\\\begin{gathered}', '\\\\end{gathered}'], eqalign: ['\\\\begin{aligned}', '\\\\end{aligned}']},
                formatError: function(j, e){ throw e }
              },
              svg: {fontCache: 'none'}
            };
            """)
        guard let startup = try? String(contentsOf: root.appendingPathComponent("startup.js"), encoding: .utf8) else { return nil }
        ctx.evaluateScript(startup)
        // 启动是一串 Promise：每次 evaluateScript 结束时都会跑完排队的微任务
        var ready = false
        for _ in 0..<500 where !ready {
            ready = ctx.evaluateScript("!!(MathJax.startup && MathJax.startup.adaptor && MathJax.tex2svg)")?.toBool() ?? false
        }
        guard ready else { return nil }
        ctx.evaluateScript("MathJax.tex2svg(\(Self.extarrows.debugDescription))")
        ctx.evaluateScript("""
            function geoTex(t, display) {
              try { return MathJax.startup.adaptor.innerHTML(MathJax.tex2svg(t, {display: display})) }
              catch (e) { return '!' + (e && e.message || String(e)) }
            }
            """)
        guard let f = ctx.objectForKeyedSubscript("geoTex"), !f.isUndefined else { return nil }
        render = f
    }

    /// extarrows 宏包的长箭头（\\xLongrightarrow 等）。和 web/site/index.html 里的一样
    static let extarrows = #"\Newextarrow{\xLongrightarrow}{5,10}{0x27F9}\Newextarrow{\xLongleftarrow}{10,5}{0x27F8}\Newextarrow{\xLongleftrightarrow}{10,10}{0x27FA}\Newextarrow{\xlongrightarrow}{5,10}{0x27F6}\Newextarrow{\xlongleftarrow}{10,5}{0x27F5}\Newextarrow{\xlongleftrightarrow}{10,10}{0x27F7}"#

    /// 发布版在 Contents/Resources/MathJax；开发、测试时用仓库里的 Resources/MathJax
    private static func resourceRoot() -> URL? {
        let fm = FileManager.default
        var candidates: [URL] = []
        if let r = Bundle.main.resourceURL { candidates.append(r.appendingPathComponent("MathJax")) }
        candidates.append(URL(fileURLWithPath: #filePath).deletingLastPathComponent()
            .deletingLastPathComponent().deletingLastPathComponent().appendingPathComponent("Resources/MathJax"))
        return candidates.first { fm.fileExists(atPath: $0.appendingPathComponent("startup.js").path) }
    }

    /// 排版一个公式（不含字号、颜色，可以反复用）
    func formula(_ tex: String, display: Bool) -> Result<Formula, Failure> {
        let key = (display ? "D" : "T") + tex
        if let hit = cache[key] { return hit }
        if cache.count > 4000 { cache.removeAll() }
        let svg = render.call(withArguments: [tex, display])?.toString() ?? "!排版失败"
        let result: Result<Formula, Failure>
        if svg.hasPrefix("!") {
            result = .failure(.tex(String(svg.dropFirst())))
        } else {
            result = .success(SVGFlattener.flatten(svg))
        }
        cache[key] = result
        return result
    }

    /// 在 baseline 处画：origin 是公式左端、基线上的点（y 轴向上）
    func draw(_ f: Formula, at origin: CGPoint, size: CGFloat, color: RGBA, in ctx: some DrawingSurface) {
        let k = size / 1000, bold = CGFloat(LatexRenderer.stroke)
        let cg = CGColor(srgbRed: color.r, green: color.g, blue: color.b, alpha: color.a)
        ctx.saveGState()
        ctx.translateBy(x: origin.x, y: origin.y)
        ctx.scaleBy(x: k, y: -k)                       // 之后和 SVG 一样，y 向下
        ctx.setFillColor(cg)
        ctx.setStrokeColor(cg)
        ctx.setLineDash(phase: 0, lengths: [])
        ctx.setLineJoin(.round)
        for p in f.parts {
            ctx.saveGState()
            if let c = p.clip {
                ctx.concatenate(c.transform)
                ctx.clip(to: c.rect)
                ctx.concatenate(c.transform.inverted())
            }
            ctx.concatenate(p.transform)
            let own = p.color ?? cg
            ctx.setFillColor(own)
            ctx.setStrokeColor(own)
            switch p.shape {
            case .fill(let path):
                ctx.addPath(path)
                if let svg = ctx as? SVGSurface { svg.fillPath(bold: bold, color: own); break }
                ctx.fillPath()
                if bold > 0 {
                    ctx.setLineWidth(bold)
                    ctx.addPath(path)
                    ctx.strokePath()
                }
            case .stroke(let path, let width):
                ctx.setLineWidth(width + bold)
                ctx.addPath(path)
                ctx.strokePath()
            case .text(let s, let fontSize):
                // Core Text 按 y 向上画字
                ctx.scaleBy(x: 1, y: -1)
                if let svg = ctx as? SVGSurface {
                    svg.text(s, font: SVGSurface.textFont, size: fontSize, color: own, at: .zero)
                    break
                }
                guard let ctx = ctx.cgContext else { break }
                ctx.textMatrix = .identity
                ctx.textPosition = .zero
                let font = NSFont(name: "PingFang SC", size: fontSize) ?? NSFont.systemFont(ofSize: fontSize)
                let line = CTLineCreateWithAttributedString(NSAttributedString(string: s, attributes: [
                    .font: font, .foregroundColor: NSColor(cgColor: own) ?? .black, .strokeWidth: -bold / 10,
                ]))
                CTLineDraw(line, ctx)
            }
            ctx.restoreGState()
        }
        ctx.restoreGState()
    }
}

/// 把 MathJax 的 SVG 拆成路径（和 Windows 版 web/site/host.js 的 flatten 同一个做法）
enum SVGFlattener {
    static func flatten(_ svg: String) -> MathJaxEngine.Formula {
        let w = Walker()
        let parser = XMLParser(data: Data(svg.utf8))
        parser.delegate = w
        parser.parse()
        return w.formula
    }

    private final class Walker: NSObject, XMLParserDelegate {
        var formula = MathJaxEngine.Formula()
        private struct Frame {
            var m: CGAffineTransform
            var clip: (rect: CGRect, transform: CGAffineTransform)?
            var fill: CGColor? = nil, stroke: CGColor? = nil
        }
        private var stack: [Frame] = []
        private var text: (buffer: String, size: CGFloat, m: CGAffineTransform, clip: (rect: CGRect, transform: CGAffineTransform)?, color: CGColor?)?
        private var fill: CGColor?, stroke: CGColor?

        func parser(_ parser: XMLParser, didStartElement name: String, namespaceURI: String?, qualifiedName: String?, attributes a: [String: String]) {
            let parent = stack.last ?? Frame(m: .identity, clip: nil)
            // 子元素自己的 transform 先作用，再是父元素的
            var m = SVGFlattener.transform(a["transform"]).concatenating(parent.m)
            var clip = parent.clip
            fill = SVGFlattener.color(a["fill"]) ?? parent.fill
            stroke = SVGFlattener.color(a["stroke"]) ?? parent.stroke
            func num(_ k: String, _ d: Double = 0) -> Double { SVGFlattener.number(a[k]) ?? d }
            switch name {
            case "svg":
                let vb = (a["viewBox"] ?? "").split(whereSeparator: { $0 == " " || $0 == "," }).compactMap { Double($0) }
                if stack.isEmpty {
                    // 最外层：viewBox 的 y 就是基线以上的高度
                    if vb.count == 4 {
                        formula.width = vb[2] / 1000
                        formula.above = -vb[1] / 1000
                        formula.below = (vb[3] + vb[1]) / 1000
                        m = CGAffineTransform(translationX: -vb[0], y: 0)
                    }
                } else {
                    m = CGAffineTransform(translationX: num("x"), y: num("y")).concatenating(m)
                    if vb.count == 4 {
                        let w = num("width", vb[2]), h = num("height", vb[3])
                        m = CGAffineTransform(translationX: -vb[0], y: -vb[1])
                            .concatenating(CGAffineTransform(scaleX: vb[2] == 0 ? 1 : w / vb[2], y: vb[3] == 0 ? 1 : h / vb[3]))
                            .concatenating(m)
                        clip = (CGRect(x: vb[0], y: vb[1], width: vb[2], height: vb[3]), m)
                    }
                }
            case "path":
                if let d = a["d"], !d.isEmpty { add(path: SVGFlattener.path(d), attrs: a, m: m, clip: clip) }
            case "rect":
                add(path: CGPath(rect: CGRect(x: num("x"), y: num("y"), width: num("width"), height: num("height")), transform: nil), attrs: a, m: m, clip: clip)
            case "line":
                let p = CGMutablePath()
                p.move(to: CGPoint(x: num("x1"), y: num("y1")))
                p.addLine(to: CGPoint(x: num("x2"), y: num("y2")))
                formula.parts.append(.init(shape: .stroke(p, width: num("stroke-width", 70)), transform: m, clip: clip, color: stroke))
            case "text":
                text = ("", CGFloat(num("font-size", 884)), m, clip, fill)
            default:
                break
            }
            stack.append(Frame(m: m, clip: clip, fill: fill, stroke: stroke))
        }

        private func add(path: CGPath, attrs a: [String: String], m: CGAffineTransform, clip: (rect: CGRect, transform: CGAffineTransform)?) {
            if a["fill"] == "none" {
                formula.parts.append(.init(shape: .stroke(path, width: SVGFlattener.number(a["stroke-width"]) ?? 70), transform: m, clip: clip, color: stroke))
            } else {
                formula.parts.append(.init(shape: .fill(path), transform: m, clip: clip, color: fill))
            }
        }

        func parser(_ parser: XMLParser, foundCharacters s: String) { text?.buffer += s }

        func parser(_ parser: XMLParser, didEndElement name: String, namespaceURI: String?, qualifiedName: String?) {
            stack.removeLast()
            if name == "text", let t = text {
                if !t.buffer.isEmpty { formula.parts.append(.init(shape: .text(t.buffer, size: t.size), transform: t.m, clip: t.clip, color: t.color)) }
                text = nil
            }
        }
    }

    /// SVG 的颜色：#rgb、#rrggbb、rgb(…)、常用颜色名；currentColor、none 返回 nil（用标注的颜色）
    static func color(_ s: String?) -> CGColor? {
        guard let s = s?.trimmingCharacters(in: .whitespaces).lowercased(), !s.isEmpty, s != "currentcolor", s != "none" else { return nil }
        func rgb(_ r: Double, _ g: Double, _ b: Double) -> CGColor { CGColor(srgbRed: r / 255, green: g / 255, blue: b / 255, alpha: 1) }
        if s.hasPrefix("#") {
            var hex = String(s.dropFirst())
            if hex.count == 3 { hex = hex.map { "\($0)\($0)" }.joined() }
            guard hex.count == 6, let v = UInt32(hex, radix: 16) else { return nil }
            return rgb(Double(v >> 16 & 0xff), Double(v >> 8 & 0xff), Double(v & 0xff))
        }
        if s.hasPrefix("rgb") {
            let v = s.split(whereSeparator: { !"0123456789.".contains($0) }).compactMap { Double($0) }
            return v.count >= 3 ? rgb(v[0], v[1], v[2]) : nil
        }
        let named: [String: (Double, Double, Double)] = [
            "black": (0, 0, 0), "white": (255, 255, 255), "red": (255, 0, 0), "green": (0, 128, 0), "blue": (0, 0, 255),
            "yellow": (255, 255, 0), "cyan": (0, 255, 255), "magenta": (255, 0, 255), "gray": (128, 128, 128), "grey": (128, 128, 128),
            "orange": (255, 165, 0), "purple": (128, 0, 128), "brown": (165, 42, 42), "pink": (255, 192, 203), "lime": (0, 255, 0),
            "navy": (0, 0, 128), "teal": (0, 128, 128), "olive": (128, 128, 0), "maroon": (128, 0, 0), "silver": (192, 192, 192),
            "violet": (238, 130, 238), "gold": (255, 215, 0), "darkgray": (169, 169, 169), "lightgray": (211, 211, 211),
        ]
        return named[s].map { rgb($0.0, $0.1, $0.2) }
    }

    /// “12.5ex”这种带单位的取前面的数（和 JS 的 parseFloat 一样）
    static func number(_ s: String?) -> Double? {
        guard let s else { return nil }
        let scanner = Scanner(string: s)
        return scanner.scanDouble()
    }

    /// SVG 的 transform 属性：右边的先作用
    static func transform(_ s: String?) -> CGAffineTransform {
        guard let s, !s.isEmpty else { return .identity }
        var t = CGAffineTransform.identity
        let scanner = Scanner(string: s)
        scanner.charactersToBeSkipped = CharacterSet(charactersIn: " ,")
        while let name = scanner.scanCharacters(from: .letters) {
            guard scanner.scanString("(") != nil else { break }
            var v: [Double] = []
            while let x = scanner.scanDouble() { v.append(x) }
            _ = scanner.scanString(")")
            let local: CGAffineTransform
            switch name {
            case "translate": local = CGAffineTransform(translationX: v.first ?? 0, y: v.count > 1 ? v[1] : 0)
            case "scale": local = CGAffineTransform(scaleX: v.first ?? 1, y: v.count > 1 ? v[1] : (v.first ?? 1))
            case "rotate": local = CGAffineTransform(rotationAngle: (v.first ?? 0) * .pi / 180)
            case "matrix" where v.count == 6: local = CGAffineTransform(a: v[0], b: v[1], c: v[2], d: v[3], tx: v[4], ty: v[5])
            default: local = .identity
            }
            t = local.concatenating(t)
        }
        return t
    }

    /// SVG 路径：M L H V C S Q T Z（大小写都认）
    static func path(_ d: String) -> CGPath {
        let p = CGMutablePath()
        var tokens: [Substring] = []
        var i = d.startIndex
        while i < d.endIndex {
            let c = d[i]
            if c.isLetter && c != "e" && c != "E" {
                tokens.append(d[i...i]); i = d.index(after: i)
            } else if c.isNumber || c == "-" || c == "." || c == "+" {
                var j = d.index(after: i)
                var seenDot = c == "."
                while j < d.endIndex {
                    let x = d[j]
                    if x.isNumber { j = d.index(after: j) }
                    else if x == ".", !seenDot { seenDot = true; j = d.index(after: j) }
                    else if x == "e" || x == "E" {
                        j = d.index(after: j)
                        if j < d.endIndex, d[j] == "-" || d[j] == "+" { j = d.index(after: j) }
                    } else { break }
                }
                tokens.append(d[i..<j]); i = j
            } else {
                i = d.index(after: i)
            }
        }
        var k = 0, cmd: Character = "M"
        var cur = CGPoint.zero, start = CGPoint.zero
        var lastCubic: CGPoint?, lastQuad: CGPoint?
        func n() -> CGFloat { defer { k += 1 }; return k < tokens.count ? CGFloat(Double(tokens[k]) ?? 0) : 0 }
        while k < tokens.count {
            if let ch = tokens[k].first, tokens[k].count == 1, ch.isLetter {
                cmd = ch; k += 1
                if cmd == "Z" || cmd == "z" { p.closeSubpath(); cur = start; lastCubic = nil; lastQuad = nil; continue }
            }
            let rel = cmd.isLowercase
            let o = rel ? cur : .zero
            func pt() -> CGPoint { let x = n(), y = n(); return CGPoint(x: o.x + x, y: o.y + y) }
            switch cmd.uppercased() {
            case "M":
                cur = pt(); start = cur; p.move(to: cur)
                cmd = rel ? "l" : "L"; lastCubic = nil; lastQuad = nil
            case "L": cur = pt(); p.addLine(to: cur); lastCubic = nil; lastQuad = nil
            case "H": cur = CGPoint(x: (rel ? cur.x : 0) + n(), y: cur.y); p.addLine(to: cur); lastCubic = nil; lastQuad = nil
            case "V": cur = CGPoint(x: cur.x, y: (rel ? cur.y : 0) + n()); p.addLine(to: cur); lastCubic = nil; lastQuad = nil
            case "C":
                let c1 = pt(), c2 = pt(); cur = pt()
                p.addCurve(to: cur, control1: c1, control2: c2); lastCubic = c2; lastQuad = nil
            case "S":
                let c1 = lastCubic.map { CGPoint(x: 2 * cur.x - $0.x, y: 2 * cur.y - $0.y) } ?? cur
                let c2 = pt(); cur = pt()
                p.addCurve(to: cur, control1: c1, control2: c2); lastCubic = c2; lastQuad = nil
            case "Q":
                let c = pt(); cur = pt()
                p.addQuadCurve(to: cur, control: c); lastQuad = c; lastCubic = nil
            case "T":
                let c = lastQuad.map { CGPoint(x: 2 * cur.x - $0.x, y: 2 * cur.y - $0.y) } ?? cur
                cur = pt()
                p.addQuadCurve(to: cur, control: c); lastQuad = c; lastCubic = nil
            default:
                k += 1                                  // 不认识的命令（MathJax 不会用到 A）：跳过
            }
        }
        return p
    }
}
