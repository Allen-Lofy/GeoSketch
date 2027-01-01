import AppKit
import SwiftUI
import Combine
import UniformTypeIdentifiers
import GeoKernel

extension EditorModel {
    // MARK: - 多边形的边

    /// 多边形的边：端点为相邻顶点的线段
    func edges(ofPolygon id: UUID) -> [UUID] {
        guard case .polygon(let pts)? = sketch[id]?.definition, pts.count >= 2 else { return [] }
        var pairs = Set<Set<UUID>>()
        for i in pts.indices { pairs.insert([pts[i], pts[(i + 1) % pts.count]]) }
        return sketch.objects.compactMap { o in
            if case .lineThrough(let a, let b, .segment) = o.definition, pairs.contains([a, b]) { return o.id }
            return nil
        }
    }

    /// 画布上需要高亮的对象：所选对象、构造中的输入、所选多边形的边
    var highlighted: Set<UUID> {
        if freeTransform != nil { return [] }   // 变换时只看图形和变换框
        var h = selection.union(pending).union(transformSources)
        if let d = iterationDraft {
            h.formUnion(d.sources)
            h.formUnion(d.currentTargets)
        }
        if let a = attach { h.formUnion(a.target.curves) }
        if let m = smart { h.formUnion(m.sources) }
        for o in selectedObjects where o.kind == .polygon { h.formUnion(edges(ofPolygon: o.id)) }
        return h
    }

    /// 用多边形工具画出的多边形：自身不描边，边由独立线段负责
    func hasOwnEdges(_ o: GeoObject) -> Bool {
        o.kind == .polygon && o.style.lineWidth <= 0 && !edges(ofPolygon: o.id).isEmpty
    }

    // MARK: - 样式

    /// 两端的属性栏使用同一套范围和步长。绑定捕获当前单位，切换时不会按新单位提交旧值。
    func lineWidthField(axes: Bool = false) -> (value: Binding<Double>, range: ClosedRange<Double>, step: Double, limits: ClosedRange<Double>, unit: LineWidthUnit) {
        let unit = prefs.lineWidthUnit
        let width = axes ? binding(\.style.lineWidth, fallback: 1, action: "线宽")
                         : styleBinding(\.lineWidth, fallback: 1.5, action: "线宽", stroke: true)
        let value = Binding<Double>(get: { unit.display(width.wrappedValue) },
                                    set: { width.wrappedValue = unit.points($0) })
        return (value, unit.display(axes ? 0.5...4 : 0...6), unit.display(0.25), unit.display(axes ? 0.25...20 : CreationStyles.lineWidths), unit)
    }

    /// 修改样式时实际作用的对象：所选对象 + 所选多边形的边。
    /// stroke 为 true（线宽、线型）时，跳过自身不描边的多边形，只改它的边。
    func styleTargets(stroke: Bool) -> [UUID] {
        var out: [UUID] = []
        for o in selectedObjects {
            if o.kind == .polygon {
                if !(stroke && hasOwnEdges(o)) { out.append(o.id) }
                out += edges(ofPolygon: o.id)
            } else {
                out.append(o.id)
            }
        }
        var seen = Set<UUID>()
        return out.filter { seen.insert($0).inserted }
    }

    func styleBinding<T: Equatable>(_ kp: WritableKeyPath<Style, T>, fallback: T, action: String,
                                    stroke: Bool, coalesce: Bool = true) -> Binding<T> {
        Binding(
            get: { [weak self] in
                guard let self, let id = self.styleTargets(stroke: stroke).first,
                      let o = self.sketch[id] else { return fallback }
                return o.style[keyPath: kp]
            },
            set: { [weak self] v in
                guard let self else { return }
                self.edit(Set(self.styleTargets(stroke: stroke)), action: action, coalesce: coalesce) {
                    $0.style[keyPath: kp] = v
                }
            }
        )
    }

