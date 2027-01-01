import Foundation
import Testing
@testable import GeoKernel

@Suite struct InputLineTests {
    private func form(_ s: String) -> String { ConicForm.read(s)?.latex ?? "—" }
    private func kind(_ s: String) -> String { ConicForm.read(s)?.title ?? "—" }

    /// 公式框打出来的脚本写法、下标
    @Test func scriptsFromTheMathField() throws {
        var s = Sketch()
        for l in [#"A=\left(0,0\right)"#, #"B=\left(4,0\right)"#, #"C=\left(1,3\right)"#, #"c=circle\left(A,B\right)"#, #"\tan gent\left(c,B\right)"#, #"triangle\left(A,B,C\right)"#,
                  #"a_{\left(n+1\right)}=\frac{a_n}{2}+1"#, #"inter\sec tion\left(line\left(A,C\right),c\right)"#] {
            _ = try InputLine.read(MathFieldLatex.fromField(l, expression: true), in: s).add(to: &s)
        }
        #expect(s.objects.contains { $0.kind == .sequence } && s.objects.contains { $0.kind == .polygon || $0.name == "AB" })
        #expect(throws: (any Error).self) { try InputLine.read("intersect(A,B)", in: s).add(to: &s) }
    }

    /// 自动取的名字让给滑块；用户看得见的名字不动
    @Test func automaticNamesGiveWay() throws {
        var s = Sketch()
        for l in ["x=2", "y=ax^2", "x^2+y^2=4", "y=x+c"] { _ = try InputLine.read(l, in: s).add(to: &s) }
        #expect(s.objects.first { $0.name == "a" }?.kind == .slider && s.objects.first { $0.name == "c" }?.kind == .slider)
        #expect(Set(s.objects.map(\.name)).count == s.objects.count && s.objects.filter { $0.kind == .line || $0.kind == .circle }.count == 2)
        var t = Sketch()
        t.objects = try ConstructionScript.apply("A = point(0,0)\nB = point(3,0)\na = segment(A,B)", to: [])
        let i = t.objects.firstIndex { $0.name == "a" }!
        t.objects[i].label.visible = true
        #expect(throws: (any Error).self) { try InputLine.read("a=1", in: t).add(to: &t) }
        t.objects[i].label.visible = false; t.objects[i].label.text = nil
        _ = try InputLine.read("a=1", in: t).add(to: &t)
        #expect(t.objects.first { $0.name == "a" }?.kind == .slider && t.objects.count == 4)
    }

