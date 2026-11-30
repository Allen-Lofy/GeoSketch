import AppKit
import GeoKernel

/// 导出 TikZ：按画布渲染器（SketchRenderer）的同一套几何与尺寸规则生成代码，使编译结果与画布一致。
/// - 坐标用数学坐标；x、y 单位 = 画布缩放 × 比例系数（bp）
/// - 线宽、点的大小、字号、标注偏移等屏幕尺寸都乘以同一个比例系数，整体等比缩放
/// - 有 TikZ 原语的用原语（线段、圆、椭圆、圆弧），其余曲线采样后用 Douglas–Peucker 简化
@MainActor
struct TikZExporter {
    struct Options: Equatable {
        /// 相对画布实际大小的比例（1 = 和 PDF 导出一样大）
        var factor: Double = 0.6
        /// 标注字号跟随文档正文（不写字号命令）
        var documentFontSize = false
    }

    struct Result {
        /// 可粘贴进文档的 tikzpicture
        var code: String
        /// 导言区需要的内容
        var preamble: [String]
        /// 标注里有中文
        var needsCJK: Bool
        /// 图的尺寸（cm）
        var size: CGSize
    }

    let sketch: Sketch
    let geometry: [UUID: Geometry]
    let viewport: Viewport
    /// 导出范围（屏幕坐标）
    let rect: CGRect
    var options = Options()

    private var renderer: SketchRenderer { SketchRenderer(sketch: sketch, geometry: geometry, viewport: viewport) }

    /// 与 PDF 导出相同的裁剪范围
    static func exportRect(_ r: SketchRenderer) -> CGRect? {
        guard let content = r.contentBounds() else { return nil }
        let rect = content.insetBy(dx: -12, dy: -12).intersection(r.viewport.bounds).integral
        return rect.width > 1 && rect.height > 1 ? rect : nil
    }

    // MARK: - 输出缓冲

    private final class Out {
        var lines: [String] = []
        var colors: [RGBA: String] = [:]
        var colorOrder: [(String, RGBA)] = []
        var needsCJK = false
        var needsAmsmath = false
        func add(_ s: String) { lines.append(s) }
    }

    func export() -> Result {
        let out = Out()
        let f = options.factor
        let vp = viewport
        let wMin = vp.toWorld(CGPoint(x: rect.minX, y: rect.minY)), wMax = vp.toWorld(CGPoint(x: rect.maxX, y: rect.maxY))
        let unitBp = vp.scale * f

        // 点的名字 → TikZ 坐标名
        var coordName: [UUID: String] = [:]
        var usedNames = Set<String>()
        var coordLines: [String] = []
        for o in sketch.objects where !o.hidden {
            guard case .point(let p)? = geometry[o.id] else { continue }
            var base = o.name.unicodeScalars.map { s -> String in
                if CharacterSet.alphanumerics.contains(s) && s.isASCII { return String(s) }
                if s == "′" || s == "'" { return "p" }
                return ""
            }.joined()
            if base.isEmpty || base.first!.isNumber { base = "P" + base }
            var name = base, i = 2
            while usedNames.contains(name) { name = "\(base)\(i)"; i += 1 }
            usedNames.insert(name)
            coordName[o.id] = name
            coordLines.append("\\coordinate (\(name)) at \(pt(p));")
        }

        let objs = sketch.objects.filter { !$0.hidden }
        for layer in 0..<4 {
            for obj in objs where SketchRenderer.layer(of: obj.kind) == layer {
                drawObject(obj, out: out, coord: coordName, wMin: wMin, wMax: wMax)
            }
        }
        let context = EvalContext.of(sketch, geometry: geometry)
        var labelLines: [String] = []
        for obj in objs {
            if let l = label(obj, out: out, context: context) { labelLines.append(l) }
        }

        // 组装
        var code: [String] = []
        code.append("% GeoSketch 导出的 TikZ（粘贴到正文；导言区需要的宏包见下方说明）")
        code.append("\\begin{tikzpicture}[x=\(num(unitBp))bp, y=\(num(unitBp))bp, line cap=round, line join=round, inner sep=0pt, outer sep=0pt]")
        for (name, c) in out.colorOrder {
            code.append("\\definecolor{\(name)}{rgb}{\(num(c.r, 4)),\(num(c.g, 4)),\(num(c.b, 4))}")
        }
        code.append("\\clip \(pt(wMin)) rectangle \(pt(wMax));")
        if !coordLines.isEmpty {
            code.append("% 点")
            code += coordLines
        }
        code += out.lines
        if !labelLines.isEmpty {
            code.append("% 标注")
            code += labelLines
        }
        code.append("\\end{tikzpicture}")

        var pre = ["\\usepackage{tikz}"]
        if out.needsAmsmath { pre.append("\\usepackage{amsmath}") }
        if out.needsCJK { pre.append("% 标注含中文：文档需支持中文（例如 \\usepackage{ctex}，或用 ctexart 等文档类）") }
        if !options.documentFontSize {
            pre.append("% 标注用了 \\fontsize 指定字号；pdfLaTeX 下建议加 \\usepackage{lmodern}（任意字号都能缩放）")
        }
        let cm = 2.54 / 72
        return Result(code: code.joined(separator: "\n"), preamble: pre, needsCJK: out.needsCJK,
                      size: CGSize(width: rect.width * f * cm, height: rect.height * f * cm))
    }

