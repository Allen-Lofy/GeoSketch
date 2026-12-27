import Foundation
import Testing
@testable import GeoKernel

private func sketch(_ t: String) throws -> Sketch { Sketch(objects: try ConstructionScript.parse(t)) }

@Test func editObjects() throws {
    var s = try sketch("A = (0, 0)\nB = (4, 0) [color=red]\nC = (1, 3)\ns = segment(A, B)\nM = midpoint(A, B)\nT = text(0, 5) [label=\"{{len(A,B)}}\"]")
    let b = s.objects[1].id
    let c = try SketchEdit.apply(rename: [("C", "P")], script: "B = (6, 2)\nk = circle(M, P)", to: &s)
    #expect(c.modified == ["B"] && c.added == ["k"] && c.renamed == ["C → P"])
    #expect(s[b]!.definition == .freePoint(x: 6, y: 2) && s[b]!.style.color == .red)            // 没写的样式不变
    #expect(Solver.evaluate(s)[s.objects.first { $0.name == "M" }!.id]!.asPoint == Vec2(3, 1))
    // 有依赖：不删，什么都不变
    let before = s
    #expect(throws: EditError.self) { _ = try SketchEdit.apply(remove: ["P"], script: "Z = (1, 1)", to: &s) }
    #expect(s == before)
    let d = try SketchEdit.apply(remove: ["P"], cascade: true, to: &s)
    #expect(Set(d.removed) == ["P", "k"])
    #expect(throws: EditError.self) { _ = try SketchEdit.apply(remove: ["Nope"], to: &s) }
    #expect(throws: EditError.self) { _ = try SketchEdit.apply(script: "A = circle(M, B)", to: &s) }   // 换类型
    #expect(throws: EditError.self) { _ = try SketchEdit.apply(script: "A = midpoint(M, B)", to: &s) }  // 依赖自己
    #expect(throws: EditError.self) { _ = try SketchEdit.apply(script: "x = foo(", to: &s) }
    #expect(try SketchEdit.apply(to: &s).isEmpty)
    // 改名互换，动态文本跟着改
    _ = try SketchEdit.apply(rename: [("A", "B")], to: &s)
    #expect(s.objects.first { $0.kind == .text }!.label.text!.contains("len(B,A)"))
}

@Test func editSolids() throws {
    var s = try sketch("S = solid(pyramid, sides=4)\nM = midpoint(A, P)")
    let c = try SketchEdit.apply(script: "S = solid(pyramid, sides=4, shift=\"-1,0\")", to: &s)
    #expect(c.modified == ["S"] && s.isWellFormed && s.objects.contains { $0.name == "M" })
    let d = try SketchEdit.apply(remove: ["M", "S"], to: &s)                                     // 顶点不算“依赖它的对象”
    #expect(d.removed.count == 7 && s.objects.isEmpty)
}

@Test func generalRoots() {
    for (v, t) in [(10.0.squareRoot(), #"\sqrt{10}"#), (-13.0.squareRoot() / 2, #"-\frac{\sqrt{13}}{2}"#), (3 * 11.0.squareRoot(), #"3\sqrt{11}"#),
                   (5 * 14.0.squareRoot() / 6, #"\frac{5\sqrt{14}}{6}"#), (145.0.squareRoot(), #"\sqrt{145}"#), (2.0.squareRoot(), #"\sqrt{2}"#)] {
        #expect(ExactValue.latex(v) == t)
    }
    // 随便的小数不会被认成根号
    var hits = 0
    var x = 0.123456789      // 分数识别本来就有极少数误认，这里只看根号
    for _ in 0..<3000 { x = (x * 997.13 + 0.7191).truncatingRemainder(dividingBy: 37); if x > 0.01, let t = ExactValue.latex(x), t.contains("sqrt") { hits += 1 } }
    #expect(hits == 0)
}

@Test func measureExactly() throws {
    let s = try sketch("O = (0, 0)\nA = (3, 0)\nk = circle(O, A)\nP = (-1, -1)\nQ = (1, -1)\nR = (1, 1)\nT = (-1, 1)\np = polygon(P, Q, R, T)\nF = fillDifference(k, p)\nd = segment(P, R)\nS = solid(cuboid, width=1, depth=1, height=1, x=9)\ne = segment(A_1, D)")
    let m = SketchEdit.measure(s, expressions: ["len(P,R)", "area(F)", "angle(Q,P,R)", "len(P,R)/radius(k)", "len3d(A_1,D)", "bad(", "len(X,Y)"])
    let l = m.components(separatedBy: "\n")
    #expect(l[0].contains("2\\sqrt{2}") && l[1].contains("9\\pi") && l[2] == "angle(Q,P,R) = 45" && l[3].contains("\\frac{2\\sqrt{2}}{3}"))
    #expect(l[4].contains("\\sqrt{3}") && l[5].contains("算不出来") && l[6].contains("算不出来"))
    let r = SketchEdit.report(s)
    #expect(r.contains("PR = 2\\sqrt{2}") && r.contains("（空间长度）= \\sqrt{3}") && r.contains("半径 3") && r.contains("9\\pi"))
    #expect(SketchEdit.report(Sketch()) == "没有可以量的对象")
}

/// AI 用脚本画的标签自动避让，AI 估的位置不算；写明 autoLabel=false 的、原来就在图上的不动
@Test func scriptedLabelsAvoid() throws {
    func auto(_ s: Sketch, _ n: String) -> Bool? { s.objects.first { $0.name == n }?.label.auto }
    var s = Sketch()
    _ = try SketchEdit.apply(script: """
        A = point(0, 0)
        B = point(4, 0) [labelDx=9]
        C = point(0, 3) [autoLabel=false]
        f = function("x^2") [label="y=x^2"]
        a = segment(A, B)
        T = text(1, 1) [label="字"]
        """, to: &s)
    #expect(auto(s, "A") == true && auto(s, "f") == true && auto(s, "B") == true)
    #expect(auto(s, "C") == false && auto(s, "a") == false && auto(s, "T") == false)
    // 原来就显示着的标签：改别的属性、整份改写都不动位置；新显示出来的才打开
    var old = Sketch(objects: try ConstructionScript.parse("A = point(0, 0)\nB = point(4, 0)\na = segment(A, B)"))
    _ = try SketchEdit.apply(script: "A = point(1, 0) [color=red]\na = segment(A, B) [label=\"a\"]\nD = point(2, 2)", to: &old)
    #expect(auto(old, "A") == false && auto(old, "a") == true && auto(old, "D") == true)
    let whole = "A = point(0, 0)\nD = point(2, 2)\nE = point(1, 1)"
    var again = Sketch(objects: try ConstructionScript.parse(whole))
    again.placeLabels(script: whole, old: old.objects)
    #expect(auto(again, "A") == false && auto(again, "D") == true && auto(again, "E") == true)
    // 脚本本身的含义不变：导出再读回来，位置固定的还是固定的
    #expect(try ConstructionScript.parse("A = point(0, 0)")[0].label.auto == false)
}