    @Test func conicsFromEquations() {
        #expect(ConicForm.read("x^2/9+y^2/4=1") == .conic(kind: .ellipse, a: "3", b: "2", h: "0", k: "0", vertical: false))
        #expect(ConicForm.read("4x^2+9y^2=36") == ConicForm.read(#"\frac{x^2}{9}+\frac{y^2}{4}=1"#))
        #expect(ConicForm.read("x^2/4+y^2/9=1") == .conic(kind: .ellipse, a: "3", b: "2", h: "0", k: "0", vertical: true))
        #expect(ConicForm.read("x^2+y^2=4") == .circle(h: "0", k: "0", r: "2"))
        #expect(ConicForm.read("x^2+y^2-2x+4y-4=0") == .circle(h: "1", k: "-2", r: "3"))
        #expect(ConicForm.read("x^2-y^2/3=1") == .conic(kind: .hyperbola, a: "1", b: #"\sqrt{3}"#, h: "0", k: "0", vertical: false))
        #expect(ConicForm.read("y^2/4-x^2=1") == .conic(kind: .hyperbola, a: "2", b: "1", h: "0", k: "0", vertical: true))
        #expect(ConicForm.read("y^2=4x") == .conic(kind: .parabola, a: "2", b: "0", h: "0", k: "0", vertical: false))
        #expect(ConicForm.read("x^2=-2y") == .conic(kind: .parabola, a: "-1", b: "0", h: "0", k: "0", vertical: true))
        #expect(kind("2x+3y=6") == "直线")
        // 斜的、三次的、空的、不是多项式的都不算
        for s in ["x*y=1", "x^2+x*y+y^2=1", "x^3+y^3=1", "x^2+y^2=-1", "x^2+y^2=0", "sin(x)+y^2=1", "abs(x)+abs(y)=1", "x^2=1"] { #expect(kind(s) == "—", "\(s)") }
    }

    @Test func conicsWithLetters() {
        #expect(ConicForm.read("x^2/a^2+y^2/b^2=1") == .conic(kind: .ellipse, a: "a", b: "b", h: "0", k: "0", vertical: false))
        #expect(ConicForm.read("y^2/a^2-x^2/b^2=1") == .conic(kind: .hyperbola, a: "a", b: "b", h: "0", k: "0", vertical: true))
        #expect(ConicForm.read("x^2/m+y^2=1") == .conic(kind: .ellipse, a: #"\sqrt{m}"#, b: "1", h: "0", k: "0", vertical: false))
        #expect(ConicForm.read("(x-m)^2+(y+1)^2=r^2") == .circle(h: "m", k: "-1", r: "r"))
        #expect(ConicForm.read("y^2=2px") == .conic(kind: .parabola, a: "p", b: "0", h: "0", k: "0", vertical: false))
        #expect(ConicForm.read("x^2+y^2=a") == .circle(h: "0", k: "0", r: #"\sqrt{a}"#))
    }

    /// 写出标准方程再读回来还是同一条
    @Test func standardFormReadsBack() {
        for s in ["(x-1)^2/9+(y+2)^2/5=1", "(x+3)^2-(y-1/2)^2/2=1", "(y-1)^2=6*(x+2)", "x^2/a^2+(y-k)^2/b^2=1", "y^2=2p*x", "(x+m)^2+y^2=3", "x^2/2-y^2/m=1", "x^2=-4y"] {
            guard let f = ConicForm.read(s) else { Issue.record("读不出 \(s)"); continue }
            #expect(ConicForm.read(f.latex) == f, "\(s) → \(f.latex)")
        }
        #expect(form("x^2/4+y^2/9=1") == #"\frac{x^{2}}{4}+\frac{y^{2}}{9}=1"#)
        #expect(form("y^2=2px") == "y^{2}=2p x")
    }

    private func read(_ s: String, _ base: Sketch = .init()) throws -> InputLine { try InputLine.read(s, in: base) }

    @Test func lines() throws {
        let want: [(String, String)] = [
            ("P=(0,3)", "点"), ("A(1,2)", "点"), ("(1, 2)", "点"), ("A_1=（1，2）", "点"), ("a=1", "滑块"), ("k = -3/2", "滑块"), (#"\alpha=2"#, "滑块"),
            ("y=x^2-2x", "函数"), ("x^2", "函数"), ("f(x)=ln x", "函数"), (#"f\left(x\right)=\frac{1}{x}"#, "函数"), ("$y=\\sin x$", "函数"), ("y=2", "函数"),
            ("x=2", "直线"), ("2x+3y=6", "直线"), ("x^2+y^2=4", "圆"), ("x^2/9+y^2/4=1。", "椭圆"), ("xy=1", "隐函数"), ("x=y^2", "抛物线"), ("sin(x*y)=0", "隐函数"),
            ("r=2cos(θ)", "极坐标曲线"), (#"\rho=1+\cos\theta"#, "极坐标曲线"), ("r^2=4cos(2θ)", "隐函数"), ("(cos t, sin t)", "参数曲线"), ("(2cos(t), t)", "参数曲线"),
            ("正方形ABCD", "正方形"), ("△ABC", "三角形"), ("$\\triangle ABC$", "三角形"), ("线段AB", "线段"), ("菱形 A B C D", "菱形"), ("Rt△ABC", "直角三角形"), ("正六边形ABCDEF", "正六边形"),
            ("c=circle(A,B)", "构造"), ("midpoint(A,B)", "构造"),
        ]
        for (s, t) in want { do { #expect(try read(s).title == t, "\(s)") } catch { Issue.record("\(s)：\(error)") } }
        #expect(try read("y=ax^2+bx").missing == ["a", "b"])
        #expect(try read("x^2/a^2+y^2/b^2=1").missing == ["a", "b"])
        #expect(try read("y^2=2px").missing == ["p"])
        #expect(try read("xy=k").missing == ["k"])
        for s in ["y=sqrt(x-1", "x^2+", "y>2x", "y\\ge x", "1+2", "a=b", "3=4", "y=", "x=1=2", ""] { #expect(throws: (any Error).self, "\(s)") { try read(s) } }
    }

    @Test func batch() throws {
        let b = InputBatch("""
        y = a x^2 - 2x - 1
        a = 2
        x^2/9 + y^2/4 = 1
        P = (0, 3)
        M = midpoint(P, Q)
        Q = (4, a)
        y = sqrt(x - 1
        正方形ABCD
        y = kx + 1
        """, on: Sketch())
        #expect(b.failed.map(\.text) == ["y = sqrt(x - 1"])
        #expect(b.failed.first?.problem == "少一个右括号")
        #expect(b.parameters == ["k"])   // a 在后面写了，不另建
        let g = Solver.evaluate(b.sketch)
        func p(_ n: String) -> Vec2? { b.sketch.objects.first { $0.name == n }.flatMap { g[$0.id]?.asPoint } }
        #expect(p("M") == Vec2(2, 2.5))
        #expect(!g.values.contains { !$0.isDefined })
        #expect(InputBatch("A=midpoint(B,C)\nB=midpoint(A,C)\nC=(0,0)", on: Sketch()).failed.count == 2)
    }

    @Test func squareKeepsShape() throws {
        var s = InputBatch("正方形ABCD", on: Sketch()).sketch
        let id = try #require(s.objects.first { $0.kind == .polygon }).id
        func row() throws -> InputRow { try #require(s.inputRows().first { $0.id == id }) }
        #expect(try row().title == "正方形 ABCD")
        #expect(try row().fields.map(\.key) == ["shape", "side0"])
        try s.setRowField(id, "side0", "5")
        var p = try #require(PolygonEdit(s, id))
        for i in 0..<4 { #expect(abs(p.value(i) - 5) < 1e-9); #expect(abs(p.value(~i) - 90) < 1e-9) }
        // 顶点 A 能改坐标；C 是算出来的，说清楚为什么改不了
        let a = try #require(s.objects.first { $0.name == "A" }), c = try #require(s.objects.first { $0.name == "C" })
        try s.editRow(a.id, "A=(1,1)")
        #expect(throws: (any Error).self) { try s.editRow(c.id, "C=(9,9)") }
        p = try #require(PolygonEdit(s, id))
        #expect(Set((0..<4).map { (p.value($0) * 1e6).rounded() }).count == 1)
        #expect(s.inputRows().first { $0.id == c.id }?.group == .built)
        try s.setRowField(id, "shape", "free-2")
        #expect(try row().title == "四边形 ABCD")
        // 矩形两个、菱形一边一角
        let r = InputBatch("矩形ABCD\n菱形EFGH\n△PQR", on: Sketch())
        #expect(r.failed.isEmpty)
        #expect(r.sketch.inputRows().filter { $0.group == .shape }.map { $0.fields.dropFirst().map(\.label) } == [["AB", "BC"], ["EF", #"\angle F"#], []])
    }

    @Test func shapeUsesExistingPoints() throws {
        let b = InputBatch("A=(0,0)\nB=(3,0)\n正方形ABCD", on: Sketch())
        let g = Solver.evaluate(b.sketch)
        #expect(b.sketch.objects.first { $0.name == "C" }.flatMap { g[$0.id]?.asPoint } == Vec2(3, 3))
        #expect(InputBatch("△ABC\n正方形ABDE", on: Sketch()).failed.isEmpty)
        // C 是中点，不能硬改成正方形的顶点
        #expect(InputBatch("A=(0,0)\nB=(3,0)\nC=midpoint(A,B)\n正方形ABCD", on: Sketch()).failed.count == 1)
    }

    @Test func editingConic() throws {
        var s = InputBatch("4x^2+9y^2=36", on: Sketch()).sketch
        let id = s.objects[0].id
        func row() -> InputRow { s.inputRows().first { $0.id == id }! }
        #expect(row().latex == "4x^{2}+9y^{2}=36")          // 照着写的显示
        #expect(row().extras.map(\.title) == ["焦点", "准线"])
        s.toggleRowExtra(id, "foci")
        #expect(row().extras[0].on)
        try s.setRowField(id, "a", "5")
        try s.setRowField(id, "b", "3")
        #expect(row().latex == #"\frac{x^{2}}{25}+\frac{y^{2}}{9}=1"#)
        let f = Solver.evaluate(s)
        #expect(s.objects.filter { $0.name.hasPrefix("F_") }.compactMap { f[$0.id]?.asPoint } == [Vec2(-4, 0), Vec2(4, 0)])   // 焦点跟着走
        // 上面的点留得住：椭圆 → 圆 → 双曲线都还在曲线上
        s.add(.pointOnCurve(curve: id, t: 0.6), name: "T")
        try s.editRow(id, "x^2+y^2=9")
        #expect(row().title == "圆" && s[id]?.kind == .circle)
        #expect(Solver.evaluate(s)[s.objects.first { $0.name == "T" }!.id]?.asPoint.map { abs($0.length - 3) < 1e-9 } == true)
        try s.setRowField(id, "h", "1")
        #expect(row().latex == #"\left(x-1\right)^{2}+y^{2}=9"#)
        try s.editRow(id, "x^2/4-y^2=1")
        #expect(row().title == "双曲线" && !s.objects.contains { $0.name == "O" })
        #expect(row().extras.map(\.title) == ["焦点", "准线", "渐近线"])
        // 隐函数上放不住点：不改，说清楚
        let before = s
        #expect(throws: (any Error).self) { try s.editRow(id, "x^3+y^3=1") }
        #expect(s == before)
        s.remove([s.objects.first { $0.name == "T" }!.id])
        try s.editRow(id, "x^3+y^3=1")
        #expect(row().title == "隐函数")
        #expect(throws: (any Error).self) { try s.editRow(id, "P=(1,2)") }
    }

    @Test func extrasAreRight() throws {
        for (eq, foci) in [("x^2/9+y^2/25=1", [Vec2(0, -4), Vec2(0, 4)]), ("(x-1)^2/16-(y-2)^2/9=1", [Vec2(-4, 2), Vec2(6, 2)]), ("y^2=4x", [Vec2(1, 0)]), ("x^2=-8(y-1)", [Vec2(0, -1)]), ("x^2/a^2+y^2/b^2=1", [])] {
            var s = InputBatch(eq, on: Sketch()).sketch
            let id = s.objects.first { $0.kind == .conic }!.id
            for e in s.inputRows().first(where: { $0.id == id })!.extras { s.toggleRowExtra(id, e.key) }
            let g = Solver.evaluate(s)
            if !foci.isEmpty { #expect(s.objects.filter { $0.name.hasPrefix("F") }.compactMap { g[$0.id]?.asPoint } == foci, "\(eq)") }
            for e in s.inputRows().first(where: { $0.id == id })!.extras { #expect(e.on); s.toggleRowExtra(id, e.key) }
            #expect(!s.objects.contains { $0.name.hasPrefix("F") })
        }
    }

    @Test func otherFields() throws {
        var s = InputBatch("a=1\nf(x)=ax^2\nx=2\n(cos t, sin t)\nP=(1,2)", on: Sketch()).sketch
        func id(_ n: String) -> UUID { s.objects.first { $0.name == n }!.id }
        #expect(s.inputRows().map(\.title).count == 5)
        #expect(s.inputRows()[1].latex == #"f\left(x\right)=ax^{2}"#)
        try s.setRowField(id("a"), "value", "8")
        #expect(s.inputRows()[0].slider == -5...8)
        try s.setRowField(id("f"), "min", "0")
        try s.editRow(id("f"), "f(x)=ax")
        if case .function(let e, let lo, _)? = s[id("f")]?.definition { #expect(e == "ax" && lo == 0) }
        try s.setRowField(id("P"), "x", "a+1")
        #expect(Solver.evaluate(s)[id("P")]?.asPoint == Vec2(9, 2))
        #expect(throws: (any Error).self) { try s.setRowField(id("P"), "x", "q+1") }
        let line = s.inputRows().first { $0.title == "直线" || $0.latex == "x=2" }!
        try s.editRow(line.id, "x=a")
        #expect(s.inputRows().first { $0.id == line.id }?.latex == "x=a")
        // 存盘再开
        let back = try JSONDecoder().decode(Sketch.self, from: JSONEncoder().encode(s))
        #expect(back.inputRows() == s.inputRows())
    }
}

/// 点开一行以后列的东西，和分段、数列在行里改
@Suite struct InputDetailTests {
    private func make(_ lines: String) -> Sketch { InputBatch(lines, on: Sketch()).sketch }
    private func id(_ s: Sketch, _ n: String) -> UUID { s.objects.first { $0.name == n }!.id }
    private func titles(_ s: Sketch, _ id: UUID) -> [String] { s.inputDetail(id, Solver.solve(s), visibleX: -10...10).map(\.title) }
    private func part(_ s: Sketch, _ id: UUID, _ key: String) -> InputLinePart? { s.inputDetail(id, Solver.solve(s)).flatMap(\.parts).first { $0.key == key } }

    @Test func functionShowsRangeZerosAndExtrema() throws {
        var s = make("f(x)=x^2-2x-3")
        let f = id(s, "f")
        let d = s.inputDetail(f, Solver.solve(s), visibleX: -10...10)
        #expect(d.map(\.title) == ["", "零点", "极小值点", "$y$ 轴交点", "标出"])
        #expect(d[1].parts[0].value.contains("-1") && d[1].parts[0].value.contains("3"))
        #expect(d[2].parts[0].value == "$(1,\\,-4)$")
        // 看不见的范围不找
        #expect(titles(s, f).count == 5 && s.inputDetail(f, Solver.solve(s)).count == 2)
        try s.setRowField(f, "range", "0|2\\pi")
        #expect(part(s, f, "min")?.value == "0" && part(s, f, "max")?.value == "2\\pi")
        try s.setRowField(f, "range", "|")
        #expect(part(s, f, "min")?.value == "")
        try s.setRowField(f, "label", "")
        #expect(s[f]?.label.visible == true && part(s, f, "label")?.on == true)
        // 标着的式子跟着改
        try s.editRow(f, "f(x)=x+1")
        #expect(s[f]?.label.text?.contains("x+1") == true)
        try s.setRowField(f, "label", "")
        #expect(s[f]?.label.visible == false)
    }

    @Test func conicAndPolygonDetails() throws {
        var s = make("x^2/9+y^2/4=1\n正方形ABCD")
        let e = s.objects.first { $0.kind == .conic }!.id
        #expect(titles(s, e) == ["", "中心", "焦点在", "标出"])
        try s.setRowField(e, "foci", "")
        #expect(part(s, e, "foci")?.on == true && s.objects.contains { $0.name == "F_1" })
        let p = s.objects.first { $0.kind == .polygon }!.id
        let d = s.inputDetail(p, Solver.solve(s))
        #expect(d.map(\.title).prefix(2) == ["形状", "可以改"])
        #expect(d.contains { $0.isNote && $0.parts[0].value.contains("C、D 由 A、B 决定") }, "\(d)")
    }

    @Test func piecewiseEditsInPlace() throws {
        var s = Sketch()
        let f = s.add(.piecewise(.init(pieces: PiecewiseSpec.defaultPieces)))
        func spec() -> PiecewiseSpec { if case .piecewise(let p)? = s[f]?.definition { return p }; fatalError() }
        #expect(s.inputRow(f, Solver.solve(s))?.latex?.contains("cases") == true)
        try s.setRowField(f, "expr1", "a*x+1")
        #expect(spec().pieces[1].expr == "a*x+1" && s.objects.contains { $0.name == "a" && $0.kind == .slider })
        try s.setRowField(f, "add", "")
        #expect(spec().pieces.count == 3 && spec().pieces[1].hi == "1" && spec().pieces[2].lo == "1" && spec().pieces[2].loClosed)
        try s.setRowField(f, "loClosed2", "")
        #expect(!spec().pieces[2].loClosed)
        try s.setRowField(f, "del1", "")
        #expect(spec().pieces.count == 2)
        try s.setRowField(f, "endpoints", "")
        #expect(!spec().showEndpoints)
        #expect(throws: (any Error).self) { try s.setRowField(f, "expr0", "x^") }
        #expect(spec().pieces[0].expr == "x^2")
        // 周期：写了一头，另一头自己补上；清空一头就不重复
        var p = Sketch()
        let g = p.add(.piecewise(.init(pieces: [.init(expr: "x", lo: "0", hi: "1")])))
        try p.setRowField(g, "loP", "0")
        #expect(part(p, g, "hiP")?.value == "1" && p.inputDetail(g, Solver.solve(p)).contains { $0.title == "延拓" })
        try p.setRowField(g, "hiP", "")
        #expect(part(p, g, "loP")?.value == "" && !p.inputDetail(g, Solver.solve(p)).contains { $0.title == "延拓" })
    }

    @Test func sequencesFromText() throws {
        #expect(try InputLine.read("a_n=1/n", in: Sketch()).title == "数列")
        #expect(try InputLine.read("a_{n+1}=a_n/2+1", in: Sketch()).title == "数列")
        #expect(try InputLine.read("a_1=2", in: Sketch()).title == "滑块")
        var s = make("b_n=n^2")
        let b = id(s, "b")
        func spec() -> SequenceSpec { if case .sequence(let p)? = s[b]?.definition { return p }; fatalError() }
        #expect(spec().expr == "n^2")
        try s.setRowField(b, "count", "8")
        try s.setRowField(b, "mode", "recursive")
        #expect(spec().mode == .recursive && spec().count == "8" && Solver.evaluate(s)[b]?.isDefined == true)
        try s.setRowField(b, "style", "cobweb")
        #expect(spec().plotStyle == .cobweb)
        // 改成二阶：首项不够时说清楚，蛛网图自己换掉
        #expect(throws: (any Error).self) { try s.setRowField(b, "expr", "b_n+b_{n-1}") }
        try s.setRowField(b, "first", "1, 1")
        try s.setRowField(b, "expr", "b_n+b_{n-1}")
        #expect(spec().plotStyle == .points)
        try s.setRowField(b, "limit", "")
        #expect(spec().showLimit && !spec().limitExpr.isEmpty)
    }

    /// “＋”里的每一种、每一个常用例子都画得出来
    @Test func everyTemplateDraws() {
        for t in InputTemplate.all(in: Sketch()) {
            if let d = t.definition {
                var s = Sketch(); let i = s.add(d)
                #expect(Solver.evaluate(s)[i]?.isDefined == true, "\(t.title)")
                #expect(!s.inputDetail(i, Solver.solve(s)).isEmpty)
                continue
            }
            for text in [t.text] + t.presets.map(\.text) {
                let b = InputBatch(text, on: Sketch())
                #expect(b.failed.isEmpty, "\(t.title)：\(text) \(b.failed.first?.problem ?? "")")
                #expect(b.results.first.map { !$0.ids.isEmpty } == true)
            }
        }
    }
}
