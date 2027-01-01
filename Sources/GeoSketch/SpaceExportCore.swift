import AppKit
import GeoKernel

/// 三维画板导出的纯计算部分（Mac 和网页共用）：内容包围盒、渲染器准备、SVG、TikZ
@MainActor
enum SpaceExportCore {
    static let margin: CGFloat = 14

    /// 渲染器和内容范围（屏幕坐标）
    /// picked：只要所选的（拷贝用；什么都没选还是整个场景）
    static func prepare(_ editor: SpaceEditorModel, picked: Bool = false) -> (SpaceRenderer, CGRect)? {
        let size = editor.viewSize, part = picked && !editor.selection.isEmpty
        var scene = part ? editor.picked : editor.scene
        let plan = part ? SpacePlan.build(scene, editor.geometry, scene.view, size) : editor.plan(for: size)
        if SettingsStore.shared.value.exportBlack { scene = scene.inBlack }
        var r = SpaceRenderer(scene: scene, geometry: editor.geometry, plan: plan, size: size)
        r.context = editor.evalContext
        r.forExport = true
        r.memory = editor.labelMemory
        guard let rect = contentRect(plan, size: size) else { return nil }
        return (r, rect)
    }

    static func contentRect(_ plan: SpacePlan, size: CGSize) -> CGRect? {
        var lo = CGPoint(x: CGFloat.infinity, y: .infinity), hi = CGPoint(x: -CGFloat.infinity, y: -.infinity)
        func add(_ p: CGPoint, pad: CGFloat = 0) {
            guard p.x.isFinite, p.y.isFinite else { return }
            lo.x = min(lo.x, p.x - pad); lo.y = min(lo.y, p.y - pad)
            hi.x = max(hi.x, p.x + pad); hi.y = max(hi.y, p.y + pad)
        }
        for l in plan.lines { for s in l.segments { add(s.a); add(s.b) } }
        for a in plan.arrows { add(a.tip, pad: a.label == nil ? 6 : 16) }
        for f in plan.faces { for p in f.points { add(p) } }
        for p in plan.points { add(p.position, pad: 6) }
        // 标注大约占 40 × 24（轴名、点名）
        for (_, p) in plan.labels { add(p); add(CGPoint(x: p.x + 40, y: p.y + 24)) }
        guard lo.x <= hi.x, lo.y <= hi.y else { return nil }     // 一条横着、竖着的线段，高或宽就是 0
        // 坐标轴末端的轴名
        let rect = CGRect(x: lo.x, y: lo.y, width: hi.x - lo.x, height: hi.y - lo.y).insetBy(dx: -margin - 14, dy: -margin - 10)
        return rect.intersection(CGRect(origin: .zero, size: size).insetBy(dx: -400, dy: -400))
    }

    static func svgData(_ editor: SpaceEditorModel) -> Data? {
        guard let (r, rect) = prepare(editor) else { return nil }
        let svg = SVGSurface(size: rect.size)
        svg.translateBy(x: -rect.minX, y: -rect.minY)
        r.draw(in: svg)
        return Data(svg.document(background: nil, metadata: nil).utf8)
    }

    // MARK: TikZ：投影后的二维图，点命名成 \coordinate，看得见的线实线、看不见的虚线

    static func tikz(_ editor: SpaceEditorModel, factor: Double = 1, picked: Bool = false) -> String? {
        guard let (r, rect) = prepare(editor, picked: picked) else { return nil }
        let k = factor / editor.view.scale     // 屏幕点 → cm（1 个世界单位 ≈ factor cm）
        let body = tikzBody(r) { "(\(number(($0.x - rect.midX) * k)),\(number(($0.y - rect.midY) * k)))" }
        return (["\\begin{tikzpicture}[line cap=round, line join=round]"] + body.map { "  " + $0 } + ["\\end{tikzpicture}"]).joined(separator: "\n")
    }

    static func number(_ v: Double) -> String {
        let r = (v * 1000).rounded() / 1000
        return r == r.rounded() && abs(r) < 1e15 ? String(Int64(r)) : String(r)
    }

