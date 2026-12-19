import AppKit
import Foundation
import Testing
import GeoKernel
@testable import GeoSketch

/// 自由变换（⌘T）和标准视图（⌥⌘0）
@MainActor struct FreeTransformTests {
    private let triangle = """
    A = (0, 0)
    B = (4, 0)
    C = (0, 3)
    s = segment(A, B)
    t = segment(B, C)
    u = segment(C, A)
    """

    private func handle(_ e: EditorModel, _ h: FreeTransform.Handle) throws -> CGPoint {
        try #require(e.freeTransformHandles().first { $0.handle == h }).point
    }
    private func drag(_ e: EditorModel, from p: CGPoint, by d: CGSize) {
        e.mouseDown(at: p, clickCount: 1, shift: false, panning: false)
        e.mouseDragged(to: CGPoint(x: p.x + d.width / 2, y: p.y + d.height / 2))
        e.mouseDragged(to: CGPoint(x: p.x + d.width, y: p.y + d.height))
        e.mouseUp(at: CGPoint(x: p.x + d.width, y: p.y + d.height))
    }
    private func near(_ a: Vec2?, _ x: Double, _ y: Double, _ tol: Double = 1e-6) -> Bool {
        a.map { $0.distance(to: Vec2(x, y)) < tol } ?? false
    }
    private func at(_ e: EditorModel, _ n: String) -> Vec2? { e.geometry[e.id(n)]?.asPoint }

    @Test func cornerScalesEvenlyAboutTheOppositeCorner() throws {
        let e = try makeEditor(triangle)
        e.tool = .freeTransform
        #expect(e.freeTransform != nil)
        // 4×3（200×150 像素）的框，右上角往里拖一半
        drag(e, from: try handle(e, .scale(x: 1, y: 1)), by: CGSize(width: -100, height: -75))
        #expect(near(at(e, "A"), 0, 0) && near(at(e, "B"), 2, 0) && near(at(e, "C"), 0, 1.5))
        #expect(e.freeTransform?.factor == Vec2(0.5, 0.5))
    }

    @Test func sideStretchesOneWayAndShiftFreesTheCorner() throws {
        let e = try makeEditor(triangle)
        e.tool = .freeTransform
        drag(e, from: try handle(e, .scale(x: 1, y: 0)), by: CGSize(width: 100, height: 40))
        #expect(near(at(e, "B"), 6, 0) && near(at(e, "C"), 0, 3))
        e.modifiers = .shift
        drag(e, from: try handle(e, .scale(x: 1, y: 1)), by: CGSize(width: 0, height: 150))
        e.modifiers = []
        #expect(near(at(e, "B"), 6, 0) && near(at(e, "C"), 0, 6))
    }

    @Test func rotatesAboutTheCenterAndMovesInside() throws {
        let e = try makeEditor(triangle)
        e.tool = .freeTransform
        e.setFreeTransform(degrees: 90)
        // 中心 (2, 1.5) 不动
        #expect(near(at(e, "A"), 3.5, -0.5) && near(at(e, "B"), 3.5, 3.5) && near(at(e, "C"), 0.5, -0.5))
        drag(e, from: e.point(2, 1.5), by: CGSize(width: 50, height: 0))
        #expect(near(at(e, "A"), 4.5, -0.5))
    }

    @Test func escapeRestoresAndUndoStepsBack() throws {
        let e = try makeEditor(triangle)
        e.undoManager = UndoManager()
        e.undoManager?.groupsByEvent = false
        func step(_ body: () -> Void) { e.undoManager?.beginUndoGrouping(); body(); e.undoManager?.endUndoGrouping() }
        e.tool = .freeTransform
        step { e.setFreeTransform(width: 50) }
        step { e.setFreeTransform(width: 25) }
        #expect(abs((at(e, "B")! - at(e, "A")!).length - 1) < 1e-6)
        e.undoManager?.undo()
        #expect(abs((at(e, "B")! - at(e, "A")!).length - 2) < 1e-6)
        // 框跟着回来，接着还能变
        #expect(abs((e.freeTransform?.box.size.x ?? 0) - 2) < 1e-6)
        e.finishFreeTransform()

        let f = try makeEditor(triangle)
        f.tool = .freeTransform
        f.setFreeTransform(width: 30)
        f.cancelFreeTransform()
        #expect(f.freeTransform == nil && near(at(f, "B"), 4, 0))
    }

    /// 写成数值、表达式的半径一起变；线上、圆上的点留在相应的位置（垂线的参数是长度，也要变）
    @Test func sizesAndAttachedPointsFollow() throws {
        let e = try makeEditor("""
        r = slider(2, 0, 5, 0.1, -6, 4)
        O = (0, 0)
        c = circleRadius(O, "2")
        d = circleRadius(O, "r/2")
        P = pointOnCircle(c, 1.1)
        B = (4, 0)
        s = segment(O, B)
        n = perpendicular(s, B)
        Q = pointOnLine(n, 2)
        """)
        let p = at(e, "P")!, q = at(e, "Q")!
        e.tool = .freeTransform
        let center = e.freeTransform!.box.center
        e.setFreeTransform(width: 50)
        func image(_ v: Vec2) -> Vec2 { center + (v - center) / 2 }
        #expect(abs(e.geometry[e.id("c")]!.asCircle!.1 - 1) < 1e-6)
        #expect(abs(e.geometry[e.id("d")]!.asCircle!.1 - 0.5) < 1e-6)
        #expect(at(e, "P")!.distance(to: image(p)) < 1e-6)
        #expect(at(e, "Q")!.distance(to: image(q)) < 1e-6)
    }

