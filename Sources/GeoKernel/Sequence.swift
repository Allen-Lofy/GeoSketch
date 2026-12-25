import Foundation

// MARK: - 数列定义与求解结果

/// 数列对象的持久化定义（高中数列可视化：通项 / 递推、五种画法、前 n 项和、极限带）
public struct SequenceSpec: Codable, Equatable, Sendable {
    /// 定义方式：通项 aₙ = f(n) 或递推 aₙ₊₁ = g(aₙ, n)
    public enum Mode: String, Codable, Equatable, CaseIterable, Sendable {
        case explicit
        case recursive

        public var title: String {
            switch self {
            case .explicit: return "通项"
            case .recursive: return "递推"
            }
        }
    }

    /// 绘制方式
    public enum PlotStyle: String, Codable, Equatable, CaseIterable, Sendable {
        /// 点列 (n, aₙ)
        case points
        /// 点列并用细折线连接
        case polyline
        /// 竖条（柱状）
        case bars
        /// 数轴上的点列 (aₙ, 0)
        case numberLine
        /// 蛛网图（仅递推：y = g(x)、y = x 与蛛网折线）
        case cobweb

        public var title: String {
            switch self {
            case .points: return "点列"
            case .polyline: return "折线"
            case .bars: return "竖条"
            case .numberLine: return "数轴"
            case .cobweb: return "蛛网图"
            }
        }

        /// 图怎么看
        public var about: String {
            switch self {
            case .points: return "横轴是项数 n，纵轴是 aₙ，每一项画一个点。看增减，看有没有极限。"
            case .polyline: return "把相邻两项的点连起来，更容易看出变化的快慢。线段中间没有项。"
            case .bars: return "每一项画一根竖条，高是 aₙ，负的朝下。适合比较大小，勾上 Sₙ 看累加。"
            case .numberLine: return "把 a₁、a₂、a₃… 直接标在数轴上，看它们往哪里聚拢。"
            case .cobweb: return "从 a₁ 竖着走到 y = g(x) 得到 a₂，横着走到 y = x，再竖着走得 a₃……两线的交点是不动点：往里绕就收敛，往外绕就发散。"
            }
        }

        /// 当前模式与阶数下可用的画法（蛛网图仅适用于一阶递推）
        public static func available(for mode: Mode, order: Int = 1) -> [PlotStyle] {
            (mode == .recursive && order <= 1) ? allCases : [.points, .polyline, .bars, .numberLine]
        }
    }

    /// 允许计算的最大项数
    public static let maxCount = 2000
    /// 递推支持的最高阶数（滞后项最多到 a_{n-3}）
    public static let maxOrder = 4
    /// TikZ 逐点导出阈值（超过时通项尽量用 \foreach）
    public static let tikzPointLimit = 50

    public var mode: Mode
    /// 通项表达式 f(n)（自变量 n）或递推表达式 g(a_n, a_{n-1}, ..., n)（兼容旧写法 a）
    public var expr: String
    /// 首项表达式（仅递推模式使用；高阶递推用逗号分隔多个首项，如 "1, 1"，可引用滑块）
    public var first: String
    /// 起始项号（默认 1）
    public var startIndex: Int
    /// 项数 N（表达式，可引用滑块，向下取整，上限 2000）
    public var count: String
    /// 画法
    public var plotStyle: PlotStyle
    /// 是否叠加显示前 n 项和 Sₙ
    public var showPartialSums: Bool
    /// 是否显示极限带（y = L ± ε 及 N₀）
    public var showLimit: Bool
    /// 极限值 L（表达式，可引用滑块）
    public var limitExpr: String
    /// 容差 ε（表达式，可引用滑块，须 > 0）
    public var epsExpr: String
    /// 图上标注：没有坐标系时自带坐标轴，标出各项、直线的名字、不动点
    public var showNotes: Bool

    public init(
        mode: Mode = .explicit,
        expr: String = "1/n",
        first: String = "1",
        startIndex: Int = 1,
        count: String = "20",
        plotStyle: PlotStyle = .points,
        showPartialSums: Bool = false,
        showLimit: Bool = false,
        limitExpr: String = "",
        epsExpr: String = "0.1",
        showNotes: Bool = true
    ) {
        self.mode = mode
        self.expr = expr
        self.first = first
        self.startIndex = startIndex
        self.count = count
        self.plotStyle = (mode == .explicit && plotStyle == .cobweb) ? .points : plotStyle
        self.showPartialSums = showPartialSums
        self.showLimit = showLimit
        self.limitExpr = limitExpr
        self.epsExpr = epsExpr
        self.showNotes = showNotes
    }

    private enum CodingKeys: String, CodingKey {
        case mode, expr, first, startIndex, count, plotStyle, showPartialSums, showLimit, limitExpr, epsExpr, showNotes
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        mode = try c.decodeIfPresent(Mode.self, forKey: .mode) ?? .explicit
        expr = try c.decode(String.self, forKey: .expr)
        first = try c.decodeIfPresent(String.self, forKey: .first) ?? "1"
        startIndex = try c.decodeIfPresent(Int.self, forKey: .startIndex) ?? 1
        count = try c.decodeIfPresent(String.self, forKey: .count) ?? "20"
        let rawStyle = try c.decodeIfPresent(PlotStyle.self, forKey: .plotStyle) ?? .points
        plotStyle = (mode == .explicit && rawStyle == .cobweb) ? .points : rawStyle
        showPartialSums = try c.decodeIfPresent(Bool.self, forKey: .showPartialSums) ?? false
        showLimit = try c.decodeIfPresent(Bool.self, forKey: .showLimit) ?? false
        limitExpr = try c.decodeIfPresent(String.self, forKey: .limitExpr) ?? ""
        epsExpr = try c.decodeIfPresent(String.self, forKey: .epsExpr) ?? "0.1"
        showNotes = try c.decodeIfPresent(Bool.self, forKey: .showNotes) ?? false   // 以前的文件保持原样
    }

