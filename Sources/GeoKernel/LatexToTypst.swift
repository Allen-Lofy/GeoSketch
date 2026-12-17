import Foundation

// MARK: - LaTeX 公式 → Typst 数学写法（导出 CeTZ 时用）
//
// 标注里常见的写法都能转：分式、根号、上下标、希腊字母、关系符、上划线 / 向量箭头、∠、△、度数……
// Typst 数学里连写的字母是一个变量名（AB 会被当成名为 AB 的变量），所以逐个字母隔开写成 A B。
// 认不出来的命令照原样留下名字，并记进 unknown，导出窗口里提示。

public enum LatexToTypst {
    public struct Result: Equatable {
        public var typst: String
        public var unknown: [String]
    }

    private static let symbols: [String: String] = [
        "dag": "†", "dagger": "†", "ddag": "‡", "ddagger": "‡",
        "cdot": "dot", "times": "times", "div": "div", "pm": "plus.minus", "mp": "minus.plus",
        "le": "<=", "leq": "<=", "ge": ">=", "geq": ">=", "ne": "!=", "neq": "!=", "approx": "approx", "equiv": "equiv",
        "infty": "infinity", "to": "->", "rightarrow": "->", "leftarrow": "<-", "Rightarrow": "=>", "Leftarrow": "arrow.l.double",
        "Leftrightarrow": "<=>", "leftrightarrow": "<->", "in": "in", "notin": "in.not", "subset": "subset", "subseteq": "subset.eq",
        "supset": "supset", "cup": "union", "cap": "sect", "emptyset": "emptyset", "varnothing": "emptyset",
        "parallel": "parallel", "perp": "perp", "angle": "angle", "triangle": "triangle", "circ": "degree", "degree": "degree",
        "cdots": "dots.c", "ldots": "dots", "dots": "dots", "sim": "tilde.op", "simeq": "tilde.eq", "cong": "tilde.equiv",
        "because": "because", "therefore": "therefore", "forall": "forall", "exists": "exists", "neg": "not", "lnot": "not",
        "land": "and", "wedge": "and", "lor": "or", "vee": "or", "partial": "diff", "nabla": "nabla", "prime": "prime",
        "odot": "dot.circle", "oplus": "plus.circle", "star": "star", "ast": "ast", "mid": "divides", "propto": "prop",
        "langle": "angle.l", "rangle": "angle.r", "lfloor": "floor.l", "rfloor": "floor.r", "lceil": "ceil.l", "rceil": "ceil.r",
        "{": "{", "}": "}", "%": "%", "#": "\\#", "$": "\\$", "&": "\\&", "_": "\\_",
        ",": "thin", ";": "med", ":": "med", "!": "", " ": " ", "quad": "quad", "qquad": "wide",
        "sum": "sum", "prod": "product", "int": "integral", "iint": "integral.double", "oint": "integral.cont",
        "varepsilon": "epsilon", "epsilon": "epsilon.alt", "varphi": "phi", "phi": "phi.alt", "vartheta": "theta.alt",
    ]
    private static let greek: Set<String> = [
        "alpha", "beta", "gamma", "delta", "zeta", "eta", "theta", "iota", "kappa", "lambda", "mu", "nu", "xi", "pi", "rho",
        "sigma", "tau", "upsilon", "chi", "psi", "omega", "Gamma", "Delta", "Theta", "Lambda", "Xi", "Pi", "Sigma", "Phi", "Psi", "Omega",
    ]
    private static let functions: Set<String> = [
        "sin", "cos", "tan", "cot", "sec", "csc", "arcsin", "arccos", "arctan", "sinh", "cosh", "tanh",
        "log", "ln", "lg", "exp", "lim", "max", "min", "sup", "inf", "det", "gcd", "mod", "deg", "dim", "ker", "arg",
    ]
    /// 一个参数的命令 → Typst 函数
    private static let accents: [String: String] = [
        "overline": "overline", "bar": "overline", "underline": "underline", "vec": "arrow", "overrightarrow": "arrow",
        "overleftarrow": "arrow.l", "hat": "hat", "widehat": "hat", "tilde": "tilde", "widetilde": "tilde", "dot": "dot", "ddot": "dot.double",
        "mathbf": "bold", "boldsymbol": "bold", "bm": "bold", "mathit": "italic", "mathrm": "upright", "mathsf": "sans",
        "mathcal": "cal", "mathbb": "bb", "mathfrak": "frak", "overbrace": "overbrace", "underbrace": "underbrace", "boxed": "",
    ]

