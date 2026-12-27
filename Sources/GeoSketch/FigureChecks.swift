import Foundation
import GeoKernel

/// 取景和程序能查出来的版面问题。Mac 版、Windows 版（网页内核）、MCP 共用
@MainActor
enum FigureChecks {
    /// 全部内容正好放得下的视图。文字的大小不随缩放变，所以来回算几次
    static func fitting(_ e: EditorModel, padding: CGFloat = 50, maxScale: Double = 100, including extra: [Vec2] = []) -> ViewState? {
        func fit(_ more: [Vec2]) -> ViewState? {
            SketchRenderer.fittingView(for: e.sketch, geometry: e.geometry, size: e.viewSize, padding: padding, including: extra + more)
                .map { ViewState(center: $0.center, scale: min($0.scale, maxScale)) }
        }
        guard var v = fit([]) else { return nil }
        for _ in 0..<4 {
            let vp = Viewport(v, size: e.viewSize)
            let corners = e.sketch.objects.filter { $0.kind == .text && !$0.hidden }.flatMap { o -> [Vec2] in
                guard let r = SketchRenderer.labelRect(o, geometry: e.geometry, viewport: vp, context: e.evalContext, layout: [:]) else { return [] }
                return [vp.toWorld(CGPoint(x: r.minX, y: r.minY)), vp.toWorld(CGPoint(x: r.maxX, y: r.maxY))]
            }
            guard !corners.isEmpty, let w = fit(corners) else { break }
            v = w
        }
        return v
    }

    /// “适应画面”（⌘0）：图形连同标注正好放满。无限延伸的函数、曲线没有边界，看关键的地方（零点、极值、端点、原点附近）；
    /// 只有一个点时不放大，保持 100%
    static func viewAll(_ e: EditorModel, padding: CGFloat = 40) -> ViewState? {
        let g = e.geometry
        var key: [Vec2] = [], open = false
        for o in e.sketch.objects where !o.hidden {
            if case .axisLine = o.definition { continue }
            switch g[o.id] {
            case .axes?:
                if case .axes(let a) = o.definition, a.showXAxis || a.showYAxis { key.append(.zero) }
            case .function(let f)?:
                if f.tMin != nil, f.tMax != nil { key += drawn(f); continue }
                open = true
                // 离原点最近的几个，sin x 这类有无数个
                for ps in [FunctionFeatures.zeros(f), FunctionFeatures.extrema(f)] {
                    key += ps.filter { abs($0.x) <= 50 && abs($0.y) < 1e4 }.sorted { abs($0.x) < abs($1.x) }.prefix(4)
                }
                key += [0, f.tMin, f.tMax].compactMap { $0 }.compactMap { x in f.point(at: x).flatMap { $0.y.isFinite && abs($0.y) < 1e4 ? $0 : nil } }
            case .implicit(let c)?:
                let pts = c.samples(in: Vec2(-10, -10), Vec2(10, 10), pixel: 0.05).flatMap { $0 }
                if pts.contains(where: { max(abs($0.x), abs($0.y)) > 9.8 }) {
                    open = true
                    if let p = pts.min(by: { $0.length < $1.length }) { key.append(p) }
                } else { key += pts }
            case .conic(let k)? where k.kind != .ellipse:
                open = true
                let r = 2 * max(k.a, k.c)
                key += [k.center + k.axis * r, k.center + k.normal * r, k.center - k.normal * r]
                if k.kind == .hyperbola { key.append(k.center - k.axis * r) }
            case .line(let l)? where !l.kind.isFinite: open = true
            default: break
            }
        }
        func bounds(_ more: [Vec2]) -> (lo: Vec2, hi: Vec2)? {
            SketchRenderer.worldBounds(for: e.sketch, geometry: g, including: key + more, showInk: e.showInk)
        }
        guard let b = bounds([]) else { return nil }
        if open {
            // 曲线伸出去的样子也要看得见：四周多留一些，至少 6 × 4.5
            let c = (b.lo + b.hi) / 2, w = max(6, (b.hi.x - b.lo.x) * 1.3) / 2, h = max(4.5, (b.hi.y - b.lo.y) * 1.3) / 2
            key += [c - Vec2(w, h), c + Vec2(w, h)]
        } else if max(b.hi.x - b.lo.x, b.hi.y - b.lo.y) < 1e-6 {
            return ViewState(center: b.lo, scale: ViewState().scale)
        }
        func fit(_ more: [Vec2]) -> ViewState? {
            SketchRenderer.fittingView(for: e.sketch, geometry: g, size: e.viewSize, padding: padding, including: key + more, showInk: e.showInk)
        }
        // 标注、滑块、按钮的大小不随缩放变，来回算几次
        guard var v = fit([]) else { return nil }
        for _ in 0..<4 {
            let vp = Viewport(v, size: e.viewSize)
            let rects = e.sketch.objects.filter { !$0.hidden }.compactMap { o -> CGRect? in
                switch g[o.id] {
                case .slider(let s)?:
                    let (p, len) = SketchRenderer.sliderTrack(s, vp)
                    return CGRect(x: p.x - 8, y: p.y - 8, width: len + 16, height: 34)
                case .button?: return SketchRenderer.buttonRect(o, sketch: e.sketch, active: false, viewport: vp)
                case .function?, .implicit?, .axes?: return nil       // 这些标注自己会待在画面里
                case .line(let l)? where !l.kind.isFinite: return nil
                default: return SketchRenderer.labelRect(o, geometry: g, viewport: vp, context: e.evalContext, layout: [:])
                }
            }
            let corners = rects.filter { $0.width < vp.size.width * 0.8 }.flatMap { [vp.toWorld(CGPoint(x: $0.minX, y: $0.minY)), vp.toWorld(CGPoint(x: $0.maxX, y: $0.maxY))] }
            guard !corners.isEmpty, let w = fit(corners) else { break }
            v = w
        }
        return v
    }

