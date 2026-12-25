import Testing
@testable import GeoKernel

/// 极端的输入：报错，不能让程序退出
@Suite struct ExtremeInputTests {
    @Test func deepExpressions() throws {
        for s in [String(repeating: "(", count: 5000) + "x", String(repeating: "abs(", count: 900) + "x", String(repeating: "sqrt(1+", count: 900) + "x", String(repeating: "-", count: 15000) + "x", String(repeating: "2^", count: 2000) + "x", String(repeating: "|", count: 3001), String(repeating: "\\log_{", count: 3000) + "x", String(repeating: "1+", count: 50000) + "1"] {
            #expect(throws: ExprError.self) { try ExprParser.parse(s) }
        }
        // 正常会写到的层数不受影响
        #expect(try ExprParser.parse(String(repeating: "(", count: 40) + "x" + String(repeating: ")", count: 40)) == .variable("x"))
        #expect(try ExprParser.parse(Array(repeating: "1", count: 400).joined(separator: "+")).evaluate(EvalContext()) == 400)
    }

    @Test func hugeNumbersBecomeIntegers() {
        #expect(Int(limited: .nan) == 0 && Int(limited: .infinity) == 1_000_000_000_000_000 && Int(limited: -1e300, 50) == -50 && Int(limited: 2.7) == 2)
    }

    @Test func animationFlagWithValue() throws {
        #expect(try ConstructionScript.parse("a = slider(1, 0, 2) [anim=true, animOnce=true]")[0].animation?.once == true)
        #expect(try ConstructionScript.parse("a = slider(1, 0, 2) [anim=false]")[0].animation == nil)
    }

    @Test func errorsExplainThemselves() {
        #expect((EditError("没有这个对象") as any Error).localizedDescription == "没有这个对象")
    }
}
