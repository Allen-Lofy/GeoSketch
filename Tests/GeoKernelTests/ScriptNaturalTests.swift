import Foundation
import Testing
@testable import GeoKernel

/// 顺手会写的写法直接认；一行画完的图形
struct ScriptNaturalTests {
    /// 作不出来要说原因
    @Test(arguments: [("l = line(A,B)\nm = parallel(l,C)\nX = intersection(l,m)", "两条线平行"), ("s = segment(A,B)\nl = line(C,D)\nX = intersection(s,l)", "s 的延长线上"),
                      ("k = circleRadius(A,\"1\")\nl = line(C,D)\nX = intersection(k,l)", "碰不到圆"), ("k = circleRadius(A,\"1\")\nh = circleRadius(C,\"1\")\nX = intersection(k,h)", "离得太远"),
                      ("k = circleRadius(A,\"9\")\nX = tangent(k,C)", "没有切线")])
    func saysWhy(script: String, why: String) throws {
        let p = ConstructionScript.problems(try ConstructionScript.parse("A = point(0,0)\nB = point(1,0)\nC = point(4,1)\nD = point(4.5,5)\n" + script + "\nE = point(0,5)" + (script.contains("tangent") ? "" : "\nEX = segment(E,X)")))
        #expect(p.first?.contains(why) == true && (p.count < 2 || p[1].contains("因为 X 作不出来")), "\(p)")
    }

    /// 撇号写哪一种都认
    @Test(arguments: [("A′", "A'"), ("A'", "A′"), ("A’", "A'")]) func primeVariants(name: String, use: String) throws {
        let s = Sketch(objects: try ConstructionScript.parse("A=(1,2)\nB=(0,0)\nC=(2,0)\n\(name)=reflect(A,BC)\nx=segment(A,\(use))"))
        #expect(try ExprParser.parse("len(A,\(use))").evaluate(EvalContext.of(s, result: Solver.solve(s))) == 4)
    }

    @Test func primeInMeasurement() throws {
        let s = Sketch(objects: try ConstructionScript.parse("A=(1,2)\nB=(0,0)\nC=(2,0)\nA′=reflectPoint(A,BC)"))
        let ctx = EvalContext.of(s, result: Solver.solve(s))
        #expect(try ExprParser.parse("len(A,A′)").evaluate(ctx) == 4)
    }

    static let base = "A = point(0,3)\nB = point(-1,0)\nC = point(4,0)\nO = point(1,1)\nAB = segment(A,B)\nBC = segment(B,C)\nk = circle(O,A)\n"

