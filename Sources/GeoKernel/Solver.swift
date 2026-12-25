import Foundation

/// 立体图形中的点：所属立体 + 内部三维坐标（用于空间长度、空间角度、截面）
public struct SpacePoint: Equatable, Sendable {
    public var solid: UUID
    public var p: Vec3
}

public struct SolveResult: Sendable {
    public var geometry: [UUID: Geometry]
    /// 滑块和已求出的角标记（度）
    public var variables: [String: Double]
    public var space: [UUID: SpacePoint]
    /// 按草稿精度算的轨迹（拖动时点少一半），松手后要重算
    public var draftLoci: Set<UUID> = []
    /// 按草稿层数算的迭代（拖动时份数受限），松手后要补全
    public var draftIterations: Set<UUID> = []

    public init(geometry: [UUID: Geometry], variables: [String: Double], space: [UUID: SpacePoint]) {
        self.geometry = geometry; self.variables = variables; self.space = space
    }
}

/// 上一次的求解结果：轨迹依赖的对象（驱动点、描迹点和它们的全部祖先）定义和位置都没变、滑块也没变时，直接用上次的轨迹。
/// 轨迹最费时（每个点都要把一段构造重算一遍），拖动和它无关的点时不用每帧重算
public struct PreviousSolve: Sendable {
    public var sketch: Sketch
    public var result: SolveResult
    public init(sketch: Sketch, result: SolveResult) { self.sketch = sketch; self.result = result }
}

/// 根据构造定义计算所有对象的实际几何。对象数组本身是拓扑序，顺序计算即可；轨迹最后单独计算。
public enum Solver {
    public static func evaluate(_ sketch: Sketch) -> [UUID: Geometry] { solve(sketch).geometry }

    public static func solve(_ sketch: Sketch, reusing previous: PreviousSolve? = nil) -> SolveResult {
        let sketch = sketch.inReferenceOrder()
        var ctx = SolverContext(sketch: sketch, variables: variables(of: sketch))
        for obj in sketch.objects where !obj.isLocus && !obj.isIteration {
            ctx.evaluate(obj, obj.definition)
        }
        var r = SolveResult(geometry: [:], variables: [:], space: [:])
        loci(sketch, &ctx, previous: previous, draft: false, into: &r)
        iterations(sketch, &ctx, previous: previous, draft: false, into: &r)
        r.geometry = ctx.geometry; r.space = ctx.space
        r.variables = includingAngles(sketch.objects, geometry: ctx.geometry, variables: ctx.variables)
        return r
    }

