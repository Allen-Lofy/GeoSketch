import AppKit
import SwiftUI
import Combine
import UniformTypeIdentifiers
import GeoKernel

extension EditorModel {
    // MARK: 填充工具：点哪块，填哪块

    /// 当前画面上能围出区域的线：看得见的线、圆、弧、圆锥曲线、函数图像、多边形的边、立体图形的棱；显示着的坐标轴
    func fillArrangement() -> RegionArrangement {
        if let c = fillCache, c.revision == document.revision, c.view == sketch.view, c.size == viewSize { return c.arr }
        let g = geometry, vp = viewport
        let axesShown = sketch.objects.contains { o in if case .axes = o.definition { return !o.hidden }; return false }
        var curves: [(UUID, Geometry)] = []
        for o in sketch.objects {
            let isAxis: Bool = { if case .axisLine = o.definition { return true }; return false }()
            guard isAxis ? axesShown : (!o.hidden && o.style.lineWidth > 0), let geo = g[o.id] else { continue }
            switch o.definition {
            case .fillArea, .fillRegion, .region: continue
            default: break
            }
            switch geo {
            case .line, .circle, .polygon, .arc, .conic, .function, .solid: curves.append((o.id, geo))
            default: break
            }
        }
        let a = vp.worldMin, b = vp.worldMax
        let lo = Vec2(min(a.x, b.x), min(a.y, b.y)), hi = Vec2(max(a.x, b.x), max(a.y, b.y)), pad = hi - lo
        let arr = RegionArrangement(curves: curves, lo: lo - pad, hi: hi + pad)
        fillCache = (document.revision, sketch.view, viewSize, arr)
        return arr
    }

    func updateFillPreview(at p: CGPoint) {
        let new = tool == .fill ? fillArrangement().face(at: viewport.toWorld(p))?.loops : nil
        if new != fillPreview {
            fillPreview = new
            canvasChanged.send()
        }
    }

    /// 已经填过、盖住 w 的填充对象
    private func fillObject(covering w: Vec2) -> GeoObject? {
        sketch.objects.last { o in
            guard case .fillRegion = o.definition, !o.hidden, case .fill(let f)? = geometry[o.id] else { return false }
            return f.contains(w)
        }
    }

    /// 填充对象各块面里的一个点（按它自己的曲线重新找回各块）
    private func fillPieces(_ obj: GeoObject) -> [(seed: Vec2, inner: Vec2)] {
        guard case .fillRegion(let curves, let seeds, let sides) = obj.definition else { return [] }
        let geos = curves.map { ($0, geometry[$0] ?? .undefined) }
        var (lo, hi) = RegionArrangement.box(for: geos.map(\.1))
        for s in seeds { lo = Vec2(min(lo.x, s.x), min(lo.y, s.y)); hi = Vec2(max(hi.x, s.x), max(hi.y, s.y)) }
        let arr = RegionArrangement(curves: geos, lo: lo, hi: hi)
        return seeds.enumerated().compactMap { i, seed in
            arr.match(curves: curves, seed: seed, sides: i < sides.count ? sides[i] : []).map { (seed, $0.inner) }
        }
    }

