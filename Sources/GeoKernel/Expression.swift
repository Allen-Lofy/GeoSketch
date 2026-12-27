import Foundation

/// 数学表达式（函数图像、动态文本、度量共用）
public indirect enum Expr: Equatable, Sendable {
    case number(Double)
    case variable(String)
    case negate(Expr)
    case binary(Character, Expr, Expr)   // + - * / ^
    case call(String, [Expr])
    case integral(variable: String, lower: Expr, upper: Expr, body: Expr)
}

public struct ExprError: LocalizedError, CustomStringConvertible, Equatable {
    public let message: String
    public init(_ m: String) { message = m }
    public var description: String { message }
}

// MARK: - 解析

public enum ExprParser {
    /// 数学函数（单参数，可写成 sin x / sinx / sin(x)）
    static let mathFunctions: Set<String> = [
        "sin", "cos", "tan", "cot", "sec", "csc", "asin", "acos", "atan", "arcsin", "arccos", "arctan",
        "sinh", "cosh", "tanh", "sqrt", "cbrt", "abs", "ln", "log", "lg", "exp", "floor", "ceil",
        "round", "sign", "sgn", "frac",
    ]
    /// 多参数 / 几何度量函数（必须带括号）
    static let otherFunctions: Set<String> = [
        "min", "max", "len", "dist", "angle", "signedAngle", "directedAngle", "area", "perimeter", "slope", "radius", "x", "y",
        "len3d", "angle3d", "mod", "root",
    ]
    // 单独登记，避免改变二维表达式中 z(x+1)^2 等隐式乘法的优先级。
    static let spaceMeasures: Set<String> = ["area", "volume", "surface", "radius", "dist", "angle3", "x", "y", "z", "dot3", "angleVec", "norm3"]
    /// LaTeX 里可以直接写的希腊字母（作变量名）
    static let greek: Set<String> = [
        "pi", "theta", "alpha", "beta", "gamma", "delta", "lambda", "mu", "omega", "phi", "varphi",
        "rho", "sigma", "tau", "varepsilon", "epsilon",
    ]

    /// 是否为内置数学函数或几何度量函数
    public static func isBuiltinFunction(_ name: String) -> Bool {
        mathFunctions.contains(name) || otherFunctions.contains(name)
    }

    enum Token: Equatable {
        case num(Double), ident(String), op(Character), lparen, rparen, comma, bar
        case integral(Expr, Expr)
        /// ⌊ ⌋、⌈ ⌉、\{ \}（小数部分）
        case lfloor, rfloor, lceil, rceil, lfrac, rfrac
    }

    public static func parse(_ source: String) throws -> Expr {
        guard source.utf8.count <= 20_000 else { throw ExprError("式子太长") }
        let tokens = try tokenize(source)
        guard tokens.count <= 4000 else { throw ExprError("式子太长") }
        var p = Parser(tokens: tokens)
        let e = try p.expression()
        guard p.pos == tokens.count else { throw ExprError("无法识别：\(p.describeRest())") }
        return e
    }

    static func tokenize(_ s: String) throws -> [Token] {
        var out: [Token] = []
        let chars = Array(s)
        var i = 0
        while i < chars.count {
            let c = chars[i]
            if c.isWhitespace { i += 1; continue }
            // LaTeX 写法：\sqrt{x}、\frac{a}{b}、\sin x、\lfloor x\rfloor ……
            if c == "\\" {
                try latexCommand(chars, &i, &out)
                continue
            }
            if c.isASCIIDigit || (c == "." && i + 1 < chars.count && chars[i + 1].isASCIIDigit) {
                var j = i
                while j < chars.count, chars[j].isASCIIDigit || chars[j] == "." { j += 1 }
                // 科学计数法 1e-3
                if j < chars.count, chars[j] == "e" || chars[j] == "E",
                   j + 1 < chars.count, chars[j + 1].isASCIIDigit || ((chars[j + 1] == "-" || chars[j + 1] == "+") && j + 2 < chars.count && chars[j + 2].isASCIIDigit) {
                    j += 2
                    while j < chars.count, chars[j].isASCIIDigit { j += 1 }
                }
                guard let v = Double(String(chars[i..<j])) else { throw ExprError("数字格式错误") }
                out.append(.num(v))
                i = j
                continue
            }
            if c.isLetter || c == "π" || c == "θ" {
                var j = i + 1
                if c != "π" {
                    while j < chars.count, chars[j].isLetter || chars[j].isASCIIDigit || chars[j] == "_" || "'′’ʹ".contains(chars[j]) {
                        // A_1、A_{1} 这类名字
                        j += 1
                    }
                    if j < chars.count, chars[j] == "{", let close = chars[j...].firstIndex(of: "}"), chars[j - 1] == "_" {
                        j = close + 1
                    }
                }
                var name = plainPrimes(String(chars[i..<j])).replacingOccurrences(of: "{", with: "").replacingOccurrences(of: "}", with: "")
                if name == "π" { name = "pi" }
                if name == "θ" { name = "theta" }
                out.append(contentsOf: splitIdentifier(name))
                i = j
                continue
            }
            switch c {
            case "+", "-", "/", "^": out.append(.op(c))
            case "−": out.append(.op("-"))
            case "*", "·", "×":
                if c == "*", i + 1 < chars.count, chars[i + 1] == "*" { out.append(.op("^")); i += 1 }
                else { out.append(.op("*")) }
            case "÷": out.append(.op("/"))
            case "²": out.append(.op("^")); out.append(.num(2))
            case "³": out.append(.op("^")); out.append(.num(3))
            case "√": out.append(.ident("sqrt"))
            case "(", "[", "{": out.append(.lparen)
            case ")", "]", "}": out.append(.rparen)
            case "⌊": out.append(.lfloor)
            case "⌋": out.append(.rfloor)
            case "⌈": out.append(.lceil)
            case "⌉": out.append(.rceil)
            case "%": out.append(.op("%"))
            case ",": out.append(.comma)
            case "|": out.append(.bar)
            default: throw ExprError("不认识的符号“\(c)”")
            }
            i += 1
        }
        return out
    }