    /// 算轨迹（放在最后：要用到其他对象的结果）。draft：拖动、动画时点少一半
    static func loci(_ sketch: Sketch, _ ctx: inout SolverContext, previous: PreviousSolve?, draft: Bool, into r: inout SolveResult) {
        var byId: [UUID: GeoObject]?
        for obj in sketch.objects where obj.isLocus {
            guard case .locus(let tracer, let driver, let n) = obj.definition else { continue }
            if let prev = previous, let old = prev.result.geometry[obj.id], prev.result.variables == ctx.variables,
               draft || !prev.result.draftLoci.contains(obj.id) {
                if byId == nil { byId = Dictionary(prev.sketch.objects.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a }) }
                let deps = sketch.ancestors(of: [tracer, driver]).union([tracer, driver, obj.id])
                // 驱动点自己动（拖它、给它放动画）不改变轨迹的形状：驱动点只比参数以外的部分，
                // 驱动点和描迹点之间的对象只比定义（位置跟着驱动点变），交点的序号也不比
                let chain = sketch.descendants(of: [driver])
                func same(_ id: UUID) -> Bool {
                    guard let a = ctx.objects[id], let b = byId![id] else { return false }
                    if id == obj.id { return a == b }
                    if id == driver {
                        var x = a, y = b
                        x.definition = withParameter(a.definition, 0); y.definition = withParameter(b.definition, 0)
                        return x == y
                    }
                    if chain.contains(id) {
                        var x = a, y = b
                        if a.definition.branchGroup != nil { x.definition = a.definition.withBranch(0); y.definition = b.definition.withBranch(0) }
                        return x == y
                    }
                    return a == b && ctx.geometry[id] == prev.result.geometry[id]
                }
                // 序号不比，所以换成另一个交点时看不出来：描点现在的位置要在原来的轨迹上才沿用
                if deps.allSatisfy(same), passes(old, ctx.g(tracer).asPoint) {
                    ctx.geometry[obj.id] = old
                    if prev.result.draftLoci.contains(obj.id) { r.draftLoci.insert(obj.id) }
                    continue
                }
            }
            ctx.geometry[obj.id] = locus(tracer: tracer, driver: driver, samples: draft ? max(10, n / 2) : n, sketch: sketch, base: ctx, draft: draft)
            if draft { r.draftLoci.insert(obj.id) }
        }
        // 用到轨迹的对象（轨迹的变换像、像上的点……）先前算的时候轨迹还没有，补算一遍
        let ids = Set(sketch.objects.filter(\.isLocus).map(\.id))
        guard !ids.isEmpty else { return }
        let after = sketch.descendants(of: ids)
        for obj in sketch.objects where after.contains(obj.id) && !obj.isLocus && !obj.isIteration { ctx.evaluate(obj, obj.definition) }
    }

    /// 轨迹经过这一点（这一点没有定义时不判断）
    private static func passes(_ g: Geometry, _ p: Vec2?) -> Bool {
        guard let p else { return true }
        guard case .polyline(let runs) = g else { return false }
        let pts = runs.flatMap { $0 }, size = extent(of: pts)
        // 离得远的地方取点稀，按两边的点距放宽
        return runs.contains { run in
            zip(run, run.dropFirst()).contains { a, b in LineGeom(p: a, q: b, kind: .segment).distance(to: p) < max(size / 200, a.distance(to: b) * 0.2) }
        }
    }

    /// 连续地求解（拖动、滑块、动画时用）。memory：交点上一次有定义时的位置，以及没作出来的交点上一次的位置。
    /// 同一对曲线的所有交点（作出来的和没作出来的）按“移动距离的平方和最小”重新配对（GeoGebra 的做法），
    /// 不按固定的序号，所以曲线的交点数变了、或者交点的先后变了，点也不会突然跳到另一个交点上。
    /// 返回求解结果、需要写回的新序号（只含变了的）和下一帧用的记忆
    public static func solve(_ sketch: Sketch, following memory: Continuity, reusing previous: PreviousSolve? = nil, draft: Bool = false) -> (result: SolveResult, branches: [UUID: Int], memory: Continuity) {
        let sketch = sketch.inReferenceOrder()
        var ctx = SolverContext(sketch: sketch, variables: variables(of: sketch))
        ctx.follow = memory
        for obj in sketch.objects where !obj.isLocus && !obj.isIteration {
            ctx.evaluate(obj, obj.definition)
        }
        var r = SolveResult(geometry: [:], variables: [:], space: [:])
        loci(sketch, &ctx, previous: previous, draft: draft, into: &r)
        iterations(sketch, &ctx, previous: previous, draft: draft, into: &r)
        var branches: [UUID: Int] = [:]
        for (id, k) in ctx.chosen {
            guard let k = k >= 0 ? k : ctx.parked[id] else { continue }
            if let old = ctx.objects[id]?.definition.branchGroup?.branch, old != k { branches[id] = k }
        }
        r.geometry = ctx.geometry; r.space = ctx.space
        r.variables = includingAngles(sketch.objects, geometry: ctx.geometry, variables: ctx.variables)
        return (r, branches, ctx.remembered(memory))
    }

    /// 只记作出来的交点的位置（测试、旧接口用）
    public static func solve(_ sketch: Sketch, following previous: [UUID: Vec2]) -> (result: SolveResult, branches: [UUID: Int]) {
        let r = solve(sketch, following: Continuity(points: previous))
        return (r.result, r.branches)
    }

    /// 所有滑块的当前值（名字 → 值）
    public static func variables(of sketch: Sketch) -> [String: Double] {
        var v: [String: Double] = [:]
        for o in sketch.objects {
            if case .slider(let value, let lo, let hi, _, _, _) = o.definition {
                v[o.name] = min(max(value, min(lo, hi)), max(lo, hi))
            }
        }
        return v
    }

    /// 求解中只加入已算出的角。绘图、导出也按同一规则取值，保留滑块的优先级。
    static func includingAngles(_ objects: some Sequence<GeoObject>, geometry: [UUID: Geometry],
                                variables: [String: Double]) -> [String: Double] {
        var vars = variables
        for o in objects where o.kind == .angle && !o.name.isEmpty && vars[o.name] == nil {
            if case .angle(let a)? = geometry[o.id] { vars[o.name] = abs(a.sweep) * 180 / .pi }
        }
        return vars
    }

    // MARK: 轨迹

    /// 驱动对象的参数范围
    static func parameterRange(_ driver: GeoObject, _ ctx: SolverContext) -> ClosedRange<Double>? {
        switch driver.definition {
        case .pointOnLine(let l, _):
            guard let lg = ctx.g(l).asLine else { return nil }
            switch lg.kind {
            case .segment, .vector: return 0...1
            case .ray: return 0...20
            case .line: return -10...10
            }
        case .pointOnCircle: return 0...(2 * .pi)
        case .solidEdgePoint: return 0...1
        case .solidSurfacePoint(_, _, let t): return (t <= 0 || t >= 1) ? 0...(2 * .pi) : 0...1
        case .slider(_, let lo, let hi, _, _, _): return min(lo, hi)...max(lo, hi)
        case .pointOnCurve(let c, let t):
            switch ctx.g(c) {
            case .function(let f):
                if f.isBaseGraph { return (f.tMin ?? -10)...(f.tMax ?? 10) }
                guard let a = f.tMin, let b = f.tMax else { return nil }
                return a...b
            case .conic(let k):
                switch k.kind {
                case .ellipse: return 0...(2 * .pi)
                case .parabola: return -10...10
                case .hyperbola:
                    let doms = k.domains()
                    let cur = (t > .pi / 2 && t < 3 * .pi / 2) ? 1 : 0
                    return doms[cur]
                }
            case .arc(let a): return a.start...(a.start + a.sweep)
            default: return nil
            }
        default: return nil
        }
    }

    /// 按作法就同时在 a、b 上的点：直线过的点、圆过的点，以及线上、圆上、曲线上的点
    public static func commonPoints(_ a: UUID, _ b: UUID, in objects: [UUID: GeoObject]) -> [UUID] {
        func on(_ id: UUID) -> Set<UUID> {
            var ids: Set<UUID> = []
            switch objects[id]?.definition {
            case .lineThrough(let p, let q, _)?: ids = [p, q]
            case .perpendicular(_, let p)?, .parallel(_, let p)?, .tangent(_, let p, _)?, .angleBisector(_, let p, _)?,
                 .circle(_, let p)?, .ellipse(_, _, let p)?, .hyperbola(_, _, let p)?, .arc(_, let p, _, _)?: ids = [p]
            case .circle3(let p, let q, let r)?: ids = [p, q, r]
            default: break
            }
            for o in objects.values {
                switch o.definition {
                case .pointOnLine(let c, _), .pointOnCircle(let c, _), .pointOnCurve(let c, _): if c == id { ids.insert(o.id) }
                case .intersection(let c, let d, _): if c == id || d == id, !((c == a && d == b) || (c == b && d == a)) { ids.insert(o.id) }
                default: break
                }
            }
            return ids
        }
        let first = on(a)
        return first.isEmpty ? [] : first.intersection(on(b)).sorted { $0.uuidString < $1.uuidString }
    }

    /// 驱动点（滑块）现在的参数
    static func currentParameter(_ def: Definition) -> Double? {
        switch def {
        case .pointOnLine(_, let t), .pointOnCurve(_, let t), .solidEdgePoint(_, _, _, let t): return t
        case .pointOnCircle(_, let a): return a
        case .solidSurfacePoint(_, let a, let u): return (u <= 0 || u >= 1) ? a : u
        case .slider(let v, _, _, _, _, _): return v
        default: return nil
        }
    }

    /// 轨迹取样用的参数 u 和驱动点的参数 t
    struct DriverMapping {
        private enum Kind { case same, line, ray }
        private var kind = Kind.same
        let range: ClosedRange<Double>
        /// 中段的疏密：和原来 −10…10、0…20 均匀取点差不多
        private static let k = 5.0

        init(_ def: Definition, _ ctx: SolverContext, range: ClosedRange<Double>, samples: Int) {
            guard case .pointOnLine(let l, _) = def, let g = ctx.g(l).asLine, !g.kind.isFinite else { self.range = range; return }
            kind = g.kind == .line ? .line : .ray
            let end = 1 - 0.5 / Double(samples)
            self.range = (g.kind == .line ? -end : 0)...end
        }

        var closes: Bool { kind == .line }

        func t(_ u: Double) -> Double {
            switch kind {
            case .same: return u
            case .line: return 0.5 + Self.k * u / (1 - u * u)
            case .ray: return Self.k * u / (1 - u)
            }
        }
        func u(_ t: Double) -> Double {
            switch kind {
            case .same: return t
            case .line:
                let v = (t - 0.5) / Self.k
                return abs(v) < 1e-12 ? 0 : ((1 + 4 * v * v).squareRoot() - 1) / (2 * v)
            case .ray: return max(0, t) / (Self.k + max(0, t))
            }
        }
    }

    /// 一串点的大小：去掉两头各 5%，跑到很远的不算
    static func extent(of pts: [Vec2]) -> Double {
        guard !pts.isEmpty else { return 0 }
        func spread(_ v: [Double]) -> Double { let s = v.sorted(); return s[s.count * 95 / 100] - s[s.count * 5 / 100] }
        return max(spread(pts.map(\.x)), spread(pts.map(\.y)), 1e-9)
    }

    static func withParameter(_ def: Definition, _ t: Double) -> Definition {
        switch def {
        case .pointOnLine(let l, _): return .pointOnLine(line: l, t: t)
        case .pointOnCircle(let c, _): return .pointOnCircle(circle: c, angle: t)
        case .pointOnCurve(let c, _): return .pointOnCurve(curve: c, t: t)
        case .solidEdgePoint(let s, let i, let j, _): return .solidEdgePoint(solid: s, i: i, j: j, t: t)
        case .solidSurfacePoint(let s, let a, let u):
            // 底面圆周上的点沿圆周转；母线上的点沿母线走
            return (u <= 0 || u >= 1) ? .solidSurfacePoint(solid: s, angle: t, t: u) : .solidSurfacePoint(solid: s, angle: a, t: t)
        case .slider(_, let lo, let hi, let st, let x, let y): return .slider(value: t, min: lo, max: hi, step: st, x: x, y: y)
        default: return def
        }
    }

    static func locus(tracer: UUID, driver: UUID, samples: Int, sketch: Sketch, base: SolverContext, draft: Bool = false) -> Geometry {
        guard let drv = sketch.object(driver), let natural = parameterRange(drv, base) else { return .undefined }
        let isSlider: Bool = { if case .slider = drv.definition { return true }; return false }()
        // 只重算受驱动对象影响的部分（滑块会影响所有用到变量的对象，所以全部重算）
        let affected: [GeoObject]
        if isSlider {
            affected = sketch.objects.filter { !$0.isLocus && !$0.isIteration }
        } else {
            let desc = sketch.descendants(of: [driver])
            guard desc.contains(tracer) else { return .undefined }
            affected = sketch.objects.filter { ($0.id == driver || desc.contains($0.id)) && !$0.isLocus && !$0.isIteration }
        }
        let n = max(10, min(2000, samples))
        // 直线、射线没有尽头：换一个参数 u，中间和原来差不多密，两头一直走到很远，轨迹才接得上、不缺一截
        let mapping = DriverMapping(drv.definition, base, range: natural, samples: n)
        let range = mapping.range
        let span = range.upperBound - range.lowerBound
        // 交点连续：从驱动点现在的位置出发，向两边一步步走，每一步的交点跟着上一步配对，
        // 这样轨迹一定经过现在的点，中途也不会跳到另一个交点上
        let intersections = affected.filter { $0.definition.branchGroup != nil }.map(\.id)
        var base = base
        for id in intersections {
            if let d = base.objects[id]?.definition, case .intersection(let a, let b, _) = d, let key = d.branchGroup?.key { base.knownCache[key] = commonPoints(a, b, in: base.objects) }
        }
        var start = base.follow ?? Continuity()
        for id in intersections { if let p = base.g(id).branchPosition { start.points[id] = p } }
        let i0: Int = {
            guard let t = currentParameter(drv.definition).map(mapping.u), span > 0 else { return 0 }
            var u = t
            if case .pointOnCircle = drv.definition { u = range.lowerBound + (t - range.lowerBound).truncatingRemainder(dividingBy: span); if u < range.lowerBound { u += span } }
            return min(n, max(0, Int(((u - range.lowerBound) / span * Double(n)).rounded())))
        }()
        /// 驱动参数取 u 时描点的位置，以及这时各交点的位置（下一步配对用）
        func trace(_ u: Double, _ memory: Continuity) -> (Vec2?, Continuity) {
            let t = mapping.t(u)
            var ctx = base
            ctx.follow = intersections.isEmpty ? nil : memory
            ctx.chosen = [:]
            ctx.parked = [:]
            ctx.others = [:]
            ctx.avoidsKnown = [:]
            ctx.frozen = []
            ctx.features = [:]
            if isSlider { ctx.variables[drv.name] = t }
            for obj in affected {
                ctx.evaluate(obj, obj.id == driver ? withParameter(obj.definition, t) : obj.definition)
            }
            let p = ctx.g(tracer).asPoint
            return (p.flatMap { $0.isFinite ? $0 : nil }, intersections.isEmpty ? memory : ctx.remembered(memory))
        }
        // 刚打开文件、还没有拖动过：从现在的位置起头时，把没作出来的交点也记下来。
        // 不然过椭圆上已知点的直线和椭圆的“另一个交点”，跟着跟着会配到那个已知点上
        if base.follow == nil, !intersections.isEmpty, let t = currentParameter(drv.definition) {
            start = trace(mapping.u(t), Continuity()).1
        }
        struct Sample { var t: Double; var p: Vec2?; var memory: Continuity; var breakBefore = false }
        var samplesAt = [Sample?](repeating: nil, count: n + 1)
        for order in [Array(i0...n), Array((0..<i0).reversed())] {
            var memory = start
            for i in order {
                let t = range.lowerBound + span * Double(i) / Double(n)
                let (p, m) = trace(t, memory)
                memory = m
                samplesAt[i] = Sample(t: t, p: p, memory: m)
            }
        }
        // 自适应细分（思路参考 GeoGebra 的 AlgoLocus）：每次把当前最长的一段从中间分开，直到都够短，或者用完预算。
        // 内核里没有屏幕，尺度按轨迹本身的大小定：每段不超过它的 1/150
        var result = samplesAt.map { $0! }
        let defined = result.compactMap(\.p)
        if defined.count >= 2 {
            let xs = defined.map(\.x).sorted(), ys = defined.map(\.y).sorted()
            func spread(_ v: [Double]) -> Double { v[v.count * 95 / 100] - v[v.count * 5 / 100] }
            let size = max(spread(xs), spread(ys), 1e-9)
            let maxSeg = size / 150, breakLen = size / 4
            let minGap = span / Double(n) / 1024
            // 分两轮。第一轮放粗一些，而且离得越远，允许的一段越长，跑向无穷远的一支不会把点数用光，近处先都连上。
            // 第二轮：剩下的点数按统一的标准加密，只管不太远的地方
            let center = Vec2(xs[xs.count / 2], ys[ys.count / 2])
            var second = false
            func allowed(_ a: Vec2, _ b: Vec2) -> Double {
                let far = min(a.distance(to: center), b.distance(to: center))
                if second { return far > 4 * size ? .infinity : maxSeg }
                return max(size / 30, 0.15 * (far - size))
            }
            var settled = Set<Double>()   // 分到头的段（按右端的参数记）
            var budget = draft ? n : 2 * n   // 最多再多算两倍的点（草稿一倍）：拖动时轨迹每一帧都要重算
            while budget > 0 {
                var worst = -1, worstLen = 0.0, worstRatio = 1.0
                for i in 1..<result.count {
                    guard let pa = result[i - 1].p, let pb = result[i].p, !settled.contains(result[i].t) else { continue }
                    let d = pa.distance(to: pb)
                    let ratio = d / allowed(pa, pb)
                    if ratio > worstRatio { worst = i; worstLen = d; worstRatio = ratio }
                }
                if worst < 0 {
                    if second { break }
                    second = true
                    continue
                }
                let a = result[worst - 1], b = result[worst]
                if abs(b.t - a.t) <= minGap {
                    // 分到头还连不上：断开，不画一条横穿的直线
                    settled.insert(b.t)
                    if worstLen > breakLen { result[worst].breakBefore = true }
                    continue
                }
                budget -= 1
                let tm = (a.t + b.t) / 2
                let (pm, mm) = trace(tm, a.memory)
                result.insert(Sample(t: tm, p: pm, memory: mm), at: worst)
            }
        }
        // 正好取在重合的位置（相切、三点共线）而没有定义的一个点，两边又挨得很近：跳过它，不断开
        if defined.count >= 2 {
            let near = extent(of: defined) / 60
            result = result.enumerated().filter { i, s in
                guard s.p == nil, i > 0, i + 1 < result.count, let a = result[i - 1].p, let b = result[i + 1].p else { return true }
                return a.distance(to: b) > near
            }.map(\.element)
        }
        var runs: [[Vec2]] = []
        var cur: [Vec2] = []
        for s in result {
            if let p = s.p {
                if s.breakBefore || (cur.last.map { $0.distance(to: p) > 1e6 } ?? false) { if cur.count >= 2 { runs.append(cur) }; cur = [] }
                cur.append(p)
            } else if !cur.isEmpty {
                runs.append(cur)
                cur = []
            }
        }
        if !cur.isEmpty { runs.append(cur) }
        runs = runs.filter { $0.count >= 2 }
        // 直线的两头都是无穷远点：轨迹两端几乎重合时连起来
        if mapping.closes, let a = result.first?.p, let b = result.last?.p, let first = runs.first?.first, let last = runs.last?.last, a == first, b == last,
           let size = defined.isEmpty ? nil : Optional(extent(of: defined)), a != b, a.distance(to: b) < size / 30 { runs[runs.count - 1].append(a) }
        return runs.isEmpty ? .undefined : .polyline(runs)
    }

    // MARK: 迭代

    /// 算迭代对象（放在常规对象之后：复用 PreviousSolve 缓存，拖动时按草稿上限截断，松手后补全）
    static func iterations(_ sketch: Sketch, _ ctx: inout SolverContext, previous: PreviousSolve?, draft: Bool, into r: inout SolveResult) {
        var prevById: [UUID: GeoObject]?
        for obj in sketch.objects where obj.isIteration {
            guard case .iteration(let spec) = obj.definition else { continue }
            let subgraph = sketch.iterationSubgraph(for: obj.id, sources: spec.sources)
            if let prev = previous,
               let old = prev.result.geometry[obj.id],
               prev.result.variables == ctx.variables,
               draft || !prev.result.draftIterations.contains(obj.id),
               prev.sketch[obj.id] == obj {
                if prevById == nil {
                    prevById = Dictionary(prev.sketch.objects.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
                }
                let prevSub = prev.sketch.iterationSubgraph(for: obj.id, sources: spec.sources)
                if prevSub.map(\.id) == subgraph.map(\.id) {
                    let seedIDs = Set(spec.dependencies).union(subgraph.map(\.id))
                    let watched = sketch.ancestors(of: seedIDs).union(seedIDs)
                    let unchanged = watched.allSatisfy { id in
                        guard let a = ctx.objects[id], let b = prevById![id] else { return false }
                        return a == b && ctx.geometry[id] == prev.result.geometry[id]
                    }
                    if unchanged {
                        ctx.geometry[obj.id] = old
                        if prev.result.draftIterations.contains(obj.id) { r.draftIterations.insert(obj.id) }
                        continue
                    }
                }
            }
            let (geo, usedDraft) = iteration(obj: obj, spec: spec, subgraph: subgraph, base: ctx, draft: draft)
            ctx.geometry[obj.id] = geo
            if usedDraft { r.draftIterations.insert(obj.id) }
        }
    }

    /// 求解单个迭代对象：返回几何结果以及是否因拖动草稿模式提前停止
    static func iteration(obj: GeoObject, spec: IterationSpec, subgraph: [GeoObject], base: SolverContext, draft: Bool) -> (Geometry, Bool) {
        guard spec.isValidStructure else { return (.undefined, false) }
        guard let rawDepth = base.number(spec.depth) else { return (.undefined, false) }
        let requestedDepth = max(0, Int(limited: floor(rawDepth + 1e-9)))
        let targetDepth = min(requestedDepth, IterationSpec.maxDepth)
        var truncated = requestedDepth > IterationSpec.maxDepth

        if targetDepth == 0 {
            return (.iterationCopies(IterationGeom(copies: [], requestedDepth: requestedDepth, actualDepth: 0,
                                                   truncated: false, onlyLast: spec.onlyLast)), false)
        }

        let sources = spec.sources
        let drawSubgraph = subgraph.filter { o in
            if o.hidden { return false }
            if case .axisLine = o.definition { return false }
            // 副本里的点默认不画：分形里每份都画点会糊成一片
            if !spec.showPoints, o.kind == .point { return false }
            return true
        }

        // 第 1 层：把原象点分别放到各组象点当前的位置
        var frontier: [[Vec2]] = []
        frontier.reserveCapacity(spec.maps.count)
        for group in spec.maps {
            var pts: [Vec2] = []
            pts.reserveCapacity(sources.count)
            var ok = true
            for pair in group {
                if let p = base.pt(pair.target), p.isFinite {
                    pts.append(p)
                } else {
                    ok = false
                    break
                }
            }
            if ok { frontier.append(pts) }
        }

        if frontier.isEmpty {
            return (.iterationCopies(IterationGeom(copies: [], requestedDepth: requestedDepth, actualDepth: 0,
                                                   truncated: truncated, onlyLast: spec.onlyLast)), false)
        }

        // 复用同一个局部 SolverContext 原地覆写，避免每份副本拷贝整个字典
        var ctx = base
        ctx.follow = nil
        ctx.chosen = [:]
        ctx.parked = [:]
        ctx.others = [:]
        ctx.frozen = []
        let hasFeatures = subgraph.contains { if case .functionPoint = $0.definition { return true }; return false }

        var copies: [IterationCopy] = []
        var actualDepth = 0
        var usedDraft = false

        for level in 1...targetDepth {
            if copies.count + frontier.count > IterationSpec.maxCopies {
                truncated = true
                break
            }
            if draft && level > 1 && copies.count + frontier.count > IterationSpec.draftMaxCopies {
                usedDraft = true
                break
            }
            var nextFrontier: [[Vec2]] = []
            if level < targetDepth {
                nextFrontier.reserveCapacity(min(IterationSpec.maxCopies, frontier.count * spec.maps.count))
            }
            for inputPts in frontier {
                if hasFeatures { ctx.features = [:] }
                for (src, pos) in zip(sources, inputPts) {
                    ctx.geometry[src] = .point(pos)
                    ctx.space[src] = nil
                }
                for sub in subgraph {
                    ctx.evaluate(sub, sub.definition)
                }
                var items: [IterationItem] = []
                items.reserveCapacity(drawSubgraph.count)
                for sub in drawSubgraph {
                    let g = ctx.g(sub.id)
                    if g.isDefined { items.append(IterationItem(sourceID: sub.id, geometry: g)) }
                }
                copies.append(IterationCopy(level: level, items: items))

                if level < targetDepth {
                    for group in spec.maps {
                        var nextPts: [Vec2] = []
                        nextPts.reserveCapacity(sources.count)
                        var ok = true
                        for pair in group {
                            if let p = ctx.pt(pair.target), p.isFinite {
                                nextPts.append(p)
                            } else {
                                ok = false
                                break
                            }
                        }
                        if ok { nextFrontier.append(nextPts) }
                    }
                }
            }
            actualDepth = level
            frontier = nextFrontier
            if frontier.isEmpty { break }
        }

        return (.iterationCopies(IterationGeom(copies: copies, requestedDepth: requestedDepth, actualDepth: actualDepth,
                                               truncated: truncated, onlyLast: spec.onlyLast)), usedDraft)
    }
}