    func fillClick(at p: CGPoint) {
        let w = viewport.toWorld(p), arr = fillArrangement()
        guard let face = arr.face(at: w) else {
            status.message = "这里没有封闭的区域：要由线、圆、曲线完全围起来"
            return
        }
        let order = sketch.objects.map(\.id)
        let covering = fillObject(covering: face.inner)
        let target: GeoObject? = selection.count == 1 ? selection.first.flatMap { id in
            if case .fillRegion? = sketch[id]?.definition { return sketch[id] }
            return nil
        } : nil
        // ⇧ 单击：选中的填充里加入这一块，已经有了就去掉
        if modifiers.contains(.shift), let t = target, case .fillRegion(let curves, _, _) = t.definition {
            var pieces = fillPieces(t)
            if covering?.id == t.id {
                let outer = face.loops[0]
                pieces.removeAll { piece in GeoMath.polygonContains(outer, piece.inner) }
                if pieces.isEmpty {
                    document.sketch.remove([t.id])
                    finishSession("去掉填充", created: nil)
                    status.message = "去掉了最后一块，填充删除了"
                    return
                }
            } else {
                pieces.append((w, face.inner))
            }
            let ids = order.filter { Set(curves).union(face.curves).contains($0) }
            document.sketch[t.id]?.definition = .fillRegion(curves: ids, seeds: pieces.map(\.seed), sides: pieces.map { arr.sides(of: $0.inner, ids) })
            finishSession("填充", created: t.id)
            finishedConstruction = false
            status.message = "这个填充现在有 \(pieces.count) 块；按住 ⇧ 再单击一块可以加进来或去掉"
            return
        }
        if let c = covering {
            selection = [c.id]
            status.message = "这块已经填过了，选中了它。按住 ⇧ 单击别的区域可以加进同一个填充"
            return
        }
        let ids = order.filter { face.curves.contains($0) }
        create(.fillRegion(curves: ids, seeds: [w], sides: [arr.sides(of: face.inner, ids)]), action: "填充")
        finishedConstruction = false   // 填充一般要连着点好几块：留在填充工具里
        status.message = "已填充（面积 \(AxesLayoutFormat.format(face.area, decimals: 3))）。按住 ⇧ 单击别的区域加进同一个填充，再点一次去掉"
    }

    // MARK: - 挖空填充

    /// 所选里能参与填充的封闭图形
    var closedSelection: [GeoObject] { Sketch.closedShapes(selectedObjects, geometry) }

    /// 所选线段围成的图形（已经选中的多边形不重复算）
    var loopSelection: [[UUID]] {
        let drawn = selectedObjects.compactMap { o -> Set<UUID>? in if case .polygon(let p) = o.definition { return Set(p) }; return nil }
        return Sketch.segmentLoops(selectedObjects, geometry).filter { !drawn.contains(Set($0)) }
    }
    var fillableCount: Int { closedSelection.count + loopSelection.count }

    /// 参加填充的图形；线段围成的先补成隐藏的多边形
    private func fillShapes(in s: inout Sketch) -> [GeoObject] {
        let ids = closedSelection.map(\.id) + loopSelection.map { loop in
            let edge = selectedObjects.first { if case .lineThrough(let a, let b, .segment) = $0.definition { return loop.contains(a) && loop.contains(b) }; return false }
            return s.polygonHelper(loop, style: Style(color: edge?.style.color ?? .ink, lineWidth: 1.5, fillOpacity: 0))
        }
        return Sketch.outerFirst(ids.compactMap { s[$0] }, Solver.evaluate(s))
    }

    /// 两个图形互相没有包含时，两个方向都可以挖：返回“大的 挖去 小的”“小的 挖去 大的”
    var fillHolesTitles: (String, String)? {
        guard fillableCount == 2 else { return nil }
        var s = sketch
        let shapes = fillShapes(in: &s), g = Solver.evaluate(s)
        guard shapes.count == 2, let a = g[shapes[0].id].flatMap(FillGeom.loop), let b = g[shapes[1].id].flatMap(FillGeom.loop) else { return nil }
        let rest = FillGeom(op: .difference, loops: [b, a]).area
        guard rest > 1e-3 * FillGeom(op: .intersection, loops: [b]).area else { return nil }
        let x = s.shapeName(shapes[0].id), y = s.shapeName(shapes[1].id)
        return ("挖空填充：\(x) 挖去 \(y)", "挖空填充：\(y) 挖去 \(x)")
    }

