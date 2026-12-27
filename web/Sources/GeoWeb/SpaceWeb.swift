// 三维画板网页版：属性栏、对话框、导出（对应 Mac 版 SpaceInspectorView、SpaceSheets、SpaceExporter）
import AppKit
import SwiftUI
import GeoKernel

// MARK: - 数值格式与几何辅助

/// 数值显示：最多 3 位小数，去掉末尾的 0
private func fmt3D(_ v: Double) -> String { AxesLayoutFormat.format(v, decimals: 3) }
private func fmt3D(_ v: Vec3) -> String { "(\(fmt3D(v.x)), \(fmt3D(v.y)), \(fmt3D(v.z)))" }

private func spacePolygonArea(_ pts: [Vec3]) -> Double {
    guard pts.count >= 3 else { return 0 }
    var s = Vec3(0, 0, 0)
    for i in 1..<(pts.count - 1) { s = s + (pts[i] - pts[0]).cross(pts[i + 1] - pts[0]) }
    return s.length / 2
}

// MARK: - 属性栏（对应 Mac 版 SpaceInspectorView）

@MainActor
func buildSpaceInspector(_ e: SpaceEditorModel, _ app: WebApp) -> Panel {
    let p = Panel("si" + e.scene.id.uuidString.hashKey + e.selection.map(\.uuidString).sorted().joined().hashKey)
    let objs = e.selectedObjects
    if objs.isEmpty {
        spaceSceneInspector(p, e)
        return p
    }
    if objs.count == 1, let o = objs.first {
        spaceObjectInspector(p, e, app, o)
        spaceSphereInspector(p, e)
        if let id = e.selectedNet { spaceNetInspector(p, e, app, id) }
        spaceCoordinateInspector(p, e)
        spaceStyleInspector(p, e, kind: o.definition.kind)
        p.section("标注")
        p.toggle("显示标注", o.label.visible) { v in
            e.edit([o.id], action: "显示标注") { $0.label.visible = v }
        }
        p.button("编辑标注…") { e.editRequest = LabelEditRequest(target: .object(o.id)) }
    } else {
        p.section("对象")
        p.text("选中了 \(objs.count) 个对象", "")
        spaceCoordinateInspector(p, e)
        spaceStyleInspector(p, e, kind: objs.first?.definition.kind ?? .line)
    }
    return p
}

