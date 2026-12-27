import Foundation
import Testing
@testable import GeoKernel

/// AI 用坐标凑出来的图换成真正的构造：图形不变，拖动后关系还在
struct DraggableTests {
    private func fixed(_ script: String) throws -> (Sketch, Sketch.DragReport) {
        let before = Sketch(objects: try ConstructionScript.parse(script))
        var s = before
        let r = s.makeDraggable()
        #expect(s.isWellFormed)
        let a = Solver.solve(before).geometry, b = Solver.solve(s).geometry
        for o in before.objects where o.kind == .point {
            guard case .point(let p)? = a[o.id], case .point(let q)? = b[o.id] else { Issue.record("\(o.name) 没有了"); continue }
            #expect(p.distance(to: q) < 0.03, "\(o.name) 挪了")
        }
        return (s, r)
    }
    @Test func independentPanels() throws {
        let (s, report) = try fixed("A=(0,0)\nB=(6,0)\nC=(10,0)\nl=line(B,C) [hidden]\nr=ray(B,C)")
        #expect(report.changed.isEmpty)
        let t = move(s, "B", 7, 1)
        try holds(t, "x(A)=0", "y(A)=0")
    }

    private func move(_ s: Sketch, _ name: String, _ x: Double, _ y: Double) -> Sketch {
        var t = s
        let i = t.objects.firstIndex { $0.name == name }!
        guard case .freePoint = t.objects[i].definition else { Issue.record("\(name) 不能拖"); return t }
        t.objects[i].definition = .freePoint(x: x, y: y)
        return t
    }
    private func holds(_ s: Sketch, _ list: String..., at: SourceLocation = #_sourceLocation) throws {
        let ctx = EvalContext.of(s, result: Solver.solve(s))
        for e in list {
            let v = try e.components(separatedBy: "=").map { try ExprParser.parse($0).evaluate(ctx) }
            #expect(abs(v[0] - v[1]) < 1e-6, "\(e)：\(v)", sourceLocation: at)
        }
    }

    /// 群友发来的题：正方形 ABCD，CF = AE，FN⊥DE，M 是 BD 中点。AI 写的全是坐标，BC 还断成两截
    @Test func squareFromTheGroup() throws {
        let (s, r) = try fixed("""
        A = point(0, 0)
        B = point(3, 0)
        C = point(3, 3)
        D = point(0, 3)
        E = point(1, 0)
        F = point(3, 2)
        M = midpoint(B, D)
        AD = segment(A, D)
        DC = segment(D, C)
        CF = segment(C, F) [marks=2]
        FB = segment(F, B)
        AE = segment(A, E) [marks=2]
        EB = segment(E, B)
        DE = segment(D, E)
        BD = segment(B, D)
        N = foot(F, D, E)
        FN = segment(F, N)
        G = midpoint(B, C)
        a = angleMark(E, N, F)
        """)
        #expect(r.loose.isEmpty, "\(r)")
        let t = move(s, "B", 4, 1.5)
        try holds(t, "dist(A,B)=dist(B,C)", "dist(C,D)=dist(D,A)", "angle(A,B,C)=90", "angle(B,C,D)=90", "dist(C,F)=dist(A,E)", "dist(C,F)+dist(F,B)=dist(B,C)", "dist(A,E)+dist(E,B)=dist(A,B)", "angle(E,N,F)=90")
        #expect(s.objects.filter { if case .freePoint = $0.definition { return true }; return false }.map(\.name) == ["A", "B"])
        // 存下来再读一遍也一样
        let again = Sketch(objects: try ConstructionScript.parse(ConstructionScript.export(t.objects)))
        try holds(again, "dist(A,B)=dist(B,C)", "dist(C,F)=dist(A,E)")
    }

