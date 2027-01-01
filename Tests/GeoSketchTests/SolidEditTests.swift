import AppKit
import Testing
import GeoKernel
@testable import GeoSketch

@MainActor
@Suite struct SolidEditing {
    func spec(_ e: EditorModel, _ n: String = "S") -> SolidSpec { if case .solid(let s)? = e.sketch[e.id(n)]?.definition { return s }; fatalError() }
    func drag(_ e: EditorModel, _ a: Vec2, _ b: Vec2, shift: Bool = false) {
        e.mouseDown(at: e.viewport.toScreen(a), clickCount: 1, shift: false, panning: false)
        for k in 1...8 { e.mouseDragged(to: e.viewport.toScreen(Vec2.lerp(a, b, Double(k) / 8))) }
        e.mouseUp(at: e.viewport.toScreen(b))
    }
    func at(_ e: EditorModel, _ n: String) -> Vec2 { e.geometry[e.id(n)]!.asPoint! }

    @Test func vertexDeformsEdgeMoves() throws {
        let e = try makeEditor("S = solid(prism, sides=4)")
        let u = UndoManager(); u.groupsByEvent = false
        e.undoManager = u
        let b = at(e, "B"), a = at(e, "A"), before = e.sketch.objects
        u.beginUndoGrouping(); drag(e, b, b + Vec2(0.6, -0.2)); u.endUndoGrouping()
        #expect(at(e, "B").distance(to: b + Vec2(0.6, -0.2)) < 1e-6 && at(e, "A") == a && spec(e).base != nil)
        #expect(e.status.smartHint == nil)
        u.undo()
        #expect(e.sketch.objects == before)
        e.undoManager = nil
        e.selection = []
        // 拖棱：平移，形状不变
        let s0 = spec(e), m = (at(e, "A") + at(e, "B")) / 2
        drag(e, m, m + Vec2(1, 1))
        #expect(spec(e).origin != s0.origin && spec(e).base == nil && spec(e).height == s0.height)
        // 和别的图形一起选中后拖顶点：平移
        e.document.sketch.add(.freePoint(x: 6, y: 6), name: "Z")
        let s1 = spec(e)
        e.selectAll()
        let q = at(e, "B")
        drag(e, q, q + Vec2(-1, 0))
        #expect(spec(e).base == nil && spec(e).origin != s1.origin)
    }

    @Test func clickOnVertexDoesNotDeform() throws {
        let e = try makeEditor("S = solid(prism, sides=4)")
        let s0 = spec(e), p = e.viewport.toScreen(at(e, "B"))
        e.mouseDown(at: CGPoint(x: p.x + 4, y: p.y), clickCount: 1, shift: false, panning: false)
        e.mouseDragged(to: CGPoint(x: p.x + 5, y: p.y + 1))
        e.mouseUp(at: CGPoint(x: p.x + 5, y: p.y + 1))
        #expect(spec(e) == s0 && e.selection == [e.id("B")] && !e.hint.isEmpty)
        #expect(e.hint.contains("拖棱平移"))
    }

    @Test func templatesCanBeDeformedRightAfterInserting() throws {
        for t in BuiltinTemplates.all where t.objects.contains(where: { $0.kind == .solid }) {
            let e = try makeEditor("")
            e.insertTemplate(t)                                                 // 插入后图形和顶点都选中着
            e.viewSize = CGSize(width: 1000, height: 800)
            guard let solid = e.sketch.objects.first(where: { $0.kind == .solid }), case .solid(let s0) = solid.definition, s0.kind != .sphere else { continue }
            #expect(e.deformableSolid == solid.id && !e.visibleSolidHandles().isEmpty, "\(t.name)")
            let top = SolidBuilder.handles(s0).first { if case .vertex(let i) = $0.handle { return SolidBuilder.vertices3D(s0)[i].z > 0 }; return false }!.at
            e.modifiers = .option
            drag(e, top, top + Vec2(0.71, 0))
            guard case .solid(let s1) = e.sketch[solid.id]!.definition else { Issue.record(); return }
            #expect(abs(s1.shift.x - s0.shift.x - 0.71) < 1e-6 && s1.origin == s0.origin, "\(t.name)")
        }
    }

    @Test func keepShapePreferenceAppliesToInsertions() throws {
        let e = try makeEditor("")
        e.settings.value.solidKeepsShape = true
        e.insertSolid(.cuboid, at: .zero)
        e.insertTemplate(BuiltinTemplates.all.first { $0.objects.contains { $0.kind == .solid } }!)
        let all = e.sketch.objects.compactMap { o -> SolidSpec? in if case .solid(let s) = o.definition { return s }; return nil }
        #expect(all.count == 2 && all.allSatisfy(\.keepShape))
        let again = try ConstructionScript.parse(ConstructionScript.export(e.sketch.objects))
        #expect(again.contains { if case .solid(let s) = $0.definition { return s.keepShape }; return false })
    }