    /// 靠近竖直渐近线时，最靠近极点的样本随步长剧变。用中间八成样本判断长尾，
    /// 取景和自动轴范围共用同一段。只影响取景，不截断函数的定义域。
    private static func curveExtent(_ f: FunctionGeom, forAxes: Bool) -> [Vec2] {
        guard let a = f.tMin, let b = f.tMax, b > a else { return [] }
        let count = forAxes ? 160 : 120
        let pts = (0...count).compactMap { f.point(at: a + (b - a) * Double($0) / Double(count)) }.filter(\.isFinite)
        let ys = pts.map(\.y).sorted(), n = ys.count
        if f.isGraph, n > 20 {
            let k = n / 10, span = max(3, (b - a) * 0.45)
            if ys[n - 1] - ys[0] > max(span, 4 * (ys[n - 1 - k] - ys[k])) {
                // 样本数为偶数时取中间两个的平均值，避免偏向双曲线的某一支。
                let center = (ys[(n - 1) / 2] + ys[n / 2]) / 2
                let kept = pts.filter { abs($0.y - center) <= span }
                if kept.count >= n / 5 { return kept }
            }
        }
        if forAxes {
            guard n > 20 else { return pts.filter { abs($0.y) < 8 } }
            let k = n / 20, lo = ys[k], hi = ys[n - 1 - k]
            if ys[n - 1] - ys[0] <= 3 * (hi - lo) + 1e-9 { return pts }
            return pts.filter { $0.y > min(-8, lo) && $0.y < max(8, hi) }
        }
        guard n > 8 else { return [] }
        let lo = ys[n / 20], hi = ys[n - 1 - n / 20], m = max(1, hi - lo)
        return pts.filter { $0.y > lo - m && $0.y < hi + m }
    }

    static func covered(_ f: FunctionGeom) -> [Vec2] { curveExtent(f, forAxes: true) }
    private static func drawn(_ f: FunctionGeom) -> [Vec2] { curveExtent(f, forAxes: false) }

    /// 取景时还要看到的位置：函数、参数曲线有限的定义域里的样子；有无限长的坐标轴或函数时，原点周围
    static func framing(_ s: Sketch, _ g: [UUID: Geometry]) -> [Vec2] {
        var out: [Vec2] = [], wide = false
        for o in s.objects where !o.hidden {
            switch g[o.id] {
            case .axes?:
                if case .axes(let a) = o.definition, a.showXAxis && !a.xFinite || a.showYAxis && !a.yFinite || !a.showXAxis && !a.showYAxis && a.showGrid { wide = true }
            case .function(let f)?:
                guard let a = f.tMin, let b = f.tMax, b > a else { wide = true; continue }
                out += drawn(f)
            default: break
            }
        }
        if wide { out += [Vec2(-4, -3), Vec2(4, 3)] }
        return out
    }

    /// 互相压住的标签
    static func labelClashes(_ e: EditorModel) -> [String] {
        var boxes: [(String, CGRect)] = [], out: [String] = []
        for o in e.sketch.objects where !o.hidden && (o.label.visible || o.kind == .text) && o.kind != .axes {
            guard let r = SketchRenderer.labelRect(o, geometry: e.geometry, viewport: e.viewport, context: e.evalContext, layout: e.labelLayout) else { continue }
            let q = r.insetBy(dx: 1, dy: 1)
            for (n, b) in boxes where b.intersects(q) { out.append("\(o.name) 与 \(n)") }
            boxes.append((o.name, q))
        }
        return out
    }

