import AppKit
import GeoKernel

/// 三视图、平面展开图画成普通的二维图形（点、线段、圆）：拷到二维画板里可以继续改，也能直接贴进 Word。Mac 和网页共用
@MainActor
enum SpaceFlatFigure {
    struct Options: Equatable {
        /// 下面写“正视图”“侧视图”“俯视图”
        var names = true
        /// 标出长、宽、高
        var sizes = false
        /// 长对正、高平齐、宽相等的对齐线
        var guides = false
    }

    private static let ink = Style(color: .ink, lineWidth: 1.6)
    private static let hidden = Style(color: .ink, lineWidth: 1.2, dash: .dashed)
    private static let thin = Style(color: RGBA(0.45, 0.47, 0.52), lineWidth: 0.8)
    private static let guide = Style(color: RGBA(0.45, 0.47, 0.52), lineWidth: 0.8, dash: .dashed)

    /// 往画板里加图形：同一个位置的点只建一个，端点都隐藏
    @MainActor private struct Builder {
        var sketch = Sketch()
        private var points: [(Vec2, UUID)] = []

        mutating func point(_ p: Vec2) -> UUID {
            if let old = points.first(where: { $0.0.distance(to: p) < 1e-7 }) { return old.1 }
            let id = sketch.add(.freePoint(x: clean(p.x), y: clean(p.y)), hidden: true)
            points.append((p, id))
            return id
        }
        private func clean(_ v: Double) -> Double { let r = (v * 1e9).rounded() / 1e9; return r == 0 ? 0 : r }

        mutating func segment(_ a: Vec2, _ b: Vec2, _ style: Style) {
            guard a.distance(to: b) > 1e-9 else { return }
            let p = point(a), q = point(b)
            sketch.add(.lineThrough(a: p, b: q, kind: .segment), style: style)
        }
        mutating func circle(_ c: Vec2, _ r: Double, _ style: Style) {
            let o = point(c)
            sketch.add(.circleRadius(center: o, radius: SpaceEditorModel.number(r)), style: style)
        }
        mutating func path(_ pts: [Vec2], _ style: Style) { for (a, b) in zip(pts, pts.dropFirst()) { segment(a, b, style) } }

        /// 文字的中心放在 at
        mutating func text(_ latex: String, at p: Vec2, size: Double = 15) {
            let s = LatexRenderer.shared.item(latex, size: size, color: .black).size
            // 二维画板 100% 时 50 点一个单位；文本的锚点是左下角
            sketch.add(.text(x: p.x - Double(s.width) / 100, y: p.y - Double(s.height) / 100), label: LabelSpec(text: latex, visible: true, offset: .zero, fontSize: size))
        }
    }

    static func sketch(_ v: SpaceThreeViews, _ options: Options) -> Sketch {
        var b = Builder()
        let unit = 1.0
        if options.guides, v.views.count == 3 {
            let f = v.views[0], l = v.views[1], t = v.views[2]
            // 从取到最边上的那个点连起，锥体的顶点不会悬空
            for x in [f.lo.x, f.hi.x] {
                let a = corners(f).filter { abs($0.x - x) < 1e-6 }.map(\.y).min() ?? f.lo.y, c = corners(t).filter { abs($0.x - x) < 1e-6 }.map(\.y).max() ?? t.hi.y
                b.segment(Vec2(x, a), Vec2(x, c), guide)
            }
            for y in [f.lo.y, f.hi.y] {
                let a = corners(f).filter { abs($0.y - y) < 1e-6 }.map(\.x).max() ?? f.hi.x, c = corners(l).filter { abs($0.y - y) < 1e-6 }.map(\.x).min() ?? l.lo.x
                b.segment(Vec2(a, y), Vec2(c, y), guide)
            }
        }
        for view in v.views {
            // 先画虚线，实线盖在上面
            for line in view.lines.sorted(by: { !$0.visible && $1.visible }) {
                let st = line.visible ? ink : hidden
                switch line.shape {
                case .segment(let p, let q): b.segment(p, q, st)
                case .circle(let c, let r): b.circle(c, r, st)
                case .polyline(let pts): b.path(pts, st)
                }
            }
        }
        if options.sizes, v.views.count == 3 {
            let f = v.views[0], l = v.views[1], t = v.views[2], off = 0.34 * unit
            dimension(&b, Vec2(t.lo.x, t.lo.y - off), Vec2(t.hi.x, t.lo.y - off), v.width)
            dimension(&b, Vec2(f.lo.x - off, f.lo.y), Vec2(f.lo.x - off, f.hi.y), v.height)
            dimension(&b, Vec2(l.lo.x, l.hi.y + off), Vec2(l.hi.x, l.hi.y + off), v.depth)
        }
        if options.names {
            for (view, name) in zip(v.views, ["正视图", "侧视图", "俯视图"]) {
                let drop = options.sizes && view.side == .top ? 1.05 : 0.36
                b.text("\\text{\(name)}", at: Vec2((view.lo.x + view.hi.x) / 2, view.lo.y - drop))
            }
        }
        return b.sketch
    }

