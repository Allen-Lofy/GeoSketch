import AppKit
import SwiftUI
import Combine
import UniformTypeIdentifiers
import GeoKernel

extension EditorModel {
    // MARK: - 命中检测（屏幕坐标）

    /// 命中范围的倍数：手指比鼠标粗，iPad 上放宽（Apple Pencil、触控板仍是 1）
    static var reach = 1.0

    private var acceptsImplicitCurve: Bool {
        switch tool {
        case .trim, .tangent, .region, .fill: return false
        case .intersection:
            if let first = pending.first, case .implicit? = geometry[first] { return false }
            return true
        default: return true
        }
    }

    /// 锁定的图片当作背景，平时点不到；右键菜单用 includeLockedImages 才能选中它来解锁
    func hitTest(_ p: CGPoint, kinds: Set<ObjectKind>? = nil, includeLockedImages: Bool = false, onlyPreview: UUID? = nil) -> UUID? {
        let vp = viewport
        let sketch = onlyPreview == nil ? sketch : display.sketch
        let g = onlyPreview == nil ? geometry : display.geometry, near = 6 * Self.reach
        var best: (id: UUID, priority: Int, dist: Double)?
        for obj in sketch.objects.reversed() where !obj.hidden || showHidden {
            if obj.kind == .ink && !showInk { continue }
            if let onlyPreview, obj.id != onlyPreview { continue }
            if let kinds, !kinds.contains(obj.kind) { continue }
            // 选择工具点坐标轴时选中坐标轴本身；作图工具才把坐标轴当作直线
            if case .axisLine = obj.definition, kinds == nil || !isUsableAxisLine(obj) { continue }
            guard let geo = g[obj.id] else { continue }
            var cand: (Int, Double)?
            switch geo {
            case .point(let w):
                let d = vp.toScreen(w).distance(to: p)
                if d <= obj.style.pointSize + 5 * Self.reach { cand = (0, Double(d)) }
            case .text:
                if let r = SketchRenderer.labelRect(obj, geometry: g, viewport: vp, context: evalContext, layout: labelLayout), r.insetBy(dx: -3, dy: -3).contains(p) {
                    cand = (0, 0)
                }
            case .line(let l):
                let d = vp.toScreen(l).distance(to: p.vec)
                if d <= near { cand = (1, d) }
            case .circle(let c, let r):
                let d = abs(Double(vp.toScreen(c).distance(to: p)) - r * vp.scale)
                if d <= near { cand = (1, d) }
            case .polygon(let pts):
                let sp = pts.map { vp.toScreen($0).vec }
                var dmin = Double.infinity
                for i in sp.indices {
                    let e = LineGeom(p: sp[i], q: sp[(i + 1) % sp.count], kind: .segment)
                    dmin = min(dmin, e.distance(to: p.vec))
                }
                if dmin <= near { cand = (1, dmin) }
                else if GeoMath.polygonContains(sp, p.vec) { cand = (2, 0) }
            case .axes:
                if case .axes(let spec) = obj.definition {
                    var d = Double.infinity
                    if spec.polar {
                        let step = AxesLayout.xStep(spec, scale: vp.scale)
                        guard let layout = AxesPlan.PolarLayout(spec, viewport: vp, step: step) else { continue }
                        if spec.showGrid { d = abs(Double(layout.origin.distance(to: p) - layout.radius)) }
                        for l in layout.axes {
                            d = min(d, LineGeom(p: l.a.vec, q: l.b.vec, kind: .segment).distance(to: p.vec))
                        }
                    } else {
                        let o = vp.toScreen(.zero)
                        let w = vp.toWorld(p), pad = 6 / vp.scale
                        if spec.showXAxis, !spec.xFinite || (w.x > spec.xMin - pad && w.x < spec.xMax + pad) { d = min(d, Double(abs(p.y - o.y))) }
                        if spec.showYAxis, !spec.yFinite || (w.y > spec.yMin - pad && w.y < spec.yMax + pad) { d = min(d, Double(abs(p.x - o.x))) }
                    }
                    if d <= 5 * Self.reach { cand = (3, d) }
                }
            case .implicit:
                guard acceptsImplicitCurve, tool != .point else { continue }
                if let d = curveScreenDistance(geo, to: p, vp), d <= near { cand = (1, d) }
            case .function(let f):
                if let d = functionDistance(f, to: p, vp), d <= near { cand = (1, d) }
            case .angle(let a):
                let c = vp.toScreen(a.vertex)
                let d = Double(c.distance(to: p))
                if d <= a.radius + 4 && d > 3 {
                    var ang = atan2(Double(p.y - c.y), Double(p.x - c.x)) - a.start
                    if a.sweep < 0 { ang = -ang }
                    ang = ang.truncatingRemainder(dividingBy: 2 * .pi)
                    if ang < 0 { ang += 2 * .pi }
                    if ang <= abs(a.sweep) { cand = (2, d) }
                }
            case .conic, .arc, .polyline:
                if let d = curveScreenDistance(geo, to: p, vp), d <= near { cand = (1, d) }
                else if case .arc(let a) = geo, a.sector, a.contains(point: vp.toWorld(p)),
                        vp.toWorld(p).distance(to: a.center) <= a.radius {
                    cand = (2, 0)
                }
            case .slider(let sg):
                let (p0, len) = SketchRenderer.sliderTrack(sg, vp)
                if CGRect(x: p0.x - 10, y: p0.y - 10, width: len + 20, height: 34).contains(p) { cand = (0, 0) }
            case .solid(let sg):
                var dmin = Double.infinity
                for seg in sg.segments {
                    let e = LineGeom(p: vp.toScreen(seg.a).vec, q: vp.toScreen(seg.b).vec, kind: .segment)
                    dmin = min(dmin, e.distance(to: p.vec))
                }
                for arc in sg.arcs {
                    for i in 0...48 {
                        let t = arc.t0 + (arc.t1 - arc.t0) * Double(i) / 48
                        dmin = min(dmin, Double(vp.toScreen(arc.point(t)).distance(to: p)))
                    }
                }
                if dmin <= near { cand = (1, dmin) }
            case .fill(let f):
                if f.contains(vp.toWorld(p)) { cand = (2, 1) }   // 和多边形内部同级，略让给多边形
            case .grid(let a, let b):
                guard case .grid(let g) = obj.definition else { break }
                let w = vp.toWorld(p), pad = near / vp.scale
                guard w.x >= a.x - pad, w.x <= b.x + pad, w.y >= a.y - pad, w.y <= b.y + pad else { break }
                func gap(_ v: Double, _ cell: Double) -> Double { abs(v - (v / cell).rounded() * cell) * vp.scale }
                let q = w - g.origin
                var d = Double.infinity
                if g.showGrid { d = min(gap(q.x, g.cell.x), gap(q.y, g.cell.y)) }
                if g.axes.showXAxis { d = min(d, abs(q.y) * vp.scale) }
                if g.axes.showYAxis { d = min(d, abs(q.x) * vp.scale) }
                if d <= 5 * Self.reach { cand = (3, d) }
            case .image(let a, let b):
                let w = vp.toWorld(p)
                if includeLockedImages || !obj.locked, w.x >= a.x, w.x <= b.x, w.y >= a.y, w.y <= b.y { cand = (4, 0) }
            case .ink(let pts):
                let highlighter: Bool = { if case .ink(let s) = obj.definition { return s.highlighter }; return false }()
                let w = SketchRenderer.inkStrokeWidth(obj.style, highlighter: highlighter)
                let tol = max(6.0, w / 2 + 3.0)
                if let d = Self.inkScreenDistance(pts, to: p, vp), d <= tol {
                    cand = (highlighter ? 2 : 1, d)
                }
            case .button:
                let r = SketchRenderer.buttonRect(obj, sketch: sketch, active: activeButtons.contains(obj.id), viewport: vp)
                if r.contains(p) { cand = (-1, 0) }
            case .iterationCopies(let ig):
                cand = hitIteration(ig, to: p, vp: vp)
            case .sequence(let seq):
                cand = hitSequence(seq, style: obj.style, to: p, vp: vp)
            case .undefined:
                break
            }
            if let (pr, d) = cand {
                if best == nil || pr < best!.priority || (pr == best!.priority && d < best!.dist) {
                    best = (obj.id, pr, d)
                }
            }
        }
        return best?.id
    }

