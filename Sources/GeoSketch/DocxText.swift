import Foundation
import GeoKernel

/// 从 Word 文档里读题目：文字、公式（转成 LaTeX，写在 $…$ 里）、自动编号和图片，再按题号分开
enum DocxText {
    struct Problem: Equatable {
        /// 标签页上的名字：第 3 题、例 1……
        var title: String
        var text: String
        /// 题里的图片（文件里的原样，可能是 EMF、WMF 这类用不了的）
        var pictures: [Data]
    }
    struct Result {
        var problems: [Problem]
        /// MathType 这类公式是嵌入对象，读不出来，原处写着〔公式〕
        var lostFormulas: Int
    }

    static let formulaMark = "〔公式〕"

    static func read(_ data: Data) throws -> Result {
        let files = try Docx.files(data)
        guard let doc = files["word/document.xml"], let body = try? MiniXML.parse(String(decoding: doc, as: UTF8.self)).find("w:body") else { throw Docx.Invalid() }
        var r = Reader(numbering: files["word/numbering.xml"].flatMap { try? MiniXML.parse(String(decoding: $0, as: UTF8.self)) })
        r.blocks(body)
        let rels = files["word/_rels/document.xml.rels"].flatMap { try? MiniXML.parse(String(decoding: $0, as: UTF8.self)) }
        var target: [String: String] = [:]
        for x in rels?.all("Relationship") ?? [] {
            guard let id = x["Id"], let t = x["Target"], x["TargetMode"] != "External" else { continue }
            target[id] = t.hasPrefix("/") ? String(t.dropFirst()) : "word/" + t
        }
        func pictures(_ ids: [String]) -> [Data] { ids.compactMap { target[$0].flatMap { files[$0] } } }
        let problems = split(r.lines).map { Problem(title: $0.title, text: $0.text, pictures: pictures($0.pictures)) }
        return Result(problems: problems.filter { !$0.text.isEmpty || !$0.pictures.isEmpty }, lostFormulas: r.lostFormulas)
    }

    // MARK: 读段落

    struct Line: Equatable { var text = "", pictures: [String] = [] }

    private struct Reader {
        var lines: [Line] = [], lostFormulas = 0
        private var line = Line()
        /// numId → 每一级的写法
        private var levels: [String: [String: (format: String, text: String, start: Int)]] = [:]
        private var abstract: [String: String] = [:]
        private var counts: [String: [Int: Int]] = [:]

        init(numbering: MiniXMLNode?) {
            guard let numbering else { return }
            var defs: [String: [String: (format: String, text: String, start: Int)]] = [:]
            for a in numbering.all("w:abstractNum") {
                var l: [String: (format: String, text: String, start: Int)] = [:]
                for v in a.all("w:lvl") {
                    l[v["w:ilvl"] ?? "0"] = (v.first("w:numFmt")?["w:val"] ?? "decimal", v.first("w:lvlText")?["w:val"] ?? "", v.first("w:start")?["w:val"].flatMap(Int.init) ?? 1)
                }
                defs[a["w:abstractNumId"] ?? ""] = l
            }
            for n in numbering.all("w:num") {
                guard let id = n["w:numId"], let a = n.first("w:abstractNumId")?["w:val"] else { continue }
                levels[id] = defs[a]
                // 改了起始数的另起一套，其余的共用同一套编号
                abstract[id] = n.all("w:lvlOverride").contains { $0.first("w:startOverride") != nil } ? "num" + id : a
                for o in n.all("w:lvlOverride") {
                    if let l = o["w:ilvl"], let s = o.first("w:startOverride")?["w:val"].flatMap(Int.init) { levels[id]?[l]?.start = s }
                }
            }
        }

        mutating func blocks(_ n: MiniXMLNode) {
            for c in n.children {
                switch c.name {
                case "w:p": paragraph(c)
                case "w:tbl":
                    for row in c.all("w:tr") {
                        var cells = Line(), first = true
                        for cell in row.all("w:tc") {
                            let kept = lines
                            lines = []
                            blocks(cell)
                            let t = lines.map(\.text).filter { !$0.isEmpty }.joined(separator: " ")
                            cells.pictures += lines.flatMap(\.pictures)
                            lines = kept
                            cells.text += (first ? "" : "　　") + t
                            first = false
                        }
                        lines.append(cells)
                    }
                case "w:sdt", "w:sdtContent", "w:ins", "w:customXml", "w:smartTag": blocks(c)
                default: break
                }
            }
        }

