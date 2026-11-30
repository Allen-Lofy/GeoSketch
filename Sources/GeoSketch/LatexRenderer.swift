import AppKit
import SwiftUI
import SwiftMath
import GeoKernel

/// 用 SwiftMath 排版 LaTeX，并直接画进任意 CGContext（屏幕 / PDF / PNG 都是矢量绘制）。
/// SwiftMath 的数学字体没有中文字形，所以中文片段单独用系统字体排版，再按基线拼接。
@MainActor
final class LatexRenderer {
    static let shared = LatexRenderer()

    struct Key: Hashable {
        let latex: String
        let size: Double
        let color: RGBA
        let display: Bool
    }

    /// 一段排版结果：数学公式或普通文字
    struct Piece {
        enum Content {
            case math(MTMathUILabel)
            case text(CTLine)
        }
        let content: Content
        let width: CGFloat
        /// 基线以上 / 以下的高度
        let above: CGFloat
        let below: CGFloat
    }

    final class Item {
        let pieces: [Piece]
        let size: CGSize
        let baseline: CGFloat
        let errorText: String?

        init(pieces: [Piece], errorText: String?) {
            self.pieces = pieces
            self.errorText = errorText
            let below = pieces.map(\.below).max() ?? 0
            let above = pieces.map(\.above).max() ?? 0
            baseline = below
            size = CGSize(width: pieces.reduce(0) { $0 + $1.width }, height: above + below)
        }
    }

    private var cache: [Key: Item] = [:]

