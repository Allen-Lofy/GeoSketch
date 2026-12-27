import Foundation
import Testing
@testable import GeoKernel

/// 两组对象是否相同（id 按位置对应）
private func sameObjects(_ a: [GeoObject], _ b: [GeoObject]) -> Bool {
    guard a.count == b.count else { return false }
    let map = Dictionary(uniqueKeysWithValues: zip(b.map(\.id), a.map(\.id)))
    for (x, y) in zip(a, b) {
        var y = y
        y.id = x.id
        y.definition = y.definition.remapped(map)
        if case .transformed(let s, let t, let k) = y.definition {
            y.definition = .transformed(source: s, transform: t.remapped(map), kind: k)
        }
        if x != y {
            Issue.record("不同：\(x.name)\n  \(x)\n  \(y)")
            return false
        }
    }
    return true
}

private func roundTrip(_ objects: [GeoObject]) throws -> [GeoObject] {
    try ConstructionScript.parse(ConstructionScript.export(objects))
}

@Test func builtinTemplatesRoundTripExactly() throws {
    for t in BuiltinTemplates.all {
        var s = Sketch(objects: t.objects)
        s.ensureAxisLines()   // 脚本里的 axes() 会自动带上 x轴、y轴 直线
        let back = try roundTrip(s.objects)
        #expect(sameObjects(s.objects, back), "\(t.name)")
    }
}