        private mutating func paragraph(_ p: MiniXMLNode) {
            line = Line()
            if let n = p.first("w:pPr")?.first("w:numPr"), let id = n.first("w:numId")?["w:val"], id != "0" {
                line.text = number(id, n.first("w:ilvl")?["w:val"].flatMap(Int.init) ?? 0)
            }
            inline(p)
            lines.append(line)
        }

        private mutating func number(_ id: String, _ level: Int) -> String {
            guard let l = levels[id], let me = l["\(level)"], me.format != "bullet", me.format != "none" else { return "" }
            let key = abstract[id] ?? id
            var c = counts[key] ?? [:]
            c[level] = c[level].map { $0 + 1 } ?? me.start
            for k in c.keys where k > level { c[k] = nil }
            counts[key] = c
            var out = me.text
            for k in 0...min(max(level, 0), 8) {
                guard let d = l["\(k)"] else { continue }
                out = out.replacingOccurrences(of: "%\(k + 1)", with: Self.shown(c[k] ?? d.start, d.format))
            }
            return out.isEmpty ? "" : out + " "
        }

        private static func shown(_ n: Int, _ format: String) -> String {
            switch format {
            case "upperLetter", "lowerLetter":
                guard (1...26).contains(n) else { return "\(n)" }
                let s = String(UnicodeScalar(UInt8(64 + n)))
                return format == "upperLetter" ? s : s.lowercased()
            case "decimalEnclosedCircle", "decimalEnclosedCircleChinese":
                return (1...20).contains(n) ? String(UnicodeScalar(UInt32(0x2460 + n - 1))!) : "\(n)"
            case "chineseCounting", "chineseCountingThousand", "japaneseCounting", "taiwaneseCountingThousand", "ideographTraditional":
                let d = Array("零一二三四五六七八九")
                guard (1...99).contains(n) else { return "\(n)" }
                if n < 10 { return String(d[n]) }
                return (n < 20 ? "" : String(d[n / 10])) + "十" + (n % 10 == 0 ? "" : String(d[n % 10]))
            case "upperRoman", "lowerRoman":
                guard (1...39).contains(n) else { return "\(n)" }
                let s = String(repeating: "X", count: n / 10) + ["", "I", "II", "III", "IV", "V", "VI", "VII", "VIII", "IX"][n % 10]
                return format == "upperRoman" ? s : s.lowercased()
            default: return "\(n)"
            }
        }

        private mutating func inline(_ n: MiniXMLNode) {
            for c in n.children {
                switch c.name {
                case "w:r": run(c)
                case "m:oMath": formula(c, display: false)
                case "m:oMathPara": for m in c.all("m:oMath") { formula(m, display: true) }
                // 删掉的（修订）、批注、段落格式都不要
                case "w:del", "w:moveFrom", "w:pPr", "w:rPr": break
                default: inline(c)
                }
            }
        }

        private mutating func formula(_ m: MiniXMLNode, display: Bool) {
            let t = OMML.latex(m).trimmingCharacters(in: .whitespaces)
            guard !t.isEmpty else { return }
            // 挨着的两个公式中间要隔开，不然 $a$$b$ 会读错
            if line.text.hasSuffix("$") { line.text += " " }
            line.text += display ? "$$\(t)$$" : "$\(t)$"
        }

        private mutating func run(_ r: MiniXMLNode) {
            let align = r.first("w:rPr")?.first("w:vertAlign")?["w:val"]
            let script = align == "superscript" ? "^" : align == "subscript" ? "_" : nil
            if r.first("w:rPr")?.first("w:vanish").map({ $0["w:val"] != "0" && $0["w:val"] != "false" }) == true { return }
            for c in r.children {
                switch c.name {
                case "w:t": add(c.text, script)
                case "w:tab": line.text += "　　"
                case "w:br", "w:cr": if c["w:type"] == nil || c["w:type"] == "textWrapping" { line.text += "\n" }
                case "w:noBreakHyphen": line.text += "-"
                case "w:sym": line.text += Self.symbol(c["w:char"])
                default: object(c)
                }
            }
        }