    /// 挖空：最大的图形里挖掉其余的（reversed：两个图形时反过来）；公共部分：全部图形重叠的地方。
    /// 挖空时去掉这些图形自己的填充，否则挖掉的地方还有颜色
    func fill(_ op: FillOp, reversed: Bool = false) {
        guard fillableCount >= 2 else {
            status.message = "先选中至少两个封闭图形（多边形、圆、椭圆、扇形、封闭的参数曲线，或首尾相接的线段）"
            return
        }
        var trial = sketch
        var order = fillShapes(in: &trial)
        if reversed { order.reverse() }
        let g = Solver.evaluate(trial)
        guard FillGeom(op: op, loops: order.compactMap { g[$0.id].flatMap(FillGeom.loop) }).area > 1e-9 else {
            status.message = op == .difference ? "挖完什么都不剩：\(trial.shapeName(order[0].id)) 整个被盖住了" : "这些图形没有公共部分"
            return
        }
        var id: UUID?
        var name = ""
        perform(op.title) { s in
            var shapes = fillShapes(in: &s)
            if reversed { shapes.reverse() }
            if op == .difference {
                for o in shapes { s[o.id]?.style.fillOpacity = 0 }
            }
            name = s.shapeName(shapes[0].id)
            id = s.add(.fillArea(op: op, shapes: shapes.map(\.id)), style: Style(color: shapes[0].style.color, lineWidth: 0, fillOpacity: 0.3),
                       label: LabelSpec(visible: false))
        }
        if let id { selection = [id] }
        status.message = op == .difference ? "已填充 \(name) 挖去其余图形后的部分；颜色和透明度在右侧或右键里改" : "已填充公共部分；颜色和透明度在右侧或右键里改"
    }

    // MARK: - 修剪（像 AutoCAD 的 TRIM：按交点切开，点哪段删哪段）

    /// 修剪的一刀：在目标上的参数（直线为 p→q 的比例，圆、弧为角度）、交点、和谁相交、第几个交点
    struct TrimCut: Equatable { var param: Double; var point: Vec2; var cutter: UUID; var branch: Int }

    /// 鼠标下面要删掉的那一段
    struct TrimPlan {
        /// curve 的 branch：双曲线点到的那一支（另一支整支留下）
        enum Shape { case line(LineGeom), circle(Vec2, Double), arc(ArcGeom), curve(FunctionGeom, period: Double?, branch: Int?) }
        var target: UUID
        var shape: Shape
        /// 删掉的那段两头的交点；nil 表示一直到目标的端点（直线、射线为无穷远）
        var lower: TrimCut?, upper: TrimCut?
        /// 删掉的那段（世界坐标折线），预览用
        var removed: [Vec2]
        /// 没有交点（封闭曲线只有一个交点）：整条删掉，和 AutoCAD 一样
        var whole = false
    }

    /// 当作刀口的曲线：所有看得见的线、圆、弧、圆锥曲线、函数图像（坐标轴显示时含两条轴）
    private func trimCutters(excluding target: UUID) -> [(UUID, Geometry)] {
        let axesShown = sketch.objects.contains { o in if case .axes = o.definition { return !o.hidden }; return false }
        return sketch.objects.compactMap { o in
            guard o.id != target else { return nil }
            let isAxis: Bool = { if case .axisLine = o.definition { return true }; return false }()
            guard isAxis ? axesShown : (!o.hidden && o.style.lineWidth > 0), let g = geometry[o.id] else { return nil }
            switch g {
            case .line, .circle, .arc, .conic, .function: return (o.id, g)
            default: return nil
            }
        }
    }