    /// 递推表达式预处理结果（将 a_n、a_{n-k} 等替换为内部滞后变量名 z__a0、z__a1…）
    public struct ParsedRecurrence: Equatable, Sendable {
        public var preprocessed: String
        /// 递推阶数（最大滞后 + 1，范围 1...maxOrder）
        public var order: Int
        /// 表达式中出现的最大滞后（a_n 为 0，a_{n-1} 为 1，…）
        public var maxLag: Int
        /// 表达式中实际出现的滞后集合
        public var usedLags: Set<Int>
        /// 是否使用了下标写法（a_n、a_{n-1}、b_n 等）
        public var usesSubscriptedTerms: Bool
        /// 是否允许兼容旧写法独立变量 a（如 a/2+1、qa）
        public var allowLegacyA: Bool
    }

    /// 内部滞后变量名（以字母开头且不与内置函数前缀冲突，ExprParser 与 CompiledExpr 均可直接识别）
    public static func lagVariable(_ lag: Int) -> String { "z__a\(lag)" }

    /// 全部内部滞后变量名集合
    public static let allLagVariables: Set<String> = Set((0..<maxOrder).map { lagVariable($0) })

    /// 当前定义的递推阶数（通项模式返回 1；递推模式返回 最大滞后 + 1，范围 1...maxOrder）
    public func recursiveOrder(name: String = "a") -> Int {
        guard mode == .recursive else { return 1 }
        return (try? Self.preprocessRecursive(expr, name: name).order) ?? 1
    }

    /// 当前配置是否支持蛛网图（仅一阶递推有效）
    public func supportsCobweb(name: String = "a") -> Bool {
        mode == .recursive && recursiveOrder(name: name) == 1
    }

    /// 实际生效的画法（通项模式或二阶及以上递推不支持蛛网图，自动退回点列）
    public func effectiveStyle(name: String) -> PlotStyle {
        (plotStyle == .cobweb && !supportsCobweb(name: name)) ? .points : plotStyle
    }

    /// 实际生效的画法（默认按符号 a 判定）
    public var effectiveStyle: PlotStyle { effectiveStyle(name: "a") }