    /// 字母压在线上（擦到边不算）。fixed：位置固定的，打开自动避让就能躲开；auto：已经在避让，是太挤了
    static func labelsOnLines(_ e: EditorModel) -> (auto: [String], fixed: [String]) {
        let vp = e.viewport
        var segs: [(owner: UUID, a: Vec2, b: Vec2)] = []
        func path(_ id: UUID, _ ps: [Vec2]) {
            let q = ps.map { p -> Vec2 in let s = vp.toScreen(p); return Vec2(s.x, s.y) }
            for i in q.indices.dropFirst() where q[i].distance(to: q[i - 1]) < 1e5 { segs.append((id, q[i - 1], q[i])) }
        }
        for o in e.sketch.objects where !o.hidden {
            switch e.geometry[o.id] {
            case .line(let l)? where l.kind.isFinite: path(o.id, [l.p, l.q])
            case .circle(let c, let r)?: path(o.id, (0...90).map { c + Vec2(cos(Double($0) * .pi / 45), sin(Double($0) * .pi / 45)) * r })
            case .arc(let a)?: path(o.id, (0...40).map { a.point(at: a.start + a.sweep * Double($0) / 40) })
            case .function(let f)?:
                if let a = f.tMin, let b = f.tMax, b > a { path(o.id, (0...160).compactMap { f.point(at: a + (b - a) * Double($0) / 160) }) }
            case .conic(let k)? where k.kind == .ellipse: k.samples(in: .zero, .zero, count: 90).forEach { path(o.id, $0) }
            default: break
            }
        }
        var auto: [String] = [], fixed: [String] = []
        for o in e.sketch.objects where !o.hidden && o.label.visible && o.kind == .point {
            guard let r = SketchRenderer.labelRect(o, geometry: e.geometry, viewport: vp, context: e.evalContext, layout: e.labelLayout) else { continue }
            let q = r.insetBy(dx: min(3, r.width * 0.2), dy: min(3, r.height * 0.2)), box = LabelLayout.Box(x: q.minX, y: q.minY, w: q.width, h: q.height)
            guard segs.contains(where: { box.length(of: $0.a, $0.b) > 3 }) else { continue }
            if o.label.auto { auto.append(o.name) } else { fixed.append(o.name) }
        }
        return (auto, fixed)
    }

    /// 字母压线的提示
    static func pressed(_ e: EditorModel) -> [String] {
        let p = labelsOnLines(e)
        return (p.auto.isEmpty ? [] : ["字母压在线上（太挤，避不开）：\(p.auto.joined(separator: "、"))。把那里的点拉开一些，或者给大一点的 width、height"])
            + (p.fixed.isEmpty ? [] : ["字母压在线上（位置是固定的）：\(p.fixed.joined(separator: "、"))。脚本里去掉 autoLabel=false、labelDx、labelDy；文件用 edit_objects 的 relabel=true 重新避让"])
    }