    /// 读 LaTeX 命令（i 指向反斜杠），把它翻译成普通记号
    static func latexCommand(_ chars: [Character], _ i: inout Int, _ out: inout [Token]) throws {
        var j = i + 1
        guard j < chars.count else { throw ExprError("反斜杠后面缺少命令") }
        // \{ \} \| 以及 \, \; \! \  （间距）
        if !(chars[j].isASCII && chars[j].isLetter) {
            switch chars[j] {
            case "{": out.append(.lfrac)
            case "}": out.append(.rfrac)
            case "|": out.append(.bar)
            case ",", ";", "!", " ", ":", ">": break
            default: throw ExprError("不认识的命令“\\\(chars[j])”")
            }
            i = j + 1
            return
        }
        while j < chars.count, chars[j].isASCII, chars[j].isLetter { j += 1 }
        let cmd = String(chars[(i + 1)..<j])
        i = j
        func skipSpaces() { while i < chars.count, chars[i] == " " { i += 1 } }
        /// {…} 或单个字符 / 一串数字
        func group() throws -> String {
            skipSpaces()
            guard i < chars.count else { throw ExprError("\\\(cmd) 后面缺少内容") }
            let open = chars[i], close: Character = open == "{" ? "}" : (open == "[" ? "]" : " ")
            if close == " " {
                var k = i + 1
                if open.isASCIIDigit { while k < chars.count, chars[k].isASCIIDigit { k += 1 } }
                if open == "\\" { while k < chars.count, chars[k].isASCII, chars[k].isLetter { k += 1 } }
                defer { i = k }
                return String(chars[i..<k])
            }
            var depth = 0, k = i
            while k < chars.count {
                if chars[k] == open { depth += 1 }
                if chars[k] == close { depth -= 1; if depth == 0 { break } }
                k += 1
            }
            guard k < chars.count else { throw ExprError("\\\(cmd) 缺少“\(close)”") }
            defer { i = k + 1 }
            return String(chars[(i + 1)..<k])
        }
        switch cmd {
        case "int", "intop":
            var lower: Expr?, upper: Expr?
            for _ in 0..<2 {
                skipSpaces()
                guard i < chars.count, chars[i] == "_" || chars[i] == "^" else { break }
                let subscripted = chars[i] == "_"
                i += 1
                let value = try group()
                guard !value.contains("\\int") else { throw ExprError("曲线暂不支持嵌套积分") }
                let bound = try parse(value)
                if subscripted { lower = bound } else { upper = bound }
            }
            guard let lower, let upper else { throw ExprError("定积分需要上下限，例如 ∫₀ˣ t dt") }
            out.append(.integral(lower, upper))
        case "differentialD": out.append(.ident("d"))
        case "left", "right", "big", "Big", "bigg", "Bigg", "bigl", "bigr", "Bigl", "Bigr", "displaystyle":
            // \left. 之类的空定界符
            if (cmd == "left" || cmd == "right"), i < chars.count, chars[i] == "." { i += 1 }
        case "cdot", "times", "ast": out.append(.op("*"))
        case "div": out.append(.op("/"))
        case "bmod", "mod": out.append(.op("%"))
        case "lfloor": out.append(.lfloor)
        case "rfloor": out.append(.rfloor)
        case "lceil": out.append(.lceil)
        case "rceil": out.append(.rceil)
        case "lvert", "rvert", "vert", "mid": out.append(.bar)
        case "lbrace": out.append(.lfrac)
        case "rbrace": out.append(.rfrac)
        case "frac", "dfrac", "tfrac": out.append(.ident("\\frac"))
        case "sqrt":
            skipSpaces()
            if i < chars.count, chars[i] == "[" {
                let n = try group()
                out.append(contentsOf: [.ident("\\root"), .lparen] + (try tokenize(n)) + [.rparen])
            } else {
                out.append(.ident("sqrt"))
            }
        case "log":
            if i < chars.count, chars[i] == "_" {
                i += 1
                let base = try group()
                out.append(contentsOf: [.ident("\\log"), .lparen] + (try tokenize(base)) + [.rparen])
            } else {
                out.append(.ident("log"))
            }
        case "operatorname", "mathrm", "text", "mathit", "rm":
            let name = try group().trimmingCharacters(in: .whitespaces)
            out.append(contentsOf: splitIdentifier(name))
        default:
            if mathFunctions.contains(cmd) || otherFunctions.contains(cmd) || spaceMeasures.contains(cmd) || greek.contains(cmd) {
                out.append(.ident(cmd))
            } else if let f = mathFunctions.sorted(by: { $0.count > $1.count }).first(where: { cmd.hasPrefix($0) }) {
                // \sinx → \sin x
                out.append(.ident(f))
                out.append(contentsOf: splitIdentifier(String(cmd.dropFirst(f.count))))
            } else {
                throw ExprError("不认识的命令“\\\(cmd)”")
            }
        }
    }

    /// sinx → sin x；2pix 之类交给求值阶段拆分
    static func splitIdentifier(_ name: String) -> [Token] {
        if mathFunctions.contains(name) || otherFunctions.contains(name) || spaceMeasures.contains(name) { return [.ident(name)] }
        for f in mathFunctions.sorted(by: { $0.count > $1.count }) where name.hasPrefix(f) && name.count > f.count {
            let rest = String(name.dropFirst(f.count))
            if rest.first?.isLetter == true { return [.ident(f)] + splitIdentifier(rest) }
        }
        return [.ident(name)]
    }

    struct Parser {
        let tokens: [Token]
        var pos = 0
        var absDepth = 0
        var depth = 0

        /// 括号、负号一层套一层太多时报错，不然会把程序的栈用完
        mutating func deeper(_ body: (inout Parser) throws -> Expr) throws -> Expr {
            guard depth < 50 else { throw ExprError("括号或负号套得太多了") }
            depth += 1
            defer { depth -= 1 }
            return try body(&self)
        }

        var peek: Token? { pos < tokens.count ? tokens[pos] : nil }
        mutating func next() -> Token? { defer { pos += 1 }; return peek }