@Test func everyKindOfObjectRoundTrips() throws {
    var s = Sketch()
    let ax = s.add(.axes(AxesSpec(showGrid: false, tickStep: 1, xLabel: "t")), label: LabelSpec(visible: false))
    s.ensureAxisLines()
    let xAxis = s.objects.first { if case .axisLine(_, 0) = $0.definition { return true }; return false }!.id
    let a = s.add(.freePoint(x: -1.25, y: 2), name: "A", style: Style(color: RGBA(0.2, 0.4, 0.6, 0.5), pointSize: 5),
                  label: LabelSpec(text: "A_{1}", offset: Vec2(-3, 7), fontSize: 18, color: .red), locked: true)
    let b = s.add(.freePoint(x: 3, y: 0.1), name: "B")
    let c = s.add(.freePoint(x: 1, y: 3), name: "C′")
    let weird = s.add(.freePoint(x: 0, y: -2), name: "P_{x}")
    let dup = s.add(.freePoint(x: 1, y: -2), name: "B")      // 重名
    let ab = s.add(.lineThrough(a: a, b: b, kind: .segment), name: "s", style: Style(color: .ink, dash: .dashed, marks: 2))
    let l = s.add(.lineThrough(a: b, b: c, kind: .line), hidden: true)
    s.add(.lineThrough(a: a, b: c, kind: .ray))
    let m = s.add(.midpoint(a: a, b: b))
    s.add(.perpendicular(line: xAxis, point: c))
    s.add(.parallel(line: ab, point: c))
    s.add(.perpendicularBisector(a: a, b: c))
    s.add(.angleBisector(a: a, vertex: b, c: c))
    let circ = s.add(.circle(center: m, through: a))
    s.add(.circle3(a: a, b: b, c: c))
    s.add(.intersection(a: l, b: circ, branch: 1))
    s.add(.pointOnLine(line: ab, t: 0.3))
    s.add(.pointOnCircle(circle: circ, angle: 1.2345678901234))
    let poly = s.add(.polygon(points: [a, b, c]), style: Style(color: .brown, lineWidth: 0, fillOpacity: 0.15))
    s.add(.text(x: 1, y: 1), label: LabelSpec(text: "S=\\frac{1}{2}ab \\quad \"引号\" \\\\ {{area(\(s[poly]!.name)):2}}", offset: .zero))
    let f = s.add(.function(expr: "k*x^2-2x", xMin: -1, xMax: nil))
    s.add(.parametric(x: "cos(t)", y: "sin(2t)", tMin: 0, tMax: 2 * .pi))
    let pc = s.add(.pointOnCurve(curve: f, t: 0.5))
    let tan = s.add(.tangent(curve: f, point: pc, branch: 0))
    s.add(.tangentPoint(tangent: tan))
    s.add(.angleMark(a: a, vertex: b, c: c, radius: 30), label: LabelSpec(visible: true, offset: .zero, fontSize: 14))
    s.add(.ellipse(f1: a, f2: b, through: c))
    s.add(.hyperbola(f1: a, f2: b, through: c))
    s.add(.parabola(focus: c, directrix: ab))
    s.add(.conicEquation(kind: .hyperbola, a: "3", b: "k", h: "1", k: "-2", vertical: true))
    s.add(.arc(center: a, start: b, end: c, sector: true))
    let k = s.add(.slider(value: 1.5, min: -5, max: 5, step: 0.5, x: -4, y: 4), name: "k", label: LabelSpec(visible: false))
    s.add(.transformed(source: ab, transform: .rotate(center: a, angle: "30k"), kind: .line))
    s.add(.transformed(source: circ, transform: .dilate(center: b, factor: "-1/2"), kind: .circle))
    s.add(.transformed(source: c, transform: .translate(from: a, to: b), kind: .point))
    s.add(.transformed(source: poly, transform: .reflectLine(line: l), kind: .polygon))
    s.add(.transformed(source: weird, transform: .reflectPoint(center: dup), kind: .point))
    let drv = s.add(.pointOnCircle(circle: circ, angle: 0))
    let mid = s.add(.midpoint(a: drv, b: c))
    s.add(.locus(tracer: mid, driver: drv, samples: 500))
    s.add(.locus(tracer: mid, driver: k, samples: 300))
    var spec = SolidSpec(kind: .prism)
    spec.sides = 5; spec.origin = Vec2(6, -3); spec.dashHidden = false
    let solid = s.addSolid(spec)
    let e1 = s.add(.solidEdgePoint(solid: solid, i: 0, j: 1, t: 0.25))
    let e2 = s.add(.solidEdgePoint(solid: solid, i: 1, j: 6, t: 0.5))
    let e3 = s.add(.solidEdgePoint(solid: solid, i: 7, j: 8, t: 0.75))
    s.add(.section(a: e1, b: e2, c: e3))
    let cyl = s.addSolid(SolidSpec(kind: .cylinder, origin: Vec2(-6, -3)))
    s.add(.solidSurfacePoint(solid: cyl, angle: 2, t: 0))
    #expect(s.isWellFormed)

    let script = ConstructionScript.export(s.objects)
    let back = try ConstructionScript.parse(script)
    #expect(sameObjects(s.objects, back))
    // 再导出一次，文本完全一样
    #expect(ConstructionScript.export(back) == script)
    // 不规则 / 重名的名字用反引号
    #expect(script.contains("`P_{x}` = point(0, -2)"))
    #expect(script.contains("`B#2` = point(1, -2) [name=\"B\"]"))
    // LaTeX 反斜杠原样写出
    #expect(script.contains("\\frac{1}{2}ab"))
}

@Test func handWrittenScriptWithAutoVerticesAndAxisLines() throws {
    let script = """
    # 正方体中的截面
    ax = axes(grid=false)
    P = point(1, 2)
    h = perpendicular(x轴, P) [dash=dashed, color=gray]
    S = solid(cuboid, width=3, depth=3, height=3, x=8)
    d = segment(A, C_1) [color=red, width=2]
    M = midpoint(A, C_1) [label="M_0"]
    T = text(-3, 3) [label="\\frac{1}{2}"]
    """
    let objs = try ConstructionScript.parse(script)
    let s = Sketch(objects: objs)
    #expect(s.isWellFormed)
    #expect(objs.filter { if case .solidVertex = $0.definition { return true }; return false }.count == 8)
    #expect(objs.contains { $0.name == "x轴" } && objs.contains { $0.name == "y轴" })
    let d = objs.first { $0.name == "d" }!
    #expect(d.style.color == .red && d.style.lineWidth == 2)
    #expect(objs.first { $0.name == "M" }?.label.text == "M_0")
    #expect(objs.first { $0.name == "T" }?.label.text == "\\frac{1}{2}")
    #expect(ConstructionScript.problems(objs).isEmpty)
    // 3D 坐标可以用
    let r = Solver.solve(s)
    #expect(r.space[objs.first { $0.name == "M" }!.id]?.p.distance(to: Vec3(0, 0, 1.5)) ?? 1 < 1e-12)
}

