import Foundation

/// 给已有的线段设长度、给已有的角设角度。
///
/// 只改写**一个端点**的定义，其他对象的定义一个都不动，所以原来的几何关系（中点、平行、垂足……）都保持。
/// 用的都是现有的构造：隐藏的辅助圆、旋转、射线、线上的点、交点，所以构造脚本、AI、MCP 都认识。
///
/// 挑哪个点：
/// - 只改**自由点**，或者**只能沿一条线 / 一个圆走的点**（改成和新条件的交点，仍在原来那条线上）；
/// - 中点、交点这类已经完全确定的点不改；
/// - 另外几个点不能依赖它（否则成环）；锁定的点不改；
/// - 自由点优先，其次是后一个端点。
public enum FixedValue {
    public enum Failure: LocalizedError, Equatable, CustomStringConvertible {
        /// 两个候选点都不能改
        case noMovablePoint(String)
        /// 改了以后找不到满足条件的位置（比如线上找不到这么长的点）
        case noPosition(String)

        public var description: String {
            switch self {
            case .noMovablePoint(let s), .noPosition(let s): return s
            }
        }
    }

    public struct Outcome: Equatable {
        /// 被改写的点
        public var moved: UUID
        /// 设角度时，按逆时针从 first 转到 second 就是这个角（给角标记用）
        public var angleFrom: UUID?
        public var angleTo: UUID?
    }

    // MARK: 挑点

    /// 点现在能走的“轨道”：自由点为 nil；只能沿线 / 圆走的点给出那条线或圆
    private enum Freedom { case free, on(UUID) }

    private static func freedom(_ s: Sketch, _ x: UUID, keeping keep: [UUID]) -> Freedom? {
        guard let o = s[x], !o.locked, !keep.contains(x), !s.ancestors(of: Set(keep)).contains(x) else { return nil }
        switch o.definition {
        case .freePoint: return .free
        case .pointOnLine(let l, _): return .on(l)
        case .pointOnCircle(let c, _): return .on(c)
        default: return nil
        }
    }

    /// 在候选（要改的点, 其余要保留的点）里挑一个：自由点优先，同等时取靠前的
    private static func choose(_ s: Sketch, _ options: [(x: UUID, keep: [UUID])]) -> (x: UUID, keep: [UUID], freedom: Freedom)? {
        let ok = options.compactMap { o in freedom(s, o.x, keeping: o.keep).map { (o.x, o.keep, $0) } }
        return ok.first { if case .free = $0.2 { return true }; return false } ?? ok.first
    }

    /// 设线段 AB 的长度时会改哪个点（给提示用）；nil 表示两个都不能改
    public static func pointForLength(_ s: Sketch, _ a: UUID, _ b: UUID) -> UUID? {
        choose(s, [(b, [a]), (a, [b])])?.x
    }

    /// 设 ∠AVC 的角度时会改哪个点
    public static func pointForAngle(_ s: Sketch, _ a: UUID, vertex v: UUID, _ c: UUID) -> UUID? {
        choose(s, [(c, [a, v]), (a, [c, v])])?.x
    }

    static func movable(_ s: Sketch, _ point: UUID, keeping: [UUID]) -> Bool {
        freedom(s, point, keeping: keeping) != nil
    }

    private static func name(_ s: Sketch, _ id: UUID) -> String { s[id]?.name ?? "" }

    // MARK: 设长度

    /// 线段 AB 的长度设为 value（表达式，可以引用滑块）。改写的点放到以另一个端点为圆心的辅助圆上
    @discardableResult
    public static func setLength(_ s: inout Sketch, _ a: UUID, _ b: UUID, value: String, moving: UUID? = nil) throws -> Outcome {
        guard let pick = choose(s, [(b, [a]), (a, [b])].filter { moving == nil || $0.0 == moving }) else {
            throw Failure.noMovablePoint("\(name(s, a))、\(name(s, b)) 都不能改：它们由别的对象确定（中点、交点等）、被锁定，或者改了会形成循环")
        }
        var t = s
        let o = pick.keep[0]
        let circle = helper(&t, .circleRadius(center: o, radius: value))
        try place(&t, pick.x, onto: circle, freedom: pick.freedom, original: s,
                  fail: "在\(trackName(s, pick.freedom)) 上找不到和 \(name(s, o)) 相距这么远的点")
        s = t
        return Outcome(moved: pick.x)
    }

    // MARK: 设角度

    /// ∠AVC 设为 value 度（0 < value < 180，可以引用滑块）。改写的点放到从 V 出发、和另一边成这个角的辅助射线上；
    /// 转的方向和现在一样（现在是逆时针就逆时针）
    @discardableResult
    public static func setAngle(_ s: inout Sketch, _ a: UUID, vertex v: UUID, _ c: UUID, value: String, moving: UUID? = nil, counterclockwise: Bool? = nil) throws -> Outcome {
        guard let pick = choose(s, [(c, [a, v]), (a, [c, v])].filter { moving == nil || $0.0 == moving }) else {
            throw Failure.noMovablePoint("\(name(s, a))、\(name(s, c)) 都不能改：它们由别的对象确定（中点、交点等）、被锁定，或者改了会形成循环")
        }
        let g = Solver.evaluate(s)
        let o = pick.keep[0]
        guard let pv = g[v]?.asPoint, let po = g[o]?.asPoint, let px = g[pick.x]?.asPoint,
              po.distance(to: pv) > geoEpsilon else {
            throw Failure.noPosition("这个角现在没有定义（有两个点重合）")
        }
        let ccw = counterclockwise ?? ((po - pv).cross(px - pv) >= 0)
        var t = s
        let rotated = helper(&t, .transformed(source: o, transform: .rotate(center: v, angle: ccw ? value : "-(\(value))"), kind: .point))
        let ray = helper(&t, .lineThrough(a: v, b: rotated, kind: .ray))
        try place(&t, pick.x, onto: ray, freedom: pick.freedom, original: s,
                  fail: "在\(trackName(s, pick.freedom)) 上找不到满足这个角度的点")
        s = t
        return Outcome(moved: pick.x, angleFrom: ccw ? o : pick.x, angleTo: ccw ? pick.x : o)
    }

