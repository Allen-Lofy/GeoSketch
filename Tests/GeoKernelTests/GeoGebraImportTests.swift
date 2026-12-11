import Foundation
import Testing
@testable import GeoKernel

// 测试用的 geogebra.xml 都是按格式手写的

private func ggb(_ construction: String, view: String = "") -> String {
    """
    <?xml version="1.0" encoding="utf-8"?>
    <geogebra format="5.0" app="classic">
    \(view)
    <construction title="" author="" date="">
    \(construction)
    </construction>
    </geogebra>
    """
}

private func point(_ l: String, _ x: Double, _ y: Double, free: Bool = true) -> String {
    """
    <element type="point" label="\(l)">
      <show object="true" label="true"/>
      <objColor r="\(free ? 77 : 68)" g="\(free ? 77 : 68)" b="\(free ? 255 : 68)" alpha="0.0"/>
      <coords x="\(x)" y="\(y)" z="1.0"/>
      <pointSize val="5"/>
    </element>
    """
}

private func command(_ name: String, _ inp: [String], _ out: [String]) -> String {
    let i = inp.enumerated().map { "a\($0.offset)=\"\($0.element)\"" }.joined(separator: " ")
    let o = out.enumerated().map { "a\($0.offset)=\"\($0.element)\"" }.joined(separator: " ")
    return "<command name=\"\(name)\"><input \(i)/><output \(o)/></command>"
}

private func element(_ type: String, _ l: String, _ body: String = "") -> String {
    "<element type=\"\(type)\" label=\"\(l)\"><show object=\"true\" label=\"false\"/>\(body)</element>"
}

private func load(_ xml: String) throws -> (Sketch, GeoGebraImport.Report, [UUID: Geometry]) {
    let (s, r) = try GeoGebraImport.convert(xml: xml)
    #expect(s.isWellFormed)
    return (s, r, Solver.evaluate(s))
}

private func obj(_ s: Sketch, _ n: String) -> GeoObject { s.objects.first { $0.name == n }! }
private func pos(_ g: [UUID: Geometry], _ s: Sketch, _ n: String) -> Vec2 { g[obj(s, n).id]!.asPoint! }
private func close(_ a: Vec2, _ b: Vec2, _ eps: Double = 1e-7) -> Bool { a.distance(to: b) < eps }

/// 曲线上的几个点都满足方程
private func onCurve(_ g: Geometry, _ f: (Vec2) -> Double) -> Bool {
    guard let prm = GeoMath.param(g) else { return false }
    for d in prm.domains {
        for k in 1..<10 {
            let t = d.lowerBound + (d.upperBound - d.lowerBound) * Double(k) / 10
            guard let p = prm.point(t), p.length < 100 else { continue }
            if abs(f(p)) > 1e-6 * max(1, p.lengthSquared) { return false }
        }
    }
    return true
}

struct MiniXMLTests {
    @Test func parsesAttributesEntitiesAndComments() throws {
        let x = try MiniXML.parse("""
        <?xml version="1.0"?><!-- 注释 --><a k = "1 &lt; 2" q='&quot;引号&quot;'><b/><c>文字&amp;<![CDATA[<原样>]]></c></a>
        """)
        #expect(x.name == "a")
        #expect(x["k"] == "1 < 2")
        #expect(x["q"] == "\"引号\"")
        #expect(x.children.map(\.name) == ["b", "c"])
        #expect(x.first("c")?.text == "文字&<原样>")
        #expect(MiniXML.decode("&#20013;&#x6587;") == "中文")
    }

    @Test func rejectsGarbage() {
        #expect(throws: (any Error).self) { try MiniXML.parse("没有标签") }
        #expect(throws: (any Error).self) { try GeoGebraImport.convert(xml: "<html></html>") }
    }
}

