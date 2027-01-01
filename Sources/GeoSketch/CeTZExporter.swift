import AppKit
import GeoKernel

/// 导出 CeTZ（Typst 的画图包）：和 TikZ 导出同一套几何、尺寸规则，写成 `#cetz.canvas({ … })`。
/// - 坐标用数学坐标，canvas 的 length = 画布缩放 × 比例系数（pt）；线宽、点、字号等屏幕尺寸乘同一个系数
/// - 标注的 LaTeX 转成 Typst 数学写法（LatexToTypst），认不出的命令在结果里列出
/// - CeTZ 没有任意形状的裁剪：挖空填充写成“外圈 + 洞”的一个多边形（锁孔连接），公共部分用凸多边形裁剪；
///   斜线等图案用 Typst 的 tiling 填充
@MainActor
struct CeTZExporter {
    struct Result {
        var code: String
        /// 认不出、按原样留下的 LaTeX 命令
        var unknownCommands: [String]
        /// 图的尺寸（cm）
        var size: CGSize
        /// 导出的迭代副本总份数（用于提示代码较长）
        var iterationCopyCount: Int = 0
        /// 逐点导出的长数列项数（> 50 时用于提示）
        var longSequenceTerms: Int = 0
    }

    let sketch: Sketch
    let geometry: [UUID: Geometry]
    let viewport: Viewport
    /// 导出范围（屏幕坐标）
    let rect: CGRect
    var options = TikZExporter.Options()
    /// 是否包含手写批注（跟随视图菜单开关）
    var showInk = true
    /// 是否包含操作按钮（默认关，跟随“导出时包含按钮”设置）
    var showButtons = false

    private final class Out {
        var lines: [String] = []
        var unknown: [String] = []
        var iterationCopyCount = 0
        var longSequenceTerms = 0
        func add(_ s: String) { lines.append("  " + s) }
    }

    func export() -> Result {
        let out = Out()
        let f = options.factor, vp = viewport
        let wMin = vp.toWorld(CGPoint(x: rect.minX, y: rect.minY)), wMax = vp.toWorld(CGPoint(x: rect.maxX, y: rect.maxY))
        let bg = sketch.background
        if options.background, bg != .white {
            out.add("rect(\(pt(wMin)), \(pt(wMax)), fill: \(color(bg)), stroke: none)")
        }
        let objs = sketch.objects.filter { !$0.hidden && ($0.kind != .ink || showInk) && ($0.kind != .button || showButtons) }
        for layer in SketchRenderer.layerRange {
            for obj in objs where SketchRenderer.layer(of: obj) == layer { draw(obj, out: out, wMin: wMin, wMax: wMax) }
        }
        let context = EvalContext.of(sketch, geometry: geometry)
        let layout = SketchRenderer.autoLayout(sketch: sketch, geometry: geometry, viewport: viewport, context: context)
        var first = true
        for obj in objs {
            for mark in SketchRenderer.polygonLabels(obj, sketch: sketch, geometry: geometry, viewport: viewport) {
                if first { out.add("// 标注"); first = false }
                out.add(content(mark.latex, at: mark.rect.origin, size: mark.rect.size, fontSize: obj.label.fontSize,
                                color: obj.label.color ?? SketchRenderer.labelDefault, out: out))
            }
            guard let (item, origin) = SketchRenderer.labelPlacement(obj, geometry: geometry, viewport: viewport, context: context, layout: layout) else { continue }
            if first { out.add("// 标注"); first = false }
            let isText = obj.kind == .text
            let latex = DynamicText.substitute(isText ? (obj.label.text ?? "") : obj.labelLatex, context: context)
            let c = isText ? obj.style.color : (obj.label.color ?? SketchRenderer.labelDefault)
            out.add(content(latex, at: origin, size: item.size, fontSize: obj.label.fontSize, color: c, out: out))
        }
        var code = ["// GeoSketch 导出的 CeTZ（Typst）", "#import \"@preview/cetz:0.3.4\"", "",
                    "#cetz.canvas(length: \(num(vp.scale * f))pt, {", "  import cetz.draw: *"]
        code += out.lines
        code.append("})")
        let cm = 2.54 / 72
        return Result(code: code.joined(separator: "\n"), unknownCommands: out.unknown,
                      size: CGSize(width: rect.width * f * cm, height: rect.height * f * cm),
                      iterationCopyCount: out.iterationCopyCount,
                      longSequenceTerms: out.longSequenceTerms)
    }

    // MARK: - 格式

