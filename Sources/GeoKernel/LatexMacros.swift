/// 标注用的简单 LaTeX 宏。按行读取，保留原文供 TikZ 导出，不执行导言区里的其他命令。
public struct LatexMacros: Equatable {
    public struct Definition: Equatable, Codable {
        public let args: Int
        public let def: String
        /// MathLive 回传 LaTeX 时保留宏名。
        public private(set) var expand = false
    }

    public private(set) var definitions: [String: Definition] = [:]
    public private(set) var unrecognizedLines: [Int] = []
    public private(set) var mathLive: [String: Definition] = [:]

    private static let maxDepth = 16

    public init(_ source: String) {
        for (index, line) in source.split(omittingEmptySubsequences: false, whereSeparator: \.isNewline).enumerated() {
            var input = Scanner(line)
            input.skipSpaces()
            if input.atEnd { continue }
            guard let (name, definition) = input.definition() else {
                unrecognizedLines.append(index + 1)
                continue
            }
            definitions[name] = definition
        }
        mathLive = editorDefinitions()
    }

    /// 每轮展开一层。循环引用或输出过大时保留原公式，让排版器报告未知命令。
    public func expand(_ tex: String) -> String {
        guard !definitions.isEmpty, tex.contains("\\") else { return tex }
        var current = tex
        let limit = 65536
        for _ in 0...Self.maxDepth {
            var input = Scanner(current[...])
            var result = ""
            // 避免把 \alpha#1 的参数 x 拼成另一个命令 \alphax。
            var endsInCommand = false
            func append(_ token: Substring) {
                if endsInCommand, let first = token.first, first.isASCII && first.isLetter { result.append(" ") }
                result += token
                endsInCommand = token.first == "\\" && token.last?.isLetter == true
            }
            var changed = false
            while !input.rest.isEmpty {
                let token = input.token()
                if token.first == "\\", let macro = definitions[String(token.dropFirst())],
                   let arguments = input.arguments(macro.args) {
                    changed = true
                    var body = Scanner(macro.def[...])
                    while !body.rest.isEmpty {
                        let part = body.token()
                        if part == "#", let digit = body.rest.popFirst()?.wholeNumberValue {
                            var arg = Scanner(arguments[digit - 1])
                            while !arg.rest.isEmpty { append(arg.token()) }
                        } else {
                            append(part)
                        }
                        guard result.utf8.count <= limit else { return tex }
                    }
                } else {
                    append(token)
                }
                guard result.utf8.count <= limit else { return tex }
            }
            if !changed { return current }
            if result == current { return tex }
            current = result
        }
        return tex
    }

    /// 不把循环定义交给 MathLive 递归解析。只接受依赖的宏已全部就绪的定义。
    private func editorDefinitions() -> [String: Definition] {
        let dependencies = definitions.mapValues { macro in
            var input = Scanner(macro.def[...])
            var names = Set<String>()
            while !input.rest.isEmpty {
                let token = input.token()
                if token.first == "\\" { names.insert(String(token.dropFirst())) }
            }
            return names.filter { definitions[$0] != nil }
        }
        var ready = Set<String>()
        for _ in 0..<Self.maxDepth {
            let next = dependencies.compactMap { $0.value.isSubset(of: ready) ? $0.key : nil }
            if next.count == ready.count { break }
            ready.formUnion(next)
        }
        return definitions.filter { ready.contains($0.key) }
    }

    private struct Scanner {
        var rest: Substring
        init(_ source: Substring) { rest = source }

        mutating func skipSpaces() { rest = rest.drop(while: \.isWhitespace) }
        var atEnd: Bool { rest.isEmpty || rest.first == "%" }

        /// 控制词、转义符（如 \{）或单个字符。
        mutating func token() -> Substring {
            let source = rest
            if rest.popFirst() == "\\" {
                let word = rest.prefix { $0.isASCII && $0.isLetter }
                if word.isEmpty { _ = rest.popFirst() }
                else { rest = rest[word.endIndex...] }
            }
            return source[..<rest.startIndex]
        }

        mutating func group() -> Substring? {
            skipSpaces()
            guard rest.popFirst() == "{" else { return nil }
            let source = rest
            var depth = 1
            while !rest.isEmpty {
                let part = token()
                if part == "{" { depth += 1 }
                if part == "%" { return nil }
                if part == "}" {
                    depth -= 1
                    if depth == 0 { return source[..<part.startIndex] }
                }
            }
            return nil
        }

        mutating func arguments(_ count: Int) -> [Substring]? {
            var cursor = self
            var args: [Substring] = []
            for _ in 0..<count {
                cursor.skipSpaces()
                guard let first = cursor.rest.first, first != "}" else { return nil }
                if first == "{" {
                    guard let arg = cursor.group() else { return nil }
                    args.append(arg)
                } else {
                    args.append(cursor.token())
                }
            }
            self = cursor
            return args
        }

        mutating func definition() -> (String, Definition)? {
            let kind = token()
            skipSpaces()
            let command: Substring
            var count = 0
            switch kind {
            case "\\newcommand", "\\DeclareMathOperator":
                guard let name = group() else { return nil }
                command = name
                skipSpaces()
                if kind == "\\newcommand", rest.first == "[" {
                    rest.removeFirst()
                    guard let digit = rest.popFirst(), digit.isASCII, let n = digit.wholeNumberValue,
                          rest.popFirst() == "]" else { return nil }
                    count = n
                }
            case "\\def":
                command = token()
                skipSpaces()
                while rest.first == "#", count < 9 {
                    rest.removeFirst()
                    count += 1
                    guard rest.popFirst() == Character(String(count)) else { return nil }
                }
            default: return nil
            }
            guard command.first == "\\", command.count > 1,
                  command.dropFirst().allSatisfy({ $0.isASCII && $0.isLetter }),
                  let body = group() else { return nil }
            skipSpaces()
            guard atEnd else { return nil }
            var scan = Scanner(body)
            while !scan.rest.isEmpty {
                if scan.token() == "#" {
                    guard let digit = scan.rest.popFirst(), digit.isASCII, let n = digit.wholeNumberValue,
                          n > 0, n <= count else { return nil }
                }
            }
            let def = kind == "\\DeclareMathOperator" ? "\\operatorname{\(body)}" : String(body)
            return (String(command.dropFirst()), Definition(args: count, def: def))
        }
    }
}