struct GeoGebraImportTests {
    @Test func intersectionsPickTheBranchStoredInTheFile() throws {
        let r3 = 3.0.squareRoot()
        // 两个交点故意按“下面的在前”写，检验不是照搬序号
        let xml = ggb(point("A", 0, 0) + point("B", 2, 0)
            + command("Circle", ["A", "B"], ["c"]) + element("conic", "c", #"<matrix A0="1" A1="1" A2="-4" A3="0" A4="0" A5="0"/>"#)
            + command("Circle", ["B", "A"], ["d"]) + element("conic", "d", #"<matrix A0="1" A1="1" A2="0" A3="0" A4="-2" A5="0"/>"#)
            + command("Intersect", ["c", "d"], ["C", "D"])
            + point("C", 1, -r3, free: false) + point("D", 1, r3, free: false))
        let (s, r, g) = try load(xml)
        #expect(close(pos(g, s, "C"), Vec2(1, -r3)))
        #expect(close(pos(g, s, "D"), Vec2(1, r3)))
        #expect(r.approximated.isEmpty && r.skipped.isEmpty && r.mismatched.isEmpty)
        #expect(r.converted == 6)
        if case .circle(let c, _) = obj(s, "c").definition { #expect(c == obj(s, "A").id) } else { Issue.record("c 应该是圆") }
    }

    @Test func polygonEdgesAreSegmentsNamedLikeGeoGebra() throws {
        let xml = ggb(point("A", 0, 0) + point("B", 4, 0) + point("C", 0, 3)
            + command("Polygon", ["A", "B", "C"], ["t1", "c", "a", "b"])
            + element("polygon", "t1", #"<objColor r="153" g="51" b="0" alpha="0.1"/><lineStyle thickness="5" type="0"/>"#)
            + element("segment", "c", #"<coords x="0" y="1" z="0"/>"#)
            + element("segment", "a", #"<coords x="3" y="4" z="-12"/>"#)
            + element("segment", "b", #"<coords x="1" y="0" z="0"/>"#))
        let (s, r, _) = try load(xml)
        #expect(r.mismatched.isEmpty)
        let poly = obj(s, "t1")
        #expect(poly.style.lineWidth == 0)
        #expect(abs(poly.style.fillOpacity - 0.1) < 1e-9)
        guard case .lineThrough(let p, let q, .segment) = obj(s, "a").definition else { Issue.record("a 应该是线段"); return }
        #expect(Set([p, q]) == Set([obj(s, "B").id, obj(s, "C").id]))
    }

    @Test func functionsTranslateGeoGebraSyntax() throws {
        let xml = ggb(#"<expression label="f" exp="f(x) = 2x² + sin(x) + log(ℯ)"/>"# + element("function", "f")
            + #"<expression label ="g" exp="g(x) = f(x) / 2 + x³"/>"# + element("function", "g"))
        let (s, r, _) = try load(xml)
        #expect(r.skipped.isEmpty)
        let vars: [String: Double] = [:]
        guard case .function(let fe, _, _) = obj(s, "f").definition, case .function(let ge, _, _) = obj(s, "g").definition else {
            Issue.record("应该是函数"); return
        }
        func eval(_ e: String, _ x: Double) throws -> Double {
            try ExprParser.parse(e).evaluate(EvalContext(variables: vars.merging(["x": x]) { $1 }))
        }
        #expect(abs(try eval(fe, 1) - (2 + sin(1) + 1)) < 1e-9)
        #expect(abs(try eval(ge, 2) - ((8 + sin(2) + 1) / 2 + 8)) < 1e-9)
    }

    @Test func unknownCommandsFallBackToTheStoredPosition() throws {
        let xml = ggb(point("A", 1, 1) + command("SomethingNew", ["A"], ["P"]) + point("P", 5, 6, free: false))
        let (s, r, g) = try load(xml)
        #expect(close(pos(g, s, "P"), Vec2(5, 6)))
        #expect(r.approximated == ["P（SomethingNew）"])
        #expect(r.summary.contains("1 个对象只按位置导入"))
    }

    @Test func equationsBecomeExactStaticConics() throws {
        let xml = ggb(#"<expression label="e" exp="e: x^2/9 + y^2/4 = 1"/>"#
            + element("conic", "e", #"<matrix A0="0.1111111111111111" A1="0.25" A2="-1" A3="0" A4="0" A5="0"/>"#)
            + #"<expression label="p" exp="p: y = x^2"/>"#
            + element("conic", "p", #"<matrix A0="1" A1="0" A2="0" A3="0" A4="0" A5="-0.5"/>"#)
            + #"<expression label="h" exp="h: x^2 - y^2 = 1"/>"#
            + element("conic", "h", #"<matrix A0="1" A1="-1" A2="-1" A3="0" A4="0" A5="0"/>"#)
            + #"<expression label="k" exp="k: (x - 1)^2 + (y + 2)^2 = 4"/>"#
            + element("conic", "k", #"<matrix A0="1" A1="1" A2="1" A3="0" A4="-1" A5="2"/>"#)
            + #"<expression label="r" exp="r: 2x^2 + 2xy + 2y^2 = 3"/>"#
            + element("conic", "r", #"<matrix A0="2" A1="2" A2="-3" A3="1" A4="0" A5="0"/>"#)
            + #"<expression label="l" exp="l: y = 2x + 1"/>"# + element("line", "l", #"<coords x="2" y="-1" z="1"/>"#))
        let (s, r, g) = try load(xml)
        #expect(r.approximated.isEmpty && r.skipped.isEmpty && r.mismatched.isEmpty)
        #expect(onCurve(g[obj(s, "e").id]!) { $0.x * $0.x / 9 + $0.y * $0.y / 4 - 1 })
        #expect(onCurve(g[obj(s, "p").id]!) { $0.y - $0.x * $0.x })
        #expect(onCurve(g[obj(s, "h").id]!) { $0.x * $0.x - $0.y * $0.y - 1 })
        #expect(onCurve(g[obj(s, "r").id]!) { 2 * $0.x * $0.x + 2 * $0.x * $0.y + 2 * $0.y * $0.y - 3 })
        if case .circle(let c, let rad) = g[obj(s, "k").id]! { #expect(close(c, Vec2(1, -2)) && abs(rad - 2) < 1e-9) } else { Issue.record("k 应该是圆") }
        #expect(onCurve(g[obj(s, "l").id]!) { 2 * $0.x - $0.y + 1 })
    }

    @Test func angleSlidersAndRotation() throws {
        let xml = ggb(point("A", 0, 0) + point("B", 2, 0)
            + #"<element type="angle" label="α"><value val="0.5235987755982988"/><show object="true" label="true"/><slider min="0" max="6.283185307179586" x="1" y="3" fixed="false"/><animation step="0.017453292519943295" speed="1" type="0" playing="false"/></element>"#
            + command("Rotate", ["B", "α", "A"], ["B'"]) + point("B'", 3.0.squareRoot(), 1, free: false)
            + command("Rotate", ["B", "90°", "A"], ["B''"]) + point("B''", 0, 2, free: false))
        let (s, r, g) = try load(xml)
        #expect(r.mismatched.isEmpty)
        if case .slider(let v, let lo, let hi, let step, _, _) = obj(s, "α").definition {
            #expect(abs(v - 30) < 1e-9 && lo == 0 && abs(hi - 360) < 1e-9 && abs(step - 1) < 1e-9)
        } else { Issue.record("α 应该是滑块") }
        #expect(close(pos(g, s, "B'"), Vec2(3.0.squareRoot(), 1)))
        #expect(close(pos(g, s, "B''"), Vec2(0, 2)))
    }

    @Test func dynamicTextAndMeasurements() throws {
        let xml = ggb(point("A", 0, 0) + point("B", 3, 4)
            + command("Segment", ["A", "B"], ["s"]) + element("segment", "s", #"<coords x="4" y="-3" z="0"/>"#)
            + command("Distance", ["A", "B"], ["d"]) + #"<element type="numeric" label="d"><value val="5"/></element>"#
            + command("Circle", ["A", "d"], ["c"]) + element("conic", "c", #"<matrix A0="1" A1="1" A2="-25" A3="0" A4="0" A5="0"/>"#)
            + #"<expression label="t" exp="&quot;AB 的长 = &quot; + s"/>"#
            + #"<element type="text" label="t"><show object="true" label="false"/><startPoint x="1" y="2" z="1"/></element>"#)
        let (s, r, g) = try load(xml)
        #expect(r.skipped.isEmpty && r.approximated.isEmpty && r.mismatched.isEmpty)
        if case .circle(_, let rad) = g[obj(s, "c").id]! { #expect(abs(rad - 5) < 1e-9) } else { Issue.record("c 应该是圆") }
        #expect(obj(s, "t").label.text == "\\text{AB }的长\\text{ = }{{len(A,B)}}")
        #expect(g[obj(s, "t").id] == .text(Vec2(1, 2)))
    }

    @Test func pointsOnPathsKeepTheirPosition() throws {
        let xml = ggb(point("A", 0, 0) + point("B", 4, 0)
            + command("Segment", ["A", "B"], ["s"]) + element("segment", "s", #"<coords x="0" y="1" z="0"/>"#)
            + command("Point", ["s"], ["P"]) + point("P", 1, 0)
            + command("Circle", ["A", "B"], ["c"]) + element("conic", "c", #"<matrix A0="1" A1="1" A2="-16" A3="0" A4="0" A5="0"/>"#)
            + command("Point", ["c"], ["Q"]) + point("Q", 0, 4)
            + #"<expression label="f" exp="f(x) = x^2"/>"# + element("function", "f")
            + command("Point", ["f"], ["R"]) + point("R", 1.5, 2.25)
            + command("Midpoint", ["s"], ["M"]) + point("M", 2, 0, free: false)
            + command("OrthogonalLine", ["M", "s"], ["m"]) + element("line", "m", #"<coords x="1" y="0" z="-2"/>"#))
        let (s, r, g) = try load(xml)
        #expect(r.mismatched.isEmpty && r.approximated.isEmpty)
        #expect(close(pos(g, s, "P"), Vec2(1, 0)))
        #expect(close(pos(g, s, "Q"), Vec2(0, 4)))
        #expect(close(pos(g, s, "R"), Vec2(1.5, 2.25), 1e-6))
        #expect(close(pos(g, s, "M"), Vec2(2, 0)))
    }

    @Test func viewAxesAndStyles() throws {
        let view = """
        <euclidianView><size width="800" height="600"/><coordSystem xZero="400" yZero="300" scale="40" yscale="40"/>
        <evSettings axes="true" grid="true"/></euclidianView>
        """
        let xml = ggb(point("A", 1, 1)
            + command("Line", ["A", "(3, 2)"], ["l"])
            + #"<element type="line" label="l"><show object="false" label="false"/><objColor r="255" g="0" b="0" alpha="0"/><lineStyle thickness="10" type="15"/><coords x="-1" y="2" z="-1"/></element>"#
            + command("Intersect", ["l", "xAxis"], ["X"]) + point("X", -1, 0, free: false), view: view)
        let (s, r, g) = try load(xml)
        #expect(r.mismatched.isEmpty && r.approximated.isEmpty)
        #expect(s.view.scale == 40 && close(s.view.center, .zero))
        #expect(s.objects.first?.kind == .axes)
        let l = obj(s, "l")
        #expect(l.hidden && l.style.dash == .dashed && abs(l.style.lineWidth - 3) < 1e-9 && l.style.color == RGBA(1, 0, 0))
        #expect(close(pos(g, s, "X"), Vec2(-1, 0)))
    }

    @Test func inlineCommandsPolyLineAndExpressionsAsNumbers() throws {
        // OrthogonalLine(A, Line[B, C])：输入里套命令；Curve 的范围写成 2π；坐标里有 ℯ
        let xml = ggb(point("A", 0, 0) + point("B", 4, 0) + point("C", 0, 4)
            + command("OrthogonalLine", ["A", "Line[B, C]"], ["h"]) + element("line", "h", #"<coords x="1" y="-1" z="0"/>"#)
            + command("PolyLine", ["A", "B", "C"], ["route"]) + element("polyline", "route")
            + command("CurveCartesian", ["cos(t)", "sin(t)", "t", "0", "(2 * pi)"], ["k"]) + element("curvecartesian", "k")
            + #"<expression label="U" exp="(1, ℯ - 2)" type="point"/>"# + point("U", 1, M_E - 2))
        let (s, r, g) = try load(xml)
        #expect(r.approximated.isEmpty && r.skipped.isEmpty && r.mismatched.isEmpty)
        #expect(onCurve(g[obj(s, "h").id]!) { $0.x - $0.y })
        #expect(s.objects.filter { $0.name.hasPrefix("route") }.count == 2)
        if case .parametric(_, _, _, let hi) = obj(s, "k").definition { #expect(abs(hi - 2 * .pi) < 1e-12) } else { Issue.record("k 应该是参数曲线") }
        #expect(close(pos(g, s, "U"), Vec2(1, M_E - 2)))
    }

    @Test func calculusCommands() throws {
        let xml = ggb(#"<expression label="f" exp="f(x) = x^(2) - 1"/>"# + element("function", "f")
            + command("Root", ["f", "0", "4"], ["R"]) + point("R", 1, 0, free: false)
            + command("Extremum", ["f"], ["V"]) + point("V", 0, -1, free: false)
            + command("Derivative", ["f"], ["df"]) + element("function", "df")
            + #"<expression label="s3" exp="df(3)"/><element type="numeric" label="s3"><value val="6"/></element>"#
            + command("Circle", ["V", "s3"], ["c"]) + element("conic", "c", #"<matrix A0="1" A1="1" A2="-35" A3="0" A4="0" A5="1"/>"#)
            + command("Integral", ["f", "-1", "2"], ["I"]) + #"<element type="numeric" label="I"><value val="0"/></element>"#
            + #"<expression label="g" exp="g(x) = If[x &lt; 0, (-x), If[0 ≤ x ≤ 2, 1, x - 1]]"/>"# + element("function", "g"))
        let (s, r, g) = try load(xml)
        #expect(r.approximated.isEmpty && r.skipped.isEmpty && r.mismatched.isEmpty)
        #expect(close(pos(g, s, "R"), Vec2(1, 0), 1e-6))
        #expect(close(pos(g, s, "V"), Vec2(0, -1), 1e-6))
        if case .circle(_, let rad) = g[obj(s, "c").id]! { #expect(abs(rad - 6) < 1e-9) } else { Issue.record("c 应该是圆") }
        if case .region = obj(s, "I").definition {} else { Issue.record("I 应该是定积分区域") }
        guard case .function(let ge, _, _) = obj(s, "g").definition else { Issue.record("g 应该是函数"); return }
        for (x, y) in [(-2.0, 2.0), (0.0, 1.0), (1.5, 1.0), (2.0, 1.0), (3.0, 2.0)] {
            #expect(abs(try ExprParser.parse(ge).evaluate(EvalContext(variables: ["x": x])) - y) < 1e-12)
        }
    }

    @Test func screenPinnedSlidersLandOnScreen() throws {
        // <slider absoluteScreenLocation="true" x="30" y="74">：屏幕像素，按原文件的视图换成画板坐标
        let view = #"<euclidianView><size width="800" height="600"/><coordSystem xZero="400" yZero="300" scale="50" yscale="50"/></euclidianView>"#
        let xml = ggb(#"<element type="numeric" label="k"><value val="1.3"/><slider min="0.5" max="2.5" absoluteScreenLocation="true" width="180" x="30" y="74" fixed="false" horizontal="true"/><show object="true" label="true"/></element>"#, view: view)
        let (s, _, _) = try load(xml)
        guard case .slider(_, _, _, _, let x, let y) = obj(s, "k").definition else { Issue.record("k 应该是滑块"); return }
        #expect(abs(x - (30 - 400) / 50.0) < 1e-9 && abs(y - (300 - 74) / 50.0) < 1e-9)
        #expect(!obj(s, "k").hidden)
    }
}