    /// 多半是画漏、画错了的地方：角的一边没画、曲线刚过交点就断、立体里两条线在画面上重合
    static func slips(_ e: EditorModel) -> [String] {
        let s = e.sketch, g = e.geometry, shown = s.objects.filter { !$0.hidden }
        var out: [String] = []
        // 画出来的线（角的边可以是线段、多边形的边、坐标轴、立体的棱、圆弧的半径）
        var lines: [(a: Vec2, b: Vec2, long: Bool)] = []
        for o in shown {
            switch g[o.id] {
            case .line(let l)?: lines.append((l.p, l.q, !l.kind.isFinite))
            case .polygon(let p)?: for i in p.indices { lines.append((p[i], p[(i + 1) % p.count], false)) }
            case .solid(let d)?: for x in d.segments { lines.append((x.a, x.b, false)) }
            case .axes?: lines += [(Vec2(-1, 0), Vec2(1, 0), true), (Vec2(0, -1), Vec2(0, 1), true)]
            case .arc(let a)? where a.sector: for t in [a.start, a.start + a.sweep] { lines.append((a.center, a.point(at: t), false)) }
            default: break
            }
        }
        /// 从 v 出发朝 p 的方向上有没有画出来的线
        func drawn(_ v: Vec2, _ p: Vec2) -> Bool {
            let d = (p - v).normalized, size = max(1e-9, (p - v).length)
            return lines.contains { l in
                let u = l.b - l.a, n = u.length
                guard n > 1e-9, abs(u.cross(d)) < 1e-4 * n, abs((v - l.a).cross(u)) < 1e-4 * n * max(1, n) else { return false }
                let x = (l.a - v).dot(d), y = (l.b - v).dot(d)
                return l.long || max(x, y) > 0.05 * size && min(x, y) < 0.05 * size
            }
        }
        for o in shown {
            guard case .angleMark(let a, let v, let c, _) = o.definition, let p = g[a]?.asPoint, let q = g[v]?.asPoint, let r = g[c]?.asPoint else { continue }
            let miss = [(a, p), (c, r)].filter { !drawn(q, $0.1) }.compactMap { s[$0.0]?.name }
            if !miss.isEmpty { out.append("角 \(o.name) 的边 \(miss.map { "\(s[v]?.name ?? "")\($0)" }.joined(separator: "、")) 没有画出来") }
        }
        // 交点几乎就在曲线的端点上（正好在端点上的是题目给的范围，不算）
        for o in shown {
            guard case .intersection(let a, let b, _) = o.definition, let p = g[o.id]?.asPoint else { continue }
            for id in [a, b] {
                guard let f = s[id], !f.hidden, case .function(let k)? = g[id], k.isBaseGraph, let lo = k.tMin, let hi = k.tMax, hi > lo else { continue }
                for end in [lo, hi] where abs(p.x - end) < 0.05 * (hi - lo) && abs(p.x - end) > 1e-6 { out.append("曲线 \(f.name) 刚过交点 \(o.name) 就断了，范围往外多画一段") }
            }
        }
        // 立体里不共线的线和点，在画面上叠在一起
        let r = Solver.solve(s), dots = shown.compactMap { o in r.space[o.id].map { (o, $0) } }
        for o in shown {
            guard case .lineThrough(let a, let b, .segment) = o.definition, let p = r.space[a], let q = r.space[b], p.solid == q.solid,
                  let x = g[a]?.asPoint, let y = g[b]?.asPoint, x.distance(to: y) > 1e-6 else { continue }
            let hit = dots.filter { d, k in
                guard d.id != a, d.id != b, k.solid == p.solid, let z = g[d.id]?.asPoint else { return false }
                let t = (z - x).dot(y - x) / (y - x).lengthSquared
                return t > 0.03 && t < 0.97 && abs((z - x).cross(y - x)) / (y - x).length * e.sketch.view.scale < 3 && (k.p - p.p).cross(q.p - p.p).length > 1e-3 * (q.p - p.p).length
            }.map(\.0.name)
            if !hit.isEmpty { out.append("线段 \(o.name) 在画面上正好和 \(hit.joined(separator: "、")) 重合，看不清：给 solid 换个角度，例如 angle=30") }
        }
        return out
    }

    /// 压在图形上的文本
    static func textOverlaps(_ e: EditorModel) -> [String] {
        var marks: [CGPoint] = []
        let vp = e.viewport
        func add(_ p: Vec2) { marks.append(vp.toScreen(p)) }
        func line(_ a: Vec2, _ b: Vec2) { for i in 0...60 { add(a + (b - a) * (Double(i) / 60)) } }
        for o in e.sketch.objects where !o.hidden {
            switch e.geometry[o.id] {
            case .point(let p)? where o.style.showDot: add(p)
            case .line(let l)? where l.kind.isFinite: line(l.p, l.q)
            case .circle(let c, let r)?: for i in 0..<90 { add(c + Vec2(cos(Double(i) * .pi / 45), sin(Double(i) * .pi / 45)) * r) }
            case .arc(let a)?: for i in 0...40 { add(a.point(at: a.start + a.sweep * Double(i) / 40)) }
            case .solid(let g)?: g.segments.forEach { line($0.a, $0.b) }
            case .function(let f)?:
                if let a = f.tMin, let b = f.tMax, b > a { for i in 0...120 { if let p = f.point(at: a + (b - a) * Double(i) / 120) { add(p) } } }
            case .conic(let k)? where k.kind == .ellipse: k.samples(in: .zero, .zero, count: 90).flatMap { $0 }.forEach(add)
            default: break
            }
        }
        return e.sketch.objects.filter { $0.kind == .text && !$0.hidden }.compactMap { o in
            guard let r = SketchRenderer.labelRect(o, geometry: e.geometry, viewport: vp, context: e.evalContext, layout: e.labelLayout) else { return nil }
            return marks.contains { r.insetBy(dx: 1, dy: 1).contains($0) } ? o.name : nil
        }
    }
}
