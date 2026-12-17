import Foundation

/// 把表达式编译成后缀指令，反复求值时（画函数、积分、求交点）快得多。
/// 结果和 Expr.evaluate 完全一样；用到几何对象、不认识的函数时编译不了，返回 nil。
struct CompiledExpr: Sendable {
    private enum Op: UInt8 { case const, variable, neg, add, sub, mul, div, mod, pow, sin, cos, tan, asin, acos, atan, sinh, cosh, tanh, sqrt, cbrt, abs, ln, log10, exp, floor, ceil, round, sign, frac, recip, root, logb }
    private struct Ins: Sendable { let op: Op, v: Double }
    private var code: [Ins] = []
    private var depth = 0

    /// name：自变量；vars：其余变量的值（滑块）
    init?(_ e: Expr, variable name: String, vars: [String: Double]) {
        var d = 0
        guard emit(e, name, vars, &d) else { return nil }
    }

    private static let unary: [String: [Op]] = [
        "sin": [.sin], "cos": [.cos], "tan": [.tan], "cot": [.tan, .recip], "sec": [.cos, .recip], "csc": [.sin, .recip],
        "asin": [.asin], "arcsin": [.asin], "acos": [.acos], "arccos": [.acos], "atan": [.atan], "arctan": [.atan],
        "sinh": [.sinh], "cosh": [.cosh], "tanh": [.tanh], "sqrt": [.sqrt], "cbrt": [.cbrt], "abs": [.abs], "ln": [.ln], "lg": [.log10], "log": [.log10],
        "exp": [.exp], "floor": [.floor], "ceil": [.ceil], "round": [.round], "sign": [.sign], "sgn": [.sign], "frac": [.frac],
    ]

    private mutating func push(_ op: Op, _ v: Double = 0, _ d: inout Int, _ change: Int) {
        code.append(Ins(op: op, v: v))
        d += change
        depth = max(depth, d)
    }
    /// 一个变量名：和 Expr.lookup 的规则一致
    private mutating func load(_ s: String, _ name: String, _ vars: [String: Double], _ d: inout Int) -> Bool {
        if s == name { push(.variable, 0, &d, 1); return true }
        if let v = vars[s] { push(.const, v, &d, 1); return true }
        if s == "pi" { push(.const, .pi, &d, 1); return true }
        if s == "e" { push(.const, M_E, &d, 1); return true }
        guard s.count > 1 else { return false }
        push(.const, 1, &d, 1)
        for ch in s {
            let c = String(ch)
            if c == name { push(.variable, 0, &d, 1) }
            else if let v = vars[c] { push(.const, v, &d, 1) }
            else if c == "e" { push(.const, M_E, &d, 1) }
            else { return false }
            push(.mul, 0, &d, -1)
        }
        return true
    }
    private mutating func emit(_ e: Expr, _ name: String, _ vars: [String: Double], _ d: inout Int) -> Bool {
        switch e {
        case .integral: return false   // 外层按 Expr.evaluate 计算，内部编译被积函数
        case .number(let v): push(.const, v, &d, 1); return true
        case .variable(let s): return load(s, name, vars, &d)
        case .negate(let a):
            guard emit(a, name, vars, &d) else { return false }
            push(.neg, 0, &d, 0)
            return true
        case .binary(let op, let a, let b):
            if op == "^", case .call(let f, let args) = a, args.count == 1, !ExprParser.isBuiltinFunction(f) {
                // a(x-h)^2 里的隐式乘法，按 a * (x-h)^2 编译
                guard load(f, name, vars, &d), emit(args[0], name, vars, &d), emit(b, name, vars, &d) else { return false }
                push(.pow, 0, &d, -1)
                push(.mul, 0, &d, -1)
                return true
            }
            let ops: [Character: Op] = ["+": .add, "-": .sub, "*": .mul, "/": .div, "%": .mod, "^": .pow]
            guard let o = ops[op], emit(a, name, vars, &d), emit(b, name, vars, &d) else { return false }
            push(o, 0, &d, -1)
            return true
        case .call(let f, let args):
            if f == "x" || f == "y" || (args.count == 1 && !ExprParser.isBuiltinFunction(f)) {   // x(x+1)、a(x+1) 是乘法（数列不在 vars 中，load 返回 false）
                guard load(f, name, vars, &d) else { return false }
                for a in args { guard emit(a, name, vars, &d) else { return false }; push(.mul, 0, &d, -1) }
                return true
            }
            if args.count == 2, ["mod", "root", "log"].contains(f) {
                guard emit(args[0], name, vars, &d), emit(args[1], name, vars, &d) else { return false }
                push(f == "mod" ? .mod : f == "root" ? .root : .logb, 0, &d, -1)
                return true
            }
            guard args.count == 1, let ops = Self.unary[f], emit(args[0], name, vars, &d) else { return false }
            for o in ops { push(o, 0, &d, 0) }
            return true
        }
    }