    @Test func quadrilaterals() throws {
        func quad(_ c: String, _ body: String = "p = polygon(A, B, C, D)") -> String { zip("ABCD", c.split(separator: " ")).map { "\($0) = point(\($1))" }.joined(separator: "\n") + "\n" + body }
        for (c, checks) in [("0,0 0,3 3,3 3,0", ["dist(A,B)=dist(B,C)", "angle(A,B,C)=90", "dist(A,B)=dist(C,D)"]),       // 顺时针的正方形
                            ("0,0 5,0 5,3 0,3", ["angle(A,B,C)=90", "angle(B,C,D)=90", "angle(C,D,A)=90"]),
                            ("0,0 5,0 6,3 1,3", ["dist(A,B)=dist(C,D)", "dist(B,C)=dist(A,D)"]),
                            ("0,0 5,0 8,4 3,4", ["dist(A,B)=dist(C,D)", "dist(B,C)=dist(A,D)", "dist(A,B)=dist(B,C)"])] {
            let (s, r) = try fixed(quad(c))
            #expect(r.changed.count == 1, "\(c) \(r)")
            let t = move(s, "B", -1, 4.3)
            for k in checks { try holds(t, k) }
        }
        let (s, r) = try fixed(quad("0,0 6,0 4,3 1,3", "a = segment(A,B)\nb = segment(B,C)\nc = segment(C,D)\nd = segment(D,A)"))
        #expect(r.changed == ["梯形 ABCD 拖动时保持是梯形"])
        try holds(move(s, "B", 5, 2), "(x(B)-x(A))*(y(D)-y(C))=(y(B)-y(A))*(x(D)-x(C))")
        // 不特殊的四边形、只有对角线的不动
        #expect(try fixed(quad("0,0 6,0 5,4 1,3")).1.isEmpty)
    }

    @Test func marksAndPlaces() throws {
        // 直角、垂足、中点、等腰、等边、圆上的点、交点
        var (s, r) = try fixed("C = point(0,0)\nB = point(4,0)\nA = point(0,3)\nt = polygon(A,B,C)\nk = angleMark(B,C,A)")
        try holds(move(s, "B", 3, 2), "angle(A,C,B)=90")
        (s, r) = try fixed("A = point(1,3)\nB = point(-1,0)\nC = point(5,0)\nH = point(1,0)\nt = polygon(A,B,C)\nBC = segment(B,C)\nAH = segment(A,H)\nk = angleMark(A,H,C)")
        try holds(move(s, "A", 2, 4), "angle(A,H,C)=90"); #expect(r.loose.isEmpty)
        (s, r) = try fixed("A = point(0,0)\nB = point(4,2)\nM = point(2,1)\nAM = segment(A,M) [marks=1]\nMB = segment(M,B) [marks=1]")
        #expect(r.changed.last == "M 是 AB 的中点", "\(r)")
        (s, r) = try fixed("A = point(0,4)\nB = point(-2,0)\nC = point(2,0)\nb = segment(A,B) [marks=1]\nc = segment(A,C) [marks=1]\na = segment(B,C)")
        try holds(move(s, "A", 1, 5), "dist(A,B)=dist(A,C)")
        (s, r) = try fixed("A = point(0,0)\nB = point(4,0)\nC = point(2,3.4641)\nc = segment(A,B) [marks=1]\na = segment(B,C) [marks=1]\nb = segment(C,A) [marks=1]")
        try holds(move(s, "B", 3, 3), "dist(A,B)=dist(B,C)", "dist(A,B)=dist(A,C)"); #expect(r.loose.isEmpty, "\(r)")
        (s, r) = try fixed("O = point(0,0)\nA = point(3,0)\nc = circle(O,A)\nB = point(1.8,2.4)\nOB = segment(O,B)")
        try holds(move(s, "A", 5, 1), "dist(O,B)=dist(O,A)")
        (s, r) = try fixed("A = point(0,0)\nB = point(4,1)\nC = point(5,4)\nD = point(1,3)\nE = point(2.5,2)\nac = segment(A,C)\nbd = segment(B,D)\nAE = segment(A,E)")
        #expect(r.changed.first == "E 是 AC 和 BD 的交点", "\(r)")
    }

    /// 两条边写反的角标记改标小角；写明大于 180° 的照画
    @Test func anglesNotReflex() throws {
        let (s, r) = try fixed("A = point(0,0)\nB = point(4,0)\nD = rotate(B, A, \"60\")\nk = angleMark(D, A, B)\nm = angleMark(D, A, B) [label=\"300^\\circ\"]\nn = angleMark(B, A, D)")
        let g = Solver.solve(s).geometry
        func deg(_ n: String) -> Double { if case .angle(let a)? = g[s.objects.first { $0.name == n }!.id] { return (a.sweep * 180 / .pi).rounded() }; return 0 }
        #expect(deg("k") == 60 && deg("m") == 300 && deg("n") == 60 && r.angles == ["k"], "\(r)")
        let (_, q) = try fixed("A = point(0,0)\nB = point(4,0)\nD = rotate(B, A, \"60\")\nm = angleMark(D, A, B) [label=\"300^\\circ\"]")
        #expect(q.angles.isEmpty)
    }

