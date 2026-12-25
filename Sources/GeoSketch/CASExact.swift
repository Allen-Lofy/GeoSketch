import Foundation
import GeoKernel

/// 函数零点、极值点和定积分的精确值（算法见内核的 ExactCalculus），记住算过的结果：属性栏每次刷新都会来问
@MainActor
enum CASExact {
    private static var points: [String: (x: String, y: String?)?] = [:]
    private static var integrals: [String: String?] = [:]

    /// 只取式子里用到的滑块：别的滑块变了不用重算
    private static func key(_ vars: [String: Double], _ exprs: [String?], _ rest: String) -> String {
        var names = Set(exprs.compactMap { $0 }.flatMap { (try? ExprParser.parse($0))?.variableLetters ?? [] })
        names.formUnion(vars.keys.filter { $0.hasSuffix(")") })   // x(A)、dist(A,B)
        return exprs.map { $0 ?? "" }.joined(separator: "|") + "|" + names.sorted().compactMap { n in vars[n].map { "\(n)=\($0)" } }.joined(separator: ",") + "|" + rest
    }

    /// 函数 y = f(x) 的零点 / 极值点；x 有精确值而 y 太复杂时，y 为 nil
    static func functionPoint(expr: String, variables: [String: Double], kind: FunctionPointKind, near x0: Double) -> (x: String, y: String?)? {
        let k = key(variables, [expr], "\(kind)|\(x0)")
        if let hit = points[k] { return hit }
        if points.count > 2000 { points.removeAll() }
        let r = ExactCalculus.functionPoint(expr: expr, variables: variables, extremum: kind != .zero, near: x0)
        points[k] = .some(r)
        return r
    }

    /// ∫ₐᵇ (upper − lower) dx
    static func integral(upper: String, lower: String?, a: String, b: String, variables: [String: Double], value: Double) -> String? {
        let k = key(variables, [upper, lower, a, b], "\(value)")
        if let hit = integrals[k] { return hit }
        if integrals.count > 2000 { integrals.removeAll() }
        let r = ExactCalculus.integral(upper: upper, lower: lower, a: a, b: b, variables: variables, value: value)
        integrals[k] = .some(r)
        return r
    }
}