    // MARK: - 格式

    private func num(_ v: Double, _ digits: Int = 4) -> String {
        var s = String(format: "%.\(digits)f", v)
        if s.contains(".") {
            while s.hasSuffix("0") { s.removeLast() }
            if s.hasSuffix(".") { s.removeLast() }
        }
        if s == "-0" { s = "0" }
        return s
    }

    private func pt(_ p: Vec2) -> String { "(\(num(p.x)),\(num(p.y)))" }

    /// 屏幕尺寸（点）→ TikZ 长度
    private func bp(_ v: Double) -> String { "\(num(v * options.factor, 3))bp" }

    private func color(_ c: RGBA, _ out: Out) -> String {
        let key = RGBA(c.r, c.g, c.b, 1)
        if let n = out.colors[key] { return n }
        let known: [(String, RGBA)] = [("gsInk", .ink), ("gsBlack", .black), ("gsBlue", .blue), ("gsGray", .gray),
                                       ("gsRed", .red), ("gsBrown", .brown)]
        let name = known.first { $0.1 == key }?.0 ?? "gsColor\(out.colorOrder.count + 1)"
        out.colors[key] = name
        out.colorOrder.append((name, key))
        return name
    }

    /// 和 SketchRenderer.applyDash 相同的虚线样式
    private func dashOption(_ dash: DashStyle, width: Double) -> String? {
        let w = max(1, width / 1.5)
        switch dash {
        case .solid: return nil
        case .dashed: return "dash pattern=on \(bp(6 * w)) off \(bp(4 * w))"
        case .dotted: return "dash pattern=on \(bp(0.01)) off \(bp(3.5 * w))"
        }
    }

    private func strokeOptions(_ st: Style, out: Out, width: Double? = nil, dash: DashStyle? = nil) -> String {
        let w = width ?? st.lineWidth
        var opts = [color(st.color, out), "line width=\(bp(w))"]
        if st.color.a < 1 { opts.append("draw opacity=\(num(st.color.a, 3))") }
        if let d = dashOption(dash ?? st.dash, width: w) { opts.append(d) }
        return opts.joined(separator: ", ")
    }

    private func fillOptions(_ c: RGBA, opacity: Double, out: Out) -> String {
        let a = c.a * opacity
        return "fill=\(color(c, out))" + (a < 1 ? ", fill opacity=\(num(a, 3))" : "")
    }

    // MARK: - 折线（采样曲线）