    /// 对象名转成下标前缀（如 a_1 保留 a，单字母直接使用）
    public static func baseSymbol(_ name: String) -> String {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return "a" }
        if let under = trimmed.firstIndex(of: "_") {
            let head = String(trimmed[..<under])
            return head.isEmpty ? "a" : head
        }
        return trimmed
    }

    /// 若对象名本身是单个 ASCII 字母（且不是项号 n），返回该字母供递推下标识别（如 b_n、b_{n-1}）
    public static func recursiveSymbol(for name: String) -> Character? {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.count == 1, let ch = trimmed.first, ch.isASCII, ch.isLetter, ch != "n" else { return nil }
        return ch
    }

    /// 将“首项”栏按顶层逗号（支持英文 , 和中文 ，，忽略括号内的逗号）拆成各项表达式
    public static func splitInitialTerms(_ text: String) -> [String] {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return [] }
        var parts: [String] = []
        var cur = ""
        var depth = 0
        for ch in trimmed {
            switch ch {
            case "(", "[", "{":
                depth += 1
                cur.append(ch)
            case ")", "]", "}":
                depth = max(0, depth - 1)
                cur.append(ch)
            case ",", "，":
                if depth == 0 {
                    parts.append(cur.trimmingCharacters(in: .whitespacesAndNewlines))
                    cur = ""
                } else {
                    cur.append(ch)
                }
            default:
                cur.append(ch)
            }
        }
        parts.append(cur.trimmingCharacters(in: .whitespacesAndNewlines))
        // 末尾多打一个逗号（如 "1, "）时去掉尾部空项，便于触发“首项不够”的明确提示
        while parts.count > 1 && parts.last?.isEmpty == true {
            parts.removeLast()
        }
        return parts
    }

    /// 首项个数不足时的中文提示
    public static func missingInitialTermsMessage(order: Int) -> String {
        switch order {
        case ...1: return "首项不能为空"
        case 2: return "二阶递推需要两个首项，例如 1, 1"
        case 3: return "三阶递推需要三个首项，例如 1, 1, 2"
        case 4: return "四阶递推需要四个首项，例如 1, 1, 2, 3"
        default: return "\(order)阶递推需要 \(order) 个首项"
        }
    }

    /// 界面上显示在首项输入框旁的阶数提示
    public static func orderHint(order: Int) -> String {
        switch order {
        case ...1: return "一阶递推，需要 1 个首项"
        case 2: return "二阶递推，需要 2 个首项"
        case 3: return "三阶递推，需要 3 个首项"
        case 4: return "四阶递推，需要 4 个首项"
        default: return "\(order)阶递推，需要 \(order) 个首项"
        }
    }

    /// 首项输入框的占位示例
    public static func initialTermsPlaceholder(order: Int) -> String {
        switch order {
        case ...1: return "1"
        case 2: return "1, 1"
        case 3: return "1, 1, 2"
        default: return "1, 1, 2, 3"
        }
    }

    /// 整数转 Unicode 下标字符串（如 1 -> "₁"，-1 -> "₋₁"）
    public static func subscriptDigits(_ n: Int) -> String {
        let map: [Character: Character] = ["0": "₀", "1": "₁", "2": "₂", "3": "₃", "4": "₄", "5": "₅", "6": "₆", "7": "₇", "8": "₈", "9": "₉", "-": "₋"]
        return String(String(n).map { map[$0] ?? $0 })
    }

    /// 首项输入框左侧标签（按阶数与起始项号显示，如 "首项 a₁ =" / "首项 a₁, a₂ ="）
    public static func initialTermsLabel(symbol: String, start: Int, order: Int) -> String {
        switch order {
        case ...1:
            return "首项 \(symbol)\(subscriptDigits(start)) ="
        case 2:
            return "首项 \(symbol)\(subscriptDigits(start)), \(symbol)\(subscriptDigits(start + 1)) ="
        case 3:
            return "首项 \(symbol)\(subscriptDigits(start)), \(symbol)\(subscriptDigits(start + 1)), \(symbol)\(subscriptDigits(start + 2)) ="
        default:
            return "首项 \(symbol)\(subscriptDigits(start)), …, \(symbol)\(subscriptDigits(start + order - 1)) ="
        }
    }

    /// 预处理递推表达式：
    /// 1. 识别 a_n / a_{n} / a_{n-1} / a_{n-2} / a_{n-3}（若对象名为单字母如 b，也识别 b_n / b_{n-k}），替换为内部滞后变量 z__a0、z__a1…；
    /// 2. 兼容旧写法独立变量 a（不误换 alpha、a_1、a2、\alpha 等标识符）；
    /// 3. 滞后超出 maxOrder-1 时抛出明确的 ExprError。
    public static func preprocessRecursive(
        _ source: String,
        name: String = "a",
        existingVariables: Set<String> = []
    ) throws -> ParsedRecurrence {
        var allowedSymbols: Set<Character> = ["a"]
        if let custom = recursiveSymbol(for: name) {
            allowedSymbols.insert(custom)
        }

        func isIdentContinue(_ c: Character) -> Bool {
            c.isLetter || c.isASCIIDigit || c == "_" || c == "'"
        }

        // 第一遍：替换带下标的递推项（a_n、a_{n}、a_{n-k}，以及单字母对象名 b_n、b_{n-k}）
        let chars = Array(source)
        var pass1 = ""
        pass1.reserveCapacity(source.count + 16)
        var usedLags: Set<Int> = []
        var usedSubscriptedSymbols: Set<Character> = []
        var i = 0
        while i < chars.count {
            let c = chars[i]
            // 跳过完整 LaTeX 命令（避免误匹配 \alpha、\arctan 等命令尾部）
            if c == "\\" {
                pass1.append(c)
                var j = i + 1
                if j < chars.count {
                    if chars[j].isASCII && chars[j].isLetter {
                        while j < chars.count, chars[j].isASCII, chars[j].isLetter { j += 1 }
                    } else {
                        j += 1
                    }
                    pass1.append(contentsOf: chars[(i + 1)..<j])
                }
                i = j
                continue
            }
            // 数字字面量（含小数与科学计数法），确保 2a_n 能在数字后正确开始识别 a_n
            if c.isASCIIDigit || (c == "." && i + 1 < chars.count && chars[i + 1].isASCIIDigit) {
                var j = i
                while j < chars.count, chars[j].isASCIIDigit || chars[j] == "." { j += 1 }
                if j < chars.count, chars[j] == "e" || chars[j] == "E",
                   j + 1 < chars.count,
                   chars[j + 1].isASCIIDigit || ((chars[j + 1] == "-" || chars[j + 1] == "+") && j + 2 < chars.count && chars[j + 2].isASCIIDigit) {
                    j += 2
                    while j < chars.count, chars[j].isASCIIDigit { j += 1 }
                }
                pass1.append(contentsOf: chars[i..<j])
                i = j
                continue
            }
            // 标识符起始
            if c.isLetter {
                if allowedSymbols.contains(c), i + 1 < chars.count, chars[i + 1] == "_" {
                    let subStart = i + 2
                    if subStart < chars.count, chars[subStart] == "n",
                       (subStart + 1 == chars.count || !isIdentContinue(chars[subStart + 1])) {
                        usedLags.insert(0)
                        usedSubscriptedSymbols.insert(c)
                        pass1 += " \(lagVariable(0)) "
                        i = subStart + 1
                        continue
                    }
                    if subStart < chars.count, chars[subStart] == "{" {
                        var depth = 0
                        var close = subStart
                        while close < chars.count {
                            if chars[close] == "{" { depth += 1 }
                            else if chars[close] == "}" {
                                depth -= 1
                                if depth == 0 { break }
                            }
                            close += 1
                        }
                        if close < chars.count {
                            let rawInner = String(chars[(subStart + 1)..<close])
                            let norm = rawInner
                                .filter { !$0.isWhitespace }
                                .replacingOccurrences(of: "−", with: "-")
                                .replacingOccurrences(of: "–", with: "-")
                            if norm == "n" || norm == "n-0" {
                                usedLags.insert(0)
                                usedSubscriptedSymbols.insert(c)
                                pass1 += " \(lagVariable(0)) "
                                i = close + 1
                                continue
                            }
                            if norm.hasPrefix("n-") {
                                let tail = String(norm.dropFirst(2))
                                if !tail.isEmpty, tail.allSatisfy(\.isASCIIDigit) {
                                    guard let lag = Int(tail), lag < maxOrder else {
                                        throw ExprError("最多支持 \(maxOrder) 阶递推（滞后项最多到 \(c)_{n-\(maxOrder - 1)}）")
                                    }
                                    usedLags.insert(lag)
                                    usedSubscriptedSymbols.insert(c)
                                    pass1 += " \(lagVariable(lag)) "
                                    i = close + 1
                                    continue
                                }
                            }
                        }
                    }
                }
                // 普通标识符整段复制（保护 alpha、a_1、a2、a_next 等不被误换）
                var j = i + 1
                if c != "π" {
                    while j < chars.count, isIdentContinue(chars[j]) { j += 1 }
                    // 参数字母紧贴 a_n：qa_n、qa_{n-1}（可视化输入框打出来就是这样，没有空格）→ 拆成 q 和 a_n。
                    // 整段是希腊字母名（alpha_n、theta_n……）时不拆
                    // 下标在这段末尾：…a_{…}（“_” 是最后一个字符，后面跟花括号）或 …a_n（整段以 a_n 结尾）
                    let k: Int? = {
                        if j - i >= 3, chars[j - 1] == "_", j < chars.count, chars[j] == "{" { return j - 2 }
                        if j - i >= 4, chars[j - 1] == "n", chars[j - 2] == "_" { return j - 3 }
                        return nil
                    }()
                    if let k, k > i, allowedSymbols.contains(chars[k]) {
                        let prefix = chars[i..<k]
                        let word = String(chars[i...k])
                        let greek: Set<String> = ["alpha", "beta", "gamma", "delta", "zeta", "eta", "theta", "iota", "kappa", "lambda", "sigma", "omega"]
                        if prefix.allSatisfy({ $0.isASCII && $0.isLetter }), !greek.contains(word) {
                            pass1 += String(prefix) + " "
                            i = k
                            continue
                        }
                    }
                    if j < chars.count, chars[j] == "{", chars[j - 1] == "_",
                       let close = chars[j...].firstIndex(of: "}") {
                        j = close + 1
                    }
                }
                pass1.append(contentsOf: chars[i..<j])
                i = j
                continue
            }
            pass1.append(c)
            i += 1
        }

        // 第二遍：兼容旧写法独立变量 a（当未用下标写法，或下标仅用 a 且画板没有名为 a 的滑块时）
        let allowLegacyA = usedSubscriptedSymbols.isEmpty
            || (usedSubscriptedSymbols == ["a"] && !existingVariables.contains("a"))
        let finalSource: String
        if allowLegacyA {
            let p1 = Array(pass1)
            var pass2 = ""
            pass2.reserveCapacity(pass1.count + 8)
            var k = 0
            while k < p1.count {
                let c = p1[k]
                if c == "\\" {
                    pass2.append(c)
                    var j = k + 1
                    if j < p1.count {
                        if p1[j].isASCII && p1[j].isLetter {
                            while j < p1.count, p1[j].isASCII, p1[j].isLetter { j += 1 }
                        } else {
                            j += 1
                        }
                        pass2.append(contentsOf: p1[(k + 1)..<j])
                    }
                    k = j
                    continue
                }
                if c.isASCIIDigit || (c == "." && k + 1 < p1.count && p1[k + 1].isASCIIDigit) {
                    var j = k
                    while j < p1.count, p1[j].isASCIIDigit || p1[j] == "." { j += 1 }
                    if j < p1.count, p1[j] == "e" || p1[j] == "E",
                       j + 1 < p1.count,
                       p1[j + 1].isASCIIDigit || ((p1[j + 1] == "-" || p1[j + 1] == "+") && j + 2 < p1.count && p1[j + 2].isASCIIDigit) {
                        j += 2
                        while j < p1.count, p1[j].isASCIIDigit { j += 1 }
                    }
                    pass2.append(contentsOf: p1[k..<j])
                    k = j
                    continue
                }
                if c.isLetter {
                    var j = k + 1
                    if c != "π" {
                        while j < p1.count, isIdentContinue(p1[j]) { j += 1 }
                        if j < p1.count, p1[j] == "{", p1[j - 1] == "_",
                           let close = p1[j...].firstIndex(of: "}") {
                            j = close + 1
                        }
                    }
                    let token = String(p1[k..<j])
                    if token == "a" {
                        usedLags.insert(0)
                        pass2 += " \(lagVariable(0)) "
                    } else {
                        pass2 += token
                    }
                    k = j
                    continue
                }
                pass2.append(c)
                k += 1
            }
            finalSource = pass2
        } else {
            finalSource = pass1
        }

        let maxLag = usedLags.max() ?? 0
        return ParsedRecurrence(
            preprocessed: finalSource,
            order: min(maxOrder, maxLag + 1),
            maxLag: maxLag,
            usedLags: usedLags,
            usesSubscriptedTerms: !usedSubscriptedSymbols.isEmpty,
            allowLegacyA: allowLegacyA
        )
    }

    /// 找出数列各输入框里尚未定义的滑块参数名（自动排除递推滞后项 a_n / a_{n-1} / b_n 与项号 n）
    public func missingParameters(
        name: String = "a",
        existingVariables: Set<String>,
        existingObjectNames: Set<String>
    ) -> [String] {
        let mainSrc: String
        var indep: Set<String> = ["n"]
        if mode == .recursive {
            if let parsed = try? Self.preprocessRecursive(expr, name: name, existingVariables: existingVariables) {
                mainSrc = parsed.preprocessed
                indep.formUnion(Self.allLagVariables)
                if parsed.allowLegacyA { indep.insert("a") }
            } else {
                mainSrc = expr
                indep.formUnion(Self.allLagVariables)
                indep.insert("a")
            }
        } else {
            mainSrc = expr
        }
        var out = CurveAssistant.missingParameters(
            expressions: [mainSrc],
            independentVariables: indep,
            existingVariables: existingVariables,
            existingObjectNames: existingObjectNames
        )
        var aux = [count]
        if mode == .recursive {
            aux += Self.splitInitialTerms(first)
        }
        if showLimit {
            aux += [limitExpr, epsExpr]
        }
        let extra = CurveAssistant.missingParameters(
            expressions: aux,
            independentVariables: [],
            existingVariables: existingVariables,
            existingObjectNames: existingObjectNames
        )
        for p in extra where !out.contains(p) { out.append(p) }
        return out
    }

    /// 生成 LaTeX 预览 / 标注文本（a_n=... 或 a_1=..., a_2=..., a_{n+1}=...）
    public func previewLatex(name: String = "a") -> String {
        let sym = Self.baseSymbol(name)
        func tex(_ s: String) -> String {
            let trimmed = s.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty else { return "" }
            guard let parsed = try? ExprParser.parse(trimmed) else { return trimmed }
            return parsed.latex
        }
        switch mode {
        case .explicit:
            let body = "\(sym)_{n}=" + tex(expr)
            if startIndex == 1 { return body }
            return body + #"\;(n\ge "# + "\(startIndex))"
        case .recursive:
            let parsed = try? Self.preprocessRecursive(expr, name: name)
            let order = parsed?.order ?? 1
            let firstItems = Self.splitInitialTerms(first)
            let displayCount = max(1, min(order, firstItems.isEmpty ? 1 : firstItems.count))
            var initParts: [String] = []
            for idx in 0..<displayCount {
                let raw = idx < firstItems.count ? firstItems[idx] : ""
                initParts.append("\(sym)_{\(startIndex + idx)}=\(tex(raw))")
            }
            let gTex: String
            if let parsed, let ast = try? ExprParser.parse(parsed.preprocessed) {
                gTex = Self.replacingLagVariables(ast, symbol: sym).latex
            } else {
                gTex = tex(expr)
            }
            return initParts.joined(separator: ",\\; ") + ",\\; \(sym)_{n+1}=\(gTex)"
        }
    }

    /// 递推式 LaTeX 预览时，将内部滞后变量 z__a0、z__a1… 还原为 a_n、a_{n-1}…
    private static func replacingLagVariables(_ e: Expr, symbol sym: String) -> Expr {
        func mapped(_ name: String) -> String {
            guard name.hasPrefix("z__a"), let lag = Int(name.dropFirst(4)) else { return name }
            return lag == 0 ? "\(sym)_n" : "\(sym)_{n-\(lag)}"
        }
        switch e {
        case .number: return e
        case .variable(let n): return .variable(mapped(n))
        case .negate(let x): return .negate(replacingLagVariables(x, symbol: sym))
        case .binary(let op, let l, let r):
            return .binary(op, replacingLagVariables(l, symbol: sym), replacingLagVariables(r, symbol: sym))
        case .call(let fn, let args):
            return .call(mapped(fn), args.map { replacingLagVariables($0, symbol: sym) })
        case .integral(let v, let lo, let hi, let body):
            return .integral(
                variable: v,
                lower: replacingLagVariables(lo, symbol: sym),
                upper: replacingLagVariables(hi, symbol: sym),
                body: replacingLagVariables(body, symbol: sym)
            )
        }
    }
}