    private func num(_ v: Double, _ digits: Int = 4) -> String {
        var s = String(format: "%.\(digits)f", v)
        if s.contains(".") {
            while s.hasSuffix("0") { s.removeLast() }
            if s.hasSuffix(".") { s.removeLast() }
        }
        return s == "-0" ? "0" : s
    }
    private func pt(_ p: Vec2) -> String { "(\(num(p.x)), \(num(p.y)))" }
    private func spt(_ p: CGPoint) -> String { pt(viewport.toWorld(p)) }
    /// 屏幕尺寸（点）→ Typst 长度
    private func len(_ v: Double) -> String { "\(num(v * options.factor, 3))pt" }
    private func color(_ c: RGBA, alpha: Double = 1) -> String {
        func h(_ v: Double) -> String { String(format: "%02x", Int(limited: (min(1, max(0, v)) * 255).rounded())) }
        let a = c.a * alpha
        return "rgb(\"#\(h(c.r))\(h(c.g))\(h(c.b))\(a < 1 ? h(a) : "")\")"
    }

    private func stroke(_ st: Style, width: Double? = nil, dash: DashStyle? = nil) -> String {
        let w = width ?? st.lineWidth
        var parts = ["paint: \(color(st.color))", "thickness: \(len(w))", "cap: \"round\"", "join: \"round\""]
        let k = max(1, w / 1.5)
        switch dash ?? st.dash {
        case .solid: break
        case .dashed: parts.append("dash: (\(len(6 * k)), \(len(4 * k)))")
        case .dotted: parts.append("dash: (0pt, \(len(3.5 * k)))")
        }
        return "(" + parts.joined(separator: ", ") + ")"
    }

    /// 填充：纯色，或 Typst 的 tiling 图案
    private func fill(_ st: Style) -> String {
        let c = st.color
        guard st.pattern != .solid else { return color(c, alpha: st.fillOpacity) }
        let s = Double(SketchRenderer.patternSpacing) * options.factor, w = Double(SketchRenderer.patternLineWidth) * options.factor
        let paint = "\(num(w, 3))pt + \(color(c, alpha: Double(SketchRenderer.patternAlpha(st.fillOpacity))))"
        let S = num(s, 3)
        func line(_ a: (String, String), _ b: (String, String)) -> String {
            "std.place(std.line(start: (\(a.0)pt, \(a.1)pt), end: (\(b.0)pt, \(b.1)pt), stroke: \(paint)))"
        }
        let body: String
        switch st.pattern {
        case .solid: body = ""
        case .hatch: body = line(("0", S), (S, "0"))
        case .backHatch: body = line(("0", "0"), (S, S))
        case .crossHatch: body = line(("0", S), (S, "0")) + " + " + line(("0", "0"), (S, S))
        case .horizontal: body = line(("0", num(s / 2, 3)), (S, num(s / 2, 3)))
        case .vertical: body = line((num(s / 2, 3), "0"), (num(s / 2, 3), S))
        case .dots:
            let r = num(Double(SketchRenderer.patternDotRadius) * options.factor, 3)
            body = "std.place(dx: \(num(s / 2 - Double(SketchRenderer.patternDotRadius) * options.factor, 3))pt, dy: \(num(s / 2 - Double(SketchRenderer.patternDotRadius) * options.factor, 3))pt, std.circle(radius: \(r)pt, fill: \(color(c, alpha: Double(SketchRenderer.patternAlpha(st.fillOpacity))))))"
        }
        return "tiling(size: (\(S)pt, \(S)pt), \(body))"
    }

    // MARK: - 折线

    private func simplify(_ pts: [Vec2]) -> [Vec2] {
        guard pts.count > 2 else { return pts }
        let tol = 0.08 / viewport.scale
        var keep = [Bool](repeating: false, count: pts.count)
        keep[0] = true; keep[pts.count - 1] = true
        var stack = [(0, pts.count - 1)]
        while let (a, b) = stack.popLast() {
            guard b > a + 1 else { continue }
            let p = pts[a], q = pts[b], d = q - p, l = max(d.length, 1e-12)
            var best = -1.0, idx = a
            for i in (a + 1)..<b {
                let dist = l < 1e-9 ? pts[i].distance(to: p) : abs((pts[i] - p).cross(d)) / l
                if dist > best { best = dist; idx = i }
            }
            if best > tol { keep[idx] = true; stack.append((a, idx)); stack.append((idx, b)) }
        }
        return pts.indices.filter { keep[$0] }.map { pts[$0] }
    }

    private func coords(_ pts: [Vec2]) -> String {
        simplify(pts).enumerated().map { i, p in (i > 0 && i % 6 == 0 ? "\n    " : "") + pt(p) }.joined(separator: ", ")
    }