    /// 混选点和线时，点的外圈和空心设置只读写点，不污染线或多边形的样式。
    func pointStyleBinding<T>(_ key: WritableKeyPath<Style, T>, fallback: T, action: String,
                              coalesce: Bool = false) -> Binding<T> {
        Binding(get: { [weak self] in
            self?.selectedObjects.first { $0.kind == .point }?.style[keyPath: key] ?? fallback
        }, set: { [weak self] value in
            guard let self else { return }
            let points = Set(self.selectedObjects.filter { $0.kind == .point }.map(\.id))
            self.edit(points, action: action, coalesce: coalesce) { $0.style[keyPath: key] = value }
        })
    }

    // MARK: - 选择与移动

    func deleteSelection() {
        guard !selection.isEmpty else { return }
        // 删除多边形时连同它的边一起删除
        var ids = sketch.withImageLabels(selection)
        for o in selectedObjects where hasOwnEdges(o) { ids.formUnion(edges(ofPolygon: o.id)) }
        if prefs.deleteKeepsChildren {
            let g = geometry
            var kept = 0
            perform("删除") { s in
                let n = s.descendants(of: ids).filter { s[$0]?.kind != .button }.count
                let gone = s.removeKeepingChildren(ids, geometry: g)
                kept = n - gone.subtracting(ids).count
            }
            if kept > 0 { status.message = "已删除；\(kept) 个子对象留在原处" }
        } else {
            perform("删除") { $0.remove(ids) }
        }
        selection = []
        pruneButtonRuntimeState()
    }

    func selectAll() {
        selection = Set(sketch.objects.filter {
            if case .axisLine = $0.definition { return false }
            if $0.kind == .ink && !showInk { return false }
            return !$0.hidden   // 坐标轴也选上
        }.map(\.id))
    }

    func nudge(by d: CGSize) {
        holdingKey = true
        defer { holdingKey = false }
        if freeTransform != nil { nudgeFreeTransform(by: Vec2(d.width, d.height) / sketch.view.scale); return }
        let handles = sketch.freeHandles(for: selection.filter { sketch[$0]?.locked == false })
        guard !handles.isEmpty else { return }
        let delta = Vec2(d.width, d.height) / sketch.view.scale
        edit(handles, action: "移动", coalesce: true) { $0.definition = $0.definition.translated(by: delta) }
    }

    // MARK: - 模板

    var isSpaceBoard: Bool { false }
    var hasTemplateSelection: Bool { !selection.isEmpty }
    var hasTemplateContent: Bool { !sketch.objects.isEmpty }

    func insertTemplate(_ t: SketchTemplate) {
        if t.isSpace { SpaceFigure.put(t, into: self); return }
        cancelSession()
        tool = .select
        // 只有坐标系的模板（坐标系、网格、极坐标系、数轴），画板上已经有坐标系：换掉原来坐标系的样子，不叠第二个
        if let spec = t.objects.compactMap({ o -> AxesSpec? in if case .axes(let s) = o.definition { return s }; return nil }).first,
           t.objects.allSatisfy({ if case .axes = $0.definition { return true }; if case .axisLine = $0.definition { return true }; return false }),
           let old = sketch.objects.first(where: { $0.kind == .axes }) {
            perform("插入模板") { s in
                guard case .axes(let o)? = s[old.id]?.definition else { return }
                var n = spec
                (n.xFinite, n.yFinite, n.xMin, n.xMax, n.yMin, n.yMax) = (o.xFinite, o.yFinite, o.xMin, o.xMax, o.yMin, o.yMax)
                s[old.id]?.definition = .axes(n)
                s[old.id]?.hidden = false
            }
            selection = [old.id]
            status.message = "已把坐标系换成“\(t.name)”"
            return
        }
        let wasEmpty = sketch.objects.isEmpty
        let hasAxes = t.objects.contains { $0.kind == .axes }
        var delta: Vec2?
        // 画板上已有内容时，把不含坐标轴的模板放到当前视图中央
        if !wasEmpty, !hasAxes {
            let ts = t.asSketch
            if let fit = SketchRenderer.fittingView(for: ts, geometry: Solver.evaluate(ts), size: viewSize) {
                delta = sketch.view.center - fit.center
            }
        }
        var newIds: [UUID] = []
        keepsOwnLabels = true
        defer { keepsOwnLabels = false }
        let finite = prefs.axesFinite
        perform("插入模板") { s in
            newIds = s.insert(t.objects)
            if finite {
                for id in newIds {
                    if case .axes(var spec)? = s[id]?.definition { (spec.xFinite, spec.yFinite) = (true, true); s[id]?.definition = .axes(spec) }
                }
            }
            if prefs.solidKeepsShape {
                for id in newIds { if case .solid(var spec)? = s[id]?.definition { spec.keepShape = true; s[id]?.definition = .solid(spec) } }
            }
            if wasEmpty, let v = t.view { s.view = v }
            if let delta {
                for id in s.freeHandles(for: Set(newIds)) {
                    if let d = s[id]?.definition { s[id]?.definition = d.translated(by: delta) }
                }
            }
        }
        selection = Set(newIds.filter { sketch[$0]?.kind != .axes })
    }