/// 没选中对象时：场景、视角、坐标轴、显示
@MainActor
private func spaceSceneInspector(_ p: Panel, _ e: SpaceEditorModel) {
    let s = e.scene
    p.section("场景")
    p.field("名字", s.name) { e.renameScene(e.currentSceneIndex, to: $0) }
    p.text("对象", "\(s.objects.count) 个")

    p.section("视角")
    p.number("水平转角", e.view.yaw, -180...180, step: 5, unit: "°", decimals: 1) { v in
        var w = e.view; w.yaw = v; e.setView(w)
    }
    p.number("俯仰角", e.view.pitch, e.settings.value.pitchRange, step: 5, unit: "°", decimals: 1) { v in
        var w = e.view; w.pitch = e.settings.value.constrainedPitch(v); e.setView(w)
    }
    p.number("缩放", e.view.scale / SpaceEditorModel.baseScale * 100, 20...400, step: 10, limits: 5...10000, unit: "%", decimals: 0) { v in
        var w = e.view; w.scale = max(5, v) / 100 * SpaceEditorModel.baseScale; e.setView(w)
    }
    p.caption(e.view.preset == .oblique
        ? "现在是课本斜二测。拖动画布空白处会切换成自由视角。"
        : "拖动画布空白处旋转，滚轮或双指捏合缩放，按住空格拖动平移。")

    p.section("坐标轴")
    p.toggle("显示坐标轴", s.axes.showAxes) { v in var a = e.scene.axes; a.showAxes = v; e.setAxes(a) }
    p.toggle("$xOy$ 平面网格", s.axes.showGrid) { v in var a = e.scene.axes; a.showGrid = v; e.setAxes(a) }
    p.toggle("刻度", s.axes.showTicks) { v in var a = e.scene.axes; a.showTicks = v; e.setAxes(a) }
    if s.axes.showTicks || s.axes.showGrid {
        p.number("刻度间距", s.axes.tickStep, 0.5...5, step: 0.5, limits: 0.05...100) { v in
            var a = e.scene.axes; a.tickStep = v; e.setAxes(a)
        }
    }
    p.toggle("负半轴", s.axes.negative) { v in var a = e.scene.axes; a.negative = v; e.setAxes(a) }
    p.toggle("长度随图形调整", s.axes.auto) { v in var a = e.scene.axes; a.auto = v; e.setAxes(a) }
    if !s.axes.auto {
        p.number("坐标轴长度", s.axes.max.x, 1...10, step: 0.5, limits: 0.5...100) { v in
            var a = e.scene.axes; a.max = Vec3(v, v, v); e.setAxes(a)
        }
    }

    p.section("显示")
    p.picker("看不见的线", ["画虚线", "不画"], s.axes.dashHidden ? 0 : 1) { i in
        var a = e.scene.axes; a.dashHidden = (i == 0); e.setAxes(a)
    }
    p.number("平面显示大小", s.axes.planeExtent, 1...8, step: 0.5, limits: 0.2...100) { v in
        var a = e.scene.axes; a.planeExtent = v; e.setAxes(a)
    }
    p.caption("平面画成一块平行四边形，会盖住决定它的几个点；这里调它最小的半边长。")
}

/// 选中单个对象：对象、坐标、尺寸、测量
@MainActor
private func spaceObjectInspector(_ p: Panel, _ e: SpaceEditorModel, _ app: WebApp, _ o: SpaceObject) {
    let g = e.geometry[o.id] ?? .undefined
    p.section("对象")
    p.text("类型", o.definition.title)
    p.field("名字", o.name) { if !e.rename(o.id, to: $0) { app.uiDirty = true } }
    p.toggle("隐藏", o.hidden) { e.setHidden(o.id, $0) }

    switch g {
    case .point(let pt):
        p.section("坐标")
        if case .point(let px, let py, let pz) = o.definition {
            p.field("$x$", px) { if !e.setPointCoordinates(o.id, x: $0, y: py, z: pz) { app.uiDirty = true } }
            p.field("$y$", py) { if !e.setPointCoordinates(o.id, x: px, y: $0, z: pz) { app.uiDirty = true } }
            p.field("$z$", pz) { if !e.setPointCoordinates(o.id, x: px, y: py, z: $0) { app.uiDirty = true } }
            p.caption("可以写表达式或滑块名字，回车生效。")
        } else {
            p.text("坐标", fmt3D(pt))
        }
    case .line(_, let d, let kind):
        if kind == .segment || kind == .vector { p.section("测量"); p.text("长度", fmt3D(d.length)) }
    case .polygon(let pts):
        p.section("测量")
        p.text("面积", fmt3D(spacePolygonArea(pts)))
    case .angle(let k):
        if e.canEditAngle(o.id) {
            let r = SpaceAngleEdit.limits(k)
            p.section("改角度")
            p.number("度数", k.value, r, step: 1, unit: "°") { if !e.setAngle(o.id, to: $0) { app.uiDirty = true } }
            p.caption("图形里能动的点会跟着转，长度尽量不变。")
        }
        p.section("测量")
        for r in k.rows { p.text(r.0, r.1) }
    case .plane:
        if case .planePatch(let s) = o.definition {
            p.section("平面")
            let all = SpacePlanePatch.Facing.allCases, now = SpacePlanePatch.Facing(s.normal).flatMap(all.firstIndex)
            p.picker("朝向", all.map(\.title) + (now == nil ? ["倾斜"] : []), now ?? all.count) { i in
                if i < all.count { e.editPatch(o.id, action: "平面朝向") { $0.normal = all[i].normal } }
            }
            p.number("长", s.width, 1...10, step: 0.5, limits: 0.2...1000) { v in e.editPatch(o.id) { $0.width = max(0.2, v) } }
            p.number("宽", s.depth, 1...10, step: 0.5, limits: 0.2...1000) { v in e.editPatch(o.id) { $0.depth = max(0.2, v) } }
            p.number("高度 $z$", s.center.z, -5...5, step: 0.5, limits: -1000...1000) { v in e.editPatch(o.id) { $0.center.z = v } }
        }
    case .surface:
        if case .surface(let s) = o.definition {
            p.section("曲面")
            p.latex(s.latex)
            p.button("修改式子和范围…") { e.activeSheet = .surface(edit: o.id) }
            p.number("网格线", Double(s.grid), 0...24, step: 2, limits: 0...48, decimals: 0) { v in
                e.edit([o.id], action: "网格线") { if case .surface(var s) = $0.definition { s.grid = Int(v); $0.definition = .surface(s) } }
            }
        }
    case .curve(let c):
        p.section("曲线")
        if case .curve(let s) = o.definition {
            p.latex(s.latex)
            p.button("修改式子和范围…") { e.activeSheet = .surface(edit: o.id) }
        }
        p.text("长度", fmt3D(c.length))
    case .solid(let mesh):
        if case .solid(let spec) = o.definition {
            spaceSolidDimsInspector(p, e, id: o.id, spec: spec)
        }
        if mesh.ball == nil || !o.definition.isAuxiliarySolid {
            p.section("测量")
            p.text("体积", fmt3D(mesh.volume))
            p.text("表面积", fmt3D(mesh.surfaceArea))
        }
    default:
        break
    }
}

