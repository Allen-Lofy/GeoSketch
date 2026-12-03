import Foundation
import Testing
@testable import GeoKernel

private func sketch(_ t: String) throws -> Sketch { Sketch(objects: try ConstructionScript.parse(t)) }
private func id(_ s: Sketch, _ n: String) -> UUID { s.objects.first { $0.name == n }!.id }
private func pos(_ s: Sketch, _ n: String) -> Vec2 { Solver.evaluate(s)[id(s, n)]!.asPoint! }
private func fill(_ s: Sketch, _ n: String) -> FillGeom { if case .fill(let f)? = Solver.evaluate(s)[id(s, n)] { return f }; fatalError("没有填充") }

// MARK: 等分点

@Test func divisionPoints() throws {
    var s = try sketch("A = (0, 0)\nB = (10, 5)\nP = division(A, B, 5, 2)\nC = (0, 0)\nk = circle(C, B)\nQ = curveDivision(k, 4, 1, B)\nR = curveDivision(k, 4, 1)")
    #expect(pos(s, "P") == Vec2(4, 2))
    #expect(pos(s, "Q").distance(to: Vec2(-5, 10)) < 1e-9)                     // 从 B 逆时针四分之一
    #expect(pos(s, "R").distance(to: Vec2(0, Vec2(10, 5).length)) < 1e-9)
    s[id(s, "B")]!.definition = .freePoint(x: 5, y: 0)
    #expect(pos(s, "P") == Vec2(2, 0) && pos(s, "Q").distance(to: Vec2(0, 5)) < 1e-9)
    let again = try ConstructionScript.parse(ConstructionScript.export(s.objects))
    #expect(Solver.evaluate(Sketch(objects: again))[again.last!.id]!.asPoint!.distance(to: pos(s, "R")) < 1e-9)
    #expect(try JSONDecoder().decode(Sketch.self, from: JSONEncoder().encode(s)) == s)
    #expect(throws: (any Error).self) { _ = try ConstructionScript.parse("A = (0, 0)\nB = (1, 0)\nP = division(A, B, 1, 1)") }
}

@Test func arcDivision() throws {
    let s = try sketch("O = (0, 0)\nA = (2, 0)\nB = (0, 2)\na = arc(O, A, B)\nP = curveDivision(a, 3, 1)")
    #expect(pos(s, "P").distance(to: Vec2(cos(.pi / 6), sin(.pi / 6)) * 2) < 1e-9)
}

// MARK: 填充

@Test func circleMinusSquareAreaIsExact() throws {
    let s = try sketch("O = (0, 0)\nA = (3, 0)\nk = circle(O, A)\nP = (-1, -1)\nQ = (1, -1)\nR = (1, 1)\nT = (-1, 1)\np = polygon(P, Q, R, T)\nF = fillDifference(k, p)")
    let f = fill(s, "F")
    #expect(abs(f.area - (9 * .pi - 4)) < 1e-9)
    #expect(f.contains(Vec2(2, 0)) && !f.contains(.zero) && !f.contains(Vec2(4, 0)))
    let text = DynamicText.substitute("{{area(F):4}}", context: EvalContext.of(s, geometry: Solver.evaluate(s)))
    #expect(text == String(format: "%.4f", 9 * Double.pi - 4))
}

@Test func polygonBooleansAreExact() throws {
    let base = "A = (0, 0)\nB = (4, 0)\nC = (4, 4)\nD = (0, 4)\np = polygon(A, B, C, D)\nE = (2, 2)\nG = (6, 2)\nH = (6, 6)\nI = (2, 6)\nq = polygon(E, G, H, I)\n"
    #expect(abs(fill(try sketch(base + "F = fillDifference(p, q)"), "F").area - 12) < 1e-9)   // 相交，没有完全包含
    #expect(abs(fill(try sketch(base + "F = fillIntersection(p, q)"), "F").area - 4) < 1e-9)
    // 斜的：菱形挖三角形；两个洞互相重叠只算一次
    let two = base + "J = (1, 1)\nK = (3, 1)\nL = (3, 3)\nM = (1, 3)\nr = polygon(J, K, L, M)\nF = fillDifference(p, r, q)"
    #expect(abs(fill(try sketch(two), "F").area - (16 - 4 - 4 + 1)) < 1e-9)
}

@Test func lensArea() throws {
    // 两个半径 2、圆心距 2 的圆的公共部分：2r²·acos(d/2r) − d/2·√(4r²−d²)
    let s = try sketch("O = (0, 0)\nA = (2, 0)\nk = circle(O, A)\nP = (2, 0)\nQ = (4, 0)\nm = circle(P, Q)\nF = fillIntersection(k, m)\nG = fillDifference(k, m)")
    let lens = 8 * acos(0.5) - 12.0.squareRoot()
    #expect(abs(fill(s, "F").area - lens) < 2e-3 && abs(fill(s, "G").area - (4 * .pi - lens)) < 2e-3)
    // 相离：公共部分为 0
    let t = try sketch("O = (0, 0)\nA = (1, 0)\nk = circle(O, A)\nP = (9, 0)\nQ = (10, 0)\nm = circle(P, Q)\nF = fillIntersection(k, m)\nG = fillDifference(k, m)")
    #expect(fill(t, "F").area == 0 && abs(fill(t, "G").area - .pi) < 1e-9)
}

