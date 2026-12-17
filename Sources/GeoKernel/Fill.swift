import Foundation

public enum FillOp: String, Codable, Sendable, CaseIterable {
    /// 第一个图形里挖掉其余的
    case difference
    /// 公共部分
    case intersection
    /// 填充工具点出来的若干块面（含洞）：按奇偶规则
    case region
    public var title: String {
        switch self {
        case .difference: return "挖空填充"
        case .intersection: return "公共部分"
        case .region: return "填充"
        }
    }
}

/// 由几个封闭图形围出来的填充区域。各图形用折线近似（圆 360 边，面积与圆相等）
public struct FillGeom: Equatable, Sendable {
    public var op: FillOp
    public var loops: [[Vec2]]
    /// 填充工具：边界只由直线和圆组成时算出的精确面积（折线面积只是近似）
    public var exactArea: Double?
    public init(op: FillOp, loops: [[Vec2]], exactArea: Double? = nil) { self.op = op; self.loops = loops; self.exactArea = exactArea }

    public func contains(_ p: Vec2) -> Bool {
        if op == .region { return loops.reduce(false) { $0 != GeoMath.polygonContains($1, p) } }
        guard let first = loops.first, GeoMath.polygonContains(first, p) else { return false }
        return loops.dropFirst().allSatisfy { GeoMath.polygonContains($0, p) == (op == .intersection) }
    }

    /// 封闭图形的折线；不封闭的（线段、函数图像……）返回 nil
    public static func loop(_ g: Geometry) -> [Vec2]? {
        let n = 360
        func ring(_ at: (Double) -> Vec2) -> [Vec2] { (0..<n).map { at(2 * .pi * Double($0) / Double(n)) } }
        // 正多边形近似时稍微放大一点，让面积和圆一样
        let grow = (.pi / (Double(n) / 2 * sin(2 * .pi / Double(n)))).squareRoot()
        switch g {
        case .polygon(let p): return p.count >= 3 ? p : nil
        case .circle(let c, let r): return r > 0 ? ring { c + Vec2(cos($0), sin($0)) * (r * grow) } : nil
        case .conic(let k) where k.kind == .ellipse:
            return ring { t in
                let p = k.point(at: t) ?? k.center
                return k.center + (p - k.center) * grow
            }
        case .arc(let a) where a.sector:
            let m = max(8, Int(a.sweep / (2 * .pi) * 360))
            return [a.center] + (0...m).map { a.point(at: a.start + a.sweep * Double($0) / Double(m)) }
        case .function(let f):
            guard !f.isGraph, let a = f.tMin, let b = f.tMax, let p = f.point(at: a), let q = f.point(at: b) else { return nil }
            let pts = (0..<n).compactMap { f.point(at: a + (b - a) * Double($0) / Double(n)) }
            let size = pts.map { $0.distance(to: p) }.max() ?? 0
            return pts.count == n && size > 1e-9 && p.distance(to: q) < 1e-3 * size ? pts : nil
        default: return nil
        }
    }

    // MARK: 面积

    /// 按水平带切开逐带相加；带的边界取所有顶点和边的交点，所以对折线是精确的
    public var area: Double {
        if let exactArea { return abs(exactArea) }
        guard let first = loops.first, !first.isEmpty else { return 0 }
        struct Edge { var a: Vec2, b: Vec2, loop: Int }
        var edges: [Edge] = []
        for (i, l) in loops.enumerated() {
            for k in l.indices {
                let a = l[k], b = l[(k + 1) % l.count]
                if a.y != b.y { edges.append(a.y < b.y ? Edge(a: a, b: b, loop: i) : Edge(a: b, b: a, loop: i)) }
            }
        }
        let span = op == .region ? Array(loops.joined()) : first
        guard let lo = span.map(\.y).min(), let hi = span.map(\.y).max() else { return 0 }
        var ys = Set(loops.joined().map(\.y).filter { $0 >= lo && $0 <= hi })
        edges.removeAll { $0.b.y <= lo || $0.a.y >= hi }
        for i in edges.indices {
            for j in edges.indices where j > i {
                let e = edges[i], f = edges[j]
                // 同一个图形自己相交（五角星那样）也要算
                guard e.a.y < f.b.y, f.a.y < e.b.y, min(e.a.x, e.b.x) <= max(f.a.x, f.b.x), min(f.a.x, f.b.x) <= max(e.a.x, e.b.x) else { continue }
                let d = e.b - e.a, q = f.b - f.a, den = d.cross(q)
                if abs(den) < 1e-15 { continue }
                let t = (f.a - e.a).cross(q) / den, u = (f.a - e.a).cross(d) / den
                if t > 0, t < 1, u > 0, u < 1 { ys.insert(e.a.y + d.y * t) }
            }
        }
        let cuts = ys.sorted()
        guard cuts.count > 1 else { return 0 }
        edges.sort { $0.a.y < $1.a.y }
        var total = 0.0, next = 0
        var active: [Edge] = []
        for i in 1..<cuts.count {
            let y0 = cuts[i - 1], y1 = cuts[i], mid = (y0 + y1) / 2
            guard y1 > y0 else { continue }
            while next < edges.count, edges[next].a.y < mid { active.append(edges[next]); next += 1 }
            active.removeAll { $0.b.y <= mid }
            var xs = active.map { e in (x: e.a.x + (e.b.x - e.a.x) * (mid - e.a.y) / (e.b.y - e.a.y), loop: e.loop) }
            xs.sort { $0.x < $1.x }
            var inside = Array(repeating: false, count: loops.count)
            for k in xs.indices {
                let on = op == .region ? inside.reduce(false) { $0 != $1 } : inside[0] && inside.dropFirst().allSatisfy({ $0 == (op == .intersection) })
                if k > 0, on { total += (xs[k].x - xs[k - 1].x) * (y1 - y0) }
                inside[xs[k].loop].toggle()
            }
        }
        return total
    }
}

