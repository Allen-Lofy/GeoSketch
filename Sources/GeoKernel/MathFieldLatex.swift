import Foundation

/// 可视化公式输入（MathLive）和 GeoSketch 里存的 LaTeX 之间的转换。
/// 标注里的实时数值 {{len(A,B)}} 在输入框里显示成一个小方框 \dyn{len(A,B)}；
/// 曲线输入要交给表达式解析器，把 MathLive 特有的写法换成普通 LaTeX。
public enum MathFieldLatex {
    /// 存的 LaTeX → 输入框
    public static func toField(_ s: String) -> String {
        var out = "", rest = Substring(s)
        while let open = rest.range(of: "{{"), let close = rest[open.upperBound...].range(of: "}}") {
            out += rest[..<open.lowerBound] + "\\dyn{" + rest[open.upperBound..<close.lowerBound] + "}"
            rest = rest[close.upperBound...]
        }
        return out + rest
    }

    /// 曲线方程 → 输入框：脚本写法（sqrt(2+x)、x^(1/2)）先换成 LaTeX，不然框里是一串字母
    public static func toField(_ s: String, expression: Bool) -> String { toField(expression ? fromScript(s, always: false) : s) }

    /// 脚本写法的式子 → LaTeX。已经是 LaTeX 的、读不懂的、换了以后意思会变的（例如小数位太多）原样返回。
    /// always 为 false 时只换框里显示不对的（函数名、带括号的指数），别的照原样，好接着改
    public static func fromScript(_ s: String, always: Bool = true) -> String {
        guard !s.isEmpty, !s.contains("\\") else { return s }
        // 扫一遍：有没有“函数名(”“^(”，有没有排版时会四舍五入的长小数、科学计数法
        var word = "", digits = 0, afterPoint = false, last: Character = " ", wrong = false, longNumber = false
        for c in s where c != " " {
            if c == "(", last == "^" || ExprParser.mathFunctions.contains(word) { wrong = true }
            if c.isASCII, c.isLetter { if last.isNumber, c == "e" || c == "E" { longNumber = true }; word.append(c) } else { word = "" }
            if c == "." { afterPoint = true; digits = 0 } else if c.isNumber { digits += 1 } else { afterPoint = false; digits = 0 }
            if afterPoint, digits > 4 { longNumber = true }
            last = c
        }
        guard always || wrong else { return s }
        var sides: [String] = []
        for part in s.split(separator: "=", omittingEmptySubsequences: false) {
            guard let e = try? ExprParser.parse(String(part)) else { return s }
            let t = e.latex
            // x^(1/2) 排成根号，树不同但意思一样：再排一次不变就行；小数位多的排版会四舍五入，不换
            guard let back = try? ExprParser.parse(t), back == e || (back.latex == t && !longNumber) else { return s }
            sides.append(t)
        }
        return sides.joined(separator: "=")
    }

