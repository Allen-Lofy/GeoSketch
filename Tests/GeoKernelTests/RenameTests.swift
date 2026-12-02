import Foundation
import Testing
@testable import GeoKernel

private func sketch(_ t: String) throws -> Sketch { Sketch(objects: try ConstructionScript.parse(t)) }
private func id(_ s: Sketch, _ n: String) -> UUID { s.objects.first { $0.name == n }!.id }

@Test func renameToTakenNameSwaps() throws {
    var s = try sketch("A = (0, 0)\nB = (1, 0)\nC = (0, 1)\nD = (3, 3)\nT = text(0, 0) [label=\"{{len(A,C)}} C {{len(A,D):2}}\"]")
    let c = id(s, "C"), d = id(s, "D")
    #expect(s.rename(d, to: "C") == c)
    #expect(s[d]!.name == "C" && s[c]!.name == "D")
    #expect(s.objects.last!.label.text == "{{len(A,D)}} C {{len(A,C):2}}")   // 数值仍指向原来的点；外面的字不动
    #expect(Set(s.objects.map(\.name)).count == s.objects.count)
}

@Test func renameToFreeName() throws {
    var s = try sketch("A = (0, 0)\nB = (1, 0)\nT = text(0, 0) [label=\"{{len(A,B)}}=\\sin A\"]")
    #expect(s.rename(id(s, "B"), to: "B_1") == nil)
    #expect(s.objects.last!.label.text == "{{len(A,B_1)}}=\\sin A")
    #expect(s.rename(id(s, "A"), to: "") == nil && s.objects[0].name == "A")
}

@Test func renameDifferentKindGetsFreshName() throws {
    var s = try sketch("A = (0, 0)\nB = (1, 0)\nc = circle(A, B)\na = segment(A, B)")
    let circle = id(s, "c"), seg = id(s, "a")
    s.rename(seg, to: "c")
    #expect(s[seg]!.name == "c" && s[circle]!.name != "c" && s[circle]!.name != "a")
    #expect(Set(s.objects.map(\.name)).count == s.objects.count)
}

@Test func renameSliderUpdatesExpressions() throws {
    var s = try sketch("a = slider(2, 0, 5, 0.1, 0, 0)\nb = slider(3, 0, 5, 0.1, 0, 2)\nA = (0, 0)\nc = circleRadius(A, \"2a+\\sqrt{b}\")\nf = function(\"a*x^2+abs(x)\")")
    let a = id(s, "a"), c = id(s, "c"), f = id(s, "f")
    let before = Solver.evaluate(s)[c]!.asCircle!.radius
    s.rename(a, to: "b")
    guard case .circleRadius(_, let r) = s[c]!.definition, case .function(let e, _, _) = s[f]!.definition else { Issue.record(); return }
    #expect(r == "2b+\\sqrt{a}" && e == "b*x^2+abs(x)")
    #expect(abs(Solver.evaluate(s)[c]!.asCircle!.radius - before) < 1e-12)
}

@Test func replacingRespectsBoundaries() {
    let m = ["A": "B", "B": "A", "x": "u"]
    #expect(Sketch.replacing("len(A,B)+A_1+AB+A'", m, calls: []) == "len(B,A)+A_1+AB+A'")
    #expect(Sketch.replacing("x(A)+x", m, calls: []) == "x(B)+u")
    #expect(Sketch.replacing("\\A+3A", m, calls: []) == "\\A+3B")
    #expect(Sketch.renamingDynamic("A {{A", m, calls: []) == "A {{A")
}
