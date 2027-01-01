import AppKit
import SwiftUI
import GeoKernel

/// 排版 LaTeX，并直接画进任意 CGContext（屏幕 / PDF / PNG 都是矢量绘制）。
/// 公式用 MathJax 排（见 MathJaxEngine，和 Windows 版一致）；MathJax 加载不了时直接显示 LaTeX 原文。
/// 数学字体没有中文字形，所以中文片段单独用系统字体排版，再按基线拼接。
@MainActor
final class LatexRenderer {
    static let shared = LatexRenderer()
    /// 设置：笔画描粗多少，千分之一字号（见 TextWeight）
    static var stroke = TextWeight.medium.stroke

    struct Key: Hashable {
        let latex: String
        let size: Double
        let color: RGBA
        let display: Bool
    }

    /// 一段排版结果：数学公式或普通文字
    struct Piece {
        enum Content {
            case mathjax(MathJaxEngine.Formula, size: CGFloat, color: RGBA)
            case text(CTLine)
        }
        let content: Content
        let width: CGFloat
        /// 基线以上 / 以下的高度
        let above: CGFloat
        let below: CGFloat
        /// 普通文字的原文（导出 SVG 时保持为文字）
        var plain: (text: String, size: Double, color: RGBA)? = nil
    }

    final class Item {
        let pieces: [Piece]
        let size: CGSize
        let baseline: CGFloat
        let errorText: String?
        /// 原来的 LaTeX（导出 SVG 时判断能不能写成文字）
        let source: String

        init(pieces: [Piece], errorText: String?, source: String = "") {
            self.pieces = pieces
            self.errorText = errorText
            self.source = source
            let below = pieces.map(\.below).max() ?? 0
            let above = pieces.map(\.above).max() ?? 0
            baseline = below
            size = CGSize(width: pieces.reduce(0) { $0 + $1.width }, height: above + below)
        }
    }

    private var cache: [Key: Item] = [:]
    private var plainCache: [Key: Item] = [:]

    /// 纯文本排版（操作按钮文字用：不经 LaTeX 解析，空格和符号原样显示）
    func plain(_ text: String, size: Double, color: RGBA) -> Item {
        let key = Key(latex: text, size: size, color: color, display: false)
        if let hit = plainCache[key] { return hit }
        if plainCache.count > 1000 { plainCache.removeAll() }
        let item = Item(pieces: [textPiece(text, size: size, color: color)], errorText: nil, source: text)
        plainCache[key] = item
        return item
    }

    func item(_ source: String, size: Double, color: RGBA, display: Bool = false) -> Item {
        let latex = Self.macros.expand(source)
        let key = Key(latex: latex, size: size, color: color, display: display)
        if let hit = cache[key] { return hit }
        if cache.count > 3000 { cache.removeAll() }

        var pieces: [Piece] = []
        var error: String?
        for seg in Self.segments(latex) {
            switch seg {
            case .math(let src):
                switch mathPiece(src, size: size, color: color, display: display) {
                case .success(let p): pieces.append(p)
                case .failure(let e): error = e.localizedDescription
                }
            case .text(let s):
                pieces.append(textPiece(s, size: size, color: color))
            }
            if error != nil { break }
        }
        let item: Item
        if let error {
            // 解析失败：用红色原文显示，方便用户发现问题
            item = Item(pieces: [textPiece(latex, size: size * 0.8, color: .red)], errorText: error)
        } else {
            item = Item(pieces: pieces, errorText: nil, source: latex)
        }
        cache[key] = item
        return item
    }

    private func mathPiece(_ src: String, size: Double, color: RGBA, display: Bool) -> Result<Piece, NSError> {
        if let engine = MathJaxEngine.shared {
            switch engine.formula(src, display: display) {
            case .success(let f):
                let k = CGFloat(size)
                return .success(Piece(content: .mathjax(f, size: k, color: color),
                                      width: CGFloat(f.width) * k, above: CGFloat(f.above) * k, below: CGFloat(f.below) * k))
            case .failure(.tex(let message)):
                return .failure(NSError(domain: "MathJax", code: 1, userInfo: [NSLocalizedDescriptionKey: message]))
            }
        }
        // MathJax 加载不了（不应发生）：把 LaTeX 原文当普通文字显示
        return .success(textPiece(src, size: size, color: color))
    }

