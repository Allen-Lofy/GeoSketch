import AppKit
import Testing
import GeoKernel
@testable import GeoSketch

@MainActor
@Suite struct Batch27PickTests {
    private let script = """
        A = (0, 0)
        B = (4, 0)
        C = (0, 3)
        D = (4, 3)
        s = segment(A, B)
        t = segment(A, C)
        l = line(A, B)
        m = line(A, C)
        r = ray(B, D)
        v = vector(C, D)
        k = circle(A, B)
        h = arc(A, B, C)
        p = polygon(A, B, C)
        """

    private func pick(_ e: EditorModel, _ names: [String]) {
        e.selection = []
        for name in names { e.selection.insert(e.id(name)) }
    }

    @Test(arguments: [Tool.midpoint, .perpBisector], [["s"], ["A", "B"], ["s", "t"]])
    func endpointConstructions(_ tool: Tool, _ names: [String]) throws {
        let e = try makeEditor(script)
        pick(e, names)
        #expect(e.use(tool))
        #expect(e.tool == tool && e.pending.isEmpty)
        let a = e.id("A"), b = e.id("B"), c = e.id("C")
        let expected: [Definition] = tool == .midpoint
            ? [.midpoint(a: a, b: b), .midpoint(a: a, b: c)]
            : [.perpendicularBisector(a: a, b: b), .perpendicularBisector(a: a, b: c)]
        #expect(e.selectedObjects.map(\.definition) == Array(expected.prefix(names == ["s", "t"] ? 2 : 1)))
        #expect(e.status.message?.contains("接着点画布") == true)
    }