    /// Douglas–Peucker 简化（屏幕坐标，容差 0.08 点）
    private func simplify(_ pts: [CGPoint], tolerance: CGFloat = 0.08) -> [CGPoint] {
        guard pts.count > 2 else { return pts }
        var keep = [Bool](repeating: false, count: pts.count)
        keep[0] = true; keep[pts.count - 1] = true
        var stack = [(0, pts.count - 1)]
        while let (a, b) = stack.popLast() {
            guard b > a + 1 else { continue }
            let p = pts[a], q = pts[b]
            let dx = q.x - p.x, dy = q.y - p.y, len = max(hypot(dx, dy), 1e-12)
            var best = -1.0, idx = a
            for i in (a + 1)..<b {
                // 首尾重合（闭合的多边形）时没有弦，改用到端点的距离
                let d = len < 1e-9 ? hypot(pts[i].x - p.x, pts[i].y - p.y)
                                   : abs((pts[i].x - p.x) * dy - (pts[i].y - p.y) * dx) / len
                if d > best { best = Double(d); idx = i }
            }
            if best > Double(tolerance) {
                keep[idx] = true
                stack.append((a, idx)); stack.append((idx, b))
            }
        }
        return pts.indices.filter { keep[$0] }.map { pts[$0] }
    }

    private func polyline(_ screen: [CGPoint]) -> String {
        let pts = simplify(screen).map { viewport.toWorld($0) }
        var s = ""
        for (i, p) in pts.enumerated() {
            if i > 0 { s += (i % 6 == 0) ? "\n    -- " : " -- " }
            s += pt(p)
        }
        return s
    }

    private func worldPolyline(_ world: [Vec2]) -> String {
        polyline(world.map { viewport.toScreen($0) })
    }

    // MARK: - 对象

