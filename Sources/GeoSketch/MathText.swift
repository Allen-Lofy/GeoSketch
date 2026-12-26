import AppKit
import SwiftUI

/// 把夹着公式的一段话切开：$…$、\(…\) 为行内公式，$$…$$、\[…\] 为单独一行的公式
enum MathMarkup {
    enum Part: Equatable { case text(String), math(String, display: Bool) }

    static func split(_ s: String) -> [Part] {
        let c = Array(s)
        var out: [Part] = [], text = "", i = 0
        func has(_ t: String, at k: Int) -> Bool { let u = Array(t); return k + u.count <= c.count && Array(c[k..<k + u.count]) == u }
        /// 收尾符号的位置；行内公式不跨行
        func close(_ t: String, from k: Int, inline: Bool) -> Int? {
            var j = k
            while j < c.count {
                if inline, c[j] == "\n" { return nil }
                if has(t, at: j) { return j }
                j += c[j] == "\\" ? 2 : 1
            }
            return nil
        }
        func take(_ open: String, _ end: String, display: Bool) -> Bool {
            guard has(open, at: i), let e = close(end, from: i + open.count, inline: !display) else { return false }
            let tex = String(c[(i + open.count)..<e]), t = tex.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !t.isEmpty else { return false }
            // “$5 和 $6”是钱，不是公式：两头不能有空格，后面不能紧跟数字
            if open == "$" {
                if tex.first!.isWhitespace || tex.last!.isWhitespace { return false }
                if e + 1 < c.count, c[e + 1].isNumber { return false }
            }
            if !text.isEmpty { out.append(.text(text)); text = "" }
            out.append(.math(t, display: display))
            i = e + end.count
            return true
        }
        while i < c.count {
            if c[i] == "`", let e = close("`", from: i + 1, inline: true) {   // 行内代码原样留着
                text += String(c[i...e]); i = e + 1; continue
            }
            if has("\\$", at: i) { text.append("$"); i += 2; continue }
            if take("$$", "$$", display: true) || take("\\[", "\\]", display: true) || take("\\(", "\\)", display: false) || take("$", "$", display: false) { continue }
            text.append(c[i]); i += 1
        }
        if !text.isEmpty { out.append(.text(text)) }
        return out
    }

    /// 短公式里常见的几个命令换成字，读出来不带反斜杠
    private static func spoken(_ t: String) -> String {
        [("\\,", ""), ("\\varepsilon", "ε"), ("\\theta", "θ"), ("\\rho", "ρ"), ("\\vec{n}", "n"), ("\\ldots", "…")].reduce(t) { $0.replacingOccurrences(of: $1.0, with: $1.1) }
    }

    /// 去掉公式记号的原文（旁白、提示用）
    static func plain(_ s: String) -> String {
        split(s).map { if case .math(let t, _) = $0 { return spoken(t) }; if case .text(let t) = $0 { return t }; return "" }.joined()
    }
}

/// 文字里夹公式：公式和文字同一基线，能一起折行。灰色的说明文字用 dim，不要在外面加 .secondary：
/// 公式是图片，半透明的颜色会在图片上叠两次，比文字淡一截，所以这里给公式用不透明的同色
struct MathText: View {
    let source: String
    var size: CGFloat = 13
    /// 文字部分按 Markdown 解释（粗体、斜体、代码）
    var markdown = false
    /// 公式最宽多少，再宽就缩小
    var maxWidth: CGFloat = 300
    var dim = false
    /// 提醒用的颜色（橙、红），盖过 dim
    var tint: Color?
    @Environment(\.colorScheme) private var scheme

    init(_ source: String, size: CGFloat = 13, markdown: Bool = false, maxWidth: CGFloat = 300, dim: Bool = false, tint: Color? = nil) {
        self.source = source; self.size = size; self.markdown = markdown; self.maxWidth = maxWidth; self.dim = dim; self.tint = tint
    }

    var body: some View {
        let parts = MathMarkup.split(source)
        if parts.contains(where: { if case .math = $0 { return true }; return false }) {
            text(parts).foregroundStyle(tint.map(AnyShapeStyle.init) ?? AnyShapeStyle(dim ? .secondary : .primary)).accessibilityLabel(MathMarkup.plain(source))
        } else {
            text(parts).foregroundStyle(tint.map(AnyShapeStyle.init) ?? AnyShapeStyle(dim ? .secondary : .primary))
        }
    }

    private static let mark: Character = "\u{FFFC}"

