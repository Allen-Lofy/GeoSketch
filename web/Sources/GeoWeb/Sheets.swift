// 对话框、曲线输入面板（对应 Mac 版 ExtraSheets、LabelEditorSheet、TikZSheet、CurveInputPanel）
import AppKit
import SwiftUI
import GeoKernel

/// 打开着的对话框：自己的状态 + 每次变化重新生成内容
@MainActor
final class SheetModel {
    let id: String, title: String, wide: Bool
    var okTitle = "确定"
    var hasCancel = true
    var build: (Panel) -> Void
    var enabled: () -> Bool
    var ok: (() -> Void)?
    var close: () -> Void
    init(_ id: String, _ title: String, wide: Bool = false, close: @escaping () -> Void, build: @escaping (Panel) -> Void, enabled: @escaping () -> Bool = { true }, ok: (() -> Void)? = nil) {
        self.id = id; self.title = title; self.wide = wide; self.close = close; self.build = build; self.enabled = enabled; self.ok = ok
    }
}

@MainActor
func sheetModel(_ s: ActiveSheet, _ e: EditorModel, _ app: WebApp) -> SheetModel {
    let close = { e.activeSheet = nil }
    func value(_ t: String) -> Double? {
        guard let x = try? ExprParser.parse(t), let v = try? x.evaluate(e.evalContext), v.isFinite else { return nil }
        return v
    }
    func problem(_ t: String) -> String? { (try? ExprParser.parse(t)) == nil ? "表达式不正确" : value(t) == nil ? "无法计算（滑块或角的名字写对了吗？）" : nil }
    func name(_ id: UUID) -> String { e.sketch[id]?.name ?? "?" }
    switch s {
    case .solid(let at):
        return SheetModel(s.id, "插入立体图形", wide: true, close: close, build: { p in
            p.rows_cards()
            for k in SolidKind.allCases { p.card(k.title, id: "solid:" + k.rawValue) { e.insertSolid(k, at: at); close() } }
            p.caption("插入后可在右侧调整尺寸、边数和投影方式；被挡住的棱会自动画成虚线。")
            p.toggle("保形（拖动只改大小，不变斜、不变形）", e.settings.value.solidKeepsShape) { e.settings.value.solidKeepsShape = $0 }
        })
    case .slider(let at):
        var n = e.defaultSliderName(), lo = -5.0, hi = 5.0, step = 0.1, v = 1.0
        return SheetModel(s.id, "新建参数滑块", close: close, build: { p in
            p.field("名字（变量名）", n, live: true) { n = $0 }
            if let x = e.sliderNameProblem(n) { p.warn(x) }
            for (t, get, set) in [("最小值", { lo }, { lo = $0 }), ("最大值", { hi }, { hi = $0 }), ("步长", { step }, { step = $0 }), ("初始值", { v }, { v = $0 })] as [(String, () -> Double, (Double) -> Void)] {
                p.field(t, AxesLayoutFormat.format(get()), live: true) { if let d = Double($0), d.isFinite { set(d) } }
            }
            p.caption("名字可以直接用在函数（如 $y=ax^2$）、圆锥曲线方程、旋转角、位似比和动态文本 {{a}} 中。拖动滑块或点“播放”，相关图形会实时变化。")
        }, enabled: { e.sliderNameProblem(n) == nil && hi != lo }, ok: {
            e.insertSlider(at: at, name: n, min: min(lo, hi), max: max(lo, hi), step: max(0, step), value: min(max(v, min(lo, hi)), max(lo, hi)))
        })
    case .transformParam(let rotate, let src, let c):
        var t = rotate ? "90" : "2"
        let angles = rotate ? e.rotationAngles : []
        func error() -> String? {
            if rotate { return e.rotationInput(t).error }
            return problem(t) ?? (value(t) == 0 ? "位似比不能为 0" : nil)
        }
        return SheetModel(s.id, rotate ? "旋转角度" : "位似比", close: close, build: { p in
            p.field(rotate ? "角度（°，逆时针为正）" : "位似比", t, live: true) { t = $0 }
            if let x = error() { p.warn(x) }
            else if rotate, let preview = e.rotationInput(t).preview { p.caption(preview) }
            p.buttons((rotate ? ["90", "-90", "180", "60", "45"] : ["2", "1/2", "-1", "3"]).map { v in (v, { t = v }) })
            if rotate {
                if !angles.isEmpty {
                    p.menu("插入角标记", angles.map { a in (a.title, { t = EditorModel.insertingAngle(a.name, into: t) }) })
                }
                p.toggle("保留原图形", e.settings.value.rotateKeepsOriginal) { e.settings.value.rotateKeepsOriginal = $0 }
                p.toggle("标出旋转角", e.settings.value.rotateMarksAngle, disabled: !e.settings.value.rotateKeepsOriginal) { e.settings.value.rotateMarksAngle = $0 }
                p.button("拖动旋转", tip: "关掉这个面板，在画布上按住拖动来决定角度") { e.beginDragRotation(sources: src, center: c); close() }
            }
            p.caption(rotate ? e.rotationHint : "可以写成滑块的名字或表达式（例如 a、2a+30），之后拖动滑块，像会跟着变。")
        }, enabled: { error() == nil }, ok: { e.commitTransformParam(rotate: rotate, sources: src, center: c, value: t) })
    case .matrix(let src):
        var m = MatrixSpec("1", "0", "0", "1")
        return SheetModel(s.id, "矩阵变换", close: close, build: { p in
            matrixFields(p, { m }) { m = $0 }
            if let x = e.matrixProblem(m) { p.warn(x) }
            p.buttons(MatrixSpec.presets.map { q in (q.name, { m = q.spec }) })
            p.caption("每一格可以写数、表达式或滑块的名字（例如 cos(t)、k），之后拖动滑块，像会跟着变。圆一般会变成椭圆。")
        }, enabled: { e.matrixProblem(m) == nil }, ok: { e.commitMatrix(m, sources: src) })
    case .divide(let target):
        var n = 3, one = false, k = 1
        return SheetModel(s.id, "n 等分点", close: close, build: { p in
            p.number("份数", Double(n), 2...20, step: 1, limits: 2...200, decimals: 0) { n = Int($0); k = min(k, n - 1) }
            p.buttons([2, 3, 4, 5, 6].map { m in ("\(m)", { n = m; k = min(k, n - 1) }) })
            p.picker("作哪些", ["全部", "只作第几个"], one ? 1 : 0, segmented: true) { one = $0 == 1 }
            if one { p.number("第几个（1～\(max(1, n - 1))）", Double(k), 1...Double(max(1, n - 1)), step: 1, decimals: 0) { k = Int($0) } }
            p.caption(e.isCircle(target) ? "从圆上已有的点（没有则从最右边）开始，逆时针数。" : "从起点数起；拖动端点，等分点跟着变。")
        }, ok: { e.divide(target, into: n, only: one ? k : nil) })
    case .iteration:
        var depth = e.iterationDraft?.depth ?? "3"
        var onlyLast = e.iterationDraft?.onlyLast ?? false
        func stepDepth(_ delta: Int) {
            let base: Int
            if let n = Int(depth.trimmingCharacters(in: .whitespacesAndNewlines)) {
                base = n
            } else if let v = value(depth) {
                base = Int(floor(v + 1e-9))
            } else {
                base = 3
            }
            depth = "\(min(IterationSpec.maxDepth, max(0, base + delta)))"
        }
        let m = SheetModel(s.id, "新建迭代", close: close, build: { p in
            let groups = e.iterationDraft?.maps ?? []
            if !groups.isEmpty {
                p.section("已配好的对应（\(groups.count) 组）")
                for (idx, group) in groups.enumerated() {
                    let label = (groups.count > 1 ? "\(idx + 1). " : "") + e.iterationMapSummary(group)
                    if groups.count > 1 {
                        p.item(label, "删除") { e.removeIterationDraftGroup(at: idx) }
                    } else {
                        p.text("对应", label)
                    }
                }
            }
            p.section("参数")
            p.field("深度（数字或滑块名）", depth, live: true) { depth = $0 }
            if let err = e.iterationDepthError(depth) { p.warn(err) }
            var btns: [(String, () -> Void)] = [("−", { stepDepth(-1) }), ("+", { stepDepth(1) })]
            for sn in e.solved.variables.keys.sorted().prefix(4) {
                btns.append((sn, { depth = sn }))
            }
            p.buttons(btns)
            p.toggle("只显示最后一层", onlyLast) { onlyLast = $0 }
            p.button("再加一组对应", tip: "回到画布，为同一组原象点再配一组象点") {
                e.addIterationGroup(depth: depth, onlyLast: onlyLast)
            }
            p.caption("深度可填整数（0～\(IterationSpec.maxDepth)）或滑块名；多组对应可画出分形（如谢尔宾斯基三角形）。总份数上限 \(IterationSpec.maxCopies) 份。")
        }, enabled: {
            e.iterationDepthError(depth) == nil && !(e.iterationDraft?.completedTargetGroups.isEmpty ?? true)
        }, ok: {
            e.commitIterationDraft(depth: depth, onlyLast: onlyLast)
        })
        m.okTitle = "完成"
        return m
    case .valuePrompt(let vp):
        var sides = false, isAngle = false, title = "半径", preset: String? = nil
        let fixed = e.fixedValuePrompt(vp)   // 给已有的线段、角设值
        switch vp {
        case .sides: sides = true; title = "正多边形的边数"
        case .angle(_, _, let p0): isAngle = true; title = "角度（°）"; preset = p0
        case .length: title = "线段长度"
        case .radius: break
        case .setAngle: isAngle = true; title = fixed?.title ?? ""
        case .setLength: title = fixed?.title ?? ""
        }
        var (t, radians) = isAngle ? EditorModel.splitRadians(preset ?? fixed?.value ?? "60") : (fixed?.value ?? (sides ? "4" : "3"), false)
        var copy: EditorModel.KnownAngle?, clockwise = false
        var dir = "", dirRadians = false
        var lengthStart: UUID?
        if case .length(let a) = vp { lengthStart = a }
        func dirExpr() -> String? { let d = dir.trimmingCharacters(in: .whitespaces); return d.isEmpty ? nil : EditorModel.degreesExpression(d, radians: dirRadians) }
        var newAngle: (UUID, UUID)?
        if case .angle(let a, let v, _) = vp { newAngle = (a, v) }
        let known = newAngle != nil ? Array(e.knownAngles().prefix(5)) : []
        func expr() -> String { isAngle ? EditorModel.degreesExpression(t, radians: radians) : t }
        func error() -> String? {
            if copy != nil { return nil }
            if let d = dirExpr(), value(d) == nil { return "方向写不对（例如 30、-45；弧度如 pi/6）" }
            if sides { if let n = Int(t.trimmingCharacters(in: .whitespaces)), n >= 3, n <= 60 { return nil }; return "边数应为 3～60 的整数" }
            if let x = problem(expr()) { return x }
            let v = value(expr()) ?? 0
            if fixed != nil && isAngle { return v > 0 && v < 180 ? nil : "角度应在 0° 和 180° 之间" }
            return isAngle ? (v != 0 ? nil : "角度不能为 0") : (v > 0 ? nil : "需要大于 0")
        }
        return SheetModel(s.id, isAngle && newAngle != nil ? "角度" : title.replacingOccurrences(of: "（°）", with: ""), close: close, build: { p in
            if let k = copy {
                p.text("等于 \(k.title)", "现在 \(AxesLayoutFormat.format(k.degrees, decimals: 2))°")
                p.picker("方向", ["逆时针", "顺时针"], clockwise ? 1 : 0, segmented: true) { clockwise = $0 == 1 }
                p.buttons([("改为输入数值", { copy = nil })])
                return
            }
            if isAngle {
                p.picker("单位", ["度", "弧度"], radians ? 1 : 0, segmented: true) { i in
                    let r = i == 1
                    let pairs = [("30", "pi/6"), ("45", "pi/4"), ("60", "pi/3"), ("90", "pi/2"), ("120", "2pi/3"), ("-60", "-pi/3")]
                    if r != radians, let q = pairs.first(where: { (r ? $0.0 : $0.1) == t.trimmingCharacters(in: .whitespaces) }) { t = r ? q.1 : q.0 }
                    radians = r
                }
            }
            p.field(sides ? "边数" : isAngle ? (radians ? "弧度" : "角度（°）") : "数值", t, live: true) { t = $0 }
            if let x = error() { p.warn(x) } else if isAngle && radians, let d = value(expr()) { p.caption("= " + AxesLayoutFormat.format(d, decimals: 3) + "°") }
            let deg = fixed != nil ? ["30", "45", "60", "90", "120"] : ["30", "45", "60", "90", "120", "-60"]
            let rad = fixed != nil ? ["pi/6", "pi/4", "pi/3", "pi/2", "2pi/3"] : ["pi/6", "pi/4", "pi/3", "pi/2", "2pi/3", "-pi/3"]
            p.buttons(sides ? [("正三角形", { t = "3" }), ("正方形", { t = "4" }), ("五边形", { t = "5" }), ("六边形", { t = "6" }), ("八边形", { t = "8" })]
                            : (isAngle ? (radians ? rad : deg) : ["1", "2", "3", "sqrt(2)", "sqrt(3)"]).map { v in
                                (isAngle ? (radians ? v.replacingOccurrences(of: "pi", with: "π") : v + "°") : v, { t = v }) })
            if lengthStart != nil {
                p.field(dirRadians ? "方向（弧度，可空）" : "方向（°，可空）", dir, live: true) { dir = $0 }
                p.picker("方向单位", ["度", "弧度"], dirRadians ? 1 : 0, segmented: true) { dirRadians = $0 == 1 }
                p.caption(dir.trimmingCharacters(in: .whitespaces).isEmpty ? "方向空着：终点可以绕起点转动。写了方向（从 $x$ 轴正方向逆时针量）：终点固定在这个方向上（极坐标）。"
                                                                         : "终点由极坐标确定：从起点出发，这个长度、这个方向；之后在右侧属性里可以改。")
            }
            if !known.isEmpty {
                p.caption("或者等于已有的角（它变，新角跟着变）：")
                p.buttons(known.map { k in ("\(k.title) \(AxesLayoutFormat.format(k.degrees, decimals: 1))°", { copy = k }) })
            }
            p.caption(fixed?.note ?? (sides ? "从第一个点到第二个点为一条边，逆时针方向作图。拖动这两个点可以平移、旋转、缩放整个图形。" : isAngle ? "从第一条边逆时针转过这个角度（顺时针写负数），得到另一条边。\n· 直接写：60、-45，或者滑块名、角标记名（如 α、-α）\n· 点画布：点一个角标记；或依次点三个点 —— 先点第一条边上的点，再点顶点，最后点第二条边上的点。\n三个点定的角，就是从第一条边逆时针转到第二条边的那个角（超过 180° 也照样算；把第一、第三个点对调，得到的是另一个角）。也可以直接点下面“等于已有的角”。" : "单位与坐标轴相同；可以写表达式或滑块的名字（例如 2a），之后拖动滑块长度会跟着变。"))
        }, enabled: { error() == nil }, ok: {
            if let k = copy, let (a, v) = newAngle { e.commitCopiedAngle(side: a, vertex: v, from: k, clockwise: clockwise) }
            else if let a = lengthStart { e.commitFixedSegment(start: a, length: expr().trimmingCharacters(in: .whitespaces), direction: dirExpr()) }
            else { e.commitValuePrompt(vp, value: expr().trimmingCharacters(in: .whitespaces)) }
        })
    case .region(let u, let l):
        var (a, b) = e.suggestedBounds(upper: u, lower: l)
        return SheetModel(s.id, "\(name(u)) 与 \(l.map(name) ?? "x 轴") 之间的区域", close: close, build: { p in
            p.fields([("$x$ 从", a, { a = $0 }), ("到", b, { b = $0 })])
            if let x = value(a), let y = value(b), x != y {
                if let r = e.regionIntegrals(upper: u, lower: l, a: x, b: y) {
                    p.text("定积分 ≈ " + AxesLayoutFormat.format(r.signed, decimals: 4), "面积 ≈ " + AxesLayoutFormat.format(r.area, decimals: 4))
                } else { p.warn("这个范围内曲线没有定义") }
            } else { p.warn(value(a) != nil && value(a) == value(b) ? "上下限不能相同" : "上下限要写成数字或表达式，例如 0、pi、-sqrt(2)") }
            p.caption("默认取画面中间相邻的两个交点。上下限可以写表达式或滑块名字，之后在右侧属性里也能改。")
        }, enabled: { value(a) != nil && value(b) != nil && value(a) != value(b) }, ok: { e.commitRegion(upper: u, lower: l, a: a, b: b) })
    case .triangleCenters(let a, let b, let c):
        let d = UserDefaults.standard
        var chosen = Set((d.string(forKey: "triangleCenterChoice") ?? "centroid").split(separator: ",").map(String.init)), aux = d.string(forKey: "triangleCenterAux") != "0"
        return SheetModel(s.id, "△\(name(a))\(name(b))\(name(c)) 的心", close: close, build: { p in
            for (k, t) in [("circumcenter", "外心 O（垂直平分线的交点）"), ("circumcircle", "外接圆"), ("incenter", "内心 I（角平分线的交点）"), ("incircle", "内切圆"), ("centroid", "重心 G（中线的交点）"), ("orthocenter", "垂心 H（高的交点）")] {
                p.toggle(t, chosen.contains(k)) { if $0 { chosen.insert(k) } else { chosen.remove(k) } }
            }
            p.toggle("同时画出辅助线（虚线）", aux) { aux = $0 }
            p.caption("拖动三个顶点，这些点和圆会跟着变。辅助线：外心画垂直平分线，内心画角平分线，重心画中线，垂心画高。")
        }, enabled: { !chosen.isEmpty }, ok: {
            d.set(chosen.sorted().joined(separator: ","), forKey: "triangleCenterChoice"); d.set(aux ? "1" : "0", forKey: "triangleCenterAux")
            e.commitTriangleCenters(a: a, b: b, c: c, choice: chosen, aux: aux)
        })
    case .recordVideo:
        var onlyPlaying = false, fromStart = true
        func source() -> Sketch { fromStart && e.timelineOrigin != nil ? e.sketchAtTimelineStart : e.sketch }
        func fill(_ o: inout AnimationPlayback.Options) {
            o.objects = onlyPlaying && !e.animating.isEmpty ? e.animating : nil
            o.traced = e.traced; o.rate = e.animationRate
        }
        return recordSheet(s.id, app: app, size: e.viewSize, close: close, natural: { o in
            var o = o; fill(&o)
            return AnimationPlayback.naturalDuration(source(), size: e.viewSize, options: o)
        }, key: { "\(onlyPlaying)-\(fromStart)-\(e.document.revision)" }, help: "先在运动控制台里设好快慢和方向。打开了“追踪”的点会留下痕迹。", extra: { p in
            if e.timelineOrigin != nil { p.toggle("从开头录（运动控制台里 ⏮ 的位置）", fromStart) { fromStart = $0 } }
            if !e.animating.isEmpty { p.toggle("只录现在正在播的", onlyPlaying) { onlyPlaying = $0 } }
        }, start: { o in fill(&o); app.videoFromStart = fromStart })
    case .feedback:
        var f = Feedback.Form()
        let parts = app.platform.split(separator: "|", maxSplits: 1).map(String.init)
        let version = parts.first ?? "网页版", system = parts.count > 1 ? parts[1] : ""
        let script = Feedback.script(e.sketch)
        let note = "（截图已下载成图片，请把它拖到这里上传。）"
        return SheetModel(s.id, "反馈问题", wide: true, close: close, build: { p in
            p.caption("会在浏览器里打开 GitHub 的新建 issue 页面，内容已经填好，需要登录 GitHub 后提交。issue 是公开的，所有人都能看到。")
            p.section("问题描述")
            p.area(f.text, lines: 5) { f.text = $0 }
            p.field("联系方式（可选，会公开）", f.contact, live: true, placeholder: "例如邮箱") { f.contact = $0 }
            p.toggle("附带版本号（\(version)）", f.version) { f.version = $0 }
            p.toggle("附带系统和浏览器信息", f.system) { f.system = $0 }
            p.toggle("附带当前图形的构造脚本", f.script, disabled: script == nil) { f.script = $0 }
            p.toggle("附带当前图形的截图", f.screenshot, disabled: e.sketch.objects.isEmpty) { f.screenshot = $0 }
            if f.screenshot { p.button("下载截图") { Exporter.exportPNG(e) } }
            p.section("将要发送的内容")
            p.code(Feedback.body(f, version: version, system: system, script: script, screenshotNote: note))
            if f.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                p.caption("先填写问题描述。")
            } else if let url = Feedback.url(f, version: version, system: system, script: script, screenshotNote: note) {
                p.link("在 GitHub 上提交", url: url.absoluteString, primary: true)
            }
        })
    case .tikz:
        let d = UserDefaults.standard
        var percent = d.string(forKey: "tikzFactor").flatMap(Double.init) ?? 60, doc = d.string(forKey: "tikzDocumentFont") == "1"
        var cetz = d.string(forKey: "tikzFormat") == "cetz"
        func cetzResult() -> CeTZExporter.Result? {
            let includeButtons = e.settings.value.exportButtons
            let r = SketchRenderer(sketch: e.sketch, geometry: e.geometry, viewport: e.viewport, showInk: e.showInk, showButtons: includeButtons)
            guard let rect = TikZExporter.exportRect(r) else { return nil }
            var o = TikZExporter.Options(settings: e.settings)
            o.factor = percent / 100; o.documentFontSize = doc; o.background = e.settings.value.exportBackground
            return CeTZExporter(sketch: e.sketch, geometry: e.geometry, viewport: e.viewport, rect: rect, options: o, showInk: e.showInk, showButtons: includeButtons).export()
        }
        func result() -> TikZExporter.Result? {
            let includeButtons = e.settings.value.exportButtons
            let r = SketchRenderer(sketch: e.sketch, geometry: e.geometry, viewport: e.viewport, showInk: e.showInk, showButtons: includeButtons)
            guard let rect = TikZExporter.exportRect(r) else { return nil }
            var o = TikZExporter.Options(settings: e.settings)
            o.factor = percent / 100; o.documentFontSize = doc; o.background = e.settings.value.exportBackground
            return TikZExporter(sketch: e.sketch, geometry: e.geometry, viewport: e.viewport, rect: rect, options: o, showInk: e.showInk, showButtons: includeButtons).export()
        }
        let m = SheetModel(s.id, "导出 TikZ / CeTZ", wide: true, close: close, build: { p in
            p.picker("格式", ["TikZ（LaTeX）", "CeTZ（Typst）"], cetz ? 1 : 0, segmented: true) { cetz = $0 == 1; d.set(cetz ? "cetz" : "tikz", forKey: "tikzFormat") }
            if cetz {
                guard let c = cetzResult() else { p.warn("画板是空的，没有可导出的内容"); return }
                p.number("大小", percent, 20...150, step: 5, unit: "%", decimals: 0) { percent = $0; d.set("\($0)", forKey: "tikzFactor") }
                p.caption("约 " + AxesLayoutFormat.format(c.size.width, decimals: 1) + " × " + AxesLayoutFormat.format(c.size.height, decimals: 1) + " cm。粘贴到 Typst 文档里即可；第一次编译时 Typst 会自己下载 cetz 包。标注已换成 Typst 的数学写法，图案用 tiling（Typst 0.13 以上）。")
                p.toggle("标注字号跟随文档正文（不随大小缩放）", doc) { doc = $0; d.set($0 ? "1" : "0", forKey: "tikzDocumentFont") }
                if !c.unknownCommands.isEmpty { p.warn("这些 LaTeX 命令没有对应的 Typst 写法，按原样留下了，可能要手改：" + c.unknownCommands.map { "\\" + $0 }.joined(separator: "、")) }
                if c.iterationCopyCount >= IterationSpec.exportWarnCopies { p.warn("包含 \(c.iterationCopyCount) 份迭代副本，导出的代码会很长，建议适当减小深度或导出 PDF / SVG。") }
                if c.longSequenceTerms > SequenceSpec.tikzPointLimit { p.warn("包含 \(c.longSequenceTerms) 项逐点数列，导出的代码可能较长，可适当减小项数或导出 PDF / SVG。") }
                p.section("代码")
                p.code(c.code)
                p.buttons([("存储 .typ", { app.download("图形.typ", "text/plain", Data(("#set page(width: auto, height: auto, margin: 4pt)\n" + c.code + "\n").utf8)) })])
                return
            }
            guard let r = result() else { p.warn("画板是空的，没有可导出的内容"); return }
            p.number("大小", percent, 20...150, step: 5, unit: "%", decimals: 0) { percent = $0; d.set("\($0)", forKey: "tikzFactor") }
            p.caption("约 " + AxesLayoutFormat.format(r.size.width, decimals: 1) + " × " + AxesLayoutFormat.format(r.size.height, decimals: 1) + " cm。线宽、点的大小、标注字号和图形一起等比缩放；60% 时标注约为五号字。")
            p.toggle("标注字号跟随文档正文（不随大小缩放）", doc) { doc = $0; d.set($0 ? "1" : "0", forKey: "tikzDocumentFont") }
            if r.iterationCopyCount >= IterationSpec.exportWarnCopies { p.warn("包含 \(r.iterationCopyCount) 份迭代副本，导出的代码会很长，建议适当减小深度或导出 PDF / SVG。") }
            if r.longSequenceTerms > SequenceSpec.tikzPointLimit { p.warn("包含 \(r.longSequenceTerms) 项逐点数列，导出的代码可能较长，可适当减小项数或导出 PDF / SVG。") }
            p.section("导言区（只需添加一次）")
            if r.hasCustomPreamble { p.caption("导言区已包含你的自定义宏和附加内容") }
            p.code(r.preamble.joined(separator: "\n"))
            p.section("代码")
            p.code(r.code)
            p.buttons([("存储为独立文档", {
                app.download("图形-standalone.tex", "text/plain", Data(r.tex(standalone: true).utf8))
            }), ("存储 .tex", {
                app.download("图形.tex", "text/plain", Data(r.tex(standalone: false).utf8))
            })])
        }, enabled: { result() != nil }, ok: {
            if cetz, let c = cetzResult() { app.copyText = c.code; e.status.message = "CeTZ 代码已拷贝，粘贴到 Typst 文档即可"; return }
            if let r = result() { app.copyText = r.code; e.status.message = "TikZ 代码已拷贝，粘贴到文档正文即可（请一并添加导言区内容）" }
        })
        m.okTitle = "拷贝代码"
        return m
    }
}