extension Sketch {
    /// 能参与填充的封闭图形
    public static func closedShapes(_ objs: [GeoObject], _ g: [UUID: Geometry]) -> [GeoObject] {
        objs.filter { o in
            if case .fillArea = o.definition { return false }
            return g[o.id].flatMap(FillGeom.loop) != nil
        }
    }

    /// 所选线段首尾相接围成的图形，每个用顶点表示。里面的线（中线、对角线）不算，取最外面一圈；
    /// 两个图形只碰在一个顶点上时分开算
    public static func segmentLoops(_ objs: [GeoObject], _ g: [UUID: Geometry]) -> [[UUID]] {
        var at: [(id: UUID, p: Vec2)] = []
        func vertex(_ id: UUID) -> Int? {
            guard let p = g[id]?.asPoint else { return nil }
            if let i = at.firstIndex(where: { $0.id == id || $0.p.distance(to: p) < 1e-9 }) { return i }
            at.append((id, p))
            return at.count - 1
        }
        var next: [Int: Set<Int>] = [:]
        for o in objs {
            guard case .lineThrough(let a, let b, .segment) = o.definition, let i = vertex(a), let j = vertex(b), i != j else { continue }
            next[i, default: []].insert(j)
            next[j, default: []].insert(i)
        }
        // 去掉只连着一条线的端点
        while let v = next.first(where: { $0.value.count == 1 })?.key {
            for w in next[v]! { next[w]?.remove(v) }
            next[v] = nil
            next = next.filter { !$0.value.isEmpty }
        }
        var loops: [[Int]] = []
        var left = Set(next.keys)
        while let seed = left.min() {
            var part: Set<Int> = [seed], queue = [seed]
            while let v = queue.popLast() { for w in next[v]! where part.insert(w).inserted { queue.append(w) } }
            left.subtract(part)
            // 从最左边的顶点出发，逆时针沿最外圈走
            let start = part.min { (at[$0].p.x, at[$0].p.y, $0) < (at[$1].p.x, at[$1].p.y, $1) }!
            func turn(_ v: Int, from back: Double) -> Int? {
                next[v]!.min { angle(v, $0, back) < angle(v, $1, back) }
            }
            func angle(_ v: Int, _ w: Int, _ back: Double) -> Double {
                let d = at[w].p - at[v].p
                var a = (atan2(d.y, d.x) - back).truncatingRemainder(dividingBy: 2 * .pi)
                if a <= 1e-9 { a += 2 * .pi }
                return a
            }
            var walk = [start], prev = start, cur = turn(start, from: .pi)!
            let first = cur
            for _ in 0..<(4 * part.count * part.count) {
                let d = at[prev].p - at[cur].p
                let n = turn(cur, from: atan2(d.y, d.x))!
                if cur == start, n == first { break }
                walk.append(cur)
                (prev, cur) = (cur, n)
            }
            // 走到重复的顶点就截下一圈
            var stack: [Int] = []
            for v in walk + [start] {
                if let i = stack.firstIndex(of: v) {
                    if stack.count - i >= 3 { loops.append(Array(stack[i...])) }
                    stack.removeSubrange((i + 1)...)
                } else { stack.append(v) }
            }
        }
        return loops.filter { abs(ExprShoelace.area($0.map { at[$0].p })) > 1e-12 }.map { $0.map { at[$0].id } }
    }