        func describeRest() -> String {
            tokens[pos...].prefix(3).map { t -> String in
                switch t {
                case .num(let v): return AxesLayoutFormat.format(v)
                case .integral: return "∫"
                case .ident(let s): return s
                case .op(let c): return String(c)
                case .lparen: return "("
                case .rparen: return ")"
                case .comma: return ","
                case .bar: return "|"
                case .lfloor: return "⌊"
                case .rfloor: return "⌋"
                case .lceil: return "⌈"
                case .rceil: return "⌉"
                case .lfrac: return "\\{"
                case .rfrac: return "\\}"
                }
            }.joined(separator: " ")
        }

        mutating func expression() throws -> Expr { try deeper { try $0.sum() } }

        private mutating func sum() throws -> Expr {
            var lhs = try term(), count = 0
            while case .op(let c)? = peek, c == "+" || c == "-" {
                pos += 1
                count += 1
                guard count <= 500 else { throw ExprError("式子太长（最多 500 项相加）") }     // 求值时一项套一项，太多会把栈用完
                lhs = .binary(c, lhs, try term())
            }
            return lhs
        }

        mutating func term() throws -> Expr {
            var lhs = try unary(), count = 0
            while true {
                count += 1
                guard count <= 500 else { throw ExprError("式子太长（最多 500 项相乘）") }
                if case .op(let c)? = peek, c == "*" || c == "/" || c == "%" {
                    pos += 1
                    lhs = .binary(c, lhs, try unary())
                } else if startsOperand(peek) {
                    // 隐式乘法：2x、3(x+1)、(x+1)(x-1)
                    lhs = .binary("*", lhs, try power())
                } else {
                    return lhs
                }
            }
        }

        func startsOperand(_ t: Token?) -> Bool {
            switch t {
            case .num?, .ident?, .integral?, .lparen?, .lfloor?, .lceil?, .lfrac?: return true
            default: return false
            }
        }

        mutating func unary() throws -> Expr {
            if case .op("-")? = peek { pos += 1; return .negate(try deeper { try $0.unary() }) }
            if case .op("+")? = peek { pos += 1; return try deeper { try $0.unary() } }
            return try power()
        }

        mutating func power() throws -> Expr {
            let grouped = peek == .lparen
            var base = try primary()
            if case .op("^")? = peek {
                // (ax)^2 的括号要留住：写成 (ax)^1 的平方，和 ax^2（a·x²）区分开
                if grouped, case .variable(let n) = base, n.count > 1, n.allSatisfy(\.isLetter), !ExprParser.greek.contains(n) { base = .binary("^", base, .number(1)) }
                pos += 1
                return .binary("^", base, try deeper { try $0.unary() })   // 右结合，允许 2^-1
            }
            return base
        }

        mutating func primary() throws -> Expr {
            guard let t = next() else { throw ExprError("表达式不完整") }
            switch t {
            case .num(let v):
                return .number(v)
            case .integral(let lower, let upper):
                return try integral(lower, upper)
            case .lparen:
                let e = try expression()
                guard case .rparen? = next() else { throw ExprError("缺少右括号") }
                return e
            case .lfloor, .lceil, .lfrac:
                let (name, close): (String, Token) = t == .lfloor ? ("floor", .rfloor) : (t == .lceil ? ("ceil", .rceil) : ("frac", .rfrac))
                let e = try expression()
                guard next() == close else { throw ExprError(name == "frac" ? "缺少右侧的 \\}" : (name == "floor" ? "缺少 \\rfloor" : "缺少 \\rceil")) }
                return .call(name, [e])
            case .bar:
                absDepth += 1
                let e = try expression()
                absDepth -= 1
                guard case .bar? = next() else { throw ExprError("缺少右侧的 |") }
                return .call("abs", [e])
            case .ident("\\frac"):
                // \frac{a}{b}
                let a = try primary(), b = try primary()
                return .binary("/", a, b)
            case .ident("\\root"):
                // \sqrt[n]{x}
                let n = try primary()
                return .call("root", [n, try argument()])
            case .ident("\\log"):
                // \log_a x、\log_{a}(x)
                let base = try primary()
                return .call("log", [base, try argument()])
            case .ident(let name):
                if case .lparen? = peek {
                    if ExprParser.isBuiltinFunction(name) || ExprParser.spaceMeasures.contains(name) {
                        pos += 1
                        var args: [Expr] = []
                        if case .rparen? = peek { pos += 1 } else {
                            while true {
                                // area(sec) 中的 sec 是截面名，单独出现时不把它当作正割函数。
                                if ExprParser.spaceMeasures.contains(name),
                                   case .ident(let key)? = peek, ExprParser.mathFunctions.contains(key),
                                   pos + 1 < tokens.count, tokens[pos + 1] == .comma || tokens[pos + 1] == .rparen {
                                    args.append(.variable(key))
                                    pos += 1
                                } else {
                                    args.append(try expression())
                                }
                                guard let t2 = next() else { throw ExprError("缺少右括号") }
                                if t2 == .rparen { break }
                                guard t2 == .comma else { throw ExprError("参数之间应该用逗号分隔") }
                            }
                        }
                        return .call(name, args)
                    } else {
                        // 单参数调用如 a(5)、b(k)、S_a(5)、S(5)：求值时若是数列则取项/前 n 项和，否则退回隐式乘法
                        let saved = pos
                        pos += 1
                        if case .rparen? = peek {
                            pos = saved
                        } else {
                            let arg = try expression()
                            if case .rparen? = peek {
                                pos += 1
                                return .call(name, [arg])
                            }
                            pos = saved
                        }
                    }
                }
                if ExprParser.mathFunctions.contains(name), case .op("^")? = peek {
                    // \sin^2 x = (sin x)²
                    pos += 1
                    let p = try primary()
                    let arg: Expr
                    if case .lparen? = peek { arg = try primary() } else { arg = try power() }
                    return .binary("^", .call(name, [arg]), p)
                }
                if ExprParser.mathFunctions.contains(name) {
                    // sin x、sin 2x：参数为紧跟的一个幂
                    return .call(name, [try power()])
                }
                return .variable(name)
            default:
                throw ExprError("这里需要一个数或变量")
            }
        }

