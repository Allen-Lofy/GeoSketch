import Foundation
import GeoKernel

extension LatexRenderer {
    /// 只随已保存的设置更新。先展开，再按中文切分；TikZ 直接调用 segments 保留宏名。
    static var macros = LatexMacros("")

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
    static func segments(_ source: String) -> [Segment] {
        // 旧画板和纯 LaTeX 输入也走同一套符号转换，预览、画布、导出保持一致。
        let latex = MathFieldLatex.standardSymbols(source)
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
        // 去掉只剩空白的公式片段之间多余的空格，避免排版空串
        return out.filter {
            if case .math(let m) = $0 { return !m.trimmingCharacters(in: .whitespaces).isEmpty }
            return true
        }
    }
}