extension GeoObject {
    public var isLocus: Bool { if case .locus = definition { return true }; return false }
    public var isIteration: Bool { if case .iteration = definition { return true }; return false }
}

/// 在几个解里按序号取一个的对象：交点（两条曲线的第几个交点）、切线（过一点的第几条切线）。
/// 连续变化时它们一起按位置重新配对
extension Definition {
    /// 同一组（同两条曲线 / 同一曲线和点）共用的键，以及现在的序号
    public var branchGroup: (key: String, branch: Int)? {
        switch self {
        case .intersection(let a, let b, let k): return ("i|\(a.uuidString)|\(b.uuidString)", k)
        case .tangent(let c, let p, let k): return ("t|\(c.uuidString)|\(p.uuidString)", k)
        default: return nil
        }
    }

    public func withBranch(_ k: Int) -> Definition {
        switch self {
        case .intersection(let a, let b, _): return .intersection(a: a, b: b, branch: k)
        case .tangent(let c, let p, _): return .tangent(curve: c, point: p, branch: k)
        default: return self
        }
    }
}

extension Geometry {
    /// 配对时用的位置：交点就是点本身，切线用切点
    public var branchPosition: Vec2? {
        switch self {
        case .point(let p): return p
        case .line(let l): return l.p
        default: return nil
        }
    }
}