    private func drawObject(_ obj: GeoObject, out: Out, coord: [UUID: String], wMin: Vec2, wMax: Vec2) {
        guard let geo = geometry[obj.id] else { return }
        let st = obj.style
        let vp = viewport
        func ref(_ id: UUID, _ fallback: Vec2) -> String { coord[id].map { "(\($0))" } ?? pt(fallback) }

        switch geo {
        case .axes:
            if case .axes(let spec) = obj.definition { drawAxes(spec, style: st, out: out) }

        case .polygon(let pts):
            var refs = pts.map(pt)
            if case .polygon(let ids) = obj.definition, ids.count == pts.count {
                refs = zip(ids, pts).map { ref($0, $1) }
            }
            // 区域等采样得到的多边形：简化后输出
            let path = (pts.count > 24 ? worldPolyline(pts) : refs.joined(separator: " -- ")) + " -- cycle"
            out.add("% \(obj.name)")
            if st.fillOpacity > 0 { out.add("\\fill[\(fillOptions(st.color, opacity: st.fillOpacity, out: out))] \(path);") }
            if st.lineWidth > 0 { out.add("\\draw[\(strokeOptions(st, out: out))] \(path);") }

        case .circle(let c, let r):
            var center = pt(c)
            if case .circle(let cid, _) = obj.definition { center = ref(cid, c) }
            if case .circleRadius(let cid, _) = obj.definition { center = ref(cid, c) }
            if case .compassCircle(let cid, _, _) = obj.definition { center = ref(cid, c) }
            let path = "\(center) circle[radius=\(num(r))]"
            out.add("% \(obj.name)")
            if st.fillOpacity > 0 { out.add("\\fill[\(fillOptions(st.color, opacity: st.fillOpacity, out: out))] \(path);") }
            if st.lineWidth > 0 { out.add("\\draw[\(strokeOptions(st, out: out))] \(path);") }

        case .line(let l):
            if case .axisLine = obj.definition { return }
            guard st.lineWidth > 0 else { return }
            var path: String?
            if l.kind == .vector, let head = SketchRenderer.vectorHead(from: vp.toScreen(l.p), to: vp.toScreen(l.q),
                                                                       width: st.lineWidth, scale: st.arrowSize) {
                // 向量：杆子 + 填充的箭头（与画布同形）
                var start = pt(l.p)
                if case .lineThrough(let a, _, _) = obj.definition { start = ref(a, l.p) }
                out.add("\\draw[\(strokeOptions(st, out: out))] \(start) -- \(pt(vp.toWorld(head.shaftEnd))); % \(obj.name)")
                out.add("\\fill[\(color(st.color, out))] \(head.polygon.map { pt(vp.toWorld($0)) }.joined(separator: " -- ")) -- cycle;")
                if st.marks > 0 { drawTicks(l, count: st.marks, style: st, out: out) }
                return
            }
            if l.kind == .segment, case .lineThrough(let a, let b, _) = obj.definition {
                path = "\(ref(a, l.p)) -- \(ref(b, l.q))"
            } else {
                let margin = 20 / vp.scale
                if let (a, b) = l.clipped(to: vp.worldMin - Vec2(margin, margin), vp.worldMax + Vec2(margin, margin)) {
                    path = "\(pt(a)) -- \(pt(b))"
                }
            }
            if let path {
                out.add("\\draw[\(strokeOptions(st, out: out))] \(path); % \(obj.name)")
            }
            if l.kind == .segment, st.marks > 0 { drawTicks(l, count: st.marks, style: st, out: out) }

        case .point(let p):
            guard st.showDot else { return }
            let r = st.pointSize
            let name = ref(obj.id, p)
            out.add("\\filldraw[fill=\(color(st.color, out)), draw=\(color(st.color.darker, out)), line width=\(bp(1))] \(name) circle[radius=\(bp(r))];")
            if obj.locked {
                out.add("\\fill[white] \(name) circle[radius=\(bp(r * 0.45))];")
            }

        case .function(let fg):
            guard st.lineWidth > 0 else { return }
            let runs = SketchRenderer.sample(fg, vp)
            out.add("% \(obj.name)" + functionComment(obj))
            for run in runs where run.count >= 2 {
                out.add("\\draw[\(strokeOptions(st, out: out))] \(polyline(run));")
            }

        case .angle(let a):
            drawAngle(a, style: st, out: out)

        case .solid(let g):
            let spec: SolidSpec? = { if case .solid(let sp) = obj.definition { return sp }; return nil }()
            out.add("% \(obj.name)")
            if !g.fill.isEmpty, st.fillOpacity > 0 {
                out.add("\\fill[\(fillOptions(st.color, opacity: st.fillOpacity, out: out))] \(g.fill.map(pt).joined(separator: " -- ")) -- cycle;")
            }
            drawSolid(g, dashHidden: spec?.dashHidden ?? true, style: st, out: out)

        case .conic(let k):
            out.add("% \(obj.name)")
            if k.kind == .ellipse {
                let deg = atan2(k.axis.y, k.axis.x) * 180 / .pi
                let rot = abs(deg) < 1e-9 ? "" : "rotate around={\(num(deg, 3)):\(pt(k.center))}, "
                let path = "\(pt(k.center)) ellipse[x radius=\(num(k.a)), y radius=\(num(k.b))]"
                if st.fillOpacity > 0 { out.add("\\fill[\(rot)\(fillOptions(st.color, opacity: st.fillOpacity, out: out))] \(path);") }
                if st.lineWidth > 0 { out.add("\\draw[\(rot)\(strokeOptions(st, out: out))] \(path);") }
            } else if st.lineWidth > 0 {
                for run in k.samples(in: vp.worldMin, vp.worldMax, count: 500) where run.count >= 2 {
                    out.add("\\draw[\(strokeOptions(st, out: out))] \(worldPolyline(run));")
                }
            }

        case .arc(let a):
            let s = a.start * 180 / .pi, e = (a.start + a.sweep) * 180 / .pi
            let arc = "arc[start angle=\(num(s, 3)), end angle=\(num(e, 3)), radius=\(num(a.radius))]"
            var center = pt(a.center), start = pt(a.startPoint)
            if case .arc(let c, let sid, _, _) = obj.definition {
                center = ref(c, a.center)
                // 起点就是定义里的点（半径由它决定）
                start = ref(sid, a.startPoint)
            }
            out.add("% \(obj.name)")
            if a.sector {
                let path = "\(center) -- \(start) \(arc) -- cycle"
                if st.fillOpacity > 0 { out.add("\\fill[\(fillOptions(st.color, opacity: st.fillOpacity, out: out))] \(path);") }
                if st.lineWidth > 0 { out.add("\\draw[\(strokeOptions(st, out: out))] \(path);") }
            } else if st.lineWidth > 0 {
                out.add("\\draw[\(strokeOptions(st, out: out))] \(start) \(arc);")
            }

        case .polyline(let runs):
            guard st.lineWidth > 0 else { return }
            out.add("% \(obj.name)")
            for run in runs where run.count >= 2 {
                out.add("\\draw[\(strokeOptions(st, out: out))] \(worldPolyline(run));")
            }

        case .slider(let sg):
            drawSlider(sg, name: obj.name, style: st, out: out)

        case .text, .undefined:
            break
        }
    }