/// 数列单项计算结果
public struct SequenceTerm: Equatable, Sendable {
    public var n: Int
    public var value: Double
    public var partialSum: Double

    public init(n: Int, value: Double, partialSum: Double) {
        self.n = n
        self.value = value
        self.partialSum = partialSum
    }
}

/// 极限带求解结果（y = L，宽 2ε，自动判定 N₀）
public struct SequenceLimitBand: Equatable, Sendable {
    public var limit: Double
    public var epsilon: Double
    /// 从第 N₀ 项起（含 N₀）至已算出的最后一项全部满足 |aₙ - L| < ε；若未落入则为 nil
    public var n0: Int?

    public init(limit: Double, epsilon: Double, n0: Int?) {
        self.limit = limit
        self.epsilon = epsilon
        self.n0 = n0
    }
}

/// 数列求解出的几何与数值结果（供绘制、命中测试、测量、表达式求值与导出使用）
public struct SequenceGeom: Equatable, Sendable {
    public var mode: SequenceSpec.Mode
    public var plotStyle: SequenceSpec.PlotStyle
    public var startIndex: Int
    /// 请求的项数（取整后 >= 0）
    public var requestedCount: Int
    /// 是否因超过 maxCount 被截断
    public var truncated: Bool
    /// 已算出的有效项（按 n 升序）
    public var terms: [SequenceTerm]
    /// 是否显示前 n 项和
    public var showPartialSums: Bool
    /// 蛛网图：递推函数 y = g(x)（g 中 n 视为常数 1）
    public var cobwebFunc: FunctionGeom?
    /// 蛛网折线顶点：[(a₁, 0), (a₁, a₂), (a₂, a₂), (a₂, a₃), ...]
    public var cobwebPoints: [Vec2]
    /// 极限演示带（开启极限带且 L、ε 有效且 ε > 0 时非 nil）
    public var limitBand: SequenceLimitBand?
    /// 通项解析树与求解时的滑块变量快照（供 TikZ \foreach 导出使用）
    public var explicitExpr: Expr?
    public var variables: [String: Double]
    /// 图上标注（见 SequenceSpec.showNotes）
    public var showNotes: Bool