        /// 只在积分式里识别 dt、\mathrm{d}t、\differentialD t，保留普通滑块名 dt。
        mutating func integral(_ lower: Expr, _ upper: Expr) throws -> Expr {
            var body: [Token] = [], depth = 0
            while let token = peek {
                switch token {
                case .integral: throw ExprError("曲线暂不支持嵌套积分")
                case .lparen, .lfloor, .lceil, .lfrac: depth += 1
                case .rparen, .rfloor, .rceil, .rfrac: depth -= 1
                case .ident(let name) where depth == 0:
                    var variable: String?
                    if name == "d", pos + 1 < tokens.count, case .ident(let v) = tokens[pos + 1] {
                        variable = v
                        pos += 1
                    } else if name.count >= 2, name.dropLast().last == "d" {
                        // MathLive 常把 t dt 连写为 tdt。
                        if name.count > 2 { body.append(.ident(String(name.dropLast(2)))) }
                        variable = String(name.suffix(1))
                    }
                    if let variable {
                        guard variable.count == 1 && variable.first?.isLetter == true || variable == "theta" else {
                            throw ExprError("积分变量请用单个字母")
                        }
                        if body.isEmpty { body.append(.num(1)) } // ∫₀ˣ dt = x
                        var parser = Parser(tokens: body)
                        let integrand = try parser.expression()
                        guard parser.pos == body.count else { throw ExprError("被积函数不完整") }
                        pos += 1
                        return .integral(variable: variable, lower: lower, upper: upper, body: integrand)
                    }
                default: break
                }
                if depth < 0 || (depth == 0 && token == .comma) { break }
                body.append(token)
                pos += 1
            }
            throw ExprError("请在被积函数后写积分变量，例如 dt")
        }

        /// 函数的参数：括号里的整体，或紧跟的一个幂（\sqrt[3] x、\log_2 8）
        mutating func argument() throws -> Expr {
            if case .lparen? = peek { return try primary() }
            return try power()
        }
    }
}

extension Int {
    /// 小数换成整数。不是数的当 0，大得离谱的收到范围以内（直接 Int(…) 会让程序退出）
    public init(limited v: Double, _ most: Double = 1e15) {
        let top = Swift.min(most, Int.bitWidth == 32 ? 1e9 : 1e15)      // 网页内核的 Int 只有 32 位
        self = v.isNaN ? 0 : Int(Swift.max(-top, Swift.min(top, v)))
    }
}

extension Int64 {
    public init(limited v: Double) { self = v.isNaN ? 0 : Int64(Swift.max(-1e15, Swift.min(1e15, v))) }
}

/// 不依赖 AppKit 的数字格式化
public enum AxesLayoutFormat {
    public static func format(_ v: Double, decimals: Int = 4) -> String {
        if !v.isFinite { return v.isNaN ? "?" : (v > 0 ? "\\infty" : "-\\infty") }
        if abs(v - v.rounded()) < pow(10, -Double(decimals)) / 2 { return abs(v) < 9e18 ? String(Int64(v.rounded())) : "\(v)" }
        var s = String(format: "%.\(decimals)f", v)
        while s.hasSuffix("0") { s.removeLast() }
        if s.hasSuffix(".") { s.removeLast() }
        if s == "-0" { s = "0" }
        return s
    }
}

// MARK: - 求值

public struct EvalContext {
    public var variables: [String: Double]
    /// 按名字查找画板里的对象几何（度量函数用）
    public var object: (String) -> Geometry?
    /// 按名字查找立体图形中的点的三维坐标
    public var space: (String) -> SpacePoint?
    /// 独立三维画板的按名查询，与二维模板里的点分开。
    public var spaceObject: ((String) -> SpaceGeometry?)?

    public init(variables: [String: Double] = [:], object: @escaping (String) -> Geometry? = { _ in nil },
                space: @escaping (String) -> SpacePoint? = { _ in nil }) {
        self.variables = variables
        self.object = object
        self.space = space
    }

    /// 内部查找键：默认数列（画板上叫 a 的数列或第一个数列，供 S(k) 简写使用）
    public static let defaultSequenceKey = "\0seq"

    public static func of(_ sketch: Sketch, geometry: [UUID: Geometry], space: [UUID: SpacePoint] = [:]) -> EvalContext {
        let vars = Solver.includingAngles(sketch.objects, geometry: geometry, variables: Solver.variables(of: sketch))
        return of(sketch, result: SolveResult(geometry: geometry, variables: vars, space: space))
    }

    public static func of(_ sketch: Sketch, result: SolveResult) -> EvalContext {
        let byName = Dictionary(sketch.objects.map { ($0.name, $0.id) }, uniquingKeysWith: { a, _ in a })
        let defaultSeq = sketch.objects.first { $0.kind == .sequence && $0.name == "a" }?.id
            ?? sketch.objects.first { $0.kind == .sequence }?.id
        return EvalContext(variables: result.variables,
                           object: { name in
                               if name == defaultSequenceKey { return defaultSeq.flatMap { result.geometry[$0] } }
                               return byName[name].flatMap { result.geometry[$0] }
                           },
                           space: { name in byName[name].flatMap { result.space[$0] } })
    }
}

extension Expr {
    public func evaluate(_ ctx: EvalContext) throws -> Double {
        if case .call = self, let m = measure, let v = ctx.variables[m.key] { return v }
        switch self {
        case .number(let v):
            return v
        case .variable(let name):
            return try Self.lookup(name, ctx)
        case .integral(let variable, let lower, let upper, let body):
            let a = try lower.evaluate(ctx), b = try upper.evaluate(ctx)
            guard let f = CompiledExpr(body, variable: variable, vars: ctx.variables) else {
                var local = ctx
                local.variables[variable] = 0
                _ = try body.evaluate(local) // 保留未知变量等具体错误
                throw ExprError("被积函数请使用数值表达式")
            }
            // 每个曲线采样点都有独立预算，避免在奇点附近长时间阻塞画布。
            return FunctionFeatures.adaptive({ t in
                let y = f(t)
                return y.isFinite ? y : nil
            }, a, b, tol: 1e-9, maxEvaluations: 1024) ?? .nan
        case .negate(let e):
            return -(try e.evaluate(ctx))
        case .binary(let op, let l, _) where op != "^" && l.isChain:
            return try chain(ctx)
        case .binary(let op, let l, let r):
            // a(x-h)^2：当 a 是普通变量而非数列时，乘方优先级高于隐式乘法，按 a * (x-h)^2 求值
            if op == "^", case .call(let fn, let args) = l, args.count == 1,
               !ExprParser.isBuiltinFunction(fn), !(ctx.spaceObject != nil && ExprParser.spaceMeasures.contains(fn)),
               Self.resolveSequenceCall(fn, ctx) == nil {
                let coeff = try Self.lookup(fn, ctx)
                let base = try args[0].evaluate(ctx)
                let exp = try r.evaluate(ctx)
                return coeff * Self.power(base, exp)
            }
            // ax^2 是 a·x^2，不是 (ax)^2
            if op == "^", case .variable(let n) = l, let ls = Self.productLetters(n, { ctx.variables[$0] != nil }) {
                let exp = try r.evaluate(ctx)
                return try ls.dropLast().reduce(Self.power(try Self.lookup(ls.last!, ctx), exp)) { $0 * (try Self.lookup($1, ctx)) }
            }
            return try Self.apply(op, try l.evaluate(ctx), try r.evaluate(ctx))
        case .call(let name, let args):
            return try Self.call(name, args, ctx)
        }
    }

