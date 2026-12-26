import AppKit
import GeoKernel

/// 二维画板里的三维场景：存成带 space 的图片对象（拖动、缩放四角、锁定都沿用图片），用 SpaceRenderer 画，始终是矢量。
/// 场景里文本的坐标换成“相对视角中心、以世界单位计”，缩放、换视角后仍跟着图走
@MainActor
enum SpaceFigure {
    /// 场景 → 图片对象。scale 1 表示二维画板 100% 时和三维画板里一样大
    static func spec(_ editor: SpaceEditorModel, at center: Vec2 = .zero) -> ImageSpec? {
        var out = spec(portable(editor.scene, size: editor.viewSize), at: center)
        out?.follow = .figure
        return out
    }
    private static func spec(_ s: SpaceScene, at center: Vec2) -> ImageSpec? {
        guard let b = box(s) else { return nil }
        let unit = s.view.scale / 50
        return ImageSpec(center: center, width: b.width * unit, height: b.height * unit, data: Data(), space: s)
    }

    /// 放进二维画板时存的样子：不要网格和运动，文本换成相对坐标
    static func portable(_ scene: SpaceScene, size: CGSize) -> SpaceScene {
        var s = scene.textRelative(to: size)
        s.axes.showGrid = false
        s.motion = []
        return s
    }

    /// 三维画板里的场景改了：换上新的图形，比例不变，原点在画板上的位置不动。source 是 portable 的结果。没有变化时返回 false
    static func follow(_ spec: inout ImageSpec, _ source: SpaceScene) -> Bool {
        guard let mode = spec.follow, let old = spec.space, old.id == source.id, let a = box(old), a.width > 0 else { return false }
        var s = source
        s.view.scale = old.view.scale
        s.axes.showAxes = mode == .all ? source.axes.showAxes : old.axes.showAxes
        if mode == .figure {
            // 用自己的视角；文本跟着三维画板里的中心
            var v = old.view
            v.center = source.view.center
            s.view = v
        }
        guard !same(old, s, view: mode == .all), let b = box(s) else { return false }
        let unit = spec.width / a.width
        func origin(_ v: SpaceView) -> Vec2 {
            var v = v
            v.scale = 1
            return v.project(.zero, in: .zero).point.vec
        }
        let from = origin(old.view) - Vec2(a.midX, a.midY), to = origin(s.view) - Vec2(b.midX, b.midY)
        spec.center = spec.center + (from - to) * unit
        spec.space = s
        spec.width = b.width * unit
        spec.height = b.height * unit
        return true
    }

    /// 画出来是不是一样：三维画板里平移、缩放不算改动（文本钉在屏幕上，它的相对位置会变）
    private static func same(_ a: SpaceScene, _ b: SpaceScene, view: Bool) -> Bool {
        func plain(_ s: SpaceScene) -> SpaceScene {
            var s = s
            s.view.center = .zero; s.view.scale = 1
            if !view { s.view = SpaceView() }
            for i in s.objects.indices { if case .text = s.objects[i].definition { s.objects[i].definition = .text(x: 0, y: 0) } }
            return s
        }
        return plain(a) == plain(b)
    }

    /// 有东西可以拷：看得见的图形，或者只有坐标轴
    static func hasContent(_ s: SpaceScene) -> Bool { s.axes.showAxes || s.objects.contains { !$0.hidden } }

    /// 拷贝所选的对象；什么都没选（或者 whole）是整个场景。粘到二维画板是三维场景对象，粘到 Word 等是图片；
    /// 粘到三维画板：所选的加进当前场景，整个场景成为新场景
    @discardableResult
    static func copy(_ editor: SpaceEditorModel, whole: Bool = false, to pb: NSPasteboard = .general) -> Bool {
        let part = !whole && !editor.selection.isEmpty
        var figure = part ? nil : spec(editor)
        if part {
            // 换个编号：它不是整个场景，不跟着三维画板里的改动走
            var s = editor.picked
            s.id = UUID()
            figure = hasContent(s) ? spec(portable(s, size: editor.viewSize), at: .zero) : nil
        }
        guard let figure, part || hasContent(editor.scene) else {
            // 选中的画不出来（比如只有滑块）：还能粘回三维画板
            if part {
                pb.clearContents()
                pb.setString(editor.copySelection(), forType: .string)
                editor.status.message = "已拷贝所选的 \(editor.selection.count) 个对象，可粘贴到三维画板"
                return true
            }
            editor.status.message = "场景是空的，没有可以拷贝的内容"
            return false
        }
        let e = EditorModel(document: SketchDocument(sketch: Sketch()))
        e.settings = editor.settings
        e.document.sketch.add(.image(figure), name: editor.scene.name)
        // 比画布还大的场景也要拷全
        let k = e.sketch.view.scale
        e.viewSize = CGSize(width: max(800, figure.width * k + 80), height: max(600, figure.height * k + 80))
        guard Clipboard.copy(e, to: pb, script: part ? editor.copySelection() : nil) else { return false }
        editor.status.message = part ? "已拷贝所选的 \(editor.selection.count) 个对象：可粘贴到 Word、二维画板，或三维画板"
            : "已拷贝场景：可粘贴到二维画板（还能换视角）、Word，或别的三维画板"
        return true
    }

