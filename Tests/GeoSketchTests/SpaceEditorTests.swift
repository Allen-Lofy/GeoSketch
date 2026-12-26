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

    @Test func limitLowerView() {
        let e = editor()
        e.settings = SettingsStore(defaults: scratchDefaults())
        e.settings.value.limitLowerView = true
        e.rotate(dx: 0, dy: -1000)
        #expect(e.view.pitch == 0)
        e.rotate(dx: 0, dy: 1000)
        #expect(e.view.pitch == 89)
        e.settings.value.limitLowerView = false
        e.rotate(dx: 0, dy: -1000)
        #expect(e.view.pitch == -89)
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
        // 新场景的原点在画布中间偏下 1 个单位
        #expect(p == CGPoint(x: 542, y: 380 - SpaceEditorModel.baseScale))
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
        e.modifiers = e.prefs.pauseKey.flag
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
        e.mouseDragged(to: CGPoint(x: s.x + 1, y: s.y + 2 * SpaceEditorModel.baseScale + 4))
        #expect(!e.preview.isEmpty)
        e.mouseUp(at: CGPoint(x: s.x + 1, y: s.y + 2 * SpaceEditorModel.baseScale + 4))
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
        #expect(abs(axisLength - SpaceEditorModel.baseScale) < 1e-6)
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

    /// 不经过剪贴板直接放进去：画面中央、选中、放得下，重名自动改
    @Test func putsSceneOnABoard() throws {
        let e = editor()
        // 只有坐标轴也能放；坐标轴也藏起来才算空的
        guard case .image(let bare)? = SpaceFigure.flatSketch(e)?.objects.first?.definition else { Issue.record("只有坐标轴时放不进去"); return }
        #expect(bare.width > 1 && bare.height > 1)
        e.toggleAxes()
        #expect(SpaceFigure.flatSketch(e) == nil)
        e.toggleAxes()
        e.insertSolid(kind: .cuboid, width: 4, depth: 4, height: 4, at: .zero)
        let flat = EditorModel(document: SketchDocument(sketch: Sketch()))
        flat.viewSize = CGSize(width: 1000, height: 800)
        flat.document.sketch.view.center = Vec2(3, 2)
        for _ in 0..<2 { #expect(SpaceFigure.put(e, into: flat)) }
        let o = try #require(flat.selection.first.flatMap { flat.sketch[$0] })
        guard case .image(let spec) = o.definition else { Issue.record(); return }
        #expect(spec.space != nil && (spec.center - Vec2(3, 2)).length < 1e-9)
        #expect(flat.selection.count == 1 && Set(flat.sketch.objects.map(\.name)).count == 2)
        // 三维里放大到画面外，放过来也看得全
        e.updateScene { $0.view.scale *= 40 }
        let s = try #require(SpaceFigure.flatSketch(e))
        guard case .image(let big)? = s.objects.first?.definition else { Issue.record(); return }
        #expect(s.objects.count == 1 && s.space == nil && big.width * 50 < e.viewSize.width && big.height * 50 < e.viewSize.height)
    }

    /// ⌘C 只拷所选的：Word 里是图，二维画板里是三维图，粘回三维画板是加进当前场景的对象；PDF、TikZ 也一样
    @Test func copiesOnlySelection() throws {
        let e = editor()
        #expect(e.paste("A = point3(0,0,0)\nB = point3(6,0,0)\ns = segment3(A,B)\nC = point3(0,0,3)\nD = point3(0,2,3)\nt = segment3(C,D)"))
        let pb = NSPasteboard(name: .init("geosketch.test.space.part")); defer { pb.releaseGlobally() }
        func pick(_ n: [String]) { e.selection = Set(e.scene.objects.filter { n.contains($0.name) }.map(\.id)) }
        func fragment() throws -> Clipboard.Fragment { try #require(pb.string(forType: Clipboard.objectsType).flatMap(Clipboard.Fragment.init(text:))) }
        pick(["t"])
        #expect(SpaceFigure.copy(e, to: pb) && e.status.message!.contains("所选的 1 个") && pb.data(forType: .png) != nil && pb.string(forType: .string) == nil)
        let f = try fragment()
        guard case .image(let spec)? = f.objects.first?.definition, let s = spec.space else { Issue.record(); return }
        #expect(s.objects.filter { !$0.hidden }.map(\.name) == ["t"] && !s.axes.showAxes && s.id != e.scene.id && spec.follow == nil)
        #expect(e.scene.axes.showAxes && e.scene.objects.allSatisfy { !$0.hidden })          // 场景本身不动
        // 图里带的数据也能粘回来
        #expect(try #require(Clipboard.Fragment(png: pb.data(forType: .png)!)).script == f.script)
        #expect(e.paste(f.text!) && e.board.scenes.count == 1 && e.scene.objects.count == 9 && e.selection.count == 3)
        let flat = EditorModel(document: SketchDocument(sketch: Sketch())); flat.viewSize = CGSize(width: 1000, height: 800)
        #expect(Clipboard.paste(flat, from: pb) && flat.sketch.objects.count == 1)
        // 整个场景：菜单里的，或者什么都没选
        for whole in [true, false] {
            if !whole { e.selection = [] }
            #expect(SpaceFigure.copy(e, whole: whole, to: pb))
            #expect(try fragment().script == nil)
        }
        #expect(e.paste(try fragment().text!) && e.board.scenes.count == 2)
        e.selectScene(0)
        // PDF、TikZ
        func width() throws -> CGFloat {
            SpaceExporter.copyPDF(e, to: pb)
            let d = try #require(pb.data(forType: .pdf))
            return try #require(CGPDFDocument(CGDataProvider(data: d as CFData)!)?.page(at: 1)).getBoxRect(.mediaBox).width
        }
        e.selection = []; let all = try width(), code = try #require(SpaceExporter.tikz(e, picked: true))
        pick(["t"]); #expect(try width() < all * 0.7)
        let one = try #require(SpaceExporter.tikz(e, picked: true))
        #expect(one.count < code.count / 2 && SpaceExporter.tikz(e) == code)
        // 只选了画不出来的滑块：还能粘回来
        e.selection = [e.create(.slider(value: 2, min: 0, max: 5, step: 1, x: 40, y: 40), action: "滑块")]
        let n = e.scene.objects.count
        #expect(SpaceFigure.copy(e, to: pb))
        #expect(e.paste(try #require(pb.string(forType: .string) ?? pb.string(forType: Clipboard.objectsType))) && e.scene.objects.count == n + 1)
    }

    /// 三维图到 EE 里：线、面、点、箭头都在，不只是标注；球不留几百块小面
    @Test func figureReachesEE() throws {
        let e = editor(), pb = NSPasteboard(name: .init("geosketch.test.space.ee")); defer { pb.releaseGlobally() }
        #expect(e.paste("A = point3(0,0,0)\nB = point3(4,0,0)\nC = point3(0,4,0)\nt = polygon3(A,B,C)\ns = sphere3(B, 1)"))
        #expect(SpaceFigure.copy(e, whole: true, to: pb))
        let flat = EditorModel(document: SketchDocument(sketch: Sketch())); flat.viewSize = CGSize(width: 1000, height: 800)
        #expect(Clipboard.paste(flat, from: pb))
        let tex = try #require(TikZExporter.eeDrawing(flat, documentFont: false)).code, lines = tex.split(separator: "\n")
        #expect(!tex.contains("rgb,1") && !tex.contains("stealth") && lines.count < 200)
        let wsd = try #require(try WsdExport.convert(tex))
        let json = try #require(WsdImport.objects(wsd.data))
        let back = try #require(Clipboard.Fragment(text: json)).objects
        // 面：读回来时不认填充，看写进去的内容有没有少
        let bare = lines.filter { !$0.hasPrefix("\\fill[gsBlue") }.joined(separator: "\n")
        #expect(try #require(try WsdExport.convert(bare)).data.count < wsd.data.count, "面不见了")
        #expect(back.count > 20, "只有 \(back.count) 个对象")
    }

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
        let k = SpaceEditorModel.baseScale / 50
        #expect(abs(spec.width - b.width * k) < 1e-9 && abs(spec.height - b.height * k) < 1e-9)
        // 画出来的棱角落在图的范围里，角上对得上
        let rect = CGRect(x: 100, y: 50, width: 400, height: 400 * spec.height / spec.width)
        let (r, shift) = try #require(SpaceFigure.renderer(spec, in: rect))
        let xs = r.plan.lines.flatMap(\.segments).flatMap { [$0.a.x + shift.x, $0.b.x + shift.x] }
        #expect(abs(xs.min()! - 100) < 0.01 && abs(xs.max()! - 500) < 0.01)
        // 换视角：中心不动，比例不变
        flat.updateSpaceFigure(id, "视角") { $0.view.apply(.front) }
        guard case .image(let front)? = flat.sketch[id]?.definition else { return }
        #expect(front.center == spec.center && front.space?.view.preset == .front)
        #expect(abs(front.width - SpaceFigure.box(front.space!)!.width * k) < 1e-9)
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

    // MARK: 画线面：抬高、平面、垂足、平行

    private func press(_ e: SpaceEditorModel, _ a: CGPoint, _ b: CGPoint) {
        e.mouseDown(at: a); e.mouseDragged(to: b); e.mouseUp(at: b)
    }

    @Test func pressAndDragRaisesPoints() throws {
        let e = editor(), u = UndoManager()
        e.undoManager = u
        // 空白处按住往上拖：点抬到空中，高度吸到整格
        e.tool = .segment
        let a = screen(e, Vec3(1, 1, 0))
        press(e, a, offset(a, 2, 2 * SpaceEditorModel.baseScale + 3))
        #expect(e.pending.count == 1 && e.geometry[e.pending[0]] == .point(Vec3(1, 1, 2)))
        click(e, Vec3(1, -2, 0))
        #expect(e.scene.objects.count == 3)
        u.undo()
        #expect(e.scene.objects.isEmpty)
        // 平面上已有的点：沿法向抬，记住垂直关系
        let p = e.insertPatch(SpacePlanePatch(center: Vec3(0, 0, 0)))
        e.setAxes(SpaceAxes(showAxes: false, showGrid: true))
        e.tool = .point
        click(e, Vec3(0.5, 0.5, 0))
        let foot = try #require(e.selection.first)
        guard case .pointOnPlane = e.object(foot)?.definition else { Issue.record("没有附在平面上"); return }
        e.tool = .segment
        let f = screen(e, Vec3(0.5, 0.5, 0))
        click(e, at: f)
        press(e, f, offset(f, 0, SpaceEditorModel.baseScale))
        let seg = try #require(e.selectedObjects.first)
        guard case .line(let from, let up, .segment)? = e.geometry[seg.id] else { Issue.record("没有线段"); return }
        #expect(from.distance(to: Vec3(0.5, 0.5, 0)) < 1e-9 && up == .unitZ)
        e.editPatch(p) { $0.normal = .unitY }
        guard case .line(_, let d, _)? = e.geometry[seg.id] else { return }
        #expect(d.cross(.unitY).length < 1e-9)
    }

    @Test func planePatchByClickAndDrag() throws {
        let e = editor()
        e.tool = .planePatch
        click(e, .zero)
        let a = try #require(e.selectedObjects.first)
        guard case .planePatch(let s) = a.definition else { Issue.record("没有平面"); return }
        #expect(s == SpacePlanePatch() && a.label.text == "\\alpha" && e.tool == .select)
        e.tool = .planePatch
        press(e, screen(e, Vec3(3, 4, 0)), screen(e, Vec3(5, 7, 0)))
        guard case .planePatch(let t)? = e.selectedObjects.first?.definition else { return }
        #expect(t.center == Vec3(4, 5.5, 0) && t.depth == 2 && t.width == 3 && e.selectedObjects.first?.label.text == "\\beta")
        // 拖动整块平面，上面的点跟着走
        e.tool = .select
        drag(e, Vec3(0.9, 0.2, 0), Vec3(0.9, -1.8, 0))
        guard case .planePatch(let moved)? = e.object(a.id)?.definition else { return }
        #expect(moved.center == Vec3(0, -2, 0))
        // 直线穿过平面：平面下面的一段是虚线
        let x = e.create(.point(x: "0", y: "-2", z: "1"), action: "点"), y = e.create(.point(x: "0", y: "-2", z: "-1"), action: "点")
        let l = e.create(.segment(a: x, b: y), action: "线")
        let parts = try #require(e.plan.lines.first { $0.id == l }).segments
        #expect(parts.first?.visible == true && parts.contains { !$0.visible })
    }

    @Test func linesSnapToFeetAndParallels() throws {
        let e = editor()
        e.insertPatch(SpacePlanePatch())
        let p = e.create(.point(x: "0.3", y: "0.7", z: "1.6"), action: "点")
        // 指向平面上的垂足：建立垂足，加直角标记
        e.tool = .segment
        e.mouseMoved(to: screen(e, Vec3(0.3, 0.7, 1.6)))
        click(e, Vec3(0.3, 0.7, 1.6))
        e.mouseMoved(to: offset(screen(e, Vec3(0.3, 0.7, 0)), 4, 3))
        #expect(e.status.smartHint == "垂足")
        click(e, at: offset(screen(e, Vec3(0.3, 0.7, 0)), 4, 3))
        #expect(e.scene.objects.contains { $0.definition == .foot(point: p, target: e.scene.objects[0].id) })
        #expect(e.scene.objects.last?.definition.kind == .angle && e.scene.objects.last?.label.visible == false)
        // 按住平行键：和已有的线段平行，长度相等
        let a = e.create(.point(x: "1", y: "-1", z: "0"), action: "点"), b = e.create(.point(x: "0", y: "-1", z: "1"), action: "点")
        let s = e.create(.segment(a: a, b: b), action: "线")
        let c = e.create(.point(x: "-1", y: "2", z: "0"), action: "点")
        e.tool = .segment
        click(e, Vec3(-1, 2, 0))
        e.modifiers = e.prefs.relationKey.flag
        let end = Vec3(-2, 2, 1)
        e.mouseMoved(to: offset(screen(e, end), 2, 2))
        #expect(e.status.smartHint?.hasPrefix("平行于") == true)
        click(e, at: offset(screen(e, end), 2, 2))
        e.modifiers = []
        let made = try #require(e.selectedObjects.first)
        guard case .segment(c, let q) = made.definition, case .pointOnLine(let helper, 1)? = e.object(q)?.definition else { Issue.record("没有平行"); return }
        #expect(e.object(helper)?.definition == .parallelLine(point: c, line: s) && e.object(helper)?.hidden == true)
    }

    @Test func perpendicularSegmentAndThreePointAngle() throws {
        let e = editor()
        e.insertSolid(kind: .cuboid, width: 2, depth: 2, height: 2, at: Vec3(1, 1, 0))
        let p = e.create(.point(x: "3", y: "3", z: "2"), action: "点")
        e.insertPatch(SpacePlanePatch(center: Vec3(3, 3, 0), depth: 2, width: 2))
        e.tool = .perpSegment
        click(e, Vec3(3, 3, 2))
        click(e, Vec3(3.5, 3.5, 0))
        let seg = try #require(e.selectedObjects.first)
        #expect(e.geometry[seg.id] == .line(p: Vec3(3, 3, 2), d: Vec3(0, 0, -2), kind: .segment))
        guard case .angle(let k)? = e.geometry[e.scene.objects.last!.id] else { Issue.record("没有直角标记"); return }
        #expect(k.value == 90 && seg.definition.dependencies.first == p)
        // 依次点正方体的三个顶点：60°
        e.tool = .angle
        for q in [Vec3(2, 0, 2), Vec3(2, 2, 0), Vec3(0, 2, 2)] { click(e, q) }
        guard case .angle(let m)? = e.selection.first.flatMap({ e.geometry[$0] }) else { Issue.record("没有角"); return }
        #expect(m.kind == .points && abs(m.value - 60) < 1e-9)
    }

    @Test func presetsParseAndStayConsistent() throws {
        for p in BuiltinTemplates.space {
            let s = try #require(p.space)
            let g = SpaceSolver.solve(s)
            #expect(s.objects.allSatisfy { g[$0.id] != .undefined }, "\(p.name)")
            for o in s.objects where !o.label.visible { if case .angle(let k)? = g[o.id] { #expect(k.value == 90, "\(p.name) \(o.name)") } }
        }
        let e = editor()
        e.tool = .preset
        #expect(e.activeSheet?.id == "presets" && e.tool == .select)
        e.insertTemplate(BuiltinTemplates.space[0])
        #expect(!e.scene.axes.showAxes && e.activeSheet == nil)
        let first = e.scene.objects.count
        e.insertTemplate(BuiltinTemplates.space[0])
        #expect(e.scene.objects.count == 2 * first && Set(e.scene.objects.map(\.name)).count == 2 * first)
        #expect(e.scene.objects.allSatisfy { e.geometry[$0.id] != .undefined })
    }

    @Test func presetAnglesCanBeChanged() throws {
        for (id, values) in [("line-plane", [30.0, 60, 45]), ("dihedral", [60, 120, 90, 45]), ("skew", [40, 70])] {
            let e = editor()
            e.insertTemplate(try #require(BuiltinTemplates.space(id)))
            let k = try #require(e.scene.objects.first { if case .angle? = e.geometry[$0.id] { return $0.label.visible } else { return false } }).id
            #expect(e.canEditAngle(k), "\(id)")
            let before = e.scene
            for v in values {
                #expect(e.setAngle(k, to: v), "\(id) \(v)：\(e.status.message)")
                guard case .angle(let a)? = e.geometry[k] else { Issue.record("\(id) 没有角"); continue }
                #expect(abs(a.value - v) < 1e-6, "\(id) \(v) → \(a.value)")
                #expect(e.scene.objects.allSatisfy { e.geometry[$0.id] != .undefined })
            }
            #expect(e.scene != before)
        }
        // 二面角的角点可以拖，另一个角点跟着走，面仍是平的
        let e = editor()
        e.insertTemplate(try #require(BuiltinTemplates.space("dihedral")))
        func p(_ n: String) throws -> Vec3 { try #require(e.scene.objects.first { $0.name == n }.flatMap { e.geometry[$0.id]?.asPoint }) }
        let was = try p("E")
        drag(e, was, was + Vec3(0, 1, 0))
        #expect(try p("E").distance(to: was) > 0.3)
        #expect(((try p("F")) - (try p("E")) - ((try p("A")) - (try p("B")))).length < 1e-9)
    }

    private func named(_ e: SpaceEditorModel, _ n: String) throws -> UUID { try #require(e.scene.objects.first { $0.name == n }).id }
    private func at(_ e: SpaceEditorModel, _ n: String) throws -> Vec3 { try #require(e.geometry[try named(e, n)]?.asPoint) }
    private func preset(_ id: String) throws -> SpaceEditorModel {
        let e = editor()
        e.settings = SettingsStore(defaults: scratchDefaults(), live: false)
        e.settings.value.snapGrid = false
        e.insertTemplate(try #require(BuiltinTemplates.space(id)))
        return e
    }

    @Test func footStaysInPlaneAndCanBeDragged() throws {
        // 常用图形：O 拖到哪 P 都在正上方，O 出不了平面，P 只上下动
        for id in ["line-plane", "perpendicular", "three-perp"] {
            let e = try preset(id)
            drag(e, try at(e, "O"), Vec3(-1, 0.4, 0))
            var o = try at(e, "O"), p = try at(e, "P")
            #expect(o.distance(to: Vec3(-1, 0.4, 0)) < 0.2 && abs(p.x - o.x) < 1e-9 && abs(p.y - o.y) < 1e-9 && abs(p.z - 2) < 1e-9, "\(id) \(o) \(p)")
            drag(e, p, p + Vec3(0, 0.6, 0.8))
            let up = try at(e, "P")
            #expect(try at(e, "O") == o && abs(up.z - 2) > 0.3, "\(id)")
            drag(e, o, Vec3(0, 9, 0))
            (o, p) = (try at(e, "O"), try at(e, "P"))
            #expect(abs(o.y) <= 2.2 + 1e-6 && abs(o.x) <= 1.7 + 1e-6 && abs(p.y - o.y) < 1e-9, "\(id) \(o)")
        }
        // 自己作的：P 是自由点，O 是垂足
        let e = editor()
        e.settings = SettingsStore(defaults: scratchDefaults(), live: false)
        e.settings.value.snapGrid = false
        e.setAxes(SpaceAxes(showAxes: false))
        let a = e.insertPatch(SpacePlanePatch())
        let p = e.create(.point(x: "0", y: "0", z: "2"), action: "点")
        let o = e.create(.foot(point: p, target: a), action: "垂足")
        e.tool = .select
        drag(e, Vec3(0, 0, 0), Vec3(0.5, 1, 0))
        #expect(e.geometry[o]!.asPoint!.distance(to: Vec3(0.5, 1, 0)) < 0.2 && e.geometry[p]!.asPoint!.z == 2)
        // 拖 P 出去：垂足停在边上
        drag(e, e.geometry[p]!.asPoint!, Vec3(0.5, 6, 2))
        #expect(abs(e.geometry[o]!.asPoint!.y - 2) < 1e-6 && e.geometry[p]!.asPoint!.z == 2)
        // 平面一起拖：P 跟着
        let was = e.geometry[p]!.asPoint!
        let u = UndoManager()
        e.undoManager = u
        drag(e, Vec3(-0.7, -1, 0), Vec3(-0.7, 0.2, 0))
        #expect(e.geometry[p]!.asPoint!.y > was.y + 0.8 && abs(e.geometry[o]!.asPoint!.y - e.geometry[p]!.asPoint!.y) < 1e-9)
        guard case .planePatch(let s)? = e.object(a)?.definition else { return }
        #expect(abs(s.center.y + 2 - e.geometry[o]!.asPoint!.y) < 1e-6)
        u.undo()
        #expect(e.geometry[p]!.asPoint! == was)
    }

    @Test func dihedralFacesStayRectangles() throws {
        let e = try preset("dihedral")
        func check(_ note: String) throws {
            let (a, b, c, d, x, f) = (try at(e, "A"), try at(e, "B"), try at(e, "C"), try at(e, "D"), try at(e, "E"), try at(e, "F"))
            #expect((d - c - (a - b)).length < 1e-9 && (f - x - (a - b)).length < 1e-9, "\(note)")
            #expect(abs((c - b).dot(a - b)) < 1e-9 && abs((x - b).dot(a - b)) < 1e-9 && abs(c.z) < 1e-9, "\(note)")
        }
        #expect(try at(e, "C").distance(to: Vec3(-1.3, 2.6, 0)) < 1e-9)
        #expect(try at(e, "E").distance(to: Vec3(-1.3, 0.8, 2.2)) < 1e-9)
        try check("刚放进来")
        for n in ["E", "F", "C", "D", "A", "B"] {
            let was = try at(e, n)
            drag(e, was, was + (n == "E" || n == "F" ? Vec3(0, -0.9, 0.3) : n == "C" || n == "D" ? Vec3(0, 0.6, 0) : Vec3(0.2, 0.3, 0)))
            #expect(try at(e, n).distance(to: was) > 0.15, "\(n) 拖不动")
            try check("拖 \(n)")
        }
        // 指着面时显出能拖的角点
        e.selection = []
        e.hover = try named(e, "h")
        #expect(e.handles == [try named(e, "E"), try named(e, "F")])
    }

    @Test func formulaCoordinatesSurviveDragging() throws {
        // PA ⊥ 底面：拖 P 只改高度，拖 A 时 P 仍在正上方
        for id in ["tetra", "quad"] {
            let e = try preset(id)
            let p = try at(e, "P")
            drag(e, p, p + Vec3(0, 0.8, 0.9))
            let up = try at(e, "P")
            #expect(abs(up.z - 2) > 0.3 && up.x == 0 && up.y == 0, "\(id)")
            drag(e, .zero, Vec3(-0.5, -0.4, 0))
            let (a, q) = (try at(e, "A"), try at(e, "P"))
            #expect(a.length > 0.3 && a.x == q.x && a.y == q.y, "\(id)")
        }
    }

    @Test func patchCornersResize() throws {
        let e = try preset("line-plane")
        let p = try named(e, "p"), o = try at(e, "O"), a = try at(e, "A")
        guard case .planePatch(let s)? = e.object(p)?.definition else { return }
        let u = UndoManager()
        u.groupsByEvent = false
        e.undoManager = u
        u.beginUndoGrouping()
        drag(e, s.corners[2], s.corners[2] + Vec3(0.5, 1, 0))
        guard case .planePatch(let big)? = e.object(p)?.definition else { return }
        #expect(abs(big.width - 5) < 0.11 && abs(big.depth - 3.5) < 0.11 && big.corners[0].distance(to: s.corners[0]) < 1e-9)
        let (o1, a1) = (try at(e, "O"), try at(e, "A"))
        #expect(o1.distance(to: o) < 1e-9 && a1.distance(to: a) < 1e-9)
        u.endUndoGrouping()
        // 缩小时点仍在里面
        u.beginUndoGrouping()
        drag(e, big.corners[2], big.corners[0])
        u.endUndoGrouping()
        guard case .planePatch(let small)? = e.object(p)?.definition else { return }
        #expect(small.width < 4 && small.corners[2].y >= o.y - 1e-9 && small.corners[2].x >= a.x - 1e-9)
        u.undo(); u.undo()
        #expect(e.object(p)?.definition == .planePatch(s))
    }

    // MARK: 拖动时的强吸附

    @Test func pointsStayInsideTheirFace() throws {
        let e = editor()
        let p = e.insertPatch(SpacePlanePatch())           // x ±1.5，y ±2
        e.setAxes(SpaceAxes(showAxes: false))
        e.tool = .point
        click(e, Vec3(0.3, 0.4, 0))
        let a = try #require(e.selection.first)
        guard case .pointOnPlane(p, _, _) = e.object(a)?.definition else { Issue.record("没有附在面上"); return }
        e.tool = .select
        // 拖到面外：停在边上
        drag(e, Vec3(0.3, 0.4, 0), Vec3(0.3, 5, 0))
        var q = try #require(e.geometry[a]?.asPoint)
        #expect(abs(q.y - 2) < 1e-6 && abs(q.x) <= 1.5 + 1e-9)
        drag(e, q, Vec3(-6, -4, 0))
        q = try #require(e.geometry[a]?.asPoint)
        #expect(abs(q.x) <= 1.5 + 1e-9 && abs(q.y) <= 2 + 1e-9)
        // 按住暂停键拖出去：变回自由点
        e.modifiers = e.prefs.pauseKey.flag
        drag(e, q, Vec3(0.2, 3.3, 0))
        e.modifiers = []
        guard case .point = e.object(a)?.definition else { Issue.record("没有脱离"); return }
        #expect(e.geometry[a]!.asPoint!.distance(to: Vec3(0.2, 3.3, 0)) < 1e-5)
        // 自由点拖回平面上：又附着上去
        drag(e, e.geometry[a]!.asPoint!, Vec3(0.4, -1.2, 0))
        guard case .pointOnPlane(p, _, _) = e.object(a)?.definition else { Issue.record("没有附着"); return }
    }

    @Test func freePointsAttachToLinesWhileDragging() throws {
        let e = editor()
        let a = e.create(.point(x: "0", y: "-2", z: "1"), action: "点"), b = e.create(.point(x: "0", y: "2", z: "1"), action: "点")
        let l = e.create(.segment(a: a, b: b), action: "线")
        let c = e.create(.point(x: "2", y: "3", z: "0"), action: "点")
        let s = screen(e, Vec3(2, 3, 0)), m = offset(screen(e, Vec3(0, 0, 1)), 6, 5)
        e.mouseDown(at: s); e.mouseDragged(to: m)
        #expect(e.snapMark?.hint == "线段的中点")
        e.mouseUp(at: m)
        #expect(e.object(c)?.definition == .pointOnLine(line: l, t: 0.5) && e.snapMark == nil)
        // 线的端点不会附到自己的线上
        drag(e, Vec3(0, 2, 1), Vec3(0, 1.6, 1))
        guard case .point = e.object(b)?.definition else { Issue.record("附到了自己的线上"); return }
    }

    @Test func commandKeySnapsDirections() throws {
        for key in [\AppSettings.directionKey, \AppSettings.relationKey] {
            let e = editor()
            e.setAxes(SpaceAxes(showAxes: false))
            let a = e.create(.point(x: "0", y: "-1", z: "0"), action: "点"), b = e.create(.point(x: "1", y: "1", z: "0.5"), action: "点")
            e.create(.segment(a: a, b: b), action: "线")
            let c = e.create(.point(x: "1.5", y: "-2", z: "0"), action: "点"), d = e.create(.point(x: "1.5", y: "0", z: "0"), action: "点")
            e.create(.segment(a: c, b: d), action: "线")
            // 用选择工具拖端点：偏得比较多也拉到平行方向
            e.modifiers = e.prefs[keyPath: key].flag
            let from = screen(e, Vec3(1.5, 0, 0)), to = offset(screen(e, Vec3(2.5, 0, 0.5)), 10, -6)
            e.mouseDown(at: from); e.mouseDragged(to: to)
            #expect(e.snapMark?.hint?.hasPrefix("平行于") == true)
            e.mouseUp(at: to)
            e.modifiers = []
            let v = try #require(e.geometry[d]?.asPoint) - Vec3(1.5, -2, 0)
            #expect(v.cross(Vec3(1, 2, 0.5)).length < 1e-4 * v.length)
        }
        // 没有别的线时：沿坐标轴方向
        let e = editor()
        e.tool = .segment
        click(e, Vec3(1, 1, 0))
        e.modifiers = e.prefs.directionKey.flag
        click(e, at: offset(screen(e, Vec3(1, 1, 2)), 15, 5))
        e.modifiers = []
        let line = try #require(e.selection.first)
        #expect(e.geometry[line] == .line(p: Vec3(1, 1, 0), d: Vec3(0, 0, 2), kind: .segment))
    }
}
