import AppKit
import GeoKernel

/// 宣传视频的各个场景（约 2 分钟）
@MainActor
enum VideoScenes {
    typealias V = VideoTool

    static func all() -> [V.Scene] {
        [opening(), construction(), latex(), functions(), transforms(), solids(), efficiency(), export(), ai()]
    }

    // MARK: - 工具

    static func make(_ script: String, center: Vec2 = .zero, scale: Double = 60) -> Sketch {
        var s = Sketch(objects: try! ConstructionScript.parse(script))
        s.ensureAxisLines()
        s.view = ViewState(center: center, scale: scale)
        return s
    }

    static func set(_ s: inout Sketch, _ name: String, _ def: Definition) {
        guard let i = s.objects.firstIndex(where: { $0.name == name }) else { return }
        s.objects[i].definition = def
    }

    static func value(_ s: Sketch, _ name: String) -> Vec2? {
        Solver.evaluate(s)[s.objects.first { $0.name == name }!.id]?.asPoint
    }

    /// 依次出现：每个名字从 start 开始，间隔 step，各用 dur 秒画出
    static func stagger(_ names: [String], _ t: Double, start: Double, step: Double, dur: Double) -> [String: Double] {
        var out: [String: Double] = [:]
        for (i, n) in names.enumerated() { out[n] = V.seg(t, start + Double(i) * step, start + Double(i) * step + dur) }
        return out
    }

    static let projectDir = FileManager.default.currentDirectoryPath

    static func image(_ path: String) -> CGImage? {
        NSImage(contentsOfFile: projectDir + "/" + path)?.cgImage(forProposedRect: nil, context: nil, hints: nil)
    }

    // MARK: - 0 开场（8 秒）

    static func opening() -> V.Scene {
        let base = make("""
        A = (-5.1, -1.6) [labelDx=-16, labelDy=-18]
        B = (-1.2, -1.7) [labelDx=4, labelDy=-18]
        C = (-3.6, 1.9)
        ab = segment(A, B)
        bc = segment(B, C)
        ca = segment(C, A)
        k = circle3(A, B, C) [color=blue, width=2]
        O = triangleCenter(A, B, C, circumcenter) [color=red, showLabel=false]
        """, center: .zero, scale: 70)
        let icon = image("Icon/icon_1024.png")
        return V.Scene(title: "", duration: 8, captions: []) { t in
            var f = V.Frame(sketch: base)
            f.reveal = stagger(["A", "B", "C"], t, start: 0.3, step: 0.25, dur: 0.5)
                .merging(stagger(["ab", "bc", "ca"], t, start: 0.9, step: 0.35, dur: 0.7)) { a, _ in a }
            f.reveal["k"] = V.seg(t, 2.4, 3.8)
            f.reveal["O"] = V.seg(t, 2.4, 2.8)
            f.overlay = { ctx in
                let a1 = V.seg(t, 3.0, 4.0), a2 = V.seg(t, 3.7, 4.6), a3 = V.seg(t, 4.4, 5.4)
                let x: CGFloat = 520
                if let icon {
                    ctx.saveGState(); ctx.setAlpha(a1)
                    ctx.draw(icon, in: CGRect(x: x, y: 300 + 12 * (1 - a1), width: 76, height: 76))
                    ctx.restoreGState()
                }
                V.text("GeoSketch", at: CGPoint(x: x + 92, y: 312 + 12 * (1 - a1)), size: 50, weight: .semibold, alpha: a1)
                V.text("为数学讲义而生的几何画板", at: CGPoint(x: x, y: 250 + 10 * (1 - a2)), size: 26, weight: .medium, alpha: a2)
                V.text("动态几何 · LaTeX 标注 · 立体几何 · 一键 TikZ", at: CGPoint(x: x, y: 212), size: 17,
                       color: V.accent, alpha: a3)
                V.text("macOS · Swift 原生", at: CGPoint(x: x, y: 184), size: 14, color: CGColor(gray: 0.5, alpha: 1), alpha: a3)
            }
            return f
        }
    }

    // MARK: - 1 作图（14 秒）

