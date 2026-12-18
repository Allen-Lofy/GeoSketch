import AppKit
import GeoKernel
import Testing
@testable import GeoSketch

@MainActor @Suite struct SpaceEditorTests {
    private func editor() -> SpaceEditorModel {
        let e = SpaceEditorModel(document: SketchDocument())
        e.viewSize = CGSize(width: 1000, height: 800)
        return e
    }

    private func screen(_ e: SpaceEditorModel, _ q: Vec3) -> CGPoint {
        e.view.project(q, in: e.viewSize).point
    }

    private func click(_ e: SpaceEditorModel, _ q: Vec3, shift: Bool = false, command: Bool = false) {
        let p = screen(e, q)
        e.mouseDown(at: p, shift: shift, command: command)
        e.mouseUp(at: p)
    }

    private func drag(_ e: SpaceEditorModel, _ a: Vec3, _ b: Vec3, shift: Bool = false) {
        let start = screen(e, a), end = screen(e, b)
        e.mouseDown(at: start, shift: shift)
        e.mouseDragged(to: CGPoint(x: (start.x + end.x) / 2, y: (start.y + end.y) / 2))
        e.mouseDragged(to: end)
        e.mouseUp(at: end)
    }

    @Test func defaultBoardAndReload() throws {
        let e = editor()
        #expect(e.board.scenes.count == 1)
        #expect(e.currentSceneIndex == 0)
        #expect(e.scene.name == "场景 1")
        #expect(e.scene.axes.showAxes && e.scene.axes.showGrid)
        #expect(e.view.preset == .oblique)
        #expect(e.sketch.formatVersion == 2)
        e.toggleGrid()
        e.setProjection(.perspective(distance: 12))
        e.setPreset(.side)
        let saved = try JSONEncoder().encode(e.sketch)
        let restored = SpaceEditorModel(document: SketchDocument(sketch: try JSONDecoder().decode(Sketch.self, from: saved)))
        #expect(restored.scene == e.scene)
    }

    @Test func cubeConstruction() throws {
        let e = editor()
        e.tool = .solid
        click(e, .zero)
        guard case .solid(let p) = e.activeSheet else { Issue.record("缺少尺寸窗口"); return }
        let id = e.insertSolid(kind: .cuboid, width: 4, depth: 4, height: 4, at: p)
        guard case .solid(let mesh) = e.geometry[id] else { Issue.record("没有生成正方体"); return }
        let v = mesh.vertices
        e.tool = .segment
        click(e, v[0])
        e.mouseMoved(to: screen(e, v[6]))
        #expect(e.preview.contains(.line(p: v[0], d: v[6] - v[0], kind: .segment)))
        click(e, v[6])
        let diagonal = try #require(e.selection.first)
        #expect(e.geometry[diagonal] == .line(p: v[0], d: v[6] - v[0], kind: .segment))
        e.tool = .plane
        for i in [0, 1, 4] { click(e, v[i]) }
        let plane = try #require(e.selection.first)
        guard case .plane(_, let n, _, _) = e.geometry[plane] else { Issue.record("没有生成平面"); return }
        // 斜二测里纵深是 x 方向：过 v0、v1、v4 的是前面那个面，法向沿 x
        #expect(abs(n.x) == 1)
        // 平面和正方体的前面重合：先把正方体藏起来，点到的才是平面
        e.setHidden(id, true)
        e.tool = .perpendicular
        click(e, v[6])
        // 点在平面上靠近 v1 的地方（离开体对角线在屏幕上的位置，免得点到对角线）
        click(e, Vec3(2, 0.5, 1))
        let perpendicular = try #require(e.selection.first)
        #expect(e.geometry[perpendicular] == .line(p: v[6], d: n, kind: .line))
        e.setHidden(id, false)
        e.tool = .section
        for i in [1, 3, 4] { click(e, v[i]) }
        let section = try #require(e.selection.first)
        guard case .polygon(let pts) = e.geometry[section] else { Issue.record("没有生成截面"); return }
        #expect(Set(pts) == [v[1], v[3], v[4]])
        e.editSolid(id) { $0.height = 5 }
        guard case .polygon(let changed) = e.geometry[section] else { Issue.record("截面没有更新"); return }
        #expect(changed.contains { $0.z == 5 })
    }

