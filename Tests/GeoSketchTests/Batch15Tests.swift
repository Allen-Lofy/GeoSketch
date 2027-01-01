import AppKit
import Foundation
import Testing
import GeoKernel
@testable import GeoSketch

/// 第 15 批：作等角、弧度、直角符号开关、坐标系按钮
@MainActor struct Batch15Tests {
    private let triangle = """
        P = (4, 0)
        Q = (0, 0)
        R = (3, 3)
        m = angleMark(P, Q, R)
        A = (-3, -2)
        V = (-5, -2)
        """

    private func degrees(_ e: EditorModel, _ a: String, _ v: String, _ c: String) -> Double {
        let pa = e.geometry[e.id(a)]!.asPoint!, pv = e.geometry[e.id(v)]!.asPoint!, pc = e.geometry[e.id(c)]!.asPoint!
        let u = pa - pv, w = pc - pv
        return atan2(u.cross(w), u.dot(w)) * 180 / .pi
    }

    @Test func copyAngleFollowsTheOriginal() throws {
        let e = try makeEditor(triangle)
        let k = try #require(e.knownAngles().first)
        #expect(k.title == "∠PQR" && abs(k.degrees - 45) < 1e-9)
        e.commitCopiedAngle(side: e.id("A"), vertex: e.id("V"), from: k, clockwise: false)
        #expect(abs(degrees(e, "A", "V", "A'") - 45) < 1e-9)
        // 原来的角变成 60°，新角跟着变
        e.document.sketch[e.id("R")]!.definition = .freePoint(x: 2, y: 2 * 3.0.squareRoot())
        #expect(abs(degrees(e, "A", "V", "A'") - 60) < 1e-9)
        // 新的角标记显示度数，脚本能读写
        let text = ConstructionScript.export(e.sketch.objects)
        #expect(text.contains("rotateByAngle(A, V, P, Q, R)"))
        let back = Solver.evaluate(Sketch(objects: try ConstructionScript.parse(text)))
        #expect(back.count == e.geometry.count)
    }

    @Test func copyAngleClockwise() throws {
        let e = try makeEditor(triangle)
        e.commitCopiedAngle(side: e.id("A"), vertex: e.id("V"), from: e.knownAngles()[0], clockwise: true)
        #expect(abs(degrees(e, "A", "V", "A'") + 45) < 1e-9)
        #expect(try ConstructionScript.parse("A = (0,0)\nB = (1,0)\nC = (0,1)\nX = rotateByAngle(B, A, B, A, C, clockwise=true)").count == 4)
    }

    @Test func radiansAreStoredAsDegrees() throws {
        #expect(EditorModel.degreesExpression("pi/6", radians: true) == "(pi/6)*180/pi")
        #expect(EditorModel.degreesExpression(" 30 ", radians: false) == "30")
        #expect(EditorModel.splitRadians("(pi/6)*180/pi") == ("pi/6", true))
        #expect(EditorModel.splitRadians("(a)*(b)*180/pi").radians == false)
        #expect(EditorModel.splitRadians("45") == ("45", false))
        let e = try makeEditor("A = (1, 0)\nV = (0, 0)")
        e.commitValuePrompt(.angle(side: e.id("A"), vertex: e.id("V")), value: EditorModel.degreesExpression("arcsin(1/2)", radians: true))
        #expect(abs(degrees(e, "A", "V", "A'") - 30) < 1e-9)
    }