    static func construction() -> V.Scene {
        let base = make("""
        A = (-3.2, -1.8) [labelDx=-16, labelDy=-18]
        B = (3.4, -2.0) [labelDx=6, labelDy=-18]
        C = (-0.5, 2.6) [labelDx=-20, labelDy=8]
        ab = segment(A, B)
        bc = segment(B, C)
        ca = segment(C, A)
        m1 = perpendicularBisector(A, B) [color=gray, width=1, dash=dashed]
        m2 = perpendicularBisector(B, C) [color=gray, width=1, dash=dashed]
        O = intersection(m1, m2) [color=red, labelDx=-22, labelDy=2]
        k = circle(O, A) [color=blue, width=2]
        """, center: Vec2(0.3, -1.1), scale: 44)
        return V.Scene(title: "01 · 作图", duration: 14, captions: [
            .init(text: "点、线、圆，一步一步构造", start: 0.8, end: 6.6),
            .init(text: "拖动顶点：垂直平分线、外心、外接圆随之更新", start: 7.0, end: 13.6),
        ]) { t in
            var s = base
            let u = V.seg(t, 7.6, 12.8)
            let c = Vec2(-0.5 + 1.9 * sin(2 * .pi * u), 2.6 - 0.8 * (1 - cos(2 * .pi * u)))
            set(&s, "C", .freePoint(x: c.x, y: c.y))
            var f = V.Frame(sketch: s)
            f.reveal = stagger(["A", "B", "C"], t, start: 0.3, step: 0.3, dur: 0.5)
                .merging(stagger(["ab", "bc", "ca"], t, start: 1.3, step: 0.45, dur: 0.8)) { a, _ in a }
                .merging(stagger(["m1", "m2"], t, start: 3.1, step: 0.5, dur: 0.9)) { a, _ in a }
            f.reveal["O"] = V.seg(t, 4.6, 5.1)
            f.reveal["k"] = V.seg(t, 5.2, 6.6)
            if t > 7.1 && t < 13.4 { f.cursor = (c, t > 7.6 && t < 12.8) }
            return f
        }
    }

    // MARK: - 2 LaTeX 标注（12 秒）