    /// 自然的写法和标准写法画出来一样
    @Test(arguments: [
        ("circumcircle(A,B,C)", "circle3(A,B,C)"), ("incenter(A,B,C)", "triangleCenter(A,B,C,incenter)"), ("circle(O, r=2)", "circleRadius(O,\"2\")"),
        ("foot(A, BC)", "foot(A,B,C)"), ("projection(A, line=BC)", "foot(A,B,C)"), ("foot(B, AC)", "foot(B,A,C)"), ("perpendicular(A, BC)", "perpendicular(BC,A)"), ("parallel(A, B, C)", "parallel(BC,A)"),
        ("tangent(C, k)", "tangent(k,C)"), ("midpoint(BC)", "midpoint(B,C)"), ("midpoint(AC)", "midpoint(A,C)"), ("pointOnLine(B, C, 0.3)", "pointOnLine(BC,0.3)"), ("pointOnSegment(BC, t=0.3)", "pointOnLine(BC,0.3)"),
        ("pointOnCircle(k, 60)", "pointOnCircle(k, pi/3)"), ("pointOnCircle(k, 6)", "pointOnCircle(k, 6)"), ("pointOn(k, 1)", "pointOnCircle(k,1)"), ("intersect(AB, BC)", "intersection(AB,BC)"), ("intersection(A, O, B, C)", "intersection(line(A,O),BC)"),
        ("reflectPoint(A, BC)", "reflect(A,BC)"), ("reflect(A, B, C)", "reflect(A,BC)"), ("translate(A, 2, -1)", "point(2,2)"), ("rightAngle(A,B,C)", "angleMark(A,B,C)"), ("bisector(A,B,C)", "angleBisector(A,B,C)"), ("perpendicularBisector(BC)", "perpendicularBisector(B,C)"),
        ("ellipse(3, 2)", "conic(ellipse,\"3\",\"2\")"), ("ellipse(a=3, b=2)", "conic(ellipse,\"3\",\"2\")"), ("parabola(\"y=x^2\")", "function(\"x^2\")"), ("sector(O,A,B)", "arc(O,A,B,sector=true)"), ("polygon([A,B,C])", "polygon(A,B,C)"),
        ("pointOnLine(segment(A,C), 0.3)", "pointOnLine(BC2,0.3)"), ("pointOnLine(BC, \"dist(A,B)/dist(B,C)/2\")", "pointOnLine(BC, sqrt(10)/10)"), ("compass(C, \"2*dist(A,B)\")", "circleRadius(C,\"2*dist(A,B)\")"),
        ("foot(midpoint(A,B), BC)", "foot(M2,B,C)"), ("pointOnCircle(k, \"pi/3\")", "pointOnCircle(k, pi/3)"),
        ("segment((0,0),(1,1))", "segment(P,Q)"),
    ]) func same(natural: String, standard: String) throws {
        func geometry(_ line: String, _ extra: String = "") throws -> Geometry? {
            let s = Sketch(objects: try ConstructionScript.parse(Self.base + extra + "X = " + line))
            return s.objects.first { $0.name == "X" }.flatMap { Solver.solve(s).geometry[$0.id] }
        }
        let want = standard.replacingOccurrences(of: "line(A,O)", with: "ao")
        let more = "BC2 = segment(A,C)\nM2 = midpoint(A,B)\n"
        let b = try geometry(want, more + (standard.contains("line(A,O)") ? "ao = line(A,O)\n" : standard.contains("segment(P,Q)") ? "P = point(0,0)\nQ = point(1,1)\n" : ""))
        let a = try geometry(natural)
        if case .point(let p)? = a, case .point(let q)? = b { #expect(p.distance(to: q) < 1e-9) } else { #expect(a == b && b != nil) }
    }

    /// 不写第几个交点：线段哪头朝着圆心都作得出来
    @Test func intersectionPicksTheRealOne() throws {
        for side in ["CB", "BC"] {
            let s = Sketch(objects: try ConstructionScript.parse("A = point(0,0)\nB = point(4,0)\nC = point(4,4)\n\(side) = segment(\(side.first!), \(side.last!))\nk = circle(C, r=\"dist(A,B)/3\") [hidden]\nF = intersection(k, \(side))"))
            #expect(ConstructionScript.problems(s.objects).isEmpty, "\(side)")
        }
        // 写明了的照写的来
        let t = try ConstructionScript.parse("O = point(0,0)\nc = circle(O, 2)\nl = line(point(-3,0), point(3,0))\nP = intersection(c, l, 0)\nQ = intersection(c, l, 1)")
        #expect(t.last!.definition != t[t.count - 2].definition)
    }

    /// 先用后画、滑块没加引号、同一行写了两遍
    @Test func forgiving() throws {
        let s = Sketch(objects: try ConstructionScript.parse("""
        A = point(0,0)
        B = point(4,0)
        C = point(1,3)
        t = slider(0.5, 0, 1)
        l = parallel(AB, C) [hidden]
        P = pointOnLine(BC, t)
        c = circle(A, B)
        Q = pointOnCircle(c, t*pi)
        AB = segment(A, B)
        BC = segment(B, C)
        BC = segment(B, C)
        """))
        let g = Solver.solve(s).geometry
        func p(_ n: String) -> Vec2 { g[s.objects.first { $0.name == n }!.id]!.asPoint! }
        #expect(p("P").distance(to: Vec2(2.5, 1.5)) < 1e-9 && p("Q").distance(to: Vec2(0, 4)) < 1e-9)
        #expect(s.objects.filter { $0.name == "BC" }.count == 1 && ConstructionScript.problems(s.objects).isEmpty)
        // 同名但不一样的照旧报错；后面的 BC 不是线段也不猜
        #expect(throws: ScriptError.self) { try ConstructionScript.parse("A = point(0,0)\nB = point(1,0)\nx = segment(A,B)\nx = line(A,B)") }
        #expect(throws: ScriptError.self) { try ConstructionScript.parse("B = point(0,0)\nC = point(1,0)\nP = pointOnLine(BC, 0.5)\nBC = circle(B, C)") }
    }

    @Test func styleInsideParentheses() throws {
        let s = Sketch(objects: try ConstructionScript.parse(Self.base + "x = segment(A, C, dash=dashed, color=red)\nT = text(1, 1, \"你好\")\nU = text(\"再见\", 1, 2)\nP = point(1, 2, label=\"P_1\")"))
        func o(_ n: String) -> GeoObject { s.objects.first { $0.name == n }! }
        #expect(o("x").style.dash == .dashed && o("x").style.color == .red && o("T").label.text == "你好" && o("U").label.text == "再见" && o("P").label.text == "P_1")
    }

    @Test func shapes() throws {
        func check(_ script: String, _ list: String...) throws {
            let s = Sketch(objects: try ConstructionScript.parse(script)), ctx = EvalContext.of(s, result: Solver.solve(s))
            for e in list {
                let v = try e.components(separatedBy: "=").map { try ExprParser.parse($0).evaluate(ctx) }
                #expect(abs(v[0] - v[1]) < 1e-6, "\(script)：\(e)，\(v)")
            }
            var t = s
            #expect(t.makeDraggable().isEmpty, "\(script)")      // 本来就拖得动
            let text = ConstructionScript.export(s.objects)       // 存下来是标准写法，读回来一样
            #expect(try ConstructionScript.export(ConstructionScript.parse(text)) == text)
        }
        let ab = "A = point(0,0)\nB = point(4,1)\n"
        try check(ab + "square(A,B,C,D)\nE = midpoint(CD)", "dist(B,C)=dist(A,B)", "angle(A,B,C)=90", "dist(C,E)=dist(A,B)/2")
        try check(ab + "s = square(A,B)", "area(s)=17", "dist(C,D)=dist(A,B)")
        try check(ab + "rectangle(A,B,C,D,2)", "dist(A,D)=2", "angle(B,C,D)=90")
        try check(ab + "rhombus(A,B,C,D,60)", "dist(A,D)=dist(A,B)", "angle(D,A,B)=60")
        try check(ab + "C = point(5,4)\nparallelogram(A,B,C,D)", "dist(A,D)=dist(B,C)", "dist(C,D)=dist(A,B)")
        try check(ab + "equilateral(A,B,C)", "dist(A,C)=dist(A,B)", "dist(B,C)=dist(A,B)")
        try check(ab + "regular(A,B,C,D,E)", "dist(D,E)=dist(A,B)", "angle(A,B,C)=108")
        try check(ab + "C = point(1,3)\ntriangle(A,B,C)\naltitude(C,A,B)\nM = midpoint(AC)")
        // 自己画过的边不重复；名字被占了换一个
        let s = try ConstructionScript.parse(ab + "square(A,B,C,D) [color=red]\nx = segment(B,A)\nBC = text(9,9) [label=\"字\"]")
        let sides = s.compactMap { o -> GeoObject? in if case .lineThrough = o.definition { return o }; return nil }
        #expect(sides.count == 4 && sides.filter { $0.style.color == .red }.count == 3)
        #expect(throws: ScriptError.self) { try ConstructionScript.parse("square(A,B,C,D)") }
        #expect(ConstructionScript.diagnose("square(A,B,C,D)").first?.contains("先写出 A 的位置") == true)
        // 在现成的图上加
        let more = try ConstructionScript.apply("square(A,B)", to: ConstructionScript.parse(ab))
        #expect(Set(more.map(\.name)) == ["A", "B", "C", "D", "AB", "BC", "CD", "DA"])
    }

    /// 给 AI 看的例题：都画得出来，本来就拖得动
    @Test func examples() throws {
        for e in ConstructionScript.examples {
            #expect(ConstructionScript.diagnose(e.script).isEmpty, "\(e.ask) \(ConstructionScript.diagnose(e.script))")
            var s = Sketch(objects: try ConstructionScript.parse(e.script))
            #expect(ConstructionScript.problems(s.objects).isEmpty, "\(e.ask) \(ConstructionScript.problems(s.objects))")
            let r = s.makeDraggable()
            #expect(r.isEmpty, "\(e.ask) \(r)")
        }
        #expect(ConstructionScript.reference(topics: ["examples"])!.hasPrefix("# 题目"))
    }

    @Test func relations() throws {
        let s = Sketch(objects: try ConstructionScript.parse(ConstructionScript.examples[0].script))
        #expect(s.relations() == "可以拖的点：A、B、E。关系：C、D 由 AB 作正方形；E 在 AB 上；F 在 BC 上，CF = AE；N 是 F 到 DE 的垂足；M 是 FN 和 BD 的交点。实线：AB、BC、CD、DA、DE、BD、FN。记号：∠ENF = 90°", "\(s.relations())")
    }
}