    @Test func dragPointUndoAndShift() throws {
        let e = editor(), u = UndoManager()
        let id = e.create(.point(x: "1", y: "2", z: "3"), action: "放点")
        let a = Vec3(1, 2, 3), b = Vec3(2, -1, 3), c = Vec3(1, 2, 5)
        e.undoManager = u
        drag(e, a, b)
        let result = try #require(e.geometry[id]?.asPoint)
        #expect(result.distance(to: b) < 1e-8)
        u.undo()
        #expect(e.geometry[id] == .point(a))
        #expect(!u.canUndo)
        drag(e, a, c, shift: true)
        let raised = try #require(e.geometry[id]?.asPoint)
        #expect(raised.x == a.x && raised.y == a.y)
        #expect(abs(raised.z - c.z) < 1e-8)
        u.undo()
        #expect(e.geometry[id] == .point(a))
        #expect(!u.canUndo)
        u.redo()
        #expect(e.geometry[id] == .point(raised))
    }

    @Test func cameraAndUndo() throws {
        let e = editor(), u = UndoManager()
        e.undoManager = u
        let original = e.view
        e.mouseDown(at: CGPoint(x: 40, y: 45))
        e.mouseDragged(to: CGPoint(x: 90, y: 65))
        e.mouseUp(at: CGPoint(x: 90, y: 65))
        #expect(e.view.preset == nil)
        #expect(e.view.yaw != original.yaw && e.view.pitch != original.pitch)
        #expect(e.status.message == "已切换到自由视角")
        e.rotate(dx: 0, dy: 1000)
        #expect(e.view.pitch == 89)
        e.rotate(dx: 0, dy: -1000)
        #expect(e.view.pitch == -89)
        e.resetView()
        e.pan(byScreen: CGSize(width: 42, height: -20))
        let p = screen(e, .zero)
        // 新场景的原点在画布中间偏下 1.5 个单位
        #expect(p == CGPoint(x: 542, y: 380 - 1.5 * 50))
        e.zoom(by: 2, around: p)
        #expect(screen(e, .zero).distance(to: p) < 1e-8)
        #expect(!u.canUndo)
        e.tool = .point
        click(e, .zero)
        e.rotate(dx: 30, dy: 10)
        let v = e.view
        u.undo()
        #expect(e.scene.objects.isEmpty)
        #expect(e.view == v)
    }

    @Test func scenesAndHistory() {
        let e = editor()
        e.tool = .point
        click(e, .zero)
        let first = e.scene
        e.addScene()
        #expect(e.currentSceneIndex == 1 && e.scene.objects.isEmpty)
        e.renameScene(1, to: "补形")
        e.duplicateScene(0)
        #expect(e.scene.id != first.id && e.scene.objects.count == 1)
        e.deleteSelection()
        e.selectScene(2)
        #expect(e.scene.name == "补形")
        let u = UndoManager()
        e.undoManager = u
        e.deleteScene(0)
        #expect(e.currentSceneIndex == 1 && e.scene.name == "补形")
        u.undo()
        #expect(e.board.scenes.first == first)
        #expect(e.currentSceneIndex == 2)
        e.deleteScene(1)
        e.deleteScene(1)
        e.deleteScene(0)
        #expect(e.board.scenes == [first])
    }

    @Test func priorityAndHiddenSegments() throws {
        let e = editor()
        let solid = e.insertSolid(kind: .cuboid, width: 4, depth: 4, height: 4, at: .zero)
        let a = e.create(.point(x: "0", y: "-1", z: "1"), action: "点")
        let b = e.create(.point(x: "0", y: "1", z: "1"), action: "点")
        let c = e.create(.point(x: "0", y: "0", z: "3"), action: "点")
        let line = e.create(.segment(a: a, b: b), action: "线")
        let face = e.create(.plane3(a: a, b: b, c: c), action: "面")
        #expect(e.hitTest(screen(e, Vec3(0, -1, 1))) == a)
        let middle = screen(e, Vec3(0, 0, 1))
        #expect(e.plan.lines.first { $0.id == line }?.segments.first?.visible == false)
        #expect(e.hitTest(middle) == line)
        #expect(e.hitTest(CGPoint(x: middle.x, y: middle.y + 6)) == line)
        #expect(e.hitTest(CGPoint(x: middle.x, y: middle.y + 7)) == face)
        e.setHidden(face, true)
        #expect(e.hitTest(screen(e, Vec3(0, 0, 2))) == solid)
        click(e, Vec3(0, -1, 1))
        click(e, Vec3(0, 1, 1), command: true)
        #expect(e.selection == [a, b])
        click(e, Vec3(0, -1, 1), shift: true)
        #expect(e.selection == [b])
        click(e, Vec3(0, -7, 0))
        #expect(e.selection.isEmpty)
    }