    @Test func curvesByEquationAreLeftAlone() throws {
        let e = try makeEditor("f = function(\"x^2\")")
        e.tool = .freeTransform
        #expect(e.freeTransform == nil)
        #expect(e.status.message != nil)
    }

    @Test func onlyTheSelectionChanges() throws {
        let e = try makeEditor(triangle + "\nD = (8, 8)\nE = (9, 8)\nv = segment(D, E)")
        e.selection = [e.id("v")]
        e.tool = .freeTransform
        e.setFreeTransform(width: 200)
        #expect(near(at(e, "B"), 4, 0) && near(at(e, "D"), 7.5, 8) && near(at(e, "E"), 9.5, 8))
        // 点框外：结束，不改变图形
        e.mouseDown(at: CGPoint(x: 2, y: 2), clickCount: 1, shift: false, panning: false)
        e.mouseUp(at: CGPoint(x: 2, y: 2))
        #expect(e.freeTransform == nil && near(at(e, "D"), 7.5, 8))
    }

    @Test func imagesAndSolidsScale() throws {
        let e = try makeEditor("A = (0, 0)")
        var spec = SolidSpec(kind: .cuboid, origin: .zero)
        spec.width = 4; spec.depth = 2; spec.height = 3
        var solid: UUID?, image: UUID?
        e.perform("放入") { s in
            solid = s.addSolid(spec)
            image = s.add(.image(ImageSpec(center: Vec2(8, 0), width: 4, height: 2, data: Data())))
        }
        e.selection = [solid!, image!]
        e.tool = .freeTransform
        e.setFreeTransform(width: 50)
        guard case .solid(let s)? = e.sketch[solid!]?.definition, case .image(let i)? = e.sketch[image!]?.definition else { Issue.record("类型不对"); return }
        #expect(abs(s.width - 2) < 1e-9 && abs(s.depth - 1) < 1e-9 && abs(s.height - 1.5) < 1e-9)
        #expect(abs(i.width - 2) < 1e-9 && abs(i.height - 1) < 1e-9)
    }

    // MARK: 标准视图

    @Test func standardViewIsFullSizeAndShrinksOnlyWhenNeeded() throws {
        let e = try makeEditor(triangle)
        e.zoom(toPercent: 700)
        e.run(.standardView)
        #expect(abs(e.zoomPercent - 100) < 1e-9 && e.sketch.view.center.distance(to: Vec2(2, 1.5)) < 1e-9)

        let big = try makeEditor("A = (0, 0)\nB = (100, 60)\ns = segment(A, B)")
        big.run(.standardView)
        #expect(big.zoomPercent < 100)
        #expect(big.viewport.bounds.contains(big.point(0, 0)) && big.viewport.bounds.contains(big.point(100, 60)))

        // 有坐标系：原点在正中
        let axes = try makeEditor("ax = axes()\nA = (2, 1)")
        axes.pan(byScreen: CGSize(width: 300, height: 120))
        axes.run(.standardView)
        #expect(axes.sketch.view == ViewState())
    }

    @Test func pickingAnotherObjectRetargetsTheBox() throws {
        let e = try makeEditor(triangle + "\nD = (6, 5)\nE = (9, 5)\nv = segment(D, E)")
        e.selection = [e.id("s")]
        e.tool = .freeTransform
        e.mouseDown(at: e.point(7.5, 5), clickCount: 1, shift: false, panning: false)
        e.mouseUp(at: e.point(7.5, 5))
        #expect(e.freeTransform?.ids == [e.id("v")] && e.tool == .freeTransform)
        e.finishFreeTransform()
        #expect(e.tool == .select && e.freeTransform == nil)
        // 选了工具但画板是空的：不出错，单击空白处回到选择
        let blank = try makeEditor("")
        blank.tool = .freeTransform
        #expect(blank.freeTransform == nil)
        blank.mouseDown(at: CGPoint(x: 5, y: 5), clickCount: 1, shift: false, panning: false)
        #expect(blank.tool == .select)
    }

    @Test func shortcuts() {
        #expect(EditorCommand.zoomFit.defaultCombo == KeyCombo("0", .command))
        #expect(EditorCommand.standardView.defaultCombo == KeyCombo("0", [.command, .option]))
        #expect(ShortcutAction.tool(.freeTransform).defaultCombo == KeyCombo("t", .command))
        let all = ShortcutAction.all.compactMap(\.defaultCombo)
        #expect(Set(all).count == all.count)
    }
}