/// 外接球、内切球、补形（对应 Mac 版 SpaceSphereSection）
@MainActor
private func spaceSphereInspector(_ p: Panel, _ e: SpaceEditorModel) {
    let rows = e.sphereRows()
    guard !rows.isEmpty else { return }
    p.section("怎么算")
    for r in rows {
        if !r.title.isEmpty { p.caption(r.title) }
        if let t = r.latex { p.latex(t) } else { p.caption(r.text) }
    }
    if e.canDrawRadius { p.button("在图上画出半径") { e.drawRadius() } }
}

/// 展开图（对应 Mac 版 SpaceNetSection）
@MainActor
private func spaceNetInspector(_ p: Panel, _ e: SpaceEditorModel, _ app: WebApp, _ id: UUID) {
    let patterns = e.netPatterns(id), amount = e.netAmount(id)
    p.section("展开图")
    if patterns.count > 1 {
        p.picker("剪法", patterns.map(\.name), patterns.firstIndex { $0.id == e.netPattern(id) } ?? 0) { e.setNet(id, pattern: patterns[$0].id, action: "换剪法") }
    }
    p.number("展开程度", amount * 100, 0...100, step: 5, unit: "%", decimals: 0) { e.setNet(id, amount: $0 / 100) }
    p.button(e.netTimer != nil ? "停止" : (amount > 0.5 ? "合上" : "展开")) { e.netTimer == nil ? e.playNet(id) : e.stopNet() }
    p.button("拷贝平面展开图", tip: "拷成普通的线段，粘到二维画板或 Word") {
        if case .net(let n)? = e.geometry[id] { app.figure = (SpaceFlatFigure.sketch(n), "平面展开图") }
    }
    p.toggle("显示原来的立体", e.netShowsSolid(id)) { e.setNetShowsSolid(id, $0) }
    p.caption("底面不动，其余的面摊开到底面所在的平面。删掉展开图，原来的立体会重新显示。")
}

