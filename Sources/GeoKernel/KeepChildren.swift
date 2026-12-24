import Foundation

extension Sketch {
    /// 删除对象但尽量保留子对象：子对象停在原来的位置，变成不依赖被删对象的图形。
    /// - 点变成自由点；
    /// - 由被删的点构成的图形（线段、圆、多边形……）改用原位置上的隐藏点；
    /// - 由被删的线、圆决定的直线和圆，固定成当前的样子；
    /// - 其余的（切点、区域这类离开父对象没有意义的）一起删除。
    /// 返回实际删除的 id
    @discardableResult
    public mutating func removeKeepingChildren(_ ids: Set<UUID>, geometry g: [UUID: Geometry]) -> Set<UUID> {
        // 坐标轴、滑块、立体图形的子对象没法独立存在
        var gone = ids
        var result: [GeoObject] = []
        var substitutes: [UUID: UUID] = [:]
        var helpers = Set<String>()
        let all = objects

        func freshName() -> String {
            var i = 1
            let used = Set(all.map(\.name)).union(helpers)
            while used.contains("\(SmartSnap.helperPrefix)\(i)") { i += 1 }
            helpers.insert("\(SmartSnap.helperPrefix)\(i)")
            return "\(SmartSnap.helperPrefix)\(i)"
        }
        func hidden(_ p: Vec2) -> UUID {
            let o = GeoObject(name: freshName(), definition: .freePoint(x: p.x, y: p.y), label: LabelSpec(visible: false), hidden: true)
            result.append(o)
            return o.id
        }
        let ctx = EvalContext.of(self, geometry: g)
        for original in all {
            if gone.contains(original.id) { continue }
            var o = original
            // 式子里用到被删图形的坐标、长度：换成现在的数
            let used = namedParents(of: o.definition).filter(gone.contains)
            if !used.isEmpty {
                let names = Set(used.compactMap { self[$0]?.name })
                let angles = names.reduce(into: [String: String]()) { if let v = ctx.variables[$1] { $0[$1] = MeasureText.number(v) } }
                func fix(_ s: String) -> String { MeasureText.freezing(Sketch.replacing(s, angles, calls: []), names, ctx) }
                o.definition = o.definition.mapExpressions(fix)
                if let t = o.label.text, !t.contains("{{") { o.label.text = fix(t) }
            }
            if o.kind == .button {
                var kept = o
                if case .button(var spec) = kept.definition {
                    spec.removeTargets(gone)
                    kept.definition = .button(spec)
                }
                result.append(kept)
                continue
            }
            let lost = o.parents.filter(gone.contains)
            if lost.isEmpty { result.append(o); continue }
            var kept = o
            switch (o.kind, g[o.id]) {
            case (.point, .point(let p)?):
                kept.definition = .freePoint(x: p.x, y: p.y)
            case (.line, _) where isAxisLine(o), (.angle, _) where lost.contains(where: { g[$0]?.asPoint == nil }):
                gone.insert(o.id)
                continue
            case (.iteration, _):
                gone.insert(o.id)
                continue
            default:
                if lost.allSatisfy({ g[$0]?.asPoint != nil }) {
                    // 缺的都是点：换成原位置的隐藏点
                    var map: [UUID: UUID] = [:]
                    for id in lost {
                        if substitutes[id] == nil { substitutes[id] = hidden(g[id]!.asPoint!) }
                        map[id] = substitutes[id]!
                    }
                    kept.definition = o.definition.remapped(map)
                } else if case .line(let l)? = g[o.id] {
                    kept.definition = .lineThrough(a: hidden(l.p), b: hidden(l.q), kind: l.kind)
                } else if case .circle(let c, let r)? = g[o.id] {
                    kept.definition = .circleRadius(center: hidden(c), radius: String(format: "%.12f", r))
                } else if case .polygon(let pts)? = g[o.id], pts.count >= 3, pts.count <= 64 {
                    kept.definition = .polygon(points: pts.map(hidden))
                } else {
                    gone.insert(o.id)
                    continue
                }
            }
            result.append(kept)
        }
        objects = result
        return gone
    }

    private func isAxisLine(_ o: GeoObject) -> Bool { if case .axisLine = o.definition { return true }; return false }
}
