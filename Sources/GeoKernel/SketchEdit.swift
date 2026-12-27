import Foundation

public struct EditError: LocalizedError, CustomStringConvertible {
    public let description: String
    public init(_ d: String) { description = d }
}

/// 增量修改和测量（MCP 用）
public enum SketchEdit {
    public struct Changes: Equatable {
        /// 新加的点改了什么构造、哪些关系拖动后不成立（见 makeDraggable）
        public var drag = Sketch.DragReport()
        public var removed: [String] = [], renamed: [String] = [], modified: [String] = [], added: [String] = []
        public var isEmpty: Bool { removed.isEmpty && renamed.isEmpty && modified.isEmpty && added.isEmpty }
        public var text: String {
            [("删除", removed), ("改名", renamed), ("修改", modified), ("新增", added)].filter { !$0.1.isEmpty }
                .map { "\($0.0)：\($0.1.joined(separator: "、"))" }.joined(separator: "；")
        }
    }

    /// 依次：删除 → 改名 → 执行脚本（已有的名字是重新定义，没写的属性保持原样；新名字是新增）。
    /// 任何一步不成立就抛错，s 不变。mine：同一次作图里前几步加的，和这次新加的一样看待
    public static func apply(remove: [String] = [], cascade: Bool = false, rename: [(from: String, to: String)] = [], script: String = "", mine: Set<UUID> = [],
                             to s: inout Sketch) throws -> Changes {
        var t = s
        var out = Changes()
        func id(_ name: String) throws -> UUID {
            if let o = t.objects.first(where: { $0.name == plainPrimes(name) }) { return o.id }
            throw EditError("没有叫 \(name) 的对象。现有：" + t.objects.map(\.name).joined(separator: "、"))
        }
        if !remove.isEmpty {
            let ids = Set(try remove.map(id))
            // 立体的顶点、坐标轴的轴线跟着删，不算“依赖它的对象”
            let others = t.descendants(of: ids).subtracting(ids).compactMap { t[$0] }.filter {
                switch $0.definition {
                case .solidVertex(let x, _), .axisLine(let x, _): return !ids.contains(x)
                case .button: return false
                default: return true
                }
            }
            if !others.isEmpty, !cascade {
                throw EditError("\(others.map(\.name).joined(separator: "、")) 依赖要删除的对象；确定一起删就传 cascade=true")
            }
            let before = t.objects
            t.remove(ids)
            out.removed = before.filter { !t.contains($0.id) }.map(\.name)
        }
        for r in rename {
            let x = try id(r.from), to = plainPrimes(r.to.trimmingCharacters(in: .whitespaces))
            guard !to.isEmpty else { throw EditError("新名字是空的") }
            if r.from == to { continue }
            let pushed = t.rename(x, to: to)
            out.renamed.append("\(r.from) → \(to)" + (pushed.flatMap { t[$0]?.name }.map { "（原来的 \(to) 改叫 \($0)）" } ?? ""))
        }
        if !script.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            let before = t
            do { t.objects = try ConstructionScript.apply(script, to: t.objects) } catch let e as ScriptError {
                let all = ConstructionScript.diagnose(script, to: before.objects)
                throw EditError("脚本有错误，什么都没改：\n" + (all.isEmpty ? e.description : all.joined(separator: "\n")))
            }
            t.placeLabels(script: script, old: before.objects)
            let had = Set(before.objects.map(\.id))
            out.drag = t.makeDraggable(among: Set(t.objects.map(\.id)).subtracting(had).union(mine))
            for o in t.objects {
                if let old = before[o.id] { if old != o { out.modified.append(o.name) } } else { out.added.append(o.name) }
            }
        }
        guard t.isWellFormed else { throw EditError("改完之后对象之间的引用关系不对") }
        s = t
        return out
    }

    // MARK: 测量

    static func number(_ v: Double, angle: Bool = false) -> String {
        let d = AxesLayoutFormat.format(v, decimals: 6)
        guard let e = ExactValue.latex(v, rationalOnly: angle), e != d else { return d }
        return "\(e)（≈ \(d)）"
    }

    /// 立体图形上的点：len、dist、angle 按空间里的量（画面上的投影长度没有意义）
    public static func spatial(_ e: Expr, _ ctx: EvalContext) -> Expr {
        switch e {
        case .number, .variable: return e
        case .negate(let a): return .negate(spatial(a, ctx))
        case .binary(let op, let a, let b): return .binary(op, spatial(a, ctx), spatial(b, ctx))
        case .integral(let v, let a, let b, let f): return .integral(variable: v, lower: spatial(a, ctx), upper: spatial(b, ctx), body: spatial(f, ctx))
        case .call(let name, let args):
            let to = ["len": "len3d", "dist": "len3d", "angle": "angle3d"][name]
            let solids = args.map { a -> UUID? in if case .variable(let n) = a { return ctx.space(n)?.solid }; return nil }
            if let to, let first = solids.first, first != nil, solids.allSatisfy({ $0 == first }), args.count == (to == "len3d" ? 2 : 3) { return .call(to, args) }
            return .call(name, args.map { spatial($0, ctx) })
        }
    }

    public static func measure(_ s: Sketch, expressions: [String]) -> String {
        let r = Solver.solve(s)
        let ctx = EvalContext.of(s, result: r)
        return expressions.map { src in
            do {
                let e = spatial(try ExprParser.parse(src), ctx), v = try e.evaluate(ctx)
                return "\(src) = \(v.isFinite ? number(v, angle: ExactValue.isAngle(e)) : "没有意义")"
            } catch { return "\(src)：算不出来（\(error)）" }
        }.joined(separator: "\n")
    }

    /// 没指定要量什么时，列出主要的量
    public static func report(_ s: Sketch) -> String {
        let r = Solver.solve(s)
        func name(_ id: UUID) -> String { s[id]?.name ?? "?" }
        var points: [String] = [], lengths: [String] = [], others: [String] = [], missing: [String] = []
        for o in s.objects where !o.hidden {
            switch r.geometry[o.id] {
            case .point(let p)?:
                if let q = r.space[o.id]?.p {
                    points.append("\(o.name)（立体内坐标）= (\(number(q.x)), \(number(q.y)), \(number(q.z)))")
                } else { points.append("\(o.name) = (\(number(p.x)), \(number(p.y)))") }
            case .line(let l)? where l.kind.isFinite:
                if case .lineThrough(let a, let b, _) = o.definition {
                    if let x = r.space[a], let y = r.space[b], x.solid == y.solid {
                        lengths.append("\(name(a))\(name(b))（空间长度）= \(number(x.p.distance(to: y.p)))")
                    } else { lengths.append("\(name(a))\(name(b)) = \(number(l.p.distance(to: l.q)))") }
                }
            case .circle(_, let rad)?: others.append("圆 \(o.name)：半径 \(number(rad))，面积 \(number(.pi * rad * rad))")
            case .polygon(let p)?: others.append("\(o.name)：面积 \(number(abs(ExprShoelace.area(p))))")
            case .fill(let f)?: others.append("\(o.name)（\(s.describe(o))）：面积 \(number(f.area))")
            case .arc(let a)?: others.append("圆弧 \(o.name)：半径 \(number(a.radius))，圆心角 \(number(abs(a.sweep) * 180 / .pi, angle: true))°，弧长 \(number(a.length))")
            case .angle(let a)?: others.append("角 \(o.name)（\(s.describe(o))）：\(number(abs(a.sweep) * 180 / .pi, angle: true))°")
            case .undefined?, nil: missing.append(o.name)
            default: break
            }
        }
        var out: [String] = []
        for (t, l) in [("点", points), ("长度", lengths), ("其他", others)] where !l.isEmpty { out.append("## \(t)\n" + l.map { "- " + $0 }.joined(separator: "\n")) }
        if !missing.isEmpty { out.append("现在作不出来：" + missing.joined(separator: "、")) }
        return out.isEmpty ? "没有可以量的对象" : out.joined(separator: "\n")
    }
}