/// 坐标、数量积、法向量（对应 Mac 版 SpaceCoordinateSection）
@MainActor
private func spaceCoordinateInspector(_ p: Panel, _ e: SpaceEditorModel) {
    let rows = e.coordinateRows(), frame = e.activeFrame.object
    let onFrame = e.selectedObjects.first?.definition.kind == .axes
    guard !rows.isEmpty || onFrame else { return }
    p.section(frame == nil ? "向量" : "坐标和向量（坐标系 \(frame!.name)）")
    for r in rows {
        if !r.title.isEmpty { p.caption(r.title) }
        if let t = r.latex { p.latex(t) } else { p.caption(r.text) }
    }
    if onFrame { p.toggle("在图上标出点的坐标", e.showsCoordinates) { e.setShowsCoordinates($0) } }
    if frame == nil { p.caption("按画板的坐标轴算。用“建立空间直角坐标系”（X）可以换成题目里的坐标系。") }
}

/// 立体尺寸
@MainActor
private func spaceSolidDimsInspector(_ p: Panel, _ e: SpaceEditorModel, id: UUID, spec: SpaceSolidSpec) {
    func dim(_ title: String, _ key: WritableKeyPath<SpaceSolidSpec, Double>) {
        p.number(title, spec[keyPath: key], 0.5...10, step: 0.5, limits: 0.05...1000) { v in
            e.editSolid(id, action: "修改" + title) { $0[keyPath: key] = max(0.05, v) }
        }
    }
    p.section("尺寸")
    switch spec.kind {
    case .cuboid:
        dim("长", \.width); dim("宽", \.depth); dim("高", \.height)
    case .prism, .pyramid:
        p.number("底面边数", Double(spec.sides), 3...12, step: 1, decimals: 0) { v in
            e.editSolid(id, action: "底面边数") { $0.sides = min(12, max(3, Int(v.rounded()))) }
        }
        dim("底面外接圆半径", \.radius); dim("高", \.height)
    case .cylinder, .cone:
        dim("底面半径", \.radius); dim("高", \.height)
    case .frustum:
        dim("下底半径", \.radius); dim("上底半径", \.topRadius); dim("高", \.height)
    case .sphere:
        dim("半径", \.radius)
    }
}

/// 样式：颜色、点大小 / 线宽 + 线型、填充
@MainActor
private func spaceStyleInspector(_ p: Panel, _ e: SpaceEditorModel, kind: ObjectKind) {
    p.section("样式")
    let colorBinding = e.styleBinding(\.color, fallback: .ink, action: "颜色")
    p.color("颜色", colorBinding.wrappedValue) { colorBinding.wrappedValue = $0 }
    if kind == .point {
        p.number("点的大小", e.styleBinding(\.pointSize, fallback: 4, action: "点的大小"), 1...10, step: 0.5)
    } else {
        p.number("线宽", e.styleBinding(\.lineWidth, fallback: 1.5, action: "线宽"), 0...6, step: 0.25)
        p.picker("线型", [("实线", DashStyle.solid), ("虚线", .dashed), ("点线", .dotted)],
                 e.styleBinding(\.dash, fallback: .solid, action: "线型"), segmented: true)
    }
    if kind == .polygon || kind == .solid || kind == .angle || kind == .function {
        p.number("填充", e.styleBinding(\.fillOpacity, fallback: 0.12, action: "填充"), 0...1, step: 0.05)
    }
}

// MARK: - 四个对话框（对应 Mac 版 SpaceSheets）

@MainActor
func spaceSheetCacheID(_ s: SpaceActiveSheet) -> String {
    switch s {
    case .solid(let p): return "s:solid:\(p.x),\(p.y),\(p.z)"
    case .presets: return "s:presets"
    case .threeViews: return "s:views"
    case .extrude(let id): return "s:extrude:\(id.uuidString)"
    case .record: return "s:record"
    case .surface(let id): return "s:surface:\(id?.uuidString ?? "")"
    case .measurement(let ms, let p): return "s:measure:\(p.x),\(p.y):\(ms.map(\.id.uuidString).joined())"
    }
}