    private static func apply(_ op: Character, _ a: Double, _ b: Double) throws -> Double {
        switch op {
        case "+": return a + b
        case "-": return a - b
        case "*": return a * b
        case "/": return a / b
        case "%": return mod(a, b)
        case "^": return power(a, b)
        default: throw ExprError("未知运算")
        }
    }

    private var isChain: Bool { if case .binary(let op, _, _) = self { return op != "^" }; return false }

    /// a + b − c·d…：从左往右一项一项算。几百项连加时不会一层套一层，后台线程的栈小，套多了会用完
    private func chain(_ ctx: EvalContext) throws -> Double {
        var rest: [(Character, Expr)] = [], first = self
        while case .binary(let op, let l, let r) = first, op != "^" { rest.append((op, r)); first = l }
        var v = try first.evaluate(ctx)
        for (op, r) in rest.reversed() { v = try Self.apply(op, v, try r.evaluate(ctx)) }
        return v
    }

    /// 乘方；负数开奇数次方：(-8)^(1/3) = -2
    static func power(_ a: Double, _ b: Double) -> Double {
        if b == 2 { return a * a }
        if a < 0, b != b.rounded() {
            let inv = 1 / b
            if abs(inv - inv.rounded()) < 1e-9, inv.rounded().truncatingRemainder(dividingBy: 2) != 0 { return -pow(-a, b) }
        }
        return pow(a, b)
    }
    /// v 的 n 次方根；负数开奇数次方取负根
    static func nthRoot(_ n: Double, _ v: Double) -> Double {
        if v < 0, n == n.rounded(), n.truncatingRemainder(dividingBy: 2) != 0 { return -pow(-v, 1 / n) }
        return pow(v, 1 / n)
    }

    /// 取模：结果与除数同号（-1 mod 3 = 2）
    static func mod(_ a: Double, _ b: Double) -> Double { a - b * floor(a / b) }

    static func lookup(_ name: String, _ ctx: EvalContext) throws -> Double {
        if let v = ctx.variables[name] { return v }
        switch name {
        case "pi": return .pi
        case "e": return M_E
        default: break
        }
        // xy → x·y
        if name.count > 1 {
            var product = 1.0
            var ok = true
            for ch in name {
                let s = String(ch)
                if let v = ctx.variables[s] { product *= v }
                else if s == "e" { product *= M_E }
                else { ok = false; break }
            }
            if ok { return product }
        }
        if let c = ObjectRefs.subscripted(name), let p = ctx.object(c.point)?.asPoint { return c.axis == "x" ? p.x : p.y }
        throw ExprError("未知变量“\(name)”")
    }