    private func polyline(_ pts: [Vec2], _ st: Style, close: Bool = false, fill f: String? = nil, strokeOn: Bool = true) -> String {
        var a = [coords(pts)]
        if close { a.append("close: true") }
        if let f { a.append("fill: \(f)") }
        a.append("stroke: " + (strokeOn ? stroke(st) : "none"))
        return "line(" + a.joined(separator: ", ") + ")"
    }

    // MARK: - 洞：外圈和洞连成一个多边形（锁孔）

    private static func signedArea(_ l: [Vec2]) -> Double { l.indices.reduce(0) { $0 + l[$1].cross(l[($1 + 1) % l.count]) } / 2 }

    /// 外圈逆时针、洞顺时针，从外圈最近的点切一条缝连进每个洞
    static func keyhole(_ outer: [Vec2], holes: [[Vec2]]) -> [Vec2] {
        var poly = signedArea(outer) < 0 ? Array(outer.reversed()) : outer
        for h0 in holes where h0.count >= 3 {
            let h = signedArea(h0) > 0 ? Array(h0.reversed()) : h0
            var best = (i: 0, j: 0, d: Double.infinity)
            for (i, p) in poly.enumerated() { for (j, q) in h.enumerated() { let d = p.distance(to: q); if d < best.d { best = (i, j, d) } } }
            let ring = Array(h[best.j...] + h[..<best.j]) + [h[best.j]]
            poly = Array(poly[...best.i]) + ring + Array(poly[best.i...])
        }
        return poly
    }

    /// 凸多边形裁剪（Sutherland–Hodgman）：subject ∩ clip，clip 要是凸的
    static func clipConvex(_ subject: [Vec2], by clip0: [Vec2]) -> [Vec2] {
        let clip = signedArea(clip0) < 0 ? Array(clip0.reversed()) : clip0
        var out = subject
        for i in clip.indices {
            let a = clip[i], b = clip[(i + 1) % clip.count]
            let input = out
            out = []
            guard !input.isEmpty else { break }
            func inside(_ p: Vec2) -> Bool { (b - a).cross(p - a) >= 0 }
            func cut(_ p: Vec2, _ q: Vec2) -> Vec2 {
                let d = q - p, e = b - a, den = d.cross(e)
                return abs(den) < 1e-15 ? p : p + d * ((a - p).cross(e) / den)
            }
            for k in input.indices {
                let p = input[k], q = input[(k + 1) % input.count]
                if inside(q) { if !inside(p) { out.append(cut(p, q)) }; out.append(q) } else if inside(p) { out.append(cut(p, q)) }
            }
        }
        return out
    }

    static func isConvex(_ l: [Vec2]) -> Bool {
        guard l.count >= 3 else { return false }
        var sign = 0.0
        for i in l.indices {
            let c = (l[(i + 1) % l.count] - l[i]).cross(l[(i + 2) % l.count] - l[(i + 1) % l.count])
            if abs(c) < 1e-14 { continue }
            if sign == 0 { sign = c } else if sign * c < 0 { return false }
        }
        return true
    }

    /// 填充对象要填的多边形（每个已经把洞连进去）
    private func fillPolygons(_ g: FillGeom) -> [[Vec2]] {
        switch g.op {
        case .region:
            // 外圈（逆时针）后面跟着它的洞（顺时针）
            var out: [[Vec2]] = [], outer: [Vec2]?, holes: [[Vec2]] = []
            for l in g.loops {
                if Self.signedArea(l) > 0 {
                    if let o = outer { out.append(Self.keyhole(o, holes: holes)) }
                    outer = l; holes = []
                } else { holes.append(l) }
            }
            if let o = outer { out.append(Self.keyhole(o, holes: holes)) }
            return out
        case .difference:
            guard let first = g.loops.first else { return [] }
            return [Self.keyhole(first, holes: Array(g.loops.dropFirst()).filter { $0.first.map { GeoMath.polygonContains(first, $0) } ?? false })]
        case .intersection:
            guard var r = g.loops.first else { return [] }
            for l in g.loops.dropFirst() where Self.isConvex(l) { r = Self.clipConvex(r, by: l) }
            return r.count >= 3 ? [r] : []
        }
    }

    // MARK: - 对象

    private func draw(_ obj: GeoObject, out: Out, wMin: Vec2, wMax: Vec2) {
        guard let geo = geometry[obj.id] else { return }
        drawGeometry(geo, of: obj, out: out, wMin: wMin, wMax: wMax)
    }