@MainActor
func spaceSheetModel(_ s: SpaceActiveSheet, _ e: SpaceEditorModel, _ app: WebApp) -> SheetModel {
    let close = { e.activeSheet = nil }
    let sid = spaceSheetCacheID(s)
    switch s {
    case .solid(let at):
        var kind: SolidKind = .cuboid
        var width = 2.0, depth = 2.0, height = 2.0, radius = 1.0, topRadius = 0.5
        var sides = 4
        let kinds = SolidKind.allCases
        let m = SheetModel(sid, "插入立体图形", wide: true, close: close, build: { p in
            p.picker("", kinds.map(\.title), kinds.firstIndex(of: kind) ?? 0, segmented: true) { kind = kinds[$0] }
            p.section("")
            @MainActor func num(_ title: String, _ get: @escaping () -> Double, _ set: @escaping (Double) -> Void) {
                p.number(title, get(), 0.5...10, step: 0.5, limits: 0.05...1000, set)
            }
            switch kind {
            case .cuboid:
                num("长", { width }, { width = $0 })
                num("宽", { depth }, { depth = $0 })
                num("高", { height }, { height = $0 })
            case .prism, .pyramid:
                p.number("底面边数", Double(sides), 3...12, step: 1, decimals: 0) { sides = min(12, max(3, Int($0.rounded()))) }
                num("底面外接圆半径", { radius }, { radius = $0 })
                num("高", { height }, { height = $0 })
            case .cylinder, .cone:
                num("底面半径", { radius }, { radius = $0 })
                num("高", { height }, { height = $0 })
            case .frustum:
                num("下底半径", { radius }, { radius = $0 })
                num("上底半径", { topRadius }, { topRadius = $0 })
                num("高", { height }, { height = $0 })
            case .sphere:
                num("半径", { radius }, { radius = $0 })
            }
            if kind == .cuboid {
                p.button("正方体") { depth = width; height = width }
            }
            p.caption("底面中心放在单击的位置（球放球心）。插入后可以在右侧属性栏改尺寸。")
        }, ok: {
            _ = e.insertSolid(kind: kind, width: width, depth: depth, height: height,
                              radius: radius, topRadius: topRadius, sides: sides, at: at)
        })
        m.okTitle = "插入"
        return m

    case .presets:
        let m = SheetModel(sid, "常用线面图形", wide: true, close: close, build: { p in
            for t in app.templates.builtins where t.isSpace { p.card(t.name, id: t.id.uuidString, version: app.templates.version) { e.insertTemplate(t) } }
            p.caption("放进来以后是普通的点、线、面：拖动点，垂足和角会跟着变。自己存的在右侧“模板”页。")
        })
        return m

    case .threeViews:
        var options = SpaceFlatFigure.Options(), only = true
        let chosen = e.threeViewSolids
        @MainActor func figure() -> Sketch? { e.threeViews(only: only ? chosen : []).map { SpaceFlatFigure.sketch($0, options) } }
        let m = SheetModel(sid, "三视图", wide: true, close: close, build: { p in
            app.figurePreview = figure()
            p.figure("flat", version: (options.names ? 1 : 0) + (options.sizes ? 2 : 0) + (options.guides ? 4 : 0) + (only ? 8 : 0))
            p.toggle("图名", options.names) { options.names = $0 }
            p.toggle("长、宽、高", options.sizes) { options.sizes = $0 }
            p.toggle("对齐线", options.guides) { options.guides = $0 }
            if !chosen.isEmpty { p.toggle("只画选中的立体", only) { only = $0 } }
            p.caption("正对着 x 轴看是正视图。看不见的棱画虚线。拷贝后到二维画板里粘贴，可以继续改；也能直接粘到 Word。")
        }, enabled: { figure() != nil }, ok: {
            if let s = figure() { app.figure = (s, "三视图") }
            e.activeSheet = nil
        })
        m.okTitle = "拷贝"
        return m

    case .surface(let id):
        var draft = SurfaceDraft(id.flatMap(e.object)?.definition), version = 0
        let m = SheetModel(sid, id == nil ? "曲面和空间曲线" : "修改式子", wide: true, close: close, build: { p in
            p.picker("", SpaceSurfaceExample.Form.allCases.map(\.title), draft.form.rawValue, segmented: true) { draft = SurfaceDraft(SpaceSurfaceExample.Form(rawValue: $0)!.examples[0].definition) }
            for r in draft.rows { p.formula("$\(r.name)=$", draft[keyPath: r.key], expression: true) { draft[keyPath: r.key] = $0 } }
            for r in draft.ranges {
                p.fields([(r.name.count == 1 ? "$\(r.name)$ 从" : r.name + " 从", draft[keyPath: r.from], { draft[keyPath: r.from] = $0 }), ("到", draft[keyPath: r.to], { draft[keyPath: r.to] = $0 })])
            }
            app.surfacePreview = (e, draft.definition)
            version += 1
            p.figure("surface", version: version)
            if let why = e.surfaceProblem(draft.definition) { p.caption(why) } else { p.caption(draft.form.help + "可以用滑块的名字。") }
            if id == nil {
                p.section("常用")
                for x in draft.form.examples { p.card(x.title, id: "surface:" + x.id) { draft = SurfaceDraft(x.definition) } }
            }
        }, enabled: { e.surfaceProblem(draft.definition) == nil }, ok: {
            e.commitSurface(draft.definition, replacing: id)
            e.activeSheet = nil
        })
        m.okTitle = id == nil ? "插入" : "确定"
        return m

    case .record:
        let clip = SpaceClip(e)
        return recordSheet(sid, app: app, size: clip.size, close: close, natural: { _ in clip.length }, help: "先在运动控制台里设好快慢、方向和视角转多少度。")

    case .extrude(let polygon):
        var height = 2.0
        let m = SheetModel(sid, "拉伸成柱体", close: close, build: { p in
            p.number("高度", height, -10...10, step: 0.5, limits: -1000...1000) { height = $0 }
            p.caption("沿多边形所在平面的法向拉伸；高度为负时往另一侧。")
        }, ok: {
            e.extrude(polygon, height: height)
            e.activeSheet = nil
        })
        m.okTitle = "拉伸"
        return m

    case .measurement(let ms, let at):
        let m = SheetModel(sid, "测量结果", close: close, build: { p in
            for item in ms {
                let text = item.display ?? (AxesLayoutFormat.format(item.value, decimals: 4) + item.unit)
                p.measure(item.title, tex: nil, text, button: "放到画布上") {
                    e.addMeasurementText(item, at: at)
                }
            }
        }, ok: {
            e.activeSheet = nil
        })
        m.okTitle = "好"
        m.hasCancel = false
        return m
    }
}