    /// 命中数列：点中任一项（点、折线、竖条、Sₙ 空心点、蛛网或极限线）均选中整个数列
    private func hitSequence(_ seq: SequenceGeom, style st: Style, to p: CGPoint, vp: Viewport) -> (Int, Double)? {
        let dotTol = max(7.0, st.pointSize + 4.0)
        var bestDist = Double.infinity

        switch seq.plotStyle {
        case .points, .polyline:
            var prev: CGPoint?
            var prevN = 0
            for t in seq.terms {
                let sp = vp.toScreen(Vec2(Double(t.n), t.value))
                let dx = Double(sp.x - p.x), dy = Double(sp.y - p.y)
                let d = hypot(dx, dy)
                if d <= dotTol { bestDist = min(bestDist, d) }
                if seq.plotStyle == .polyline, let prev, t.n == prevN + 1 {
                    let segD = LineGeom(p: prev.vec, q: sp.vec, kind: .segment).distance(to: p.vec)
                    if segD <= 6 * Self.reach { bestDist = min(bestDist, segD) }
                }
                prev = sp
                prevN = t.n
            }

        case .bars:
            let y0 = vp.toScreen(Vec2(0, 0)).y
            let halfScreen = max(3.0, CGFloat(0.28 * vp.scale))
            for t in seq.terms {
                let sx = vp.toScreen(Vec2(Double(t.n), 0)).x
                guard abs(p.x - sx) <= halfScreen + 3 else { continue }
                let sy = vp.toScreen(Vec2(Double(t.n), t.value)).y
                let loY = min(y0, sy) - 3, hiY = max(y0, sy) + 3
                if p.y >= loY && p.y <= hiY {
                    bestDist = min(bestDist, Double(abs(p.x - sx)))
                }
            }

        case .numberLine:
            for t in seq.terms {
                let sp = vp.toScreen(Vec2(t.value, 0))
                let d = hypot(Double(sp.x - p.x), Double(sp.y - p.y))
                if d <= dotTol { bestDist = min(bestDist, d) }
            }

        case .cobweb:
            if seq.cobwebPoints.count >= 2 {
                for i in 1..<seq.cobwebPoints.count {
                    let a = vp.toScreen(seq.cobwebPoints[i - 1]).vec
                    let b = vp.toScreen(seq.cobwebPoints[i]).vec
                    let d = LineGeom(p: a, q: b, kind: .segment).distance(to: p.vec)
                    if d <= 6 * Self.reach { bestDist = min(bestDist, d) }
                }
            }
            if let fn = seq.cobwebFunc, let d = functionDistance(fn, to: p, vp), d <= 6 * Self.reach {
                bestDist = min(bestDist, d)
            }
        }

        // 前 n 项和 Sₙ 空心点命中
        if seq.showPartialSums, seq.plotStyle != .cobweb {
            for t in seq.terms {
                let w = seq.plotStyle == .numberLine ? Vec2(t.partialSum, 0) : Vec2(Double(t.n), t.partialSum)
                let sp = vp.toScreen(w)
                let d = hypot(Double(sp.x - p.x), Double(sp.y - p.y))
                if d <= dotTol { bestDist = min(bestDist, d) }
            }
        }

        // 极限线 y = L（或数轴模式下 x = L）命中
        if let band = seq.limitBand {
            if seq.plotStyle == .numberLine {
                let xL = vp.toScreen(Vec2(band.limit, 0)).x
                let y0 = vp.toScreen(Vec2(0, 0)).y
                let d = Double(abs(p.x - xL))
                if d <= 6 * Self.reach && abs(p.y - y0) <= 36 { bestDist = min(bestDist, d) }
            } else {
                let yL = vp.toScreen(Vec2(0, band.limit)).y
                let d = Double(abs(p.y - yL))
                if d <= 6 * Self.reach { bestDist = min(bestDist, d) }
            }
        }

        return bestDist.isFinite ? (1, bestDist) : nil
    }

