import AppKit
import GeoKernel

/// 数列图上除了数列本身以外的东西：自带的坐标轴、投影虚线、不动点、各项的名字。
/// 画布、图片、TikZ、CeTZ 共用；位置都是屏幕坐标
struct SequencePlan {
    /// 画板上没有坐标系时自己画一套（有限长，正好框住图形）
    var axes: AxesSpec?
    /// 自带坐标轴时曲线只画到这个范围（世界坐标）
    var clip: (lo: Vec2, hi: Vec2)?
    var guides: [AxesPlan.Line] = []
    var dots: [(point: CGPoint, color: RGBA)] = []
    var texts: [AxesPlan.Text] = []

    static let axesStyle = Style(color: RGBA(0.25, 0.25, 0.28), lineWidth: 1)
    static let guideColor = RGBA(0.45, 0.45, 0.50, 0.7)
    static let noteColor = RGBA(0.25, 0.25, 0.28)

    /// 图形占的范围（世界坐标），包括原点
    static func extent(_ seq: SequenceGeom) -> (lo: Vec2, hi: Vec2)? {
        var lo = Vec2.zero, hi = Vec2.zero
        func add(_ p: Vec2) {
            guard p.x.isFinite, p.y.isFinite, abs(p.x) < 1e6, abs(p.y) < 1e6 else { return }
            lo = Vec2(min(lo.x, p.x), min(lo.y, p.y)); hi = Vec2(max(hi.x, p.x), max(hi.y, p.y))
        }
        guard !seq.terms.isEmpty else { return nil }
        switch seq.plotStyle {
        case .cobweb: seq.cobwebPoints.forEach(add)
        case .numberLine:
            for t in seq.terms { add(Vec2(t.value, 0)); if seq.showPartialSums { add(Vec2(t.partialSum, 0)) } }
        default:
            for t in seq.terms { add(Vec2(Double(t.n), t.value)); if seq.showPartialSums { add(Vec2(Double(t.n), t.partialSum)) } }
        }
        // 比图形多出一点：轴的箭头、名字放得下
        let px = max(0.4, (hi.x - lo.x) * 0.08), py = max(0.4, (hi.y - lo.y) * 0.12)
        if seq.plotStyle == .numberLine { return (Vec2(lo.x - px, 0), Vec2(hi.x + px, 0)) }
        if seq.plotStyle == .cobweb {
            let m = max(hi.x, hi.y) + max(px, py), n = min(lo.x, lo.y)
            return (Vec2(n < 0 ? n - px : -0.3 * px, n < 0 ? n - py : -0.3 * py), Vec2(m, m))
        }
        return (Vec2(lo.x < 0 ? lo.x - 0.6 : 0, lo.y < 0 ? lo.y - py : 0), Vec2(hi.x + 1, hi.y + py))
    }

    /// 自带坐标轴的范围：画板上没有坐标系、而且 id 是第一个看得见的数列（几个数列共用一套轴）
    static func ownFrame(_ id: UUID, in sketch: Sketch, geometry: [UUID: Geometry]) -> (lo: Vec2, hi: Vec2)? {
        if let ax = sketch.objects.first(where: { $0.kind == .axes && !$0.hidden }) {
            // 有限延伸的坐标系：蛛网图的两条线也只画到轴的范围里
            guard case .axes(let s) = ax.definition, !s.polar, s.xFinite, s.yFinite,
                  case .sequence(let own)? = geometry[id], own.showNotes, own.plotStyle == .cobweb else { return nil }
            return (Vec2(s.xMin, s.yMin), Vec2(s.xMax, s.yMax))
        }
        guard case .sequence(let own)? = geometry[id], own.showNotes, var r = extent(own) else { return nil }
        for o in sketch.objects where !o.hidden && o.kind == .sequence {
            guard case .sequence(let s)? = geometry[o.id], s.showNotes, s.plotStyle.sharesAxes(with: own.plotStyle), let e = extent(s) else { continue }
            r.lo = Vec2(min(r.lo.x, e.lo.x), min(r.lo.y, e.lo.y)); r.hi = Vec2(max(r.hi.x, e.hi.x), max(r.hi.y, e.hi.y))
        }
        return r
    }