    private enum Tok: Equatable { case cmd(String), open, close, char(Character), sup, sub, optOpen, optClose }

    private static func tokenize(_ s: String) -> [Tok] {
        var out: [Tok] = []
        let cs = Array(s)
        var i = 0
        while i < cs.count {
            let c = cs[i]
            if c == "\\" {
                var j = i + 1
                if j < cs.count, cs[j].isLetter, cs[j].isASCII {
                    while j < cs.count, cs[j].isLetter, cs[j].isASCII { j += 1 }
                    out.append(.cmd(String(cs[(i + 1)..<j])))
                    i = j
                } else if j < cs.count {
                    out.append(.cmd(String(cs[j])))
                    i = j + 1
                } else { i = j }
                continue
            }
            switch c {
            case "{": out.append(.open)
            case "}": out.append(.close)
            case "^": out.append(.sup)
            case "_": out.append(.sub)
            case "[": out.append(.optOpen)
            case "]": out.append(.optClose)
            default: out.append(.char(c))
            }
            i += 1
        }
        return out
    }

    public static func convert(_ latex: String) -> Result {
        var p = Parser(toks: tokenize(latex))
        let s = p.sequence(until: nil)
        return Result(typst: s.trimmingCharacters(in: .whitespaces), unknown: p.unknown)
    }

    private struct Parser {
        var toks: [Tok]
        var i = 0
        var unknown: [String] = []

        mutating func next() -> Tok? { guard i < toks.count else { return nil }; defer { i += 1 }; return toks[i] }
        func peek() -> Tok? { i < toks.count ? toks[i] : nil }

        /// 一串内容，直到 stop（不含）
        mutating func sequence(until stop: Tok?) -> String {
            var parts: [String] = []
            var letters = ""   // 连写的字母先攒着，逐个隔开
            func flush() { if !letters.isEmpty { parts.append(letters.map(String.init).joined(separator: " ")); letters = "" } }
            while let t = peek(), t != stop {
                if stop == nil, t == .close { _ = next(); continue }
                if case .char(let c) = t, c.isASCII, c.isLetter {
                    _ = next()
                    letters.append(c)
                    // 后面紧跟上下标、撇号时，上下标只属于最后一个字母
                    continue
                }
                if case .sup = t { flush() } else if case .sub = t { flush() } else { flush() }
                if let a = atom() { parts.append(a) }
            }
            flush()
            // 拼起来：只在两个会连成一个名字的部分之间加空格（Typst 里 x2、AB 会被当成变量名）；数字连着写
            var s = ""
            for p in parts where !p.isEmpty {
                guard let a = s.last, let b = p.first else { s += p; continue }
                if p.hasPrefix("^") || p.hasPrefix("_") || p.hasPrefix("'") { s += p; continue }
                let word: (Character) -> Bool = { $0.isLetter || $0 == "\"" }
                let needs = ((a.isLetter || a.isNumber || a == ")" || a == "\"") && word(b)) || (a.isLetter && b.isNumber)
                s += (needs ? " " : "") + p
            }
            return s
        }

        /// 一个参数：{…} 或单个记号
        mutating func argument() -> String {
            guard let t = peek() else { return "" }
            if t == .open {
                _ = next()
                let s = sequence(until: .close)
                _ = next()
                return s
            }
            return atom() ?? ""
        }

        /// 上下标的参数：多于一个记号时加括号
        mutating func script() -> String {
            guard let t = peek() else { return "" }
            if t == .open {
                _ = next()
                let s = sequence(until: .close)
                _ = next()
                let simple = s.count == 1 || (Int(s) != nil)
                return simple ? s : "(" + s + ")"
            }
            if case .char(let c) = t { _ = next(); return c == "/" ? "\\/" : String(c) }
            let a = atom() ?? ""
            return a.contains(" ") ? "(" + a + ")" : a
        }

        mutating func atom() -> String? {
            guard let t = next() else { return nil }
            switch t {
            case .sup: return "^" + script()
            case .sub: return "_" + script()
            case .open:
                let s = sequence(until: .close)
                _ = next()
                return s
            case .close: return nil
            case .optOpen: return "["
            case .optClose: return "]"
            case .char(let c):
                switch c {
                case "/": return "\\/"
                case "\"": return "\\\""
                case "#", "$": return "\\" + String(c)
                case " ", "\t", "\n": return nil
                case "'": return "'"
                case "~": return "space"
                default:
                    // 中文等：写成文字
                    if !c.isASCII, c.unicodeScalars.contains(where: { $0.properties.isIdeographic }) { return "\"" + String(c) + "\"" }
                    return String(c)
                }
            case .cmd(let name):
                return command(name)
            }
        }

