import Foundation
import Testing
@testable import GeoKernel

private func near(_ a: Double, _ b: Double, _ eps: Double = 1e-7) -> Bool { abs(a - b) < eps }
private func graph(_ e: String, _ lo: Double? = nil, _ hi: Double? = nil) -> FunctionGeom {
    FunctionGeom(form: .graph(try! ExprParser.parse(e)), tMin: lo, tMax: hi)
}

// MARK: - 向量

@Test func vectorBehavesLikeBoundedSegment() throws {
    let objs = try ConstructionScript.parse("""
    A = (0, 0)
    B = (4, 2)
    v = vector(A, B)
    M = midpoint(A, B)
    C = (2, -3)
    D = (2, 5)
    l = line(C, D)
    X = intersection(v, l)
    E = (6, -3)
    F = (6, 5)
    m = line(E, F)
    Y = intersection(v, m)
    """)
    let s = Sketch(objects: objs)
    let g = Solver.evaluate(s)
    func id(_ n: String) -> UUID { objs.first { $0.name == n }!.id }
    #expect(g[id("v")]?.asLine?.kind == .vector)
    #expect(g[id("X")]?.asPoint.map { $0.distance(to: Vec2(2, 1)) < 1e-9 } == true)
    #expect(g[id("Y")] == .undefined)          // 向量和线段一样有端点：x = 6 处不相交
    let ctx = EvalContext.of(s, geometry: g, space: [:])
    #expect(near(try ExprParser.parse("len(v)").evaluate(ctx), 20.0.squareRoot()))
    #expect(ConstructionScript.export(objs).contains("v = vector(A, B)"))
}

// MARK: - 输入栏

@Test func inputBarAppliesToExistingSketch() throws {
    var objs = try ConstructionScript.parse("A = (0, 0)\nB = (4, 0)\nC = (0, 3)")
    let aID = objs[0].id
    // 引用已有对象、省略名字、简写、分号
    objs = try ConstructionScript.apply("midpoint(A, B); s = segment(B, C) [color=red]; D = (1, 1)", to: objs)
    #expect(objs.count == 6)
    #expect(objs.contains { $0.name == "D" } && objs.contains { $0.name == "s" && $0.style.color == .red })
    #expect(objs.contains { if case .midpoint = $0.definition { return true }; return false })
    // 重新定义：移动自由点，id 不变
    objs = try ConstructionScript.apply("A = (1, 2)", to: objs)
    #expect(objs.first { $0.id == aID }?.definition == .freePoint(x: 1, y: 2))
    // 自由点改成中点（依赖后面定义的点也行：会重新排序）
    objs = try ConstructionScript.apply("A = midpoint(B, D)", to: objs)
    let s = Sketch(objects: objs)
    #expect(s.isWellFormed)
    #expect(Solver.evaluate(s)[aID]?.asPoint.map { $0.distance(to: Vec2(2.5, 0.5)) < 1e-12 } == true)
    // 错误：类型不同、依赖自己、名字已被新对象用了
    #expect(throws: ScriptError.self) { try ConstructionScript.apply("B = circle(A, C)", to: objs) }
    #expect(throws: ScriptError.self) { try ConstructionScript.apply("B = midpoint(A, C)", to: objs) }   // A 依赖 B
    #expect(throws: ScriptError.self) { try ConstructionScript.apply("Q2 = (0,0); Q2 = (1,1)", to: objs) }
    #expect(throws: ScriptError.self) { try ConstructionScript.apply("Q = midpoint(A, Nope)", to: objs) }
}

// MARK: - 零点与极值点

@Test func cubicZerosAndExtrema() {
    let f = graph("x^3-3x")
    let z = FunctionFeatures.zeros(f).map(\.x)
    #expect(z.count == 3)
    #expect(near(z[0], -3.0.squareRoot()) && near(z[1], 0) && near(z[2], 3.0.squareRoot()))
    let e = FunctionFeatures.extrema(f)
    #expect(e.count == 2)
    #expect(near(e[0].x, -1, 1e-6) && near(e[0].y, 2, 1e-9) && near(e[1].x, 1, 1e-6) && near(e[1].y, -2, 1e-9))
}

