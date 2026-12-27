import Foundation
import Testing
@testable import GeoKernel

struct ScriptDiagnosticsTests {
    @Test func reportsEveryErrorOnceWithTheRightForm() {
        let bad = ConstructionScript.diagnose("""
        A = point(0,0)
        B = point(4)
        c = circl(A,B)
        d = segment(A,B)
        e = segment(A,d)
        f = function("x^2", from=2)
        g = segment(A,Z)
        """)
        // d、e 是因为 B 写错才错的，不另外报
        #expect(bad.count == 4)
        #expect(bad[0].hasPrefix("第 2 行") && bad[0].contains("A = point(x, y)"))
        #expect(bad[1].contains("circl") && bad[1].contains("c = circle(O, A)"))
        #expect(bad[2].contains("xMin=-1"))
        #expect(bad[3].contains("Z"))
        #expect(ConstructionScript.diagnose("A = point(0,0)\nB = point(1,1)\ns = segment(A,B)").isEmpty)
        #expect(ConstructionScript.suggestions("circumcircle") == ["circle3"])
    }

    @Test func editsReportEveryErrorAndChangeNothing() throws {
        var s = Sketch(objects: try ConstructionScript.parse("A = point(0,0)"))
        let before = s
        do { _ = try SketchEdit.apply(script: "B = point(1)\nC = midpoint(A)", to: &s); Issue.record("应该报错") } catch let e as EditError {
            #expect(e.description.contains("第 1 行") && e.description.contains("第 2 行"))
        }
        #expect(s == before)
    }

    @Test func forgivingForms() throws {
        let o = try ConstructionScript.parse("""
        A = point(0,0)
        B = point(4,0)
        C = point(1,3)
        a = circle(A, 2)
        b = circle(A, "3")
        c = circle(A, B, C)
        f = function("x^2", -1, 3)
        g = angleMark(B, A, C, 30)
        """)
        func def(_ n: String) -> Definition? { o.first { $0.name == n }?.definition }
        if case .circleRadius(_, "2")? = def("a") {} else { Issue.record("a") }
        if case .circleRadius(_, "3")? = def("b") {} else { Issue.record("b") }
        if case .circle3? = def("c") {} else { Issue.record("c") }
        #expect(def("f") == .function(expr: "x^2", xMin: -1, xMax: 3))
        if case .angleMark(_, _, _, 30)? = def("g") {} else { Issue.record("g") }
    }

    @Test func knowsSpaceScripts() {
        #expect(ConstructionScript.isSpace("A = point3(0,0,0)"))
        #expect(ConstructionScript.isSpace("# 说明\nf = surface3(\"x*y\", -1, 1, -1, 1)"))
        #expect(!ConstructionScript.isSpace("A = point(0,0)\nT = text(0,0) [label=\"point3(1)\"]"))
        #expect(ConstructionScript.diagnose("A = point3(0,0,0)\nc = cube(A, 2)").isEmpty)
        #expect(ConstructionScript.diagnose("A = point3(0,0,0)\nc = cube(X, 2)\nd = cube(A)").count >= 1)
    }

    @Test func referenceByTopic() throws {
        #expect(ConstructionScript.reference(topics: ["examples"])?.hasPrefix("# 题目") == true)   // 例题单独看，不带说明书
        for t in ConstructionScript.topics where t.key != "examples" {
            let r = try #require(ConstructionScript.reference(topics: [t.key]))
            #expect(r.count < ConstructionScript.reference.count && r.contains("## 属性"), "\(t.key)")
            for s in t.sections { #expect(r.contains("## " + s), "说明书里没有“\(s)”") }
        }
        #expect(ConstructionScript.reference(topics: ["没有"]) == nil)
        #expect(ConstructionScript.reference(topics: []) == ConstructionScript.reference)
    }

    /// 工具说明里的速查，写法都要在说明书里有
    @Test func quickSheetMatchesTheReference() {
        for part in ConstructionScript.quick.components(separatedBy: " = ").dropFirst() {
            let w = String(part.prefix { $0.isLetter || $0.isNumber })
            if part.dropFirst(w.count).first == "(" { #expect(ConstructionScript.usage(w) != nil, "\(w)") }
        }
        #expect(FigureGuide.recognition.contains("midpoint") && !FigureGuide.composition.contains("\t"))
    }

    /// 立体上的点量的是空间长度，不是画面上的
    @Test func measuresSolidsInSpace() throws {
        let s = Sketch(objects: try ConstructionScript.parse("S = solid(cuboid, width=4, depth=4, height=3)\nP = point(9,0)\nQ = point(9,2)"))
        let r = SketchEdit.measure(s, expressions: ["len(B,C)", "2*dist(A,B)", "angle(A,B,C)", "len(P,Q)", "len(A,C_1)"])
        #expect(r.split(separator: "\n").map(String.init) == ["len(B,C) = 4", "2*dist(A,B) = 8", "angle(A,B,C) = 90", "len(P,Q) = 2", "len(A,C_1) = \\sqrt{41}（≈ 6.403124）"])
    }
}