    @Test func rightAngleSymbolCanBeTurnedOff() throws {
        let e = try makeEditor("A = (1, 0)\nV = (0, 0)\nC = (0, 1)\nm = angleMark(A, V, C)")
        guard case .angle(let a)? = e.geometry[e.id("m")] else { Issue.record(); return }
        #expect(a.isRight)
        var st = e.sketch[e.id("m")]!.style
        #expect(SketchRenderer.rightAngleShown(a, st).isRight)
        SketchRenderer.rightAngleSymbol = false
        defer { SketchRenderer.rightAngleSymbol = true }
        #expect(!SketchRenderer.rightAngleShown(a, st).isRight)
        st.rightAngle = true                                      // 单个角标记自己设了：不跟设置
        #expect(SketchRenderer.rightAngleShown(a, st).isRight)
        // 脚本、文件都记得
        let objs = try ConstructionScript.parse("A = (1, 0)\nV = (0, 0)\nC = (0, 1)\nm = angleMark(A, V, C) [right=false]")
        #expect(objs.last?.style.rightAngle == false)
        #expect(ConstructionScript.export(objs).contains("right=false"))
        let back = try JSONDecoder().decode(Style.self, from: JSONEncoder().encode(objs.last!.style))
        #expect(back.rightAngle == false)
    }

    @Test func axesButtonInsertsThenToggles() throws {
        let e = try makeEditor("A = (1, 1)")
        #expect(!e.hasVisibleAxes)
        e.run(.toggleAxes)
        #expect(e.hasVisibleAxes && e.sketch.objects.filter { $0.kind == .axes }.count == 1)
        e.run(.toggleAxes)
        #expect(!e.hasVisibleAxes && e.sketch.objects.filter { $0.kind == .axes }.count == 1)
        e.run(.toggleAxes)
        #expect(e.hasVisibleAxes)
    }

    /// 画板属性里坐标轴、网格两个开关：各管各的，都关了整个藏起来，不会多插一套
    @Test func boardAxesAndGridSwitches() throws {
        let e = try makeEditor("A = (1, 1)")
        func now() -> [Bool] { [e.showsBoardAxes, e.showsBoardGrid, e.hasVisibleAxes] }
        #expect(now() == [false, false, false])
        e.setBoardGrid(true); #expect(now() == [false, true, true] && e.selection.isEmpty)
        e.setBoardAxes(true); #expect(now() == [true, true, true])
        e.setBoardAxes(false); #expect(now() == [false, true, true])
        e.setBoardGrid(false); #expect(now() == [false, false, false])
        e.setBoardAxes(true); #expect(now() == [true, false, true])
        // 只开着 x 轴的，关了再开还是只有 x 轴
        let id = try #require(e.sketch.objects.first { $0.kind == .axes }?.id)
        e.axesBinding(id, \.showYAxis, fallback: true).wrappedValue = false
        e.setBoardAxes(false); e.setBoardAxes(true)
        #expect(e.sketch[id]?.definition.axesPart?.showYAxis == false && e.showsBoardAxes)
        e.setBoardAxes(false); e.setBoardGrid(true); #expect(now() == [false, true, true])
        #expect(e.sketch.objects.filter { $0.kind == .axes }.count == 1 && e.sketch.isWellFormed)
    }

    @Test func fillMenuHasPatternsAndOldCommands() throws {
        let e = try makeEditor("O = (0, 0)\nA = (3, 0)\nk = circle(O, A)\nP = (-1, -1)\nQ = (1, -1)\nR = (1, 1)\nT = (-1, 1)\np = polygon(P, Q, R, T)")
        e.selection = [e.id("k"), e.id("p")]
        let menu = e.contextMenu(at: e.point(2, 2))
        guard case .submenu(let fill)? = menu.flattened.first(where: { $0.title == "填充" })?.kind else { Issue.record("没有填充子菜单"); return }
        #expect(fill.contains { $0.title.hasPrefix("挖空填充") } && fill.contains { $0.title == "填充公共部分" })
        #expect(!menu.contains { $0.title.hasPrefix("挖空") })                  // 不再放在最外层
        guard case .submenu(let styles)? = fill.first(where: { $0.title == "样式" })?.kind,
              case .action(let hatch)? = styles.first(where: { $0.title.hasPrefix("斜线 ／") })?.kind else { Issue.record("没有样式"); return }
        e.selection = [e.id("k")]
        hatch()
        #expect(e.sketch[e.id("k")]!.style.pattern == .hatch && e.sketch[e.id("k")]!.style.fillOpacity == 0.25)
    }
}