@Test func fillAreaMatchesMonteCarloGrid() throws {
    let s = try sketch("O = (0, 0)\nA = (3, 0)\nk = circle(O, A)\nP = (-1, -2)\nQ = (4, 0.5)\nR = (0, 3.5)\np = polygon(P, Q, R)\nF = fillDifference(k, p)\nG = fillIntersection(k, p)")
    for n in ["F", "G"] {
        let f = fill(s, n)
        var hit = 0
        let m = 900, w = 8.0
        for i in 0..<m { for j in 0..<m where f.contains(Vec2(-4 + w * (Double(i) + 0.5) / Double(m), -4 + w * (Double(j) + 0.5) / Double(m))) { hit += 1 } }
        #expect(abs(Double(hit) * w * w / Double(m * m) - f.area) < 0.02)
    }
}

@Test func openShapesAreNotFillable() throws {
    let s = try sketch("A = (0, 0)\nB = (4, 0)\nl = segment(A, B)\nf = function(\"x^2\")\nk = circle(A, B)\nc = parametric(\"3*cos(t)\", \"sin(t)\", 0, 2*pi)\nd = parametric(\"t\", \"t^2\", 0, 1)\ne = circle(B, A)")
    let names = Sketch.closedShapes(s.objects, Solver.evaluate(s)).map(\.name)
    #expect(names == ["k", "c", "e"])
    var t = s
    t.add(.fillArea(op: .difference, shapes: [id(s, "k"), id(s, "c")]), name: "F")
    #expect(abs(fill(t, "F").area - (16 * .pi - 3 * .pi)) < 1e-2)
    t[id(t, "c")]!.definition = .parametric(x: "t", y: "t", tMin: 0, tMax: 1)      // 不再封闭：填充变为未定义，不崩溃
    #expect(Solver.evaluate(t)[id(t, "F")] == .undefined)
    var u = s
    u.add(.fillArea(op: .difference, shapes: [id(s, "k"), id(s, "e")]), name: "F")
    u.remove([id(s, "e")])
    #expect(u.isWellFormed && !u.objects.contains { $0.name == "F" })
}

// MARK: 旋转