    /// 输入框 → 存的 LaTeX。expression 为 true 时（曲线方程）再换掉解析器不认识的写法
    public static func fromField(_ s: String, expression: Bool = false) -> String {
        var t = replacingCommand("dyn", in: s) { "{{" + $0 + "}}" }
        t = replacingCommand("placeholder", in: t) { _ in "" }
        let words: [(String, String)] = [("\\mleft", "\\left"), ("\\mright", "\\right"), ("\\exponentialE", "e"), ("\\imaginaryI", "i")]
        for (a, b) in words { t = replacingWord(a, with: b, in: t) }
        if expression {
            // 保持命令与微分之间的边界，避免把 \pi\,dt 拼成不存在的 \pidt。
            let separator = t.contains("\\int") ? " " : ""
            for sp in [#"\,"#, #"\;"#, #"\!"#, #"\:"#] { t = t.replacingOccurrences(of: sp, with: separator) }
            t = replacingCommand("operatorname", in: t) { name in "\\operatorname{" + replacingCommand("mathrm", in: name) { $0 } + "}" }
            t = bracingArguments(t)
        }
        return t.trimmingCharacters(in: .whitespaces)
    }

    /// 去掉 \mathrm{…} 这样的外壳，留里面的字
    static func unwrapping(_ command: String, in s: String) -> String { replacingCommand(command, in: s) { $0 } }

    /// MathLive 可用的符号别名。用标准命令排版，避免 MathJax 把整条标注显示成红色源码。
    private static let aliases: [String: String] = [
        "dag": #"\dagger"#, "ddag": #"\ddagger"#,
        "doubleprime": #"{\prime\prime}"#, "backdoubleprime": #"{\backprime\backprime}"#,
        "mathellipsis": #"\ldots"#, "biconditional": #"\longleftrightarrow"#,
        "divides": #"\mid"#, "mvert": #"\mid"#, "mVert": #"\parallel"#,
        "nor": #"\veebar"#, "colonequals": #"\coloneqq"#,
        "nsubset": #"\not\subset"#, "nsupset": #"\not\supset"#,
        "differentialD": #"\mathrm{d}"#, "capitalDifferentialD": #"\mathrm{D}"#, "imaginaryJ": #"\mathrm{j}"#,
    ]

    /// 仅在替换完动态数值后、排版或导出时调用。若提前写回，x^{\doubleprime}
    /// 会变成 x^{{\prime\prime}}，下次打开会被误当成动态数值。
    public static func standardSymbols(_ latex: String) -> String {
        guard latex.contains("\\") else { return latex }
        // 只匹配完整的 ASCII 命令名。跳过 \\, \{ 等控制符，保留未知命令供用户修正。
        var result = "", rest = Substring(latex)
        while let slash = rest.firstIndex(of: "\\") {
            result += rest[..<slash]
            rest = rest[rest.index(after: slash)...]
            let word = rest.prefix { $0.isASCII && $0.isLetter }
            if word.isEmpty {
                result.append("\\")
                if let c = rest.popFirst() { result.append(c) }
            } else {
                result += aliases[String(word)] ?? "\\" + word
                rest = rest[word.endIndex...]
            }
        }
        return result + rest
    }

    /// 符号键、片段 → MathLive 的插入模板：# 是选中文字（#0），后面空的 {} () 是待填的方框（#?）；
    /// 示意用的字母（\frac{a}{b}、\sqrt{x}、\overline{AB}）也换成方框
    public static func template(_ s: String) -> String {
        let samples: [String: String] = [
            #"\frac{a}{b}"#: #"\frac{#0}{#?}"#, #"\sqrt{x}"#: #"\sqrt{#0}"#,
            #"\overline{AB}"#: #"\overline{#0}"#, #"\vec{AB}"#: #"\vec{#0}"#,
        ]
        if let t = samples[s] { return t }
        var t = toField(s)
        guard t.contains("#") else { return t }
        t = t.replacingOccurrences(of: "#", with: "#0")
        for (a, b) in [("{}", "{#?}"), ("()", "(#?)"), ("[]", "[#?]")] { t = t.replacingOccurrences(of: a, with: b) }
        return t
    }

    /// MathLive 省掉能省的花括号：\frac12 是二分之一，x^23 是 x²·3。解析器会把连着的数字当成一个数，所以先补全
    static func bracingArguments(_ s: String) -> String {
        let c = Array(s)
        var out = "", i = 0
        /// 读一个参数：{…} 和 […] 原样留着，单个字符或命令补上花括号
        func argument() {
            while i < c.count, c[i] == " " { i += 1 }
            guard i < c.count, c[i] != "{" else { return }
            var j = i + 1
            if c[i] == "\\" { while j < c.count, c[j].isASCII, c[j].isLetter { j += 1 } }
            else if !(c[i].isLetter || c[i].isNumber) { return }
            out += "{" + String(c[i..<j]) + "}"
            i = j
        }
        /// 越过 {…}（里面的内容也要补全）
        func group(_ open: Character, _ close: Character) {
            guard i < c.count, c[i] == open else { return }
            var depth = 0, j = i
            while j < c.count {
                if c[j] == "\\" { j += 2; continue }
                if c[j] == open { depth += 1 } else if c[j] == close { depth -= 1; if depth == 0 { break } }
                j += 1
            }
            guard j < c.count else { return }
            out += String(open) + bracingArguments(String(c[(i + 1)..<j])) + String(close)
            i = j + 1
        }
        while i < c.count {
            if c[i] == "^" || c[i] == "_" {
                out.append(c[i]); i += 1
                argument()
            } else if c[i] == "\\" {
                var j = i + 1
                while j < c.count, c[j].isASCII, c[j].isLetter { j += 1 }
                if j == i + 1 { j = min(c.count, j + 1) }   // \{ \, 之类
                let cmd = String(c[(i + 1)..<j])
                out += "\\" + cmd; i = j
                switch cmd {
                case "frac", "dfrac", "tfrac": argument(); group("{", "}"); argument(); group("{", "}")
                case "sqrt": group("[", "]"); argument()
                default: break
                }
            } else {
                out.append(c[i]); i += 1
            }
        }
        return out
    }

    /// \cmd{参数}（参数里可以有成对的花括号）换成 f(参数)
    static func replacingCommand(_ cmd: String, in s: String, _ f: (String) -> String) -> String {
        let head = "\\" + cmd + "{"
        guard s.contains(head) else { return s }
        var out = "", rest = Substring(s)
        while let r = rest.range(of: head) {
            out += rest[..<r.lowerBound]
            var depth = 1, i = r.upperBound
            while i < rest.endIndex {
                if rest[i] == "{" { depth += 1 } else if rest[i] == "}" { depth -= 1; if depth == 0 { break } }
                i = rest.index(after: i)
            }
            guard i < rest.endIndex else { out += rest[r.lowerBound...]; return out }
            out += f(String(rest[r.upperBound..<i]))
            rest = rest[rest.index(after: i)...]
        }
        return out + rest
    }

    /// 换掉完整的命令名（\mleft 不会误换 \mleftx）
    static func replacingWord(_ word: String, with new: String, in s: String) -> String {
        guard s.contains(word) else { return s }
        var out = "", rest = Substring(s)
        while let r = rest.range(of: word) {
            out += rest[..<r.lowerBound]
            if r.upperBound < rest.endIndex, rest[r.upperBound].isLetter {
                out += word
            } else {
                out += new
            }
            rest = rest[r.upperBound...]
        }
        return out + rest
    }
}