    @Test func contextMenuReshape() throws {
        let e = try makeEditor("S = solid(pyramid, sides=4, base=\"-2,-1 2,-1.4 2.6,1.6 -1,1.2\")")
        func sub(_ m: [MenuEntry], _ t: String) -> [MenuEntry] { if case .submenu(let s)? = m.flattened.first(where: { $0.title.hasPrefix(t) })?.kind { return s }; return [] }
        func fire(_ m: [MenuEntry], _ t: String) { if case .action(let f)? = m.flattened.first(where: { $0.title.hasPrefix(t) })?.kind { f() } else { Issue.record("没有 \(t)：\(m.map(\.title))") } }
        let u = UndoManager(); u.groupsByEvent = false
        e.undoManager = u
        // 在顶点 B 上右键：移动的是 B
        let b = at(e, "B"), before = e.sketch.objects
        u.beginUndoGrouping(); fire(sub(e.contextMenu(at: e.point(b.x, b.y)), "快速变形"), "底面变成平行四边形（移动 B）"); u.endUndoGrouping()
        #expect((at(e, "A") + at(e, "C")).distance(to: at(e, "B") + at(e, "D")) < 1e-9)
        u.undo()
        #expect(e.sketch.objects == before)
        e.undoManager = nil
        e.selection = [e.id("S")]
        fire(sub(e.contextMenu(at: e.point(-9, 7)), "快速变形"), "底面变成正方形")
        fire(sub(e.contextMenu(at: e.point(-9, 7)), "顶点在正上方"), "A")
        #expect(spec(e).shift == spec(e).base![0])
        fire(sub(e.contextMenu(at: e.point(-9, 7)), "快速变形"), "恢复成正多边形底面")
        #expect(spec(e).base == nil && spec(e).shift == SolidBuilder.basePoints(spec(e))[0])
        e.editSolid(e.id("S"), action: "") { $0.radius = 3 }                     // 改半径，PA 仍垂直于底面
        #expect(spec(e).shift.distance(to: SolidBuilder.basePoints(spec(e))[0]) < 1e-9)
        fire(e.contextMenu(at: e.point(-9, 7)), "保形")
        #expect(spec(e).keepShape)
        fire(sub(e.contextMenu(at: e.point(-9, 7)), "快速变形"), "顶点移到底面中心正上方")
        #expect(spec(e).shift.length < 1e-9)
        e.editSolid(e.id("S"), action: "") { $0.sides = 5 }
        #expect(!sub(e.contextMenu(at: e.point(-9, 7)), "快速变形").contains { $0.title.contains("平行四边形") })
    }

    @Test func rejectsConcaveAndStopsAtLastGood() throws {
        let e = try makeEditor("S = solid(prism, sides=4)")
        let b = at(e, "B"), d = at(e, "D")
        drag(e, b, d + Vec2(-3, 0.5))                                           // 一直拖到对面之外
        let s = spec(e)
        #expect(s.base == nil || SolidBuilder.build(s).segments.count == 12)
        #expect(at(e, "B").distance(to: d) > 0.1)
    }

    @Test func shiftKeepsRegularAndPauseDisablesSnap() throws {
        let e = try makeEditor("S = solid(pyramid, sides=4)")
        let b = at(e, "B")
        e.modifiers = .shift
        drag(e, b, b + Vec2(0.5, 0))
        #expect(spec(e).base == nil && spec(e).radius != 2.2)
        // 已保形时 ⇧ 反过来
        e.editSolid(e.id("S"), action: "") { $0.keepShape = true }
        let b2 = at(e, "B")
        drag(e, b2, b2 + Vec2(0.3, -0.2))
        #expect(spec(e).base != nil)
        e.modifiers = []
        e.reshapeSolid(e.id("S"), .original, action: "")
        let p0 = at(e, "P")
        drag(e, p0, p0 + Vec2(0.5, 0.7))
        #expect(spec(e).shift == .zero)                                         // 保形：不变斜
        e.editSolid(e.id("S"), action: "") { $0.keepShape = false }
        e.modifiers = .option
        let p = at(e, "P")
        drag(e, p, p + Vec2(0.07, 0.03))
        #expect(abs(spec(e).shift.x - 0.07) < 1e-6)
        e.modifiers = []
        let q = at(e, "P")
        drag(e, q, Vec2(at(e, "A").x + 0.05, q.y))
        #expect(spec(e).shift.distance(to: SolidBuilder.basePoints(spec(e))[0]) < 1e-9)
    }