    private func functionComment(_ obj: GeoObject) -> String {
        switch obj.definition {
        case .function(let e, _, _): return "：y = \(e)"
        case .parametric(let x, let y, _, _): return "：x = \(x), y = \(y)"
        default: return ""
        }
    }

    private func drawTicks(_ l: LineGeom, count: Int, style st: Style, out: Out) {
        let vp = viewport
        let a = vp.toScreen(l.p), b = vp.toScreen(l.q)
        let len = hypot(b.x - a.x, b.y - a.y)
        guard len > 1 else { return }
        let d = CGPoint(x: (b.x - a.x) / len, y: (b.y - a.y) / len)
        let n = CGPoint(x: -d.y, y: d.x)
        let m = CGPoint(x: (a.x + b.x) / 2, y: (a.y + b.y) / 2)
        let gap: CGFloat = 4, half: CGFloat = 5
        let k = min(count, 4)
        var parts: [String] = []
        for i in 0..<k {
            let off = (CGFloat(i) - CGFloat(k - 1) / 2) * gap
            let c = CGPoint(x: m.x + d.x * off, y: m.y + d.y * off)
            let p = vp.toWorld(CGPoint(x: c.x - n.x * half, y: c.y - n.y * half))
            let q = vp.toWorld(CGPoint(x: c.x + n.x * half, y: c.y + n.y * half))
            parts.append("\(pt(p)) -- \(pt(q))")
        }
        var s = st
        s.dash = .solid
        out.add("\\draw[\(strokeOptions(s, out: out, width: max(1, st.lineWidth * 0.9)))] \(parts.joined(separator: " "));")
    }

    private func drawAngle(_ a: AngleGeom, style st: Style, out: Out) {
        let vp = viewport
        let v = a.vertex
        let r = a.radius / vp.scale     // 屏幕半径 → 世界长度
        let plain = Style(color: st.color, lineWidth: st.lineWidth)
        if a.isRight {
            let s = r * 0.6
            let u = Vec2(cos(a.start), sin(a.start)), w = Vec2(cos(a.start + a.sweep), sin(a.start + a.sweep))
            let p1 = v + u * s, p3 = v + w * s, p2 = p1 + w * s
            if st.fillOpacity > 0 {
                out.add("\\fill[\(fillOptions(st.color, opacity: st.fillOpacity, out: out))] \(pt(v)) -- \(pt(p1)) -- \(pt(p2)) -- \(pt(p3)) -- cycle;")
            }
            out.add("\\draw[\(strokeOptions(plain, out: out))] \(pt(p1)) -- \(pt(p2)) -- \(pt(p3));")
            return
        }
        let s = a.start * 180 / .pi, d = a.sweep * 180 / .pi
        if st.fillOpacity > 0 {
            out.add("\\fill[\(fillOptions(st.color, opacity: st.fillOpacity, out: out))] \(pt(v)) -- \(pt(v + Vec2(cos(a.start), sin(a.start)) * r)) arc[start angle=\(num(s, 3)), delta angle=\(num(d, 3)), radius=\(num(r))] -- cycle;")
        }
        var parts: [String] = []
        for i in 0..<max(1, st.marks) {
            let ri = r + Double(i) * 3.5 / vp.scale
            parts.append("\(pt(v + Vec2(cos(a.start), sin(a.start)) * ri)) arc[start angle=\(num(s, 3)), delta angle=\(num(d, 3)), radius=\(num(ri))]")
        }
        out.add("\\draw[\(strokeOptions(plain, out: out))] \(parts.joined(separator: " "));")
    }