    @Test func batchUndoAndDrag() throws {
        let e = try makeEditor(script)
        e.undoManager = UndoManager()
        e.undoManager?.groupsByEvent = false
        let before = e.sketch
        pick(e, ["s", "t"])
        e.grouped { #expect(e.use(.midpoint)) }
        #expect(e.sketch.objects.count == before.objects.count + 2)
        e.undoManager?.undo()
        #expect(e.sketch == before)
        #expect(e.undoManager?.canUndo == false)
        e.undoManager?.redo()
        let mid = try #require(e.sketch.objects.first { $0.definition == .midpoint(a: e.id("A"), b: e.id("B")) }?.id)
        e.tool = .select
        e.selection = []
        let start = e.point(4, 0), end = e.point(6, 0)
        e.grouped {
            e.mouseDown(at: start, clickCount: 1, shift: false, panning: false)
            e.mouseDragged(to: end)
            e.mouseUp(at: end)
        }
        #expect(e.geometry[e.id("B")]?.asPoint == Vec2(6, 0))
        #expect(e.geometry[mid]?.asPoint == Vec2(3, 0))
    }

    @Test func repeatsAndReuses() throws {
        let e = try makeEditor(script)
        pick(e, ["s"])
        #expect(e.use(.midpoint))
        let first = e.selection, after = e.sketch
        #expect(!e.use(.midpoint))
        #expect(e.selection == first && e.sketch == after)
        pick(e, ["B", "A"])
        #expect(e.use(.midpoint))
        #expect(e.selection == first && e.sketch == after)
        #expect(e.status.message?.contains("已经有了") == true)
        pick(e, ["t"])
        #expect(e.use(.midpoint))
        #expect(e.selection != first && e.sketch.objects.count == after.objects.count + 1)
        #expect(e.tool == .midpoint)
    }

    @Test func translatedSegment() throws {
        let e = try makeEditor(script)
        let a = e.id("A"), c = e.id("C")
        let segment = e.document.sketch.add(.transformed(source: e.id("s"), transform: .translate(from: a, to: c), kind: .line))
        e.selection = [segment]
        #expect(e.use(.midpoint))
        let mid = try #require(e.selection.first)
        #expect(e.geometry[mid]?.asPoint == Vec2(2, 3))
        e.selection = [segment]
        #expect(e.use(.perpBisector))
        let bisector = try #require(e.selection.first)
        #expect(e.geometry[bisector]?.asLine?.p == Vec2(2, 3))
        #expect(e.sketch.objects.count { $0.hidden } == 2)
    }

    @Test(arguments: [["s"], ["h"], ["k"], ["B", "A"]])
    func division(_ names: [String]) throws {
        let e = try makeEditor(script)
        pick(e, names)
        let before = e.sketch, selected = e.selection
        #expect(!e.use(.divide))
        let expected: DivideTarget = switch names {
        case ["s"]: .points(e.id("A"), e.id("B"))
        case ["B", "A"]: .points(e.id("B"), e.id("A"))
        default: .curve(e.id(names[0]))
        }
        guard case .divide(let target)? = e.activeSheet else { Issue.record("应打开等分弹窗"); return }
        #expect(target == expected)
        #expect(e.tool == .divide && e.sketch == before && e.selection == selected)
    }

    @Test func intersections() throws {
        let e = try makeEditor(script + "\nq = circle(B, A)")
        pick(e, ["k", "q"])
        #expect(e.use(.intersection))
        let selected = e.selection, after = e.sketch
        let points = e.selectedObjects.compactMap { e.geometry[$0.id]?.asPoint }
        #expect(points.count == 2)
        #expect(points.contains { $0.y > 0 } && points.contains { $0.y < 0 })
        pick(e, ["q", "k"])
        #expect(e.use(.intersection))
        #expect(e.sketch == after && e.selection == selected)
        #expect(e.status.message?.contains("已经有了") == true)
    }

    @Test(arguments: [Tool.perpendicular, .parallel], [["l", "C"], ["C", "s", "l", "r", "v"]])
    func pointAndLines(_ tool: Tool, _ names: [String]) throws {
        let e = try makeEditor(script)
        pick(e, names)
        let c = e.id("C")
        #expect(e.use(tool))
        let defs = names.filter { $0 != "C" }.map {
            tool == .perpendicular ? Definition.perpendicular(line: e.id($0), point: c) : .parallel(line: e.id($0), point: c)
        }
        #expect(e.selectedObjects.map(\.definition) == defs)
    }

    @Test func bisectorOfThreePointsUsesSelectionOrder() throws {
        let e = try makeEditor(script)
        pick(e, ["B", "A", "C"])
        #expect(e.use(.angleBisector))
        #expect(e.selectedObjects.map(\.definition) == [.angleBisector(a: e.id("B"), vertex: e.id("A"), c: e.id("C"))])
        e.selection = []
        e.selection = [e.id("C"), e.id("A"), e.id("B")]
        #expect(e.use(.angleBisector))
        #expect(e.selectedObjects.map(\.definition) == [.angleBisector(a: e.id("A"), vertex: e.id("B"), c: e.id("C"))])
    }

    @Test func bisectorOfSegmentsUsesCommonEndpoint() throws {
        let e = try makeEditor(script)
        pick(e, ["s", "t"])
        #expect(e.use(.angleBisector))
        #expect(e.selectedObjects.map(\.definition) == [.angleBisector(a: e.id("B"), vertex: e.id("A"), c: e.id("C"))])
    }

    @Test func bisectorOfIntersectingLines() throws {
        let e = try makeEditor(script)
        pick(e, ["l", "m"])
        #expect(e.use(.angleBisector))
        let selected = e.selection, after = e.sketch
        let id = try #require(selected.first)
        let line = try #require(e.geometry[id]?.asLine)
        #expect(line.p == .zero)
        #expect(abs(line.direction.x - line.direction.y) < 1e-9)
        pick(e, ["m", "l"])
        #expect(e.use(.angleBisector))
        #expect(e.sketch == after && e.selection == selected)
    }

    @Test(arguments: [["A", "B", "C"], ["p"]])
    func triangleCenters(_ names: [String]) throws {
        let e = try makeEditor(script)
        pick(e, names)
        #expect(!e.use(.triangleCenters))
        guard case .triangleCenters(let a, let b, let c)? = e.activeSheet else { Issue.record("应打开四心弹窗"); return }
        #expect([a, b, c] == ["A", "B", "C"].map(e.id))
        #expect(e.tool == .triangleCenters)
    }

    @Test func fixedAngleUsesVertexFirst() throws {
        let e = try makeEditor(script)
        pick(e, ["C", "A"])
        #expect(!e.use(.angleWithSize))
        guard case .valuePrompt(.angle(let a, let v, _))? = e.activeSheet else { Issue.record("应打开定角弹窗"); return }
        #expect(a == e.id("A") && v == e.id("C"))
    }

    @Test(arguments: [["s", "C"], ["A", "B", "C"]])
    func compass(_ names: [String]) throws {
        let e = try makeEditor(script)
        pick(e, names)
        #expect(e.use(.compass))
        #expect(e.selectedObjects.map(\.definition) == [.compassCircle(center: e.id("C"), a: e.id("A"), b: e.id("B"))])
    }

    @Test func harmonicPointsAndLines() throws {
        let e = try makeEditor(script + "\nX = (1, 0)\nj = line(A, D)")
        pick(e, ["B", "A", "X"])
        #expect(e.use(.harmonic))
        #expect(e.selectedObjects.map(\.definition) == [.harmonicPoint(a: e.id("B"), b: e.id("A"), c: e.id("X"))])
        pick(e, ["m", "l", "j"])
        #expect(e.use(.harmonic))
        #expect(e.selectedObjects.map(\.definition) == [.harmonicLine(a: e.id("m"), b: e.id("l"), c: e.id("j"))])
    }

    @Test(arguments: [["A"], ["s", "C"], ["A", "B", "s"], ["l", "v"]])
    func mismatchedSelection(_ names: [String]) throws {
        let e = try makeEditor(script)
        pick(e, names)
        let before = e.sketch, selected = e.selection
        let tool: Tool = names == ["l", "v"] ? .intersection : .midpoint
        #expect(!e.use(tool))
        #expect(e.tool == tool && e.sketch == before && e.selection == selected)
    }

    @Test func hiddenAndLockedInputs() throws {
        let e = try makeEditor(script)
        e.document.sketch[e.id("s")]?.hidden = true
        e.document.sketch[e.id("s")]?.locked = true
        pick(e, ["s"])
        #expect(!e.use(.midpoint))
        e.showHidden = true
        #expect(e.use(.midpoint))
        #expect(e.selectedObjects.map(\.definition) == [.midpoint(a: e.id("A"), b: e.id("B"))])
    }

    @Test func axisMustBeVisible() throws {
        let e = try makeEditor(script)
        var spec = AxesSpec()
        spec.showXAxis = false
        let axes = e.document.sketch.add(.axes(spec))
        e.document.sketch.ensureAxisLines()
        pick(e, ["C", "x轴"])
        let before = e.sketch, selected = e.selection
        #expect(!e.use(.perpendicular))
        #expect(e.sketch == before && e.selection == selected)
        spec.showXAxis = true
        e.document.sketch[axes]?.definition = .axes(spec)
        #expect(e.use(.perpendicular))
        #expect(e.selectedObjects.map(\.definition) == [.perpendicular(line: e.id("x轴"), point: e.id("C"))])
    }

    @Test func toolAssignmentAndTransforms() throws {
        let e = try makeEditor(script)
        pick(e, ["s"])
        let before = e.sketch, selected = e.selection
        e.tool = .midpoint
        #expect(e.sketch == before && e.selection == selected)
        #expect(!e.use(.rotate))
        #expect(e.tool == .rotate && e.transformSources == selected)
        #expect(!e.use(.freeTransform))
        #expect(e.tool == .freeTransform && e.freeTransform != nil)
        #expect(!e.use(.freeTransform))
        #expect(e.tool == .select && e.freeTransform == nil)
    }
}