    /// tikzpicture 里面的各行。prefix 加在点的名字前面（放进二维画板的图里时避免重名）。
    /// ee：给 EduEditer 用时传进来，把颜色登记成名字。它的转换器只认颜色名和 EE 自己的点，不认箭头；{rgb,1:…} 里的分号会把语句切碎
    static func tikzBody(_ renderer: SpaceRenderer, prefix: String = "", ee: ((RGBA) -> String)? = nil, xy: (CGPoint) -> String) -> [String] {
        let renderer = renderer.coarse()
        let plan = renderer.plan, scene = renderer.scene, labels = renderer.labelCenters()
        func n(_ v: Double) -> String { number(v) }
        func color(_ c: RGBA) -> String {
            ee.map { $0(c) } ?? "{rgb,1:red,\(n(c.r));green,\(n(c.g));blue,\(n(c.b))}"
        }
        func pen(_ c: RGBA) -> String { (ee == nil ? "color=" : "") + color(c) }
        let objs = Dictionary(scene.objects.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        var out: [String] = []
        // 点的坐标
        var named: [UUID: String] = [:]
        for p in plan.points {
            guard let o = objs[p.id] else { continue }
            let name = o.name.filter { $0.isLetter || $0.isNumber }
            let key = prefix + (name.isEmpty ? "P\(named.count + 1)" : name)
            named[p.id] = key
            out.append("\\coordinate (\(key)) at \(xy(p.position));")
        }
        // 面。球、圆柱的面切成了几百块，到 EE 里没法改，只留轮廓
        let pieces = ee == nil ? [:] : Dictionary(grouping: plan.faces, by: \.id).mapValues(\.count)
        for f in plan.faces {
            guard let o = objs[f.id] else { continue }
            if f.shade == nil, pieces[f.id, default: 0] > 40 { continue }
            if let shade = f.shade {
                if o.style.fillOpacity > 0.001 {
                    let c = color(SpaceRenderer.surfaceColor(o.style.color, shade: shade)), a = o.style.fillOpacity
                    // 描一条同色细线，盖住相邻两格之间的缝
                    out.append((ee == nil ? "\\filldraw[color=\(c), line width=0.2pt, opacity=\(n(a))] " : "\\fill[\(c), fill opacity=\(n(a))] ") + f.points.map(xy).joined(separator: " -- ") + " -- cycle;")
                }
                for l in f.lines where o.style.lineWidth > 0 {
                    let c = l.rim ? o.style.color : SpaceRenderer.meshColor(o.style.color)
                    out.append("\\draw[\(pen(c)), line width=\(n(SpaceRenderer.meshWidth(o.style, rim: l.rim) * 0.75))pt\(l.rim ? "" : ", opacity=0.6")] \(xy(f.points[l.start])) -- \(xy(f.points[(l.start + 1) % f.points.count]));")
                }
                continue
            }
            guard o.style.fillOpacity > 0.001 else { continue }
            let a = o.style.fillOpacity * (o.definition.kind == .solid ? 0.55 : 1)
            out.append("\\fill[\(pen(o.style.color)), fill opacity=\(n(a))] " + f.points.map(xy).joined(separator: " -- ") + " -- cycle;")
        }
        // 线
        for (l, seen, behind) in plan.strokes(renderer.geometry) {
            let st: Style
            if let id = l.id, let o = objs[id] { st = o.style }
            else if case .axis = l.source { st = Style(color: SpaceRenderer.axisColor, lineWidth: SpaceRenderer.axisWidth) }
            else { continue }
            for (chain, visible) in seen.map({ ($0, true) }) + behind.map({ ($0, false) }) {
                if !visible && !scene.axes.dashHidden { continue }
                let end = chain[chain.count - 1]
                var opts = [pen(st.color), "line width=\(n(st.lineWidth * 0.75))pt"]
                if !visible { opts.append("dashed") }
                else if st.dash == .dashed { opts.append("dashed") }
                else if st.dash == .dotted { opts.append("dotted") }
                let worldTip = l.id == nil && { if case .axis = l.source { return true }; return false }() && end == l.segments.last?.b
                let objectTip = l.id != nil && plan.arrows.contains { $0.id == l.id && ($0.tip.vec - end.vec).length < 1e-3 }
                let tip = visible && (worldTip || objectTip)
                if tip, ee == nil { opts.append("-stealth") }
                out.append("\\draw[\(opts.joined(separator: ", "))] " + chain.map(xy).joined(separator: " -- ") + ";")
                if tip, ee != nil, chain.count > 1 {
                    // 和画板上一样大的实心箭头
                    let d = (end.vec - chain[chain.count - 2].vec).normalized, k = l.id == nil ? 1 : st.arrowSize
                    let back = end.vec - d * (9 * k), side = Vec2(-d.y, d.x) * (3.6 * k)
                    out.append("\\fill[\(color(st.color))] " + [end.vec, back + side, back - side].map { xy(CGPoint(x: $0.x, y: $0.y)) }.joined(separator: " -- ") + " -- cycle;")
                }
            }
        }
        // 点
        for p in plan.points {
            guard let o = objs[p.id], o.style.showDot, let key = named[p.id] else { continue }
            let r = n(o.style.pointSize * 0.75 * 0.75)
            if ee != nil {
                let c = color(o.style.color)
                out.append(p.visible ? "\\filldraw[fill=\(c), draw=\(c), ee point=\(n(o.style.pointSize))] (\(key)) circle[radius=\(r)bp];"
                    : "\\filldraw[fill=white, draw=\(c)] (\(key)) circle[radius=\(r)bp];")
            } else if p.visible {
                out.append("\\fill[color=\(color(o.style.color))] (\(key)) circle (\(r)pt);")
            } else {
                out.append("\\draw[color=\(color(o.style.color)), fill=white] (\(key)) circle (\(r)pt);")
            }
        }
        // 标注
        for o in scene.objects where o.label.visible {
            guard let p = labels[o.id] else { continue }
            let text = o.label.text.flatMap { $0.isEmpty ? nil : $0 } ?? o.name
            out.append("\\node[inner sep=0pt] at \(xy(p)) {$\(text)$};")
        }
        // 轴名和原点
        for (id, name) in zip(SpaceRenderer.axisLabels + [SpaceRenderer.originLabel], SpaceRenderer.axisNames + ["O"]) {
            if let p = labels[id] { out.append("\\node[inner sep=0pt] at \(xy(p)) {$\(name)$};") }
        }
        for a in plan.arrows {
            if let id = a.id, let name = a.label, let p = labels[SpaceRenderer.arrowLabelID(id, name)] {
                out.append("\\node[inner sep=0pt] at \(xy(p)) {$\(name)$};")
            }
        }
        return out
    }
}