        /// 上标、下标（x²、H₂O 这样直接设格式的）连同前面的一个字母写成公式
        private mutating func add(_ t: String, _ script: String?) {
            let safe = t.replacingOccurrences(of: "$", with: "\\$")
            guard let script, !t.trimmingCharacters(in: .whitespaces).isEmpty else { line.text += safe; return }
            let up = "\(script){\(OMML.text(t).trimmingCharacters(in: .whitespaces))}"
            if line.text.hasSuffix("$"), !line.text.hasSuffix("\\$"), !line.text.hasSuffix("$$") { line.text.removeLast(); line.text += up + "$"; return }
            var base = ""
            if let c = line.text.last, c.isASCII, c.isLetter || c.isNumber || c == ")" { base = String(c); line.text.removeLast() }
            line.text += "$" + base + up + "$"
        }

        /// 图片、嵌入的公式
        private mutating func object(_ n: MiniXMLNode) {
            switch n.name {
            case "w:object":
                if let id = n.find("o:OLEObject")?["ProgID"], ["equation", "mathtype", "wpsequation"].contains(where: id.lowercased().hasPrefix) {
                    line.text += DocxText.formulaMark
                    lostFormulas += 1
                    return
                }
                n.children.forEach { object($0) }
            case "a:blip": if let id = n["r:embed"] { line.pictures.append(id) }
            case "v:imagedata": if let id = n["r:id"] { line.pictures.append(id) }
            case "w:txbxContent": break   // 图里文本框的字
            case "mc:AlternateContent":
                let before = line
                if let c = n.first("mc:Choice") { object(c) }
                if line == before, let f = n.first("mc:Fallback") { object(f) }
            default: n.children.forEach { object($0) }
            }
        }

        /// Symbol 字体里的字符
        private static func symbol(_ hex: String?) -> String {
            guard let hex, let v = UInt32(hex, radix: 16) else { return "" }
            let map: [UInt32: String] = [0x44: "△", 0xD0: "∠", 0x5E: "⊥", 0xB0: "°", 0xB4: "×", 0xB8: "÷", 0xA3: "≤", 0xB3: "≥", 0xB9: "≠", 0xB1: "±", 0x70: "π", 0x61: "α", 0x62: "β", 0x71: "θ",
                                         0xCE: "∈", 0xC7: "∩", 0xC8: "∪", 0xC6: "∅", 0xA5: "∞", 0x5C: "∴", 0xD7: "·", 0xDE: "⇒", 0xDB: "⇔", 0xBB: "≈"]
            return map[v & 0xFF] ?? ""
        }
    }

    // MARK: 按题分开

    private enum Mark { case none, section, word(String), number(Int) }

    private static func mark(_ s: String) -> Mark {
        let t = Array(s.drop { $0.isWhitespace })
        guard let first = t.first else { return .none }
        // 一、选择题
        if "一二三四五六七八九十".contains(first), let i = t.firstIndex(where: { !"一二三四五六七八九十".contains($0) }), i <= 3, "、.．".contains(t[i]) { return .section }
        // 例 1、【例1】、变式 2、第 3 题
        var k = "【[（(".contains(first) ? 1 : 0
        for w in ["例题", "例", "变式", "练习", "第"] where t[k...].starts(with: Array(w)) {
            var j = k + w.count
            while j < t.count, t[j].isWhitespace { j += 1 }
            var digits = ""
            while j < t.count, digits.count < 6, t[j].isASCII, t[j].isNumber || t[j] == "-" { digits.append(t[j]); j += 1 }
            guard !digits.isEmpty else { continue }
            if w == "第" {
                while j < t.count, t[j].isWhitespace { j += 1 }
                guard j < t.count, t[j] == "题" else { continue }
                return .word("第 \(digits) 题")
            }
            return .word("\(w == "例题" ? "例" : w) \(digits)")
        }
        k = 0
        var digits = ""
        while k < t.count, digits.count < 4, t[k].isASCII, t[k].isNumber { digits.append(t[k]); k += 1 }
        guard let n = Int(digits), n > 0, k < t.count, ".．、,，".contains(t[k]) else { return .none }
        // 3.14 不是题号
        if k + 1 < t.count, t[k] == "." || t[k] == ",", t[k + 1].isNumber { return .none }
        return .number(n)
    }