    static func call(_ name: String, _ args: [Expr], _ ctx: EvalContext) throws -> Double {
        if let lookup = ctx.spaceObject, let value = try spaceMeasure(name, args, lookup) { return value }
        func num(_ i: Int) throws -> Double {
            guard i < args.count else { throw ExprError("\(name) 缺少参数") }
            return try args[i].evaluate(ctx)
        }
        func geo(_ i: Int) throws -> Geometry {
            guard i < args.count, case .variable(let n) = args[i] else { throw ExprError("\(name) 的参数应该是对象名") }
            guard let g = ctx.object(n), g.isDefined else { throw ExprError("找不到对象“\(n)”") }
            return g
        }
        func pt(_ i: Int) throws -> Vec2 {
            guard let p = try geo(i).asPoint else { throw ExprError("\(name) 的第 \(i + 1) 个参数应该是点") }
            return p
        }

        switch name {
        case "sin": return sin(try num(0))
        case "cos": return cos(try num(0))
        case "tan": return tan(try num(0))
        case "cot": return 1 / tan(try num(0))
        case "sec": return 1 / cos(try num(0))
        case "csc": return 1 / sin(try num(0))
        case "asin", "arcsin": return asin(try num(0))
        case "acos", "arccos": return acos(try num(0))
        case "atan", "arctan": return atan(try num(0))
        case "sinh": return sinh(try num(0))
        case "cosh": return cosh(try num(0))
        case "tanh": return tanh(try num(0))
        case "sqrt": return (try num(0)).squareRoot()
        case "cbrt": return cbrt(try num(0))
        case "abs": return abs(try num(0))
        case "ln": return log(try num(0))
        case "log":
            return args.count >= 2 ? log(try num(1)) / log(try num(0)) : log10(try num(0))
        case "lg": return log10(try num(0))
        case "exp": return exp(try num(0))
        case "floor": return floor(try num(0))
        case "ceil": return ceil(try num(0))
        case "round": return (try num(0)).rounded()
        case "sign", "sgn": let v = try num(0); return v > 0 ? 1 : (v < 0 ? -1 : 0)
        case "frac": let v = try num(0); return v - floor(v)
        case "mod": return mod(try num(0), try num(1))
        case "root":
            return nthRoot(try num(0), try num(1))
        case "min": return try args.indices.map(num).min() ?? .nan
        case "max": return try args.indices.map(num).max() ?? .nan

        case "x", "y":
            // x(A) 是点的坐标；x(x+1) 之类是乘法
            if args.count == 1, case .variable(let n) = args[0], let g = ctx.object(n), let p = g.asPoint {
                return name == "x" ? p.x : p.y
            }
            let v = try lookup(name, ctx)
            return try args.reduce(v) { $0 * (try $1.evaluate(ctx)) }

        case "len", "dist":
            if args.count == 2 {
                let a = try pt(0)
                switch try geo(1) {
                case .point(let b): return a.distance(to: b)
                case .line(let l):
                    let full = LineGeom(p: l.p, q: l.q, kind: .line)
                    return full.distance(to: a)
                case .circle(let c, let r): return abs(a.distance(to: c) - r)
                default: throw ExprError("\(name) 不支持这种对象")
                }
            }
            switch try geo(0) {
            case .line(let l) where l.kind.isFinite: return l.p.distance(to: l.q)
            case .circle(_, let r): return 2 * .pi * r
            default: throw ExprError("len 需要一条线段，或两个点")
            }

        case "angle":
            // ∠ABC，单位为度，范围 [0, 180]
            let a = try pt(0), b = try pt(1), c = try pt(2)
            let u = a - b, v = c - b
            guard u.length > 0, v.length > 0 else { return .nan }
            return acos(max(-1, min(1, u.dot(v) / (u.length * v.length)))) * 180 / .pi

        case "signedAngle":
            // ∠ABC 的有向版本：从 BA 逆时针转到 BC，逆时针为正，单位度，范围 (-180, 180]
            let a = try pt(0), b = try pt(1), c = try pt(2)
            let u = a - b, v = c - b
            guard u.length > 0, v.length > 0 else { return .nan }
            return atan2(u.x * v.y - u.y * v.x, u.dot(v)) * 180 / .pi

        case "directedAngle":
            // ∠ABC 的有向版本：从 BA 逆时针转到 BC，单位度，范围 [0, 360)
            let a = try pt(0), b = try pt(1), c = try pt(2)
            let u = a - b, v = c - b
            guard u.length > 0, v.length > 0 else { return .nan }
            var deg = atan2(u.x * v.y - u.y * v.x, u.dot(v)) * 180 / .pi
            if deg < 0 { deg += 360 }
            return deg

        case "area":
            switch try geo(0) {
            case .polygon(let pts): return abs(Self.shoelace(pts))
            case .fill(let f): return f.area
            case .circle(_, let r): return .pi * r * r
            default: throw ExprError("area 需要多边形或圆")
            }

        case "perimeter":
            switch try geo(0) {
            case .polygon(let pts):
                return pts.indices.reduce(0) { $0 + pts[$1].distance(to: pts[($1 + 1) % pts.count]) }
            case .circle(_, let r): return 2 * .pi * r
            default: throw ExprError("perimeter 需要多边形或圆")
            }

        case "radius":
            guard case .circle(_, let r) = try geo(0) else { throw ExprError("radius 需要圆") }
            return r

        case "len3d":
            // 立体图形中两点的真实（空间）距离
            func sp(_ i: Int) throws -> SpacePoint {
                guard i < args.count, case .variable(let n) = args[i], let p = ctx.space(n) else {
                    throw ExprError("len3d 的参数应该是立体图形上的点")
                }
                return p
            }
            let a = try sp(0), b = try sp(1)
            guard a.solid == b.solid else { throw ExprError("两点不在同一个立体图形上") }
            return a.p.distance(to: b.p)

        case "angle3d":
            func sp(_ i: Int) throws -> SpacePoint {
                guard i < args.count, case .variable(let n) = args[i], let p = ctx.space(n) else {
                    throw ExprError("angle3d 的参数应该是立体图形上的点")
                }
                return p
            }
            let a = try sp(0), b = try sp(1), c = try sp(2)
            let u = a.p - b.p, w = c.p - b.p
            guard u.length > 0, w.length > 0 else { return .nan }
            return acos(max(-1, min(1, u.dot(w) / (u.length * w.length)))) * 180 / .pi

        case "slope":
            guard case .line(let l) = try geo(0) else { throw ExprError("slope 需要直线") }
            let d = l.direction
            return d.y / d.x

        default:
            if args.count == 1 {
                // 数列求项 / 求前 n 项和：a(5)、b(5)、S_a(5)、S(5)
                if let (seq, isSum) = resolveSequenceCall(name, ctx) {
                    let k = try num(0)
                    guard k.isFinite, abs(k - k.rounded()) < 1e-6 else { return .nan }
                    let idx = Int(limited: k.rounded(), 1e9)
                    return (isSum ? seq.partialSum(at: idx) : seq.term(at: idx)) ?? .nan
                }
                // 普通变量与括号的隐式乘法：a(x+1)、k(n-1)
                let v = try lookup(name, ctx)
                return v * (try num(0))
            }
            throw ExprError("未知函数“\(name)”")
        }
    }

    /// 识别数列调用：a(k) 取第 k 项；S_a(k) / S(k) 取前 k 项和
    static func resolveSequenceCall(_ name: String, _ ctx: EvalContext) -> (SequenceGeom, isSum: Bool)? {
        if case .sequence(let seq)? = ctx.object(name) {
            return (seq, false)
        }
        if name.hasPrefix("S_"), name.count > 2 {
            let base = String(name.dropFirst(2))
            if case .sequence(let seq)? = ctx.object(base) {
                return (seq, true)
            }
        }
        if name == "S", ctx.variables["S"] == nil,
           case .sequence(let seq)? = ctx.object(EvalContext.defaultSequenceKey) {
            return (seq, true)
        }
        return nil
    }

    static func shoelace(_ pts: [Vec2]) -> Double {
        var s = 0.0
        for i in pts.indices { s += pts[i].cross(pts[(i + 1) % pts.count]) }
        return s / 2
    }
}

extension Expr {
    /// ax → a、x：不是现成的名字，而每个字母都有值，就是连写的乘积。isName：整个是不是一个名字；isLetter：单个字母有没有值
    static func productLetters(_ name: String, _ isName: (String) -> Bool, _ isLetter: ((String) -> Bool)? = nil) -> [String]? {
        guard name.count > 1, !isName(name), !ExprParser.greek.contains(name), name.allSatisfy(\.isLetter) else { return nil }
        let letters = name.map(String.init)
        for c in letters where c != "e" {
            guard isLetter?(c) ?? isName(c) else { return nil }
        }
        return letters
    }