    func makeTemplate(name: String, wholeSketch: Bool, category: String) -> SketchTemplate {
        var objs = wholeSketch ? sketch.objects : sketch.extract(selection)
        objs.removeAll { if case .axisLine = $0.definition { return true }; return false }
        return SketchTemplate(name: name, category: category, objects: objs, view: sketch.view)
    }

    // MARK: - 立体图形

    func insertSolid(_ kind: SolidKind, at w: Vec2) {
        var spec = SolidSpec(kind: kind, origin: w)
        if kind == .cuboid { spec.width = 3; spec.depth = 3; spec.height = 3 }
        spec.keepShape = prefs.solidKeepsShape
        var newId: UUID?
        perform("插入\(kind.title)") { s in newId = s.addSolid(spec) }
        if let newId { selection = [newId] }
        tool = .select
    }

    /// 修改立体图形参数（同时增删顶点），连续拖动滑块只记一步撤销
    func editSolid(_ id: UUID, action: String, _ body: (inout SolidSpec) -> Void) {
        let old = document.sketch
        var s = old
        guard case .solid(var spec)? = s[id]?.definition else { return }
        let before = spec
        body(&spec)
        if let b = spec.base, b.count != spec.clampedSides { spec.base = nil }   // 改了边数：回到正多边形
        if spec.shift == before.shift, SolidBuilder.basePoints(spec) != SolidBuilder.basePoints(before) { spec.shift = SolidBuilder.refoot(before, spec) }
        s[id]?.definition = .solid(spec)
        s.syncSolidVertices(id)
        guard s != old else { return }
        document.sketch = s
        selection = selection.filter { s.contains($0) }
        let key = action + id.uuidString
        if key == coalesceKey, Date().timeIntervalSince(coalesceTime) < 1.5 {
            coalesceTime = Date()
            return
        }
        registerUndo(from: old, action: action)
        coalesceKey = key
        coalesceTime = Date()
    }

    /// 底面各顶点现在的名字
    func solidBaseNames(_ id: UUID) -> [String] {
        var out: [Int: String] = [:]
        for o in sketch.objects { if case .solidVertex(let s, let i) = o.definition, s == id { out[i] = o.name } }
        return out.keys.sorted().compactMap { out[$0] }
    }

    func solidBinding<T: Equatable>(_ id: UUID, _ kp: WritableKeyPath<SolidSpec, T>, fallback: T, action: String = "修改立体图形") -> Binding<T> {
        Binding(
            get: { [weak self] in
                guard case .solid(let spec)? = self?.sketch[id]?.definition else { return fallback }
                return spec[keyPath: kp]
            },
            set: { [weak self] v in self?.editSolid(id, action: action) { $0[keyPath: kp] = v } }
        )
    }