extension Panel { func rows_cards() { section("") } }

@MainActor
func labelSheet(_ req: LabelEditRequest, _ e: EditorModel) -> SheetModel {
    var text = "f(x)=x^2", size = 20.0, obj: GeoObject?
    var axisText: AxisText?
    if case .object(let id) = req.target { obj = e.sketch[id]; text = obj?.label.text ?? ""; size = obj?.label.fontSize ?? 16 }
    if case .axisText(let id, let part) = req.target, let spec = e.sketch[id]?.definition.axesPart {
        axisText = part; text = spec[text: part]; size = spec.size(part)
    }
    let title = axisText.map { "编辑" + $0.title } ?? (obj == nil ? "新建 LaTeX 文本" : obj!.kind == .text ? "编辑 LaTeX 文本" : "编辑标注：\(obj!.name)")
    return SheetModel("label" + req.id.uuidString, title, wide: true, close: { e.editRequest = nil }, build: { p in
        let visual = SettingsStore.shared.value.visualFormula
        if visual {
            p.math("", text, size: 24) { text = $0 }
            p.caption(#"/ 变分式，^ 上标，_ 下标，打 \ 开头的命令有补全（如 \angle），Tab 跳到下一个空位；方框里是实时数值的表达式。设置 → 常规里可以换回纯 LaTeX 源码。"#)
        } else {
            p.area(text) { text = $0 }
        }
        // 可视化模式下仅保留动态数值按键，纯 LaTeX 源码模式保留全部符号
        let snippets = visual ? Array(LabelSnippets.all.dropFirst(20)) : LabelSnippets.all
        if axisText == nil { p.keys(snippets.map { ($0.0, $0.1, $0.1) }, target: "area") }   // 坐标轴的字不支持动态数值
        let t = text.trimmingCharacters(in: .whitespacesAndNewlines)
        p.latex(DynamicText.substitute(t.isEmpty ? obj?.name ?? "" : t, context: e.evalContext))
        p.number("字号", size, 8...60, step: 1, decimals: 0) { size = $0 }
        if axisText != nil { p.caption("留空则不显示。") } else {
            p.caption("{{表达式}} 会显示实时数值，拖动图形时自动更新，例如 {{len(A,B)}}、{{angle(A,B,C)}}；写成 {{len(A,B):3}} 保留 3 位小数。")
        }
        if let o = obj, o.kind != .text { p.caption("留空则使用对象名称“\(o.name)”。") }
    }, ok: { e.commitLabelEdit(req, text: text, fontSize: size) })
}

// MARK: 曲线输入

@MainActor
final class CurveModel {
    enum Mode: Int { case graph, parametric, polar, implicit, conic, piecewise, sequence }
    struct PieceDraft {
        var id = UUID().uuidString
        var expr: String
        var lo: String
        var hi: String
        var loClosed: Bool
        var hiClosed: Bool

        init(_ p: PiecewisePiece) {
            expr = p.expr; lo = p.lo; hi = p.hi; loClosed = p.loClosed; hiClosed = p.hiClosed
        }
        init(expr: String, lo: String, hi: String, loClosed: Bool, hiClosed: Bool) {
            self.expr = expr; self.lo = lo; self.hi = hi; self.loClosed = loClosed; self.hiClosed = hiClosed
        }
        var piece: PiecewisePiece {
            PiecewisePiece(expr: expr, lo: lo, hi: hi, loClosed: loClosed, hiClosed: hiClosed)
        }
    }
    let e: EditorModel, id: UUID
    private var editing: UUID? { e.editingCurve }
    var mode = Mode.graph, expr = "x^2-2x", x = "cos(t)", y = "sin(t)", r = #"2\cos\theta "#, lo = "", hi = ""
    var implicitExpr = CurveInputExamples.implicit, implicitPolar = false
    var label: Bool
    var kind = ConicKind.ellipse, vertical = false, a = "3", b = "2", h = "0", k = "0"
    var pieces: [PieceDraft] = PiecewiseSpec.defaultPieces.map(PieceDraft.init) {
        didSet { period.suggest(pieces.map(\.piece)) }
    }
    var period = PeriodDraft(), showEndpoints = true
    var seqMode: SequenceSpec.Mode = .explicit
    var seqExplicitExpr = "1/n", seqRecursiveExpr = "a_n/2+1"
    var seqFirst = "1", seqStartText = "1", seqCount = "20"
    var seqStyle: SequenceSpec.PlotStyle = .points
    var seqShowSums = false, seqShowLimit = false
    var seqLimit = "0", seqEps = "0.1", seqShowNotes = true
    private var cachedProps: (key: String, value: CurveProperties?)?

    init(_ e: EditorModel, _ input: CurveInput) {
        self.e = e; id = input.id
        label = e.settings.value.labelFunctions
        if let i = input.editing, let o = e.sketch[i] {
            func f(_ v: Double?) -> String { v.map { AxesLayoutFormat.format($0) } ?? "" }
            label = o.label.visible && o.label.text != nil
            switch o.definition {
            case .function(let s, let p, let q): expr = s; lo = f(p); hi = f(q)
            case .parametric(let s, let t, let p, let q): mode = .parametric; x = s; y = t; lo = f(p); hi = f(q)
            case .polarCurve(let s, let p, let q): mode = .polar; r = s; lo = p == 0 ? "" : f(p); hi = abs(q - 2 * .pi) < 1e-12 ? "" : f(q)
            case .implicit(let s, let p): mode = .implicit; implicitExpr = s; implicitPolar = p
            case .conicEquation(let kk, let p, let q, let s, let t, let v): mode = .conic; kind = kk; a = p; b = q; h = s; k = t; vertical = v
            case .piecewise(let spec):
                mode = .piecewise
                pieces = spec.pieces.isEmpty ? PiecewiseSpec.defaultPieces.map(PieceDraft.init) : spec.pieces.map(PieceDraft.init)
                period = PeriodDraft(spec); showEndpoints = spec.showEndpoints
            case .sequence(let spec):
                mode = .sequence
                seqMode = spec.mode
                if spec.mode == .explicit { seqExplicitExpr = spec.expr } else { seqRecursiveExpr = spec.expr }
                seqFirst = spec.first
                seqStartText = "\(spec.startIndex)"
                seqCount = spec.count
                seqStyle = spec.effectiveStyle(name: o.name)
                seqShowSums = spec.showPartialSums
                seqShowLimit = spec.showLimit
                seqLimit = spec.limitExpr
                seqEps = spec.epsExpr
                seqShowNotes = spec.showNotes
            default: break
            }
        }
        push()
    }
    /// 框左边已经有 y =，再写一遍也认
    private var graphExpr: String { CurveAssistant.droppingLeftSide(expr) }
    private var vars: [String: Double] { e.evalContext.variables(for: currentExpressions) }
    private func number(_ s: String) -> Double?? {
        let t = s.trimmingCharacters(in: .whitespaces)
        if t.isEmpty { return .some(nil) }
        guard let x = try? ExprParser.parse(t), let v = try? x.evaluate(EvalContext(variables: vars)), v.isFinite else { return nil }
        return .some(v)
    }
    var error: String? {
        if mode != .sequence, let msg = e.evalContext.referenceProblem(in: currentExpressions) { return msg }
        if mode != .sequence, !missingParameters.isEmpty { return "还没有滑块 " + missingParameters.joined(separator: "、") + "，点“创建滑块”添加" }
        if let i = editing, let def = definitionDraft, let n = e.sketch.nameCycle(i, def) { return "\(n) 是由这条曲线作出来的，式子里不能再用它" }
        do {
            switch mode {
            case .parametric:
                var v = vars; v["t"] = 0.5
                _ = try ExprParser.parse(x).evaluate(EvalContext(variables: v)); _ = try ExprParser.parse(y).evaluate(EvalContext(variables: v))
                guard let p = number(lo.isEmpty ? "0" : lo), let q = number(hi.isEmpty ? "2pi" : hi), let s = p, let t = q, t > s else { return "参数范围不正确" }
            case .polar:
                var v = vars; v["theta"] = 0.5; v["t"] = 0.5
                _ = try ExprParser.parse(r).evaluate(EvalContext(variables: v))
                guard let p = number(lo.isEmpty ? "0" : lo), let q = number(hi.isEmpty ? "2pi" : hi), let s = p, let t = q, t > s else { return "θ 的范围不正确" }
            case .implicit:
                _ = try ImplicitGeom.parse(implicitExpr, polar: implicitPolar)
                if let k = implicitMissing.first { return "没有叫 \(k) 的滑块" }
            case .graph:
                var v = vars; v["x"] = 0.5
                _ = try ExprParser.parse(graphExpr).evaluate(EvalContext(variables: v))
                guard let p = number(lo), let q = number(hi) else { return "定义域不正确" }
                if let s = p, let t = q, t <= s { return "定义域不正确" }
            case .conic:
                for (n, t) in [("a", a), ("b", b), ("h", h), ("k", k)] where !(kind == .parabola && n == "b") {
                    let v = try ExprParser.parse(t).evaluate(EvalContext(variables: vars))
                    if kind == .parabola, n == "a", v == 0 { return "p 不能为 0" }
                    if kind != .parabola, n == "a" || n == "b", v <= 0 { return "a、b 需要大于 0" }
                }
            case .piecewise:
                _ = try PiecewiseGeom(spec: currentPiecewiseSpec, variables: vars, validatingInput: true)
            case .sequence:
                guard parsedSeqStart != nil else { return "起始项号应为整数" }
                if let msg = SequenceSolver.validate(currentSequenceSpec, context: e.evalContext, name: currentSequenceName) { return msg }
            }
            return nil
        } catch let x as ExprError { return x.message } catch { return "\(error)" }
    }
    private func tex(_ s: String) -> String { (try? ExprParser.parse(s).latex) ?? s }
    private func shifted(_ v: String, _ c: String) -> String {
        if let n = number(c) ?? nil, n == 0 { return "\(v)^2" }
        if let n = number(c) ?? nil, n < 0 { return "(\(v)+\(AxesLayoutFormat.format(-n)))^2" }
        return "(\(v)-\(tex(c)))^2"
    }
    private func squared(_ s: String) -> String { if let n = number(s) ?? nil { return AxesLayoutFormat.format(n * n) }; return "\(tex(s))^2" }
    var latex: String {
        switch mode {
        case .parametric: return "\\left\\{\\begin{matrix}x=\(tex(x))\\\\y=\(tex(y))\\end{matrix}\\right."
        case .graph: return "y=" + tex(graphExpr)
        case .polar: return "\\rho=" + tex(r)
        case .implicit:
            let sides = implicitExpr.split(separator: "=", omittingEmptySubsequences: false).map { tex(String($0)) }
            return sides.count == 2 ? sides[0] + "=" + sides[1] : tex(implicitExpr) + "=0"
        case .conic:
            let (u, w) = vertical ? ("y", "x") : ("x", "y"), (cu, cw) = vertical ? (k, h) : (h, k)
            if kind == .parabola {
                let p2 = (number(a) ?? nil).map { AxesLayoutFormat.format(2 * $0) } ?? "2\(tex(a))"
                return "\(shifted(w, cw))=\(p2)\((number(cu) ?? nil) == 0 ? u : "(\(u)-\(tex(cu)))")"
            }
            return "\\frac{\(shifted(u, cu))}{\(squared(a))}\(kind == .ellipse ? "+" : "-")\\frac{\(shifted(w, cw))}{\(squared(b))}=1"
        case .piecewise:
            return currentPiecewiseSpec.previewLatex()
        case .sequence:
            return currentSequenceSpec.previewLatex(name: currentSequenceName)
        }
    }
    private var currentSequenceName: String {
        editing.flatMap { e.sketch[$0]?.name } ?? "a"
    }
    private var seqOrder: Int {
        guard seqMode == .recursive else { return 1 }
        return (try? SequenceSpec.preprocessRecursive(
            seqRecursiveExpr,
            name: currentSequenceName,
            existingVariables: Set(vars.keys)
        ).order) ?? 1
    }
    private var parsedSeqStart: Int? {
        let s = seqStartText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !s.isEmpty, let v = Int(s), abs(v) <= 10000 else { return nil }
        return v
    }
    private var currentSequenceSpec: SequenceSpec {
        let styles = SequenceSpec.PlotStyle.available(for: seqMode, order: seqOrder)
        let effStyle: SequenceSpec.PlotStyle = (seqStyle == .cobweb && !styles.contains(.cobweb)) ? .points : seqStyle
        return SequenceSpec(
            mode: seqMode,
            expr: seqMode == .explicit ? seqExplicitExpr : seqRecursiveExpr,
            first: seqFirst,
            startIndex: parsedSeqStart ?? 1,
            count: seqCount,
            plotStyle: effStyle,
            showPartialSums: seqShowSums,
            showLimit: seqShowLimit,
            limitExpr: seqLimit,
            epsExpr: seqEps,
            showNotes: seqShowNotes
        )
    }
    private var currentPiecewiseSpec: PiecewiseSpec {
        period.spec(pieces.map(\.piece), showEndpoints: showEndpoints)
    }
    var definition: Definition? { error == nil ? definitionDraft : nil }
    /// 按现在填的内容写出的定义，还没检查对不对
    private var definitionDraft: Definition? {
        switch mode {
        case .parametric: return .parametric(x: x, y: y, tMin: (number(lo.isEmpty ? "0" : lo) ?? nil) ?? 0, tMax: (number(hi.isEmpty ? "2pi" : hi) ?? nil) ?? 2 * .pi)
        case .graph: return .function(expr: graphExpr, xMin: number(lo) ?? nil, xMax: number(hi) ?? nil)
        case .polar: return .polarCurve(expr: r, tMin: (number(lo.isEmpty ? "0" : lo) ?? nil) ?? 0, tMax: (number(hi.isEmpty ? "2pi" : hi) ?? nil) ?? 2 * .pi)
        case .implicit: return .implicit(equation: implicitExpr, polar: implicitPolar)
        case .conic: return .conicEquation(kind: kind, a: a, b: b, h: h, k: k, vertical: vertical)
        case .piecewise: return .piecewise(currentPiecewiseSpec)
        case .sequence: return .sequence(currentSequenceSpec)
        }
    }
    /// 换了一种图：画板上没有别的东西时，把图放到合适的大小
    private var framedKey = ""
    private var previewRevision = 0
    func push(typing: Bool = false) {
        previewRevision += 1
        let next = definition
        e.curveDraft = next.map { .init(definition: $0, label: mode != .parametric && label ? latex : nil) }
        // 刚敲完加号、分式等时表达式暂时不完整。立即提示、禁用确定，稍等一下再撤掉上一条曲线。
        if typing && next == nil && e.curvePreview != nil {
            let revision = previewRevision
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) { [weak self] in
                guard let self, self.previewRevision == revision, self.e.curveInput?.id == self.id else { return }
                self.e.curvePreview = nil
            }
            return
        }
        e.curvePreview = next
        guard mode == .sequence, error == nil else { return }
        let key = "\(seqMode)|\(seqStyle)|\(seqShowSums)"
        if key != framedKey { framedKey = key; e.frameSequencePreview(currentSequenceSpec) }
    }
    /// enter：在式子框里按的回车；否则是点主按钮
    func commit(enter: Bool) {
        guard e.curveInput?.id == id else { return }
        push()
        guard error == nil else { return }
        if enter { e.submitCurve() } else { e.curveMainAction() }
    }
    private var stageTip: String {
        switch e.curveStage {
        case .new: return "回车加入画板 · Esc 丢弃 · 用作图工具点到曲线也会加入"
        case .changed: return "回车保存修改 · Esc 放弃"
        case .saved: return "已在画板上，接着改式子，上面的点和切线会跟着动"
        }
    }
    /// 收成一行时：只有式子框
    private func bar(_ p: Panel) -> Panel {
        func f(_ s: String, _ v: String, _ set: @escaping (String) -> Void) { p.formula(s, v, expression: true, size: 16) { set($0); self.push(typing: true) } }
        switch mode {
        case .graph: f("$y=$", expr) { self.expr = $0 }
        case .parametric: f("$x(t)=$", x) { self.x = $0 }; f("$y(t)=$", y) { self.y = $0 }
        case .polar: f(#"$\rho=$"#, r) { self.r = $0 }
        case .implicit: f("方程", implicitExpr) { self.implicitExpr = $0 }
        case .sequence:
            if seqMode == .explicit { f("$a_n=$", seqExplicitExpr) { self.seqExplicitExpr = $0 } }
            else { f("$a_{n+1}=$", seqRecursiveExpr) { self.seqRecursiveExpr = $0 } }
        case .conic, .piecewise: p.latex(latex)   // 有好几个框，一行放不下
        }
        if let x = error { p.warn(x) }
        return p
    }
    private var presetMode: CurvePresetMode? {
        switch mode {
        case .graph: return .graph
        case .parametric: return .parametric
        case .polar: return .polar
        case .implicit: return .implicit
        case .conic, .piecewise, .sequence: return nil
        }
    }
    private var currentExpressions: [String] {
        switch mode {
        case .graph: return [graphExpr, lo, hi]
        case .parametric: return [x, y, lo, hi]
        case .polar: return [r, lo, hi]
        case .implicit: return implicitExpr.split(separator: "=").map(String.init)
        case .conic: return kind == .parabola ? [a, h, k] : [a, b, h, k]
        case .piecewise: return pieces.flatMap { [$0.expr, $0.lo, $0.hi] } + period.expressions
        case .sequence:
            var list = [seqMode == .explicit ? seqExplicitExpr : seqRecursiveExpr, seqCount]
            if seqMode == .recursive { list.append(seqFirst) }
            if seqShowLimit { list += [seqLimit, seqEps] }
            return list
        }
    }
    private var independentVariables: Set<String> {
        switch mode {
        case .graph, .piecewise: return ["x"]
        case .parametric: return ["t"]
        case .polar: return ["theta", "θ", "t"]
        case .implicit: return implicitPolar ? ["r", "theta", "θ"] : ["x", "y"]
        case .conic: return []
        case .sequence: return seqMode == .explicit ? ["n"] : ["n", "a"]
        }
    }
    /// 隐函数里还没有滑块的字母
    private var implicitMissing: [String] {
        ImplicitGeom.freeVariables(implicitExpr, polar: implicitPolar, known: Set(vars.keys)).subtracting(vars.keys).sorted()
    }
    private var missingParameters: [String] {
        if mode == .implicit { return implicitMissing }
        let existingVars = Set(vars.keys)
        let existingObjs = Set(e.sketch.objects.map(\.name))
        if mode == .sequence {
            return currentSequenceSpec.missingParameters(
                name: currentSequenceName,
                existingVariables: existingVars,
                existingObjectNames: existingObjs
            )
        }
        return CurveAssistant.missingParameters(
            expressions: currentExpressions,
            independentVariables: independentVariables,
            existingVariables: existingVars,
            existingObjectNames: existingObjs
        )
    }
    private func applyPreset(_ preset: CurvePreset) {
        switch preset.mode {
        case .graph: expr = preset.primary; lo = preset.minText; hi = preset.maxText
        case .parametric: x = preset.primary; y = preset.secondary ?? "0"; lo = preset.minText; hi = preset.maxText
        case .polar: r = preset.primary; lo = preset.minText; hi = preset.maxText
        case .implicit: implicitExpr = preset.primary; implicitPolar = preset.isPolar
        }
        push()
    }
    private func properties() -> CurveProperties? {
        guard mode == .graph, error == nil else { return nil }
        let vp = e.viewport
        let visLo = min(vp.worldMin.x, vp.worldMax.x), visHi = max(vp.worldMin.x, vp.worldMax.x)
        let visRange = visHi > visLo ? visLo...visHi : -10...10
        let varsKey = vars.keys.sorted().map { "\($0)=\(vars[$0] ?? 0)" }.joined(separator: ";")
        let key = [
            expr, lo, hi, varsKey,
            AxesLayoutFormat.format(visRange.lowerBound, decimals: 2),
            AxesLayoutFormat.format(visRange.upperBound, decimals: 2)
        ].joined(separator: "\u{1}")
        if let cached = cachedProps, cached.key == key { return cached.value }
        let value = CurveAssistant.properties(
            expr: graphExpr,
            xMin: number(lo) ?? nil,
            xMax: number(hi) ?? nil,
            visibleX: visRange,
            variables: vars,
            limit: 3
        )
        cachedProps = (key, value)
        return value
    }
    func build() -> Panel {
        let p = Panel("c" + id.uuidString)
        p.section("")
        if e.curveParked { return bar(p) }
        p.text(editing.map { "正在编辑 \(e.sketch[$0]?.name ?? "")" } ?? (mode == .sequence ? "新建数列" : "新建曲线"), "")
        if editing == nil { p.picker("类型", ["$y=f(x)$", "参数方程", "极坐标", "隐函数", "圆锥曲线", "分段", "数列"], mode.rawValue, segmented: true) { self.mode = Mode(rawValue: $0)!; self.push() } }
        func f(_ s: String, _ v: String, _ set: @escaping (String) -> Void) { p.formula(s, v, expression: true, size: 18) { set($0); self.push(typing: true) } }
        let range: [(String, () -> Void)]
        switch mode {
        case .graph:
            f("$y=$", expr) { self.expr = $0 }
            if [#"\int"#, #"\intop"#].contains(expr) {
                p.button("使用定积分示例 ∫₀ˣ t dt") { self.expr = MathKeys.integralExample; self.push() }
            }
            range = [("不限", "", ""), ("x ≥ 0", "0", ""), ("−5 ~ 5", "-5", "5"), ("0 ~ 2π", "0", #"2\pi"#)].map { r in (r.0, { self.lo = r.1; self.hi = r.2; self.push() }) }
        case .parametric:
            f("$x(t)=$", x) { self.x = $0 }
            f("$y(t)=$", y) { self.y = $0 }
            range = [("0 ~ 2π", "0", #"2\pi"#), ("−π ~ π", #"-\pi"#, #"\pi"#), ("0 ~ 1", "0", "1"), ("−5 ~ 5", "-5", "5")].map { r in (r.0, { self.lo = r.1; self.hi = r.2; self.push() }) }
        case .polar:
            f(#"$\rho=$"#, r) { self.r = $0 }
            range = [("0 ~ 2π", "0", #"2\pi"#), ("0 ~ π", "0", #"\pi"#), ("0 ~ 4π", "0", #"4\pi"#), ("−π ~ π", #"-\pi"#, #"\pi"#)].map { r in (r.0, { self.lo = r.1; self.hi = r.2; self.push() }) }
        case .implicit:
            f("方程", implicitExpr) { self.implicitExpr = $0 }
            p.picker("坐标", ["直角坐标 $x$、$y$", #"极坐标 $r$、$\theta$"#], implicitPolar ? 1 : 0, segmented: true) { i in
                let polar = i == 1
                // 还是示例时跟着换成另一种坐标的示例
                if self.implicitExpr == (self.implicitPolar ? CurveInputExamples.implicitPolar : CurveInputExamples.implicit) {
                    self.implicitExpr = polar ? CurveInputExamples.implicitPolar : CurveInputExamples.implicit
                }
                self.implicitPolar = polar; self.push()
            }
            p.caption("写成等式，例如 $x^2+y^2=4$；不写等号时当作等于 0")
            range = []
        case .conic:
            p.picker("曲线", ConicKind.allCases.map(\.title), ConicKind.allCases.firstIndex(of: kind)!, segmented: true) { self.kind = ConicKind.allCases[$0]; self.push() }
            p.picker("方向", kind == .parabola ? ["开口沿 x 轴", "开口沿 y 轴"] : ["焦点在 x 轴", "焦点在 y 轴"], vertical ? 1 : 0) { self.vertical = $0 == 1; self.push() }
            let set = { (kp: ReferenceWritableKeyPath<CurveModel, String>) in { (s: String) in self[keyPath: kp] = s; self.push() } }
            p.fields(kind == .parabola ? [("$p=$", a, set(\.a)), ("顶点 $x$", h, set(\.h)), ("$y$", k, set(\.k))] : [("$a=$", a, set(\.a)), ("$b=$", b, set(\.b)), ("中心 $x$", h, set(\.h)), ("$y$", k, set(\.k))])
            range = []
        case .piecewise:
            for item in pieces {
                let pid = item.id
                p.piece(
                    id: pid, expr: item.expr, lo: item.lo, hi: item.hi, loClosed: item.loClosed, hiClosed: item.hiClosed,
                    canDelete: pieces.count > 1,
                    onExpr: { val in if let i = self.pieces.firstIndex(where: { $0.id == pid }) { self.pieces[i].expr = val; self.push(typing: true) } },
                    onLo: { val in if let i = self.pieces.firstIndex(where: { $0.id == pid }) { self.pieces[i].lo = val; self.push() } },
                    onHi: { val in if let i = self.pieces.firstIndex(where: { $0.id == pid }) { self.pieces[i].hi = val; self.push() } },
                    onToggleLo: { if let i = self.pieces.firstIndex(where: { $0.id == pid }) { self.pieces[i].loClosed.toggle(); self.push() } },
                    onToggleHi: { if let i = self.pieces.firstIndex(where: { $0.id == pid }) { self.pieces[i].hiClosed.toggle(); self.push() } },
                    onDelete: { guard self.pieces.count > 1 else { return }; self.pieces.removeAll { $0.id == pid }; self.push() }
                )
            }
            p.button("添加一段") {
                let prevHi = self.pieces.last?.hi.trimmingCharacters(in: .whitespaces) ?? ""
                let prevHiClosed = self.pieces.last?.hiClosed ?? false
                self.pieces.append(PieceDraft(expr: "x", lo: prevHi, hi: "", loClosed: !prevHiClosed, hiClosed: false))
                self.push()
            }
            let hint = CurveAssistant.periodHint(currentPiecewiseSpec, variables: vars)
            p.periodRows(period, length: hint?.length, endpoints: showEndpoints,
                         onLo: { self.period.lo = $0; self.push() }, onHi: { self.period.hi = $0; self.push() },
                         onToggleLo: { self.period.loClosed.toggle(); self.push() },
                         onToggleHi: { self.period.hiClosed.toggle(); self.push() },
                         onRangeLo: { self.period.rangeLo = $0; self.push() }, onRangeHi: { self.period.rangeHi = $0; self.push() },
                         onEndpoints: { self.showEndpoints = $0; self.push() })
            if let hint { p.periodHint(hint.text, warning: !hint.fits) }
            range = []
        case .sequence:
            let sym = SequenceSpec.baseSymbol(currentSequenceName)
            let order = seqOrder
            let startIdx = parsedSeqStart ?? 1
            // 第一行：[通项 | 递推]、项数 N、起点
            p.picker("方式", SequenceSpec.Mode.allCases.map(\.title), SequenceSpec.Mode.allCases.firstIndex(of: seqMode) ?? 0, segmented: true) { i in
                self.seqMode = SequenceSpec.Mode.allCases[i]
                if self.seqMode == .explicit && self.seqStyle == .cobweb { self.seqStyle = .points }
                self.push()
            }
            p.fields([
                ("项数 N =", seqCount, { self.seqCount = $0; self.push() }),
                ("起点", seqStartText, { self.seqStartText = $0; self.push() }),
            ])
            // 第二行：主表达式
            if seqMode == .explicit {
                f("\(sym)ₙ =", seqExplicitExpr) { self.seqExplicitExpr = $0 }
            } else {
                f("\(sym)ₙ₊₁ =", seqRecursiveExpr) {
                    self.seqRecursiveExpr = $0
                    if self.seqOrder > 1 && self.seqStyle == .cobweb { self.seqStyle = .points }
                }
            }
            // 递推时第三行：首项与阶数提示
            if seqMode == .recursive {
                p.field(
                    SequenceSpec.initialTermsLabel(symbol: sym, start: startIdx, order: order),
                    seqFirst,
                    live: true,
                    placeholder: SequenceSpec.initialTermsPlaceholder(order: order)
                ) { self.seqFirst = $0; self.push() }
                p.caption(SequenceSpec.orderHint(order: order))
            }
            // 画法行
            let styles = SequenceSpec.PlotStyle.available(for: seqMode, order: order)
            let effStyle: SequenceSpec.PlotStyle = (seqStyle == .cobweb && !styles.contains(.cobweb)) ? .points : seqStyle
            let styleIdx = styles.firstIndex(of: effStyle) ?? 0
            p.picker("画法", styles.map(\.title), styleIdx, segmented: true) { i in
                self.seqStyle = styles[i]; self.push()
            }
            p.caption(effStyle.about)
            p.toggle("图上标注", seqShowNotes) { self.seqShowNotes = $0; self.push() }
            if effStyle != .cobweb {
                p.toggle("前 n 项和 Sₙ", seqShowSums) { self.seqShowSums = $0; self.push() }
            }
            p.toggle("极限带", seqShowLimit) { on in
                // 打开时 L 还是默认的 0：按最后几项估一个极限填进去
                if on, self.seqLimit.trimmingCharacters(in: .whitespaces).isEmpty || self.seqLimit == "0",
                   let est = SequenceSolver.estimatedLimit(self.currentSequenceSpec, context: self.e.evalContext, name: self.currentSequenceName) {
                    self.seqLimit = est
                }
                self.seqShowLimit = on; self.push()
            }
            // 极限带参数与 ε–N 说明
            if seqShowLimit {
                p.fields([("L =", seqLimit, { self.seqLimit = $0; self.push() }),
                          ("ε =", seqEps, { self.seqEps = $0; self.push() })])
                p.caption("ε–N 演示：带子宽 2ε，从第 N₀ 项起全部落在带内；把 ε 拖小，N₀ 变大")
            }
            range = []
        }
        if !range.isEmpty {
            p.fields([(mode == .graph ? "$x$ 从" : (mode == .polar ? #"$\theta$ 从"# : "$t$ 从"), lo, { self.lo = $0; self.push() }), ("到", hi, { self.hi = $0; self.push() })])
            p.buttons(range, label: "常用范围")
        }
        if let x = error { p.warn(x) } else { p.latex(latex) }
        p.caption(stageTip + #" · LaTeX 写法：\sqrt{x}、\frac{1}{x}、\lfloor x\rfloor；也可以用滑块名字、x(A)、dist(A,B) 作参数"#)
        if mode != .parametric { p.toggle("方程作为标注", label) { self.label = $0; self.push() } }
        let sliderKeys = e.solved.variables.keys.sorted().prefix(6).map { ($0, $0, "滑块 \($0)") }
        if SettingsStore.shared.value.visualFormula {
            // 可视化模式下去掉符号键盘，保留已有滑块按键，并补充常用预设、缺少参数和函数性质
            if !sliderKeys.isEmpty { p.keys(Array(sliderKeys), target: "focus") }
            if let pMode = presetMode {
                p.buttons(CurvePreset.presets(for: pMode).filter { pMode != .implicit || $0.isPolar == implicitPolar }.map { preset in
                    (preset.name, { self.applyPreset(preset) })
                }, label: "常用")
            }
            let missing = missingParameters
            if !missing.isEmpty {
                var items: [(String, () -> Void)] = missing.map { name in
                    ("创建滑块 \(name)", { self.e.insertParameterSliders([name], expressions: self.currentExpressions); self.push() })
                }
                if missing.count > 1 {
                    items.append(("全部创建", { self.e.insertParameterSliders(missing, expressions: self.currentExpressions); self.push() }))
                }
                p.buttons(items, label: "参数")
            }
            if mode == .graph, error == nil, let props = properties() {
                p.text("零点", props.zerosText)
                p.text("极值", props.extremaText)
                p.text("$y$ 轴交点", props.yInterceptText)
            }
            if mode == .sequence, error == nil, let seq = SequenceSolver.solve(currentSequenceSpec, context: e.evalContext, name: currentSequenceName) {
                let sym = SequenceSpec.baseSymbol(currentSequenceName)
                let items = seq.previewItems(limit: 6, decimals: 4)
                if !items.isEmpty {
                    let summary = items.map { "\(sym)\(SequenceSpec.subscriptDigits($0.n))=\($0.value)" }.joined(separator: "，")
                    p.text("前几项", summary)
                }
                if let band = seq.limitBand {
                    p.text("极限带 N₀", band.n0.map { "N₀ = \($0)" } ?? "前 N 项里还没有全部落进带子")
                }
                if let notice = seq.truncationNotice { p.warn(notice) }
            }
        } else {
            p.keys(MathKeys.rows(mode == .parametric ? "t" : (mode == .polar || (mode == .implicit && implicitPolar) ? "θ" : (mode == .sequence ? "n" : "x"))).flatMap { $0 } + sliderKeys, target: "focus")
        }
        return p
    }
}

/// 二阶矩阵和平移向量的输入框，按行排
@MainActor func matrixFields(_ p: Panel, _ get: @escaping () -> MatrixSpec, _ set: @escaping (MatrixSpec) -> Void) {
    func cell(_ label: String, _ k: WritableKeyPath<MatrixSpec, String>) -> (String, String, (String) -> Void) {
        (label, get()[keyPath: k], { var m = get(); m[keyPath: k] = $0; set(m) })
    }
    p.fields([cell("$x'=$", \.a), cell("$x\\,+$", \.b), cell("$y\\,+$", \.tx)])
    p.fields([cell("$y'=$", \.c), cell("$x+$", \.d), cell("$y+$", \.ty)])
}

/// 导出动画的窗口：二维、三维共用
@MainActor
func recordSheet(_ id: String, app: WebApp, size: CGSize, close: @escaping () -> Void, natural: @escaping (AnimationPlayback.Options) -> Double,
                 key: @escaping () -> String = { "" }, help: String, extra: @escaping (Panel) -> Void = { _ in },
                 start: @escaping (inout AnimationPlayback.Options) -> Void = { _ in }) -> SheetModel {
        let d = UserDefaults.standard
        var auto = d.string(forKey: "videoAuto") != "0", seconds = d.string(forKey: "videoSeconds").flatMap(Double.init) ?? 6
        var fps = d.string(forKey: "videoFPS").flatMap(Int.init) ?? 30, scale = d.string(forKey: "videoScale").flatMap(Double.init) ?? 2
        var gif = d.string(forKey: "videoGIF") == "1", gifFPS = d.string(forKey: "gifFPS").flatMap(Int.init) ?? 20, gifScale = d.string(forKey: "gifScale").flatMap(Double.init) ?? 1
        func options() -> AnimationPlayback.Options {
            var o = AnimationPlayback.Options()
            o.gif = gif; o.fps = gif ? gifFPS : fps; o.scale = gif ? gifScale : scale; o.seconds = auto ? nil : seconds
            return o
        }
        var known: (key: String, value: Double)?
        func pixels(_ k: Double) -> String { let p = AnimationPlayback.pixelSize(size, scale: k); return "\(p.w)×\(p.h)" }
        let m = SheetModel(id, "导出动画", close: close, build: { p in
            p.picker("格式", ["MP4 视频", "GIF 动图"], gif ? 1 : 0, segmented: true) { gif = $0 == 1; d.set(gif ? "1" : "0", forKey: "videoGIF") }
            var o = options(); o.seconds = nil
            let k = "\(o.fps)-" + key()
            if known?.key != k { known = (k, natural(o)) }
            let n = known!.value
            p.picker("时长", ["播放一遍（约 \(AxesLayoutFormat.format(n, decimals: 1)) 秒）", "自己定"], auto ? 0 : 1, segmented: true) { auto = $0 == 0; d.set(auto ? "1" : "0", forKey: "videoAuto") }
            if !auto { p.number("秒数", seconds, 1...30, step: 1, limits: 0.5...AnimationPlayback.maxSeconds, unit: " 秒", decimals: 1) { seconds = $0; d.set("\($0)", forKey: "videoSeconds") } }
            if gif {
                let rates = AnimationPlayback.gifRates, sizes = [0.5, 1, 2]
                p.picker("帧率", rates.map { "\($0) 帧 / 秒" }, rates.firstIndex(of: gifFPS) ?? 1, segmented: true) { gifFPS = rates[$0]; d.set("\(gifFPS)", forKey: "gifFPS") }
                p.picker("清晰度", ["一半（\(pixels(0.5))）", "1 倍（\(pixels(1))）", "2 倍（\(pixels(2))）"], sizes.firstIndex(of: gifScale) ?? 1) { gifScale = sizes[$0]; d.set("\(gifScale)", forKey: "gifScale") }
            } else {
            p.picker("帧率", ["30 帧 / 秒", "60 帧 / 秒"], fps == 60 ? 1 : 0, segmented: true) { fps = $0 == 1 ? 60 : 30; d.set("\(fps)", forKey: "videoFPS") }
            p.picker("清晰度", ["1 倍（\(pixels(1))）", "2 倍（\(pixels(2))）"], scale >= 2 ? 1 : 0, segmented: true) { scale = $0 == 1 ? 2 : 1; d.set("\(scale)", forKey: "videoScale") }
            }
            extra(p)
            p.caption("画面就是画布上现在看到的范围；" + help + (gif ? "GIF 能直接放进 PPT、公众号，自动循环；时间长、画面大时文件会很大，短动画更合适。" : ""))
        }, ok: {
            var o = options()
            start(&o)
            app.videoOptions = o
            app.videoRequest += 1
        })
        m.okTitle = "录制"
        return m
}