    private func drawSolid(_ g: SolidGeometry, dashHidden: Bool, style st: Style, out: Out) {
        // 首尾相接的线段连成一条路径（和画布一致，虚线才连贯）
        func paths(_ visible: Bool) -> [String] {
            var result: [String] = []
            var cur: [Vec2] = []
            func flush() { if cur.count >= 2 { result.append(cur.count > 8 ? worldPolyline(cur) : cur.map(pt).joined(separator: " -- ")) }; cur = [] }
            // 与画布相同：只有在全部线段的顺序里紧挨着、且首尾相接的同类线段才连成一条路径（虚线相位一致）
            var lastEnd: (Bool, Vec2)?
            for s in g.segments {
                defer { lastEnd = (s.visible, s.b) }
                guard s.visible == visible else { continue }
                if let (v, e) = lastEnd, v == s.visible, e.distance(to: s.a) < 1e-12, !cur.isEmpty {
                    cur.append(s.b)
                } else {
                    flush()
                    cur = [s.a, s.b]
                }
            }
            flush()
            for a in g.arcs where a.visible == visible { result.append(arcPath(a)) }
            return result
        }
        if dashHidden {
            var hs = st
            hs.dash = .dashed
            hs.lineWidth = max(0.5, st.lineWidth * 0.85)
            for p in paths(false) { out.add("\\draw[\(strokeOptions(hs, out: out))] \(p);") }
        }
        for p in paths(true) { out.add("\\draw[\(strokeOptions(st, out: out))] \(p);") }
    }

    /// 椭圆弧：轴对齐时用 TikZ 椭圆弧，否则采样
    private func arcPath(_ a: SolidGeometry.Arc) -> String {
        if abs(a.u.y) < 1e-12 && abs(a.v.x) < 1e-12 {
            let rx = a.u.x, ry = a.v.y
            return "\(pt(a.point(a.t0))) arc[start angle=\(num(a.t0 * 180 / .pi, 3)), end angle=\(num(a.t1 * 180 / .pi, 3)), x radius=\(num(rx)), y radius=\(num(ry))]"
        }
        let n = max(24, Int(abs(a.t1 - a.t0) / (2 * .pi) * 96))
        return worldPolyline((0...n).map { a.point(a.t0 + (a.t1 - a.t0) * Double($0) / Double(n)) })
    }

    private func drawSlider(_ sg: SliderGeom, name: String, style st: Style, out: Out) {
        let vp = viewport
        let (p0, len) = SketchRenderer.sliderTrack(sg, vp)
        let knob = CGPoint(x: p0.x + len * CGFloat(sg.fraction), y: p0.y)
        let w = { (p: CGPoint) in self.pt(vp.toWorld(p)) }
        out.add("% 滑块 \(name)")
        out.add("\\draw[\(color(RGBA(0.75, 0.75, 0.78), out)), line width=\(bp(4))] \(w(p0)) -- \(w(CGPoint(x: p0.x + len, y: p0.y)));")
        out.add("\\draw[\(color(st.color, out)), line width=\(bp(4))] \(w(p0)) -- \(w(knob));")
        out.add("\\filldraw[fill=white, draw=\(color(st.color, out)), line width=\(bp(2))] \(w(knob)) circle[radius=\(bp(7))];")
        let decimals = sg.step > 0 ? max(0, Int(ceil(-log10(sg.step) - 1e-9))) : 2
        let text = "\(name)=\(AxesLayoutFormat.format(sg.value, decimals: min(4, decimals)))"
        let item = LatexRenderer.shared.item(text, size: 14, color: SketchRenderer.labelDefault)
        out.add(node(text, at: CGPoint(x: p0.x, y: p0.y + 10), size: item.size, fontSize: 14, color: SketchRenderer.labelDefault, out: out))
    }

    // MARK: - 坐标轴（与 SketchRenderer.drawAxes 一一对应）

