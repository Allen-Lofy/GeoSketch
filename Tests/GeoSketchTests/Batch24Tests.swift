import AppKit
import SwiftUI
import Testing
@testable import GeoSketch
@testable import GeoKernel

@MainActor @Suite struct Batch24Tests {
    private let base = "A=(0,0)\nB=(5,0)\nC=(4,3)\nD=(0,4)\np=polygon(A,B,C,D)"
    private let triangle = "A=(0,0)\nB=(5,0)\nC=(2,3)\np=polygon(A,B,C)"

    @Test func allShapesAfterDragging() throws {
        var seed: UInt64 = 241
        func jitter() -> Double {
            seed = seed &* 6364136223846793005 &+ 1
            return Double(seed >> 32) / Double(UInt32.max) - 0.5
        }
        for script in [base, triangle, "A=(0,0)\nB=(5,0)\nC=(6,-3)\nD=(2,-5)\nE=(-2,-2)\np=polygon(A,B,C,D,E)"] {
            let e = try makeEditor(script), id = e.id("p")
            let poly = try #require(PolygonEdit(e.sketch, id))
            for variant in poly.variants where variant.shape != .free {
                let shape = variant.shape, i = variant.corner
                let s = try poly.reshape(e.sketch, to: shape, corner: i)
                let shaped = try #require(PolygonEdit(s,id))
                #expect(shaped.points.prefix(2) == poly.points.prefix(2))
                #expect(shaped.sign == poly.sign)
                let released = try shaped.reshape(s, to: .free)
                #expect(PolygonEdit(released,id)?.points == shaped.points)
                #expect(released.objects.count == e.sketch.objects.count)
                for _ in 0..<200 {
                    var t = s
                    for x in poly.ids {
                        switch s[x]?.definition {
                        case .freePoint(let x0,let y0): t[x]?.definition = .freePoint(x: x0+jitter(), y: y0+jitter())
                        case .pointOnLine(let l,let v): t[x]?.definition = .pointOnLine(line: l, t: v+jitter())
                        case .pointOnCircle(let c,let a): t[x]?.definition = .pointOnCircle(circle: c, angle: a+jitter()*0.3)
                        default: break
                        }
                    }
                    let q = try #require(PolygonEdit(t,id)), p = q.points
                    func near(_ a: Double,_ b: Double) -> Bool { abs(a-b) < 1e-6 }
                    let n = q.count
                    switch shape {
                    case .right, .isosceles, .rightIsosceles:
                        if shape != .isosceles { #expect(near(q.value(~i),90)) }
                        if shape != .right { #expect(near(q.value(i), q.value((i+2)%3))) }
                    case .regular,.square,.equilateral:
                        #expect(p.indices.allSatisfy { near(q.value($0),q.value(0)) && near(q.value(~$0),180-360/Double(n)) })
                    case .rectangle,.rhombus,.parallelogram:
                        #expect((p[0]+p[2]-p[1]-p[3]).length < 1e-6)
                        if shape == .rectangle { #expect(near(q.value(~1),90)) }
                        if shape == .rhombus { #expect(near(q.value(1),q.value(0))) }
                    case .trapezoid,.rightTrapezoid,.isoscelesTrapezoid:
                        #expect(near((p[1]-p[2]).cross(p[0]-p[3]),0))
                        if shape == .rightTrapezoid { #expect(near(q.value(~1),90)) }
                        if shape == .isoscelesTrapezoid { #expect(near(q.value(2),q.value(0))) }
                    default: break
                    }
                }
            }
        }
    }

    @Test func onceLockRoundTripAndUndo() throws {
        let e = try makeEditor(base + "\nM=midpoint(A,B)"), id = e.id("p")
        let undo = UndoManager()
        undo.groupsByEvent = false
        e.undoManager = undo
        let before = e.sketch
        e.selection = [id]
        let poly = try #require(PolygonEdit(before,id))
        undo.beginUndoGrouping()
        e.beginPolygonEdit(poly,0)
        e.polygonInput?.value = "3/2"
        e.commitPolygonEdit()
        undo.endUndoGrouping()
        let q = try #require(PolygonEdit(e.sketch,id))
        #expect(q.value(0) == 1.5)
        #expect(q.info.marked == [0])
        #expect(q.text(0) == "3/2")
        #expect(e.sketch.objects.count == before.objects.count)
        #expect(e.geometry[e.id("M")]?.asPoint == Vec2(0.75,0))
        undo.undo()
        #expect(e.sketch == before)
        let fixed = try poly.change(before, key: 0, expression: "6", moving: 1, locked: true)
        let p = try #require(PolygonEdit(fixed,id))
        let two = try p.change(fixed, key: ~0, expression: "75", moving: 1, locked: true)
        let q2 = try #require(PolygonEdit(two,id))
        #expect(abs(q2.value(~0)-75)<1e-6)
        #expect(abs(q2.value(0)-6)<1e-6)
        let released = try q2.unlock(two, key: 0)
        let q3 = try #require(PolygonEdit(released,id))
        #expect(abs(q3.value(~0)-75)<1e-6)
        #expect(q3.info.locks.count == 1)
        #expect(try JSONDecoder().decode(Sketch.self, from: JSONEncoder().encode(two)) == two)
        let script = ConstructionScript.export(two.objects)
        let copy = try makeEditor(script)
        #expect(copy.sketch[copy.id("p")]?.polygonInfo == q2.info)
        if let dir = ProcessInfo.processInfo.environment["POLYGON_COMPAT"] {
            try JSONEncoder().encode(two).write(to: URL(fileURLWithPath: dir + "/locks.geosketch"))
            let rect = try poly.reshape(before, to: .rectangle)
            try JSONEncoder().encode(rect).write(to: URL(fileURLWithPath: dir + "/rect.geosketch"))
        }
    }

    @Test func concaveAndScript() throws {
        for order in ["A,B,C,D,E", "E,D,C,B,A"] {
            let e = try makeEditor("A=(0,0)\nB=(5,0)\nC=(3,2)\nD=(5,4)\nE=(0,4)\np=polygon(" + order + ") [showAngles=true,showLengths=true]")
            let id = e.id("p"), p = try #require(PolygonEdit(e.sketch,id))
            #expect(p.value(~2) == 270)
            #expect(p.annotations(scale: 50, font: 14).count == 10)
            let next = try p.change(e.sketch, key: ~2, expression: "240", moving: 3, locked: false)
            let updated = try #require(PolygonEdit(next,id))
            #expect(abs(updated.value(~2)-240)<1e-6)
            #expect(next.objects.count == e.sketch.objects.count)
        }
    }

    @Test func linkedDimensionsAndRefusal() throws {
        let e = try makeEditor(base), id = e.id("p")
        let p = try #require(PolygonEdit(e.sketch,id))
        let rect = try p.reshape(e.sketch, to: .rectangle)
        let q = try #require(PolygonEdit(rect,id))
        let changed = try q.change(rect, key: 0, expression: "7", moving: 1, locked: false)
        let r = try #require(PolygonEdit(changed,id))
        #expect(abs(r.value(2)-7)<1e-6)
        let fixed = try r.change(changed, key: 1, expression: "4", moving: 2, locked: true)
        let f = try #require(PolygonEdit(fixed,id))
        #expect(abs(f.value(3)-4)<1e-6)
        let unfixed = try f.unlock(fixed,key: 1)
        if case .pointOnLine = unfixed[e.id("C")]?.definition {} else { Issue.record("没有恢复垂线轨道") }
        #expect(throws: FixedValue.Failure.self) { try f.reshape(fixed,to: .square) }
        let other = try makeEditor("A=(0,0)\nB=(5,0)\nU=(1,3)\nV=(3,4)\nC=midpoint(U,V)\np=polygon(A,B,C)")
        let t = try #require(PolygonEdit(other.sketch,other.id("p")))
        #expect(t.reason(.equilateral,in: other.sketch) != nil)
        #expect(throws: FixedValue.Failure.self) { try t.reshape(other.sketch,to: .equilateral) }
    }

    @Test func conflictsAndSingleMarks() throws {
        let e = try makeEditor(base)
        let id = e.id("p"), first = try #require(PolygonEdit(e.sketch,id))
        let one = try first.change(e.sketch, key: 0, expression: "5", moving: 1, locked: true)
        let fixed = try #require(PolygonEdit(one,id))
        do {
            _ = try fixed.change(one, key: 1, expression: "50", moving: 1, locked: true)
            Issue.record("不相交的圆不应得到新端点")
        } catch { #expect(String(describing: error).contains("AB")) }
        #expect(fixed.value(0) == 5)
        let changed = try first.change(e.sketch, key: ~0, expression: "75", moving: 1, locked: false)
        let edited = try #require(PolygonEdit(changed,id))
        #expect(abs(edited.value(0) - 5) < 1e-8)
        #expect(abs(edited.value(~0) - 75) < 1e-8)
        #expect(edited.annotations(scale: 50, font: 14).map(\.key) == [~0])
        let roundTrip = try makeEditor(ConstructionScript.export(changed.objects))
        #expect(roundTrip.sketch[roundTrip.id("p")]?.polygonInfo == edited.info)
        e.showPolygonValues(id, angles: true, visible: true)
        #expect(e.sketch[id]?.polygonInfo?.showAngles == true)
        e.showPolygonValues(id, angles: true, visible: false)
        #expect(e.sketch[id]?.polygonInfo?.showAngles == false)
    }

    @Test func marqueeMenuAndDoubleClick() async throws {
        let e = try makeEditor("A=(-2,-2)\nC=(2,2)\nD=(-2,2)\nB=(2,-2)\ns=segment(A,B)")
        e.marqueeSelect(-3,-3,3,3)
        let make = try #require(e.constructionItems(at: .zero).first { $0.title.hasPrefix("作多边形") })
        if case .action(let f) = make.kind { f() }
        let obj = try #require(e.sketch.objects.first { $0.kind == .polygon })
        let poly = try #require(PolygonEdit(e.sketch,obj.id))
        #expect(poly.names == ["A","B","C","D"])
        #expect(e.sketch.objects.filter { $0.kind == .line }.count == 4)
        e.showPolygonValues(obj.id, angles: false, visible: true)
        let o = try #require(e.sketch[obj.id])
        let r = try #require(SketchRenderer.polygonLabels(o, sketch: e.sketch, geometry: e.geometry, viewport: e.viewport).first?.rect)
        let at = CGPoint(x: r.midX,y: r.midY)
        for n in 1...2 {
            e.mouseDown(at: at, clickCount: n, shift: false, panning: false)
            e.mouseUp(at: at)
        }
        #expect(e.polygonInput?.key == 0)
        if let dir = ProcessInfo.processInfo.environment["GEOSKETCH_SHOTS"] {
            let view = PropertiesView(editor: e).frame(width: 300, height: 910)
                .background(Color(nsColor: .windowBackgroundColor))
            let host = NSHostingView(rootView: view)
            let window = NSWindow(contentRect: NSRect(x: -3000, y: -3000, width: 300, height: 910),
                                  styleMask: [.borderless], backing: .buffered, defer: false)
            window.contentView = host
            window.orderFrontRegardless()
            defer { window.orderOut(nil) }
            try await Task.sleep(for: .milliseconds(350))
            let rep = try #require(host.bitmapImageRepForCachingDisplay(in: host.bounds))
            host.cacheDisplay(in: host.bounds, to: rep)
            try rep.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: dir + "/mac24.png"))
        }
        let menu = e.polygonActions(obj.id)
        for name in ["连对角线","内切圆","外接圆","拆成线段"] {
            let item = try #require(menu.first { $0.title == name })
            if case .action(let f) = item.kind { f() }
        }
        #expect(e.sketch[obj.id] == nil)
        #expect(e.sketch.objects.filter { $0.kind == .line && !$0.hidden }.count == 6)
        #expect(e.sketch.objects.filter { e.geometry[$0.id]?.asCircle != nil }.count == 2)
    }
}