    /// 视图里线的端点、圆的四个象限点
    private static func corners(_ v: SpaceThreeViews.View) -> [Vec2] {
        v.lines.flatMap { line -> [Vec2] in
            switch line.shape {
            case .segment(let p, let q): return [p, q]
            case .circle(let c, let r): return [c + Vec2(r, 0), c - Vec2(r, 0), c + Vec2(0, r), c - Vec2(0, r)]
            case .polyline(let pts): return pts
            }
        }
    }

    /// 带根号的数，分式写成斜线：6√3/5（竖着写的分式会碰到线）
    private static func rootText(_ v: Double) -> String? {
        guard let t = ExactValue.surd(v), t.contains("sqrt") else { return nil }
        let parts = t.dropFirst(6).dropLast().components(separatedBy: "}{")
        return t.hasPrefix("\\frac{") && parts.count == 2 ? parts[0] + "/" + parts[1] : t
    }

    /// 尺寸线：两端短线，中间断开写数
    private static func dimension(_ b: inout Builder, _ p: Vec2, _ q: Vec2, _ value: Double) {
        let d = (q - p).normalized, n = Vec2(-d.y, d.x), mid = (p + q) / 2
        // 分数写小数，根式写根式
        let latex = rootText(value) ?? AxesLayoutFormat.format(value, decimals: 2)
        let s = LatexRenderer.shared.item(latex, size: 14, color: .black).size
        let gap = (abs(d.x) * Double(s.width) + abs(d.y) * Double(s.height)) / 100 + 0.08, len = p.distance(to: q)
        for e in [p, q] { b.segment(e - n * 0.1, e + n * 0.1, thin) }
        if len > 2 * gap + 0.1 {
            b.segment(p, mid - d * gap, thin); b.segment(mid + d * gap, q, thin)
            b.text(latex, at: mid, size: 14)
        } else {
            b.segment(p, q, thin)
            b.text(latex, at: mid + n * (abs(n.y) > 0.5 ? (n.y < 0 ? 0.3 : -0.3) : (n.x < 0 ? 0.35 : -0.35)) * -1, size: 14)
        }
    }

    /// 平面展开图：外轮廓实线，折痕虚线
    static func sketch(_ net: SpaceNet) -> Sketch {
        var b = Builder()
        for e in net.flatEdges.sorted(by: { $0.fold && !$1.fold }) { b.path(e.points, e.fold ? hidden : ink) }
        return b.sketch
    }

    /// 拷到剪贴板：二维画板的对象，外加图片
    @discardableResult
    static func copy(_ s: Sketch, what: String, from editor: SpaceEditorModel, to pb: NSPasteboard = .general) -> Bool {
        let e = EditorModel(document: SketchDocument(sketch: s))
        e.settings = editor.settings
        guard Clipboard.copy(e, to: pb) else { return false }
        editor.status.message = "已拷贝\(what)：粘到二维画板里可以继续改，也能直接粘到 Word"
        return true
    }

    /// 弹窗里的预览
    static func draw(_ s: Sketch, in ctx: some DrawingSurface, size: CGSize) {
        guard !s.objects.isEmpty else { return }
        let l = TemplateThumbnail.layout(s, size: size)
        ctx.saveGState()
        ctx.scaleBy(x: l.scale, y: l.scale)
        SketchRenderer(sketch: l.sketch, geometry: l.geometry, viewport: l.viewport).draw(in: ctx)
        ctx.restoreGState()
    }
}