    /// 题号要一个接一个：解答里另起的“1. 2.”不会被当成新的题。没有题号就整篇是一道
    static func split(_ lines: [Line]) -> [(title: String, text: String, pictures: [String])] {
        var out: [(title: String, lines: [Line])] = [], open = false, last: Int?, words = false, newSection = true
        for l in lines {
            switch mark(l.text) {
            case .section:
                open = false; newSection = true
                continue
            case .word(let w):
                out.append((w, [l])); open = true; words = true; newSection = false; last = nil
                continue
            case .number(let n) where words ? newSection || last.map({ n == $0 + 1 }) == true : last == nil || n == last! + 1 || (newSection && n == 1):
                out.append(("第 \(n) 题", [l])); open = true; last = n; newSection = false
                continue
            default: break
            }
            if open { out[out.count - 1].lines.append(l) }
        }
        if out.isEmpty { out = [("", lines)] }
        return out.map { p in
            var t = p.lines.map(\.text)
            // 多余的空行
            t = t.enumerated().filter { i, s in !(s.allSatisfy(\.isWhitespace) && (i == 0 || t[i - 1].allSatisfy(\.isWhitespace))) }.map(\.element)
            let text = t.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
            return (p.title.isEmpty ? "题目" : p.title, text, p.lines.flatMap(\.pictures))
        }
    }
}

/// Word 自带公式（OMML）→ LaTeX
enum OMML {
    static func latex(_ n: MiniXMLNode) -> String { n.children.map(node).joined() }

    private static func part(_ n: MiniXMLNode, _ name: String) -> String { n.first(name).map(latex)?.trimmingCharacters(in: .whitespaces) ?? "" }
    private static func value(_ n: MiniXMLNode, _ props: String, _ key: String) -> String? { n.first(props)?.first(key).map { $0["m:val"] ?? "" } }
    private static func on(_ v: String?) -> Bool { v.map { !["0", "off", "false"].contains($0) } ?? false }
    /// 作底数：不止一个字符就括起来
    private static func base(_ s: String) -> String { s.count == 1 || s.hasPrefix("\\") && s.dropFirst().allSatisfy(\.isLetter) ? s : "{\(s)}" }