@Test func touchingZeroCornerAndAsymptotes() {
    #expect(FunctionFeatures.zeros(graph("(x-1)^2")).map(\.x).count == 1)
    #expect(near(FunctionFeatures.zeros(graph("(x-1)^2"))[0].x, 1, 1e-6))
    let corner = FunctionFeatures.extrema(graph("|x+2|"))
    #expect(corner.count == 1 && near(corner[0].x, -2, 1e-6))
    // tan：零点在 kπ，渐近线不算零点，也没有极值点
    let tz = FunctionFeatures.zeros(graph("tan(x)", -5, 5)).map(\.x)
    #expect(tz.count == 3 && tz.allSatisfy { near(sin($0), 0, 1e-6) })
    #expect(FunctionFeatures.extrema(graph("tan(x)", -5, 5)).isEmpty)
    // 定义域限制
    #expect(FunctionFeatures.zeros(graph("x^3-3x", 0.5, 5)).count == 1)
}

@Test func functionPointsInSketchFollowSlider() throws {
    var objs = try ConstructionScript.parse("""
    k = slider(1, -5, 5, 0.5, 0, 0)
    f = function("x^2-k")
    Z = functionPoint(f, zero, 1)
    M = functionPoint(f, extremum, 0)
    """)
    var g = Solver.evaluate(Sketch(objects: objs))
    let z = objs.first { $0.name == "Z" }!.id, m = objs.first { $0.name == "M" }!.id
    #expect(g[z]?.asPoint.map { near($0.x, 1) } == true)
    #expect(g[m]?.asPoint.map { near($0.x, 0, 1e-6) && near($0.y, -1, 1e-9) } == true)
    objs[0].definition = .slider(value: 4, min: -5, max: 5, step: 0.5, x: 0, y: 0)
    g = Solver.evaluate(Sketch(objects: objs))
    #expect(g[z]?.asPoint.map { near($0.x, 2) } == true)
    objs[0].definition = .slider(value: -1, min: -5, max: 5, step: 0.5, x: 0, y: 0)
    #expect(Solver.evaluate(Sketch(objects: objs))[z] == .undefined)   // 没有零点了
}

// MARK: - 区域

@Test func regionIntegralsAndPolygon() throws {
    let sq = { (x: Double) -> Double? in x * x }
    let r1 = FunctionFeatures.integrals(upper: sq, lower: nil, a: 0, b: 2)!
    #expect(near(r1.signed, 8.0 / 3, 1e-9))
    let r2 = FunctionFeatures.integrals(upper: { $0 }, lower: sq, a: 0, b: 1)!
    #expect(near(r2.signed, 1.0 / 6, 1e-9) && near(r2.area, 1.0 / 6, 1e-9))
    let r3 = FunctionFeatures.integrals(upper: { sin($0) }, lower: nil, a: 0, b: 2 * .pi)!
    #expect(near(r3.signed, 0, 1e-9) && near(r3.area, 4, 1e-4))

    let objs = try ConstructionScript.parse("""
    f = function("x^2")
    A = (0, 0)
    B = (1, 1)
    l = line(A, B)
    S = region(l, f, "0", "1") [fill=0.3]
    T = region(f, "0", "2")
    """)
    let g = Solver.evaluate(Sketch(objects: objs))
    guard case .polygon(let pts)? = g[objs.first { $0.name == "S" }!.id] else { Issue.record("region"); return }
    var area = 0.0
    for i in pts.indices { area += pts[i].cross(pts[(i + 1) % pts.count]) }
    #expect(near(abs(area) / 2, 1.0 / 6, 1e-4))
    #expect(objs.first { $0.name == "S" }?.kind == .polygon)
    // 往返
    #expect(ConstructionScript.export(try ConstructionScript.parse(ConstructionScript.export(objs))) == ConstructionScript.export(objs))
}
