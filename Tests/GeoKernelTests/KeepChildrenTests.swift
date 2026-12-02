import Foundation
import Testing
@testable import GeoKernel

private func sketch(_ t: String) throws -> Sketch { Sketch(objects: try ConstructionScript.parse(t)) }
private func id(_ s: Sketch, _ n: String) -> UUID { s.objects.first { $0.name == n }!.id }
private func same(_ a: Geometry?, _ b: Geometry?) -> Bool {
    switch (a, b) {
    case (.point(let p)?, .point(let q)?): return p.distance(to: q) < 1e-6
    case (.circle(let c, let r)?, .circle(let d, let t)?): return c.distance(to: d) < 1e-6 && abs(r - t) < 1e-6
    case (.line(let l)?, .line(let m)?): return m.distance(to: l.p) < 1e-6 && m.distance(to: l.q) < 1e-6 && l.kind == m.kind
    case (.polygon(let p)?, .polygon(let q)?): return p.count == q.count && zip(p, q).allSatisfy { $0.distance(to: $1) < 1e-6 }
    default: return a == b
    }
}

private let rich = """
A = (-3, -2)
B = (3, -2)
C = (-1, 3)
a = segment(B, C)
b = segment(A, C)
c = segment(A, B)
poly = polygon(A, B, C)
M = midpoint(A, B)
u = perpendicularBisector(A, B)
v = perpendicularBisector(B, C)
O = intersection(u, v)
k = circle(O, A)
h = perpendicular(c, C)
H = intersection(h, c)
p = parallel(c, C)
P = pointOnCircle(k, 1)
t = tangent(k, P)
Q = pointOnLine(a, 0.3)
f = function("x^2/3-1")
R = pointOnCurve(f, 1.2)
s = tangent(f, R)
ang = angleMark(B, A, C)
k2 = circle3(A, B, Q)
"""

/// 逐个删除每个对象：引用关系完整，留下来的都在原处
@Test func keepChildrenLeavesEverythingInPlace() throws {
    let s = try sketch(rich)
    let g = Solver.evaluate(s)
    for o in s.objects {
        var t = s
        let gone = t.removeKeepingChildren([o.id], geometry: g)
        #expect(t.isWellFormed, "删 \(o.name)")
        #expect(gone.contains(o.id) && !t.contains(o.id))
        let h = Solver.evaluate(t)
        for q in t.objects where s.contains(q.id) { #expect(same(g[q.id], h[q.id]), "删 \(o.name) 后 \(q.name) 变了") }
        #expect(Set(t.objects.map(\.name)).count == t.objects.count)
    }
}

@Test func keepChildrenSpecifics() throws {
    let s = try sketch(rich), g = Solver.evaluate(s)
    var t = s
    t.removeKeepingChildren([id(s, "A")], geometry: g)
    for n in ["b", "c", "poly", "M", "u", "k", "ang"] { #expect(t.contains(id(s, n)), "\(n)") }
    #expect(t[id(s, "M")]!.definition.isFree)
    #expect(t.objects.filter(\.hidden).count == 1)                  // 几个子对象共用一个隐藏点
    t = s
    t.removeKeepingChildren([id(s, "c")], geometry: g)              // 删线：垂线、平行线固定下来
    #expect(t.contains(id(s, "h")) && t.contains(id(s, "p")) && t.contains(id(s, "H")))
    t = s
    t.removeKeepingChildren([id(s, "f")], geometry: g)
    #expect(t[id(s, "R")]!.definition.isFree)
    t = s
    t.removeKeepingChildren(Set(s.objects.map(\.id)), geometry: g)  // 全删就什么都不剩
    #expect(t.objects.isEmpty)
}

@Test func pastedFragmentKeepsItsOwnReferences() throws {
    let frag = try ConstructionScript.parse("A = (0, 0)\nB = (3, 4)\nT = text(1, 1) [label=\"{{len(A,B)}}\"]\nr = slider(2, 0, 5, 0.1, 0, 0)\nk = circleRadius(A, \"2*r\")")
    var s = try sketch("A = (9, 9)\nB = (9, 8)\nr = slider(1, 0, 5, 0.1, 0, 0)")
    let ids = s.insert(frag)
    let objs = ids.map { s[$0]! }
    #expect(objs.map(\.name)[0] != "A" && Set(s.objects.map(\.name)).count == s.objects.count)
    let text = objs.first { $0.kind == .text }!.label.text!
    #expect(DynamicText.substitute(text, context: EvalContext.of(s, geometry: Solver.evaluate(s))) == "5")
    #expect(Solver.evaluate(s)[objs.last!.id]!.asCircle!.radius == 4)   // 用的是自己的滑块，不是原来那个 r
}

@Test func pastedAxesMapOntoExistingOnes() throws {
    let frag = try ConstructionScript.parse("ax = axes()\nP = (1, 2)\nh = perpendicular(x轴, P)")
    var s = try sketch("ax = axes()")
    let before = s.objects.count
    let ids = s.insert(frag)
    #expect(ids.count == 2 && s.objects.count == before + 2 && s.isWellFormed)   // 垂线接到已有的 x 轴上
}

// MARK: PNG

private let tiny = Data(base64Encoded: "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mNk+M9QDwADhgGAWjR9awAAAABJRU5ErkJggg==")!

@Test func pngMetadataRoundTrip() {
    let text = "{\"a\":\"中文 ∠\"}" + String(repeating: "x", count: 5000)
    let a = PNGMetadata.embed(text, keyword: "GeoSketch", in: tiny)
    #expect(PNGMetadata.extract(keyword: "GeoSketch", from: a) == text)
    #expect(PNGMetadata.extract(keyword: "Other", from: a) == nil && PNGMetadata.extract(keyword: "GeoSketch", from: tiny) == nil)
    let b = PNGMetadata.embed("新的", keyword: "GeoSketch", in: a)      // 重新写入会替换
    #expect(PNGMetadata.extract(keyword: "GeoSketch", from: b) == "新的" && b.count < a.count)
    #expect(PNGMetadata.crc(Data("IEND".utf8)) == 0xAE42_6082)          // PNG 规范里的值
    #expect(PNGMetadata.extract(keyword: "GeoSketch", from: Data([0, 1]) + a) == nil)
    #expect(PNGMetadata.extract(keyword: "GeoSketch", from: (Data([9, 9]) + a).dropFirst(2)) == text)  // 切片的下标不从 0 开始
}

@Test func pngMetadataSurvivesGarbage() {
    let a = PNGMetadata.embed("hello", keyword: "GeoSketch", in: tiny)
    for n in 0..<a.count { _ = PNGMetadata.extract(keyword: "GeoSketch", from: a.prefix(n)) }
    for i in 8..<a.count {
        var b = a
        b[i] = 0xFF
        _ = PNGMetadata.extract(keyword: "GeoSketch", from: b)
    }
    #expect(PNGMetadata.embed("x", keyword: "k", in: Data("不是 PNG".utf8)) == Data("不是 PNG".utf8))
}