    /// 选中的全是同一个立体图形和它上面的东西（顶点、棱上的点……）时，这个立体图形
    var deformableSolid: UUID? {
        let objs = selectedObjects
        let ids = Set(objs.compactMap { o -> UUID? in
            if case .solid = o.definition { return o.id }
            if case .solidVertex(let s, _) = o.definition { return s }
            return nil
        })
        guard ids.count == 1, let id = ids.first else { return nil }
        if objs.count == 1 { return id }
        let family = sketch.descendants(of: ids).union(ids)
        return objs.allSatisfy { family.contains($0.id) } ? id : nil
    }

    /// 所选的立体图形的参数
    var deformableSpec: SolidSpec? {
        if let id = deformableSolid, case .solid(let s)? = sketch[id]?.definition { return s }
        return nil
    }

    func coalesceKeyReset() { coalesceKey = nil }

    func reshapeSolid(_ id: UUID, _ r: SolidBuilder.Reshape, action: String) {
        guard case .solid(let spec)? = sketch[id]?.definition else { return }
        guard let new = SolidBuilder.reshaped(spec, r) else { status.message = "这样变底面会变凹，先把顶点拖开一点"; return }
        coalesceKey = nil
        editSolid(id, action: action) { $0 = new }
        coalesceKey = nil
    }

    /// 快速变形的选项（右键和属性里用）
    func reshapeOptions(_ id: UUID) -> [(title: String, shape: SolidBuilder.Reshape)] {
        guard case .solid(let spec)? = sketch[id]?.definition, spec.kind != .sphere else { return [] }
        var out: [(String, SolidBuilder.Reshape)] = []
        let names = solidBaseNames(id), n = SolidBuilder.basePoints(spec).count
        let poly = [.cuboid, .prism, .pyramid].contains(spec.kind)
        if poly, n == 4 {
            // 选中了底面（或上底对应）的一个顶点：就移动它；否则移动 C
            var i = 2
            if selection.count == 1, case .solidVertex(_, let k)? = selectedObjects.first?.definition, k < 4 || spec.kind != .pyramid { i = k % 4 }
            out.append(("底面变成平行四边形（移动 \(i < names.count ? names[i] : "")）", .parallelogram(i)))
            let ab = names.count > 1 ? names[0] + names[1] : ""
            out += [("底面变成矩形（保留 \(ab)）", .rectangle), ("底面变成正方形（保留 \(ab)）", .square)]
        }
        if poly, spec.base != nil {
            out.append((spec.kind == .cuboid ? "恢复成长方体的底面" : "恢复成正多边形底面", .original))
        }
        let upright = spec.kind == .pyramid ? SolidBuilder.feet(spec)[0].at : .zero
        if spec.shift.distance(to: upright) > 1e-9 { out.append((spec.kind == .pyramid ? "顶点移到底面中心正上方" : "变直", .upright)) }
        return out
    }

    // MARK: - 图片与坐标轴

    func setImageAngle(_ id: UUID, _ text: String) {
        guard case .image(var s)? = sketch[id]?.definition, s.space == nil,
              let e = try? ExprParser.parse(text), let v = try? e.evaluate(evalContext), v.isFinite else { return }
        s.angle = v
        perform("图片角度", group: "image-angle-\(id)") { $0.adjustPicture(id, to: s) }
    }

    /// 图片宽度（保持比例）
    func setImageWidth(_ id: UUID, _ text: String) {
        guard case .image(var s)? = sketch[id]?.definition, let e = try? ExprParser.parse(text),
              let v = try? e.evaluate(evalContext), v.isFinite, v > 0 else { return }
        s.height *= v / s.width
        s.width = v
        perform("图片大小", group: "image-size-\(id)") { $0.adjustPicture(id, to: s) }
    }

    /// 有没有跟着三维画板变的图
    var hasFollowing: Bool { sketch.objects.contains { if case .image(let s) = $0.definition { return s.follow != nil && s.space != nil }; return false } }