    public init(
        mode: SequenceSpec.Mode,
        plotStyle: SequenceSpec.PlotStyle,
        startIndex: Int,
        requestedCount: Int,
        truncated: Bool,
        terms: [SequenceTerm],
        showPartialSums: Bool,
        cobwebFunc: FunctionGeom? = nil,
        cobwebPoints: [Vec2] = [],
        limitBand: SequenceLimitBand? = nil,
        explicitExpr: Expr? = nil,
        variables: [String: Double] = [:],
        showNotes: Bool = true
    ) {
        self.mode = mode
        self.plotStyle = plotStyle
        self.startIndex = startIndex
        self.requestedCount = requestedCount
        self.truncated = truncated
        self.terms = terms
        self.showPartialSums = showPartialSums
        self.cobwebFunc = cobwebFunc
        self.cobwebPoints = cobwebPoints
        self.limitBand = limitBand
        self.explicitExpr = explicitExpr
        self.variables = variables
        self.showNotes = showNotes
    }

    /// 取第 k 项的值 a_k（不在已算出的项中返回 nil）
    public func term(at k: Int) -> Double? {
        if let idx = binarySearch(k) { return terms[idx].value }
        return nil
    }

    /// 取前 k 项和 S_k（即从起始项到第 k 项的累计和；k 不在已算出的项中返回 nil）
    public func partialSum(at k: Int) -> Double? {
        if let idx = binarySearch(k) { return terms[idx].partialSum }
        return nil
    }

