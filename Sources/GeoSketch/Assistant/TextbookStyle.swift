import Foundation
import GeoKernel

/// AI 画的图的默认样子：黑线、不画网格、坐标轴只画需要的一段、立体里看不见的线用虚线。
/// 只管还是默认样子的新对象；AI 写了颜色、线型的不动
enum TextbookStyle {
    /// 刚新建的对象。rich：讲解图，点大一些。keep：脚本里明写了要画的坐标轴部分（ConstructionScript.writtenAxisParts）
    static func apply(to s: inout Sketch, created: Set<UUID>, rich: Bool = false, keep: Set<String> = []) {
        for i in s.objects.indices where created.contains(s.objects[i].id) {
            let base = Style.default(for: s.objects[i].definition)
            if rich && s.objects[i].style.color != base.color {       // 讲解图颜色多，太艳的收一收
                s.objects[i].style.color = muted(s.objects[i].style.color)
                s.objects[i].label.color = s.objects[i].label.color.map(muted)
            }
            let o = s.objects[i]
            if o.kind == .point {
                // 没有自己定标签的位置：自动避开线和别的字母；F1、A12 写成下标
                if o.label.visible, o.label.offset == LabelSpec().offset { s.objects[i].label.auto = true }
                if o.label.text == nil, let t = subscripted(o.name) { s.objects[i].label.text = t }
                // A′、A\prime：撇号要在右上角
                if let t = s.objects[i].label.text, !t.contains("^"), t.contains("′") || t.contains("\\prime") {
                    s.objects[i].label.text = t.replacingOccurrences(of: "\\prime", with: "'").replacingOccurrences(of: "′", with: "'").replacingOccurrences(of: " '", with: "'")
                }
                if o.style.color == base.color { s.objects[i].style.color = .ink }
                if o.style.pointSize == base.pointSize { s.objects[i].style.pointSize = rich ? 3.2 : 2.8 }
                continue
            }
            switch o.definition {
            case .function, .piecewise, .parametric, .polarCurve, .ellipse, .hyperbola, .parabola, .conicEquation, .locus:
                if o.style.color == base.color { s.objects[i].style.color = .ink }
                if o.style.lineWidth == base.lineWidth { s.objects[i].style.lineWidth = 1.6 }
            case .angleMark:
                if o.style.color == base.color { s.objects[i].style.color = .ink; s.objects[i].style.fillOpacity = 0 }
            case .polygon:
                if o.style.color == base.color { s.objects[i].style.color = .blue; s.objects[i].style.lineWidth = 0 }
            case .axes(var a):
                // 具体函数/数列要看得出数值，圆锥曲线的示意图不要刻度；写了间距的、数轴，留着
                if a.showNumbers, keep.isDisjoint(with: ["ticks", "numbers"]), a.tickStep == 0, a.showXAxis, a.showYAxis, !s.objects.contains(where: {
                    if case .function = $0.definition { return true }
                    if case .piecewise = $0.definition { return true }
                    if case .sequence = $0.definition { return true }
                    return false
                }) { a.showNumbers = false; a.showTicks = false }
                s.objects[i].definition = .axes(a)
            default: break
            }
        }
    }

    /// F1 → F_1，A12′ → A_{12}′
    static func subscripted(_ name: String) -> String? {
        guard let f = name.first, f.isASCII, f.isLetter else { return nil }
        let digits = name.dropFirst().prefix { $0.isASCII && $0.isNumber }, rest = name.dropFirst(1 + digits.count)
        guard !digits.isEmpty, rest.allSatisfy({ $0 == "'" || $0 == "′" }) else { return nil }
        return "\(f)_" + (digits.count == 1 ? "\(digits)" : "{\(digits)}") + rest
    }

    /// 角标记从第一条边逆时针转到第二条：两条边的顺序写反了会画成大于 180° 的，换过来
    private static func turnAngles(_ s: inout Sketch, created: Set<UUID>) {
        guard s.objects.contains(where: { $0.kind == .angle && created.contains($0.id) }) else { return }
        let g = Solver.solve(s).geometry
        for i in s.objects.indices where created.contains(s.objects[i].id) {
            guard case .angleMark(let a, let v, let c, let r) = s.objects[i].definition, let p = g[a]?.asPoint, let q = g[v]?.asPoint, let t = g[c]?.asPoint else { continue }
            if (p - q).cross(t - q) < -1e-9 { s.objects[i].definition = .angleMark(a: c, vertex: v, c: a, radius: r) }
        }
    }

    /// 饱和度、明度压到印刷品的程度
    static func muted(_ c: RGBA) -> RGBA {
        let hi = max(c.r, c.g, c.b), lo = min(c.r, c.g, c.b)
        guard hi > 0.25, (hi - lo) / hi > 0.6 else { return c }
        let v = min(hi, 0.74), k = 0.58 / ((hi - lo) / hi)
        func f(_ x: Double) -> Double { v * (1 - (hi - x) / hi * k) }
        return RGBA(f(c.r), f(c.g), f(c.b), c.a)
    }