/// 连续变化（拖动、滑块、动画、轨迹采样）时，一帧一帧传下去的记忆
public struct Continuity: Equatable, Sendable {
    /// 作出来的交点上一次有定义时的位置
    public var points: [UUID: Vec2] = [:]
    /// 没作出来的交点上一次的位置，按“哪两条曲线”分组。
    /// 只作了其中一个交点时，别的交点也要记着：自己的交点消失时，才不会被配到别的交点上
    public var others: [String: [Vec2]] = [:]
    /// 两条曲线有已知公共点（直线过圆上的点 G）时：作出来的交点都不是那个已知点。
    /// 这样配对时就不考虑它，直线转到和圆相切再转过去，“另一个交点”不会和 G 认反
    public var avoidsKnown: [String: Bool] = [:]
    public init(points: [UUID: Vec2] = [:]) { self.points = points }
}

/// 求解过程中的状态：已算出的几何、变量、三维坐标
struct SolverContext {
    var geometry: [UUID: Geometry] = [:]
    var space: [UUID: SpacePoint] = [:]
    var variables: [String: Double]
    let objects: [UUID: GeoObject]
    /// 按对象名反查 ID（供表达式里引用前面已算出的数列 a(5) / S_a(5) 等）
    let byName: [String: UUID]
    /// 默认数列 ID（画板里叫 a 的数列或第一个数列，供 S(k) 简写使用）
    let defaultSequenceID: UUID?
    /// 连续模式：上一帧的记忆（nil 为普通求解，按定义里的序号）
    var follow: Continuity?
    /// 这一帧记下的 Continuity.avoidsKnown；已知公共点的缓存（轨迹要反复求解时先算好）
    var avoidsKnown: [String: Bool] = [:]
    var knownCache: [String: [UUID]] = [:]
    /// 连续模式下，这一帧没作出来的交点（下一帧的 Continuity.others）
    var others: [String: [Vec2]] = [:]
    /// 这一帧处在退化状态的组（交点、切线合并或消失中）：记忆不更新，仍用合并前的位置
    var frozen: Set<String> = []
    /// 连续模式下为交点选定的序号；−1 表示这一帧没有可配的交点
    var chosen: [UUID: Int] = [:]
    /// 同一条函数图像的零点 / 极值点只算一次（几个点共用）
    var features: [String: [Vec2]] = [:]
    /// 这一帧没有可配交点的点：写回定义时用的序号（不和别的点重复，免得按序号重算时两个点叠在一起）
    var parked: [UUID: Int] = [:]