    static func latex() -> V.Scene {
        let base = make(#"""
        A = (-3.4, -1.7) [labelDx=-18, labelDy=-18]
        B = (2.6, -1.7) [labelDx=6, labelDy=-18]
        C = (-3.4, 1.9) [labelDx=-18, labelDy=4]
        ab = segment(A, B)
        bc = segment(B, C) [color=blue, width=2]
        ca = segment(C, A)
        r = angleMark(B, A, C)
        g = angleMark(C, B, A, radius=34) [label="{{angle(C,B,A):0}}^\circ", showLabel=true, fontSize=15, labelDx=-50, labelDy=6]
        T = text(-6.9, 3.7) [label="在\triangle ABC中，\angle A=90^\circ", fontSize=22]
        L1 = text(0.4, 2.1) [label="|BC|={{len(B,C):2}}", fontSize=20]
        L2 = text(0.4, 1.0) [label="\sin B=\frac{|AC|}{|BC|}={{len(A,C)/len(B,C):3}}", fontSize=20]
        """#, center: Vec2(-0.6, 0.6), scale: 62)
        return V.Scene(title: "02 · LaTeX 标注", duration: 12, captions: [
            .init(text: "标注就是 LaTeX：中文与公式自由混排", start: 0.6, end: 5.6),
            .init(text: "测量值写进标注，拖动图形时实时更新", start: 5.9, end: 11.6),
        ]) { t in
            var s = base
            let u = V.seg(t, 5.0, 11.0)
            let cy = 1.9 + 1.3 * sin(2 * .pi * u)
            set(&s, "C", .freePoint(x: -3.4, y: cy))
            var f = V.Frame(sketch: s)
            f.reveal = stagger(["A", "B", "C"], t, start: 0.2, step: 0.15, dur: 0.4)
                .merging(stagger(["ab", "bc", "ca"], t, start: 0.5, step: 0.2, dur: 0.6)) { a, _ in a }
            f.reveal["r"] = V.seg(t, 1.3, 1.8)
            f.reveal["g"] = V.seg(t, 1.5, 2.0)
            f.reveal["T"] = V.seg(t, 2.0, 2.8)
            f.reveal["L1"] = V.seg(t, 3.0, 3.6)
            f.reveal["L2"] = V.seg(t, 3.5, 4.1)
            if t > 4.6 && t < 11.4 { f.cursor = (Vec2(-3.4, cy), t > 5.0 && t < 11.0) }
            return f
        }
    }

    // MARK: - 3 函数（18 秒）

    static func functions() -> V.Scene {
        let base = make(#"""
        u = slider(0, 0, 3, 0.01, 0, 0) [hidden]
        ax = axes()
        f = function("x^3/6-x")
        F = text(4.2, 3.6) [label="y=\frac{x^3}{6}-x", fontSize=22, color=blue]
        Z1 = functionPoint(f, zero, 0) [showLabel=false]
        Z2 = functionPoint(f, zero, 1) [showLabel=false]
        Z3 = functionPoint(f, zero, 2) [showLabel=false]
        M1 = functionPoint(f, extremum, 0) [label="极大值", labelDx=-20, labelDy=10, fontSize=14]
        M2 = functionPoint(f, extremum, 1) [label="极小值", labelDx=-20, labelDy=-26, fontSize=14]
        P = pointOnCurve(f, -3)
        tn = tangent(f, P) [color=red, width=1.8]
        K = text(4.3, -1.7) [label="k=f'(x_0)={{slope(tn):2}}", fontSize=22, color=red]
        S = region(f, "0", "u") [fill=0.3]
        I = text(4.3, -1.7) [label="\int_0^{\sqrt6}f(x)\,dx=-1.5", fontSize=22, color=blue]
        """#, center: Vec2(0.2, 0.6), scale: 52)
        return V.Scene(title: "03 · 函数与解析几何", duration: 18, captions: [
            .init(text: "函数图像：零点与极值点，一点即得", start: 0.8, end: 4.2),
            .init(text: "切线随点移动，斜率实时显示", start: 4.6, end: 11.2),
            .init(text: "曲线下的区域：定积分与面积", start: 11.8, end: 17.6),
        ]) { t in
            var s = base
            let x0 = -3.0 + 6.2 * V.seg(t, 5.0, 11.0)
            set(&s, "P", .pointOnCurve(curve: s.objects.first { $0.name == "f" }!.id, t: x0))
            set(&s, "u", .slider(value: 6.0.squareRoot() * V.seg(t, 12.2, 14.6), min: 0, max: 3, step: 0.01, x: 0, y: 0))
            var f = V.Frame(sketch: s)
            f.opacity["ax"] = V.seg(t, 0, 0.6)
            f.reveal["f"] = V.seg(t, 0.6, 2.4)
            f.reveal["F"] = V.seg(t, 2.0, 2.6)
            f.reveal.merge(stagger(["Z1", "Z2", "Z3"], t, start: 2.5, step: 0.2, dur: 0.4)) { a, _ in a }
            f.reveal.merge(stagger(["M1", "M2"], t, start: 3.2, step: 0.3, dur: 0.45)) { a, _ in a }
            let tangentOn = V.seg(t, 4.0, 4.5) * (1 - V.seg(t, 11.3, 11.9))
            f.reveal["P"] = tangentOn
            f.reveal["tn"] = V.seg(t, 4.1, 4.8)
            f.opacity["tn"] = tangentOn
            f.reveal["K"] = tangentOn
            f.opacity["S"] = V.seg(t, 12.0, 12.4)
            f.reveal["I"] = V.seg(t, 14.6, 15.3)
            return f
        }
    }

    // MARK: - 4 变换与轨迹（14 秒）

    static func transforms() -> V.Scene {
        let sc = 50.0
        let base = make(#"""
        k = slider(0, 0, 12, 0.1, -8.6, 3.6)
        O = (-5.4, 0.2) [labelDx=-16, labelDy=-18]
        A = (-3.0, 0.2) [labelDx=6, labelDy=-18]
        B = (-4.2, 2.0)
        tri = polygon(O, A, B) [fill=0.2]
        img = rotate(tri, O, "30k") [color=purple, fill=0.12]
        T = text(-8.6, -3.0) [label="\theta=30k={{30k:0}}^\circ", fontSize=20, color=purple]
        Ce = (3.4, -0.6) [showLabel=false]
        c = circleRadius(Ce, "1.7") [color=gray]
        P = pointOnCircle(c, 0)
        Q = (6.8, 2.6)
        pq = segment(P, Q) [color=gray, dash=dashed]
        M = midpoint(P, Q) [color=red]
        L = locus(M, P) [color=orange, width=2.5]
        """#, center: Vec2(-0.6, 0.2), scale: sc)
        return V.Scene(title: "04 · 变换与轨迹", duration: 14, captions: [
            .init(text: "旋转角写成 30k：拖动滑块，像跟着转", start: 0.8, end: 7.2),
            .init(text: "轨迹：P 绕圆一周，中点 M 描出一个圆", start: 7.6, end: 13.6),
        ]) { t in
            var s = base
            let kv = 12 * V.seg(t, 1.6, 6.8)
            set(&s, "k", .slider(value: kv, min: 0, max: 12, step: 0.1, x: -8.6, y: 3.6))
            let u = V.seg(t, 8.4, 13.2)
            let cid = s.objects.first { $0.name == "c" }!.id
            set(&s, "P", .pointOnCircle(circle: cid, angle: 2 * .pi * u))
            var f = V.Frame(sketch: s)
            f.reveal = stagger(["O", "A", "B"], t, start: 0.2, step: 0.15, dur: 0.4)
            f.reveal["tri"] = V.seg(t, 0.4, 1.0)
            f.opacity["k"] = V.seg(t, 0.6, 1.1)
            f.reveal["img"] = V.seg(t, 1.2, 1.6)
            f.reveal["T"] = V.seg(t, 1.4, 1.9)
            for n in ["Ce", "c", "Q", "pq", "M"] { f.opacity[n] = V.seg(t, 7.0, 7.8) }
            f.reveal["P"] = V.seg(t, 7.4, 7.9)
            f.reveal["L"] = max(0.001, u)
            f.opacity["L"] = t > 8.4 ? 1 : 0
            if t > 1.1 && t < 7.2 {
                // 光标拖着滑块的圆钮
                f.cursor = (Vec2(-8.6 + 160 * kv / 12 / sc, 3.6), t > 1.6 && t < 6.8)
            }
            return f
        }
    }

    // MARK: - 5 立体几何（16 秒）

    static func solids() -> V.Scene {
        let base = make("""
        S = solid(cuboid, width=3.2, depth=3.2, height=3.2, x=-4.4, y=-2.4)
        P = edgePoint(S, 0, 1, 0.5)
        Q = edgePoint(S, 1, 5, 0.5)
        R = edgePoint(S, 6, 7, 0.5)
        sec = section(P, Q, R) [fill=0.25]
        Cy = solid(cylinder, radius=1.8, height=3.6, x=3.8, y=-2.6)
        U = surfacePoint(Cy, 3.14159, 0.3)
        V = surfacePoint(Cy, 0, 0.75)
        W = surfacePoint(Cy, 4.71239, 0) [labelDx=10, labelDy=-20]
        sec2 = section(U, V, W) [fill=0.25, color=blue]
        """, center: Vec2(-0.2, -0.7), scale: 52)
        let ids = Dictionary(base.objects.map { ($0.name, $0.id) }, uniquingKeysWith: { a, _ in a })
        return V.Scene(title: "05 · 立体几何", duration: 16, captions: [
            .init(text: "过三点作截面，被挡住的边自动画成虚线", start: 1.0, end: 7.4),
            .init(text: "圆柱、圆锥也能截：椭圆、矩形……拖动即变", start: 7.8, end: 15.6),
        ]) { t in
            var s = base
            let pt = 0.5 - 0.35 * sin(.pi * V.seg(t, 4.2, 7.4))
            set(&s, "P", .solidEdgePoint(solid: ids["S"]!, i: 0, j: 1, t: pt))
            let vt = 0.75 + 0.22 * sin(2 * .pi * V.seg(t, 10.6, 15.2))
            set(&s, "V", .solidSurfacePoint(solid: ids["Cy"]!, angle: 0, t: vt))
            var f = V.Frame(sketch: s)
            let cubeOn = V.seg(t, 0.1, 1.0)
            f.opacity["S"] = cubeOn
            for n in ["A", "B", "C", "D", "A_1", "B_1", "C_1", "D_1"] { f.opacity[n] = cubeOn }
            f.reveal.merge(stagger(["P", "Q", "R"], t, start: 1.2, step: 0.25, dur: 0.45)) { a, _ in a }
            f.opacity["sec"] = V.seg(t, 2.4, 3.4)
            let cylOn = V.seg(t, 7.6, 8.4)
            f.opacity["Cy"] = cylOn
            for n in ["O", "O_1"] { f.opacity[n] = cylOn }
            f.reveal.merge(stagger(["U", "V", "W"], t, start: 8.5, step: 0.25, dur: 0.45)) { a, _ in a }
            f.opacity["sec2"] = V.seg(t, 9.6, 10.4)
            return f
        }
    }

    // MARK: - 6 高效：模板库、输入栏、工作区（14 秒，真实界面截图）

    /// 截图里的一个区域（像素坐标，左上为原点）放满画面，带推拉
    static func kenBurns(_ ctx: CGContext, _ img: CGImage, from a: CGRect, to b: CGRect, _ p: Double, alpha: Double = 1) {
        let r = CGRect(x: a.minX + (b.minX - a.minX) * p, y: a.minY + (b.minY - a.minY) * p,
                       width: a.width + (b.width - a.width) * p, height: a.height + (b.height - a.height) * p)
        let k = V.logical.width / r.width
        let W = CGFloat(img.width) * k, H = CGFloat(img.height) * k
        // 图片左上 (0,0) 对应画面左上；画面 y 向上
        let x = -r.minX * k, yTop = V.logical.height + r.minY * k
        ctx.saveGState()
        ctx.setAlpha(alpha)
        ctx.interpolationQuality = .high
        ctx.draw(img, in: CGRect(x: x, y: yTop - H, width: W, height: H))
        ctx.restoreGState()
    }

    /// 在截图坐标的矩形外画高亮框（当前推拉状态下）
    static func highlight(_ ctx: CGContext, _ box: CGRect, view a: CGRect, to b: CGRect, _ p: Double, alpha: Double) {
        let r = CGRect(x: a.minX + (b.minX - a.minX) * p, y: a.minY + (b.minY - a.minY) * p,
                       width: a.width + (b.width - a.width) * p, height: a.height + (b.height - a.height) * p)
        let k = V.logical.width / r.width
        let rect = CGRect(x: (box.minX - r.minX) * k, y: V.logical.height - (box.maxY - r.minY) * k,
                          width: box.width * k, height: box.height * k).insetBy(dx: -4, dy: -4)
        ctx.setStrokeColor(V.accent.copy(alpha: alpha)!)
        ctx.setLineWidth(3)
        ctx.addPath(CGPath(roundedRect: rect, cornerWidth: 8, cornerHeight: 8, transform: nil))
        ctx.strokePath()
    }

    static func efficiency() -> V.Scene {
        let c1 = image("build/video/captures/capture-01.png"), c2 = image("build/video/captures/capture-02.png")
        let c3 = image("build/video/captures/capture-03.png"), c4 = image("build/video/captures/capture-04.png")
        // 截图 2480×1600；16:9 取景
        let full = CGRect(x: 0, y: 103, width: 2480, height: 1395)
        let library = CGRect(x: 880, y: 90, width: 1600, height: 900)
        let input = CGRect(x: 640, y: 905, width: 1240, height: 698)
        let canvas = CGRect(x: 185, y: 150, width: 1720, height: 968)
        return V.Scene(title: "06 · 高效", duration: 14, captions: [
            .init(text: "模板库：常用图形一键插入，也能存自己的模板", start: 0.5, end: 4.4),
            .init(text: "输入栏：像写公式一样作图", start: 4.8, end: 9.6),
            .init(text: "工作区：只显示你常用的工具", start: 10.0, end: 13.6),
        ], captionTop: true) { t in
            var f = V.Frame(sketch: Sketch())
            f.underlay = { ctx in
                if t < 4.6, let c1 {
                    let p = V.seg(t, 0.4, 3.0)
                    kenBurns(ctx, c1, from: full, to: library, p)
                    highlight(ctx, CGRect(x: 2005, y: 185, width: 470, height: 1405), view: full, to: library, p,
                              alpha: V.seg(t, 1.4, 2.2) * (1 - V.seg(t, 4.0, 4.5)))
                } else if t < 9.9, let c2, let c3 {
                    let p = V.seg(t, 4.6, 6.0), back = V.seg(t, 7.6, 9.0)
                    let view = { (q: Double) -> (CGRect, CGRect, Double) in q < 1 ? (full, input, p) : (input, canvas, back) }
                    let (a, b, q) = view(back > 0 ? 1 : 0)
                    // 输入完成后切到结果：内切圆出现
                    let swap = V.seg(t, 7.0, 7.6)
                    kenBurns(ctx, c2, from: a, to: b, q, alpha: 1)
                    kenBurns(ctx, c3, from: a, to: b, q, alpha: swap)
                    highlight(ctx, CGRect(x: 1115, y: 1545, width: 590, height: 45), view: a, to: b, q,
                              alpha: V.seg(t, 5.6, 6.2) * (1 - V.seg(t, 7.0, 7.5)))
                } else if let c4 {
                    let p = V.seg(t, 10.0, 13.6)
                    kenBurns(ctx, c4, from: full, to: CGRect(x: 380, y: 160, width: 1680, height: 945), p)
                }
            }
            return f
        }
    }

    // MARK: - 7 导出 TikZ（14 秒）

    static func export() -> V.Scene {
        let dir = projectDir + "/build/tikz-compare/promo/"
        let canvasImg = NSImage(contentsOfFile: dir + "app.png")?.cgImage(forProposedRect: nil, context: nil, hints: nil)
        let code = (try? String(contentsOfFile: dir + "snippet.tex", encoding: .utf8))?.components(separatedBy: .newlines) ?? []
        let pdf = CGPDFDocument(URL(fileURLWithPath: dir + "figure.pdf") as CFURL)
        func fit(_ size: CGSize, in box: CGRect) -> CGRect {
            let k = min(box.width / size.width, box.height / size.height)
            return CGRect(x: box.midX - size.width * k / 2, y: box.midY - size.height * k / 2, width: size.width * k, height: size.height * k)
        }
        return V.Scene(title: "07 · 导出", duration: 14, captions: [
            .init(text: "一键导出 TikZ：可直接粘贴进 LaTeX 讲义", start: 0.6, end: 6.6),
            .init(text: "编译结果与画布一致，也能导出 PDF、PNG", start: 7.0, end: 13.6),
        ]) { t in
            var f = V.Frame(sketch: Sketch())
            f.underlay = { ctx in
                let a1 = 1 - V.seg(t, 6.4, 7.0)
                if a1 > 0 {
                    // 左：画布；右：代码面板逐行出现
                    ctx.saveGState(); ctx.setAlpha(a1)
                    if let canvasImg {
                        ctx.interpolationQuality = .high
                        ctx.draw(canvasImg, in: fit(CGSize(width: canvasImg.width, height: canvasImg.height),
                                                    in: CGRect(x: 30, y: 80, width: 420, height: 400)))
                    }
                    let panel = CGRect(x: 480, y: 80, width: 455, height: 380)
                    ctx.setFillColor(CGColor(srgbRed: 0.12, green: 0.13, blue: 0.16, alpha: 1))
                    ctx.addPath(CGPath(roundedRect: panel, cornerWidth: 10, cornerHeight: 10, transform: nil)); ctx.fillPath()
                    ctx.saveGState(); ctx.clip(to: panel.insetBy(dx: 8, dy: 8))
                    let shown = Int(Double(code.count) * V.lin(t, 0.8, 5.8))
                    let lineH: CGFloat = 13.5
                    let first = max(0, shown - 25)
                    for (i, line) in code[first..<min(shown, code.count)].enumerated() {
                        let color: CGColor = line.hasPrefix("%") ? CGColor(srgbRed: 0.5, green: 0.65, blue: 0.5, alpha: 1)
                            : (line.hasPrefix("\\draw") || line.hasPrefix("\\fill") ? CGColor(srgbRed: 0.6, green: 0.8, blue: 1, alpha: 1)
                               : CGColor(gray: 0.88, alpha: 1))
                        V.text(String(line.prefix(80)), at: CGPoint(x: panel.minX + 14, y: panel.maxY - 24 - CGFloat(i) * lineH),
                               size: 9.5, color: color, mono: true)
                    }
                    ctx.restoreGState()
                    V.text("TikZ", at: CGPoint(x: panel.maxX - 44, y: panel.maxY + 8), size: 14, weight: .semibold, color: V.accent)
                    ctx.restoreGState()
                }
                let a2 = V.seg(t, 6.8, 7.6)
                if a2 > 0 {
                    ctx.saveGState(); ctx.setAlpha(a2)
                    let w: CGFloat = 400, h: CGFloat = 340
                    for (i, label) in ["画布", "TikZ 编译结果"].enumerated() {
                        let box = CGRect(x: 60 + CGFloat(i) * (w + 40), y: 90, width: w, height: h)
                        ctx.setStrokeColor(CGColor(gray: 0.85, alpha: 1)); ctx.setLineWidth(1)
                        ctx.addPath(CGPath(roundedRect: box, cornerWidth: 8, cornerHeight: 8, transform: nil)); ctx.strokePath()
                        V.text(label, at: CGPoint(x: box.midX, y: box.maxY + 12), size: 16, weight: .semibold,
                               color: i == 0 ? V.ink : V.accent, center: true)
                        let inner = box.insetBy(dx: 12, dy: 12)
                        if i == 0, let canvasImg {
                            ctx.draw(canvasImg, in: fit(CGSize(width: canvasImg.width, height: canvasImg.height), in: inner))
                        } else if i == 1, let page = pdf?.page(at: 1) {
                            let mb = page.getBoxRect(.mediaBox)
                            let r = fit(mb.size, in: inner)
                            ctx.saveGState()
                            ctx.translateBy(x: r.minX, y: r.minY)
                            ctx.scaleBy(x: r.width / mb.width, y: r.height / mb.height)
                            ctx.drawPDFPage(page)
                            ctx.restoreGState()
                        }
                    }
                    ctx.restoreGState()
                }
            }
            return f
        }
    }

    // MARK: - 8 AI 与结尾（12 秒）

    static func ai() -> V.Scene {
        let thumb = make("""
        A = (-3.4, -1.6) [labelDx=-14, labelDy=-16]
        B = (3.6, -1.6) [labelDx=4, labelDy=-16]
        C = (2.8, 2.4)
        ab = segment(A, B)
        bc = segment(B, C)
        ca = segment(C, A)
        k = incircle(A, B, C) [color=blue, width=1]
        O = triangleCenter(A, B, C, circumcenter) [color=red, labelDx=-18, labelDy=-18]
        G = triangleCenter(A, B, C, centroid) [color=red, labelDx=-4, labelDy=-21]
        H = triangleCenter(A, B, C, orthocenter) [color=red, labelDx=-16, labelDy=-20]
        I = triangleCenter(A, B, C, incenter) [color=blue]
        e = segment(O, H) [color=gray, width=1, dash=dashed]
        """, center: Vec2(0.1, 0.35), scale: 44)
        let icon = image("Icon/icon_1024.png")
        let ask = "帮我做一个“三角形四心”的模板，放进平面几何"
        let reply = "好的，已用 create_template 新建模板“三角形四心”（平面几何），包含外心、内心、重心、垂心、欧拉线和内切圆。"
        return V.Scene(title: "08 · AI 助手", duration: 12, captions: [
            .init(text: "接入 MCP：让 AI 帮你画图、整理模板", start: 0.6, end: 6.8),
        ], titleEnd: 6.8) { t in
            var f = V.Frame(sketch: Sketch())
            f.underlay = { ctx in
                let a = 1 - V.seg(t, 6.6, 7.2)
                if a > 0 {
                    ctx.saveGState(); ctx.setAlpha(a)
                    // 对话气泡（打字效果）
                    func bubble(_ text: String, x: CGFloat, y: CGFloat, w: CGFloat, user: Bool, chars: Int) {
                        let shown = String(text.prefix(chars))
                        let para = NSMutableParagraphStyle(); para.lineSpacing = 3
                        let attr = NSAttributedString(string: shown, attributes: [.font: V.font(15), .paragraphStyle: para,
                            .foregroundColor: user ? NSColor.white : NSColor(cgColor: V.ink)!])
                        let full = NSAttributedString(string: text, attributes: [.font: V.font(15), .paragraphStyle: para])
                        let h = full.boundingRect(with: CGSize(width: w - 28, height: 400), options: .usesLineFragmentOrigin).height
                        let rect = CGRect(x: x, y: y - h - 20, width: w, height: h + 20)
                        ctx.setFillColor(user ? V.accent : CGColor(gray: 0.94, alpha: 1))
                        ctx.addPath(CGPath(roundedRect: rect, cornerWidth: 14, cornerHeight: 14, transform: nil)); ctx.fillPath()
                        attr.draw(with: rect.insetBy(dx: 14, dy: 10), options: .usesLineFragmentOrigin)
                    }
                    V.text("你", at: CGPoint(x: 450, y: 452), size: 12, color: CGColor(gray: 0.5, alpha: 1))
                    bubble(ask, x: 120, y: 446, w: 360, user: true, chars: Int(Double(ask.count) * V.lin(t, 0.6, 2.2)))
                    if t > 2.6 {
                        V.text("AI 助手（MCP）", at: CGPoint(x: 120, y: 352), size: 12, color: CGColor(gray: 0.5, alpha: 1))
                        bubble(reply, x: 120, y: 346, w: 360, user: false, chars: Int(Double(reply.count) * V.lin(t, 2.8, 4.6)))
                    }
                    // 右：模板库里出现新模板
                    let m = V.seg(t, 4.6, 5.4)
                    if m > 0 {
                        let card = CGRect(x: 530, y: 118 - 10 * (1 - m), width: 380, height: 330)
                        ctx.saveGState(); ctx.setAlpha(m)
                        ctx.setShadow(offset: CGSize(width: 0, height: -3), blur: 14, color: CGColor(gray: 0, alpha: 0.18))
                        ctx.setFillColor(CGColor(gray: 1, alpha: 1))
                        ctx.addPath(CGPath(roundedRect: card, cornerWidth: 12, cornerHeight: 12, transform: nil)); ctx.fillPath()
                        ctx.setShadow(offset: .zero, blur: 0)
                        V.text("模板库 · 平面几何", at: CGPoint(x: card.minX + 16, y: card.maxY - 30), size: 13, color: CGColor(gray: 0.45, alpha: 1))
                        ctx.saveGState()
                        ctx.translateBy(x: card.minX + 15, y: card.minY + 44)
                        let vp = Viewport(thumb.view, size: CGSize(width: 350, height: 240))
                        SketchRenderer(sketch: thumb, geometry: Solver.solve(thumb).geometry, viewport: vp).draw(in: ctx)
                        ctx.restoreGState()
                        V.text("三角形四心", at: CGPoint(x: card.midX, y: card.minY + 16), size: 15, weight: .semibold, center: true)
                        ctx.restoreGState()
                    }
                    ctx.restoreGState()
                }
                // 结尾卡片
                let e = V.seg(t, 7.0, 8.0), e2 = V.seg(t, 7.8, 8.8), e3 = V.seg(t, 8.6, 9.6)
                if e > 0 {
                    if let icon {
                        ctx.saveGState(); ctx.setAlpha(e)
                        ctx.draw(icon, in: CGRect(x: 480 - 48, y: 318 + 8 * (1 - e), width: 96, height: 96))
                        ctx.restoreGState()
                    }
                    V.text("GeoSketch", at: CGPoint(x: 480, y: 262), size: 44, weight: .semibold, alpha: e, center: true)
                    V.text("为数学讲义而生的几何画板", at: CGPoint(x: 480, y: 226), size: 20, weight: .medium, alpha: e2, center: true)
                    V.text("作图 · LaTeX · 函数 · 立体几何 · TikZ · AI", at: CGPoint(x: 480, y: 190), size: 15, color: V.accent, alpha: e2, center: true)
                    V.text("github.com/Allen-Lofy/GeoSketch", at: CGPoint(x: 480, y: 140), size: 15,
                           color: CGColor(gray: 0.4, alpha: 1), alpha: e3, center: true, mono: true)
                }
            }
            return f
        }
    }
}