    private static func node(_ n: MiniXMLNode) -> String {
        switch n.name {
        case "m:r":
            let t = n.children.filter { $0.name == "m:t" || $0.name == "w:t" }.map(\.text).joined()
            return on(value(n, "m:rPr", "m:nor").map { $0.isEmpty ? "1" : $0 }) ? "\\text{\(t.filter { !"{}\\$%#&_^".contains($0) })}" : text(t)
        case "m:f":
            let a = part(n, "m:num"), b = part(n, "m:den")
            switch value(n, "m:fPr", "m:type") {
            case "noBar": return "\\binom{\(a)}{\(b)}"
            case "lin", "skw": return "\(base(a))/\(base(b))"
            default: return "\\frac{\(a)}{\(b)}"
            }
        case "m:sSup": return base(part(n, "m:e")) + "^{\(part(n, "m:sup"))}"
        case "m:sSub": return base(part(n, "m:e")) + "_{\(part(n, "m:sub"))}"
        case "m:sSubSup": return base(part(n, "m:e")) + "_{\(part(n, "m:sub"))}^{\(part(n, "m:sup"))}"
        case "m:sPre": return "{}_{\(part(n, "m:sub"))}^{\(part(n, "m:sup"))}" + part(n, "m:e")
        case "m:rad":
            let d = part(n, "m:deg")
            return "\\sqrt" + (d.isEmpty ? "" : "[\(d)]") + "{\(part(n, "m:e"))}"
        case "m:nary":
            let ops = ["∑": "\\sum", "∏": "\\prod", "∫": "\\int", "∬": "\\iint", "∭": "\\iiint", "∮": "\\oint", "⋃": "\\bigcup", "⋂": "\\bigcap"]
            var s = ops[value(n, "m:naryPr", "m:chr") ?? "∫"] ?? "\\int"
            let a = part(n, "m:sub"), b = part(n, "m:sup")
            if !a.isEmpty { s += "_{\(a)}" }
            if !b.isEmpty { s += "^{\(b)}" }
            return s + " " + part(n, "m:e")
        case "m:d":
            func bracket(_ v: String?, _ d: String) -> String {
                switch v ?? d {
                case "": return "."
                case "{": return "\\{"
                case "}": return "\\}"
                case "|", "∣": return "|"
                case "‖": return "\\|"
                case "〈", "⟨": return "\\langle "
                case "〉", "⟩": return "\\rangle "
                case "⌊": return "\\lfloor "
                case "⌋": return "\\rfloor "
                case let c: return c
                }
            }
            let sep = value(n, "m:dPr", "m:sepChr") ?? "|"
            let inner = n.all("m:e").map(latex).joined(separator: sep)
            return "\\left" + bracket(value(n, "m:dPr", "m:begChr"), "(") + inner + "\\right" + bracket(value(n, "m:dPr", "m:endChr"), ")")
        case "m:func":
            return part(n, "m:fName") + " " + part(n, "m:e")
        case "m:limLow", "m:limUpp":
            let e = part(n, "m:e"), l = part(n, "m:lim"), low = n.name == "m:limLow"
            if ["\\lim", "\\max", "\\min", "\\sup", "\\inf"].contains(e) { return "\(e)\(low ? "_" : "^"){\(l)}" }
            return "\\\(low ? "underset" : "overset"){\(l)}{\(e)}"
        case "m:acc":
            let e = part(n, "m:e"), wide = e.count > 1
            switch value(n, "m:accPr", "m:chr") ?? "\u{302}" {
            case "\u{20D7}", "→", "\u{20D1}": return wide ? "\\overrightarrow{\(e)}" : "\\vec{\(e)}"
            case "\u{305}", "\u{304}", "¯": return "\\overline{\(e)}"
            case "\u{303}": return "\\widetilde{\(e)}"
            case "\u{307}": return "\\dot{\(e)}"
            case "\u{308}": return "\\ddot{\(e)}"
            case "⏜", "\u{311}": return "\\overset{\\frown}{\(e)}"
            default: return "\\widehat{\(e)}"
            }
        case "m:bar": return (value(n, "m:barPr", "m:pos") == "top" ? "\\overline" : "\\underline") + "{\(part(n, "m:e"))}"
        case "m:groupChr":
            let e = part(n, "m:e")
            switch value(n, "m:groupChrPr", "m:chr") ?? "⏟" {
            case "→": return "\\overrightarrow{\(e)}"
            case "⏞": return "\\overbrace{\(e)}"
            case "⏜", "⌒": return "\\overset{\\frown}{\(e)}"
            default: return "\\underbrace{\(e)}"
            }
        case "m:eqArr": return "\\begin{aligned}" + n.all("m:e").map { rows($0) }.joined(separator: "\\\\") + "\\end{aligned}"
        case "m:m":
            return "\\begin{matrix}" + n.all("m:mr").map { $0.all("m:e").map(latex).joined(separator: "&") }.joined(separator: "\\\\") + "\\end{matrix}"
        case "m:borderBox": return "\\boxed{\(part(n, "m:e"))}"
        case let s where s.hasSuffix("Pr"): return ""
        default: return latex(n)   // m:box、m:phant、w:ins……
        }
    }
    /// 方程组里的 & 是对齐的位置
    private static func rows(_ e: MiniXMLNode) -> String { latex(e).replacingOccurrences(of: "\\&", with: "&") }