    private func drawAxes(_ spec: AxesSpec, style st: Style, out: Out) {
        let vp = viewport
        let w = vp.size.width, h = vp.size.height
        let step = AxesLayout.step(spec, scale: vp.scale)
        let lo = vp.worldMin, hi = vp.worldMax
        let o = vp.toScreen(.zero)
        let ix = Int(ceil(lo.x / step))...max(Int(ceil(lo.x / step)), Int(floor(hi.x / step)))
        let iy = Int(ceil(lo.y / step))...max(Int(ceil(lo.y / step)), Int(floor(hi.y / step)))
        guard ix.count < 2000, iy.count < 2000 else { return }
        let W = { (p: CGPoint) in self.pt(vp.toWorld(p)) }
        out.add("% 坐标轴")
        if spec.showGrid {
            let minor = step / 5
            if minor * vp.scale >= 9 {
                var lines: [String] = []
                for i in Int(ceil(lo.x / minor))...Int(floor(hi.x / minor)) where i % 5 != 0 {
                    let x = Double(i) * minor
                    lines.append("(\(num(x)),\(num(lo.y))) -- (\(num(x)),\(num(hi.y)))")
                }
                for i in Int(ceil(lo.y / minor))...Int(floor(hi.y / minor)) where i % 5 != 0 {
                    let y = Double(i) * minor
                    lines.append("(\(num(lo.x)),\(num(y))) -- (\(num(hi.x)),\(num(y)))")
                }
                out.add("\\draw[\(color(st.color, out)), draw opacity=\(num(0.07 * st.color.a, 3)), line width=\(bp(0.5))]\n    " + lines.joined(separator: "\n    ") + ";")
            }
            var lines: [String] = []
            for i in ix { let x = Double(i) * step; lines.append("(\(num(x)),\(num(lo.y))) -- (\(num(x)),\(num(hi.y)))") }
            for i in iy { let y = Double(i) * step; lines.append("(\(num(lo.x)),\(num(y))) -- (\(num(hi.x)),\(num(y)))") }
            out.add("\\draw[\(color(st.color, out)), draw opacity=\(num(0.2 * st.color.a, 3)), line width=\(bp(0.6))]\n    " + lines.joined(separator: "\n    ") + ";")
        }
        let c = color(st.color, out)
        let axisStyle = "\(c), line width=\(bp(st.lineWidth))"
        let showX = spec.showXAxis && o.y >= 0 && o.y <= h
        let showY = spec.showYAxis && o.x >= 0 && o.x <= w
        let numColor = RGBA(0.25, 0.25, 0.28)
        let numSize = 12.0
        let tex = LatexRenderer.shared

        func arrow(_ tip: CGPoint, _ dir: CGPoint) {
            let len: CGFloat = 10, half: CGFloat = 4
            let base = CGPoint(x: tip.x - dir.x * len, y: tip.y - dir.y * len)
            let n = CGPoint(x: -dir.y, y: dir.x)
            let pts = [tip, CGPoint(x: base.x + n.x * half, y: base.y + n.y * half),
                       CGPoint(x: base.x + dir.x * 2.5, y: base.y + dir.y * 2.5),
                       CGPoint(x: base.x - n.x * half, y: base.y - n.y * half)]
            out.add("\\fill[\(c)] \(pts.map(W).joined(separator: " -- ")) -- cycle;")
        }

        if showX {
            out.add("\\draw[\(axisStyle)] \(W(CGPoint(x: 0, y: o.y))) -- \(W(CGPoint(x: w - 1, y: o.y)));")
            if spec.showArrows { arrow(CGPoint(x: w - 1, y: o.y), CGPoint(x: 1, y: 0)) }
            var ticks: [String] = []
            for i in ix where i != 0 {
                let x = vp.toScreen(Vec2(Double(i) * step, 0)).x
                guard x < w - 22 else { continue }
                if spec.showTicks { ticks.append("\(W(CGPoint(x: x, y: o.y))) -- \(W(CGPoint(x: x, y: o.y + 4)))") }
                if spec.showNumbers {
                    let s = AxesLayout.format(Double(i) * step)
                    let it = tex.item(s, size: numSize, color: numColor)
                    out.add(node(s, at: CGPoint(x: x - it.size.width / 2, y: o.y - 5 - it.size.height), size: it.size,
                                 fontSize: numSize, color: numColor, out: out))
                }
            }
            if !ticks.isEmpty { out.add("\\draw[\(axisStyle)] \(ticks.joined(separator: " "));") }
            if !spec.xLabel.isEmpty {
                let it = tex.item(spec.xLabel, size: 16, color: st.color)
                out.add(node(spec.xLabel, at: CGPoint(x: w - it.size.width - 6, y: o.y + 8), size: it.size, fontSize: 16, color: st.color, out: out))
            }
        }
        if showY {
            out.add("\\draw[\(axisStyle)] \(W(CGPoint(x: o.x, y: 0))) -- \(W(CGPoint(x: o.x, y: h - 1)));")
            if spec.showArrows { arrow(CGPoint(x: o.x, y: h - 1), CGPoint(x: 0, y: 1)) }
            var ticks: [String] = []
            for i in iy where i != 0 {
                let y = vp.toScreen(Vec2(0, Double(i) * step)).y
                guard y < h - 22 else { continue }
                if spec.showTicks { ticks.append("\(W(CGPoint(x: o.x, y: y))) -- \(W(CGPoint(x: o.x + 4, y: y)))") }
                if spec.showNumbers {
                    let s = AxesLayout.format(Double(i) * step)
                    let it = tex.item(s, size: numSize, color: numColor)
                    out.add(node(s, at: CGPoint(x: o.x - 6 - it.size.width, y: y - it.size.height / 2), size: it.size,
                                 fontSize: numSize, color: numColor, out: out))
                }
            }
            if !ticks.isEmpty { out.add("\\draw[\(axisStyle)] \(ticks.joined(separator: " "));") }
            if !spec.yLabel.isEmpty {
                let it = tex.item(spec.yLabel, size: 16, color: st.color)
                out.add(node(spec.yLabel, at: CGPoint(x: o.x + 8, y: h - it.size.height - 6), size: it.size, fontSize: 16, color: st.color, out: out))
            }
        }
        if showX && spec.showOrigin {
            let originText = showY ? "O" : "0"
            let size = showY ? 14 : numSize
            let it = tex.item(originText, size: size, color: numColor)
            let x = showY ? o.x - 5 - it.size.width : o.x - it.size.width / 2
            out.add(node(originText, at: CGPoint(x: x, y: o.y - 5 - it.size.height), size: it.size, fontSize: size, color: numColor, out: out))
        }
    }