    @Test func roundHandlesOnlyWhenSelected() throws {
        let e = try makeEditor("S = solid(frustum)")
        let rim = SolidBuilder.handles(spec(e)).first { $0.handle == .rim(top: true, right: true) }!.at
        #expect(e.visibleSolidHandles().isEmpty)
        e.selection = [e.id("S")]
        #expect(e.visibleSolidHandles().count == 5)
        let s0 = spec(e)
        drag(e, rim, rim + Vec2(0.7, 0))
        #expect(abs(spec(e).topRadius - s0.topRadius - 0.7) < 0.21 && spec(e).radius == s0.radius && spec(e).origin == s0.origin)
        let o1 = at(e, "O_1")
        drag(e, o1, o1 + Vec2(0.3, 1))
        #expect(spec(e).height == s0.height + 1)
        e.selection = []
        let o = at(e, "O")                                                       // 底面圆心：平移
        drag(e, o, o + Vec2(1, 1))
        #expect(spec(e).origin != s0.origin && spec(e).height == s0.height + 1)
        e.edit([e.id("S")], action: "") { $0.locked = true }
        e.selection = [e.id("S")]
        #expect(e.visibleSolidHandles().isEmpty && e.hint.contains("锁定"))
        let s2 = spec(e), o2 = at(e, "O_1")
        drag(e, o2, o2 + Vec2(0, 1))
        #expect(spec(e) == s2)
    }

    @Test func handlesWorkWhenVerticesAreHidden() throws {
        let e = try makeEditor("S = solid(cuboid)")
        e.edit(Set(e.sketch.objects.filter { $0.kind == .point }.map(\.id)), action: "") { $0.hidden = true }
        e.selection = [e.id("S")]
        let h = e.visibleSolidHandles().first { $0.handle == .vertex(6) }!.at, s0 = spec(e)
        drag(e, h, h + Vec2(0, 1))
        #expect(spec(e).height == s0.height + 1)
    }

    @Test func inspectorSettersAndSides() throws {
        let e = try makeEditor("S = solid(prism, sides=4)")
        let b = at(e, "B")
        drag(e, b, b + Vec2(0.6, 0))
        #expect(spec(e).base?.count == 4)
        e.editSolid(e.id("S"), action: "边数") { $0.sides = 5 }
        #expect(spec(e).base == nil && e.sketch.objects.filter { $0.kind == .point }.count == 10)
        #expect(e.solidBaseNames(e.id("S")).prefix(3) == ["A", "B", "C"])
    }

    @Test func toolsAcceptSolidEdges() throws {
        let e = try makeEditor("S = solid(cuboid)")
        let m = Vec2.lerp(at(e, "A"), at(e, "B"), 0.3)
        e.tool = .midpoint
        e.click(m.x, m.y)
        #expect(e.sketch.objects.last!.definition == .midpoint(a: e.id("A"), b: e.id("B")))
        e.tool = .divide
        e.click(m.x, m.y)
        if case .divide(.points)? = e.activeSheet {} else { Issue.record() }
        e.activeSheet = nil
        // 平行：过 C_1 平行于棱 AB
        e.tool = .parallel
        e.click(m.x, m.y); e.click(at(e, "C_1").x, at(e, "C_1").y)
        guard case .line(let l)? = e.geometry[e.sketch.objects.last!.id] else { Issue.record(); return }
        #expect(abs(l.direction.y) < 1e-9 && e.sketch.isWellFormed)
        // 垂线：从 C_1 到棱 AB，空间里的垂线段
        e.tool = .perpendicular
        e.click(m.x, m.y); e.click(at(e, "C_1").x, at(e, "C_1").y)
        guard case .lineThrough(let p, let f, .segment) = e.sketch.objects.last!.definition else { Issue.record("\(e.sketch.objects.last!)"); return }
        let a = e.space[e.id("A")]!.p, b = e.space[e.id("B")]!.p
        #expect(abs((e.space[f]!.p - e.space[p]!.p).dot(b - a)) < 1e-9)
        // 点在棱上：不作，也不留下东西
        let n = e.sketch.objects.count
        e.tool = .perpendicular
        e.click(m.x, m.y); e.click(at(e, "A").x, at(e, "A").y)
        #expect(e.sketch.objects.count <= n + 1 && e.pending.isEmpty && e.status.message!.contains("不止一条"))
    }

    @Test func smartKeysOnEdges() throws {
        let e = try makeEditor("S = solid(cuboid)")
        e.tool = .segment
        e.click(at(e, "C_1").x, at(e, "C_1").y)
        e.modifiers = .control
        let m = (at(e, "A") + at(e, "B")) / 2
        e.mouseMoved(to: e.point(m.x + 0.06, m.y))
        #expect(e.smart?.hint == "AB 的中点")
        e.click(m.x + 0.06, m.y)
        guard case .lineThrough(_, let q, .segment) = e.sketch.objects.last!.definition else { Issue.record(); return }
        #expect(e.sketch[q]!.definition == .midpoint(a: e.id("A"), b: e.id("B")) && e.space[q] != nil)
    }
}
