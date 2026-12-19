import Foundation

/// 轨迹的折线可能有一支跑向无穷远（点的坐标上万）：算图形范围、导出时要另外处理
public enum PolylineExtent {
    /// 算图形范围时要计入的点。没有跑远的轨迹全部计入；有的只计中间那一部分
    public static func core(_ runs: [[Vec2]]) -> [Vec2] {
        let pts = runs.flatMap { $0 }
        guard pts.count >= 8 else { return pts }
        func quartiles(_ v: [Double]) -> (lo: Double, mid: Double, hi: Double) { let s = v.sorted(); return (s[s.count / 4], s[s.count / 2], s[s.count * 3 / 4]) }
        let x = quartiles(pts.map(\.x)), y = quartiles(pts.map(\.y))
        let center = Vec2(x.mid, y.mid), size = max(x.hi - x.lo, y.hi - y.lo, 1e-9)
        guard pts.contains(where: { $0.distance(to: center) > 25 * size }) else { return pts }
        return pts.filter { $0.distance(to: center) <= 2 * size }
    }

    /// 裁到 lo、hi 为对角的框里
    public static func clip(_ runs: [[Vec2]], lo: Vec2, hi: Vec2) -> [[Vec2]] {
        func inside(_ p: Vec2) -> Bool { p.x >= lo.x && p.x <= hi.x && p.y >= lo.y && p.y <= hi.y }
        var out: [[Vec2]] = []
        for run in runs {
            if run.allSatisfy(inside) { out.append(run); continue }
            var cur: [Vec2] = []
            for (a, b) in zip(run, run.dropFirst()) {
                guard let (p, q) = LineGeom(p: a, q: b, kind: .segment).clipped(to: lo, hi), p != q else {
                    if cur.count >= 2 { out.append(cur) }
                    cur = []
                    continue
                }
                if cur.last?.distance(to: p) ?? .infinity > 1e-9 * max(1, p.length) {
                    if cur.count >= 2 { out.append(cur) }
                    cur = [p]
                }
                cur.append(q)
            }
            if cur.count >= 2 { out.append(cur) }
        }
        return out
    }
}