    private func textPiece(_ s: String, size: Double, color: RGBA) -> Piece {
        let line = Self.plainLine(s, size: size, color: color)
        var ascent: CGFloat = 0, descent: CGFloat = 0, leading: CGFloat = 0
        let w = CTLineGetTypographicBounds(line, &ascent, &descent, &leading)
        return Piece(content: .text(line), width: CGFloat(w), above: ascent, below: descent, plain: (s, size, color))
    }

    /// 在 origin（左下角）处绘制
    func draw(_ item: Item, at origin: CGPoint, in surface: some DrawingSurface) {
        if let svg = surface as? SVGSurface { drawSVG(item, at: origin, in: svg); return }
        guard let ctx = surface.cgContext else { return }
        ctx.saveGState()
        ctx.textMatrix = .identity
        var x = origin.x
        let baseY = origin.y + item.baseline
        for p in item.pieces {
            switch p.content {
            case .mathjax(let f, let size, let color):
                MathJaxEngine.shared?.draw(f, at: CGPoint(x: x, y: baseY), size: size, color: color, in: ctx)
            case .text(let line):
                ctx.textPosition = CGPoint(x: x, y: baseY)
                CTLineDraw(line, ctx)
            }
            x += p.width
        }
        ctx.restoreGState()
    }

    /// 导出 SVG：公式是轮廓路径，中文保持为文字
    private func drawSVG(_ item: Item, at origin: CGPoint, in svg: SVGSurface) {
        // 简单的标注（A、A_1、−2、60°）写成文字，别的软件里能直接改
        if item.errorText == nil, let l = SVGSurface.plainLabel(item.source),
           case .mathjax(_, let size, let color)? = item.pieces.first?.content {
            svg.label(l, size: size, color: color.cgColor, at: CGPoint(x: origin.x, y: origin.y + item.baseline))
            return
        }
        var x = origin.x
        let baseY = origin.y + item.baseline
        for p in item.pieces {
            switch p.content {
            case .mathjax(let f, let size, let color):
                MathJaxEngine.shared?.draw(f, at: CGPoint(x: x, y: baseY), size: size, color: color, in: svg)
            case .text:
                if let t = p.plain {
                    svg.text(t.text, font: SVGSurface.textFont, size: CGFloat(t.size), color: t.color.cgColor, at: CGPoint(x: x, y: baseY))
                }
            }
            x += p.width
        }
    }

    static func plainLine(_ text: String, size: Double, color: RGBA) -> CTLine {
        let font = NSFont(name: "PingFang SC", size: size) ?? NSFont.systemFont(ofSize: size)
        let attr = NSAttributedString(string: text, attributes: [
            .font: font, .foregroundColor: color.nsColor, .strokeWidth: -stroke / 10,
        ])
        return CTLineCreateWithAttributedString(attr)
    }
}

#if os(macOS)
/// SwiftUI 里的 LaTeX 预览（和画布使用同一套渲染，支持中文）
struct LatexView: NSViewRepresentable {
    @ObservedObject private var settings = SettingsStore.shared
    var latex: String
    var fontSize: CGFloat = 20
    var color: NSColor = .black
    /// 靠左排（默认居中）
    var leading = false

    final class PreviewView: NSView {
        var latex = ""
        var fontSize: CGFloat = 20
        var color: RGBA = .black
        var leading = false
        override var isFlipped: Bool { false }
        override func draw(_ dirtyRect: NSRect) {
            guard !latex.isEmpty, let ctx = NSGraphicsContext.current?.cgContext else { return }
            MainActor.assumeIsolated {
                let r = LatexRenderer.shared
                let item = r.item(latex, size: fontSize, color: color)
                // 太宽时缩小以适应
                let k = min(1, (bounds.width - 8) / max(item.size.width, 1), (bounds.height - 4) / max(item.size.height, 1))
                ctx.saveGState()
                ctx.translateBy(x: leading ? 0 : bounds.midX - item.size.width * k / 2, y: bounds.midY - item.size.height * k / 2)
                ctx.scaleBy(x: k, y: k)
                r.draw(item, at: .zero, in: ctx)
                ctx.restoreGState()
            }
        }
    }

    func makeNSView(context: Context) -> PreviewView { PreviewView() }

    func updateNSView(_ v: PreviewView, context: Context) {
        v.latex = latex
        v.fontSize = fontSize
        v.color = RGBA(color)
        v.leading = leading
        v.needsDisplay = true
    }
}
#endif