    /// 每改一次之后：重定坐标轴的范围、立体里的虚线。
    /// axes：这次提问里新建的、没写范围的坐标轴；grid：用户或脚本说了要网格
    static func finish(_ s: inout Sketch, created: Set<UUID>, axes: Set<UUID>, grid: Bool = false) {
        dashHidden(&s, created: created)
        turnAngles(&s, created: created)
        for i in s.objects.indices where created.contains(s.objects[i].id) {
            guard case .axes(var a) = s.objects[i].definition else { continue }
            a.showGrid = a.showGrid && (grid || !a.showXAxis && !a.showYAxis)      // 两根轴都不画的，就是只要网格
            if axes.contains(s.objects[i].id) {
                a.xFinite = false
                a.yFinite = false
            }
            s.objects[i].definition = .axes(a)
        }
        fitAxes(&s, axes: axes)
    }

    /// 没写范围的坐标轴
    static func openAxes(_ s: Sketch, _ created: Set<UUID>) -> Set<UUID> {
        Set(s.objects.filter { o in
            if case .axes(let a) = o.definition { return created.contains(o.id) && !a.xFinite && !a.yFinite }
            return false
        }.map(\.id))
    }

    private static func dashHidden(_ s: inout Sketch, created: Set<UUID>) {
        let space = Solver.solve(s).space
        for i in s.objects.indices where created.contains(s.objects[i].id) && s.objects[i].style.dash == .solid {
            guard case .lineThrough(let a, let b, .segment) = s.objects[i].definition, let p = space[a], let q = space[b], p.solid == q.solid,
                  case .solid(let spec)? = s[p.solid]?.definition else { continue }
            if SolidBuilder.isVisible(spec, from: p.p, to: q.p) == false { s.objects[i].style.dash = .dashed }
        }
    }

    /// 没写范围的坐标轴缩到刚好够用
    private static func fitAxes(_ s: inout Sketch, axes: Set<UUID>) {
        guard let i = s.objects.firstIndex(where: { axes.contains($0.id) }), case .axes(var a) = s.objects[i].definition else { return }
        let geo = Solver.solve(s).geometry
        var lo = Vec2(-0.5, -0.5), hi = Vec2(0.5, 0.5)
        func add(_ p: Vec2) { lo = Vec2(min(lo.x, p.x), min(lo.y, p.y)); hi = Vec2(max(hi.x, p.x), max(hi.y, p.y)) }
        for o in s.objects where !o.hidden {
            switch geo[o.id] {
            case .point(let p)?: add(p)
            case .circle(let c, let r)?: add(c - Vec2(r, r)); add(c + Vec2(r, r))
            case .polygon(let pts)?: pts.forEach(add)
            case .fill(let f)?: f.loops.first?.forEach(add)
            case .line(let l)? where l.kind.isFinite: add(l.p); add(l.q)
            case .polyline(let runs)?: PolylineExtent.core(runs).forEach(add)
            case .iterationCopies(let ig)?:
                for copy in ig.visibleCopies {
                    for item in copy.items {
                        switch item.geometry {
                        case .point(let p): add(p)
                        case .circle(let c, let r): add(c - Vec2(r, r)); add(c + Vec2(r, r))
                        case .polygon(let pts): pts.forEach(add)
                        case .fill(let f): f.loops.first?.forEach(add)
                        case .line(let l) where l.kind.isFinite: add(l.p); add(l.q)
                        default: break
                        }
                    }
                }
            case .conic(let k)? where k.kind == .ellipse: k.samples(in: .zero, .zero, count: 72).flatMap { $0 }.forEach(add)
            case .conic?: return        // 抛物线、双曲线一直画到画面边缘，坐标轴也一样
            case .function(let f)?:
                guard let x0 = f.tMin, let x1 = f.tMax, x1 > x0 else { return }
                for j in 0...160 { if let p = f.point(at: x0 + (x1 - x0) * Double(j) / 160), abs(p.y) < 8 { add(p) } }
            case .sequence(let seq)?:
                switch seq.plotStyle {
                case .points, .polyline, .bars:
                    for t in seq.terms {
                        add(Vec2(Double(t.n), t.value))
                        if seq.plotStyle == .bars { add(Vec2(Double(t.n), 0)) }
                        if seq.showPartialSums { add(Vec2(Double(t.n), t.partialSum)) }
                    }
                case .numberLine:
                    for t in seq.terms {
                        add(Vec2(t.value, 0))
                        if seq.showPartialSums { add(Vec2(t.partialSum, 0)) }
                    }
                case .cobweb:
                    seq.cobwebPoints.forEach(add)
                }
            default: break
            }
        }
        let m = max(0.6, 0.12 * max(hi.x - lo.x, hi.y - lo.y))
        func out(_ v: Double, _ up: Bool) -> Double { up ? (v * 2).rounded(.up) / 2 : (v * 2).rounded(.down) / 2 }
        if !a.xFinite { a.xFinite = true; a.xMin = out(lo.x - m, false); a.xMax = out(hi.x + m, true) }
        if !a.yFinite { a.yFinite = true; a.yMin = out(lo.y - m, false); a.yMax = out(hi.y + m, true) }
        s.objects[i].definition = .axes(a)
    }
}