    /// 把连写的乘积拆开写明：ax^2 → a·x^2（指数只管最后一个字母）。求导、推精确值之前用
    public func splittingNames(_ isName: (String) -> Bool, _ isLetter: ((String) -> Bool)? = nil) -> Expr {
        func go(_ e: Expr) -> Expr { e.splittingNames(isName, isLetter) }
        func product(_ letters: [String], _ last: (Expr) -> Expr) -> Expr {
            letters.dropLast().reversed().reduce(last(.variable(letters.last!))) { .binary("*", .variable($1), $0) }
        }
        switch self {
        case .number: return self
        case .variable(let n): return Self.productLetters(n, isName, isLetter).map { product($0) { $0 } } ?? self
        case .negate(let a): return .negate(go(a))
        case .binary("^", .variable(let n), let r):
            guard let ls = Self.productLetters(n, isName, isLetter) else { return .binary("^", .variable(n), go(r)) }
            let p = go(r)
            return product(ls) { .binary("^", $0, p) }
        case .binary(let op, let l, let r): return .binary(op, go(l), go(r))
        case .call(let f, let args):
            // len(A,B)、area(ABC) 里的是图形的名字
            return ExprParser.otherFunctions.contains(f) && measure != nil ? self : .call(f, args.map(go))
        case .integral(let v, let a, let b, let body):
            let inner = body.splittingNames({ $0 == v || isName($0) }, isLetter.map { f in { $0 == v || f($0) } })
            return .integral(variable: v, lower: go(a), upper: go(b), body: inner)
        }
    }

    /// 出现的名字，连写的（ax）把每个字母也算上：找用到了哪些滑块
    public var variableLetters: Set<String> {
        let names = variableNames
        return names.union(names.filter { $0.count > 1 && $0.allSatisfy(\.isLetter) && !ExprParser.greek.contains($0) }.flatMap { $0.map(String.init) })
    }

    /// 表达式里出现的变量名（不含常数 pi、e）
    public var variableNames: Set<String> {
        switch self {
        case .number: return []
        case .variable(let n): return n == "pi" || n == "e" ? [] : [n]
        case .negate(let a): return a.variableNames
        case .integral(let v, let a, let b, let f):
            return a.variableNames.union(b.variableNames).union(f.variableNames.subtracting([v]))
        case .binary(_, let l, let r): return l.variableNames.union(r.variableNames)
        case .call(let fn, let args):
            var set = args.reduce(into: Set<String>()) { $0.formUnion($1.variableNames) }
            if !ExprParser.isBuiltinFunction(fn) {
                set.formUnion(Expr.variable(fn).variableNames)
            }
            return set
        }
    }
}

// MARK: - 转成 LaTeX（函数图像的默认标注）

extension Expr {
    public var latex: String { latexString(parentPrec: 0) }

    private var precedence: Int {
        switch self {
        case .number(let v): return v < 0 ? 1 : 9
        case .variable, .call, .integral: return 9
        case .negate: return 3
        case .binary(let op, _, _):
            switch op {
            case "+", "-": return 1
            case "*", "/", "%": return 2
            default: return 4
            }
        }
    }

