import Foundation
import Testing
@testable import GeoKernel

/// GeoGebra 的列表、统计和三维对象。测试用的 geogebra.xml 按格式手写
struct GeoGebraSpaceTests {
    private func ggb(_ body: String, view: String = "") -> String {
        "<geogebra format=\"5.0\">\(view)<construction>\(body)</construction></geogebra>"
    }
    private func num(_ l: String, _ v: Double) -> String { "<expression label=\"\(l)\" exp=\"\(v)\"/><element type=\"numeric\" label=\"\(l)\"><value val=\"\(v)\"/></element>" }
    private func command(_ name: String, _ inp: [String], _ out: [String]) -> String {
        func a(_ v: [String]) -> String { v.enumerated().map { "a\($0.offset)=\"\($0.element)\"" }.joined(separator: " ") }
        return "<command name=\"\(name)\"><input \(a(inp))/><output \(a(out))/></command>"
    }
    private func p3(_ l: String, _ x: Double, _ y: Double, _ z: Double, free: Bool = true) -> String {
        (free ? "<expression label=\"\(l)\" exp=\"(\(x), \(y), \(z))\" type=\"point\"/>" : "")
            + "<element type=\"point3d\" label=\"\(l)\"><show object=\"true\" label=\"true\"/><coords x=\"\(x)\" y=\"\(y)\" z=\"\(z)\" w=\"1\"/></element>"
    }
    private func el(_ type: String, _ l: String, _ body: String = "") -> String { "<element type=\"\(type)\" label=\"\(l)\"><show object=\"true\" label=\"false\"/>\(body)</element>" }