    func item(_ latex: String, size: Double, color: RGBA, display: Bool = false) -> Item {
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
            item = Item(pieces: pieces, errorText: nil)
        }
        cache[key] = item
        return item
    }

    private func mathPiece(_ src: String, size: Double, color: RGBA, display: Bool) -> Result<Piece, NSError> {
        let label = MTMathUILabel()
        label.labelMode = display ? .display : .text
        label.textAlignment = .left
        label.displayErrorInline = false
        label.fontSize = size
        label.textColor = color.nsColor
        label.latex = src
        if let err = label.error { return .failure(err) }
        let s = label.fittingSize
        label.frame = CGRect(origin: .zero, size: s)
        label.layout()
        // layout() 把公式的基线放在 y = textY 处
        var baseline: CGFloat = 0
        if let d = label.displayList {
            let h = max(d.ascent + d.descent, CGFloat(size) / 2)
            baseline = (s.height - h) / 2 + d.descent
        }
        return .success(Piece(content: .math(label), width: s.width, above: s.height - baseline, below: baseline))
    }

    private func textPiece(_ s: String, size: Double, color: RGBA) -> Piece {
        let line = Self.plainLine(s, size: size, color: color)
        var ascent: CGFloat = 0, descent: CGFloat = 0, leading: CGFloat = 0
        let w = CTLineGetTypographicBounds(line, &ascent, &descent, &leading)
        return Piece(content: .text(line), width: CGFloat(w), above: ascent, below: descent)
    }

    /// 在 origin（左下角）处绘制
    func draw(_ item: Item, at origin: CGPoint, in ctx: CGContext) {
        // SwiftMath 的分数线、根号线用 NSBezierPath.stroke() 画，画进的是“当前” NSGraphicsContext，
        // 而不是传入的 ctx。导出 PDF / PNG、缩略图时两者不同，分数线会丢失，所以临时切换当前上下文。
        let previous = NSGraphicsContext.current
        NSGraphicsContext.current = NSGraphicsContext(cgContext: ctx, flipped: false)
        defer { NSGraphicsContext.current = previous }
        ctx.saveGState()
        ctx.textMatrix = .identity
        var x = origin.x
        let baseY = origin.y + item.baseline
        for p in item.pieces {
            switch p.content {
            case .math(let label):
                if let display = label.displayList {
                    ctx.saveGState()
                    ctx.translateBy(x: x, y: baseY - p.below)
                    display.draw(ctx)
                    ctx.restoreGState()
                }
            case .text(let line):
                ctx.textPosition = CGPoint(x: x, y: baseY)
                CTLineDraw(line, ctx)
            }
            x += p.width
        }
        ctx.restoreGState()
    }

    static func plainLine(_ text: String, size: Double, color: RGBA) -> CTLine {
        let font = NSFont(name: "PingFang SC", size: size) ?? NSFont.systemFont(ofSize: size)
        let attr = NSAttributedString(string: text, attributes: [
            .font: font, .foregroundColor: color.nsColor,
        ])
        return CTLineCreateWithAttributedString(attr)
    }

    // MARK: - 中英混排切分

    enum Segment: Equatable {
        case math(String)
        case text(String)
    }

    static func isCJK(_ c: Character) -> Bool {
        c.unicodeScalars.contains { s in
            switch s.value {
            case 0x2E80...0x9FFF, 0xF900...0xFAFF, 0xFF00...0xFFEF, 0x3000...0x303F, 0x20000...0x2FA1F: return true
            default: return false
            }
        }
    }

    /// 把 LaTeX 切成“公式片段”和“中文片段”。
    /// 先把含中文的 \text{...} 拆开，再在顶层按中文切分；若中文出现在花括号内部（如 \frac{中}{文}），整体按公式处理。
    static func segments(_ latex: String) -> [Segment] {
        guard latex.contains(where: isCJK) else { return [.math(latex)] }

        // 1. \text{含中文} → 拆成 中文 / \text{非中文}
        var s = ""
        var rest = Substring(latex)
        while let r = rest.range(of: "\\text{") {
            s += rest[..<r.lowerBound]
            let after = rest[r.upperBound...]
            guard let close = after.firstIndex(of: "}") , !after[..<close].contains("{") else {
                s += rest[r.lowerBound..<r.upperBound]
                rest = after
                continue
            }
            let inner = after[..<close]
            if inner.contains(where: isCJK) {
                // 中文原样保留（下一步会切出来），其余部分仍用 \text 包住
                var buf = ""
                func flush() { if !buf.isEmpty { s += "\\text{\(buf)}"; buf = "" } }
                for ch in inner {
                    if isCJK(ch) { flush(); s.append(ch) } else { buf.append(ch) }
                }
                flush()
            } else {
                s += "\\text{" + inner + "}"
            }
            rest = after[after.index(after: close)...]
        }
        s += rest

        // 2. 顶层按中文切分
        var out: [Segment] = []
        var math = "", text = ""
        var depth = 0
        for ch in s {
            if isCJK(ch) && depth == 0 {
                if !math.isEmpty { out.append(.math(math)); math = "" }
                text.append(ch)
            } else {
                if !text.isEmpty { out.append(.text(text)); text = "" }
                if ch == "{" { depth += 1 }
                if ch == "}" { depth = max(0, depth - 1) }
                math.append(ch)
            }
        }
        if !math.isEmpty { out.append(.math(math)) }
        if !text.isEmpty { out.append(.text(text)) }
        // 去掉只剩空白的公式片段之间多余的空格，避免 SwiftMath 解析空串
        return out.filter {
            if case .math(let m) = $0 { return !m.trimmingCharacters(in: .whitespaces).isEmpty }
            return true
        }
    }
}

/// SwiftUI 里的 LaTeX 预览（和画布使用同一套渲染，支持中文）
struct LatexView: NSViewRepresentable {
    var latex: String
    var fontSize: CGFloat = 20
    var color: NSColor = .black

    final class PreviewView: NSView {
        var latex = ""
        var fontSize: CGFloat = 20
        var color: RGBA = .black
        override var isFlipped: Bool { false }
        override func draw(_ dirtyRect: NSRect) {
            guard !latex.isEmpty, let ctx = NSGraphicsContext.current?.cgContext else { return }
            MainActor.assumeIsolated {
                let r = LatexRenderer.shared
                let item = r.item(latex, size: fontSize, color: color)
                // 太宽时缩小以适应
                let k = min(1, (bounds.width - 8) / max(item.size.width, 1), (bounds.height - 4) / max(item.size.height, 1))
                ctx.saveGState()
                ctx.translateBy(x: bounds.midX - item.size.width * k / 2, y: bounds.midY - item.size.height * k / 2)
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
        v.needsDisplay = true
    }
}
