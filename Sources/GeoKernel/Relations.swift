import Foundation

extension Sketch {
    /// 画完以后把图里的关系用一段话说出来，让 AI 拿去和题目逐条对照：读错题、漏条件、漏线都看得出来
    public func relations() -> String {
        guard space == nil else { return "" }
        func n(_ id: UUID) -> String { self[id]?.name ?? "?" }
        /// 隐藏的辅助线、圆换成看得懂的说法
        func on(_ id: UUID) -> String {
            guard let o = self[id] else { return "?" }
            switch o.definition {
            case .lineThrough(let a, let b, _): return n(a) + n(b)
            case .perpendicular(let l, let p) where o.hidden: return "过 \(n(p)) 垂直于 \(on(l)) 的直线"
            case .parallel(let l, let p) where o.hidden: return "过 \(n(p)) 平行于 \(on(l)) 的直线"
            case .axisLine: return o.name
            default: return o.hidden ? describe(o) : "\(o.kind == .circle ? "圆 " : "")\(o.name)"
            }
        }
        var free: [String] = [], built: [String] = [], lines: [String] = [], dashed: [String] = [], curves: [String] = [], signs: [String] = []
        var regular: [String: [String]] = [:], order: [String] = []
        var equal: [Int: [String]] = [:]
        let g = Solver.solve(self).geometry
        for o in objects where !o.hidden {
            switch o.definition { case .pointOnLine, .pointOnCircle, .pointOnCurve: free.append(o.name); default: break }
            switch o.definition {
            case .freePoint: free.append(o.name)
            case .pointOnLine(let l, _): built.append("\(o.name) 在 \(on(l)) 上")
            case .pointOnCircle(let c, _): built.append("\(o.name) 在\(on(c).hasPrefix("圆") ? "" : " ")\(on(c)) 上")
            case .regularVertex(let a, let b, let k, _):
                let key = "由 \(n(a))\(n(b)) 作正\(k == 4 ? "方" : k == 3 ? "三角" : "\(k) 边")形"
                if regular[key] == nil { order.append(key) }
                regular[key, default: []].append(o.name)
            case .intersection(let a, let b, _):
                let circles = [a, b].compactMap { id -> String? in
                    if case .compassCircle(let c, let x, let y)? = self[id]?.definition, self[id]?.hidden == true { return "\(n(c))\(o.name) = \(n(x))\(n(y))" }
                    return nil
                }
                let rest = [a, b].filter { id in if case .compassCircle? = self[id]?.definition, self[id]?.hidden == true { return false }; return true }
                built.append(circles.isEmpty ? "\(o.name) 是 \(on(a)) 和 \(on(b)) 的交点" : (rest.map { "\(o.name) 在 \(on($0)) 上" } + circles).joined(separator: "，"))
            case .transformed(let s, .translate(let a, let b), .point): built.append("\(n(s))\(o.name) 平行且等于 \(n(a))\(n(b))")
            case .transformed(let s, .rotate(let c, let angle), .point): built.append("\(o.name) 是 \(n(s)) 绕 \(n(c)) 逆时针转 \(MathText.plain(angle))° 的像")
            case .transformed(let s, .reflectLine(let l), .point): built.append("\(o.name) 是 \(n(s)) 关于 \(on(l)) 的对称点")
            case .computedPoint: built.append("\(o.name) 由式子决定")
            case .lineThrough(let a, let b, _):
                if o.style.dash == .dashed { dashed.append(n(a) + n(b)) } else { lines.append(n(a) + n(b)) }
                if o.style.marks > 0 { equal[o.style.marks, default: []].append(n(a) + n(b)) }
            case .angleMark(let a, let v, let c, _):
                if case .angle(let m)? = g[o.id] { signs.append("∠\(n(a))\(n(v))\(n(c)) = \(MeasureText.number((abs(m.sweep) * 180 / .pi * 100).rounded() / 100))°") }
            case .text, .axisLine, .button, .image, .ink, .slider, .solidVertex: break
            case .polygon: break
            default: if o.kind == .point { built.append("\(o.name) 是 \(describe(o))") } else { curves.append(describe(o)) }
            }
        }
        built = order.map { "\(regular[$0]!.joined(separator: "、")) \($0)" } + built
        signs += equal.sorted { $0.key < $1.key }.map { $0.value.joined(separator: " = ") }.filter { $0.contains("=") }
        return [("可以拖的点", free), ("关系", built), ("实线", lines), ("虚线", dashed), ("其他", curves), ("记号", signs)]
            .filter { !$0.1.isEmpty }.map { "\($0.0)：\($0.1.joined(separator: $0.0 == "关系" ? "；" : "、"))" }.joined(separator: "。")
    }
}
