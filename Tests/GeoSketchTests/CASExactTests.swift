import Foundation
import Testing
import GeoKernel
@testable import GeoSketch

/// 属性栏里零点、极值点、定积分的精确值
@MainActor struct CASExactTests {
    @Test func inspectorShowsExactValues() throws {
        let e = EditorModel(document: SketchDocument(sketch: Sketch(objects: try ConstructionScript.parse("""
        f = function("x^2+x-3")
        g = function("x^2-ln(x)")
        A = functionPoint(f, "zero", 1)
        B = functionPoint(g, "extremum", 0)
        """))))
        func values(_ n: String) throws -> [String?] { try e.measurements(for: #require(e.sketch.objects.first { $0.name == n })).map(\.symbolic) }
        #expect(try values("A").first == #"\frac{\sqrt{13}-1}{2}"#)
        #expect(try values("B") == [#"\frac{\sqrt{2}}{2}"#, #"\frac{1+\ln 2}{2}"#])
    }

    @Test func cacheFollowsSliders() {
        func x(_ a: Double) -> String? { CASExact.functionPoint(expr: "a*x^2-2", variables: ["a": a, "b": 1], kind: .zero, near: (2 / a).squareRoot())?.x }
        #expect(x(0.5) == "2")
        #expect(x(1) == #"\sqrt{2}"#)
        #expect(x(0.5) == "2")
    }
}