    init(sketch: Sketch, variables: [String: Double]) {
        self.variables = variables
        objects = Dictionary(sketch.objects.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        byName = Dictionary(sketch.objects.map { ($0.name, $0.id) }, uniquingKeysWith: { a, _ in a })
        defaultSequenceID = sketch.objects.first { $0.kind == .sequence && $0.name == "a" }?.id
            ?? sketch.objects.first { $0.kind == .sequence }?.id
        geometry.reserveCapacity(sketch.objects.count)
    }

    func evalContext() -> EvalContext {
        let geom = geometry, names = byName, defSeq = defaultSequenceID, sp = space
        return EvalContext(
            variables: Solver.includingAngles(objects.values, geometry: geom, variables: variables),
            object: { name in
                if name == EvalContext.defaultSequenceKey { return defSeq.flatMap { geom[$0] } }
                return names[name].flatMap { geom[$0] }
            },
            space: { name in names[name].flatMap { sp[$0] } }
        )
    }

    /// 滑块，加上这些式子用到的坐标、长度和角。没用到的不带，拖别的点时曲线就不用重画
    func variables(for sources: [String]) -> [String: Double] {
        var v = variables, needs = false
        for s in sources {
            let r = ObjectRefs.of(s)
            if !r.measures.isEmpty { needs = true }
            for n in r.variables where v[n] == nil {
                if case .angle(let a)? = byName[n].flatMap({ geometry[$0] }) { v[n] = abs(a.sweep) * 180 / .pi }
                else if ObjectRefs.subscripted(n) != nil { needs = true }
            }
        }
        guard needs else { return v }
        var ctx = evalContext()
        ctx.variables = v
        return ctx.variables(for: sources)
    }

    func g(_ id: UUID) -> Geometry { geometry[id] ?? .undefined }
    func pt(_ id: UUID) -> Vec2? { g(id).asPoint }

    func number(_ src: String) -> Double? {
        guard let e = try? DynamicText.cachedParse(src), let v = try? e.evaluate(evalContext()),
              v.isFinite else { return nil }
        return v
    }

    func solidSpec(_ id: UUID) -> SolidSpec? {
        if case .solid(let s)? = objects[id]?.definition { return s }
        return nil
    }

    /// 同一个立体中的三维坐标
    func sameSolid(_ ids: [UUID]) -> (UUID, [Vec3])? {
        let sps = ids.compactMap { space[$0] }
        guard sps.count == ids.count, let first = sps.first, sps.allSatisfy({ $0.solid == first.solid }) else { return nil }
        return (first.solid, sps.map(\.p))
    }

    mutating func evaluate(_ obj: GeoObject, _ def: Definition) {
        var def = def
        if follow != nil, let group = def.branchGroup {
            if chosen[obj.id] == nil { pairBranches(group.key, def) }
            if let k = chosen[obj.id] { def = def.withBranch(k) }
        }
        if case .functionPoint(let c, let kind, _) = def, case .function(let f) = g(c), features["\(c)\(kind)"] == nil {
            features["\(c)\(kind)"] = FunctionFeatures.points(f, kind)
        }
        let geo = compute(def, objectName: obj.name)
        geometry[obj.id] = geo
        if geo.isDefined, let sp = spaceOf(def) { space[obj.id] = sp } else { space[obj.id] = nil }
    }

    /// 这一帧之后的记忆：作出来的交点有定义的记新位置（没定义的保留旧的），没作出来的交点换成这一帧的
    func remembered(_ old: Continuity) -> Continuity {
        var m = old
        for (id, o) in objects {
            guard let key = o.definition.branchGroup?.key, !frozen.contains(key) else { continue }
            if let p = geometry[id]?.branchPosition { m.points[id] = p }
        }
        m.others = others
        for key in frozen { m.others[key] = old.others[key] }
        m.avoidsKnown = old.avoidsKnown.merging(avoidsKnown) { _, new in new }
        return m
    }

    /// 这一组的所有解（交点 / 切点），按原来的序号排
    func branchCandidates(_ def: Definition) -> [Vec2?] {
        switch def {
        case .intersection(let a, let b, _):
            return GeoMath.intersections(g(a), g(b))
        case .tangent(let c, let p, _):
            guard let P = pt(p) else { return [] }
            return GeoMath.tangents(of: g(c), through: P, knownParameter: GeoMath.knownParameter(of: objects[p]?.definition, on: c)).map { $0.line.p }
        default:
            return []
        }
    }

    /// 同一组（同两条曲线的交点、过同一点的切线）一起重新配对：先让尽量多的有定义，再让移动距离的平方和最小。
    /// 没作出来的解（上一帧记下的位置）也参加配对，只是不对应任何对象
    mutating func pairBranches(_ key: String, _ sample: Definition) {
        func branch(_ o: GeoObject) -> Int { o.definition.branchGroup?.branch ?? 0 }
        let members = objects.values.filter { $0.definition.branchGroup?.key == key }.sorted { $0.id.uuidString < $1.id.uuidString }
        let cands = branchCandidates(sample)
        var defined = cands.indices.filter { cands[$0] != nil }
        // 已知公共点占着的解
        var known: [Int] = []
        for id in knownPoints(key, sample) {
            guard let p = pt(id), let k = defined.filter({ !known.contains($0) }).min(by: { cands[$0]!.distance(to: p) < cands[$1]!.distance(to: p) }),
                  cands[k]!.distance(to: p) < 1e-6 * max(1, p.length) else { continue }
            known.append(k)
        }
        if !known.isEmpty, follow?.avoidsKnown[key] == true {
            let rest = defined.filter { !known.contains($0) }
            // 正好相切：两个交点并在已知点上，这一帧就停在那里
            if rest.isEmpty, members.count == 1 {
                chosen[members[0].id] = known[0]
                others[key] = []
                return
            }
            defined = rest
        }
        let tracked = members.filter { follow?.points[$0.id] != nil }
        let ghosts = follow?.others[key] ?? []
        let prev = tracked.map { follow!.points[$0.id]! } + ghosts   // 前面是作出来的点，后面是没作出来的

        var best: (missing: Int, cost: Double, pick: [Int?]) = (Int.max, .infinity, [])
        if prev.count <= 7 {
            var pick = [Int?](repeating: nil, count: prev.count), used = Set<Int>()
            func go(_ i: Int, _ missing: Int, _ cost: Double) {
                if missing > best.missing || (missing == best.missing && cost >= best.cost) { return }
                if i == prev.count { best = (missing, cost, pick); return }
                for k in defined where !used.contains(k) {
                    let d = cands[k]!.distance(to: prev[i])
                    used.insert(k); pick[i] = k
                    go(i + 1, missing, cost + d * d)
                    used.remove(k)
                }
                pick[i] = nil
                go(i + 1, missing + 1, cost)
            }
            go(0, 0, 0)
        } else {   // 点太多时贪心
            var used = Set<Int>()
            best.pick = prev.map { p in
                let k = defined.filter { !used.contains($0) }.min { cands[$0]!.distance(to: p) < cands[$1]!.distance(to: p) }
                if let k { used.insert(k) }
                return k
            }
        }
        var used = Set<Int>()
        var missing: [GeoObject] = []
        for (i, o) in tracked.enumerated() {
            if let k = best.pick[i] { chosen[o.id] = k; used.insert(k) } else { chosen[o.id] = -1; missing.append(o) }   // 暂时没有交点
        }
        // 新加的点（没有上一次的位置）：保留原来的序号，和别的点重了就换一个空着的
        for o in members where chosen[o.id] == nil {
            var k = branch(o)
            if used.contains(k) { k = defined.first { !used.contains($0) } ?? -1 }
            chosen[o.id] = k
            if k >= 0 { used.insert(k) }
        }
        for o in missing {
            var k = branch(o)
            if used.contains(k) { k = (0..<max(8, cands.count)).first { !used.contains($0) && ($0 >= cands.count || cands[$0] == nil) } ?? k }
            parked[o.id] = k
            used.insert(k)
        }
        // 退化（几个解合并成一个、或者正在消失，比如点正好在圆上时只有一条切线）：这一帧的位置不可信，
        // 不更新记忆，等它们重新分开时仍按分开前的位置配对（GeoGebra 的 computeContinuous 也这样处理）
        if !missing.isEmpty, defined.count < tracked.count { frozen.insert(key) }
        if !known.isEmpty, follow?.avoidsKnown[key] == nil { avoidsKnown[key] = !members.contains { known.contains(chosen[$0.id] ?? -1) } }
        // 下一帧要记的“没作出来的交点”：这一帧没被作出来的点占用的交点
        // 已知点不记：它不参加配对
        let avoids = follow?.avoidsKnown[key] ?? avoidsKnown[key] ?? false
        others[key] = defined.filter { k in !members.contains { chosen[$0.id] == k } && !(avoids && known.contains(k)) }.map { cands[$0]! }
    }

    /// 这一组交点里已知的公共点
    private func knownPoints(_ key: String, _ def: Definition) -> [UUID] {
        if let ids = knownCache[key] { return ids }
        guard case .intersection(let a, let b, _) = def else { return [] }
        return Solver.commonPoints(a, b, in: objects)
    }

    func spaceOf(_ def: Definition) -> SpacePoint? {
        switch def {
        case .solidVertex(let sid, let i):
            guard let spec = solidSpec(sid) else { return nil }
            let v = SolidBuilder.vertices3D(spec)
            return i >= 0 && i < v.count ? SpacePoint(solid: sid, p: v[i]) : nil
        case .solidEdgePoint(let sid, let i, let j, let t):
            guard let spec = solidSpec(sid) else { return nil }
            let v = SolidBuilder.vertices3D(spec)
            guard i >= 0, j >= 0, i < v.count, j < v.count else { return nil }
            return SpacePoint(solid: sid, p: Vec3.lerp(v[i], v[j], min(1, max(0, t))))
        case .solidSurfacePoint(let sid, let a, let t):
            guard let spec = solidSpec(sid), SolidBuilder.isRevolution(spec) else { return nil }
            return SpacePoint(solid: sid, p: SolidBuilder.surfacePoint(spec, angle: a, t: t))
        case .midpoint(let a, let b):
            guard let (s, ps) = sameSolid([a, b]) else { return nil }
            return SpacePoint(solid: s, p: Vec3.lerp(ps[0], ps[1], 0.5))
        case .divisionPoint(let a, let b, let n, let i):
            guard n > 0, let (s, ps) = sameSolid([a, b]) else { return nil }
            return SpacePoint(solid: s, p: Vec3.lerp(ps[0], ps[1], Double(i) / Double(n)))
        case .footPoint(let p, let a, let b):
            guard let (s, ps) = sameSolid([p, a, b]), let t = GeoMath.footParameter(ps[0], ps[1], ps[2]) else { return nil }
            return SpacePoint(solid: s, p: Vec3.lerp(ps[1], ps[2], t))
        case .triangleCenter(let a, let b, let c, let kind):
            guard let (s, ps) = sameSolid([a, b, c]), let w = GeoMath.centerWeights(ps[0], ps[1], ps[2], kind) else { return nil }
            return SpacePoint(solid: s, p: ps[0] * w.0 + ps[1] * w.1 + ps[2] * w.2)
        case .transformed(let src, .translate(let a, let b), .point):
            guard let (s, ps) = sameSolid([src, a, b]) else { return nil }
            return SpacePoint(solid: s, p: ps[0] + ps[2] - ps[1])
        case .pointOnLine(let l, let t):
            // 投影是线性的：直线上按比例取点，对应空间中同比例的点
            if case .parallel(let base, let q)? = objects[l]?.definition, case .lineThrough(let a, let b, _)? = objects[base]?.definition,
               let (s, ps) = sameSolid([a, b, q]), let pa = pt(a), let pb = pt(b), pa.distance(to: pb) > geoEpsilon {
                return SpacePoint(solid: s, p: ps[2] + (ps[1] - ps[0]) * (t / pa.distance(to: pb)))   // 平行线的方向向量取了单位长
            }
            guard case .lineThrough(let a, let b, _)? = objects[l]?.definition,
                  let (s, ps) = sameSolid([a, b]), let lg = g(l).asLine else { return nil }
            return SpacePoint(solid: s, p: Vec3.lerp(ps[0], ps[1], lg.clamp(t)))
        default:
            return nil
        }
    }

    /// 表达式里的变量改名（极坐标方程的 θ → t）
    static func renaming(_ e: Expr, _ from: Set<String>, to: String) -> Expr {
        switch e {
        case .integral(let v, let a, let b, let body):
            // 极角改名为 t 时，避免把它误绑定到同名积分变量。
            var local = v, f = body
            if v == to && !body.variableNames.isDisjoint(with: from) {
                while local == to || body.variableNames.contains(local) { local += "'" }
                f = renaming(body, [v], to: local)
            }
            return .integral(variable: local, lower: renaming(a, from, to: to), upper: renaming(b, from, to: to),
                             body: renaming(f, from.subtracting([v]), to: to))
        case .number: return e
        case .variable(let n): return from.contains(n) ? .variable(to) : e
        case .negate(let a): return .negate(renaming(a, from, to: to))
        case .binary(let op, let a, let b): return .binary(op, renaming(a, from, to: to), renaming(b, from, to: to))
        case .call(let f, let args):
            let nf = (!ExprParser.isBuiltinFunction(f) && from.contains(f)) ? to : f
            return .call(nf, args.map { renaming($0, from, to: to) })
        }
    }

    /// C 关于 A、B 的调和共轭点 D：A = 0、B = 1 时 C = c，D = c / (2c − 1)。C 是中点时 D 在无穷远
    static func harmonicConjugate(_ a: Vec2, _ b: Vec2, _ c: Vec2) -> Vec2? {
        let d = b - a, l2 = d.lengthSquared
        guard l2 > geoEpsilon * geoEpsilon else { return nil }
        let t = (c - a).dot(d) / l2, den = 2 * t - 1
        guard abs(den) > 1e-9, abs(t / den) < 1e6 else { return nil }
        return a + d * (t / den)
    }

    /// 第四调和线：c 的方向写成 αu + βv（u、v 为 a、b 的方向），d 的方向是 αu − βv，过 a、b 的交点。
    /// a、b 平行时 d 也平行，按到 a 的距离取调和共轭
    static func harmonicLine(_ a: LineGeom, _ b: LineGeom, _ c: LineGeom) -> LineGeom? {
        let u = a.direction.normalized, v = b.direction.normalized, w = c.direction.normalized
        guard u.length > 0.5, v.length > 0.5, w.length > 0.5 else { return nil }
        let den = u.cross(v)
        if abs(den) < 1e-9 {
            // 平行线：沿法线方向的位置 0、1、t → t/(2t − 1)
            let n = Vec2(-u.y, u.x)
            let sb = (b.p - a.p).dot(n), sc = (c.p - a.p).dot(n)
            guard abs(w.cross(u)) < 1e-9, abs(sb) > geoEpsilon else { return nil }
            let t = sc / sb, k = 2 * t - 1
            guard abs(k) > 1e-9 else { return nil }
            let p = a.p + n * (sb * t / k)
            return LineGeom(p: p, q: p + u, kind: .line)
        }
        // a、b 的交点
        let s = (b.p - a.p).cross(v) / den
        let o = a.p + u * s
        let alpha = w.cross(v) / den, beta = u.cross(w) / den
        let d = u * alpha - v * beta
        guard d.length > 1e-9 else { return nil }
        return LineGeom(p: o, q: o + d.normalized, kind: .line)
    }

    func similarity(_ t: TransformSpec) -> Similarity? {
        switch t {
        case .translate(let a, let b):
            guard let pa = pt(a), let pb = pt(b) else { return nil }
            return .translation(pb - pa)
        case .rotate(let c, let s):
            guard let pc = pt(c), let deg = number(s) else { return nil }
            return .rotation(about: pc, radians: deg * .pi / 180)
        case .reflectLine(let l):
            guard let lg = g(l).asLine, lg.direction.length > geoEpsilon else { return nil }
            return .reflection(across: lg)
        case .reflectPoint(let c):
            guard let pc = pt(c) else { return nil }
            return .homothety(center: pc, factor: -1)
        case .dilate(let c, let s):
            guard let pc = pt(c), let k = number(s), k != 0 else { return nil }
            return .homothety(center: pc, factor: k)
        case .rotateByAngle(let o, let a, let v, let c, let cw):
            guard let po = pt(o), let pa = pt(a), let pv = pt(v), let pc = pt(c) else { return nil }
            let u = pa - pv, w = pc - pv
            guard u.length > geoEpsilon, w.length > geoEpsilon else { return nil }
            let ang = atan2(abs(u.cross(w)), u.dot(w))
            return .rotation(about: po, radians: cw ? -ang : ang)
        case .matrix(let m):
            let v = m.entries.compactMap(number)
            guard v.count == 6 else { return nil }
            return Similarity(m00: v[0], m01: v[1], m10: v[2], m11: v[3], t: Vec2(v[4], v[5]))
        case .invert: return nil
        }
    }

    func compute(_ def: Definition, objectName: String = "a") -> Geometry {
        switch def {
        case .freePoint(let x, let y):
            return .point(Vec2(x, y))

        case .text(let x, let y):
            return .text(Vec2(x, y))

        case .axes:
            return .axes
        case .image(let s):
            return .image(lo: s.lo, hi: s.hi)
        case .grid(let s):
            return .grid(lo: s.lo, hi: s.hi)
        case .ink(let s):
            return s.points.isEmpty ? .undefined : .ink(s.points)
        case .button(let s):
            return .button(ButtonGeom(position: Vec2(s.x, s.y)))

        case .pointOnLine(let lid, let t):
            guard let l = g(lid).asLine else { return .undefined }
            return .point(l.point(at: l.clamp(t)))

        case .pointOnCircle(let cid, let angle):
            guard let (c, r) = g(cid).asCircle else { return .undefined }
            return .point(c + Vec2(cos(angle), sin(angle)) * r)

        case .midpoint(let a, let b):
            guard let pa = pt(a), let pb = pt(b) else { return .undefined }
            return .point((pa + pb) / 2)

        case .intersection(let a, let b, let branch):
            let cands = GeoMath.intersections(g(a), g(b))
            guard branch >= 0, branch < cands.count, let p = cands[branch] else { return .undefined }
            return .point(p)

        case .lineThrough(let a, let b, let kind):
            guard let pa = pt(a), let pb = pt(b), pa.distance(to: pb) > geoEpsilon else { return .undefined }
            return .line(LineGeom(p: pa, q: pb, kind: kind))

        case .perpendicular(let lid, let pid):
            guard let l = g(lid).asLine, let p = pt(pid) else { return .undefined }
            let d = l.direction.normalized.perp
            return d == .zero ? .undefined : .line(LineGeom(p: p, q: p + d, kind: .line))

        case .parallel(let lid, let pid):
            guard let l = g(lid).asLine, let p = pt(pid) else { return .undefined }
            let d = l.direction.normalized
            return d == .zero ? .undefined : .line(LineGeom(p: p, q: p + d, kind: .line))

        case .perpendicularBisector(let a, let b):
            guard let pa = pt(a), let pb = pt(b), pa.distance(to: pb) > geoEpsilon else { return .undefined }
            let m = (pa + pb) / 2
            return .line(LineGeom(p: m, q: m + (pb - pa).normalized.perp, kind: .line))

        case .angleBisector(let a, let v, let c):
            guard let pa = pt(a), let pv = pt(v), let pc = pt(c) else { return .undefined }
            let u1 = (pa - pv).normalized, u2 = (pc - pv).normalized
            guard u1 != .zero, u2 != .zero else { return .undefined }
            var d = u1 + u2
            // 平角：平分线垂直于两边
            if d.length < 1e-12 { d = u1.perp }
            return .line(LineGeom(p: pv, q: pv + d.normalized, kind: .ray))

        case .circle(let c, let through):
            guard let pc = pt(c), let pt2 = pt(through) else { return .undefined }
            return .circle(center: pc, radius: pc.distance(to: pt2))

        case .circleRadius(let c, let s):
            guard let pc = pt(c), let r = number(s), r > 0 else { return .undefined }
            return .circle(center: pc, radius: r)

        case .triangleCenter(let a, let b, let c, let kind):
            guard let pa = pt(a), let pb = pt(b), let pc = pt(c) else { return .undefined }
            if let (_, ps) = sameSolid([a, b, c]), let w = GeoMath.centerWeights(ps[0], ps[1], ps[2], kind) {
                return .point(pa * w.0 + pb * w.1 + pc * w.2)        // 立体上的三角形：按空间里的真实形状算
            }
            guard let p = GeoMath.triangleCenter(pa, pb, pc, kind) else { return .undefined }
            return .point(p)

        case .incircle(let a, let b, let c):
            guard let pa = pt(a), let pb = pt(b), let pc = pt(c), let (i, r) = GeoMath.incircle(pa, pb, pc) else { return .undefined }
            return .circle(center: i, radius: r)

        case .compassCircle(let o, let a, let b):
            guard let po = pt(o), let pa = pt(a), let pb = pt(b), pa.distance(to: pb) > geoEpsilon else { return .undefined }
            return .circle(center: po, radius: pa.distance(to: pb))

        case .functionPoint(let c, let kind, let i):
            guard case .function(let f) = g(c), i >= 0 else { return .undefined }
            let pts = features["\(c)\(kind)"] ?? FunctionFeatures.points(f, kind)
            return i < pts.count ? .point(pts[i]) : .undefined

        case .region(let u, let l, let sa, let sb):
            guard let up = FunctionFeatures.evaluator(g(u)), let a = number(sa), let b = number(sb) else { return .undefined }
            var low: ((Double) -> Double?)?
            if let l {
                guard let e = FunctionFeatures.evaluator(g(l)) else { return .undefined }
                low = e
            }
            let pts = FunctionFeatures.regionPolygon(upper: up, lower: low, a: a, b: b)
            return pts.count >= 3 ? .polygon(pts) : .undefined

        case .footPoint(let p, let a, let b):
            guard let pp = pt(p), let pa = pt(a), let pb = pt(b) else { return .undefined }
            if let (_, ps) = sameSolid([p, a, b]) {
                guard let t = GeoMath.footParameter(ps[0], ps[1], ps[2]) else { return .undefined }
                return .point(Vec2.lerp(pa, pb, t))
            }
            guard pa.distance(to: pb) > geoEpsilon else { return .undefined }
            return .point(Vec2.lerp(pa, pb, (pp - pa).dot(pb - pa) / (pb - pa).lengthSquared))

        case .divisionPoint(let a, let b, let n, let i):
            guard let p = pt(a), let q = pt(b), n > 0 else { return .undefined }
            return .point(Vec2.lerp(p, q, Double(i) / Double(n)))

        case .curveDivision(let c, let n, let i, let from):
            guard n > 0 else { return .undefined }
            let k = Double(i) / Double(n)
            switch g(c) {
            case .line(let l) where l.kind.isFinite: return .point(l.point(at: k))
            case .arc(let a): return .point(a.point(at: a.start + a.sweep * k))
            case .circle(let o, let r):
                let d = from.flatMap(pt).map { $0 - o } ?? Vec2(1, 0)
                let t = atan2(d.y, d.x) + 2 * .pi * k
                return .point(o + Vec2(cos(t), sin(t)) * r)
            default: return .undefined
            }

        case .fillArea(let op, let shapes):
            let loops = shapes.compactMap { FillGeom.loop(g($0)) }
            guard loops.count == shapes.count, loops.count >= 2 else { return .undefined }
            return .fill(FillGeom(op: op, loops: loops))

        case .fillRegion(let curves, let seeds, let sides):
            return RegionArrangement.fill(curves: curves.map { ($0, g($0)) }, seeds: seeds, sides: sides).map { .fill($0) } ?? .undefined

        case .regularVertex(let a, let b, let n, let k):
            guard let pa = pt(a), let pb = pt(b), n >= 3, k >= 0, k < n, pa.distance(to: pb) > geoEpsilon else { return .undefined }
            // 从 A 出发沿边走 k 步，每走一步方向逆时针转外角 2π/n
            var p = pa, d = pb - pa
            let c = cos(2 * .pi / Double(n)), s = sin(2 * .pi / Double(n))
            for _ in 0..<k {
                p = p + d
                d = Vec2(d.x * c - d.y * s, d.x * s + d.y * c)
            }
            return .point(p)

        case .circle3(let a, let b, let c):
            guard let pa = pt(a), let pb = pt(b), let pc = pt(c),
                  let (center, r) = GeoMath.circumcircle(pa, pb, pc) else { return .undefined }
            return .circle(center: center, radius: r)

        case .function(let src, let xMin, let xMax):
            let vars = variables(for: [src])
            guard let e = try? DynamicText.cachedParse(src), e.resolves("x", vars) else { return .undefined }
            return .function(FunctionGeom(form: .graph(e.bindingMeasures(vars)), tMin: xMin, tMax: xMax, variables: vars))

        case .piecewise(let spec):
            let vars = variables(for: def.expressions)
            guard let pw = try? PiecewiseGeom(spec: spec, variables: vars), pw.pieces.allSatisfy({ $0.expr.resolves("x", vars) }) else { return .undefined }
            let dom = pw.totalDomain()
            return .function(FunctionGeom(form: .piecewise(pw), tMin: dom.min, tMax: dom.max, variables: vars))

        case .implicit(let equation, let polar):
            guard let f = try? ImplicitGeom(validating: equation, polar: polar, variables: variables(for: [equation])) else { return .undefined }
            return .implicit(f)

        case .polarCurve(let src, let tMin, let tMax):
            // r = f(θ)：x = f(θ)cos θ，y = f(θ)sin θ，按参数曲线算（参数名换成 t）
            let vars = variables(for: [src])
            guard let e = try? DynamicText.cachedParse(src), tMax > tMin else { return .undefined }
            let f = Self.renaming(e.bindingMeasures(vars), ["theta", "θ"], to: "t"), t = Expr.variable("t")
            guard f.resolves("t", vars) else { return .undefined }
            return .function(FunctionGeom(form: .parametric(.binary("*", f, .call("cos", [t])), .binary("*", f, .call("sin", [t]))),
                                          tMin: tMin, tMax: tMax, variables: vars))

        case .computedPoint(let xs, let ys):
            guard let x = number(xs), let y = number(ys) else { return .undefined }
            return .point(Vec2(x, y))

        case .polarPoint(let o, let rs, let angle):
            let base: Vec2
            if let o { guard let p = pt(o) else { return .undefined }; base = p } else { base = .zero }
            guard let r = number(rs), let deg = number(angle) else { return .undefined }
            let a = deg * .pi / 180
            return .point(base + Vec2(cos(a), sin(a)) * r)

        case .curvePiece(let cid, let from, let to, let h0, let h1):
            var f: FunctionGeom
            switch g(cid) {
            case .function(let x): f = x
            case .conic(let k):
                // 双曲线：看端点的参数在哪一支（cos t ≥ 0 为右支）
                let hint = from != nil ? h0 : (to != nil ? h1 : h0)
                f = .conic(k, branch: k.kind == .hyperbola && cos(hint) < 0 ? 1 : 0)
            default: return .undefined
            }
            let period = f.closedPeriod()
            // 端点在曲线上的参数：几处都经过时取离作图时最近的一处
            func param(_ id: UUID?, _ hint: Double) -> Double?? {
                guard let id else { return .some(nil) }
                guard let p = pt(id) else { return nil }
                let ts = f.parameters(of: p)
                guard !ts.isEmpty else { return nil }
                return ts.min { abs($0 - hint) < abs($1 - hint) }
            }
            guard let lo0 = param(from, h0), let hi0 = param(to, h1) else { return .undefined }
            var lo = lo0 ?? f.tMin, hi = hi0 ?? f.tMax
            if let per = period, let base = f.tMin {
                // 封闭曲线：只用一圈，从 from 逆着参数走到 to，跨过起点时往后接一圈
                lo = lo ?? base; hi = hi ?? base + per
                if let l = lo, let h = hi, h <= l { hi = h + per }
            } else if let l = lo, let h = hi, h < l {
                (lo, hi) = (h, l)
            }
            if let l = lo, let h = hi, h - l < 1e-12 { return .undefined }
            f.tMin = lo; f.tMax = hi
            return .function(f)

        case .harmonicPoint(let a, let b, let c):
            guard let pa = pt(a), let pb = pt(b), let pc = pt(c) else { return .undefined }
            return Self.harmonicConjugate(pa, pb, pc).map { .point($0) } ?? .undefined

        case .harmonicLine(let a, let b, let c):
            guard let la = g(a).asLine, let lb = g(b).asLine, let lc = g(c).asLine else { return .undefined }
            return Self.harmonicLine(la, lb, lc).map { .line($0) } ?? .undefined

        case .parametric(let sx, let sy, let tMin, let tMax):
            guard let ex = try? DynamicText.cachedParse(sx), let ey = try? DynamicText.cachedParse(sy),
                  tMax > tMin else { return .undefined }
            let vars = variables(for: [sx, sy])
            guard ex.resolves("t", vars), ey.resolves("t", vars) else { return .undefined }
            return .function(FunctionGeom(form: .parametric(ex.bindingMeasures(vars), ey.bindingMeasures(vars)), tMin: tMin, tMax: tMax, variables: vars))

        case .pointOnCurve(let cid, let t):
            switch g(cid) {
            case .function(let f):
                return f.point(at: f.clamp(t)).map { .point($0) } ?? .undefined
            case .conic(let k):
                return k.point(at: t).map { .point($0) } ?? .undefined
            case .arc(let a):
                return .point(a.point(at: a.clamp(angle: t)))
            default:
                return .undefined
            }

        case .angleMark(let a, let v, let c, let radius):
            guard let pa = pt(a), let pv = pt(v), let pc = pt(c) else { return .undefined }
            let u = pa - pv, w = pc - pv
            guard u.length > geoEpsilon, w.length > geoEpsilon else { return .undefined }
            // [改动] 和 directedAngle 同口径：从第一条边逆时针转到第二条边，0–2π
            // 三个点的顺序决定标记画哪个角（对调第一、第三个点 = 另一个角）
            var sweep = atan2(u.cross(w), u.dot(w))
            if sweep < 0 { sweep += 2 * .pi }
            var isRight = abs(sweep - .pi / 2) < 1e-4
            // 立体图形中的角：按空间角度判断直角
            if let (_, ps) = sameSolid([a, v, c]) {
                let u3 = ps[0] - ps[1], w3 = ps[2] - ps[1]
                let cosA = u3.dot(w3) / max(u3.length * w3.length, 1e-300)
                isRight = abs(cosA) < 1e-6
            }
            return .angle(AngleGeom(vertex: pv, start: atan2(u.y, u.x), sweep: sweep, radius: radius, isRight: isRight))

        case .solid(let spec):
            return .solid(SolidBuilder.build(spec))

        case .axisLine(let a, let axis):
            guard g(a) == .axes else { return .undefined }
            return .line(LineGeom(p: .zero, q: axis == 0 ? Vec2(1, 0) : Vec2(0, 1), kind: .line))

        case .solidVertex(let sid, let i):
            guard case .solid(let sg) = g(sid), i >= 0, i < sg.points.count else { return .undefined }
            return .point(sg.points[i])

        case .solidEdgePoint(let sid, let i, let j, let t):
            guard case .solid(let sg) = g(sid), i >= 0, j >= 0, i < sg.points.count, j < sg.points.count else { return .undefined }
            return .point(Vec2.lerp(sg.points[i], sg.points[j], min(1, max(0, t))))

        case .solidSurfacePoint(let sid, let a, let t):
            guard let spec = solidSpec(sid), SolidBuilder.isRevolution(spec) else { return .undefined }
            return .point(SolidBuilder.projector(spec)(SolidBuilder.surfacePoint(spec, angle: a, t: t)))

        case .tangent(let c, let p, let branch):
            guard let P = pt(p) else { return .undefined }
            let sols = GeoMath.tangents(of: g(c), through: P,
                                        knownParameter: GeoMath.knownParameter(of: objects[p]?.definition, on: c))
            guard branch >= 0, branch < sols.count else { return .undefined }
            return .line(sols[branch].line)

        case .tangentPoint(let t):
            guard let l = g(t).asLine else { return .undefined }
            return .point(l.p)

        case .polygon(let ids):
            var pts: [Vec2] = []
            for id in ids {
                guard let p = pt(id) else { return .undefined }
                pts.append(p)
            }
            return pts.count >= 3 ? .polygon(pts) : .undefined

        case .ellipse(let a, let b, let c):
            guard let f1 = pt(a), let f2 = pt(b), let p = pt(c), let k = ConicGeom.ellipse(f1: f1, f2: f2, through: p) else { return .undefined }
            return .conic(k)

        case .hyperbola(let a, let b, let c):
            guard let f1 = pt(a), let f2 = pt(b), let p = pt(c), let k = ConicGeom.hyperbola(f1: f1, f2: f2, through: p) else { return .undefined }
            return .conic(k)

        case .parabola(let f, let d):
            guard let pf = pt(f), let l = g(d).asLine, let k = ConicGeom.parabola(focus: pf, directrix: l) else { return .undefined }
            return .conic(k)

        case .conicEquation(let kind, let sa, let sb, let sh, let sk, let vertical):
            guard let a = number(sa), let h = number(sh), let k = number(sk) else { return .undefined }
            let center = Vec2(h, k)
            switch kind {
            case .ellipse, .hyperbola:
                guard let b = number(sb), a > 0, b > 0 else { return .undefined }
                var axis = vertical ? Vec2(0, 1) : Vec2(1, 0)
                var (A, B) = (a, b)
                // 椭圆：长轴始终取较大的半轴
                if kind == .ellipse && b > a { (A, B) = (b, a); axis = axis.perp }
                return .conic(ConicGeom(kind: kind, center: center, axis: axis, a: A, b: B))
            case .parabola:
                // y² = 2px（vertical 时 x² = 2py），焦距 p/2
                guard a != 0 else { return .undefined }
                let dir = (vertical ? Vec2(0, 1) : Vec2(1, 0)) * (a > 0 ? 1 : -1)
                return .conic(ConicGeom(kind: .parabola, center: center, axis: dir, a: abs(a) / 2, b: 0))
            }

        case .arc(let c, let s, let e, let sector):
            guard let pc = pt(c), let ps = pt(s), let pe = pt(e) else { return .undefined }
            let r = pc.distance(to: ps)
            guard r > geoEpsilon, pc.distance(to: pe) > geoEpsilon else { return .undefined }
            let st = atan2(ps.y - pc.y, ps.x - pc.x), en = atan2(pe.y - pc.y, pe.x - pc.x)
            var sweep = (en - st).truncatingRemainder(dividingBy: 2 * .pi)
            if sweep <= 1e-12 { sweep += 2 * .pi }
            return .arc(ArcGeom(center: pc, radius: r, start: st, sweep: sweep, sector: sector))

        case .transformed(let src, .invert(let c), _):
            guard let k = g(c).asCircle else { return .undefined }
            return g(src).inverted(by: Inversion(center: k.center, power: k.radius * k.radius))
        case .transformed(let src, let t, _):
            if case .matrix = t { return similarity(t).map { g(src).affineImage(by: $0) } ?? .undefined }
            guard let s = similarity(t) else { return .undefined }
            return g(src).transformed(by: s)

        case .slider(let value, let lo, let hi, let step, let x, let y):
            return .slider(SliderGeom(position: Vec2(x, y), value: min(max(value, min(lo, hi)), max(lo, hi)),
                                      min: lo, max: hi, step: step))

        case .locus, .iteration:
            return .undefined   // 在 Solver.solve 最后单独计算

        case .sequence(let spec):
            guard let seq = SequenceSolver.solve(spec, context: evalContext(), name: objectName) else { return .undefined }
            return .sequence(seq)

        case .section(let a, let b, let c):
            guard let (sid, ps) = sameSolid([a, b, c]), let spec = solidSpec(sid),
                  let sec = SolidBuilder.section(spec, plane: ps[0], ps[1], ps[2]) else { return .undefined }
            let project = SolidBuilder.projector(spec)
            let pts = sec.points.map(project)
            var sg = SolidGeometry()
            sg.fill = pts
            sg.segments = pts.indices.map { i in
                .init(a: pts[i], b: pts[(i + 1) % pts.count], visible: i < sec.visible.count ? sec.visible[i] : true)
            }
            return .solid(sg)
        }
    }
}