    /// 放进开着的二维画板：画面中央，选中，能一步撤销
    @discardableResult
    static func put(_ editor: SpaceEditorModel, into flat: EditorModel) -> Bool {
        guard let o = figure(editor, room: room(flat), at: flat.sketch.view.center) else { return false }
        put(o, into: flat, action: "放进三维场景")
        flat.status.message = "已放进三维场景：拖动、缩放四角，右侧可以换视角、转为平面图形"
        return true
    }
    private static func room(_ flat: EditorModel) -> CGSize {
        let vp = flat.viewport
        return CGSize(width: vp.size.width / vp.scale, height: vp.size.height / vp.scale)
    }
    private static func put(_ o: GeoObject, into flat: EditorModel, action: String) {
        flat.cancelSession()
        flat.tool = .select
        var ids: [UUID] = []
        flat.perform(action) { ids = $0.insert([o]) }
        flat.selection = Set(ids)
    }

    /// 三维模板放进二维画板：画面中央的一张三维图，要改里面的图形再到三维画板里打开
    static func put(_ t: SketchTemplate, into flat: EditorModel) {
        guard var s = t.space?.renewed() else { return }
        s.name = t.name
        s = portable(s.textPlaced(in: SketchTemplate.canvas), size: SketchTemplate.canvas)
        guard let spec = spec(s, at: flat.sketch.view.center) else { flat.status.message = "“\(t.name)”里没有能画出来的图形"; return }
        put(GeoObject(name: t.name, definition: .image(shrunk(spec, room(flat)))), into: flat, action: "插入模板")
        flat.status.message = "已放进三维图“\(t.name)”：拖动、缩放四角，右侧可以换视角、在三维画板里打开、转为平面图形"
    }
    private static func shrunk(_ spec: ImageSpec, _ room: CGSize) -> ImageSpec {
        var spec = spec
        let k = min(1, 0.85 * room.width / spec.width, 0.85 * room.height / spec.height)
        if k > 0 { spec.width *= k; spec.height *= k }
        return spec
    }

    /// 只有这个场景的一张新二维画板
    static func flatSketch(_ editor: SpaceEditorModel) -> Sketch? {
        guard let o = figure(editor, room: CGSize(width: editor.viewSize.width / 50, height: editor.viewSize.height / 50), at: .zero) else { return nil }
        var s = SketchDocument.fresh().sketch
        s.objects = [o]
        return s
    }

    /// 在三维画板里放得很大时缩到画面（room，二维画板的单位）放得下
    private static func figure(_ editor: SpaceEditorModel, room: CGSize, at center: Vec2) -> GeoObject? {
        guard hasContent(editor.scene), let spec = spec(editor, at: center) else {
            editor.status.message = "场景是空的，没有可以放进去的内容"
            return nil
        }
        return GeoObject(name: editor.scene.name, definition: .image(shrunk(spec, room)))
    }

    /// 剪贴板里的三维场景（从三维画板、二维画板拷来的都行），换回三维画板的坐标
    static func scenes(in f: Clipboard.Fragment, size: CGSize) -> [SpaceScene] {
        f.objects.compactMap { o in
            guard case .image(let spec) = o.definition, let s = spec.space else { return nil }
            return restored(s, size: size)
        }
    }
    static func restored(_ scene: SpaceScene, size: CGSize) -> SpaceScene {
        var s = scene.textPlaced(in: size)
        s.id = UUID()
        return s
    }

    /// 改场景（视角、坐标轴），图的中心和比例不变
    static func update(_ spec: inout ImageSpec, _ body: (inout SpaceScene) -> Void) {
        guard var s = spec.space, let old = box(s), old.width > 0 else { return }
        let unit = spec.width / old.width
        body(&s)
        guard let b = box(s) else { return }
        spec.space = s
        spec.width = b.width * unit
        spec.height = b.height * unit
    }