@MainActor
func spaceLabelSheet(_ req: LabelEditRequest, _ e: SpaceEditorModel) -> SheetModel {
    var text = "f(x)", fontSize = 20.0
    var obj: SpaceObject?
    if case .object(let id) = req.target {
        obj = e.object(id)
        text = obj?.label.text ?? ""
        fontSize = obj?.label.fontSize ?? 16
    }
    let title = obj.map { $0.definition.kind == .text ? "编辑 LaTeX 文本" : "编辑标注：\($0.name)" } ?? "新建 LaTeX 文本"
    return SheetModel("slabel" + req.id.uuidString, title, wide: true, close: { e.editRequest = nil }, build: { p in
        let visual = SettingsStore.shared.value.visualFormula
        if visual {
            p.math("", text, size: 22) { text = $0 }
            p.caption(#"/ 变分式，^ 上标，_ 下标，打 \ 开头的命令有补全（如 \angle），Tab 跳到下一个空位；设置 → 常规里可以换回纯 LaTeX 源码。"#)
        } else {
            p.area(text) { text = $0 }
        }
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        p.latex(DynamicText.substitute(trimmed.isEmpty ? (obj?.name ?? "") : trimmed, context: e.evalContext))
        p.number("字号", fontSize, 8...60, step: 1, decimals: 0) { fontSize = $0 }
        p.caption("{{dist(A,B)}}、{{angle3(l,p1)}} 这样写会显示实时数值。")
        if let o = obj, o.definition.kind != .text {
            p.caption("留空使用对象名称“\(o.name)”")
        }
    }, ok: {
        e.commitLabelEdit(req, text: text, fontSize: fontSize)
    })
}

// MARK: - 导出（PNG、SVG、TikZ）

@MainActor
enum SpaceWebExporter {
    static func pngData(_ editor: SpaceEditorModel, scale: CGFloat = 6, opaque: Bool = false) -> Data? {
        guard let (r, rect) = SpaceExportCore.prepare(editor) else { return nil }
        let ctx = CGContext()
        if opaque { ctx.setFillColor(.white); ctx.fill(CGRect(origin: .zero, size: rect.size)) }
        ctx.translateBy(x: -rect.minX, y: -rect.minY)
        r.draw(in: ctx)
        return Exporter.rasterize(ctx, rect.size, scale: Clipboard.pngScale(for: rect.size, requested: scale))
    }

    static func fileName(_ editor: SpaceEditorModel, ext: String) -> String {
        let name = editor.scene.name.trimmingCharacters(in: .whitespacesAndNewlines)
        return (name.isEmpty ? "图形" : name) + ".\(ext)"
    }

    static func exportPNG(_ editor: SpaceEditorModel) {
        guard let data = pngData(editor) else {
            editor.status.message = "场景是空的，没有可导出的内容"
            return
        }
        Exporter.download?(fileName(editor, ext: "png"), "image/png", data)
    }

    static func pdfData(_ editor: SpaceEditorModel) -> Data? {
        guard let (r, rect) = SpaceExportCore.prepare(editor) else { return nil }
        let ctx = CGContext()
        ctx.translateBy(x: -rect.minX, y: -rect.minY)
        r.draw(in: ctx)
        return PDFWriter(ctx, size: rect.size).data()
    }

    static func exportPDF(_ editor: SpaceEditorModel) {
        guard let data = pdfData(editor) else {
            editor.status.message = "场景是空的，没有可导出的内容"
            return
        }
        Exporter.download?(fileName(editor, ext: "pdf"), "application/pdf", data)
    }

    static func exportSVG(_ editor: SpaceEditorModel) {
        guard let data = SpaceExportCore.svgData(editor) else {
            editor.status.message = "场景是空的，没有可导出的内容"
            return
        }
        Exporter.download?(fileName(editor, ext: "svg"), "image/svg+xml", data)
    }

    static func tikz(_ editor: SpaceEditorModel) -> String {
        guard let code = SpaceExportCore.tikz(editor, picked: true) else {
            editor.status.message = "场景是空的，没有可导出的内容"
            return ""
        }
        editor.status.message = "TikZ 代码已拷贝（当前视角下的图，导言区需要 \\usepackage{tikz}）"
        return code
    }
}

// MARK: - 二维画板里的三维场景

/// 视角、坐标轴；内容要到三维画板里改
@MainActor
func spaceFigure(_ p: Panel, _ e: EditorModel, _ app: WebApp, _ id: UUID, _ scene: SpaceScene) {
    p.section("三维场景")
    let presets: [(SpaceView.Preset, String)] = [(.oblique, "斜二测"), (.front, "正视"), (.side, "侧视"), (.top, "俯视"), (.isometric, "等轴测")]
    let current = presets.firstIndex { $0.0 == scene.view.preset }
    p.picker("视角", presets.map(\.1) + (current == nil ? ["自由视角"] : []), current ?? presets.count) { i in
        if i < presets.count { e.updateSpaceFigure(id, "三维场景的视角") { $0.view.apply(presets[i].0) } }
    }
    p.number("水平转角", scene.view.yaw, -180...180, step: 5, unit: "°", decimals: 1) { v in
        e.updateSpaceFigure(id, "三维场景的视角") { $0.view.yaw = v }
    }
    p.number("俯仰角", scene.view.pitch, e.settings.value.pitchRange, step: 5, unit: "°", decimals: 1) { v in
        e.updateSpaceFigure(id, "三维场景的视角") { $0.view.pitch = e.settings.value.constrainedPitch(v) }
    }
    p.toggle("显示坐标轴", scene.axes.showAxes) { v in e.updateSpaceFigure(id, "坐标轴") { $0.axes.showAxes = v } }
    if case .image(let spec)? = e.sketch[id]?.definition {
        let modes: [ImageSpec.Follow?] = [.figure, .all, nil]
        p.picker("跟随三维画板", ["图形", "图形和视角", "不跟随"], modes.firstIndex(of: spec.follow) ?? 2) { e.setSpaceFollow(id, modes[$0]) }
    }
    p.button("在三维画板中打开") { e.openSpaceFigure?(id) }
    p.button("转为平面图形") { e.flattenSpaceFigure(id) }
    p.caption("双击图形，在三维画板里改；两个画板都开着时，这里跟着变。选“不跟随”就固定成现在的样子。“转为平面图形”变成普通的点、线、面，每一处都能单独改，但不能再换视角（可以撤销）。")
}

/// 三维的运动控制台（对应 Mac 版 SpaceMotionConsole）
@MainActor
func buildSpaceMotion(_ e: SpaceEditorModel) -> Panel {
    let p = Panel("m"), tracks = e.tracks
    var head: [(String, () -> Void)] = []
    if e.isPlaying { head += [("⏸ 暂停", { e.stopMotion() }), ("⏮ 回到开头", { e.rewindMotion() })] }
    else { head.append(("▶ 播放", { e.playMotion() })) }
    if !tracks.contains(where: { $0.target == nil }) { head.append(("＋ 视角转动", { e.addTrack(nil) })) }
    for o in e.movable.prefix(4) { head.append(("＋ " + o.name, { e.addTrack(o.id) })) }
    head.append(("录制", { e.exportAnimation() }))
    head.append(("收起", { e.showMotion = false }))
    p.buttons(head, label: "运动控制台")
    if tracks.isEmpty { p.caption("直接播放就是视角绕图形转一圈；滑块、线段和棱上的点、展开图也可以动。") }
    for t in tracks {
        let times = [2.0, 4, 6, 8, 12, 20], sweeps = [360.0, 180, 90, 60, -360]
        func next(_ list: [Double], _ v: Double) -> Double { list.firstIndex(of: v).map { list[($0 + 1) % list.count] } ?? list[0] }
        let modes = SpaceTrack.Mode.allCases
        var row: [(String, () -> Void)] = [("一趟 \(AxesLayoutFormat.format(t.seconds, decimals: 1)) 秒", { e.editTrack(t) { $0.seconds = next(times, t.seconds) } })]
        if t.target == nil { row.append(("转 \(AxesLayoutFormat.format(t.sweep, decimals: 0))°", { e.editTrack(t) { $0.sweep = next(sweeps, t.sweep) } })) }
        row.append((t.mode.title, { e.editTrack(t) { $0.mode = modes[(modes.firstIndex(of: t.mode)! + 1) % modes.count] } }))
        row.append(("移出", { e.removeTrack(t) }))
        p.buttons(row, label: e.trackName(t))
    }
    return p
}