    /// 三维画板里的场景（SpaceFigure.portable 的结果）改了：换掉这里编号相同的。不记撤销。有变化时返回 true
    func follow(_ scenes: [SpaceScene]) -> Bool {
        guard hasFollowing else { return false }
        var s = sketch, changed = false
        for i in s.objects.indices {
            guard case .image(var spec) = s.objects[i].definition, spec.follow != nil,
                  let scene = scenes.first(where: { $0.id == spec.space?.id }), SpaceFigure.follow(&spec, scene) else { continue }
            s.objects[i].definition = .image(spec)
            changed = true
        }
        if changed { document.sketch = s }
        return changed
    }
    func setSpaceFollow(_ id: UUID, _ mode: ImageSpec.Follow?) {
        edit([id], action: "跟随三维画板") { o in
            if case .image(var s) = o.definition { s.follow = mode; o.definition = .image(s) }
        }
        refreshFollowing?()
    }

    /// 放进来的三维场景交给三维画板改时用的场景。原来不跟随的，从现在起跟随（换个编号，不牵动同一场景的别的图）
    func sceneToEdit(_ id: UUID) -> SpaceScene? {
        guard case .image(let spec)? = sketch[id]?.definition, let scene = spec.space else { return nil }
        var out = SpaceFigure.restored(scene, size: CGSize(width: 800, height: 600))
        if spec.follow != nil { out.id = scene.id }
        else {
            edit([id], action: "跟随三维画板") { o in
                if case .image(var s) = o.definition { s.follow = .figure; s.space?.id = out.id; o.definition = .image(s) }
            }
        }
        return out
    }

    /// 二维的立体图形变成三维场景
    func openSolidInSpace(_ id: UUID) {
        guard let s = SpaceScene.from(id, in: sketch, view: SpaceEditorModel.defaultView) else { return }
        openSpaceScene?(s)
    }

    /// 二维画板里的三维场景：改视角、坐标轴
    func updateSpaceFigure(_ id: UUID, _ action: String, _ body: (inout SpaceScene) -> Void) {
        guard case .image(var s)? = sketch[id]?.definition, s.space != nil else { return }
        SpaceFigure.update(&s, body)
        edit([id], action: action, coalesce: true) { $0.definition = .image(s) }
    }

    /// 切换有限 / 无限；改成有限时范围取当前画面里合适的一段
    func setAxisFinite(_ id: UUID, axis: Int, _ on: Bool) {
        guard case .axes(var spec)? = sketch[id]?.definition else { return }
        if on {
            let step = axis == 0 ? AxesLayout.xStep(spec, scale: viewport.scale) : AxesLayout.yStep(spec, scale: viewport.scale)
            let lo = viewport.worldMin, hi = viewport.worldMax
            let (a, b) = axis == 0 ? (lo.x, hi.x) : (lo.y, hi.y)
            // 两头各留出一点，最后一个刻度外再伸出半格
            let m = (b - a) * 0.08
            var r = ((a + m) / step).rounded(.up) * step - step / 2, t = ((b - m) / step).rounded(.down) * step + step / 2
            if r >= t { (r, t) = (a, b) }
            if axis == 0 { (spec.xMin, spec.xMax) = (r, t) } else { (spec.yMin, spec.yMax) = (r, t) }
        }
        if axis == 0 { spec.xFinite = on } else { spec.yFinite = on }
        edit([id], action: on ? "坐标轴有限延伸" : "坐标轴无限延伸") { $0.definition = .axes(spec) }
    }