    func hitLabel(_ p: CGPoint) -> UUID? {
        let vp = viewport, g = geometry
        for obj in sketch.objects.reversed() where obj.kind != .text && (!obj.hidden || showHidden) {
            if let r = SketchRenderer.labelRect(obj, geometry: g, viewport: vp, context: evalContext, layout: labelLayout), r.insetBy(dx: -2, dy: -2).contains(p) {
                return obj.id
            }
        }
        return nil
    }

    /// 屏幕点到函数图像的距离（屏幕点）
    func functionDistance(_ f: FunctionGeom, to p: CGPoint, _ vp: Viewport) -> Double? {
        closestOnFunction(f, to: vp.toWorld(p), vp).map { $0.distance * vp.scale }
    }

    /// 函数图像上离 w 最近的参数和距离（世界单位）
    func closestOnFunction(_ f: FunctionGeom, to w: Vec2, _ vp: Viewport) -> (t: Double, distance: Double)? {
        if f.isGraph {
            let r = 20 / vp.scale
            guard var best = f.closestParameter(to: w, near: (w.x - r)...(w.x + r), samples: 40) else { return nil }
            // 局部细化
            let step = 2 * r / 40
            if let fine = f.closestParameter(to: w, near: (best.t - step)...(best.t + step), samples: 20), fine.distance < best.distance {
                best = fine
            }
            return best
        }
        guard let v = f.visibleRange(vp.worldMin, vp.worldMax),
              case let (a, b) = (v.lowerBound, v.upperBound),
              var best = f.closestParameter(to: w, near: a...b, samples: f.isBaseGraph ? 800 : 400) else { return nil }
        let step = (b - a) / (f.isBaseGraph ? 800 : 400)
        if let fine = f.closestParameter(to: w, near: (best.t - step)...(best.t + step), samples: 20), fine.distance < best.distance {
            best = fine
        }
        return best
    }