    // MARK: 绘制

    /// 画进 rect（屏幕坐标）。线宽、字号不随缩放变，和二维的图形一致
    static func draw(_ spec: ImageSpec, in rect: CGRect, ctx: some DrawingSurface) {
        guard let (r, shift) = renderer(spec, in: rect) else { return }
        ctx.saveGState()
        ctx.translateBy(x: shift.x, y: shift.y)
        r.draw(in: ctx)
        ctx.restoreGState()
    }

    /// 画这个图用的渲染器、它的坐标到画布的平移
    static func renderer(_ spec: ImageSpec, in rect: CGRect) -> (SpaceRenderer, CGPoint)? {
        guard let scene = spec.space, rect.width > 1, rect.height > 1 else { return nil }
        let key = Key(scene: scene, width: Double(rect.width))
        let found = cache.first { $0.key == key } ?? make(key)
        guard let found else { return nil }
        if cache.first?.key != key {
            cache.removeAll { $0.key == key }
            cache.insert(found, at: 0)
            if cache.count > 12 { cache.removeLast() }
        }
        return (found.renderer, CGPoint(x: rect.minX - found.corner.x, y: rect.minY - found.corner.y))
    }

    private struct Key: Equatable { var scene: SpaceScene, width: Double }
    private struct Entry { var key: Key, renderer: SpaceRenderer, corner: CGPoint }
    /// 最近画过的几个：选中、悬停时每帧都重画，不必重新求遮挡
    private static var cache: [Entry] = []

    private static func make(_ key: Key) -> Entry? {
        guard let b = box(key.scene), b.width > 1e-9 else { return nil }
        let scale = key.width / b.width
        let reach = CGSize(width: max(abs(b.minX), abs(b.maxX)) * scale, height: max(abs(b.minY), abs(b.maxY)) * scale)
        let size = CGSize(width: 2 * reach.width + 120, height: 2 * reach.height + 120)
        var s = key.scene
        s.view.scale = scale
        s = s.textPlaced(in: size)
        let geo = SpaceSolver.solve(s)
        let corner = CGPoint(x: size.width / 2 + b.minX * scale, y: size.height / 2 + b.minY * scale)
        var plan = SpacePlan.build(s, geo, s.view, size)
        // 直线、射线无限长：只画到图的边上
        let open = s.objects.map(\.id).filter { if case .line(_, _, let k)? = geo[$0] { return !k.isFinite }; return false }
        plan.clip(Set(open), lo: corner.vec - Vec2(20, 20), hi: corner.vec + Vec2(b.width * scale + 20, b.height * scale + 20))
        var r = SpaceRenderer(scene: s, geometry: geo, plan: plan, size: size)
        r.forExport = true
        r.context = .of(s, geometry: geo)
        return Entry(key: key, renderer: r, corner: corner)
    }

    /// 图形在屏幕上的范围，以世界单位计、相对视角中心（无限长的线不算，标注允许伸出去一点）
    static func box(_ scene: SpaceScene) -> CGRect? {
        var s = scene
        s.view.scale = 100
        let half = 100_000.0, size = CGSize(width: 2 * half, height: 2 * half)
        s = s.textPlaced(in: size)
        let geo = SpaceSolver.solve(s)
        let plan = SpacePlan.build(s, geo, s.view, size)
        var lo = Vec2(.infinity, .infinity), hi = Vec2(-.infinity, -.infinity)
        func add(_ p: CGPoint) {
            lo = Vec2(min(lo.x, p.x), min(lo.y, p.y)); hi = Vec2(max(hi.x, p.x), max(hi.y, p.y))
        }
        for l in plan.lines {
            if let id = l.id, case .line(_, _, let kind)? = geo[id], !kind.isFinite { continue }
            for seg in l.segments { add(seg.a); add(seg.b) }
        }
        for f in plan.faces { f.points.forEach(add) }
        for p in plan.points { add(p.position) }
        for o in s.objects where o.definition.kind == .text { if let p = plan.labels[o.id] { add(p) } }
        guard lo.x.isFinite else { return nil }
        // 只有一个点或一条横线时也留出能拖动的大小
        let pad = Vec2(max(0, 50 - (hi.x - lo.x)) / 2, max(0, 50 - (hi.y - lo.y)) / 2)
        return CGRect(x: (lo.x - pad.x - half) / 100, y: (lo.y - pad.y - half) / 100,
                      width: (hi.x - lo.x + 2 * pad.x) / 100, height: (hi.y - lo.y + 2 * pad.y) / 100)
    }
}