@Test func scriptErrorsPointAtTheLine() {
    func error(_ script: String) -> ScriptError? {
        do { _ = try ConstructionScript.parse(script); return nil } catch let e as ScriptError { return e } catch { return nil }
    }
    #expect(error("A = point(0, 0)\nc = circle(A, B)")?.line == 2)
    #expect(error("A = point(0, 0)\nc = circle(A, B)")?.message.contains("找不到对象 B") == true)
    #expect(error("A = point(0, 0)\nB = point(1, 1)\nc = circle(A, B)\nX = midpoint(A, c)")?.message.contains("圆") == true)
    #expect(error("A = pont(0, 0)")?.message.contains("不认识的构造") == true)
    #expect(error("A = point(0, 0, 1)")?.message.contains("参数太多") == true)
    #expect(error("A = point(0, 0) [colour=red]")?.message.contains("不认识的属性") == true)
    #expect(error("A = point(0, 0)\nA = point(1, 1)")?.message.contains("重复") == true)
    #expect(error("A = point(0, 0") != nil)
    #expect(error("S = solid(cube)")?.message.contains("cuboid") == true)
    #expect(error("A = point(0, 0) [color=#12]")?.message.contains("颜色") == true)
    #expect(error("f = function(\"x^^2\")")?.message.contains("表达式") == true)
    // 数字参数可以写表达式
    #expect(error("A = point(sqrt(2), pi/3)") == nil)
}

@Test func problemsListObjectsThatCannotBeConstructed() throws {
    let objs = try ConstructionScript.parse("""
    A = point(0, 0)
    B = point(1, 1)
    C = point(2, 2)
    c = circle3(A, B, C)
    """)
    let p = ConstructionScript.problems(objs)
    #expect(p.count == 1 && p[0].hasPrefix("c"))
}

@Test func templateLibraryFilesTrashAndFavorites() throws {
    let dir = FileManager.default.temporaryDirectory.appendingPathComponent("geosketch-test-\(UUID().uuidString)")
    defer { try? FileManager.default.removeItem(at: dir) }
    let lib = TemplateLibrary(base: dir)
    #expect(lib.userTemplates().isEmpty)
    let objs = try ConstructionScript.parse("A = point(0, 0)\nB = point(1, 0)\ns = segment(A, B)")
    let t = SketchTemplate(name: "测试", category: "新分类", objects: objs)
    try lib.save(t)
    #expect(lib.userTemplates().map(\.name) == ["测试"])
    #expect(lib.categories().contains("新分类"))
    try lib.saveFavorites([t.id])
    #expect(lib.favorites() == [t.id])
    // 删除 → 废纸篓；收藏记录留着，恢复以后还是收藏
    let trash = try lib.delete(t)
    #expect(trash != nil && lib.userTemplates().isEmpty && lib.trashed().map(\.id) == [t.id])
    // 恢复
    _ = try lib.restore(t.id)
    #expect(lib.favorites() == [t.id])
    #expect(lib.userTemplates().map(\.id) == [t.id] && lib.trashed().isEmpty)
    // 内置模板：修改后保存为覆盖，删除即恢复默认
    var b = BuiltinTemplates.all[4]
    let original = b.objects
    b.objects = objs
    try lib.save(b)
    #expect(lib.isModified(b.id) && lib.builtins().first { $0.id == b.id }?.objects == objs)
    try lib.delete(b)
    #expect(!lib.isModified(b.id) && lib.builtins().first { $0.id == b.id }?.objects == original)
}