    /// 鼠标 p 下面的目标和要删的那段；没有交点时 plan 为 nil，message 说明原因
    func trimPlan(at p: CGPoint) -> (plan: TrimPlan?, message: String?) {
        guard let id = hitTest(p, kinds: [.line, .circle, .arc, .function, .conic]), let obj = sketch[id], let geo = geometry[id] else { return (nil, nil) }
        if case .axisLine = obj.definition { return (nil, "坐标轴不能修剪") }
        let w = viewport.toWorld(p), sc = viewport.scale
        var cuts: [TrimCut] = []
        func add(_ param: Double, _ x: Vec2, _ c: UUID, _ k: Int, close: (Double, Double) -> Bool) {
            if !cuts.contains(where: { close($0.param, param) }) { cuts.append(TrimCut(param: param, point: x, cutter: c, branch: k)) }
        }
        let cutters = trimCutters(excluding: id)
        switch geo {
        case .line(let l):
            guard l.kind != .vector else { return (nil, "向量不能修剪") }
            let d = l.q - l.p, l2 = d.lengthSquared
            guard l2 > 0 else { return (nil, nil) }
            let px = 0.5 / (l2.squareRoot() * sc)          // 半个像素对应的参数
            let lo = l.kind == .line ? -Double.infinity : 0, hi = l.kind == .segment ? 1 : Double.infinity
            for (c, g) in cutters {
                for (k, x) in GeoMath.intersections(geo, g).enumerated() {
                    guard let x else { continue }
                    let t = (x - l.p).dot(d) / l2
                    guard t > lo + px, t < hi - px else { continue }
                    add(t, x, c, k) { abs($0 - $1) < px }
                }
            }
            let tc = (w - l.p).dot(d) / l2
            let lower = cuts.filter { $0.param < tc }.max { $0.param < $1.param }
            let upper = cuts.filter { $0.param > tc }.min { $0.param < $1.param }
            // 预览：无穷远的一头画到画面外
            let far = (viewport.worldMax - viewport.worldMin).length * 2 / l2.squareRoot() + abs(tc)
            let a = lower?.param ?? (lo.isFinite ? lo : tc - far), b = upper?.param ?? (hi.isFinite ? hi : tc + far)
            return (TrimPlan(target: id, shape: .line(l), lower: lower, upper: upper, removed: [l.point(at: a), l.point(at: b)],
                             whole: lower == nil && upper == nil), nil)

        case .circle, .arc:
            var arc: ArcGeom?
            let o: Vec2, r: Double
            switch geo {
            case .circle(let c, let rr): (o, r) = (c, rr)
            case .arc(let a):
                guard !a.sector else { return (nil, "扇形不能修剪") }
                arc = a; (o, r) = (a.center, a.radius)
            default: return (nil, nil)
            }
            let px = 0.5 / max(r * sc, 1e-9)
            func angle(_ x: Vec2) -> Double {
                var a = atan2(x.y - o.y, x.x - o.x) - (arc?.start ?? 0)
                a = a.truncatingRemainder(dividingBy: 2 * .pi)
                return a < 0 ? a + 2 * .pi : a
            }
            for (c, g) in cutters {
                for (k, x) in GeoMath.intersections(geo, g).enumerated() {
                    guard let x else { continue }
                    let t = angle(x)
                    if let arc { guard t > px, t < arc.sweep - px else { continue } }
                    add(t, x, c, k) { d, e in let z = abs(d - e); return min(z, 2 * .pi - z) < px }
                }
            }
            let tc = angle(w)
            let base = arc?.start ?? 0
            func pts(_ a: Double, _ b: Double) -> [Vec2] {
                let n = max(4, Int(limited: (b - a) / (.pi / 90), 1e4))
                return (0...n).map { o + Vec2(cos(base + a + (b - a) * Double($0) / Double(n)), sin(base + a + (b - a) * Double($0) / Double(n))) * r }
            }
            if let arc {
                let lower = cuts.filter { $0.param < tc }.max { $0.param < $1.param }
                let upper = cuts.filter { $0.param > tc }.min { $0.param < $1.param }
                return (TrimPlan(target: id, shape: .arc(arc), lower: lower, upper: upper,
                                 removed: pts(lower?.param ?? 0, upper?.param ?? arc.sweep), whole: lower == nil && upper == nil), nil)
            }
            guard cuts.count >= 2 else {
                return (TrimPlan(target: id, shape: .circle(o, r), lower: nil, upper: nil, removed: pts(0, 2 * .pi), whole: true), nil)
            }
            let sorted = cuts.sorted { $0.param < $1.param }
            // 圆是首尾相接的：tc 落在最后一个交点和第一个交点之间时跨过 0°
            let lower = sorted.last { $0.param < tc } ?? sorted.last!
            let upper = sorted.first { $0.param > tc } ?? sorted.first!
            var b = upper.param
            if b <= lower.param { b += 2 * .pi }
            return (TrimPlan(target: id, shape: .circle(o, r), lower: lower, upper: upper, removed: pts(lower.param, b)), nil)

        case .function, .conic:
            // 函数图像、参数曲线、极坐标曲线、圆锥曲线：按参数切开。曲线自交、走好几圈时一个交点对应几个参数，都算一刀
            let f: FunctionGeom
            var branch: Int?
            switch geo {
            case .function(let x): f = x
            case .conic(let k):
                if k.kind == .hyperbola { branch = cos(k.closestParameter(to: w)) >= 0 ? 0 : 1 }
                f = .conic(k, branch: branch ?? 0)
            default: return (nil, nil)
            }
            let period = f.closedPeriod()
            let lo = f.tMin ?? -.infinity
            let hi = period.map { lo + $0 } ?? (f.tMax ?? .infinity)
            let vis = f.visibleRange(viewport.worldMin, viewport.worldMax)
            let span = hi.isFinite && lo.isFinite ? hi - lo : (vis.map { $0.upperBound - $0.lowerBound } ?? 10)
            let px = span * 1e-6
            for (c, g) in cutters {
                for (k, x) in GeoMath.intersections(geo, g).enumerated() {
                    guard let x else { continue }
                    for t in f.parameters(of: x) where period != nil || (t > lo + px && t < hi - px) {
                        add(t, x, c, k) { d, e in
                            let z = abs(d - e)
                            return (period.map { min(z, $0 - z) } ?? z) < px * 10
                        }
                    }
                }
            }
            // 鼠标对应的参数
            let tc: Double
            if f.isBaseGraph {
                let x = (f.map?.inverse ?? .identity).apply(w).x, r = 30 / sc
                guard let best = f.closestParameter(to: w, near: (x - r)...(x + r), samples: 400) else { return (nil, nil) }
                tc = best.t
            } else {
                guard lo.isFinite, hi.isFinite, let rough = f.closestParameter(to: w, near: lo...hi, samples: 2000) else { return (nil, nil) }
                let h = (hi - lo) / 2000
                tc = f.closestParameter(to: w, near: (rough.t - h)...(rough.t + h), samples: 100)?.t ?? rough.t
            }
            func samples(_ a: Double, _ b: Double) -> [Vec2] {
                var a = a, b = b
                if let v = vis { if !a.isFinite { a = v.lowerBound }; if !b.isFinite { b = v.upperBound } }
                guard a.isFinite, b.isFinite, b > a else { return [] }
                return (0...240).compactMap { f.point(at: a + (b - a) * Double($0) / 240) }
            }
            if let per = period {
                guard cuts.count >= 2 else {
                    return (TrimPlan(target: id, shape: .curve(f, period: per, branch: branch), lower: nil, upper: nil,
                                     removed: samples(lo, lo + per), whole: true), nil)
                }
                func norm(_ t: Double) -> Double { var u = (t - lo).truncatingRemainder(dividingBy: per); if u < 0 { u += per }; return u }
                let sorted = cuts.sorted { norm($0.param) < norm($1.param) }
                let c = norm(tc)
                let lower = sorted.last { norm($0.param) < c } ?? sorted.last!
                let upper = sorted.first { norm($0.param) > c } ?? sorted.first!
                var b = lo + norm(upper.param)
                let a = lo + norm(lower.param)
                if b <= a { b += per }
                return (TrimPlan(target: id, shape: .curve(f, period: per, branch: branch), lower: lower, upper: upper, removed: samples(a, b)), nil)
            }
            let lower = cuts.filter { $0.param < tc }.max { $0.param < $1.param }
            let upper = cuts.filter { $0.param > tc }.min { $0.param < $1.param }
            return (TrimPlan(target: id, shape: .curve(f, period: nil, branch: branch), lower: lower, upper: upper,
                             removed: samples(lower?.param ?? lo, upper?.param ?? hi), whole: lower == nil && upper == nil), nil)

        default:
            return (nil, nil)
        }
    }

