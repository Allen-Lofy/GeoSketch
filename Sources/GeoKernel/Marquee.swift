import Foundation

/// 框选：判断图形是否算“被框住”。
///
/// - 有界图形（线段、圆、多边形、椭圆、参数曲线……）：整个在框里才算；
/// - 伸出画面或无限延伸的曲线（函数图像、双曲线……）不可能整个框住：画面里看得见的部分有一半以上在框里就算；
/// - 直线、射线、角标记没有自己的范围，只看父对象（由调用方处理），这里总是 false。
public enum Marquee {
    public static func encloses(_ geo: Geometry, lo: Vec2, hi: Vec2, viewLo: Vec2, viewHi: Vec2) -> Bool {
        func inside(_ p: Vec2) -> Bool { p.x >= lo.x && p.x <= hi.x && p.y >= lo.y && p.y <= hi.y }
        func visible(_ p: Vec2) -> Bool { p.x >= viewLo.x && p.x <= viewHi.x && p.y >= viewLo.y && p.y <= viewHi.y }

        /// 曲线（若干段折线）。bounded：折线就是整条曲线，没有被画面截断
        func curve(_ runs: [[Vec2]], bounded: Bool) -> Bool {
            let all = runs.joined()
            guard !all.isEmpty else { return false }
            if bounded, all.allSatisfy(inside) { return true }
            // 整条都看得见，却没有全框住
            if bounded, all.allSatisfy(visible) { return false }
            var seen = 0.0, hit = 0.0
            for run in runs where run.count > 1 {
                for i in 1..<run.count {
                    let mid = (run[i - 1] + run[i]) / 2
                    guard visible(mid) else { continue }
                    let len = run[i].distance(to: run[i - 1])
                    seen += len
                    if inside(mid) { hit += len }
                }
            }
            return seen > 0 && hit >= seen * 0.5
        }

        switch geo {
        case .point(let p), .text(let p):
            return inside(p)
        case .line(let l):
            return l.kind.isFinite && inside(l.p) && inside(l.q)
        case .circle(let c, let r):
            return inside(c - Vec2(r, r)) && inside(c + Vec2(r, r))
        case .fill(let f):
            return !f.loops.isEmpty && f.loops[0].allSatisfy(inside)
        case .polygon(let pts):
            return !pts.isEmpty && pts.allSatisfy(inside)
        case .arc(let a):
            let pts = (0...48).map { a.point(at: a.start + a.sweep * Double($0) / 48) } + (a.sector ? [a.center] : [])
            return pts.allSatisfy(inside)
        case .conic(let k):
            // 椭圆不裁剪；双曲线、抛物线只取画面附近的部分
            return curve(k.samples(in: viewLo, viewHi, count: 160), bounded: k.kind == .ellipse)
        case .polyline(let runs):
            return curve(runs, bounded: true)
        case .implicit(let f):
            let runs = f.samples(in: viewLo, viewHi, pixel: (viewHi - viewLo).length / 1200)
            return curve(runs, bounded: runs.allSatisfy { $0.first == $0.last })
        case .function(let f):
            return curve(samples(f, viewLo: viewLo, viewHi: viewHi), bounded: !f.isBaseGraph || (f.tMin != nil && f.tMax != nil))
        case .solid(let g):
            var pts = g.outlinePoints + g.fill
            for s in g.segments { pts += [s.a, s.b] }
            for arc in g.arcs { pts += (0...32).map { arc.point(arc.t0 + (arc.t1 - arc.t0) * Double($0) / 32) } }
            return !pts.isEmpty && pts.allSatisfy(inside)
        case .image(let g): return g.corners.allSatisfy(inside)
        case .grid(let a, let b):
            return inside(a) && inside(b)
        case .ink(let pts):
            return !pts.isEmpty && pts.allSatisfy(inside)
        case .iterationCopies(let ig):
            let items = ig.visibleCopies.flatMap(\.items)
            guard !items.isEmpty else { return false }
            return items.allSatisfy { encloses($0.geometry, lo: lo, hi: hi, viewLo: viewLo, viewHi: viewHi) }
        case .sequence(let seq):
            let pts: [Vec2]
            switch seq.plotStyle {
            case .points, .polyline, .bars:
                pts = seq.terms.map { Vec2(Double($0.n), $0.value) }
            case .numberLine:
                pts = seq.terms.map { Vec2($0.value, 0) }
            case .cobweb:
                pts = seq.cobwebPoints
            }
            guard !pts.isEmpty else { return false }
            if pts.allSatisfy(inside) { return true }
            let vis = pts.filter(visible)
            return !vis.isEmpty && vis.filter(inside).count * 2 >= vis.count
        case .angle, .axes, .slider, .button, .undefined:
            return false
        }
    }

    private static func samples(_ f: FunctionGeom, viewLo: Vec2, viewHi: Vec2) -> [[Vec2]] {
        guard let range = f.isBaseGraph ? f.visibleRange(viewLo, viewHi).map({ (f.tMin ?? $0.lowerBound)...(f.tMax ?? $0.upperBound) })
                                        : f.visibleRange(viewLo, viewHi) else { return [] }
        let a = range.lowerBound, b = range.upperBound
        var runs: [[Vec2]] = [[]]
        for i in 0...400 {
            if let p = f.point(at: a + (b - a) * Double(i) / 400) {
                runs[runs.count - 1].append(p)
            } else if !(runs.last?.isEmpty ?? true) {
                runs.append([])
            }
        }
        return runs.filter { !$0.isEmpty }
    }
}