    private func text(_ parts: [MathMarkup.Part]) -> Text {
        // 先把公式换成占位符，整段再按 Markdown 解释：跨过公式的粗体才不会断
        var plain = "", formulas: [Text] = [], afterBlock = false
        for p in parts {
            switch p {
            case .text(let t):
                // 整行公式自己带换行，原文里紧跟的那个换行不再要
                plain += (afterBlock && t.hasPrefix("\n") ? String(t.dropFirst()) : t).replacingOccurrences(of: String(Self.mark), with: "")
                afterBlock = false
            case .math(let tex, let display):
                guard let f = formula(tex, display: display) else { plain += tex; continue }
                if display, !plain.isEmpty, !plain.hasSuffix("\n") { plain += "\n" }
                formulas.append(f)
                plain.append(Self.mark)
                if display { plain += "\n" }
                afterBlock = display
            }
        }
        while plain.hasSuffix("\n") { plain.removeLast() }
        let all = markdown ? (try? AttributedString(markdown: plain, options: .init(interpretedSyntax: .inlineOnlyPreservingWhitespace))) ?? AttributedString(plain)
                           : AttributedString(plain)
        var out = Text(""), rest = all[all.startIndex..<all.endIndex], n = 0
        while let at = rest.characters.firstIndex(of: Self.mark), n < formulas.count {
            out = out + Text(AttributedString(rest[..<at])) + formulas[n]
            n += 1
            rest = rest[rest.characters.index(after: at)...]
        }
        return out + Text(AttributedString(rest))
    }

    /// 和 .primary / .secondary 看上去一样深的不透明颜色
    private var ink: Color {
        if let tint { return tint }
        switch (scheme, dim) {
        case (.dark, false): return Color(white: 0.87)
        case (.dark, true): return Color(white: 0.62)
        case (_, false): return Color(white: 0.15)
        case (_, true): return Color(white: 0.5)
        }
    }

    private func formula(_ tex: String, display: Bool) -> Text? {
        guard let (image, below) = MathImages.image(tex, size: size * 1.12, display: display, maxWidth: maxWidth) else { return nil }
        return Text(Image(nsImage: image).renderingMode(.template)).foregroundColor(ink).baselineOffset(-below)
    }
}

/// 分段选择器的一格。系统的分段控件只认纯文字或一张图，夹公式的先整格画成图，颜色由控件决定
struct MathSegment: View {
    let source: String
    init(_ source: String) { self.source = source }

    var body: some View {
        if let i = Self.image(source) { Image(nsImage: i).accessibilityLabel(MathMarkup.plain(source)) } else { Text(MathMarkup.plain(source)) }
    }

    private static var cache: [String: NSImage] = [:]
    private static func image(_ s: String) -> NSImage? {
        guard s.contains("$") else { return nil }
        if let i = cache[s] { return i }
        let r = ImageRenderer(content: MathText(s).fixedSize().environment(\.colorScheme, .light))
        r.scale = 3
        #if os(iOS)
        let image = r.uiImage?.withRenderingMode(.alwaysTemplate)
        #else
        let image = r.nsImage
        image?.isTemplate = true
        #endif
        cache[s] = image
        return image
    }
}

/// 公式图片（只有形状，颜色由文字决定）
@MainActor
private enum MathImages {
    private static var cache: [String: (NSImage, CGFloat)] = [:]

    static func image(_ tex: String, size: CGFloat, display: Bool, maxWidth: CGFloat) -> (NSImage, CGFloat)? {
        let key = "\(display)|\(size)|\(maxWidth)|\(tex)"
        if let hit = cache[key] { return hit }
        let r = LatexRenderer.shared, item = r.item(tex, size: size, color: .black, display: display)
        guard item.errorText == nil, item.size.width > 0, item.size.height > 0 else { return nil }
        let k = min(1, maxWidth / item.size.width), pad: CGFloat = 1
        let s = CGSize(width: ceil(item.size.width * k) + 2 * pad, height: ceil(item.size.height * k) + 2 * pad)
        let image = NSImage(size: s, flipped: false) { _ in
            guard let ctx = NSGraphicsContext.current?.cgContext else { return false }
            MainActor.assumeIsolated {
                ctx.saveGState()
                ctx.translateBy(x: pad, y: pad)
                ctx.scaleBy(x: k, y: k)
                r.draw(item, at: .zero, in: ctx)
                ctx.restoreGState()
            }
            return true
        }
        if cache.count > 600 { cache.removeAll() }
        cache[key] = (image, item.baseline * k + pad)
        return (image, item.baseline * k + pad)
    }
}