    private static func drawsAxes(_ id: UUID, in sketch: Sketch, geometry: [UUID: Geometry]) -> Bool {
        !sketch.objects.contains { $0.kind == .axes && !$0.hidden } && sketch.objects.first { o in
            guard !o.hidden, case .sequence(let s)? = geometry[o.id] else { return false }
            return s.showNotes && !s.terms.isEmpty
        }?.id == id
    }

    @MainActor
    static func make(_ seq: SequenceGeom, object obj: GeoObject, sketch: Sketch, geometry: [UUID: Geometry], viewport vp: Viewport) -> SequencePlan {
        var plan = SequencePlan()
        guard seq.showNotes, !seq.terms.isEmpty else { return plan }
        let sym = SequenceSpec.baseSymbol(obj.name), main = obj.style.color, second = SketchRenderer.sequenceSecondaryColor(for: main)
        let frame = ownFrame(obj.id, in: sketch, geometry: geometry)
        if let f = frame {
            plan.clip = f
            if drawsAxes(obj.id, in: sketch, geometry: geometry) {
                let cob = seq.plotStyle == .cobweb, line = seq.plotStyle == .numberLine
                var a = AxesSpec(showGrid: false, showTicks: !cob, showNumbers: !cob, xLabel: line ? "\(sym)_n" : cob ? "\(sym)_n" : "n",
                                 yLabel: cob ? "\(sym)_{n+1}" : "\(sym)_n", showOrigin: !cob, showYAxis: !line)
                (a.xFinite, a.yFinite) = (true, true)
                (a.xMin, a.xMax, a.yMin, a.yMax) = (f.lo.x, f.hi.x, f.lo.y, f.hi.y)
                plan.axes = a
            }
        }

        // 已经放好的文字：后面的和它们重叠就不放
        var taken: [CGRect] = []
        if let a = plan.axes, let p = AxesPlan.make(a, style: axesStyle, viewport: vp) {
            taken = p.texts.map { CGRect(origin: $0.origin, size: $0.box) }
        }
        /// dx、dy：文字在点的哪一边（−1 左 / 下，0 居中，1 右 / 上）
        @discardableResult
        func note(_ latex: String, at p: CGPoint, dx: CGFloat, dy: CGFloat, gap: CGFloat = 6, color: RGBA, force: Bool = false, size: Double = 14) -> Bool {
            let box = LatexRenderer.shared.item(latex, size: size, color: color).size
            let o = CGPoint(x: p.x + (dx - 1) * box.width / 2 + dx * gap, y: p.y + (dy - 1) * box.height / 2 + dy * gap)
            let r = CGRect(origin: o, size: box)
            guard vp.bounds.insetBy(dx: -2, dy: -2).contains(r), force || !taken.contains(where: { $0.insetBy(dx: -3, dy: -1).intersects(r) }) else { return false }
            taken.append(r)
            plan.texts.append(.init(latex: latex, size: size, color: color, origin: o, box: box))
            return true
        }
        func name(_ s: String, _ n: Int) -> String { abs(n) < 10 && n >= 0 ? "\(s)_\(n)" : "\(s)_{\(n)}" }
        let shown = Array(seq.terms.prefix(3)) + (seq.terms.count > 4 ? [seq.terms.last!] : seq.terms.dropFirst(3).map { $0 })
        let r = CGFloat(max(1.5, obj.style.pointSize))

        switch seq.plotStyle {
        case .points, .polyline, .bars:
            // 先放前 n 项和的，再放各项的：两个点挨着时各在外侧
            for t in shown {
                let p = vp.toScreen(Vec2(Double(t.n), t.value)), q = vp.toScreen(Vec2(Double(t.n), t.partialSum))
                let sums = seq.showPartialSums && abs(p.y - q.y) > 3
                let up: CGFloat = seq.plotStyle == .bars ? (t.value < 0 ? -1 : 1) : (sums && q.y > p.y && q.y - p.y < 40 ? -1 : (t.value < 0 && !sums ? -1 : 1))
                note(name(sym, t.n), at: p, dx: 0, dy: up, gap: r + 4, color: main)
                if sums { note(name("S", t.n), at: q, dx: 0, dy: q.y > p.y ? 1 : -1, gap: r + 4, color: second) }
            }

        case .numberLine:
            for t in shown { note(name(sym, t.n), at: vp.toScreen(Vec2(t.value, 0)), dx: 0, dy: 1, gap: r + 5, color: main) }
            if seq.showPartialSums {
                for t in shown { note(name("S", t.n), at: vp.toScreen(Vec2(t.partialSum, 0)), dx: 0, dy: 1, gap: r + 24, color: second) }
            }

        case .cobweb:
            let lo = plan.clip?.lo ?? vp.worldMin, hi = plan.clip?.hi ?? vp.worldMax
            func g(_ x: Double) -> Double? { seq.cobwebFunc?.point(at: x).map(\.y).flatMap { $0.isFinite ? $0 : nil } }
            let left = max(lo.x, vp.worldMin.x), right = min(hi.x, vp.worldMax.x), top = min(hi.y, vp.worldMax.y), bottom = max(lo.y, vp.worldMin.y)
            // 文字不压在线上：先把几条线变成一串点
            var ink: [CGPoint] = []
            func trace(_ a: CGPoint, _ b: CGPoint) {
                let n = Int(min(400, max(1, hypot(b.x - a.x, b.y - a.y) / 4)))
                for i in 0...n { let t = CGFloat(i) / CGFloat(n); ink.append(CGPoint(x: a.x + (b.x - a.x) * t, y: a.y + (b.y - a.y) * t)) }
            }
            if let fn = seq.cobwebFunc { for run in SketchRenderer.cobwebCurve(fn, vp, clip: plan.clip) { for (a, b) in zip(run, run.dropFirst()) { trace(a, b) } } }
            let d0 = max(left, bottom), d1 = min(right, top)
            if d1 > d0 { trace(vp.toScreen(Vec2(d0, d0)), vp.toScreen(Vec2(d1, d1))) }
            let web = seq.cobwebPoints.prefix(60).map { vp.toScreen($0) }
            for (a, b) in zip(web, web.dropFirst()) { trace(a, b) }
            /// 依次试几个位置，放在第一个不压线的地方；都压线就放第一个
            func place(_ latex: String, at spots: [CGPoint], _ sides: [(CGFloat, CGFloat)], gaps: [CGFloat], color: RGBA, size: Double = 14) {
                let box = LatexRenderer.shared.item(latex, size: size, color: color).size
                for gap in gaps { for p in spots { for (dx, dy) in sides {
                    let r = CGRect(x: p.x + (dx - 1) * box.width / 2 + dx * gap, y: p.y + (dy - 1) * box.height / 2 + dy * gap, width: box.width, height: box.height)
                    if vp.bounds.insetBy(dx: 8, dy: 4).contains(r), !ink.contains(where: { r.insetBy(dx: -2, dy: -1).contains($0) }), note(latex, at: p, dx: dx, dy: dy, gap: gap, color: color, size: size) { return }
                } } }
                if let p = spots.first, let (dx, dy) = sides.first { note(latex, at: p, dx: dx, dy: dy, gap: gaps[0], color: color, force: true, size: size) }
            }
            if plan.axes != nil { place("O", at: [vp.toScreen(.zero)], [(-1, 1), (1, -1)], gaps: [3], color: noteColor) }   // 左下角被 y = x 穿过
            // 两条线的名字：从右上方的末端往回找位置
            if d1 > d0 {
                place("y=x", at: [1, 0.96, 0.92, 0.88, 0.8, 0.7].map { vp.toScreen(Vec2(1, 1) * (d0 + (d1 - d0) * $0)) }, [(-1, 0), (1, -1), (1, 0)], gaps: [8], color: guideColor)
            }
            if let fn = seq.cobwebFunc, case .graph(let e) = fn.form, right > left {
                let spots = (0...40).compactMap { i -> CGPoint? in
                    let x = right - (right - left) * Double(i) / 40
                    return g(x).flatMap { $0 > bottom && $0 < top ? vp.toScreen(Vec2(x, $0)) : nil }
                }
                place("y=" + e.latex, at: spots, [(1, 0), (-1, 1), (1, 1), (0, 1), (1, -1), (0, -1)], gaps: [7], color: main)
            }
            // a₁、a₂、a₃ 在横轴上的位置：从 y = x 上的点引虚线下来
            let y0 = vp.toScreen(.zero).y, hasNumbers = plan.axes == nil && sketch.objects.contains { if case .axes(let s) = $0.definition { return !$0.hidden && s.showXAxis && s.showNumbers }; return false }
            var xsDone: [CGFloat] = []
            for (i, w) in ([seq.cobwebPoints.first].compactMap { $0 } + stride(from: 2, to: seq.cobwebPoints.count, by: 2).map { seq.cobwebPoints[$0] }).prefix(6).enumerated() {
                let p = vp.toScreen(w), foot = CGPoint(x: p.x, y: y0)
                guard xsDone.allSatisfy({ abs($0 - p.x) > 14 }) else { break }      // 挤了就到此为止，不跳着标
                if note(name(sym, seq.startIndex + i), at: foot, dx: 0, dy: -1, gap: hasNumbers ? 20 : 6, color: second) {
                    xsDone.append(p.x)
                    if i > 0 { plan.guides.append(.init(a: p, b: foot)) }
                } else if vp.bounds.contains(foot) { break }
            }
            // 不动点：y = g(x) 和 y = x 的交点
            for x in fixedPoints(g, left, right).prefix(3) where x > bottom && x < top && abs(x) > 1e-9 {
                let p = vp.toScreen(Vec2(x, x)), t = ExactValue.latex(x) ?? AxesLayoutFormat.format(x, decimals: 3)
                plan.dots.append((p, noteColor))
                place("\\left(\(t),\\,\(t)\\right)", at: [p], [(1, -1), (-1, 1), (1, 0), (1, 1), (-1, 0), (0, 1), (0, -1)], gaps: [6, 14, 24, 36, 50], color: noteColor, size: 13)
            }
        }
        return plan
    }