    func callAsFunction(_ x: Double) -> Double {
        withUnsafeTemporaryAllocation(of: Double.self, capacity: depth + 1) { s in
            var n = -1
            for i in code {
                switch i.op {
                case .const: n += 1; s[n] = i.v
                case .variable: n += 1; s[n] = x
                case .neg: s[n] = -s[n]
                case .add: n -= 1; s[n] = s[n] + s[n + 1]
                case .sub: n -= 1; s[n] = s[n] - s[n + 1]
                case .mul: n -= 1; s[n] = s[n] * s[n + 1]
                case .div: n -= 1; s[n] = s[n] / s[n + 1]
                case .mod: n -= 1; s[n] = Expr.mod(s[n], s[n + 1])
                case .pow: n -= 1; s[n] = Expr.power(s[n], s[n + 1])
                case .sin: s[n] = Foundation.sin(s[n])
                case .cos: s[n] = Foundation.cos(s[n])
                case .tan: s[n] = Foundation.tan(s[n])
                case .asin: s[n] = Foundation.asin(s[n])
                case .acos: s[n] = Foundation.acos(s[n])
                case .atan: s[n] = Foundation.atan(s[n])
                case .sinh: s[n] = Foundation.sinh(s[n])
                case .cosh: s[n] = Foundation.cosh(s[n])
                case .tanh: s[n] = Foundation.tanh(s[n])
                case .sqrt: s[n] = s[n].squareRoot()
                case .cbrt: s[n] = Foundation.cbrt(s[n])
                case .abs: s[n] = Swift.abs(s[n])
                case .ln: s[n] = Foundation.log(s[n])
                case .log10: s[n] = Foundation.log10(s[n])
                case .exp: s[n] = Foundation.exp(s[n])
                case .floor: s[n] = Foundation.floor(s[n])
                case .ceil: s[n] = Foundation.ceil(s[n])
                case .round: s[n] = s[n].rounded()
                case .sign: s[n] = s[n] > 0 ? 1 : (s[n] < 0 ? -1 : 0)
                case .frac: s[n] = s[n] - Foundation.floor(s[n])
                case .recip: s[n] = 1 / s[n]
                case .root: n -= 1; s[n] = Expr.nthRoot(s[n], s[n + 1])
                case .logb: n -= 1; s[n] = Foundation.log(s[n + 1]) / Foundation.log(s[n])
                }
            }
            return s[0]
        }
    }
}

/// 函数图像用的编译结果：第一次求值时编译一次
final class CompiledForm: @unchecked Sendable {
    private let lock = NSLock()
    private var ready = false, a: CompiledExpr?, b: CompiledExpr?
    private var piecesReady = false, pieces: [CompiledExpr?] = []

    /// 返回 nil：编译不了，按原来的方式算
    func get(_ f: FunctionGeom.Form, _ vars: [String: Double]) -> (CompiledExpr, CompiledExpr?)? {
        lock.lock()
        defer { lock.unlock() }
        if !ready {
            ready = true
            switch f {
            case .graph(let e): a = CompiledExpr(e, variable: "x", vars: vars)
            case .piecewise: break
            case .parametric(let x, let y):
                a = CompiledExpr(x, variable: "t", vars: vars)
                b = CompiledExpr(y, variable: "t", vars: vars)
                if b == nil { a = nil }
            }
        }
        return a.map { ($0, b) }
    }

    /// 分段函数各段分别编译（某段编译不了时该项为 nil，回退到 Expr.evaluate）
    func piecewise(_ pw: PiecewiseGeom, _ vars: [String: Double]) -> [CompiledExpr?] {
        lock.lock()
        defer { lock.unlock() }
        if !piecesReady {
            piecesReady = true
            pieces = pw.pieces.map { CompiledExpr($0.expr, variable: "x", vars: vars) }
        }
        return pieces
    }
}