    @Test func dependenciesAndPaste() throws {
        let e = editor()
        #expect(e.paste("""
        k = slider(2, 1, 5, 1)
        A = point3("k+1", 0, 0)
        B = point3("x(A)+1", 0, 0)
        s = segment3(A,B)
        t = text3(80,60,"{{dist(A,B)}}")
        """))
        let original = e.scene.objects
        let a = original[1].id, b = original[2].id
        #expect(e.rename(a, to: "P"))
        #expect(e.geometry[b] == .point(Vec3(4, 0, 0)))
        #expect(e.object(original[4].id)?.label.text == "{{dist(P,B)}}")
        e.selection = [original[3].id, original[4].id]
        let script = e.copySelection()
        #expect(e.paste(script))
        #expect(e.scene.objects.count == 10)
        let copy = e.selectedObjects
        #expect(copy.count == 5)
        #expect(Set(e.scene.objects.map(\.name)).count == 10)
        #expect(copy[3].definition.dependencies == [copy[1].id, copy[2].id])
        e.edit([copy[0].id], action: "修改滑块") {
            $0.definition = .slider(value: 4, min: 1, max: 5, step: 1, x: 0, y: 0)
        }
        #expect(e.geometry[copy[2].id] == .point(Vec3(6, 0, 0)))
        #expect(e.geometry[b] == .point(Vec3(4, 0, 0)))
        let updatedCopy = e.selectedObjects
        e.selection = [original[0].id]
        let u = UndoManager()
        e.undoManager = u
        e.deleteSelection()
        #expect(e.scene.objects == updatedCopy)
        u.undo()
        #expect(e.scene.objects.count == 10)
    }

    @Test func pointAttachments() throws {
        let e = editor()
        e.setProjection(.perspective(distance: 20))
        let id = e.insertSolid(kind: .cuboid, width: 4, depth: 4, height: 4, at: .zero)
        e.tool = .point
        let a = Vec3(2, 0, 4), b = Vec3(2, 1, 4)
        click(e, a)
        let edge = try #require(e.selection.first)
        guard case .pointOnSolid(let parent, .edge) = e.object(edge)?.definition else {
            Issue.record("未吸附到棱"); return
        }
        #expect(parent == id)
        e.tool = .select
        drag(e, a, b)
        let moved = try #require(e.geometry[edge]?.asPoint)
        #expect(moved.distance(to: b) < 1e-8)
        e.tool = .point
        let c = Vec3(0, 2, 2), d = Vec3(-0.5, 2, 1)
        click(e, c)
        let face = try #require(e.selection.first)
        guard case .pointOnSolid(_, .face) = e.object(face)?.definition else {
            Issue.record("未吸附到面"); return
        }
        e.tool = .select
        drag(e, c, d)
        let movedFace = try #require(e.geometry[face]?.asPoint)
        #expect(movedFace.distance(to: d) < 1e-8)
    }

    @Test func polygonUndoStepAndExtrude() throws {
        let e = editor()
        e.setPreset(.top)
        e.tool = .polygon
        let a = Vec3.zero, b = Vec3(3, 0, 0), c = Vec3(0, 3, 0)
        click(e, a)
        click(e, b)
        e.mouseDown(at: .zero, right: true)
        e.mouseUp(at: .zero)
        #expect(e.pending.count == 1 && e.scene.objects.count == 1)
        e.cancelSession()
        #expect(e.scene.objects.isEmpty)
        for q in [a, b, c, a] { click(e, q) }
        let base = try #require(e.selection.first)
        #expect(e.scene.objects.count == 4)
        e.tool = .extrude
        click(e, Vec3(1, 1, 0))
        guard case .extrude(let id) = e.activeSheet else { Issue.record("缺少高度窗口"); return }
        #expect(id == base)
        e.extrude(id, height: 2)
        let solid = try #require(e.selection.first)
        guard case .solid(let mesh) = e.geometry[solid] else { Issue.record("拉伸失败"); return }
        #expect(abs(mesh.volume - 9) < 1e-8)
    }

    @Test func measurementTextAndEdits() throws {
        let e = editor()
        e.tool = .segment
        click(e, .zero)
        click(e, Vec3(4, 0, 0))
        let b = e.scene.objects[1].id
        e.tool = .measure
        click(e, .zero)
        click(e, Vec3(4, 0, 0))
        guard case .measurement(let results, let location) = e.activeSheet,
              let distance = results.first else { Issue.record("缺少测量结果"); return }
        #expect(abs(distance.value - 4) < 1e-9)
        e.addMeasurementText(distance, at: location)
        #expect(e.setPointCoordinates(b, x: "2+3", y: "0", z: "0"))
        #expect(DynamicText.substitute(distance.text, context: e.evalContext) == "5")
        e.tool = .text
        click(e, .zero)
        let request = try #require(e.editRequest)
        e.commitLabelEdit(request, text: "三维", fontSize: 18)
        let text = try #require(e.selectedObjects.first)
        #expect(text.label.text == "三维")
        let u = UndoManager()
        e.undoManager = u
        e.styleBinding(\.lineWidth, fallback: 1, action: "线宽").wrappedValue = 3
        #expect(e.object(text.id)?.style.lineWidth == 3)
        u.undo()
        #expect(e.object(text.id)?.style == text.style)
    }

    // MARK: 吸附

    private func offset(_ p: CGPoint, _ dx: Double, _ dy: Double) -> CGPoint { CGPoint(x: p.x + dx, y: p.y + dy) }
    private func click(_ e: SpaceEditorModel, at p: CGPoint) { e.mouseDown(at: p); e.mouseUp(at: p) }

    /// 刚作出的点的位置
    private func made(_ e: SpaceEditorModel) -> Vec3? { e.selection.first.flatMap { e.geometry[$0]?.asPoint } }

    @Test func snapsToGridAxesAndPausesWithKey() throws {
        let e = editor()
        e.tool = .point
        click(e, at: offset(screen(e, Vec3(2, 3, 0)), 3, -2))
        #expect(made(e) == Vec3(2, 3, 0))
        // z 轴上：不落到轴后面的 xOy 平面上
        e.mouseMoved(to: offset(screen(e, Vec3(0, 0, 2)), 3, 4))
        #expect(e.status.smartHint == "在 z 轴上")
        click(e, at: offset(screen(e, Vec3(0, 0, 2)), 3, 4))
        #expect(made(e) == Vec3(0, 0, 2))
        // 暂停键
        e.modifiers = e.prefs.spacePauseKey.flag
        click(e, at: offset(screen(e, Vec3(1, -2, 0)), 3, -2))
        let free = try #require(made(e))
        #expect(free.distance(to: Vec3(1, -2, 0)) > 0.01 && abs(free.z) < 1e-9)
    }

    @Test func snapsToMidpointsCentersAndCrossings() throws {
        let e = editor()
        e.insertSolid(kind: .cuboid, width: 4, depth: 4, height: 4, at: .zero)
        func place(_ q: Vec3) throws -> Vec3 {
            e.tool = .point
            click(e, at: offset(screen(e, q), 3, 2))
            return try #require(made(e))
        }
        #expect(try place(Vec3(2, 0, 4)).distance(to: Vec3(2, 0, 4)) < 1e-9)         // 棱的中点
        #expect(try place(Vec3(2, 2, 4.0 / 3)).distance(to: Vec3(2, 2, 4.0 / 3)) < 1e-9)   // 三等分点
        #expect(try place(Vec3(0, 0, 4)).distance(to: Vec3(0, 0, 4)) < 1e-9)         // 顶面的中心

        let f = editor()
        let p = [Vec3(0, 0, 0), Vec3(3, 3, 0), Vec3(3, 0, 0), Vec3(0, 3, 0)].map {
            f.create(.point(x: "\($0.x)", y: "\($0.y)", z: "0"), action: "点")
        }
        f.create(.segment(a: p[0], b: p[1]), action: "线")
        f.create(.segment(a: p[2], b: p[3]), action: "线")
        f.tool = .point
        click(f, at: offset(screen(f, Vec3(1.5, 1.5, 0)), 2, 1))
        let cross = try #require(f.selectedObjects.first)
        guard case .intersectLines = cross.definition else { Issue.record("没有取到交点"); return }
        #expect(f.geometry[cross.id] == .point(Vec3(1.5, 1.5, 0)))
    }

    @Test func draggingSnapsSolidCornersAndHeights() throws {
        let e = editor()
        // 3×3 的底面：中心在整格上时顶点在半格上；拖动时让顶点对上原点
        let box = e.insertSolid(kind: .cuboid, width: 3, depth: 3, height: 2, at: Vec3(4, 4, 0))
        let top = screen(e, Vec3(4, 4, 2)), d = screen(e, Vec3(1.5, 1.5, 0)).vec - screen(e, Vec3(4, 4, 0)).vec
        e.mouseDown(at: top)
        e.mouseDragged(to: CGPoint(x: top.x + d.x + 3, y: top.y + d.y + 1))
        e.mouseUp(at: CGPoint(x: top.x + d.x + 3, y: top.y + d.y + 1))
        guard case .solid(let m) = e.geometry[box] else { Issue.record("没有立体"); return }
        #expect(m.vertices.contains { $0.length < 1e-9 })
        // ⇧ 竖直拖动：吸到整格高度
        let a = e.create(.point(x: "-2", y: "-2", z: "0"), action: "点")
        let s = screen(e, Vec3(-2, -2, 0))
        e.mouseDown(at: s, shift: true)
        e.mouseDragged(to: CGPoint(x: s.x + 1, y: s.y + 104))
        #expect(!e.preview.isEmpty)
        e.mouseUp(at: CGPoint(x: s.x + 1, y: s.y + 104))
        #expect(e.geometry[a] == .point(Vec3(-2, -2, 2)))
        #expect(e.preview.isEmpty && e.status.smartHint == nil)
    }

    @Test func axesShowPositiveHalvesAndFollowTheFigure() throws {
        let e = editor()
        #expect(e.plan.axes.min == .zero && e.plan.axes.max == Vec3(3, 3, 3))
        e.insertSolid(kind: .cuboid, width: 4, depth: 4, height: 4, at: Vec3(2, 2, 0))
        #expect(e.plan.axes.max == Vec3(5, 5, 5))
        // 正方体的三条棱在坐标轴上：那一段不重复画轴
        let axisLength = e.plan.lines.filter { $0.source == .axis(1) }.flatMap(\.segments).reduce(0.0) { $0 + Double($1.a.distance(to: $1.b)) }
        #expect(abs(axisLength - 50) < 1e-6)
        // O 不压在任何线上
        var r = SpaceRenderer(scene: e.scene, geometry: e.geometry, plan: e.plan, size: e.viewSize)
        let o = try #require(r.labelOrigins()[SpaceRenderer.originLabel])
        let box = LabelLayout.Box(x: o.x + 1, y: o.y + 1, w: 8, h: 8)
        for l in e.plan.lines { for s in l.segments { #expect(box.length(of: s.a.vec, s.b.vec) < 0.5) } }
        // 原点上已经有带名字的点：不再写 O
        e.create(.point(x: "0", y: "0", z: "0"), action: "点")
        r = SpaceRenderer(scene: e.scene, geometry: e.geometry, plan: e.plan, size: e.viewSize)
        #expect(r.labelOrigins()[SpaceRenderer.originLabel] == nil)
    }

    // MARK: 放进二维画板

    @Test func sceneGoesIntoTheFlatBoardAndBack() throws {
        let e = editor()
        e.insertSolid(kind: .cuboid, width: 4, depth: 4, height: 4, at: .zero)
        let t = e.create(.text(x: 500, y: 400), action: "文本", label: LabelSpec(text: "a", offset: .zero))
        e.selection = []
        let pb = NSPasteboard(name: .init("geosketch.test.space"))
        defer { pb.releaseGlobally() }
        #expect(SpaceFigure.copy(e, to: pb))
        let flat = EditorModel(document: SketchDocument(sketch: Sketch()))
        flat.viewSize = CGSize(width: 1000, height: 800)
        #expect(Clipboard.paste(flat, from: pb))
        let id = try #require(flat.selection.first)
        guard case .image(let spec)? = flat.sketch[id]?.definition else { Issue.record("没有粘成三维场景"); return }
        #expect(spec.space != nil && flat.sketch.describe(flat.sketch[id]!) == "三维场景")
        // 大小和三维画板里一样：图的范围就是图形在屏幕上的范围
        let stored = try #require(spec.space)
        let b = try #require(SpaceFigure.box(stored))
        #expect(abs(spec.width - b.width) < 1e-9 && abs(spec.height - b.height) < 1e-9)
        // 画出来的棱角落在图的范围里，角上对得上
        let rect = CGRect(x: 100, y: 50, width: 400, height: 400 * spec.height / spec.width)
        let (r, shift) = try #require(SpaceFigure.renderer(spec, in: rect))
        let xs = r.plan.lines.flatMap(\.segments).flatMap { [$0.a.x + shift.x, $0.b.x + shift.x] }
        #expect(abs(xs.min()! - 100) < 0.01 && abs(xs.max()! - 500) < 0.01)
        // 换视角：中心不动，比例不变
        flat.updateSpaceFigure(id, "视角") { $0.view.apply(.front) }
        guard case .image(let front)? = flat.sketch[id]?.definition else { return }
        #expect(front.center == spec.center && front.space?.view.preset == .front)
        #expect(abs(front.width - SpaceFigure.box(front.space!)!.width) < 1e-9)
        // 保存、读回；TikZ 里有线
        let data = try JSONEncoder().encode(flat.sketch)
        #expect(try JSONDecoder().decode(Sketch.self, from: data)[id]?.definition == .image(front))
        // 粘回三维画板：新场景，文本回到原来的位置
        let text = try #require(pb.string(forType: Clipboard.objectsType))
        #expect(e.paste(text))
        #expect(e.board.scenes.count == 2 && e.scene.name == "场景 2")
        guard case .text(let x, let y)? = e.scene.objects.first(where: { $0.id == t })?.definition else { Issue.record("没有文本"); return }
        #expect(abs(x - 500) < 1e-6 && abs(y - 400) < 1e-6)
    }

    // MARK: 空间的角

    @Test func angleToolMarksEdgesAndFaces() throws {
        let e = editor()
        e.insertSolid(kind: .cuboid, width: 4, depth: 4, height: 4, at: Vec3(2, 2, 0))
        e.tool = .angle
        // 前面（x = 4）和上面：二面角 90°，两个面用隐藏的平面表示
        click(e, Vec3(4, 3, 1))
        click(e, Vec3(1.5, 2, 4))
        let a = try #require(e.selectedObjects.first)
        guard case .angle(let k)? = e.geometry[a.id] else { Issue.record("没有作出角"); return }
        #expect(k.kind == .planes && k.value == 90)
        #expect(DynamicText.substitute(a.label.text ?? "", context: e.evalContext) == "90°")
        #expect(e.scene.objects.filter(\.hidden).count >= 2)
        // 平行的两条棱：不留下东西
        let count = e.scene.objects.count
        click(e, Vec3(4, 1, 0))
        click(e, Vec3(4, 1, 4))
        #expect(e.scene.objects.count == count && e.pending.isEmpty)
        // 根式
        #expect(SpaceAngle.surd(1 / 3.0.squareRoot()) == "√3/3" && SpaceAngle.surd(-0.5) == "−1/2")
        #expect(SpaceAngle.surd(8.0.squareRoot()) == "2√2" && SpaceAngle.surd(0.123456) == nil)
    }
}