    /// 曲线（函数图像、圆锥曲线、圆弧）上离 w 最近的参数和点
    func closestOnCurve(_ geo: Geometry, to w: Vec2, _ vp: Viewport) -> (t: Double, point: Vec2, distance: Double)? {
        switch geo {
        case .function(let f):
            guard let best = closestOnFunction(f, to: w, vp), let p = f.point(at: best.t) else { return nil }
            return (best.t, p, best.distance)
        case .conic(let k):
            let t = k.closestParameter(to: w)
            guard let p = k.point(at: t) else { return nil }
            return (t, p, p.distance(to: w))
        case .arc(let a):
            let d = w - a.center
            let t = a.clamp(angle: atan2(d.y, d.x))
            let p = a.point(at: t)
            return (t, p, p.distance(to: w))
        default:
            return nil
        }
    }

    /// 屏幕点到曲线的距离（屏幕点）
    func curveScreenDistance(_ geo: Geometry, to p: CGPoint, _ vp: Viewport) -> Double? {
        switch geo {
        case .implicit(let f):
            return curveScreenDistance(.polyline(f.samples(in: vp.worldMin, vp.worldMax, pixel: 1 / vp.scale)), to: p, vp)
        case .polyline(let runs):
            var dmin = Double.infinity
            for run in runs where run.count >= 2 {
                for i in 1..<run.count {
                    let e = LineGeom(p: vp.toScreen(run[i - 1]).vec, q: vp.toScreen(run[i]).vec, kind: .segment)
                    dmin = min(dmin, e.distance(to: p.vec))
                }
            }
            return dmin
        default:
            return closestOnCurve(geo, to: vp.toWorld(p), vp).map { $0.distance * vp.scale }
        }
    }