    /// 以这些点为顶点的多边形：已有同样的就用，没有就建一个隐藏的
    public mutating func polygonHelper(_ pts: [UUID], style: Style) -> UUID {
        func key(_ p: [UUID]) -> [UUID] {
            let all = [p, Array(p.reversed())].flatMap { q in q.indices.map { Array(q[$0...] + q[..<$0]) } }
            return all.min { $0.map(\.uuidString).lexicographicallyPrecedes($1.map(\.uuidString)) } ?? []
        }
        let want = key(pts)
        for o in objects { if case .polygon(let p) = o.definition, p.count == pts.count, key(p) == want { return o.id } }
        let used = Set(objects.map(\.name))
        var i = 1
        while used.contains("\(SmartSnap.helperPrefix)\(i)") { i += 1 }
        return add(.polygon(points: pts), name: "\(SmartSnap.helperPrefix)\(i)", style: style, label: LabelSpec(visible: false), hidden: true)
    }

    /// 图形的叫法：线段围成的辅助多边形用顶点叫
    public func shapeName(_ id: UUID) -> String {
        guard let o = self[id] else { return "?" }
        if SmartSnap.isHelper(o), case .polygon(let p) = o.definition {
            var n = p.map { self[$0]?.name ?? "?" }
            if let i = n.indices.min(by: { n[$0] < n[$1] }) { n = Array(n[i...] + n[..<i]) }   // 从 A 叫起，ABC 而不是 ACB
            if n.count > 2, n[n.count - 1] < n[1] { n = [n[0]] + n.dropFirst().reversed() }
            return n.joined()
        }
        return o.name
    }

    /// 挖空时外框是面积最大的那个，排在最前面
    public static func outerFirst(_ shapes: [GeoObject], _ g: [UUID: Geometry]) -> [GeoObject] {
        shapes.enumerated().sorted { a, b in
            let x = abs(ExprShoelace.area(FillGeom.loop(g[a.element.id]!)!)), y = abs(ExprShoelace.area(FillGeom.loop(g[b.element.id]!)!))
            return x == y ? a.offset < b.offset : x > y
        }.map(\.element)
    }

    /// 原地旋转：转动所选对象（和它们依赖的）里的自由点等。返回没法原地转的对象（函数图像、方程画的曲线……）
    @discardableResult
    public mutating func rotateInPlace(_ ids: Set<UUID>, about c: Vec2, radians a: Double) -> Set<UUID> {
        let sim = Similarity.rotation(about: c, radians: a)
        var all = ids
        for o in objects where ids.contains(o.id) { if case .polygon(let p) = o.definition { all.formUnion(p) } }
        let handles = Set(freeHandles(for: all).filter {
            switch self[$0]?.definition {
            case .freePoint?, .text?, .image?, .ink?: return true
            default: return false   // 滑块、立体图形不转
            }
        })
        func turned(_ p: Vec2) -> Vec2 { sim.apply(p) }
        for i in objects.indices where handles.contains(objects[i].id) {
            switch objects[i].definition {
            case .freePoint(let x, let y): let p = turned(Vec2(x, y)); objects[i].definition = .freePoint(x: p.x, y: p.y)
            case .text(let x, let y): let p = turned(Vec2(x, y)); objects[i].definition = .text(x: p.x, y: p.y)
            case .image(var s): s.center = turned(s.center); objects[i].definition = .image(s)
            case .ink(var s): s.points = s.points.map(turned); objects[i].definition = .ink(s)
            default: break
            }
        }
        // 圆跟着整体转了，圆上的点的角度也要跟着转
        for i in objects.indices {
            if case .pointOnCircle(let circle, let angle) = objects[i].definition {
                let free = freeHandles(for: [circle])
                if !free.isEmpty, free.isSubset(of: handles) { objects[i].definition = .pointOnCircle(circle: circle, angle: angle + a) }
            }
        }
        return Set(objects.filter { o in
            ids.contains(o.id) && !handles.contains(o.id) && ancestors(of: [o.id]).isDisjoint(with: handles)
        }.map(\.id))
    }
}

enum ExprShoelace {
    static func area(_ p: [Vec2]) -> Double {
        p.indices.reduce(0) { $0 + p[$1].cross(p[($1 + 1) % p.count]) } / 2
    }
}