@Test func rotatedFunctionGraph() throws {
    var s = try sketch("O = (1, 2)\nf = function(\"x^2\", xMin=-2, xMax=2)\ng = function(\"sin(x)\")")
    let a = s.applyTransform([id(s, "f")], .rotate(center: id(s, "O"), angle: "90"))
    let b = s.applyTransform([id(s, "g")], .rotate(center: id(s, "O"), angle: "30"))
    let g = Solver.evaluate(s)
    guard case .function(let f)? = g[a[0]], case .function(let h)? = g[b[0]] else { Issue.record(); return }
    let sim = Similarity.rotation(about: Vec2(1, 2), radians: .pi / 2)
    for x in [-2.0, -0.5, 0, 1.3, 2] { #expect(f.point(at: x)!.distance(to: sim.apply(Vec2(x, x * x))) < 1e-9) }
    #expect(!f.isGraph && f.isBaseGraph && s[a[0]]!.name != "f'" && !s[a[0]]!.label.visible)
    // 无限长的图像：转过之后仍能按画面取到范围
    let r = h.visibleRange(Vec2(-10, -8), Vec2(10, 8))!
    #expect(r.lowerBound < -10 && r.upperBound > 10)
    // 和直线的交点：在转过的图像上
    let l = Geometry.line(LineGeom(p: Vec2(0, -1), q: Vec2(1, 2), kind: .line))
    let hits = GeoMath.intersections(.function(h), l).compactMap { $0 }
    #expect(!hits.isEmpty)
    let inv = Similarity.rotation(about: Vec2(1, 2), radians: -.pi / 6)
    for p in hits { let q = inv.apply(p); #expect(abs(q.y - sin(q.x)) < 1e-6) }
    // 再变换一次
    let c = s.applyTransform([b[0]], .reflectPoint(center: id(s, "O")))
    guard case .function(let k)? = Solver.evaluate(s)[c[0]] else { Issue.record(); return }
    #expect(k.point(at: 0.7)!.distance(to: Vec2(2, 4) - h.point(at: 0.7)!) < 1e-9)
}

@Test func similarityInverseAndComposition() {
    for s in [Similarity.rotation(about: Vec2(1, 2), radians: 0.7), .homothety(center: Vec2(-1, 3), factor: -2.5),
              .reflection(across: LineGeom(p: Vec2(0, 1), q: Vec2(2, 2), kind: .line)), .translation(Vec2(3, -1))] {
        let p = Vec2(0.3, -1.7)
        #expect(s.inverse.apply(s.apply(p)).distance(to: p) < 1e-12)
        let t = Similarity.rotation(about: Vec2(0, 5), radians: -1)
        #expect(s.then(t).apply(p).distance(to: t.apply(s.apply(p))) < 1e-12)
    }
}

@Test func rotateInPlace() throws {
    let text = "O = (0, 0)\nA = (2, 0)\nB = (4, 1)\nC = (3, 3)\na = segment(A, B)\npoly = polygon(A, B, C)\nk = circle(A, B)\nP = pointOnCircle(k, 1)\nM = midpoint(A, C)\nf = function(\"x\")\nT = text(1, 0) [label=\"t\"]"
    var s = try sketch(text)
    let before = Solver.evaluate(s)
    let sim = Similarity.rotation(about: .zero, radians: .pi / 3)
    let left = s.rotateInPlace([id(s, "poly"), id(s, "k"), id(s, "P"), id(s, "f"), id(s, "T")], about: .zero, radians: .pi / 3)
    for n in ["A", "B", "C", "M", "P"] { #expect(pos(s, n).distance(to: sim.apply(before[id(s, n)]!.asPoint!)) < 1e-9, "\(n)") }
    #expect(pos(s, "O") == .zero && Set(left.map { s[$0]!.name }) == ["f"])
    // 只转圆上的点所在圆之外的东西：圆没动，点也不动
    var t = try sketch(text)
    t.rotateInPlace([id(t, "C")], about: .zero, radians: 1)
    #expect(pos(t, "P").distance(to: before[id(s, "P")] == nil ? .zero : pos(try sketch(text), "P")) < 1e-9)
    // 锁定的不动
    var u = try sketch(text)
    u[id(u, "A")]!.locked = true
    u.rotateInPlace([id(u, "a")], about: .zero, radians: 1)
    #expect(pos(u, "A") == Vec2(2, 0) && pos(u, "B") != Vec2(4, 1))
}

// MARK: 线段围成的图形

@Test func segmentLoops() throws {
    func loops(_ t: String) throws -> [String] {
        let s = try sketch(t)
        return Sketch.segmentLoops(s.objects, Solver.evaluate(s)).map { $0.map { s[$0]!.name }.sorted().joined() }.sorted()
    }
    let tri = "A = (0, 3)\nB = (-2, 0)\nC = (2, 0)\ns1 = segment(A, B)\ns2 = segment(B, C)\ns3 = segment(C, A)\n"
    #expect(try loops(tri) == ["ABC"])
    #expect(try loops(tri + "M = midpoint(B, C)\nm = segment(A, M)") == ["ABC"])             // 中线
    #expect(try loops(tri + "D = (9, 9)\nE = (9, 10)\nd = segment(A, D)\ne = segment(D, E)") == ["ABC"])   // 伸出去的线
    let quad = "P = (0, 0)\nQ = (4, 0)\nR = (4, 4)\nT = (0, 4)\na = segment(P, Q)\nb = segment(Q, R)\nc = segment(R, T)\nd = segment(T, P)\n"
    #expect(try loops(quad + "e = segment(P, R)") == ["PQRT"])                                // 一条对角线
    #expect(try loops(quad + "e = segment(P, R)\nf = segment(Q, T)") == ["PQRT"])             // 两条对角线
    #expect(try loops(quad + "O = (2, 2)\ne = segment(P, O)\nf = segment(Q, O)\ng = segment(R, O)\nh = segment(T, O)") == ["PQRT"])
    #expect(try loops(tri + quad) == ["ABC", "PQRT"])                                          // 两个分开的
    // 共用一个顶点的两个三角形；一座“桥”连着的两个三角形
    #expect(try loops(tri + "D = (3, 5)\nE = (-3, 5)\nx = segment(A, D)\ny = segment(D, E)\nz = segment(E, A)") == ["ABC", "ADE"])
    #expect(try loops(tri + "U = (6, 0)\nV = (8, 1)\nW = (8, -1)\nw = segment(C, U)\nx = segment(U, V)\ny = segment(V, W)\nz = segment(W, U)") == ["ABC", "UVW"])
    // 不共用点、只是位置重合
    #expect(try loops("A = (0, 0)\nB = (2, 0)\nC = (0, 2)\nD = (2, 0)\na = segment(A, B)\nb = segment(D, C)\nc = segment(C, A)").count == 1)
    // 不封闭、退化、射线直线都不算
    #expect(try loops("A = (0, 0)\nB = (1, 1)\nC = (2, 2)\na = segment(A, B)\nb = segment(B, C)\nc = segment(C, A)") == [])
    #expect(try loops("A = (0, 0)\nB = (1, 0)\nC = (2, 2)\na = line(A, B)\nb = ray(B, C)\nc = segment(C, A)") == [])
    // 五角星：五条边，自己相交
    let star = (0..<5).map { "S\($0) = (\(3 * cos(Double($0) * 0.4 * .pi)), \(3 * sin(Double($0) * 0.4 * .pi)))" } + (0..<5).map { "e\($0) = segment(S\($0), S\(($0 + 2) % 5))" }
    #expect(try loops(star.joined(separator: "\n")) == ["S0S1S2S3S4"])
}