    func updateTrimPreview(at p: CGPoint) {
        let new = tool == .trim ? trimPlan(at: p).plan?.removed : nil
        if new != trimPreview {
            trimPreview = new
            canvasChanged.send()
        }
    }

    /// 交点用哪个点对象：已有的同一交点、刀口自己的定义点（例如中线的端点 M）优先，否则新建一个隐藏的交点
    private func trimPoint(_ c: TrimCut, target: UUID, in s: inout Sketch) -> UUID {
        let g = Solver.evaluate(s)
        let tol = 1e-9 * max(1, c.point.length)
        let cutterDeps = Set(s[c.cutter]?.definition.dependencies ?? [])
        for o in s.objects where o.kind == .point {
            guard let q = g[o.id]?.asPoint, q.distance(to: c.point) < tol else { continue }
            switch o.definition {
            case .intersection(let a, let b, _) where Set([a, b]) == Set([target, c.cutter]): return o.id
            default:
                let deps = Set(o.definition.dependencies)
                if cutterDeps.contains(o.id) || deps.contains(target) || deps.contains(c.cutter) { return o.id }
            }
        }
        return s.add(.intersection(a: target, b: c.cutter, branch: c.branch), hidden: true)
    }

    /// 修剪：删掉鼠标下面那段。原来的对象隐藏起来（依赖它的对象照常），剩下的部分作成新的线段、射线或圆弧
    func trim(at p: CGPoint) {
        let (planOpt, msg) = trimPlan(at: p)
        guard let plan = planOpt, let obj = sketch[plan.target] else {
            status.message = msg ?? "单击要删掉的那一段（线段、直线、射线、圆、圆弧，在两个交点之间的部分）"
            return
        }
        if plan.whole {
            // 没有刀口：整条删掉。有别的对象依赖它时只隐藏，依赖它的照常
            var hiddenEnds: [String] = []
            perform("修剪") { s in
                let ends: [UUID] = {
                    switch obj.definition {
                    case .lineThrough(let a, let b, let k): return k == .segment ? [a, b] : (k == .ray ? [a] : [])
                    case .arc(_, let a, let b, _): return [a, b]
                    default: return []
                    }
                }()
                if s.descendants(of: [plan.target]).isEmpty { _ = s.remove([plan.target]) } else { s[plan.target]?.hidden = true }
                for p in ends where s[p]?.kind == .point && !(s[p]?.hidden ?? true) {
                    let used = s.objects.contains { !$0.hidden && $0.kind != .point && $0.definition.dependencies.contains(p) }
                    if !used { s[p]?.hidden = true; hiddenEnds.append(s[p]?.name ?? "") }
                }
            }
            selection = []
            trimPreview = nil
            let note = hiddenEnds.isEmpty ? "" : "；端点 \(hiddenEnds.joined(separator: "、")) 不再用到，已隐藏"
            status.message = "\(obj.name) 没有和别的线相交，整条删掉了" + note + "；⌘Z 撤销"
            return
        }
        // 圆：要有圆心点
        var center: UUID?
        var centerDef: Definition?
        if case .circle = plan.shape {
            switch obj.definition {
            case .circle(let c, _), .circleRadius(let c, _), .compassCircle(let c, _, _): center = c
            case .circle3(let a, let b, let c): centerDef = .triangleCenter(a: a, b: b, c: c, kind: .circumcenter)
            case .incircle(let a, let b, let c): centerDef = .triangleCenter(a: a, b: b, c: c, kind: .incenter)
            default:
                status.message = "这个圆没有圆心点，暂时不能修剪（可以先作出圆心）"
                return
            }
        }
        let style = obj.style
        var made: [UUID] = []
        var hiddenEnds: [String] = []
        perform("修剪") { s in
            let lo = plan.lower.map { trimPoint($0, target: plan.target, in: &s) }
            let hi = plan.upper.map { trimPoint($0, target: plan.target, in: &s) }
            func add(_ d: Definition) { made.append(s.add(d, style: style, label: LabelSpec(visible: false))) }
            switch plan.shape {
            case .line(let l):
                // 目标上 t = 0、t = 1 的两个点：两点式直线就是它的两个定义点，否则作隐藏的线上点
                let (p0, p1): (UUID, UUID) = {
                    if case .lineThrough(let a, let b, _) = obj.definition { return (a, b) }
                    return (s.add(.pointOnLine(line: plan.target, t: 0), hidden: true), s.add(.pointOnLine(line: plan.target, t: 1), hidden: true))
                }()
                // 从 x 沿方向 from→to 的射线：方向点 = x 平移 (to − from)，交点怎么动方向都不会反
                func ray(_ x: UUID, _ from: UUID, _ to: UUID) {
                    let q = s.add(.transformed(source: x, transform: .translate(from: from, to: to), kind: .point), hidden: true)
                    add(.lineThrough(a: x, b: q, kind: .ray))
                }
                if let lo {
                    if l.kind == .line { ray(lo, p1, p0) } else { add(.lineThrough(a: p0, b: lo, kind: .segment)) }
                }
                if let hi {
                    if l.kind == .segment { add(.lineThrough(a: hi, b: p1, kind: .segment)) } else { ray(hi, p0, p1) }
                }
            case .circle:
                let c = center ?? s.add(centerDef!, hidden: true)
                // 留下从 upper 逆时针到 lower 的弧
                if let lo, let hi { add(.arc(center: c, start: hi, end: lo, sector: false)) }
            case .arc:
                guard case .arc(let c, let a, let b, _) = obj.definition else { return }
                if let lo { add(.arc(center: c, start: a, end: lo, sector: false)) }
                if let hi { add(.arc(center: c, start: hi, end: b, sector: false)) }
            case .curve(let f, let period, let branch):
                // 到端点的那头：参数取这一支的中间（双曲线靠它认出是哪一支）
                let mid = ((f.tMin ?? 0) + (f.tMax ?? 0)) / 2
                let t0 = plan.lower?.param ?? mid, t1 = plan.upper?.param ?? mid
                if let branch {
                    // 双曲线：另一支整支留下
                    let other = branch == 0 ? Double.pi : 0
                    add(.curvePiece(curve: plan.target, from: nil, to: nil, hintFrom: other, hintTo: other))
                }
                if period != nil {
                    // 封闭曲线：留下从 upper 沿参数走到 lower 的那段
                    if let lo, let hi { add(.curvePiece(curve: plan.target, from: hi, to: lo, hintFrom: t1, hintTo: t0)) }
                } else {
                    if let lo { add(.curvePiece(curve: plan.target, from: nil, to: lo, hintFrom: t0, hintTo: t0)) }
                    if let hi { add(.curvePiece(curve: plan.target, from: hi, to: nil, hintFrom: t1, hintTo: t1)) }
                }
                // 函数的标注（例如 y = x²）留给第一段
                if let first = made.first {
                    var l = obj.label
                    if l.text?.isEmpty ?? true { l.text = obj.labelLatex }   // 原来显示的是名字：照样显示原来的名字
                    s[first]?.label = l
                }
            }
            s[plan.target]?.hidden = true
            // 被删的那段一直到端点：端点没有别的看得见的线、圆用它了，就一起隐藏（像 AutoCAD 一样不留孤零零的点）
            var ends: [UUID] = []
            switch obj.definition {
            case .lineThrough(let a, let b, let k):
                if plan.lower == nil, k != .line { ends.append(a) }
                if plan.upper == nil, k == .segment { ends.append(b) }
            case .arc(_, let a, let b, _):
                if plan.lower == nil { ends.append(a) }
                if plan.upper == nil { ends.append(b) }
            default: break
            }
            for p in ends where s[p]?.kind == .point && !(s[p]?.hidden ?? true) {
                let used = s.objects.contains { !$0.hidden && $0.kind != .point && $0.definition.dependencies.contains(p) }
                if !used { s[p]?.hidden = true; hiddenEnds.append(s[p]?.name ?? "") }
            }
        }
        selection = []
        trimPreview = nil
        let note = hiddenEnds.isEmpty ? "" : "；端点 \(hiddenEnds.joined(separator: "、")) 不再用到，已隐藏（显示隐藏对象可以找回）"
        status.message = (made.isEmpty ? "\(obj.name) 已整段删掉" : "已修剪 \(obj.name)") + note + "；⌘Z 撤销"
    }
}
