import Testing
import Foundation
@testable import GeoKernel

@Suite struct ShowConditionTests {
    private func board(_ script: String) throws -> Sketch { Sketch(objects: try ConstructionScript.parse(script)) }
    private func id(_ s: Sketch, _ n: String) -> UUID { s.objects.first { $0.name == n }!.id }
    private func slide(_ s: inout Sketch, _ n: String, _ v: Double) {
        guard case .slider(_, let lo, let hi, let st, let x, let y) = s[id(s, n)]!.definition else { return }
        s[id(s, n)]!.definition = .slider(value: v, min: lo, max: hi, step: st, x: x, y: y)
        s.settleConditions()
    }

    @Test func conditionsAreRead() throws {
        let c = EvalContext(variables: ["a": 2, "b": -1])
        for t in ["a > 1", "a>=2", "a = 2", "1 < a <= 2", "a>1 且 b<0", "a>5 或 b<0", "a \\ge 2", "a\\neq 3", "a==2 && b!=0", "a > 1, b < 0", "a > 5 or a = 2", "0.1+0.2 = 0.3", "\\left(a+1\\right) \\le 3"] { #expect(try ShowCondition.holds(t, in: c), "\(t)") }
        for t in ["a < 2", "a > 2", "a ≠ 2", "2 < a < 3", "a>1 且 b>0", "a>5 或 b>0"] { #expect(try !ShowCondition.holds(t, in: c), "\(t)") }
        for t in ["", "a", "a >", "a > (", "k > 1", "a > 1 且", "x(A) > 1"] { #expect(ShowCondition.problem(t, in: c) != nil, "\(t)") }
    }

    @Test func objectsFollowTheirCondition() throws {
        var s = try board("""
            a = slider(1, 0, 5)
            A = point(0, 0)
            B = point("a+1", "2*x(A)")
            s = segment(A, B) [showWhen="dist(A,B) > 3"]
            C = midpoint(A, B) [showWhen="a > 2", hidden]
            """)
        #expect(s[id(s, "s")]!.hidden && s[id(s, "s")]!.showWhen!.off)
        slide(&s, "a", 4)
        #expect(!s[id(s, "s")]!.hidden)
        #expect(s[id(s, "C")]!.hidden)                               // 用户自己隐藏的，条件成立也不显示
        slide(&s, "a", 0)
        #expect(s[id(s, "s")]!.hidden)
        s[id(s, "s")]!.hidden = false; s.settleConditions()          // “取消全部隐藏”不越过条件
        #expect(s[id(s, "s")]!.hidden)
        // 存盘、脚本来回都不变
        #expect(try JSONDecoder().decode(Sketch.self, from: JSONEncoder().encode(s)).objects == s.objects)
        let text = ConstructionScript.export(s.objects), again = try board(text)
        #expect(ConstructionScript.export(again.objects) == text && text.contains(#"B = point("a+1", "2*x(A)")"#) && text.contains(#"showWhen="dist(A,B) > 3""#))
        #expect(again[id(again, "s")]!.showWhen!.off && again[id(again, "C")]!.showWhen == ShowCondition("a > 2"))
        // 改名跟着改；删掉用到的滑块后条件算不出来，图形显示出来
        s.rename(id(s, "a"), to: "k"); s.rename(id(s, "A"), to: "P")
        #expect(s[id(s, "s")]!.showWhen!.text == "dist(P,B) > 3" && s[id(s, "C")]!.showWhen!.text == "k > 2")
        #expect(s[id(s, "B")]!.definition == .computedPoint(x: "k+1", y: "2*x(P)"))
        s.setCondition("k > 9", for: id(s, "P"))
        #expect(s[id(s, "P")]!.hidden)
        s.setCondition(nil, for: id(s, "P"))
        #expect(!s[id(s, "P")]!.hidden && s[id(s, "P")]!.showWhen == nil)
        s.objects.removeAll { $0.name == "k" }; s.settleConditions()
        #expect(!s[id(s, "s")]!.hidden)
    }

    @Test func computedPointsFollowTheBoard() throws {
        var s = try board("""
            a = slider(2, 0, 5)
            A = point(1, 3)
            B = point("a", "y(A)^2")
            c = circle(B, A)
            """)
        #expect(Solver.evaluate(s)[id(s, "B")]?.asPoint == Vec2(2, 9))
        s[id(s, "A")]!.definition = .freePoint(x: 1, y: 2)
        #expect(Solver.evaluate(s)[id(s, "B")]?.asPoint == Vec2(2, 4))
        #expect(s.nameCycle(id(s, "B"), .computedPoint(x: "x(B)", y: "0")) == "B")
        // 贴一份：式子里的名字换成新的
        let ids = s.insert(s.extract([id(s, "B")]))
        #expect(ids.compactMap { s[$0]?.name }.count == 2)
        let copy = s.objects.last { if case .computedPoint = $0.definition { return true }; return false }!
        #expect(copy.definition == .computedPoint(x: "a", y: "y(\(s[ids[0]]!.name))^2"))
        #expect(throws: ScriptError.self) { try board(#"A = point("a+", "1")"#) }
        #expect(throws: ScriptError.self) { try board(#"A = point(1, 1) [showWhen="a"]"#) }
    }

    /// 拖动时每一帧都要算一遍条件
    @Test func settlingIsFast() throws {
        var lines = ["a = slider(1, 0, 5)"]
        for i in 0..<150 { lines.append("P\(i) = point(\(i), 0) [showWhen=\"a > \(i % 5)\"]") }
        var s = try board(lines.joined(separator: "\n"))
        let t = Date()
        for k in 0..<20 { slide(&s, "a", Double(k % 5)) }
        #expect(Date().timeIntervalSince(t) < 1)
    }
}