    private func scene(_ body: String) throws -> (SpaceScene, GeoGebraImport.Report, [UUID: SpaceGeometry]) {
        let (s, r) = try GeoGebraImport.convert(xml: ggb(body))
        let scene = try #require(s.space?.scenes.first)
        return (scene, r, SpaceSolver.solve(scene))
    }
    private func id(_ s: SpaceScene, _ n: String) throws -> UUID { try #require(s.objects.first { $0.name == n }?.id) }

    // MARK: 列表

    @Test func regressionFollowsTheCells() throws {
        let cells = [(1.0, 2.0), (2, 5), (3, 5), (4, 9), (5, 9)]
        var x = ""
        for (i, c) in cells.enumerated() {
            x += num("A\(i + 1)", c.0) + num("B\(i + 1)", c.1)
            x += "<expression label=\"P_\(i + 1)\" exp=\"(A\(i + 1), B\(i + 1))\" type=\"point\"/>" + el("point", "P_\(i + 1)", "<coords x=\"\(c.0)\" y=\"\(c.1)\" z=\"1\"/>")
        }
        x += "<expression label=\"L\" exp=\"{P_1, P_2, P_3, P_4, P_5}\" type=\"list\"/>" + el("list", "L")
        x += command("FitLineY", ["L"], ["fit"]) + el("line", "fit", "<coords x=\"2.25\" y=\"-1.25\" z=\"0.75\"/>")
        x += command("PMCC", ["L"], ["r"]) + el("numeric", "r", "<value val=\"0.9486832980505139\"/>")
        x += "<expression label=\"B\" exp=\"CellRange(B1,B5)\" type=\"list\"/>" + el("list", "B") + command("Sum", ["B"], ["S"]) + el("numeric", "S", "<value val=\"30\"/>")
        x += "<expression label=\"t\" exp=\"&quot;r = &quot; + r + &quot;, &quot; + S\"/>" + el("text", "t", "<startPoint x=\"0\" y=\"0\" z=\"1\"/>")
        var (s, r) = try GeoGebraImport.convert(xml: ggb(x))
        #expect(r.approximated.isEmpty && r.skipped.isEmpty && r.mismatched.isEmpty)
        func slope() throws -> Double { let d = try #require(Solver.evaluate(s)[s.objects.first { $0.name == "fit" }!.id]?.asLine?.direction); return d.y / d.x }
        #expect(abs(try slope() - 1.8) < 1e-9)
        // 样例说明里写的：B5 从 9 改成 14，斜率变成 2.8
        let i = try #require(s.objects.firstIndex { $0.name == "B5" })
        s.objects[i].definition = .slider(value: 14, min: 0, max: 20, step: 1, x: 0, y: 0)
        #expect(abs(try slope() - 2.8) < 1e-9)
    }

    @Test func sequencesBecomeObjects() throws {
        var x = "<expression label=\"L\" exp=\"Sequence((k, k^2), k, 0, 4)\" type=\"list\"/>" + el("list", "L")
        x += command("Sequence", ["Segment[(0,0),(j,1)]", "j", "1", "3"], ["M"]) + el("list", "M")
        x += "<expression label=\"d\" exp=\"{1, 2, 2, 7}\" type=\"list\"/>" + el("list", "d")
        x += command("mean", ["d"], ["m"]) + el("numeric", "m", "<value val=\"3\"/>")
        x += command("Median", ["d"], ["n"]) + el("numeric", "n", "<value val=\"2\"/>")
        let (s, r) = try GeoGebraImport.convert(xml: ggb(x))
        #expect(r.skipped.isEmpty && r.approximated.isEmpty)
        let g = Solver.evaluate(s)
        for i in 1...5 {
            let id = try #require(s.objects.first { $0.name == "L_\(i)" }?.id), k = Double(i - 1)
            #expect(g[id]?.asPoint == Vec2(k, k * k))
        }
        #expect(s.objects.filter { $0.name.hasPrefix("M_") && $0.kind == .line }.count == 3)
    }

    // MARK: 三维

    private var cube: String {
        p3("A", 0, 0, 0) + p3("B", 4, 0, 0) + p3("C", 4, 4, 0)
            + command("Cube", ["A", "B", "C"], ["cube", "D", "E", "F", "G", "H", "faceABCD", "edgeAB"]) + el("polyhedron", "cube")
            + p3("D", 0, 4, 0, free: false) + p3("E", 0, 0, 4, free: false) + p3("F", 4, 0, 4, free: false) + p3("G", 4, 4, 4, free: false) + p3("H", 0, 4, 4, free: false)
            + el("polygon3d", "faceABCD") + el("segment3d", "edgeAB")
    }

    @Test func cubeAndSection() throws {
        let x = cube + p3("P", 0, 0, 2) + p3("Q", 4, 0, 2) + p3("R", 0, 4, 2)
            + command("Plane", ["P", "Q", "R"], ["cut"]) + el("plane3d", "cut", "<coords x=\"0\" y=\"0\" z=\"16\" w=\"-32\"/>")
            + command("IntersectPath", ["cut", "cube"], ["sec", "I"]) + el("polygon3d", "sec") + p3("I", 0, 0, 2, free: false)
            + command("Volume", ["cube"], ["vol"]) + el("numeric", "vol", "<value val=\"64\"/>")
        var (s, r, g) = try scene(x)
        #expect(r.approximated.isEmpty && r.skipped.isEmpty && r.mismatched.isEmpty)
        func area() throws -> Double { try ExprParser.parse("area(sec)").evaluate(.of(s, geometry: g)) }
        #expect(abs(try area() - 16) < 1e-9)
        // 样例说明里写的：三点改成 (0,0,1)、(4,0,1)、(0,4,3)，面积 8√5
        for (n, z) in [("P", "1"), ("Q", "1"), ("R", "3")] {
            let i = s.objects.firstIndex { $0.name == n }!
            guard case .point(let x, let y, _) = s.objects[i].definition else { return }
            s.objects[i].definition = .point(x: x, y: y, z: z)
        }
        g = SpaceSolver.solve(s)
        #expect(abs(try area() - 8 * sqrt(5)) < 1e-9)
        #expect(abs(try ExprParser.parse("volume(cube)").evaluate(.of(s, geometry: g)) - 64) < 1e-9)
    }

    @Test func solidsAnglesAndExpressions() throws {
        let h = 3.0.squareRoot()
        var x = p3("A", 0, 0, 0) + p3("B", 2, 0, 0) + p3("C", 1, h, 0)
        x += command("Tetrahedron", ["A", "B", "C"], ["t", "D"]) + el("polyhedron", "t") + p3("D", 1, h / 3, 2 * (2.0 / 3).squareRoot(), free: false)
        x += command("Sphere", ["A", "3"], ["s"]) + el("quadric", "s")
        x += command("Cone", ["A", "D", "1"], ["c"]) + el("quadricpart", "c")
        x += "<expression label=\"M\" exp=\"(A + B) / 2 + (0, 0, 1)\" type=\"point\"/>" + p3("M", 1, 0, 1, free: false)
        x += "<expression label=\"N\" exp=\"(x(A - B), y(D), 0)\" type=\"point\"/>" + p3("N", -2, h / 3, 0, free: false)
        let (s, r, g) = try scene(x)
        #expect(r.approximated.isEmpty && r.skipped.isEmpty && r.mismatched.isEmpty)
        #expect(g[try id(s, "M")]?.asPoint == Vec3(1, 0, 1))
        guard case .solid(let ball)? = g[try id(s, "s")] else { Issue.record("没有球"); return }
        #expect(ball.ball?.radius == 3)
    }

    @Test func quadricsFromEquations() throws {
        func quadric(_ a: [Double]) throws -> (SpaceSurface?, SpaceMesh?) {
            let m = "<matrix " + a.enumerated().map { "A\($0.offset)=\"\($0.element)\"" }.joined(separator: " ") + "/>"
            let (s, r, g) = try scene("<expression label=\"q\" exp=\"方程\" type=\"quadric\"/>" + el("quadric", "q", m))
            if s.objects.isEmpty { #expect(!r.skipped.isEmpty); return (nil, nil) }
            switch g[s.objects[0].id] { case .surface(let f)?: return (f, nil); case .solid(let b)?: return (nil, b); default: return (nil, nil) }
        }
        /// 曲面上的点都满足方程
        func fits(_ a: [Double]) throws -> Bool {
            guard let f = try quadric(a).0 else { return false }
            let pts = f.cells.flatMap(\.points)
            return pts.count > 100 && pts.allSatisfy { p in
                let square: Double = a[0] * p.x * p.x + a[1] * p.y * p.y + a[2] * p.z * p.z + a[3]
                let cross: Double = a[4] * p.x * p.y + a[5] * p.x * p.z + a[6] * p.y * p.z
                let linear: Double = a[7] * p.x + a[8] * p.y + a[9] * p.z
                return abs(square + 2 * (cross + linear)) < 1e-6
            }
        }
        #expect(try quadric([1, 1, 1, -4, 0, 0, 0, 0, 0, 0]).1?.ball?.radius == 2)
        #expect(try fits([1, 1, 0, -3, 0, 0, 0, 0, 0, 0]))        // 圆柱
        #expect(try fits([1, 2, 3, -6, 0, 0, 0, 1, 0, 0]))        // 平移过的椭球
        #expect(try fits([1, 1, -1, 0, 0, 0, 0, 0, 0, 0]))        // 圆锥面
        #expect(try fits([1, 1, -1, -1, 0, 0, 0, 0, 0, 0]))       // 单叶双曲面
        #expect(try fits([1, -1, 0, 0, 0, 0, 0, 0, 0, -0.5]))     // 马鞍面
        #expect(try fits([2, 2, 2, -4, 1, 0, 0, 0, 0, 0]))        // 斜着放的椭球
        #expect(try quadric([1, 1, -1, 1, 0, 0, 0, 0, 0, 0]).0 == nil)   // 双叶：画不出来，写进报告
    }

    @Test func surfacesAndCurves() throws {
        let x = "<expression label=\"f\" exp=\"f(x, y) = x² - y²\" type=\"function\"/>" + el("functionnvar", "f")
            + command("Surface", ["cos(u) v", "sin(u) v", "v", "u", "0", "2π", "v", "0", "2"], ["g"]) + el("surfacecartesian", "g")
            + command("Curve", ["cos(s)", "sin(s)", "s", "s", "0", "2π"], ["h"]) + el("curvecartesian3d", "h")
        let (s, r, g) = try scene(x)
        #expect(r.skipped.isEmpty)
        for n in ["f", "g"] { guard case .surface? = g[try id(s, n)] else { Issue.record("\(n) 不是曲面"); continue } }
        guard case .curve(let c)? = g[try id(s, "h")] else { Issue.record("没有曲线"); return }
        #expect(abs((c.runs.first?.last?.z ?? 0) - 2 * .pi) < 1e-6)
    }
}