    private func drawGeometry(_ geo: Geometry, of obj: GeoObject, out: Out, wMin: Vec2, wMax: Vec2) {
        let st = obj.style, vp = viewport
        switch geo {
        case .image:
            out.add("// \(sketch.describe(obj)) \(obj.name) 没有导出：另存图片后用 image(...) 放进来")

        case .axes:
            if case .axes(let spec) = obj.definition { drawAxes(spec, st, out) }

        case .grid:
            guard case .grid(let g) = obj.definition, let plan = AxesPlan.make(g, style: st, viewport: vp) else { break }
            out.add("// \(g.hasAxes ? "坐标轴" : "网格") \(obj.name)")
            let pens = AxesPlan.pens(g, st)
            for (lines, pen) in [(plan.minorGrid, pens.thin), (plan.majorGrid, pens.heavy)] where pen.lineWidth > 0 {
                for l in lines { out.add("line(\(spt(l.a)), \(spt(l.b)), stroke: \(stroke(pen)))") }
            }
            var rest = plan
            (rest.minorGrid, rest.majorGrid) = ([], [])
            if g.hasAxes { drawAxes(rest, st, out) }

        case .fill(let g):
            guard st.fillOpacity > 0 else { break }
            out.add("// \(obj.name)：\(g.op.title)")
            for p in fillPolygons(g) { out.add(polyline(p, st, close: true, fill: fill(st), strokeOn: false)) }

        case .polygon(let pts):
            out.add("// \(obj.name)")
            out.add(polyline(pts, st, close: true, fill: st.fillOpacity > 0 ? fill(st) : nil, strokeOn: st.lineWidth > 0))

        case .circle(let c, let r):
            out.add("circle(\(pt(c)), radius: \(num(r)), fill: \(st.fillOpacity > 0 ? fill(st) : "none"), stroke: \(st.lineWidth > 0 ? stroke(st) : "none")) // \(obj.name)")

        case .line(let l):
            if case .axisLine = obj.definition { return }
            guard st.lineWidth > 0 else { return }
            if l.kind == .vector, let head = SketchRenderer.vectorHead(from: vp.toScreen(l.p), to: vp.toScreen(l.q), width: st.lineWidth, scale: st.arrowSize) {
                out.add("line(\(pt(l.p)), \(spt(head.shaftEnd)), stroke: \(stroke(st))) // \(obj.name)")
                out.add("line(\(head.polygon.map(spt).joined(separator: ", ")), close: true, fill: \(color(st.color)), stroke: none)")
            } else if l.kind == .segment {
                out.add("line(\(pt(l.p)), \(pt(l.q)), stroke: \(stroke(st))) // \(obj.name)")
            } else if let (a, b) = l.clipped(to: wMin, wMax) {
                out.add("line(\(pt(a)), \(pt(b)), stroke: \(stroke(st))) // \(obj.name)")
            }
            if l.kind != .line, l.kind != .ray, st.marks > 0 { ticks(l, st, out) }

        case .point(let p):
            guard st.showDot else { return }
            out.add("circle(\(pt(p)), radius: \(num(st.pointSize / vp.scale)), fill: \(color(st.pointFill(on: sketch.background))), stroke: \(len(1)) + \(color(st.pointOutline))) // \(obj.name)")
            if obj.locked && !st.hollow { out.add("circle(\(pt(p)), radius: \(num(st.pointSize * 0.45 / vp.scale)), fill: white, stroke: none)") }

        case .implicit(let f):
            guard st.lineWidth > 0 else { return }
            out.add("// \(obj.name)")
            for run in f.samples(in: vp.worldMin, vp.worldMax, pixel: 1 / vp.scale) { out.add(polyline(run, st)) }

        case .function(let fg):
            guard st.lineWidth > 0 else { return }
            out.add("// \(obj.name)")
            for run in SketchRenderer.sample(fg, vp) where run.count >= 2 { out.add(polyline(run.map { vp.toWorld($0) }, st)) }
            if case .piecewise(let pw) = fg.form, pw.showEndpoints,
               let range = fg.visibleRange(wMin, wMax) {
                let r = max(3.5, st.lineWidth * 1.25) / vp.scale
                let w = max(1.5, st.lineWidth * 0.85)
                for ep in pw.visibleEndpoints(in: range, variables: fg.variables, map: fg.map) {
                    if ep.closed {
                        out.add("circle(\(pt(ep.point)), radius: \(num(r)), fill: \(color(st.color)), stroke: none)")
                    } else {
                        out.add("circle(\(pt(ep.point)), radius: \(num(r)), fill: white, stroke: \(len(w)) + \(color(st.color)))")
                    }
                }
            }

        case .angle(let a0):
            let a = SketchRenderer.rightAngleShown(a0, st), v = a.vertex, r = a.radius / vp.scale
            let plain = Style(color: st.color, lineWidth: st.lineWidth)
            if a.isRight {
                let s = r * 0.6, u = Vec2(cos(a.start), sin(a.start)), w = Vec2(cos(a.start + a.sweep), sin(a.start + a.sweep))
                let p1 = v + u * s, p3 = v + w * s, p2 = p1 + w * s
                if st.fillOpacity > 0 { out.add(polyline([v, p1, p2, p3], st, close: true, fill: fill(st), strokeOn: false)) }
                out.add(polyline([p1, p2, p3], plain))
                return
            }
            let s = num(a.start * 180 / .pi, 3), d = num(a.sweep * 180 / .pi, 3)
            if st.fillOpacity > 0 {
                out.add("arc(\(pt(v)), start: \(s)deg, delta: \(d)deg, radius: \(num(r)), anchor: \"origin\", mode: \"PIE\", fill: \(fill(st)), stroke: none)")
            }
            for i in 0..<max(1, st.marks) {
                out.add("arc(\(pt(v)), start: \(s)deg, delta: \(d)deg, radius: \(num(r + Double(i) * 3.5 / vp.scale)), anchor: \"origin\", stroke: \(stroke(plain)))")
            }

        case .solid(let g):
            out.add("// \(obj.name)")
            if !g.fill.isEmpty, st.fillOpacity > 0 { out.add(polyline(g.fill, st, close: true, fill: fill(st), strokeOn: false)) }
            let dashHidden: Bool = { if case .solid(let sp) = obj.definition { return sp.dashHidden }; return true }()
            var hs = st
            hs.dash = .dashed
            hs.lineWidth = max(0.5, st.lineWidth * 0.85)
            for s in g.segments where s.visible || dashHidden { out.add("line(\(pt(s.a)), \(pt(s.b)), stroke: \(stroke(s.visible ? st : hs)))") }
            for a in g.arcs where a.visible || dashHidden {
                let n = max(24, Int(limited: abs(a.t1 - a.t0) / (2 * .pi) * 96))
                out.add(polyline((0...n).map { a.point(a.t0 + (a.t1 - a.t0) * Double($0) / Double(n)) }, a.visible ? st : hs))
            }

        case .conic(let k):
            out.add("// \(obj.name)")
            if k.kind == .ellipse {
                let n = 180
                let pts = (0..<n).compactMap { k.point(at: 2 * .pi * Double($0) / Double(n)) }
                out.add(polyline(pts, st, close: true, fill: st.fillOpacity > 0 ? fill(st) : nil, strokeOn: st.lineWidth > 0))
            } else if st.lineWidth > 0 {
                for run in k.samples(in: vp.worldMin, vp.worldMax, count: 500) where run.count >= 2 { out.add(polyline(run, st)) }
            }

        case .arc(let a):
            out.add("arc(\(pt(a.center)), start: \(num(a.start * 180 / .pi, 3))deg, delta: \(num(a.sweep * 180 / .pi, 3))deg, radius: \(num(a.radius)), anchor: \"origin\""
                    + (a.sector ? ", mode: \"PIE\", fill: \(st.fillOpacity > 0 ? fill(st) : "none")" : "")
                    + ", stroke: \(st.lineWidth > 0 ? stroke(st) : "none")) // \(obj.name)")

        case .polyline(let runs):
            guard st.lineWidth > 0 else { return }
            let span = vp.worldMax - vp.worldMin
            for run in PolylineExtent.clip(runs, lo: vp.worldMin - span, hi: vp.worldMax + span) where run.count >= 2 { out.add(polyline(run, st)) }

        case .slider(let sg):
            let (p0, l) = SketchRenderer.sliderTrack(sg, vp)
            let knob = CGPoint(x: p0.x + l * CGFloat(sg.fraction), y: p0.y)
            out.add("// 滑块 \(obj.name)")
            out.add("line(\(spt(p0)), \(spt(CGPoint(x: p0.x + l, y: p0.y))), stroke: \(len(4)) + \(color(RGBA(0.75, 0.75, 0.78))))")
            out.add("line(\(spt(p0)), \(spt(knob)), stroke: \(len(4)) + \(color(st.color)))")
            out.add("circle(\(spt(knob)), radius: \(num(7 / vp.scale)), fill: white, stroke: \(len(2)) + \(color(st.color)))")

        case .ink(let pts):
            guard !pts.isEmpty, st.lineWidth > 0 else { return }
            let hl: Bool = { if case .ink(let s) = obj.definition { return s.highlighter }; return false }()
            var s = st
            s.lineWidth = SketchRenderer.inkStrokeWidth(st, highlighter: hl)
            s.dash = .solid
            if hl { s.color.a *= SketchRenderer.highlighterAlpha }
            if pts.count == 1 {
                out.add("circle(\(pt(pts[0])), radius: \(num(s.lineWidth / 2 / vp.scale)), fill: \(color(s.color)), stroke: none) // \(obj.name)")
            } else {
                out.add(polyline(pts, s) + " // \(obj.name)")
            }

        case .button:
            guard case .button(let spec) = obj.definition else { break }
            let enabled = spec.isEnabled(in: sketch)
            let rect = SketchRenderer.buttonRect(obj, sketch: sketch, active: false, viewport: vp)
            let corner = min(8.0, Double(rect.height) * 0.28)
            let fillCol: RGBA = enabled ? RGBA(1 + (st.color.r - 1) * 0.05, 1 + (st.color.g - 1) * 0.05, 1 + (st.color.b - 1) * 0.05) : RGBA(0.95, 0.95, 0.96)
            let borderCol: RGBA = enabled ? RGBA(st.color.r, st.color.g, st.color.b, st.color.a * 0.45) : RGBA(0.76, 0.76, 0.80)
            let textCol: RGBA = enabled ? st.color : RGBA(0.56, 0.56, 0.60)
            let title = spec.displayTitle(in: sketch, active: false)
            let escaped = title.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "\"", with: "\\\"")
            out.add("// 操作按钮 \(obj.name)")
            out.add("rect(\(spt(CGPoint(x: rect.minX, y: rect.minY))), \(spt(CGPoint(x: rect.maxX, y: rect.maxY))), radius: \(len(corner)), fill: \(color(fillCol)), stroke: \(len(1)) + \(color(borderCol)))")
            let sizeArg = options.documentFontSize ? "" : "size: \(len(max(9, obj.label.fontSize))), "
            out.add("content(\(spt(CGPoint(x: rect.midX, y: rect.midY))), text(\(sizeArg)fill: \(color(textCol)))[\"\(escaped)\"])")

        case .iterationCopies(let ig):
            let copies = ig.visibleCopies
            guard !copies.isEmpty else { break }
            out.iterationCopyCount += copies.count
            out.add("// \(obj.name)（迭代，\(copies.count) 份）")
            let byId = Dictionary(sketch.objects.map { ($0.id, ($0, SketchRenderer.layer(of: $0))) }, uniquingKeysWith: { a, _ in a })
            for layer in 2...4 {
                for copy in copies {
                    for item in copy.items {
                        guard let (srcObj, srcLayer) = byId[item.sourceID], srcLayer == layer else { continue }
                        drawGeometry(item.geometry, of: srcObj, out: out, wMin: wMin, wMax: wMax)
                    }
                }
            }

        case .sequence(let seq):
            drawSequence(seq, of: obj, wMin: wMin, wMax: wMax, out: out)

        case .text, .undefined:
            break
        }
    }

    /// 数列 CeTZ 导出（简单逐点导出）
    private func drawSequence(_ seq: SequenceGeom, of obj: GeoObject, wMin: Vec2, wMax: Vec2, out: Out) {
        let st = obj.style, vp = viewport
        let c = color(st.color)
        let r = max(1.5, st.pointSize) / vp.scale
        out.add("// \(obj.name)：数列（\(seq.plotStyle.title)，共 \(seq.terms.count) 项）")
        if seq.terms.count > SequenceSpec.tikzPointLimit {
            out.longSequenceTerms = max(out.longSequenceTerms, seq.terms.count)
            out.add("// 提示：数列共 \(seq.terms.count) 项，已逐点导出，代码可能较长")
        }

        let plan = SequencePlan.make(seq, object: obj, sketch: sketch, geometry: geometry, viewport: vp)
        if let axes = plan.axes { drawAxes(axes, SequencePlan.axesStyle, out) }

        if let band = seq.limitBand {
            let fillCol = color(SketchRenderer.sequenceLimitBandFill, alpha: 0.14)
            let lineCol = color(SketchRenderer.sequenceLimitLineColor)
            let n0Col = color(SketchRenderer.sequenceN0Color)
            if seq.plotStyle == .numberLine {
                let halfH = 28.0 / max(vp.scale, 1e-6)
                out.add("rect(\(pt(Vec2(band.limit - band.epsilon, -halfH))), \(pt(Vec2(band.limit + band.epsilon, halfH))), fill: \(fillCol), stroke: none)")
                out.add("line(\(pt(Vec2(band.limit, -halfH * 1.25))), \(pt(Vec2(band.limit, halfH * 1.25))), stroke: (paint: \(lineCol), thickness: \(len(1.2)), dash: \"dashed\"))")
                if let n0 = band.n0 {
                    out.add("content(\(pt(Vec2(band.limit, -halfH * 1.45))), text(fill: \(n0Col))[$N_0 = \(n0)$])")
                }
            } else {
                out.add("rect(\(pt(Vec2(wMin.x, band.limit - band.epsilon))), \(pt(Vec2(wMax.x, band.limit + band.epsilon))), fill: \(fillCol), stroke: none)")
                out.add("line(\(pt(Vec2(wMin.x, band.limit))), \(pt(Vec2(wMax.x, band.limit))), stroke: (paint: \(lineCol), thickness: \(len(1.2)), dash: \"dashed\"))")
                if seq.plotStyle != .cobweb, let n0 = band.n0 {
                    out.add("line(\(pt(Vec2(Double(n0), wMin.y))), \(pt(Vec2(Double(n0), wMax.y))), stroke: (paint: \(n0Col), thickness: \(len(1.2)), dash: \"dashed\"))")
                    out.add("content(\(pt(Vec2(Double(n0), band.limit + band.epsilon))), anchor: \"south-west\", text(fill: \(n0Col))[$N_0 = \(n0)$])")
                }
            }
        }

        switch seq.plotStyle {
        case .points, .polyline:
            if seq.plotStyle == .polyline, seq.terms.count >= 2 {
                var ls = st
                ls.lineWidth = max(0.8, st.lineWidth * 0.75)
                out.add(polyline(seq.terms.map { Vec2(Double($0.n), $0.value) }, ls))
            }
            for t in seq.terms {
                out.add("circle(\(pt(Vec2(Double(t.n), t.value))), radius: \(num(r)), fill: \(c), stroke: none)")
            }

        case .bars:
            let fillCol = color(st.color, alpha: 0.30)
            let sw = len(max(0.8, min(1.5, st.lineWidth * 0.8)))
            for t in seq.terms {
                let x = Double(t.n)
                out.add("rect(\(pt(Vec2(x - 0.28, 0))), \(pt(Vec2(x + 0.28, t.value))), fill: \(fillCol), stroke: \(sw) + \(c))")
            }

        case .numberLine:
            let hasXAxis = sketch.objects.contains { o in
                guard !o.hidden, case .axes(let spec) = o.definition else { return false }
                return spec.showXAxis
            }
            if !hasXAxis, plan.clip == nil {
                out.add("line(\(pt(Vec2(wMin.x, 0))), \(pt(Vec2(wMax.x, 0))), stroke: \(len(1)) + \(color(.gray)))")
            }
            for t in seq.terms {
                out.add("circle(\(pt(Vec2(t.value, 0))), radius: \(num(r)), fill: \(c), stroke: none)")
            }

        case .cobweb:
            let diag = LineGeom(p: .zero, q: Vec2(1, 1), kind: .line)
            if let (a, b) = diag.clipped(to: plan.clip?.lo ?? wMin, plan.clip?.hi ?? wMax) {
                out.add("line(\(pt(a)), \(pt(b)), stroke: (paint: \(color(.gray)), thickness: \(len(1.1)), dash: \"dashed\"))")
            }
            if let fn = seq.cobwebFunc {
                for run in SketchRenderer.cobwebCurve(fn, vp, clip: plan.clip) where run.count >= 2 {
                    out.add(polyline(run.map { vp.toWorld($0) }, st))
                }
            }
            if seq.cobwebPoints.count >= 2 {
                let cobCol = SketchRenderer.sequenceSecondaryColor(for: st.color)
                let cobSt = Style(color: cobCol, lineWidth: max(1.1, st.lineWidth * 0.85))
                out.add(polyline(seq.cobwebPoints, cobSt))
                out.add("circle(\(pt(seq.cobwebPoints[0])), radius: \(num(max(3.0, st.pointSize) / vp.scale)), fill: \(color(cobCol)), stroke: none)")
            }
        }

        if seq.showPartialSums, seq.plotStyle != .cobweb, !seq.terms.isEmpty {
            let sumCol = SketchRenderer.sequenceSecondaryColor(for: st.color)
            let sw = len(max(1.3, st.lineWidth * 0.85))
            if seq.plotStyle == .polyline, seq.terms.count >= 2 {
                var sls = Style(color: sumCol, lineWidth: max(0.8, st.lineWidth * 0.7))
                sls.dash = .dashed
                out.add(polyline(seq.terms.map { Vec2(Double($0.n), $0.partialSum) }, sls))
            }
            for t in seq.terms {
                let p = seq.plotStyle == .numberLine ? Vec2(t.partialSum, 0) : Vec2(Double(t.n), t.partialSum)
                out.add("circle(\(pt(p)), radius: \(num(r)), fill: white, stroke: \(sw) + \(color(sumCol)))")
            }
        }

        for g in plan.guides { out.add("line(\(spt(g.a)), \(spt(g.b)), stroke: (paint: \(color(SequencePlan.guideColor)), thickness: \(len(0.8)), dash: \"dashed\"))") }
        for d in plan.dots { out.add("circle(\(spt(d.point)), radius: \(num(3.5 / vp.scale)), fill: \(color(d.color)), stroke: none)") }
        for t in plan.texts { out.add(content(t.latex, at: t.origin, size: t.box, fontSize: t.size, color: t.color, out: out)) }
    }

    private func ticks(_ l: LineGeom, _ st: Style, _ out: Out) {
        let vp = viewport, a = vp.toScreen(l.p), b = vp.toScreen(l.q)
        let L = hypot(b.x - a.x, b.y - a.y)
        guard L > 1 else { return }
        let d = CGPoint(x: (b.x - a.x) / L, y: (b.y - a.y) / L), n = CGPoint(x: -d.y, y: d.x)
        let m = CGPoint(x: (a.x + b.x) / 2, y: (a.y + b.y) / 2), k = min(st.marks, 4)
        var s = st
        s.dash = .solid
        for i in 0..<k {
            let off = (CGFloat(i) - CGFloat(k - 1) / 2) * 4
            let c = CGPoint(x: m.x + d.x * off, y: m.y + d.y * off)
            out.add("line(\(spt(CGPoint(x: c.x - n.x * 5, y: c.y - n.y * 5))), \(spt(CGPoint(x: c.x + n.x * 5, y: c.y + n.y * 5))), stroke: \(stroke(s, width: max(1, st.lineWidth * 0.9))))")
        }
    }

    private func drawAxes(_ spec: AxesSpec, _ st: Style, _ out: Out) {
        guard let plan = AxesPlan.make(spec, style: st, viewport: viewport) else { return }
        out.add("// 坐标轴")
        drawAxes(plan, st, out)
    }

    private func drawAxes(_ plan: AxesPlan, _ st: Style, _ out: Out) {
        let minor = "\(len(0.5)) + \(color(st.color, alpha: 0.07))", major = "\(len(0.6)) + \(color(st.color, alpha: 0.2))"
        for l in plan.minorGrid { out.add("line(\(spt(l.a)), \(spt(l.b)), stroke: \(minor))") }
        for l in plan.majorGrid { out.add("line(\(spt(l.a)), \(spt(l.b)), stroke: \(major))") }
        for c in plan.circles { out.add("circle(\(spt(c.center)), radius: \(num(Double(c.radius) / viewport.scale)), stroke: \(major))") }
        let axis = "\(len(st.lineWidth)) + \(color(st.color))"
        for l in plan.axes + plan.ticks { out.add("line(\(spt(l.a)), \(spt(l.b)), stroke: \(axis))") }
        for a in plan.arrows {
            out.add("line(\(AxesPlan.arrowShape(tip: a.tip, dir: a.dir).map(spt).joined(separator: ", ")), close: true, fill: \(color(st.color)), stroke: none)")
        }
        for t in plan.texts { out.add(content(t.latex, at: t.origin, size: t.box, fontSize: t.size, color: t.color, out: out)) }
    }

    /// 和画布上的标注框同心放置
    private func content(_ latex: String, at origin: CGPoint, size: CGSize, fontSize: Double, color c: RGBA, out: Out) -> String {
        let center = viewport.toWorld(CGPoint(x: origin.x + size.width / 2, y: origin.y + size.height / 2))
        var body = ""
        for seg in LatexRenderer.segments(options.macros.expand(latex)) {
            switch seg {
            case .math(let m):
                let r = LatexToTypst.convert(m)
                for u in r.unknown where !out.unknown.contains(u) { out.unknown.append(u) }
                body += "$" + r.typst + "$"
            case .text(let t):
                body += t.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "#", with: "\\#")
                    .replacingOccurrences(of: "[", with: "\\[").replacingOccurrences(of: "]", with: "\\]")
            }
        }
        let fill = c != SketchRenderer.labelDefault ? ", fill: \(color(c))" : ""
        let sizeArg = options.documentFontSize ? "" : "size: \(num(fontSize * options.factor, 2))pt"
        let textArgs = [sizeArg, fill.isEmpty ? "" : String(fill.dropFirst(2))].filter { !$0.isEmpty }.joined(separator: ", ")
        let inner = textArgs.isEmpty ? "[\(body)]" : "text(\(textArgs))[\(body)]"
        return "content(\(pt(center)), \(inner))"
    }
}