    /// 刻度间距：空着或 0 为自动，可以写 \pi/2、113/335、1+\sqrt{2}、\ln 2，刻度照这样精确地标；两根轴互不影响。写错了返回 false
    @discardableResult
    func setAxisStep(_ id: UUID, axis: Int, _ text: String) -> Bool {
        let t = text.trimmingCharacters(in: .whitespacesAndNewlines)
        let v: Double
        if t.isEmpty || t == "自动" { v = 0 } else {
            guard let e = try? ExprParser.parse(t), let x = try? e.evaluate(evalContext), x.isFinite, x >= 0 else { return false }
            v = x
        }
        let source = AxisStep.source(t)
        edit([id], action: "刻度间距", coalesce: true) { o in
            guard case .axes(var spec) = o.definition else { return }
            spec.setStep(axis: axis, v, v > 0 ? source : "")
            o.definition = .axes(spec)
        }
        if v > 0, v * viewport.scale < 12 { status.message = "刻度间距太密，现在先画疏一些；放大后就会用 \(AxisStep.fieldText(v, source))" }
        return true
    }

    // MARK: 坐标轴上的字

    /// 看得见的坐标轴里，p 落在哪个字（原点、x、y）上
    func axisText(at p: CGPoint) -> (id: UUID, part: AxisText, box: CGRect)? {
        for o in sketch.objects.reversed() where !o.hidden || showHidden {
            guard let plan = AxesPlan.make(for: o, viewport: viewport) else { continue }
            let hits = plan.texts.compactMap { t in t.part.map { ($0, CGRect(origin: t.origin, size: t.box)) } }
                .filter { $0.1.insetBy(dx: -3, dy: -3).contains(p) }
            if let h = hits.first { return (o.id, h.0, h.1) }
        }
        return nil
    }

    /// 选择工具停在坐标轴的字上：可以拖
    var overAxisText: Bool {
        guard tool == .select, let h = hover, sketch[h]?.kind == .axes || sketch[h]?.kind == .grid, sketch[h]?.locked == false, let p = mouseScreen else { return false }
        return axisText(at: p) != nil
    }

    /// 三个字都回到默认位置
    func resetAxisTexts(_ id: UUID) {
        edit([id], action: "坐标轴文字归位") { o in
            for t in AxisText.allCases { o.definition.axesPart?[style: t].offset = .zero }
        }
    }

    /// 选中坐标轴来改；画板上没有坐标系时，把数列自带的那套变成可以编辑的（样子不变）
    func editAxes() {
        if let ax = sketch.objects.first(where: { $0.kind == .axes }) {
            if ax.hidden { perform("显示坐标系") { $0[ax.id]?.hidden = false } }
            selection = [ax.id]
        } else {
            var spec: AxesSpec?
            for o in sketch.objects where !o.hidden {
                guard case .sequence(let g)? = geometry[o.id],
                      var own = SequencePlan.make(g, object: o, sketch: sketch, geometry: geometry, viewport: viewport).axes else { continue }
                if g.plotStyle == .cobweb {
                    // 原点的字放在左上，不压在 y = x 上
                    own.showOrigin = true
                    let h = LatexRenderer.shared.item("O", size: own.size(.origin), color: AxesPlan.numberColor).size.height
                    own.originStyle.offset = Vec2(2, 8 + Double(h))
                }
                spec = own
                break
            }
            if let spec {
                perform("插入坐标系") { s in
                    s.add(.axes(spec), style: SequencePlan.axesStyle, label: LabelSpec(visible: false))
                    s.ensureAxisLines()
                }
            } else { toggleAxes() }      // 和顶栏的按钮一样（范围按设置）
            selection = Set(sketch.objects.filter { $0.kind == .axes }.map(\.id))
        }
        if tool != .select { tool = .select }
        status.message = "范围、刻度在右侧属性里改；画布上的 O、x、y 可以拖动，双击改字"
    }