    /// 鼠标附近的直线 / 圆 / 函数图像，按距离排序
    func curvesNear(_ p: CGPoint, tolerance: CGFloat = 7, excluding: Set<UUID> = []) -> [UUID] {
        let vp = viewport, g = geometry
        var found: [(UUID, CGFloat)] = []
        for obj in sketch.objects where (!obj.hidden || showHidden) && !excluding.contains(obj.id) && isUsableAxisLine(obj) {
            switch g[obj.id] {
            case .line(let l)?:
                let d = vp.toScreen(l).distance(to: p.vec)
                if d <= tolerance { found.append((obj.id, d)) }
            case .circle(let c, let r)?:
                let d = abs(vp.toScreen(c).distance(to: p) - r * vp.scale)
                if d <= tolerance { found.append((obj.id, d)) }
            case .implicit(let f)?:
                guard acceptsImplicitCurve else { continue }
                if let d = curveScreenDistance(.implicit(f), to: p, vp), d <= tolerance { found.append((obj.id, d)) }
            case .function(let f)?:
                if let d = functionDistance(f, to: p, vp), d <= Double(tolerance) { found.append((obj.id, CGFloat(d))) }
            case let geo? where { if case .conic = geo { return true }; if case .arc = geo { return true }; return false }():
                if let d = curveScreenDistance(geo, to: p, vp), d <= Double(tolerance) { found.append((obj.id, CGFloat(d))) }
            default: break
            }
        }
        return found.sorted { $0.1 < $1.1 }.map(\.0)
    }

    /// 鼠标附近（多条曲线之间）最近的交点
    func nearestIntersection(_ curves: [UUID], to p: CGPoint, tolerance: CGFloat) -> (UUID, UUID, Int)? {
        let vp = viewport, g = geometry
        var best: (UUID, UUID, Int, CGFloat)?
        for i in curves.indices {
            for j in curves.indices where j > i {
                guard let ga = g[curves[i]], let gb = g[curves[j]] else { continue }
                for (br, pt) in GeoMath.intersections(ga, gb).enumerated() {
                    guard let pt else { continue }
                    let d = vp.toScreen(pt).distance(to: p)
                    if d <= tolerance && (best == nil || d < best!.3) { best = (curves[i], curves[j], br, d) }
                }
            }
        }
        return best.map { ($0.0, $0.1, $0.2) }
    }

    /// 输入面板开着时点画布：命中角标记/滑块 → 填名字；命中点 → 攒三个点写 directedAngle
    func sheetPick(at p: CGPoint) {
        guard case .valuePrompt(.angle(let a, let v, _))? = activeSheet else { return }
        // 先在点击处找；角标记的弧很细，找不到就在附近几个像素再试
        var hitAngle: UUID? = hitTest(p, kinds: [.angle, .slider])
        if hitAngle == nil {
            for d in [CGPoint(x: 4, y: 0), CGPoint(x: -4, y: 0), CGPoint(x: 0, y: 4), CGPoint(x: 0, y: -4),
                      CGPoint(x: 8, y: 0), CGPoint(x: -8, y: 0), CGPoint(x: 0, y: 8), CGPoint(x: 0, y: -8),
                      CGPoint(x: 12, y: 0), CGPoint(x: -12, y: 0), CGPoint(x: 0, y: 12), CGPoint(x: 0, y: -12)] {
                if let h = hitTest(CGPoint(x: p.x + d.x, y: p.y + d.y), kinds: [.angle, .slider]) { hitAngle = h; break }
            }
        }
        if let hit = hitAngle, let name = sketch[hit]?.name {
            sheetPickPoints = []
            activeSheet = .valuePrompt(.angle(side: a, vertex: v, preset: name))
            return
        }
        guard let hit = hitTest(p, kinds: [.point]), let name = sketch[hit]?.name else { return }
        let _ = name
        sheetPickPoints.append(hit)
        if sheetPickPoints.count == 3 {
            let names = sheetPickPoints.compactMap { sketch[$0]?.name }
            sheetPickPoints = []
            if names.count == 3 {
                activeSheet = .valuePrompt(.angle(side: a, vertex: v,
                                                  preset: "directedAngle(\(names[0]), \(names[1]), \(names[2]))"))
                // [改动 2026-12-20] 3 个点选好后底部要有提示（之前只在 1/3、2/3 时设 message，第三个点选完没有提示、还停在「已选 2/3」）
                status.message = "已选 3/3 个点：已填好 directedAngle(\(names[0]), \(names[1]), \(names[2]))，按「确定」"
            }
        } else {
            status.message = "已选 \(sheetPickPoints.count)/3 个点：先点角的一边，再点顶点，再点另一边"
        }
    }
}