    private func binarySearch(_ k: Int) -> Int? {
        var lo = 0, hi = terms.count - 1
        while lo <= hi {
            let mid = (lo + hi) / 2
            let n = terms[mid].n
            if n == k { return mid }
            if n < k { lo = mid + 1 } else { hi = mid - 1 }
        }
        return nil
    }

    /// 前若干项的格式化文本（默认前 5 项，保留 4 位小数）
    public func previewItems(limit: Int = 5, decimals: Int = 4) -> [(n: Int, value: String, sum: String)] {
        terms.prefix(limit).map { t in
            (
                n: t.n,
                value: AxesLayoutFormat.format(t.value, decimals: decimals),
                sum: AxesLayoutFormat.format(t.partialSum, decimals: decimals)
            )
        }
    }

    /// 截断提示（超出 2000 项时）
    public var truncationNotice: String? {
        truncated ? "项数上限为 \(SequenceSpec.maxCount) 项，已截断显示" : nil
    }

    /// 给定项数、极限值与容差，计算极限带 N₀（供求解器与测试复用）
    public static func computeN0(status: [(n: Int, inBand: Bool)]) -> Int? {
        guard let last = status.last, last.inBand else { return nil }
        for i in stride(from: status.count - 1, through: 0, by: -1) {
            if !status[i].inBand {
                return status[i + 1].n
            }
        }
        return status.first?.n
    }
}

// MARK: - 数列求解器

public enum SequenceSolver {
    /// 校验用户输入（用于输入面板实时错误提示）
    public static func validate(_ spec: SequenceSpec, context: EvalContext, name: String = "a") -> String? {
        let exprTrim = spec.expr.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !exprTrim.isEmpty else { return spec.mode == .explicit ? "通项表达式不能为空" : "递推表达式不能为空" }

        let countTrim = spec.count.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !countTrim.isEmpty else { return "项数 N 不能为空" }
        do {
            let countExpr = try ExprParser.parse(countTrim)
            let rawN = try countExpr.evaluate(context)
            guard rawN.isFinite else { return "项数 N 无效" }
            if floor(rawN + 1e-9) < 1 { return "项数 N 至少为 1" }
        } catch let e as ExprError {
            return "项数 N：" + e.message
        } catch {
            return "项数 N 不正确"
        }

        if spec.mode == .recursive {
            let parsedRec: SequenceSpec.ParsedRecurrence
            let parsedExpr: Expr
            do {
                parsedRec = try SequenceSpec.preprocessRecursive(
                    exprTrim,
                    name: name,
                    existingVariables: Set(context.variables.keys)
                )
                parsedExpr = try ExprParser.parse(parsedRec.preprocessed)
            } catch let e as ExprError {
                return e.message
            } catch {
                return "表达式有误"
            }

            let order = parsedRec.order
            let firstItems = SequenceSpec.splitInitialTerms(spec.first)
            if firstItems.isEmpty {
                return SequenceSpec.missingInitialTermsMessage(order: order)
            }
            for (idx, item) in firstItems.prefix(order).enumerated() where item.isEmpty {
                return order == 1 ? "首项不能为空" : "第 \(idx + 1) 个首项不能为空"
            }
            if firstItems.count < order {
                return SequenceSpec.missingInitialTermsMessage(order: order)
            }

            var initialVals: [Double] = []
            initialVals.reserveCapacity(order)
            for (idx, item) in firstItems.prefix(order).enumerated() {
                do {
                    let v = try ExprParser.parse(item).evaluate(context)
                    guard v.isFinite else { return order == 1 ? "首项计算结果无效" : "第 \(idx + 1) 个首项计算结果无效" }
                    initialVals.append(v)
                } catch let e as ExprError {
                    return order == 1 ? e.message : "第 \(idx + 1) 个首项：\(e.message)"
                } catch {
                    return order == 1 ? "首项无法计算" : "第 \(idx + 1) 个首项无法计算"
                }
            }

            var local = context
            local.variables["n"] = Double(spec.startIndex + order - 1)
            for lag in 0..<order {
                local.variables[SequenceSpec.lagVariable(lag)] = initialVals[order - 1 - lag]
            }
            if parsedRec.allowLegacyA {
                local.variables["a"] = initialVals[order - 1]
            }
            do {
                _ = try parsedExpr.evaluate(local)
            } catch let e as ExprError {
                return e.message
            } catch {
                return "递推式无法计算"
            }
        } else {
            let parsedExpr: Expr
            do { parsedExpr = try ExprParser.parse(exprTrim) } catch let e as ExprError { return e.message } catch { return "表达式有误" }
            var local = context
            local.variables["n"] = Double(spec.startIndex)
            do {
                _ = try parsedExpr.evaluate(local)
            } catch let e as ExprError {
                return e.message
            } catch {
                return "通项无法计算"
            }
        }

        if spec.showLimit {
            let limTrim = spec.limitExpr.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !limTrim.isEmpty else { return "请填写极限值 L" }
            do {
                let limVal = try ExprParser.parse(limTrim).evaluate(context)
                guard limVal.isFinite else { return "极限值 L 无效" }
            } catch let e as ExprError {
                return "极限值 L：" + e.message
            } catch {
                return "极限值 L 不正确"
            }

            let epsTrim = spec.epsExpr.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !epsTrim.isEmpty else { return "请填写 ε" }
            do {
                let epsVal = try ExprParser.parse(epsTrim).evaluate(context)
                guard epsVal.isFinite, epsVal > 0 else { return "ε 必须大于 0" }
            } catch let e as ExprError {
                return "ε：" + e.message
            } catch {
                return "ε 不正确"
            }
        }
        return nil
    }