    // MARK: - 标注

    private func label(_ obj: GeoObject, out: Out, context: EvalContext) -> String? {
        guard let (item, origin) = SketchRenderer.labelPlacement(obj, geometry: geometry, viewport: viewport, context: context) else { return nil }
        let isText = obj.kind == .text
        let raw = isText ? (obj.label.text ?? "") : obj.labelLatex
        let latex = DynamicText.substitute(raw, context: context)
        let color = isText ? obj.style.color : (obj.label.color ?? SketchRenderer.labelDefault)
        return node(latex, at: origin, size: item.size, fontSize: obj.label.fontSize, color: color, display: isText, out: out)
    }

    /// 和画布上的标注框同心放置（画布上框的左下角为 origin、大小为 size）
    private func node(_ latex: String, at origin: CGPoint, size: CGSize, fontSize: Double, color c: RGBA,
                      display: Bool = false, out: Out) -> String {
        let center = viewport.toWorld(CGPoint(x: origin.x + size.width / 2, y: origin.y + size.height / 2))
        var opts: [String] = []
        if !options.documentFontSize {
            let ptSize = fontSize * options.factor * 72.27 / 72
            opts.append("font=\\fontsize{\(num(ptSize, 2))}{\(num(ptSize * 1.2, 2))}\\selectfont")
        }
        if c != SketchRenderer.labelDefault { opts.append("text=\(color(c, out))") }
        let content = texContent(latex, display: display, out: out)
        return "\\node\(opts.isEmpty ? "" : "[\(opts.joined(separator: ", "))]") at \(pt(center)) {\(content)};"
    }

    /// 标注的 LaTeX：公式部分放进 $…$，中文部分作为正文（与画布的中英混排规则一致）
    private func texContent(_ latex: String, display: Bool, out: Out) -> String {
        if latex.contains("\\text") || latex.contains("\\operatorname") || latex.contains("\\dfrac") || latex.contains("\\tfrac") {
            out.needsAmsmath = true
        }
        var s = ""
        for seg in LatexRenderer.segments(latex) {
            switch seg {
            case .math(let m):
                s += "$" + (display ? "\\displaystyle " : "") + m + "$"
            case .text(let t):
                out.needsCJK = true
                s += t
            }
        }
        return s
    }
}
