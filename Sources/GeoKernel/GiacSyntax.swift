import Foundation

/// 把我们的表达式写成 Giac（计算机代数系统）能读的式子，用来求精确值。
/// 滑块变量代入成精确的分数；取整、取小数部分这类函数没有精确的意义，遇到就返回 nil
public enum GiacSyntax {
    public static func string(_ e: Expr, variables: [String: Double]) -> String? {
        switch e {
        case .integral: return nil
        case .number(let v):
            return number(v)
        case .variable(let n):
            switch n {
            case "x": return "x"
            case "pi", "π": return "pi"
            case "e": return "e"
            default: return variables[n].flatMap(number)
            }
        case .negate(let a):
            return string(a, variables: variables).map { "(-(\($0)))" }
        case .binary(let op, let a, let b):
            if op == "^", case .call(let f, let args) = a, args.count == 1, !ExprParser.isBuiltinFunction(f) {
                guard let fs = string(.variable(f), variables: variables),
                      let u = string(args[0], variables: variables),
                      let e = string(b, variables: variables) else { return nil }
                return "((\(fs))*((\(u))^(\(e))))"
            }
            guard "+-*/^".contains(op), let l = string(a, variables: variables), let r = string(b, variables: variables) else { return nil }
            return "((\(l))\(op)(\(r)))"
        case .call(let f, let args):
            let parts = args.compactMap { string($0, variables: variables) }
            guard parts.count == args.count else { return nil }
            if parts.count == 1, !ExprParser.isBuiltinFunction(f), let fs = string(.variable(f), variables: variables) {
                return "((\(fs))*(\(parts[0])))"
            }
            let one: [String: String] = ["sin": "sin", "cos": "cos", "tan": "tan", "cot": "cot", "sec": "sec", "csc": "csc",
                                         "asin": "asin", "acos": "acos", "atan": "atan", "arcsin": "asin", "arccos": "acos", "arctan": "atan",
                                         "sinh": "sinh", "cosh": "cosh", "tanh": "tanh", "sqrt": "sqrt", "abs": "abs",
                                         "ln": "ln", "log": "log10", "lg": "log10", "exp": "exp"]
            if parts.count == 1, let g = one[f] { return "\(g)(\(parts[0]))" }
            if parts.count == 1, f == "cbrt" { return "surd(\(parts[0]),3)" }
            if parts.count == 2, f == "root" { return "surd(\(parts[0]),\(parts[1]))" }
            if parts.count == 2, f == "log" { return "(ln(\(parts[1]))/ln(\(parts[0])))" }
            return nil
        }
    }

    /// 数字：整数照写；分母不大的分数写成 (p/q)；别的小数没有精确值，返回 nil
    static func number(_ v: Double) -> String? {
        guard v.isFinite else { return nil }
        if v == v.rounded(), abs(v) < 1e15 { return String(Int64(v)) }
        guard let (p, q) = ExactValue.rational(v, maxDen: 10000, tol: 1e-12 * max(1, abs(v))) else { return nil }
        return "(\(p)/\(q))"
    }
}