    /// g(x) = x 在 [a, b] 里的根
    static func fixedPoints(_ g: (Double) -> Double?, _ a: Double, _ b: Double) -> [Double] {
        guard b > a else { return [] }
        let n = 240, h = (b - a) / Double(n)
        var out: [Double] = []
        func d(_ x: Double) -> Double? { g(x).map { $0 - x } }
        var x0 = a, d0 = d(a)
        for i in 1...n {
            let x1 = a + h * Double(i), d1 = d(x1)
            defer { x0 = x1; d0 = d1 }
            guard let u = d0, let v = d1, u * v <= 0, u != 0 || i == 1 else { continue }
            var l = x0, r = x1, dl = u
            for _ in 0..<60 {
                let m = (l + r) / 2
                guard let dm = d(m) else { break }
                if dl * dm <= 0 { r = m } else { l = m; dl = dm }
            }
            let x = (l + r) / 2
            // 间断点两侧变号的不算
            if let e = d(x), abs(e) < max(1e-6, h * 1e-3), out.allSatisfy({ abs($0 - x) > h / 2 }) { out.append((x * 1e9).rounded() / 1e9) }
        }
        return out
    }
}

extension SequenceSpec.PlotStyle {
    /// 横轴、纵轴的意思一样，可以画在同一套坐标轴上
    func sharesAxes(with o: Self) -> Bool {
        func kind(_ s: Self) -> Int { s == .cobweb ? 2 : s == .numberLine ? 1 : 0 }
        return kind(self) == kind(o)
    }
}