        mutating func command(_ name: String) -> String {
            switch name {
            case "frac", "dfrac", "tfrac", "cfrac":
                let a = argument(), b = argument()
                return "frac(\(a), \(b))"
            case "sqrt":
                if peek() == .optOpen {
                    _ = next()
                    let n = sequence(until: .optClose)
                    _ = next()
                    return "root(\(n), \(argument()))"
                }
                return "sqrt(\(argument()))"
            case "text", "textrm", "mbox", "operatorname", "textbf", "textit":
                // 文字：取原文
                let raw = rawGroup()
                if name == "operatorname" { return "op(\"\(raw)\")" }
                return "\"" + raw.replacingOccurrences(of: "\"", with: "\\\"") + "\""
            case "left", "right", "big", "Big", "bigg", "Bigg", "bigl", "bigr", "Bigl", "Bigr", "displaystyle", "textstyle", "limits", "nolimits":
                // 定界符直接写；\left. 这种不要
                if (name == "left" || name == "right"), case .char(".")? = peek() { _ = next() }
                return ""
            case "begin":
                let env = rawGroup()
                return environment(env)
            case "end":
                _ = rawGroup()
                return ""
            case "\\":
                return "\\"
            case "lim" where peek() == .sub:
                return "lim"
            default:
                if let s = LatexToTypst.symbols[name] { return s }
                if LatexToTypst.greek.contains(name) { return name }
                if LatexToTypst.functions.contains(name) { return name }
                if let f = LatexToTypst.accents[name] {
                    let a = argument()
                    return f.isEmpty ? a : "\(f)(\(a))"
                }
                if !unknown.contains(name) { unknown.append(name) }
                return name
            }
        }

        /// \begin{cases}...\end{cases}、\begin{gathered}...\end{gathered} 等常见环境
        mutating func environment(_ name: String) -> String {
            var rows: [[String]] = [[]]
            var cur = ""
            func flushCell() {
                let t = cur.trimmingCharacters(in: .whitespaces)
                rows[rows.count - 1].append(t)
                cur = ""
            }
            while let t = peek() {
                if case .cmd("end") = t {
                    _ = next()
                    _ = rawGroup()
                    break
                }
                if case .cmd("\\") = t {
                    _ = next()
                    flushCell()
                    rows.append([])
                    continue
                }
                if case .char("&") = t {
                    _ = next()
                    flushCell()
                    continue
                }
                // 逐个收集原子（连续字母同样按 sequence 规则拆开）
                var chunk = ""
                if case .char(let c) = t, c.isASCII, c.isLetter {
                    _ = next()
                    chunk = String(c)
                } else if let a = atom() {
                    chunk = a
                }
                if !chunk.isEmpty {
                    if let a = cur.last, let b = chunk.first, !chunk.hasPrefix("^"), !chunk.hasPrefix("_"), !chunk.hasPrefix("'") {
                        let word: (Character) -> Bool = { $0.isLetter || $0 == "\"" }
                        let needs = ((a.isLetter || a.isNumber || a == ")" || a == "\"") && word(b)) || (a.isLetter && b.isNumber)
                        cur += (needs ? " " : "") + chunk
                    } else {
                        cur += chunk
                    }
                }
            }
            flushCell()
            let nonEmpty = rows.filter { row in row.contains { !$0.isEmpty } }
            switch name {
            case "cases":
                let items = nonEmpty.map { $0.filter { !$0.isEmpty }.joined(separator: " ") }
                return "cases(" + items.joined(separator: ", ") + ")"
            case "gathered", "aligned", "matrix":
                let items = nonEmpty.map { $0.filter { !$0.isEmpty }.joined(separator: " & ") }
                return items.joined(separator: " \\ ")
            default:
                if !unknown.contains(name) { unknown.append(name) }
                return nonEmpty.map { $0.joined(separator: " ") }.joined(separator: " \\ ")
            }
        }

        /// {…} 里的原文（\text 用）
        mutating func rawGroup() -> String {
            guard peek() == .open else { return "" }
            _ = next()
            var s = "", depth = 0
            while let t = next() {
                switch t {
                case .open: depth += 1; s += "{"
                case .close:
                    if depth == 0 { return s }
                    depth -= 1; s += "}"
                case .char(let c): s.append(c)
                case .cmd(let n): s += "\\" + n
                case .sup: s += "^"
                case .sub: s += "_"
                case .optOpen: s += "["
                case .optClose: s += "]"
                }
            }
            return s
        }
    }
}