    /// 单独放的度数、长度归到角标记、线段上；不相干的字不动
    @Test func numbersFollow() throws {
        let (s, r) = try fixed("""
        A = point(0,0)
        B = point(4,0)
        C = rotate(B, A, "45")
        AB = segment(A,B)
        AC = segment(A,C)
        k = angleMark(B, A, C)
        t = text(0.8, 0.2) [label="45^\\circ", color=#d93a33]
        n = text(1.8, -0.5) [label="4"]
        q = text(1, 5) [label="4"]
        w = text(1.5, 0.3) [label="60°"]
        """)
        let k = s.objects.first { $0.name == "k" }!, ab = s.objects.first { $0.name == "AB" }!
        #expect(k.label.visible && k.label.text == "45^\\circ" && k.label.color == RGBA(0xd9/255.0, 0x3a/255.0, 0x33/255.0) && ab.label.text == "4", "\(r)")
        #expect(s.objects.filter { $0.kind == .text }.map(\.name) == ["q", "w"])
        // 位置写成式子的字、写在方括号里的角标记大小
        let t = Sketch(objects: try ConstructionScript.parse("C = point(1,1)\nT = text(\"x(C)+0.2\", \"y(C)-0.8\") [label=\"70°\"]\nA = point(3,1)\nB = point(2,3)\nr = angleMark(A, C, B) [radius=18]"))
        #expect(Solver.solve(t).geometry[t.objects[1].id]!.asPoint!.distance(to: Vec2(1.2, 0.2)) < 1e-9 && !t.objects[1].style.showDot)
    }

    /// 已经是构造的、锁定的、本来就随便放的点不动；修不了的说出来
    @Test func leavesOthersAlone() throws {
        for script in ["A = point(0,0)\nB = point(3,0)\nC = regularVertex(A,B,4,2)\nD = regularVertex(A,B,4,3)\np = polygon(A,B,C,D)\nk = angleMark(C,B,A)",
                       "A = point(0,0) [locked]\nB = point(3,0) [locked]\nC = point(3,3) [locked]\nD = point(0,3) [locked]\np = polygon(A,B,C,D)",
                       "A = point(1,3)\nB = point(-2,0)\nC = point(4,0)\nt = polygon(A,B,C)\nP = point(1,1)"] {
            let (s, r) = try fixed(script)
            #expect(r.isEmpty, "\(r)"); #expect(s == Sketch(objects: s.objects))
        }
        let r = try fixed("A = point(0,0)\nB = point(3,0)\nC = point(0,1)\nD = point(3,1)\na = segment(A,B) [marks=1]\nM = midpoint(C,D)\nN = midpoint(A,C)\nk = segment(M, N)\nb = segment(C,D) [marks=1]").1
        #expect(!r.isEmpty)
        // 只动新加的
        var s = Sketch(objects: try ConstructionScript.parse("A = point(0,0)\nB = point(3,0)\nC = point(3,3)\nD = point(0,3)"))
        let c = try SketchEdit.apply(script: "p = polygon(A,B,C,D)\nAC = segment(A,C)\nE = point(1,1)", to: &s)
        #expect(c.drag.changed == ["E 是 AC 上的点"], "\(c.drag)")
    }

    @Test func labels() throws {
        let script = "A = point(0,0) [labelDx=3, labelDy=-9]\nB = point(1,1) [labelDx=12, autoLabel=false]\nC = point(2,0) [showLabel=false]\ns = segment(A,B)"
        var s = Sketch(objects: try ConstructionScript.parse(script))
        s.placeLabels(script: script)
        #expect(s.objects.map(\.label.auto) == [true, false, true, false])
        #expect(s.objects[0].label.offset == ConstructionScript.defaultLabel(for: s.objects[0].definition).offset)
        // 用户挪过的标签：照抄脚本去画新图，还在原处
        let copy = ConstructionScript.export(s.objects)
        #expect(copy.contains("autoLabel=false"))
        var t = Sketch(objects: try ConstructionScript.parse(copy)); t.placeLabels(script: copy)
        #expect(t.objects[1].label == s.objects[1].label)
        // 让 AI 挪一个标签：照写的挪
        _ = try SketchEdit.apply(script: "A = point(0,0) [labelDx=20]", to: &s)
        #expect(!s.objects[0].label.auto && s.objects[0].label.offset.x == 20)
    }
}
