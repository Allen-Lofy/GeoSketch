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
        /// 给 EE 用：图形线宽（毫米）、标签字号（磅），点和坐标轴写成 EE 自己的
        var ee: EE?
        struct EE: Equatable { var line: Double, label: Double }
        /// 标注字号跟随文档正文（不写字号命令）
        var documentFontSize = false
        /// 带上画布底色（白色不画）
        var background = true
        /// 同一次导出使用同一份宏设置。TikZ 写原文，CeTZ 用解析结果。
        let tikzPreamble: String
        let latexMacros: String
        let macros: LatexMacros

        @MainActor init(settings: SettingsStore? = nil) {
            let store = settings ?? SettingsStore.shared
            tikzPreamble = store.value.tikzPreamble
            latexMacros = store.value.latexMacros
            macros = store.macros
        }
    }

    struct Result {
        /// 可粘贴进文档的 tikzpicture
        var code: String
        /// 导言区需要的内容
        var preamble: [String]
        var hasCustomPreamble: Bool
        var documentFontSize: Bool

        /// 普通片段把每行导言区都注释掉，便于直接插入正文。独立文档保留用户原文。
        func tex(standalone: Bool) -> String {
            if !standalone {
                let notes = preamble.map { $0.hasPrefix("%") ? $0 : "% 导言区：" + $0 }
                return notes.joined(separator: "\n") + "\n" + code + "\n"
            }
            var pre = preamble
            if needsCJK { pre.insert("\\usepackage{ctex}", at: 0) }
            if !documentFontSize { pre.append("\\usepackage{lmodern}") }
            return "% 用 \(needsCJK ? "xelatex" : "pdflatex") 编译\n\\documentclass[border=2pt]{standalone}\n"
                + pre.joined(separator: "\n") + "\n\\begin{document}\n" + code + "\n\\end{document}\n"
        }

        /// 标注里有中文
        var needsCJK: Bool
        /// 图的尺寸（cm）
        var size: CGSize
        /// 导出的迭代副本总份数（用于提示代码较长）
        var iterationCopyCount: Int = 0
        /// 逐点导出的长数列项数（> 50 且未能改写为 \foreach 时用于提示）
        var longSequenceTerms: Int = 0
    }

    let sketch: Sketch
    let geometry: [UUID: Geometry]
    let viewport: Viewport
    /// 导出范围（屏幕坐标）
    let rect: CGRect
    var options = Options()
    /// 是否包含手写批注（跟随视图菜单开关）
    var showInk = true
    /// 是否包含操作按钮（默认关，跟随“导出时包含按钮”设置）
    var showButtons = false

    private var renderer: SketchRenderer { SketchRenderer(sketch: sketch, geometry: geometry, viewport: viewport, showInk: showInk, showButtons: showButtons) }

    /// 与 PDF 导出相同的裁剪范围
    static func exportRect(_ r: SketchRenderer) -> CGRect? {
        guard let content = r.contentBounds() else { return nil }
        let rect = content.insetBy(dx: -12, dy: -12).intersection(r.viewport.bounds).integral
        return rect.width > 1 && rect.height > 1 ? rect : nil
    }

    /// 导出 TikZ / CeTZ 窗口用的设置。percent 100 与导出的 PDF 一样大；only：只画这些对象
    static func sheet(_ editor: EditorModel, percent: Double, documentFont: Bool, only: Set<UUID>? = nil) -> TikZExporter? {
        let buttons = editor.settings.value.exportButtons
        let sketch = editor.exportSketch.showing(only: only)
        let r = SketchRenderer(sketch: sketch, geometry: editor.geometry, viewport: editor.viewport, showInk: editor.showInk, showButtons: buttons)
        guard let rect = exportRect(r) else { return nil }
        var opt = Options(settings: editor.settings)
        opt.factor = percent / 100
        opt.documentFontSize = documentFont
        opt.background = editor.settings.value.exportBackground
        return TikZExporter(sketch: sketch, geometry: editor.geometry, viewport: editor.viewport, rect: rect, options: opt, showInk: editor.showInk, showButtons: buttons)
    }
    var cetz: CeTZExporter {
        CeTZExporter(sketch: sketch, geometry: geometry, viewport: viewport, rect: rect, options: options, showInk: showInk, showButtons: showButtons)
    }

    /// EE 的比例独立于普通 TikZ。默认按标准缩放排版（保留可见的数学范围），大小和画板缩放无关；打开“跟随画板缩放”就按现在的缩放排版。两种的点径、文字偏移都不变。
    /// only：只画这些对象（拷贝所选）
    static func eeDrawing(_ editor: EditorModel, documentFont: Bool, only: Set<UUID>? = nil) -> Result? {
        let prefs = editor.prefs
        var vp = editor.viewport
        var opt = Options(settings: editor.settings)
        // 默认每个数学单位的毫米数固定，和画板缩放、TikZ 的比例无关：10 毫米正好是在 EE 里新画的坐标轴的一格
        let standard = ViewState().scale, scale = prefs.eeFollowZoom ? vp.scale : standard, ratio = scale / vp.scale
        vp.size = CGSize(width: vp.size.width * ratio, height: vp.size.height * ratio)
        vp.scale = scale
        opt.factor = prefs.mmPerUnit * 72 / (25.4 * standard)
        opt.ee = .init(line: prefs.wsdLineWidth, label: prefs.eeLabelSize)
        opt.background = prefs.exportBackground
        opt.documentFontSize = documentFont
        let r = SketchRenderer(sketch: editor.exportSketch.showing(only: only), geometry: editor.geometry, viewport: vp, showInk: editor.showInk, showButtons: prefs.exportButtons)
        guard let rect = exportRect(r) else { return nil }
        return TikZExporter(sketch: r.sketch, geometry: r.geometry, viewport: vp, rect: rect, options: opt,
                            showInk: editor.showInk, showButtons: prefs.exportButtons).export()
    }

    // MARK: - 输出缓冲

    private final class Out {
        var lines: [String] = []
        var colors: [RGBA: String] = [:]
        var colorOrder: [(String, RGBA)] = []
        var needsCJK = false
        var needsAmsmath = false
        var needsPatterns = false
        var iterationCopyCount = 0
        var longSequenceTerms = 0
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
                if s.isASCII, s.properties.isAlphabetic || s.properties.numericType != nil { return String(s) }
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

        let bg = sketch.background
        if options.background, bg != .white {
            out.add("% 底色")
            out.add("\\fill[\(fillOptions(Style(color: bg, fillOpacity: 1), out: out))] \(pt(wMin)) rectangle \(pt(wMax));")
        }
        let objs = sketch.objects.filter { !$0.hidden && ($0.kind != .ink || showInk) && ($0.kind != .button || showButtons) }
        for layer in SketchRenderer.layerRange {
            for obj in objs where SketchRenderer.layer(of: obj) == layer {
                drawObject(obj, out: out, coord: coordName, wMin: wMin, wMax: wMax)
            }
        }
        let context = EvalContext.of(sketch, geometry: geometry)
        var labelLines: [String] = []
        let layout = SketchRenderer.autoLayout(sketch: sketch, geometry: geometry, viewport: viewport, context: context)
        for obj in objs {
            for mark in SketchRenderer.polygonLabels(obj, sketch: sketch, geometry: geometry, viewport: viewport) {
                labelLines.append(node(mark.latex, at: mark.rect.origin, size: mark.rect.size, fontSize: obj.label.fontSize,
                                       color: obj.label.color ?? SketchRenderer.labelDefault, out: out))
            }
            if let l = label(obj, out: out, context: context, layout: layout) { labelLines.append(l) }
        }

        // 组装
        var code: [String] = []
        code.append("% GeoSketch 导出的 TikZ（粘贴到正文；导言区需要的宏包见下方说明）")
        code.append("\\begin{tikzpicture}[x=\(num(unitBp))bp, y=\(num(unitBp))bp, line cap=round, line join=round, inner sep=0pt, outer sep=0pt\(options.ee.map { ", ee line=\(num($0.line)), ee label=\(num($0.label))" } ?? "")]")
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
        if out.needsPatterns { pre.append("\\usetikzlibrary{patterns}") }
        if out.needsAmsmath || options.latexMacros.contains("\\DeclareMathOperator") { pre.append("\\usepackage{amsmath}") }
        if out.needsCJK { pre.append("% 标注含中文：文档需支持中文（例如 \\usepackage{ctex}，或用 ctexart 等文档类）") }
        if !options.documentFontSize {
            pre.append("% 标注用了 \\fontsize 指定字号；pdfLaTeX 下建议加 \\usepackage{lmodern}（任意字号都能缩放）")
        }
        let additions = [options.tikzPreamble, options.latexMacros].filter { !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
        for source in additions {
            pre += source.split(omittingEmptySubsequences: false, whereSeparator: \.isNewline).map(String.init)
        }
        let cm = 2.54 / 72
        return Result(code: code.joined(separator: "\n"), preamble: pre, hasCustomPreamble: !additions.isEmpty,
                      documentFontSize: options.documentFontSize, needsCJK: out.needsCJK,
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

    private func fillOptions(_ st: Style, out: Out) -> String {
        let c = st.color
        if let name = Self.tikzPattern(st.pattern) {
            // 图案（patterns 库）：透明度控制线的深浅，和画板上一样
            out.needsPatterns = true
            let a = c.a * Double(SketchRenderer.patternAlpha(st.fillOpacity))
            return "pattern=\(name), pattern color=\(color(c, out))" + (a < 1 ? ", fill opacity=\(num(a, 3))" : "")
        }
        let a = c.a * st.fillOpacity
        return "fill=\(color(c, out))" + (a < 1 ? ", fill opacity=\(num(a, 3))" : "")
    }

    static func tikzPattern(_ p: FillPattern) -> String? {
        switch p {
        case .solid: return nil
        case .hatch: return "north east lines"
        case .backHatch: return "north west lines"
        case .crossHatch: return "crosshatch"
        case .horizontal: return "horizontal lines"
        case .vertical: return "vertical lines"
        case .dots: return "crosshatch dots"
        }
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

    /// EE 不处理 TikZ 的 clip，渐近线附近画面外的采样点会把文档拉得很高。
    /// 按线段裁到可见范围，曲线离开画面再回来时另起一段。
    private func curveRuns(_ runs: [[CGPoint]], _ lo: Vec2, _ hi: Vec2) -> [[CGPoint]] {
        var result: [[CGPoint]] = []
        for run in runs {
            var part: [CGPoint] = []
            func flush() { if part.count > 1 { result.append(part) }; part = [] }
            for (p, q) in zip(run, run.dropFirst()) {
                let l = LineGeom(p: viewport.toWorld(p), q: viewport.toWorld(q), kind: .segment)
                guard let (a, b) = l.clipped(to: lo, hi) else { flush(); continue }
                let start = viewport.toScreen(a)
                if let end = part.last, hypot(end.x - start.x, end.y - start.y) > 1e-6 { flush() }
                if part.isEmpty { part.append(start) }
                part.append(viewport.toScreen(b))
            }
            flush()
        }
        return result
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
        drawGeometry(geo, of: obj, out: out, coord: coord, wMin: wMin, wMax: wMax, isCopy: false)
    }

    private func drawGeometry(_ geo: Geometry, of obj: GeoObject, out: Out, coord: [UUID: String], wMin: Vec2, wMax: Vec2, isCopy: Bool) {
        let st = obj.style
        let vp = viewport
        func ref(_ id: UUID, _ fallback: Vec2) -> String { coord[id].map { "(\($0))" } ?? pt(fallback) }

        switch geo {
        case .image:
            if case .image(let spec) = obj.definition, spec.space != nil,
               let (r, shift) = SpaceFigure.renderer(spec, in: CGRect(from: vp.toScreen(spec.lo), to: vp.toScreen(spec.hi))) {
                func at(_ p: CGPoint) -> String { pt(vp.toWorld(p)) }
                for line in SpaceExportCore.tikzBody(r, prefix: "S\(obj.id.uuidString.prefix(4))-", ee: options.ee == nil ? nil : { self.color($0, out) }, xy: { at(CGPoint(x: $0.x + shift.x, y: $0.y + shift.y)) }) { out.add(line) }
                break
            }
            out.add("% 图片 \(obj.name) 没有导出：需要另存图片，再用 \\includegraphics 放进来")

        case .grid:
            guard case .grid(let g) = obj.definition, let plan = AxesPlan.make(g, style: st, viewport: vp) else { return }
            out.add("% \(g.hasAxes ? "坐标轴" : "网格") \(obj.name)")
            let pens = AxesPlan.pens(g, st)
            for (lines, pen) in [(plan.minorGrid, pens.thin), (plan.majorGrid, pens.heavy)] where !lines.isEmpty && pen.lineWidth > 0 {
                // EE 里整张网格是一个对象，线宽按倍数算
                let group = options.ee == nil ? "" : ", ee group=\(num(st.lineWidth > 0 ? pen.lineWidth / st.lineWidth : 1))"
                out.add("\\draw[\(strokeOptions(pen, out: out))\(group)]" + lines.map { "\n    \(pt(vp.toWorld($0.a))) -- \(pt(vp.toWorld($0.b)))" }.joined() + ";")
            }
            var rest = plan
            (rest.minorGrid, rest.majorGrid) = ([], [])
            if g.hasAxes { drawAxes(rest, g.axesSpec, isFrame: true, style: st, out: out) }

        case .axes:
            guard case .axes(let spec) = obj.definition else { return }
            drawAxes(spec, style: st, out: out)

        case .fill(let f) where f.op == .region:
            guard st.fillOpacity > 0 else { break }
            out.add("% \(obj.name)：填充")
            out.add("\\fill[even odd rule, \(fillOptions(st, out: out))] " + f.loops.map { worldPolyline($0) + " -- cycle" }.joined(separator: " ") + ";")

        case .fill(let f):
            guard st.fillOpacity > 0 else { break }
            // 依次裁剪再填充，任意个图形、相交的也对
            var ids: [UUID?] = f.loops.map { _ in nil }
            if !isCopy, case .fillArea(_, let shapes) = obj.definition, shapes.count == f.loops.count { ids = shapes }
            let frame = "\(pt(wMin)) rectangle \(pt(wMax))"
            func path(_ i: Int) -> String {
                switch ids[i].flatMap({ geometry[$0] }) {
                case .circle(let c, let r)?: return "\(pt(c)) circle[radius=\(num(r))]"
                case .polygon(let p)? where p.count <= 24: return p.map(pt).joined(separator: " -- ") + " -- cycle"
                default: return worldPolyline(f.loops[i]) + " -- cycle"
                }
            }
            out.add("% \(obj.name)：\(f.op.title)")
            out.add("\\begin{scope}[even odd rule]")
            for i in f.loops.indices {
                out.add("  \\clip \(i > 0 && f.op == .difference ? frame + " " : "")\(path(i));")
            }
            out.add("  \\fill[\(fillOptions(st, out: out))] \(frame);")
            out.add("\\end{scope}")

        case .polygon(let pts):
            var refs = pts.map(pt)
            if case .polygon(let ids) = obj.definition, ids.count == pts.count {
                refs = zip(ids, pts).map { ref($0, $1) }
            }
            // 区域等采样得到的多边形：简化后输出
            let path = (pts.count > 24 ? worldPolyline(pts) : refs.joined(separator: " -- ")) + " -- cycle"
            out.add("% \(obj.name)")
            if st.fillOpacity > 0 { out.add("\\fill[\(fillOptions(st, out: out))] \(path);") }
            if st.lineWidth > 0 { out.add("\\draw[\(strokeOptions(st, out: out))] \(path);") }

        case .circle(let c, let r):
            var center = pt(c)
            if case .circle(let cid, _) = obj.definition { center = ref(cid, c) }
            if case .circleRadius(let cid, _) = obj.definition { center = ref(cid, c) }
            if case .compassCircle(let cid, _, _) = obj.definition { center = ref(cid, c) }
            let path = "\(center) circle[radius=\(num(r))]"
            out.add("% \(obj.name)")
            if st.fillOpacity > 0 { out.add("\\fill[\(fillOptions(st, out: out))] \(path);") }
            if st.lineWidth > 0 { out.add("\\draw[\(strokeOptions(st, out: out))] \(path);") }

        case .line(let l):
            if case .axisLine = obj.definition { return }
            if st.lineWidth <= 0 {
                // [改动 2026-12-22] 线宽 0 的线段（只画等长标记，不画线）：线不画，但等长标记要照画
                if l.kind == .segment, st.marks > 0 { drawTicks(l, count: st.marks, style: st, out: out) }
                return
            }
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
            // EE 原生点只有一种颜色。空心或自选外圈用可编辑圆，普通点保留原生点。
            let native = options.ee != nil && !st.hollow && st.pointOutline == .black
            let marker = native ? ", ee point=\(num(r))" : ""
            out.add("\\filldraw[fill=\(color(st.pointFill(on: sketch.background), out)), draw=\(color(st.pointOutline, out)), line width=\(bp(1))\(marker)] \(name) circle[radius=\(bp(r))];")
            if obj.locked, !st.hollow, options.ee == nil {
                out.add("\\fill[white] \(name) circle[radius=\(bp(r * 0.45))];")
            }

        case .implicit(let f):
            guard st.lineWidth > 0 else { return }
            out.add("% \(obj.name)" + functionComment(obj))
            for run in SketchRenderer.sample(f, vp) {
                out.add("\\draw[\(strokeOptions(st, out: out))] \(polyline(run));")
            }

        case .function(let fg):
            guard st.lineWidth > 0 else { return }
            out.add("% \(obj.name)" + functionComment(obj))
            if case .piecewise(let pw) = fg.form {
                drawPiecewise(fg, pw: pw, style: st, wMin: wMin, wMax: wMax, out: out)
            } else {
                let runs = curveRuns(SketchRenderer.sample(fg, vp), wMin, wMax)
                for run in runs where run.count >= 2 {
                    out.add("\\draw[\(strokeOptions(st, out: out))] \(polyline(run));")
                }
            }

        case .angle(let a):
            drawAngle(SketchRenderer.rightAngleShown(a, st), style: st, out: out)

        case .solid(let g):
            let spec: SolidSpec? = { if case .solid(let sp) = obj.definition { return sp }; return nil }()
            out.add("% \(obj.name)")
            if !g.fill.isEmpty, st.fillOpacity > 0 {
                out.add("\\fill[\(fillOptions(st, out: out))] \(g.fill.map(pt).joined(separator: " -- ")) -- cycle;")
            }
            drawSolid(g, dashHidden: spec?.dashHidden ?? true, style: st, out: out)

        case .conic(let k):
            out.add("% \(obj.name)")
            if k.kind == .ellipse {
                let deg = atan2(k.axis.y, k.axis.x) * 180 / .pi
                let rot = abs(deg) < 1e-9 ? "" : "rotate around={\(num(deg, 3)):\(pt(k.center))}, "
                let path = "\(pt(k.center)) ellipse[x radius=\(num(k.a)), y radius=\(num(k.b))]"
                if st.fillOpacity > 0 { out.add("\\fill[\(rot)\(fillOptions(st, out: out))] \(path);") }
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
                if st.fillOpacity > 0 { out.add("\\fill[\(fillOptions(st, out: out))] \(path);") }
                if st.lineWidth > 0 { out.add("\\draw[\(strokeOptions(st, out: out))] \(path);") }
            } else if st.lineWidth > 0 {
                out.add("\\draw[\(strokeOptions(st, out: out))] \(start) \(arc);")
            }

        case .polyline(let runs):
            guard st.lineWidth > 0 else { return }
            out.add("% \(obj.name)")
            // 跑到画面外很远的点不写：LaTeX 的尺寸有上限
            let span = viewport.worldMax - viewport.worldMin
            for run in PolylineExtent.clip(runs, lo: viewport.worldMin - span, hi: viewport.worldMax + span) where run.count >= 2 {
                out.add("\\draw[\(strokeOptions(st, out: out))] \(worldPolyline(run));")
            }

        case .slider(let sg):
            drawSlider(sg, name: obj.name, style: st, out: out)

        case .ink(let pts):
            guard !pts.isEmpty, st.lineWidth > 0 else { return }
            let hl: Bool = { if case .ink(let s) = obj.definition { return s.highlighter }; return false }()
            var s = st
            s.lineWidth = SketchRenderer.inkStrokeWidth(st, highlighter: hl)
            s.dash = .solid
            if hl { s.color.a *= SketchRenderer.highlighterAlpha }
            out.add("% \(obj.name)")
            if pts.count == 1 {
                let op = s.color.a < 1 ? ", fill opacity=\(num(s.color.a, 3))" : ""
                out.add("\\fill[\(color(s.color, out))\(op)] \(pt(pts[0])) circle[radius=\(bp(s.lineWidth / 2))];")
            } else {
                var coords = ""
                for (i, p) in pts.enumerated() {
                    if i > 0 { coords += (i % 6 == 0) ? "\n    " : " " }
                    coords += pt(p)
                }
                out.add("\\draw[\(strokeOptions(s, out: out))] plot[smooth] coordinates {\(coords)};")
            }

        case .button:
            guard case .button(let spec) = obj.definition else { break }
            let enabled = spec.isEnabled(in: sketch)
            let rect = SketchRenderer.buttonRect(obj, sketch: sketch, active: false, viewport: vp)
            let corner = min(8.0, Double(rect.height) * 0.28)
            let p0 = vp.toWorld(CGPoint(x: rect.minX, y: rect.minY))
            let p1 = vp.toWorld(CGPoint(x: rect.maxX, y: rect.maxY))
            let mid = vp.toWorld(CGPoint(x: rect.midX, y: rect.midY))
            let fillCol: RGBA = enabled ? RGBA(1 + (st.color.r - 1) * 0.05, 1 + (st.color.g - 1) * 0.05, 1 + (st.color.b - 1) * 0.05) : RGBA(0.95, 0.95, 0.96)
            let borderCol: RGBA = enabled ? RGBA(st.color.r, st.color.g, st.color.b, st.color.a * 0.45) : RGBA(0.76, 0.76, 0.80)
            let textCol: RGBA = enabled ? st.color : RGBA(0.56, 0.56, 0.60)
            let title = spec.displayTitle(in: sketch, active: false)
            if title.contains(where: { LatexRenderer.isCJK($0) }) { out.needsCJK = true }
            let escaped = title.replacingOccurrences(of: "\\", with: "\\textbackslash ")
                .replacingOccurrences(of: "{", with: "\\{").replacingOccurrences(of: "}", with: "\\}")
                .replacingOccurrences(of: "%", with: "\\%").replacingOccurrences(of: "_", with: "\\_")
                .replacingOccurrences(of: "#", with: "\\#").replacingOccurrences(of: "&", with: "\\&")
            out.add("% 操作按钮 \(obj.name)")
            out.add("\\draw[rounded corners=\(bp(corner)), fill=\(color(fillCol, out)), draw=\(color(borderCol, out)), line width=\(bp(1))] \(pt(p0)) rectangle \(pt(p1));")
            let fs = max(9, obj.label.fontSize) * options.factor
            let fontCmd = options.documentFontSize ? "" : "\\fontsize{\(num(fs, 2))}{\(num(fs * 1.2, 2))}\\selectfont "
            out.add("\\node[text=\(color(textCol, out))] at \(pt(mid)) {\(fontCmd)\(escaped)};")

        case .iterationCopies(let ig):
            let copies = ig.visibleCopies
            guard !copies.isEmpty else { break }
            out.iterationCopyCount += copies.count
            out.add("% \(obj.name)（迭代，\(copies.count) 份）")
            let byId = Dictionary(sketch.objects.map { ($0.id, ($0, SketchRenderer.layer(of: $0))) }, uniquingKeysWith: { a, _ in a })
            for layer in 2...4 {
                for copy in copies {
                    for item in copy.items {
                        guard let (srcObj, srcLayer) = byId[item.sourceID], srcLayer == layer else { continue }
                        drawGeometry(item.geometry, of: srcObj, out: out, coord: [:], wMin: wMin, wMax: wMax, isCopy: true)
                    }
                }
            }

        case .sequence(let seq):
            drawSequence(seq, of: obj, wMin: wMin, wMax: wMax, out: out)

        case .text, .undefined:
            break
        }
    }

    private func functionComment(_ obj: GeoObject) -> String {
        switch obj.definition {
        case .function(let e, _, _): return "：y = \(e)"
        case .piecewise(let spec):
            let p = spec.periodInterval
            return p.isEmpty ? "：分段函数（\(spec.pieces.count) 段）" : "：分段函数（\(spec.pieces.count) 段，周期区间 \(p)）"
        case .parametric(let x, let y, _, _): return "：x = \(x), y = \(y)"
        case .implicit(let e, _): return "：\(e)"
        case .polarCurve(let e, _, _): return "：r = \(e)"
        default: return ""
        }
    }

    /// 分段函数导出：每段尽量用 \draw[..., domain=a:b, samples=N] plot (\x, {...});；
    /// 遇不支持 PGF 的表达式或段内间断时回退为采样折线；最后画实心 / 空心端点。
    private func drawPiecewise(_ fg: FunctionGeom, pw: PiecewiseGeom, style st: Style, wMin: Vec2, wMax: Vec2, out: Out) {
        let vp = viewport
        guard let range = fg.visibleRange(wMin, wMax) else { return }
        if fg.isGraph {
            let segs = pw.visibleSegments(in: range)
            let h = vp.size.height
            for seg in segs {
                let a = max(seg.lo ?? range.lowerBound, range.lowerBound)
                let b = min(seg.hi ?? range.upperBound, range.upperBound)
                guard b > a + 1e-12 else { continue }
                if let pgf = Self.tikzExpr(seg.expr, shift: seg.shift, variables: fg.variables),
                   Self.isCleanOnSegment(fg, seg, a: a, b: b, viewport: vp) {
                    let samples = max(25, min(120, Int(limited: ((b - a) * vp.scale / 3).rounded(.up))))
                    out.add("\\draw[\(strokeOptions(st, out: out)), domain=\(num(a)):\(num(b)), samples=\(samples)] plot (\\x, {\(pgf)});")
                } else {
                    // 回退：按本段单独采样输出折线
                    let eval: (Double) -> Vec2? = { fg.piecewiseSegmentPoint(seg, at: $0) }
                    let steps = min(2000, max(2, Int(limited: (b - a) * vp.scale / 4)))
                    var cur: [CGPoint] = []
                    func flush() {
                        if cur.count >= 2 { out.add("\\draw[\(strokeOptions(st, out: out))] \(polyline(cur));") }
                        cur = []
                    }
                    for s in SketchRenderer.adaptive(a, b, steps: steps, visible: vp.bounds, eval, screen: { vp.toScreen($0) }) {
                        guard let p = s.p else { flush(); continue }
                        let sp = vp.toScreen(p)
                        if let last = cur.last, abs(sp.y - last.y) > h * 1.5 { flush() }
                        cur.append(sp)
                    }
                    flush()
                }
            }
        } else {
            for run in SketchRenderer.sample(fg, vp) where run.count >= 2 {
                out.add("\\draw[\(strokeOptions(st, out: out))] \(polyline(run));")
            }
        }
        if pw.showEndpoints {
            let r = max(3.5, st.lineWidth * 1.25)
            let w = max(1.5, st.lineWidth * 0.85)
            let c = color(st.color, out)
            for ep in pw.visibleEndpoints(in: range, variables: fg.variables, map: fg.map) {
                if ep.closed {
                    out.add("\\fill[\(c)] \(pt(ep.point)) circle[radius=\(bp(r))];")
                } else {
                    out.add("\\draw[fill=white, draw=\(c), line width=\(bp(w))] \(pt(ep.point)) circle[radius=\(bp(r))];")
                }
            }
        }
    }

    /// 检查段内是否处处有限且无渐近线/大跳跃（确保 TikZ plot 不会除零或拉出竖线）
    private static func isCleanOnSegment(_ fg: FunctionGeom, _ seg: PiecewiseGeom.Segment, a: Double, b: Double, viewport vp: Viewport) -> Bool {
        let n = 48
        var prevY: Double?
        let maxJump = Double(vp.size.height) * 1.5 / max(vp.scale, 1e-6)
        for i in 0...n {
            let x = a + (b - a) * Double(i) / Double(n)
            guard let p = fg.piecewiseSegmentPoint(seg, at: x), abs(p.y) < 1e4 else { return false }
            if let py = prevY, abs(p.y - py) > maxJump { return false }
            prevY = p.y
        }
        return true
    }

    /// 数列导出：项数 ≤ 50 时逐点写；> 50 时通项尽量用 \foreach，否则逐点并给提示
    private func drawSequence(_ seq: SequenceGeom, of obj: GeoObject, wMin: Vec2, wMax: Vec2, out: Out) {
        let st = obj.style
        let c = color(st.color, out)
        let r = max(1.5, st.pointSize)
        out.add("% \(obj.name)：数列（\(seq.plotStyle.title)，共 \(seq.terms.count) 项）")

        let plan = SequencePlan.make(seq, object: obj, sketch: sketch, geometry: geometry, viewport: viewport)
        if let axes = plan.axes { drawAxes(axes, style: SequencePlan.axesStyle, out: out) }

        // 1. 极限带
        if let band = seq.limitBand {
            let fillCol = color(SketchRenderer.sequenceLimitBandFill, out)
            let lineCol = color(SketchRenderer.sequenceLimitLineColor, out)
            let n0Col = color(SketchRenderer.sequenceN0Color, out)
            if seq.plotStyle == .numberLine {
                let halfH = 28.0 / max(viewport.scale, 1e-6)
                out.add("\\fill[\(fillCol), fill opacity=0.14] \(pt(Vec2(band.limit - band.epsilon, -halfH))) rectangle \(pt(Vec2(band.limit + band.epsilon, halfH)));")
                out.add("\\draw[\(lineCol), dashed, line width=\(bp(1.2))] \(pt(Vec2(band.limit, -halfH * 1.25))) -- \(pt(Vec2(band.limit, halfH * 1.25)));")
                if let n0 = band.n0 {
                    out.add("\\node[\(n0Col)] at \(pt(Vec2(band.limit, -halfH * 1.45))) {$N_0=\(n0)$};")
                }
            } else {
                out.add("\\fill[\(fillCol), fill opacity=0.14] \(pt(Vec2(wMin.x, band.limit - band.epsilon))) rectangle \(pt(Vec2(wMax.x, band.limit + band.epsilon)));")
                out.add("\\draw[\(lineCol), dashed, line width=\(bp(1.2))] \(pt(Vec2(wMin.x, band.limit))) -- \(pt(Vec2(wMax.x, band.limit)));")
                if seq.plotStyle != .cobweb, let n0 = band.n0 {
                    out.add("\\draw[\(n0Col), dashed, line width=\(bp(1.2))] \(pt(Vec2(Double(n0), wMin.y))) -- \(pt(Vec2(Double(n0), wMax.y)));")
                    out.add("\\node[\(n0Col), anchor=south west] at \(pt(Vec2(Double(n0), band.limit + band.epsilon))) {$N_0=\(n0)$};")
                }
            }
        }

        let many = seq.terms.count > SequenceSpec.tikzPointLimit
        let contiguous: Bool = {
            guard let first = seq.terms.first, let last = seq.terms.last else { return false }
            return seq.terms.count == last.n - first.n + 1
        }()
        let foreachPgf: String? = (many && seq.mode == .explicit && contiguous)
            ? seq.explicitExpr.flatMap { Self.tikzExpr($0, shift: 0, variables: seq.variables, variable: "n", atom: "\\n") }
            : nil

        // 2. 主图形
        switch seq.plotStyle {
        case .points, .polyline:
            if let pgf = foreachPgf, let first = seq.terms.first, let last = seq.terms.last {
                if seq.plotStyle == .polyline {
                    var ls = st
                    ls.lineWidth = max(0.8, st.lineWidth * 0.75)
                    out.add("\\draw[\(strokeOptions(ls, out: out)), domain=\(first.n):\(last.n), samples=\(seq.terms.count)] plot (\\x, {\(Self.tikzExpr(seq.explicitExpr!, shift: 0, variables: seq.variables, variable: "n", atom: "\\x") ?? pgf)});")
                }
                out.add("\\foreach \\n in {\(first.n),...,\(last.n)} {")
                out.add("  \\fill[\(c)] (\\n, {\(pgf)}) circle[radius=\(bp(r))];")
                out.add("}")
            } else {
                if many {
                    out.longSequenceTerms = max(out.longSequenceTerms, seq.terms.count)
                    out.add("% 提示：数列共 \(seq.terms.count) 项，未能改写为 \\foreach，已逐点导出，代码可能较长")
                }
                if seq.plotStyle == .polyline, seq.terms.count >= 2 {
                    var ls = st
                    ls.lineWidth = max(0.8, st.lineWidth * 0.75)
                    let pts = seq.terms.map { pt(Vec2(Double($0.n), $0.value)) }
                    out.add("\\draw[\(strokeOptions(ls, out: out))] \(pts.joined(separator: " -- "));")
                }
                for t in seq.terms {
                    out.add("\\fill[\(c)] \(pt(Vec2(Double(t.n), t.value))) circle[radius=\(bp(r))];")
                }
            }

        case .bars:
            let barW = max(0.8, min(1.5, st.lineWidth * 0.8))
            if let pgf = foreachPgf, let first = seq.terms.first, let last = seq.terms.last {
                out.add("\\foreach \\n in {\(first.n),...,\(last.n)} {")
                out.add("  \\filldraw[fill=\(c), fill opacity=0.3, draw=\(c), line width=\(bp(barW))] ({\\n-0.28}, 0) rectangle ({\\n+0.28}, {\(pgf)});")
                out.add("}")
            } else {
                if many {
                    out.longSequenceTerms = max(out.longSequenceTerms, seq.terms.count)
                    out.add("% 提示：数列共 \(seq.terms.count) 项，已逐条导出，代码可能较长")
                }
                for t in seq.terms {
                    let x = Double(t.n)
                    out.add("\\filldraw[fill=\(c), fill opacity=0.3, draw=\(c), line width=\(bp(barW))] \(pt(Vec2(x - 0.28, 0))) rectangle \(pt(Vec2(x + 0.28, t.value)));")
                }
            }

        case .numberLine:
            let hasXAxis = sketch.objects.contains { o in
                guard !o.hidden, case .axes(let spec) = o.definition else { return false }
                return spec.showXAxis
            }
            if !hasXAxis, plan.clip == nil {
                out.add("\\draw[\(color(.gray, out)), line width=\(bp(1))] \(pt(Vec2(wMin.x, 0))) -- \(pt(Vec2(wMax.x, 0)));")
            }
            if let pgf = foreachPgf, let first = seq.terms.first, let last = seq.terms.last {
                out.add("\\foreach \\n in {\(first.n),...,\(last.n)} {")
                out.add("  \\fill[\(c)] ({\(pgf)}, 0) circle[radius=\(bp(r))];")
                out.add("}")
            } else {
                if many {
                    out.longSequenceTerms = max(out.longSequenceTerms, seq.terms.count)
                    out.add("% 提示：数列共 \(seq.terms.count) 项，已逐点导出，代码可能较长")
                }
                for t in seq.terms {
                    out.add("\\fill[\(c)] \(pt(Vec2(t.value, 0))) circle[radius=\(bp(r))];")
                }
            }

        case .cobweb:
            let diag = LineGeom(p: .zero, q: Vec2(1, 1), kind: .line)
            if let (a, b) = diag.clipped(to: plan.clip?.lo ?? wMin, plan.clip?.hi ?? wMax) {
                out.add("\\draw[\(color(.gray, out)), dashed, line width=\(bp(1.1))] \(pt(a)) -- \(pt(b));")
            }
            if let fn = seq.cobwebFunc {
                for run in SketchRenderer.cobwebCurve(fn, viewport, clip: plan.clip) where run.count >= 2 {
                    out.add("\\draw[\(strokeOptions(st, out: out))] \(polyline(run));")
                }
            }
            if seq.cobwebPoints.count >= 2 {
                if many {
                    out.longSequenceTerms = max(out.longSequenceTerms, seq.terms.count)
                    out.add("% 提示：蛛网图共 \(seq.terms.count) 项，折线顶点较多")
                }
                let cobCol = SketchRenderer.sequenceSecondaryColor(for: st.color)
                let cobSt = Style(color: cobCol, lineWidth: max(1.1, st.lineWidth * 0.85))
                let pts = seq.cobwebPoints.map(pt)
                out.add("\\draw[\(strokeOptions(cobSt, out: out))] \(pts.joined(separator: " -- "));")
                out.add("\\fill[\(color(cobCol, out))] \(pt(seq.cobwebPoints[0])) circle[radius=\(bp(max(3.0, st.pointSize)))];")
            }
        }

        // 3. 前 n 项和 Sₙ 空心点
        if seq.showPartialSums, seq.plotStyle != .cobweb, !seq.terms.isEmpty {
            let sumCol = color(SketchRenderer.sequenceSecondaryColor(for: st.color), out)
            let sw = max(1.3, st.lineWidth * 0.85)
            if many {
                out.longSequenceTerms = max(out.longSequenceTerms, seq.terms.count)
                out.add("% 提示：前 n 项和 S_n 共 \(seq.terms.count) 项，已逐点导出")
            }
            if seq.plotStyle == .polyline, seq.terms.count >= 2 {
                let pts = seq.terms.map { pt(Vec2(Double($0.n), $0.partialSum)) }
                out.add("\\draw[\(sumCol), dashed, line width=\(bp(max(0.8, st.lineWidth * 0.7)))] \(pts.joined(separator: " -- "));")
            }
            for t in seq.terms {
                let p = seq.plotStyle == .numberLine ? Vec2(t.partialSum, 0) : Vec2(Double(t.n), t.partialSum)
                out.add("\\draw[fill=white, draw=\(sumCol), line width=\(bp(sw))] \(pt(p)) circle[radius=\(bp(r))];")
            }
        }

        // 4. 图上标注
        let W = { (p: CGPoint) in self.pt(self.viewport.toWorld(p)) }
        for g in plan.guides { out.add("\\draw[\(color(SequencePlan.guideColor, out)), densely dashed, line width=\(bp(0.8))] \(W(g.a)) -- \(W(g.b));") }
        for d in plan.dots { out.add("\\fill[\(color(d.color, out))] \(W(d.point)) circle[radius=\(bp(3.5))];") }
        for t in plan.texts { out.add(node(t.latex, at: t.origin, size: t.box, fontSize: t.size, color: t.color, out: out)) }
    }

    /// 把 Expr 转成 PGF/TikZ plot / \foreach 可求值的数学表达式；不支持的运算返回 nil
    static func tikzExpr(_ expr: Expr, shift: Double, variables: [String: Double], variable: String = "x", atom: String? = nil) -> String? {
        let expr = expr.splittingNames { $0 == variable || variables[$0] != nil }
        func fmt(_ v: Double) -> String {
            var s = String(format: "%.6f", v)
            if s.contains(".") {
                while s.hasSuffix("0") { s.removeLast() }
                if s.hasSuffix(".") { s.removeLast() }
            }
            return s == "-0" ? "0" : s
        }
        let xAtom: String = {
            if let atom { return atom }
            if abs(shift) < 1e-12 { return "\\x" }
            return shift > 0 ? "(\\x-\(fmt(shift)))" : "(\\x+\(fmt(-shift)))"
        }()
        func convert(_ e: Expr) -> String? {
            switch e {
            case .number(let v):
                guard v.isFinite else { return nil }
                return v < 0 ? "(\(fmt(v)))" : fmt(v)
            case .variable(let name):
                if name == variable { return xAtom }
                if name == "pi" { return "pi" }
                if name == "e" { return "e" }
                if let v = variables[name], v.isFinite { return v < 0 ? "(\(fmt(v)))" : fmt(v) }
                // 隐式连乘（例如 ax、kx、an）
                if name.count > 1 {
                    var factors: [String] = []
                    for ch in name {
                        let s = String(ch)
                        if s == variable { factors.append(xAtom) }
                        else if s == "e" { factors.append("e") }
                        else if let v = variables[s], v.isFinite { factors.append(v < 0 ? "(\(fmt(v)))" : fmt(v)) }
                        else { return nil }
                    }
                    return "(" + factors.joined(separator: "*") + ")"
                }
                return nil
            case .negate(let a):
                guard let s = convert(a) else { return nil }
                return "(-\(s))"
            case .binary(let op, let l, let r):
                if op == "^", case .call(let fn, let args) = l, args.count == 1, !ExprParser.isBuiltinFunction(fn) {
                    guard let fs = convert(.variable(fn)), let us = convert(args[0]), let rs = convert(r) else { return nil }
                    return "(\(fs)*((\(us))^(\(rs))))"
                }
                guard let ls = convert(l), let rs = convert(r) else { return nil }
                switch op {
                case "+", "-": return "(\(ls)\(op)\(rs))"
                case "*": return "(\(ls)*\(rs))"
                case "/": return "(\(ls)/\(rs))"
                case "^": return "((\(ls))^(\(rs)))"
                case "%": return "mod(\(ls),\(rs))"
                default: return nil
                }
            case .call(let fn, let args):
                let cs = args.compactMap(convert)
                guard cs.count == args.count else { return nil }
                switch fn {
                case "sin", "cos", "tan":
                    guard cs.count == 1 else { return nil }
                    return "\(fn)((\(cs[0])) r)"
                case "cot":
                    guard cs.count == 1 else { return nil }
                    return "cot((\(cs[0])) r)"
                case "sec":
                    guard cs.count == 1 else { return nil }
                    return "(1/cos((\(cs[0])) r))"
                case "csc":
                    guard cs.count == 1 else { return nil }
                    return "(1/sin((\(cs[0])) r))"
                case "asin", "arcsin":
                    guard cs.count == 1 else { return nil }
                    return "(asin(\(cs[0]))*pi/180)"
                case "acos", "arccos":
                    guard cs.count == 1 else { return nil }
                    return "(acos(\(cs[0]))*pi/180)"
                case "atan", "arctan":
                    guard cs.count == 1 else { return nil }
                    return "(atan(\(cs[0]))*pi/180)"
                case "sinh", "cosh", "tanh", "sqrt", "abs", "exp", "ln", "floor", "ceil", "round":
                    guard cs.count == 1 else { return nil }
                    return "\(fn)(\(cs[0]))"
                case "lg" where cs.count == 1, "log" where cs.count == 1:
                    return "log10(\(cs[0]))"
                case "log" where cs.count == 2:
                    return "(ln(\(cs[1]))/ln(\(cs[0])))"
                case "mod" where cs.count == 2:
                    return "mod(\(cs[0]),\(cs[1]))"
                case "min" where cs.count == 2, "max" where cs.count == 2:
                    return "\(fn)(\(cs[0]),\(cs[1]))"
                case "x" where cs.count == 1:
                    return "(\(xAtom)*(\(cs[0])))"
                default:
                    if cs.count == 1, !ExprParser.isBuiltinFunction(fn), let fs = convert(.variable(fn)) {
                        return "(\(fs)*(\(cs[0])))"
                    }
                    return nil
                }
            case .integral:
                return nil
            }
        }
        return convert(expr)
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
                out.add("\\fill[\(fillOptions(st, out: out))] \(pt(v)) -- \(pt(p1)) -- \(pt(p2)) -- \(pt(p3)) -- cycle;")
            }
            out.add("\\draw[\(strokeOptions(plain, out: out))] \(pt(p1)) -- \(pt(p2)) -- \(pt(p3));")
            return
        }
        let s = a.start * 180 / .pi, d = a.sweep * 180 / .pi
        if st.fillOpacity > 0 {
            out.add("\\fill[\(fillOptions(st, out: out))] \(pt(v)) -- \(pt(v + Vec2(cos(a.start), sin(a.start)) * r)) arc[start angle=\(num(s, 3)), delta angle=\(num(d, 3)), radius=\(num(r))] -- cycle;")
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
        let n = max(24, Int(limited: abs(a.t1 - a.t0) / (2 * .pi) * 96))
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
        let decimals = sg.step > 0 ? max(0, Int(limited: ceil(-log10(sg.step) - 1e-9))) : 2
        let text = "\(name)=\(AxesLayoutFormat.format(sg.value, decimals: min(4, decimals)))"
        let item = LatexRenderer.shared.item(text, size: 14, color: SketchRenderer.labelDefault)
        out.add(node(text, at: CGPoint(x: p0.x, y: p0.y + 10), size: item.size, fontSize: 14, color: SketchRenderer.labelDefault, out: out))
    }

    // MARK: - 坐标轴（和画布共用 AxesPlan）

    /// 换成 EE 自带的坐标轴。一格多长写在里面，所以大小怎么变，点的坐标都对得上刻度。
    /// EE 只会标整数，两端的刻度也会藏掉：它画不了的留在 plan 里照常画
    private func eeAxes(_ plan: inout AxesPlan, _ spec: AxesSpec, isFrame: Bool, style st: Style, out: Out) {
        guard let ee = options.ee, !spec.polar, plan.axes.count == 2 else { return }
        let h = plan.axes[0], v = plan.axes[1], o = CGPoint(x: v.a.x, y: h.a.y)
        guard h.a.x <= o.x, o.x <= h.b.x, v.a.y <= o.y, o.y <= v.b.y else { return }
        /// 1 像素、1 个数学单位是多少毫米
        let px = options.factor * 25.4 / 72, unit = viewport.scale * px
        func fits(_ step: Double) -> Bool { (1...100).contains(step * unit) }
        func vertical(_ l: AxesPlan.Line) -> Bool { l.a.x == l.b.x }
        /// EE 不画离起点 2.5 毫米、离箭头 5 毫米以内的刻度
        func hidden(_ l: AxesPlan.Line) -> Bool {
            let (from, to) = vertical(l) ? (l.a.x - h.a.x, h.b.x - l.a.x) : (l.a.y - v.a.y, v.b.y - l.a.y)
            return Double(from) * px < 2.501 || Double(to) * px < 5.001
        }

        var steps = [AxesLayout.xStep(spec, scale: viewport.scale), AxesLayout.yStep(spec, scale: viewport.scale)]
        let numbers = plan.texts.filter { $0.part == nil }
        /// EE 里的数字有多宽、多高（毫米）；太挤时照画板上的隔几个写一个
        let digits = Double(numbers.map(\.latex.count).max() ?? 0), size = ee.label * 25.4 / 72
        let exact = steps.allSatisfy { fits($0) && abs(($0 * 10000).rounded() - $0 * 10000) < 1e-6 && $0 <= 100000 }
        let ticks = exact && !plan.ticks.isEmpty && (numbers.isEmpty || numbers.count == plan.ticks.count && numbers.allSatisfy { Int($0.latex) != nil }
            && steps[0] * unit > (0.55 * digits + 0.4) * size && steps[1] * unit > 1.1 * size)
        var opts = [color(st.color, out)]
        if ticks {
            opts.append("ticks=1")
            if !numbers.isEmpty { opts.append("numbers=1") }
            // 有限的网格画到边上，EE 的只到最外面的刻度：差一条就自己画
            if !plan.majorGrid.isEmpty, !plan.majorGrid.contains(where: { (vertical($0) ? spec.xFinite : spec.yFinite) && hidden($0) }) {
                func pale(_ a: Double) -> String {
                    func mix(_ c: Double) -> Double { 1 + (c - 1) * a * st.color.a }
                    return color(RGBA(mix(st.color.r), mix(st.color.g), mix(st.color.b)), out)
                }
                opts.append("grid=\(pale(0.2))")
                if !plan.minorGrid.isEmpty { opts.append("minor=\(pale(0.07))") }
                (plan.majorGrid, plan.minorGrid) = ([], [])
            }
            // 画到边上的轴少一个刻度没关系，有限的轴两端要有数字
            let own = plan.ticks.indices.filter { (vertical(plan.ticks[$0]) ? spec.xFinite : spec.yFinite) && hidden(plan.ticks[$0]) }
            plan.texts = plan.texts.filter { $0.part != nil } + (numbers.isEmpty ? [] : own.map { numbers[$0] })
            plan.ticks = own.map { plan.ticks[$0] }
        } else if !exact {
            guard let one = [1.0, 10, 100, 1000, 0.1, 0.01, 0.001].first(where: fits) else { return }
            steps = [one, one]
        }
        opts += ["xstep=\(num(steps[0]))", "ystep=\(num(steps[1]))"]
        if isFrame { opts.append("frame=1") }
        if plan.arrows.count == 2 { opts.append("arrows=1"); plan.arrows = [] }
        // 没有拖动、没改字号的 O、x、y 也交给 EE
        var names = ["", "", ""]
        plan.texts.removeAll { t in
            guard let part = t.part, spec[style: part] == AxisTextStyle(), !t.latex.contains(where: { "|;%".contains($0) }) else { return false }
            names[part == .origin ? 0 : part == .x ? 1 : 2] = t.latex
            return true
        }
        plan.axes = []
        let at = [o, CGPoint(x: h.a.x, y: v.a.y), CGPoint(x: h.b.x, y: v.b.y)].map { pt(viewport.toWorld($0)) }.joined(separator: " ")
        out.add("\\eeaxes[\(opts.joined(separator: ", "))] \(at) \(names.map { "{\($0)}" }.joined(separator: "|"));")
    }

    private func drawAxes(_ whole: AxesSpec, style st: Style, out: Out) {
        var spec = whole
        if options.ee != nil, !spec.polar, viewport.scale * options.factor * 25.4 / 72 <= 100 {
            // 放大以后自动的刻度会到 0.5、0.2，EE 的小数很难看：没有指定间距的按整数标
            if spec.tickStep <= 0, AxesLayout.xStep(spec, scale: viewport.scale) < 1 { spec.setStep(axis: 0, 1, "") }
            if spec.yTickStep <= 0, AxesLayout.yStep(spec, scale: viewport.scale) < 1 { spec.setStep(axis: 1, 1, "") }
        }
        guard let plan = AxesPlan.make(spec, style: st, viewport: viewport) else { return }
        out.add("% 坐标轴")
        drawAxes(plan, spec, style: st, out: out)
    }

    private func drawAxes(_ whole: AxesPlan, _ spec: AxesSpec, isFrame: Bool = false, style st: Style, out: Out) {
        var plan = whole
        eeAxes(&plan, spec, isFrame: isFrame, style: st, out: out)
        let W = { (p: CGPoint) in self.pt(self.viewport.toWorld(p)) }
        func draw(_ ls: [AxesPlan.Line], _ options: String, separator: String = " ", group: Double? = nil) {
            guard !ls.isEmpty else { return }
            let group = self.options.ee == nil ? "" : group.map { ", ee group=\(num($0))" } ?? ""
            out.add("\\draw[\(options)\(group)]" + separator + ls.map { "\(W($0.a)) -- \(W($0.b))" }.joined(separator: separator) + ";")
        }
        let c = color(st.color, out)
        draw(plan.minorGrid, "\(c), draw opacity=\(num(0.07 * st.color.a, 3)), line width=\(bp(0.5))", separator: "\n    ", group: 0.5)
        draw(plan.majorGrid, "\(c), draw opacity=\(num(0.2 * st.color.a, 3)), line width=\(bp(0.6))", separator: "\n    ", group: 0.6)
        if !plan.circles.isEmpty {
            out.add("\\draw[\(c), draw opacity=\(num(0.2 * st.color.a, 3)), line width=\(bp(0.6))]" + plan.circles.map {
                "\n    \(W($0.center)) circle[radius=\(num(Double($0.radius) / viewport.scale))]"
            }.joined() + ";")
        }
        let axisStyle = "\(c), line width=\(bp(st.lineWidth))"
        draw(plan.axes, axisStyle)
        for a in plan.arrows {
            out.add("\\fill[\(c)] \(AxesPlan.arrowShape(tip: a.tip, dir: a.dir).map(W).joined(separator: " -- ")) -- cycle;")
        }
        draw(plan.ticks, axisStyle, group: 1)
        for t in plan.texts { out.add(node(t.latex, at: t.origin, size: t.box, fontSize: t.size, color: t.color, out: out)) }
    }

    // MARK: - 标注

    private func label(_ obj: GeoObject, out: Out, context: EvalContext, layout: [UUID: CGPoint]) -> String? {
        guard let (item, origin) = SketchRenderer.labelPlacement(obj, geometry: geometry, viewport: viewport, context: context, layout: layout) else { return nil }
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
        if latex.contains("\\text") || latex.contains("\\operatorname") || latex.contains("\\dfrac") || latex.contains("\\tfrac") || latex.contains("\\begin{cases}") || latex.contains("\\begin{gathered}") {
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