    /// 修改坐标轴范围的一端；不合理（两端颠倒、算不出来）时返回 false
    @discardableResult
    func setAxisBound(_ id: UUID, axis: Int, upper: Bool, _ text: String) -> Bool {
        guard case .axes(var spec)? = sketch[id]?.definition, let e = try? ExprParser.parse(text),
              let v = try? e.evaluate(evalContext), v.isFinite else { return false }
        switch (axis, upper) {
        case (0, false): spec.xMin = v
        case (0, true): spec.xMax = v
        case (_, false): spec.yMin = v
        case (_, true): spec.yMax = v
        }
        guard spec.xMin < spec.xMax, spec.yMin < spec.yMax else { return false }
        edit([id], action: "坐标轴范围", coalesce: true) { $0.definition = .axes(spec) }
        return true
    }

    // MARK: 底色

    func setBackground(_ c: RGBA) {
        let old = document.sketch
        guard c != old.background else { return }
        document.sketch.background = c
        // 连续拖动取色器只记一步
        if coalesceKey == "background", Date().timeIntervalSince(coalesceTime) < 1.5 {
            coalesceTime = Date()
            return
        }
        registerUndo(from: old, action: "画布底色")
        coalesceKey = "background"; coalesceTime = Date()
    }

    // MARK: - 标注

    /// 处理标注编辑器的结果
    func commitLabelEdit(_ req: LabelEditRequest, text: String, fontSize: Double) {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if let replacement = req.replacement {
            applyReplacement(replacement, text: trimmed, size: fontSize)
            return
        }
        switch req.target {
        case .newText(let w):
            guard !trimmed.isEmpty else { return }
            var newId: UUID?
            perform("新建文本") { s in
                newId = s.add(.text(x: w.x, y: w.y),
                              label: LabelSpec(text: trimmed, offset: .zero, fontSize: fontSize))
            }
            if let newId { selection = [newId] }
            tool = .select
        case .axisText(let id, let part):
            edit([id], action: "编辑坐标轴文字") { o in
                guard var spec = o.definition.axesPart else { return }
                if part == .origin, trimmed.isEmpty { spec.showOrigin = false } else {
                    spec[text: part] = trimmed
                    spec[style: part].size = fontSize == spec.defaultSize(part) ? 0 : fontSize
                }
                o.definition.axesPart = spec
            }
        case .object(let id):
            guard let obj = sketch[id] else { return }
            if obj.kind == .text && trimmed.isEmpty {
                perform("删除文本") { $0.remove([id]) }
                return
            }
            edit([id], action: "编辑标注") {
                $0.label.text = trimmed.isEmpty ? nil : trimmed
                $0.label.fontSize = fontSize
                $0.label.visible = true
            }
        }
    }

    // MARK: - 属性绑定（检查器用）

    func binding<T: Equatable>(_ kp: WritableKeyPath<GeoObject, T>, fallback: T, action: String,
                               coalesce: Bool = true) -> Binding<T> {
        Binding(
            get: { [weak self] in
                guard let self, let first = self.selectedObjects.first else { return fallback }
                return first[keyPath: kp]
            },
            set: { [weak self] v in
                guard let self else { return }
                self.edit(self.selection, action: action, coalesce: coalesce) { $0[keyPath: kp] = v }
            }
        )
    }

    func axesBinding<T: Equatable>(_ id: UUID, _ kp: WritableKeyPath<AxesSpec, T>, fallback: T) -> Binding<T> {
        Binding(
            get: { [weak self] in
                self?.sketch[id]?.definition.axesPart?[keyPath: kp] ?? fallback
            },
            set: { [weak self] v in
                self?.edit([id], action: "修改坐标轴", coalesce: true) { obj in
                    obj.definition.axesPart?[keyPath: kp] = v
                }
            }
        )
    }
}

/// 能用模板库的画板：二维、三维各一种
@MainActor
protocol TemplateHost: ObservableObject {
    var isSpaceBoard: Bool { get }
    var hasTemplateSelection: Bool { get }
    var hasTemplateContent: Bool { get }
    var status: StatusModel { get }
    var settings: SettingsStore { get }
    func insertTemplate(_ t: SketchTemplate)
    func makeTemplate(name: String, wholeSketch: Bool, category: String) -> SketchTemplate
}

extension EditorModel: TemplateHost {}