    /// 求解数列几何（支持通项与一阶递推编译加速，以及最多 4 阶线性/非线性递推）
    /// 打开极限带时给 L 的初值：最后几项趋于稳定时取最后一项（保留 4 位小数），否则 nil
    public static func estimatedLimit(_ spec: SequenceSpec, context: EvalContext, name: String = "a") -> String? {
        var s = spec
        s.showLimit = false
        guard let seq = solve(s, context: context, name: name) else { return nil }
        let vals = seq.terms.map(\.value).filter(\.isFinite)
        guard vals.count >= 4, let last = vals.last else { return nil }
        let tail = vals.suffix(4)
        let spread = (tail.max() ?? last) - (tail.min() ?? last)
        let first = vals.first ?? last
        // 最后四项的变化比整体变化小得多，才算“趋于稳定”
        guard spread <= max(1e-9, 0.1 * abs((vals.max() ?? last) - (vals.min() ?? first))) else { return nil }
        let r = (last * 1e4).rounded() / 1e4
        if r == r.rounded(), abs(r) < 1e15 { return String(Int64(r)) }
        return String(r)
    }

    public static func solve(_ spec: SequenceSpec, context: EvalContext, name: String = "a") -> SequenceGeom? {
        let exprTrim = spec.expr.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !exprTrim.isEmpty else { return nil }
        let countTrim = spec.count.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !countTrim.isEmpty,
              let countAST = try? DynamicText.cachedParse(countTrim),
              let rawN = try? countAST.evaluate(context),
              rawN.isFinite else { return nil }

        let requested = max(0, Int(limited: floor(rawN + 1e-9)))
        let actualCount = min(requested, SequenceSpec.maxCount)
        let truncated = requested > SequenceSpec.maxCount

        // 极限带解析
        var limPair: (L: Double, eps: Double)?
        if spec.showLimit {
            let lStr = spec.limitExpr.trimmingCharacters(in: .whitespacesAndNewlines)
            let eStr = spec.epsExpr.trimmingCharacters(in: .whitespacesAndNewlines)
            if !lStr.isEmpty, !eStr.isEmpty,
               let lAST = try? DynamicText.cachedParse(lStr),
               let eAST = try? DynamicText.cachedParse(eStr),
               let lVal = try? lAST.evaluate(context), lVal.isFinite,
               let eVal = try? eAST.evaluate(context), eVal.isFinite, eVal > 0 {
                limPair = (lVal, eVal)
            }
        }

        var terms: [SequenceTerm] = []
        terms.reserveCapacity(actualCount)
        var bandStatus: [(n: Int, inBand: Bool)] = []
        if limPair != nil { bandStatus.reserveCapacity(actualCount) }

        var runningSum = 0.0
        var cobwebFunc: FunctionGeom? = nil
        var cobwebPoints: [Vec2] = []
        var explicitAST: Expr? = nil
        let style: SequenceSpec.PlotStyle

        switch spec.mode {
        case .explicit:
            guard let exprAST = try? DynamicText.cachedParse(exprTrim) else { return nil }
            explicitAST = exprAST
            style = spec.effectiveStyle(name: name)
            let compiled = CompiledExpr(exprAST, variable: "n", vars: context.variables)
            var local = context
            for i in 0..<actualCount {
                let k = spec.startIndex + i
                let val: Double?
                if let compiled {
                    let y = compiled(Double(k))
                    val = y.isFinite ? y : nil
                } else {
                    local.variables["n"] = Double(k)
                    if let y = try? exprAST.evaluate(local), y.isFinite { val = y } else { val = nil }
                }
                if let v = val {
                    runningSum += v
                    terms.append(SequenceTerm(n: k, value: v, partialSum: runningSum))
                    if let lim = limPair {
                        bandStatus.append((k, abs(v - lim.L) < lim.eps))
                    }
                } else if limPair != nil {
                    bandStatus.append((k, false))
                }
            }

        case .recursive:
            guard let parsedRec = try? SequenceSpec.preprocessRecursive(
                exprTrim,
                name: name,
                existingVariables: Set(context.variables.keys)
            ),
                  let exprAST = try? DynamicText.cachedParse(parsedRec.preprocessed) else { return nil }

            let order = parsedRec.order
            style = (spec.plotStyle == .cobweb && order > 1) ? .points : spec.effectiveStyle(name: name)

            let firstItems = SequenceSpec.splitInitialTerms(spec.first)
            guard firstItems.count >= order else { return nil }
            var initialValues: [Double] = []
            initialValues.reserveCapacity(order)
            for item in firstItems.prefix(order) {
                guard !item.isEmpty,
                      let ast = try? DynamicText.cachedParse(item),
                      let v = try? ast.evaluate(context),
                      v.isFinite else { return nil }
                initialValues.append(v)
            }

            // 一阶且不含变量 n 时直接用 CompiledExpr 加速递推
            let usesN = exprAST.variableNames.contains("n")
            let compiledStep = (order == 1 && !usesN)
                ? CompiledExpr(exprAST, variable: SequenceSpec.lagVariable(0), vars: context.variables)
                : nil
            var local = context
            var values: [Double] = []
            values.reserveCapacity(actualCount)

            for i in 0..<actualCount {
                let k = spec.startIndex + i
                let nextVal: Double?
                if i < order {
                    nextVal = initialValues[i]
                } else if let compiledStep {
                    let y = compiledStep(values[i - 1])
                    nextVal = y.isFinite ? y : nil
                } else {
                    // 计算第 k 项 a_k = a_{(k-1)+1}，故递推式里的 n 为 k - 1，a_{n-lag} 为 values[i - 1 - lag]
                    local.variables["n"] = Double(k - 1)
                    for lag in 0..<order {
                        local.variables[SequenceSpec.lagVariable(lag)] = values[i - 1 - lag]
                    }
                    if parsedRec.allowLegacyA {
                        local.variables["a"] = values[i - 1]
                    }
                    if let y = try? exprAST.evaluate(local), y.isFinite { nextVal = y } else { nextVal = nil }
                }
                guard let v = nextVal, v.isFinite else {
                    if limPair != nil { bandStatus.append((k, false)) }
                    break
                }
                values.append(v)
                runningSum += v
                terms.append(SequenceTerm(n: k, value: v, partialSum: runningSum))
                if let lim = limPair {
                    bandStatus.append((k, abs(v - lim.L) < lim.eps))
                }
            }

            if style == .cobweb, order == 1, let aFirst = initialValues.first {
                // 蛛网图（仅一阶递推）：g 中的 n 视为常数 1，画 y = g(x) 和 y = x，再画蛛网折线
                var renameTargets: Set<String> = [SequenceSpec.lagVariable(0)]
                if parsedRec.allowLegacyA { renameTargets.insert("a") }
                let gx = SolverContext.renaming(exprAST, renameTargets, to: "x")
                var varsN1 = context.variables(for: [spec.expr])
                varsN1["n"] = 1
                let fn = FunctionGeom(form: .graph(gx), tMin: nil, tMax: nil, variables: varsN1)
                cobwebFunc = fn

                if actualCount > 0 {
                    var cobVals: [Double] = [aFirst]
                    if !usesN {
                        // 递推不含 n 时直接复用已算好的 terms，保证数值完全一致
                        cobVals = terms.map(\.value)
                    } else {
                        // 含 n 时按 y = g(x, 1) 迭代，保证折线顶点严格落在曲线 y = g(x) 上
                        cobVals.reserveCapacity(actualCount)
                        var x = aFirst
                        for _ in 1..<actualCount {
                            guard let p = fn.point(at: x), p.y.isFinite else { break }
                            x = p.y
                            cobVals.append(x)
                        }
                    }
                    if let firstVal = cobVals.first {
                        cobwebPoints.reserveCapacity(max(1, cobVals.count * 2 - 1))
                        cobwebPoints.append(Vec2(firstVal, 0))
                        if cobVals.count == 1 {
                            cobwebPoints.append(Vec2(firstVal, firstVal))
                        } else {
                            for i in 0..<(cobVals.count - 1) {
                                let xk = cobVals[i]
                                let xNext = cobVals[i + 1]
                                cobwebPoints.append(Vec2(xk, xNext))
                                cobwebPoints.append(Vec2(xNext, xNext))
                            }
                        }
                    }
                }
            }
        }

        let limitBand: SequenceLimitBand? = limPair.map { lim in
            SequenceLimitBand(limit: lim.L, epsilon: lim.eps, n0: SequenceGeom.computeN0(status: bandStatus))
        }

        return SequenceGeom(
            mode: spec.mode,
            plotStyle: style,
            startIndex: spec.startIndex,
            requestedCount: requested,
            truncated: truncated,
            terms: terms,
            showPartialSums: spec.showPartialSums,
            cobwebFunc: cobwebFunc,
            cobwebPoints: cobwebPoints,
            limitBand: limitBand,
            explicitExpr: explicitAST,
            variables: context.variables,
            showNotes: spec.showNotes
        )
    }
}