    private func latexString(parentPrec: Int) -> String {
        let s: String
        switch self {
        case .integral(let v, let a, let b, let f):
            s = "\\int_{\(a.latex)}^{\(b.latex)} \(f.latex)\\,\\mathrm{d}\(Expr.variable(v).latex)"
        case .number(let v):
            s = AxesLayoutFormat.format(v)
        case .variable(let n):
            let greek = ["pi", "theta", "alpha", "beta", "gamma", "lambda", "mu", "omega", "phi", "varphi"]
            s = greek.contains(n) ? "\\" + n : n
        case .negate(let e):
            // −(a·b)、−a/b 不需要括号，只有和、差要加
            s = "-" + e.latexString(parentPrec: 2)
        case .binary(let op, let l, let r):
            switch op {
            case "+":
                if case .negate(let inner) = r { s = l.latexString(parentPrec: 1) + "-" + inner.latexString(parentPrec: 2) }
                else { s = l.latexString(parentPrec: 1) + "+" + r.latexString(parentPrec: 1) }
            case "-": s = l.latexString(parentPrec: 1) + "-" + r.latexString(parentPrec: 2)
            case "*":
                let left = l.latexString(parentPrec: 2), right = r.latexString(parentPrec: 2)
                var juxtapose = false
                switch (l, r) {
                case (.number, .variable), (.number, .call), (.number, .binary("^", .variable, _)),
                     (.variable, .variable), (.variable, .call), (.number, .binary("^", .call, _)):
                    juxtapose = true
                case (_, .binary("^", .variable, _)) where !(l.isNumber):
                    juxtapose = true
                default:
                    juxtapose = false
                }
                // 2ax、2\left(x+1\right)^{2}：前面已经是连写的乘积，或数字后面跟括号，也直接连写
                switch (l, r) {
                case (.binary("*", _, _), .variable), (.binary("*", _, _), .binary("^", .variable, _)):
                    juxtapose = true
                case (.number, .binary("^", .binary, _)), (.variable, .binary("^", .binary, _)):
                    juxtapose = true
                default:
                    break
                }
                if case .number = r { juxtapose = false }
                if juxtapose {
                    // x e^{x}：字母挨着字母时留个空格（显示不变），否则 xe^{x} 会被读成名字 xe 的幂
                    let space = left.last?.isLetter == true && right.first?.isLetter == true
                    s = left + (space ? " " : "") + right
                } else {
                    s = left + "\\cdot " + right
                }
            case "/":
                s = "\\frac{" + l.latexString(parentPrec: 0) + "}{" + r.latexString(parentPrec: 0) + "}"
            case "%":
                s = l.latexString(parentPrec: 2) + "\\bmod " + r.latexString(parentPrec: 3)
            default: // ^
                if case .variable(let n) = l, n.count > 1, r == .number(1) { s = "\\left(" + n + "\\right)"; break }
                // \cos^{2}x：三角、双曲函数的正整数次幂按教材写法
                if case .call(let f, let args) = l, args.count == 1,
                   ["sin", "cos", "tan", "cot", "sec", "csc", "sinh", "cosh", "tanh"].contains(f),
                   case .number(let k) = r, k > 0, k == k.rounded(), k < 10 {
                    s = "\\" + f + "^{" + AxesLayoutFormat.format(k) + "}" + Self.fnArg(args)
                    break
                }
                // x^{p/q} 写成根式：\sqrt[3]{x^{2}}
                if case .binary("/", .number(let p), .number(let q)) = r, p > 0, p == p.rounded(),
                   q == q.rounded(), q >= 2, q <= 9 {
                    let inner = p == 1 ? l.latexString(parentPrec: 0)
                                       : l.latexString(parentPrec: 5) + "^{" + AxesLayoutFormat.format(p) + "}"
                    s = (q == 2 ? "\\sqrt{" : "\\sqrt[" + AxesLayoutFormat.format(q) + "]{") + inner + "}"
                    break
                }
                var base = l.latexString(parentPrec: 5)
                if case .call(let f, _) = l, f != "abs", ExprParser.isBuiltinFunction(f) {
                    base = "\\left(" + l.latexString(parentPrec: 0) + "\\right)"
                }
                s = base + "^{" + r.latexString(parentPrec: 0) + "}"
            }
        case .call(let name, let args):
            let inner = args.map { $0.latexString(parentPrec: 0) }.joined(separator: ",")
            switch name {
            // 点的坐标按教材写 x_A（点的名字是大写字母）
            case "x", "y":
                if args.count == 1, case .variable(let n) = args[0], n.first?.isUppercase == true { s = name + "_{" + n + "}"; break }
                s = name + "\\left(" + inner + "\\right)"
            case "sqrt": s = "\\sqrt{" + inner + "}"
            case "cbrt": s = "\\sqrt[3]{" + inner + "}"
            case "abs": s = "\\left|" + inner + "\\right|"
            case "exp": s = "e^{" + inner + "}"
            case "asin", "arcsin": s = "\\arcsin" + Self.fnArg(args)
            case "acos", "arccos": s = "\\arccos" + Self.fnArg(args)
            case "atan", "arctan": s = "\\arctan" + Self.fnArg(args)
            case "lg": s = "\\lg" + Self.fnArg(args)
            case "floor": s = "\\left\\lfloor " + inner + "\\right\\rfloor "
            case "ceil": s = "\\left\\lceil " + inner + "\\right\\rceil "
            case "frac": s = "\\left\\{" + inner + "\\right\\}"
            case "sign", "sgn": s = "\\operatorname{sgn}" + Self.fnArg(args)
            case "round": s = "\\operatorname{round}\\left(" + inner + "\\right)"
            case "root" where args.count == 2:
                s = "\\sqrt[" + args[0].latexString(parentPrec: 0) + "]{" + args[1].latexString(parentPrec: 0) + "}"
            case "mod" where args.count == 2:
                s = args[0].latexString(parentPrec: 2) + "\\bmod " + args[1].latexString(parentPrec: 3)
            case "log" where args.count == 2:
                s = "\\log_{" + args[0].latexString(parentPrec: 0) + "}" + Self.fnArg([args[1]])
            case "sin", "cos", "tan", "cot", "sec", "csc", "sinh", "cosh", "tanh", "ln", "log", "min", "max":
                s = "\\" + name + Self.fnArg(args)
            default:
                if !ExprParser.isBuiltinFunction(name) {
                    s = Expr.variable(name).latexString(parentPrec: 9) + "\\left(" + inner + "\\right)"
                } else {
                    s = "\\mathrm{" + name + "}\\left(" + inner + "\\right)"
                }
            }
        }
        return precedence < parentPrec ? "\\left(" + s + "\\right)" : s
    }

    private var isNumber: Bool { if case .number = self { return true }; return false }

    private static func fnArg(_ args: [Expr]) -> String {
        if args.count == 1, case .variable(let n) = args[0], n.count == 1 { return " " + n }
        if args.count == 1, case .number(let v) = args[0], v >= 0 { return " " + AxesLayoutFormat.format(v) }
        return "\\left(" + args.map { $0.latexString(parentPrec: 0) }.joined(separator: ",") + "\\right)"
    }
}

// MARK: - 动态文本：把 {{表达式}} 换成当前数值

public enum DynamicText {
    /// 默认保留 2 位小数；{{len(A,B):3}} 指定 3 位；{{…:exact}} 显示精确值（认不出来时 3 位小数）
    public static func substitute(_ text: String, context: EvalContext) -> String {
        guard text.contains("{{") else { return text }
        var out = ""
        var rest = Substring(text)
        while let open = rest.range(of: "{{") {
            out += rest[..<open.lowerBound]
            let after = rest[open.upperBound...]
            guard let close = after.range(of: "}}") else {
                out += rest[open.lowerBound...]
                return out
            }
            var body = String(after[..<close.lowerBound])
            var decimals = 2
            var exact = false
            if let colon = body.lastIndex(of: ":") {
                let opt = body[body.index(after: colon)...].trimmingCharacters(in: .whitespaces)
                if let d = Int(opt) {
                    decimals = max(0, min(8, d))
                    body = String(body[..<colon])
                } else if opt == "exact" {
                    // {{…:exact}}：能识别成分数、e²、π/4 这类精确值就显示精确值，否则保留 3 位小数
                    exact = true
                    decimals = 3
                    body = String(body[..<colon])
                }
            }
            if let e = try? cachedParse(body), let v = try? e.evaluate(context), v.isFinite {
                out += (exact ? ExactValue.latex(v, of: e) : nil) ?? AxesLayoutFormat.format(v, decimals: decimals)
            } else {
                out += "?"
            }
            rest = after[close.upperBound...]
        }
        out += rest
        return out
    }

    nonisolated(unsafe) private static var cache: [String: Expr] = [:]
    private static let lock = NSLock()

    public static func cachedParse(_ s: String) throws -> Expr {
        lock.lock(); defer { lock.unlock() }
        if let e = cache[s] { return e }
        let e = try ExprParser.parse(s)
        if cache.count > 2000 { cache.removeAll() }
        cache[s] = e
        return e
    }
}

extension Character {
    /// 0–9（不含 ²、³ 这类上标数字）
    var isASCIIDigit: Bool { isASCII && isNumber }
}