    private static let functions: Set<String> = ["sin", "cos", "tan", "cot", "sec", "csc", "arcsin", "arccos", "arctan", "ln", "log", "lg", "exp", "lim", "max", "min", "sup", "inf"]
    private static let symbols: [Character: String] = [
        "α": "\\alpha", "β": "\\beta", "γ": "\\gamma", "δ": "\\delta", "ε": "\\varepsilon", "ϵ": "\\epsilon", "ζ": "\\zeta", "η": "\\eta", "θ": "\\theta", "λ": "\\lambda", "μ": "\\mu", "ξ": "\\xi", "π": "\\pi",
        "ρ": "\\rho", "σ": "\\sigma", "τ": "\\tau", "φ": "\\varphi", "ϕ": "\\phi", "χ": "\\chi", "ψ": "\\psi", "ω": "\\omega", "Γ": "\\Gamma", "Δ": "\\Delta", "Θ": "\\Theta", "Λ": "\\Lambda", "Σ": "\\Sigma", "Φ": "\\Phi", "Ω": "\\Omega",
        "×": "\\times", "÷": "\\div", "·": "\\cdot", "⋅": "\\cdot", "∙": "\\cdot", "±": "\\pm", "∓": "\\mp", "≤": "\\le", "⩽": "\\leqslant", "≥": "\\ge", "⩾": "\\geqslant", "≠": "\\ne", "≈": "\\approx", "≡": "\\equiv", "∽": "\\sim", "∼": "\\sim", "≌": "\\cong", "≅": "\\cong",
        "⊥": "\\perp", "∥": "\\parallel", "∠": "\\angle", "△": "\\triangle", "∆": "\\Delta", "⊙": "\\odot", "°": "^{\\circ}", "′": "'", "″": "''", "∈": "\\in", "∉": "\\notin", "⊂": "\\subset", "⊆": "\\subseteq", "⊊": "\\subsetneqq", "⫋": "\\subsetneqq",
        "∪": "\\cup", "∩": "\\cap", "∅": "\\varnothing", "∞": "\\infty", "∀": "\\forall", "∃": "\\exists", "¬": "\\neg", "∧": "\\land", "∨": "\\lor", "→": "\\to", "⇒": "\\Rightarrow", "⇔": "\\Leftrightarrow", "⟹": "\\Rightarrow", "⟺": "\\Leftrightarrow",
        "∵": "\\because", "∴": "\\therefore", "⋯": "\\cdots", "…": "\\cdots", "∂": "\\partial", "∇": "\\nabla", "−": "-", "–": "-", "∣": "\\mid", "ℝ": "\\mathbb{R}", "ℕ": "\\mathbb{N}", "ℤ": "\\mathbb{Z}", "ℚ": "\\mathbb{Q}", "ℂ": "\\mathbb{C}", "ℎ": "h",
        "%": "\\%", "#": "\\#", "&": "\\&", "_": "\\_", "{": "\\{", "}": "\\}", "$": "\\$", "\\": "\\backslash", "~": "\\sim", "√": "\\surd",
    ]

    /// 公式里的一段字
    static func text(_ raw: String) -> String {
        let s = Array(String(String.UnicodeScalarView(raw.unicodeScalars.map(plain))))
        var out = "", i = 0
        while i < s.count {
            let c = s[i]
            if c.isASCII, c.isLetter {
                var w = ""
                while i < s.count, s[i].isASCII, s[i].isLetter { w.append(s[i]); i += 1 }
                out += functions.contains(w) ? "\\" + w + " " : named(w)
                continue
            }
            if let t = symbols[c] {
                out += t
                // \pi 后面紧跟字母会连成别的命令
                if t.last!.isLetter, t.hasPrefix("\\"), i + 1 < s.count, s[i + 1].isASCII, s[i + 1].isLetter { out += " " } else if t.last!.isLetter, t.hasPrefix("\\"), i + 1 == s.count { out += " " }
                i += 1
                continue
            }
            // 汉字和中文标点
            if !c.isASCII, c.unicodeScalars.first!.value >= 0x2E80 {
                var w = ""
                while i < s.count, !s[i].isASCII, s[i].unicodeScalars.first!.value >= 0x2E80, symbols[s[i]] == nil { w.append(s[i]); i += 1 }
                out += "\\text{\(w)}"
                continue
            }
            out.append(c)
            i += 1
        }
        return out
    }

    /// 连着写的 acosB、sinA：把函数名分出来
    private static func named(_ w: String) -> String {
        for f in ["arcsin", "arccos", "arctan", "sin", "cos", "tan", "cot", "log", "ln", "lg"] {
            guard let r = w.range(of: f) else { continue }
            return named(String(w[..<r.lowerBound])) + "\\" + f + " " + named(String(w[r.upperBound...]))
        }
        return w
    }

    /// Word 的公式字母是专门的斜体、粗体字符：换回普通的
    private static func plain(_ u: UnicodeScalar) -> UnicodeScalar {
        let v = u.value
        switch v {
        case 0x1D400..<0x1D6A4:
            let k = (v - 0x1D400) % 52
            return UnicodeScalar(k < 26 ? 65 + k : 97 + k - 26)!
        case 0x1D6A8..<0x1D7CA:
            let k = (v - 0x1D6A8) % 58
            if k < 25 { return UnicodeScalar(0x391 + k)! }
            if k == 25 { return "∇" }
            if k < 51 { return UnicodeScalar(0x3B1 + k - 26)! }
            return ["∂", "ϵ", "θ", "κ", "ϕ", "ρ", "π"][Int(k - 51)]
        case 0x1D7CE..<0x1D800: return UnicodeScalar(48 + (v - 0x1D7CE) % 10)!
        case 0xFF01...0xFF5E where v != 0xFF0C: return UnicodeScalar(v - 0xFEE0)!   // 全角的数字、括号
        default: return u
        }
    }
}
