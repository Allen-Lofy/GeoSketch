import Foundation
import Testing
import GeoKernel
@testable import GeoSketch

/// Giac 给出的精确值
@MainActor struct CASExactTests {
    @Test func extremaAndZerosComeOutExact() throws {
        let ex = CASExact.functionPoint(expr: "x^3-x", variables: [:], kind: .extremum, near: 0.5773502691896258)
        #expect(ex?.x == "\\frac{\\sqrt{3}}{3}" || ex?.x == "\\frac{1}{3}\\sqrt{3}")
        #expect(ex?.y.contains("sqrt{3}") == true)
        let z = CASExact.functionPoint(expr: "x^2-x-1", variables: [:], kind: .zero, near: 1.618033988749895)
        #expect(z?.x.contains("sqrt{5}") == true)
        #expect(z?.y == "0")
        // 滑块变量代入成分数
        let s = CASExact.functionPoint(expr: "a*x^2-2", variables: ["a": 0.5], kind: .zero, near: 2)
        #expect(s?.x == "2")
    }

    @Test func integralsAndRejections() throws {
        #expect(CASExact.integral(upper: "x^2", lower: nil, a: "0", b: "1", variables: [:], value: 1.0 / 3) == "\\frac{1}{3}")
        // 数值对不上就不用
        #expect(CASExact.integral(upper: "x^2", lower: nil, a: "0", b: "1", variables: [:], value: 0.5) == nil)
        // 取整函数没有精确的意义
        #expect(CASExact.functionPoint(expr: "floor(x)-1", variables: [:], kind: .zero, near: 1) == nil)
    }
}
