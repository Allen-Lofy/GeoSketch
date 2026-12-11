import Foundation
import Testing
@testable import GeoKernel

/// 零点、极值点的数值方法：Brent 法、取整校正
struct FunctionFeatureNumericsTests {
    private func f(_ e: String) -> FunctionGeom {
        var s = Sketch()
        let id = s.add(.function(expr: e, xMin: nil, xMax: nil))
        guard case .function(let g)? = Solver.evaluate(s)[id] else { fatalError() }
        return g
    }

    @Test func rootsAreSnappedToTidyValues() {
        #expect(FunctionFeatures.zeros(f("10x-3")).map(\.x) == [0.3])
        #expect(FunctionFeatures.zeros(f("3x-1")).map(\.x) == [1.0 / 3])
        let s = FunctionFeatures.zeros(f("sin(x)")).map(\.x).filter { $0 > 0 && $0 < 7 }
        #expect(s == [.pi, 2 * .pi])
    }

    @Test func irrationalRootsAreAccurate() {
        let z = FunctionFeatures.zeros(f("x^2-2")).map(\.x)
        #expect(z.count == 2)
        #expect(abs(z[1] - 2.0.squareRoot()) < 1e-14)
    }

    @Test func extremaAreAccurateAndSnapped() {
        #expect(FunctionFeatures.extrema(f("(x-0.5)^2+1")).map(\.x) == [0.5])
        #expect(FunctionFeatures.extrema(f("abs(x-1)")).map(\.x) == [1])
        let e = FunctionFeatures.extrema(f("x^3-3x")).map(\.x)
        #expect(e == [-1, 1])
    }

    @Test func brentRootConverges() {
        var calls = 0
        let r = FunctionFeatures.brentRoot({ x in calls += 1; return cos(x) - x }, 0, 1, 1, cos(1) - 1)!
        #expect(abs(cos(r) - r) < 1e-15)
        #expect(calls < 20)   // 二分要 50 次以上
    }

    @Test func snapKeepsGenuineValues() {
        // 0.30000001 真的不是 0.3（函数值会变差），不能改
        let x = 0.30000001
        #expect(FunctionFeatures.snap(x) { abs($0 - x) <= 0 } == x)
    }

    @Test func integralsSurviveRemovableSingularities() {
        let g = f("sin(x)/x")
        let r = FunctionFeatures.integrals(upper: { g.point(at: $0)?.y }, lower: nil, a: -.pi, b: .pi)
        #expect(r.map { abs($0.signed - 3.7038741039809) < 1e-9 } == true)   // 2·Si(π)
        // 真正的无穷间断（1/x 跨过 0）仍然算不出
        let h = f("1/x")
        #expect(FunctionFeatures.integrals(upper: { h.point(at: $0)?.y }, lower: nil, a: -1, b: 1) == nil)
    }

    @Test func extremaFromDerivativeZerosShowExactValues() {
        // x³ − x 的极值点在 ±√3/3：用导数的零点求，精确到能认出 √3/3
        let e = FunctionFeatures.extrema(f("x^3-x")).map(\.x)
        #expect(e.count == 2)
        #expect(abs(e[1] - 1 / 3.0.squareRoot()) < 1e-15)
        #expect(ExactValue.latex(e[1]) == "\\frac{\\sqrt{3}}{3}")
        // x² − x − 1 的零点 (1 ± √5)/2
        let z = FunctionFeatures.zeros(f("x^2-x-1")).map(\.x)
        #expect(ExactValue.latex(z[1]) != nil)
    }
}