    // MARK: 取消

    /// 这个点是不是被“设为定值”改写过（定义里用到了辅助圆 / 辅助射线）
    public static func isFixed(_ s: Sketch, _ x: UUID) -> Bool {
        guard let d = s[x]?.definition else { return false }
        return d.dependencies.contains { id in
            guard let h = s[id] else { return false }
            return SmartSnap.isHelper(h) && !h.name.hasPrefix(PolygonEdit.prefix)
        }
    }

    /// 取消定值：点回到原来的状态（原来在线上的仍在那条线上，否则变回自由点），位置不变；用不到的辅助对象删掉
    public static func unfix(_ s: inout Sketch, _ x: UUID) {
        guard isFixed(s, x), let d = s[x]?.definition else { return }
        let g = Solver.evaluate(s)
        guard let p = g[x]?.asPoint else { return }
        let track = d.dependencies.first { s[$0]?.name.hasPrefix(PolygonEdit.prefix) == true || !(s[$0].map(SmartSnap.isHelper) ?? true) }
        if let track, let new = pointOn(track, at: p, g) {
            s[x]?.definition = new
        } else {
            s[x]?.definition = .freePoint(x: p.x, y: p.y)
        }
        removeUnusedHelpers(&s)
    }

    // MARK: 内部

    private static func helper(_ s: inout Sketch, _ d: Definition) -> UUID {
        let used = Set(s.objects.map(\.name))
        var i = 1
        while used.contains("\(SmartSnap.helperPrefix)\(i)") { i += 1 }
        return s.add(d, name: "\(SmartSnap.helperPrefix)\(i)", label: LabelSpec(visible: false), hidden: true)
    }

    private static func trackName(_ s: Sketch, _ f: Freedom) -> String {
        if case .on(let t) = f { return " " + name(s, t) }
        return "平面"
    }

    /// 把点 x 放到辅助对象 h 上：自由点变成 h 上的点（取最近的位置）；原来在线 / 圆 t 上的点变成 h 和 t 的交点（取离现在最近的那个）
    private static func place(_ s: inout Sketch, _ x: UUID, onto h: UUID, freedom: Freedom, original: Sketch, fail: String) throws {
        let g = Solver.evaluate(s)
        guard let px = Solver.evaluate(original)[x]?.asPoint, let gh = g[h] else { throw Failure.noPosition(fail) }
        switch freedom {
        case .free:
            if let (c, _) = gh.asCircle {
                let d = px - c
                s[x]?.definition = .pointOnCircle(circle: h, angle: d.length > geoEpsilon ? atan2(d.y, d.x) : 0)
            } else if let l = gh.asLine {
                let t = l.parameter(of: px)
                s[x]?.definition = .pointOnLine(line: h, t: t > 1e-6 ? t : 1)
            } else {
                throw Failure.noPosition(fail)
            }
        case .on(let track):
            guard let gt = g[track] else { throw Failure.noPosition(fail) }
            let cands = GeoMath.intersections(gh, gt)
            let best = cands.indices.compactMap { i in cands[i].map { (i, $0.distance(to: px)) } }.min { $0.1 < $1.1 }
            guard let best else { throw Failure.noPosition(fail) }
            s[x]?.definition = .intersection(a: h, b: track, branch: best.0)
        }
        // 辅助对象是后加的，被改写的点可能排在它们前面：重新排成拓扑序（父对象在前）
        s.sortTopologically()
        guard Solver.evaluate(s)[x]?.asPoint != nil else { throw Failure.noPosition(fail) }
    }

    /// p 处、在线 / 圆 t 上的点
    static func pointOn(_ t: UUID, at p: Vec2, _ g: [UUID: Geometry]) -> Definition? {
        if let l = g[t]?.asLine { return .pointOnLine(line: t, t: l.clamp(l.parameter(of: p))) }
        if let (c, _) = g[t]?.asCircle { let d = p - c; return .pointOnCircle(circle: t, angle: atan2(d.y, d.x)) }
        return nil
    }

    /// 删掉没人用的辅助对象（射线用着旋转出来的点，所以要一轮轮删到没有为止）
    static func removeUnusedHelpers(_ s: inout Sketch, only candidates: Set<UUID>? = nil) {
        while true {
            let used = Set(s.objects.flatMap(\.definition.dependencies))
            let dead = Set(s.objects.filter { SmartSnap.isHelper($0) && !used.contains($0.id) && (candidates?.contains($0.id) ?? true) }.map(\.id))
            if dead.isEmpty { return }
            s.objects.removeAll { dead.contains($0.id) }
        }
    }
}
