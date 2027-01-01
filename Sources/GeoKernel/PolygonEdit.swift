import Foundation

/// 只记界面选项和构造归属。几何关系仍由普通的点、线、圆定义，旧文件不需要迁移。
public struct PolygonInfo: Codable, Equatable, Sendable {
    public enum Shape: String, Codable, Sendable, CaseIterable {
        case free, isosceles, equilateral, right, rightIsosceles
        case parallelogram, rectangle, rhombus, square, trapezoid, isoscelesTrapezoid, rightTrapezoid, regular

        public var title: String {
            switch self {
            case .free: return "恢复任意"
            case .isosceles: return "等腰三角形"
            case .equilateral: return "等边三角形"
            case .right: return "直角三角形"
            case .rightIsosceles: return "等腰直角三角形"
            case .parallelogram: return "平行四边形"
            case .rectangle: return "矩形"
            case .rhombus: return "菱形"
            case .square: return "正方形"
            case .trapezoid: return "梯形"
            case .isoscelesTrapezoid: return "等腰梯形"
            case .rightTrapezoid: return "直角梯形"
            case .regular: return "正多边形"
            }
        }
        public var needsCorner: Bool { self == .right || self == .rightIsosceles || self == .isosceles }
        public static func choices(_ n: Int) -> [Shape] {
            var list: [Shape] = []
            if n == 3 { list = [.isosceles, .equilateral, .right, .rightIsosceles] }
            if n == 4 { list = [.parallelogram, .rectangle, .rhombus, .square, .trapezoid, .isoscelesTrapezoid, .rightTrapezoid] }
            return list + [.regular, .free]
        }
        func outputs(_ n: Int) -> [Int] {
            switch self {
            case .free: return []
            case .parallelogram, .trapezoid, .isoscelesTrapezoid: return [3]
            default: return Array(2..<n)
            }
        }
    }
    public struct Lock: Codable, Equatable, Sendable {
        public var key: Int
        public var moved: Int
        public var expression: String
    }
    public var shape = Shape.free
    public var corner = 2
    public var showLengths = false
    public var showAngles = false
    public var marked: [Int] = []
    public var locks: [Lock] = []
    public init() {}
    public mutating func show(_ visible: Bool, angles: Bool) {
        if angles { showAngles = visible } else { showLengths = visible }
        marked.removeAll { ($0 < 0) == angles }
    }
    public func visible(_ key: Int) -> Bool { (key < 0 ? showAngles : showLengths) || marked.contains(key) }
}

/// 从同一份已求值的顶点计算属性栏、画布、命中和导出。第 i 条边用 i，第 i 个内角用 ~i。
public struct PolygonEdit {
    public typealias Shape = PolygonInfo.Shape
    public typealias Failure = FixedValue.Failure
    static let prefix = SmartSnap.helperPrefix + "形"
    public let id: UUID
    public let ids: [UUID]
    public let points: [Vec2]
    public let names: [String]
    public let info: PolygonInfo
    public var count: Int { ids.count }
    var area2: Double { points.indices.reduce(0) { $0 + points[$1].cross(points[next($1)]) } }
    var sign: Double { area2 < 0 ? -1 : 1 }
    func next(_ i: Int) -> Int { (i + 1) % count }
    func prev(_ i: Int) -> Int { (i + count - 1) % count }

    public init?(_ s: Sketch, _ id: UUID, _ geometry: [UUID: Geometry]? = nil) {
        guard case .polygon(let ids) = s[id]?.definition, ids.count >= 3 else { return nil }
        let g = geometry ?? Solver.evaluate(s)
        let p = ids.compactMap { g[$0]?.asPoint }
        guard p.count == ids.count, p.allSatisfy(\.isFinite) else { return nil }
        self.ids = ids
        self.id = id
        points = p
        names = ids.map { s[$0]?.name ?? "?" }
        info = s[id]?.polygonInfo ?? PolygonInfo()
    }

    public var title: String {
        let words = [3: "△", 4: "四边形 ", 5: "五边形 ", 6: "六边形 ", 7: "七边形 ", 8: "八边形 "]
        return (words[count] ?? "\(count) 边形 ") + names.joined()
    }
    public func ownsVertex(_ vertex: UUID) -> Bool {
        guard let index = ids.firstIndex(of: vertex) else { return false }
        return info.shape.outputs(count).contains(index) || info.locks.contains { $0.moved == index }
    }

    public func name(_ key: Int) -> String {
        key < 0 ? "∠" + names[~key] : names[key] + names[next(key)]
    }
    public func value(_ key: Int) -> Double {
        if key >= 0 { return points[key].distance(to: points[next(key)]) }
        let i = ~key, a = points[next(i)] - points[i], b = points[prev(i)] - points[i]
        let v = atan2(sign * a.cross(b), a.dot(b)) * 180 / .pi
        return v < 0 ? v + 360 : v
    }
    /// 公式写法的数值、名字（属性栏里用）
    public func tex(_ key: Int) -> String {
        let v = value(key)
        return (ExactValue.latex(v, rationalOnly: key < 0) ?? AxesLayoutFormat.format(v, decimals: 3)) + (key < 0 ? "^\\circ" : "")
    }
    /// 能输入的写法：2√5 写成 2*sqrt(5)，没有精确值的写小数
    public func expression(_ key: Int) -> String {
        let v = value(key), plain = AxesLayoutFormat.format(v, decimals: 10)
        guard let t = ExactValue.latex(v, rationalOnly: key < 0) else { return plain }
        // \frac{a}{b} → (a)/(b)，\sqrt{n} → sqrt(n)
        var s = t.replacingOccurrences(of: "\\frac", with: "").replacingOccurrences(of: "\\sqrt", with: "sqrt").replacingOccurrences(of: "\\pi", with: "pi")
            .replacingOccurrences(of: "}{", with: ")/(").replacingOccurrences(of: "{", with: "(").replacingOccurrences(of: "}", with: ")")
        if let r = s.range(of: "sqrt"), r.lowerBound > s.startIndex, s[s.index(before: r.lowerBound)].isNumber { s.insert("*", at: r.lowerBound) }
        guard let back = try? ExprParser.parse(s).evaluate(EvalContext()), abs(back - v) < 1e-9 * max(1, abs(v)) else { return plain }
        return s
    }
    public func texName(_ key: Int) -> String {
        func t(_ i: Int) -> String {
            guard let k = names[i].firstIndex(of: "_") else { return names[i] }
            return names[i][..<k] + "_{" + names[i][names[i].index(after: k)...].filter { $0 != "{" && $0 != "}" } + "}"
        }
        return key < 0 ? "\\angle " + t(~key) : t(key) + t(next(key))
    }
    public func text(_ key: Int) -> String {
        let v = value(key)
        let exact = ExactValue.latex(v, rationalOnly: key < 0) ?? AxesLayoutFormat.format(v, decimals: 3)
        return exact.replacingOccurrences(of: "\\frac", with: "").replacingOccurrences(of: "}{", with: "/")
            .replacingOccurrences(of: "\\sqrt", with: "√").replacingOccurrences(of: "\\pi", with: "π")
            .replacingOccurrences(of: "{", with: "").replacingOccurrences(of: "}", with: "") + (key < 0 ? "°" : "")
    }
    public struct Annotation {
        public let key: Int
        public let position: Vec2
        public let latex: String
    }
    public func annotations(scale: Double, font: Double) -> [Annotation] {
        let side = sign
        var result: [Annotation] = []
        for i in ids.indices {
            let p = points[i], q = points[next(i)], d = (q - p).normalized
            for key in [i, ~i] where info.visible(key) {
                let v = value(key)
                let label = ExactValue.latex(v, rationalOnly: key < 0) ?? AxesLayoutFormat.format(v, decimals: 3)
                let center: Vec2
                if key < 0 {
                    let a = side * v * .pi / 360
                    let u = d * cos(a) + d.perp * sin(a)
                    // 尖角处沿平分线走远一些，给横排数字留出宽度。
                    let clearance = font * (0.65 + min(7, Double(label.count)) * 0.23)
                    let room = min((q-p).length, (points[prev(i)]-p).length) * scale * 0.45
                    let minimum = font * (2.2 + abs(u.x) * 0.7)
                    let distance = v < 100 ? max(minimum, min(room, clearance / max(0.02, abs(sin(a))))) : minimum
                    center = p + u * (distance / scale)
                } else {
                    let gap = font * (1.2 + abs(d.y) * (label.count > 3 ? 1.1 : 0.4))
                    center = (p + q) / 2 - d.perp * (side * gap / scale)
                }
                result.append(Annotation(key: key, position: center, latex: label + (key < 0 ? "^{\\circ}" : "")))
            }
        }
        return result
    }

    public func reason(_ shape: Shape, in s: Sketch) -> String? {
        guard Shape.choices(count).contains(shape), Shape.choices(count).contains(info.shape),
              Set(ids).count == count else { return "请检查顶点数或重复顶点" }
        if s[id]?.locked == true { return "多边形已锁定" }
        if let lock = info.locks.first, (-count..<count).contains(lock.key) { return "请先解除 \(name(lock.key)) 的锁定" }
        let old = Set(info.shape.outputs(count))
        let outputs = old.union(shape.outputs(count))
        let inputs = Set(ids.indices.filter { !outputs.contains($0) }.map { ids[$0] })
        let parents = s.ancestors(of: inputs)
        for i in outputs.sorted() {
            guard let o = s[ids[i]], !o.locked else { return "\(names[i]) 已锁定" }
            if parents.contains(ids[i]) { return "\(names[i]) 会形成循环依赖" }
            if case .freePoint = o.definition { continue }
            if old.contains(i), owned(o.definition, in: s) { continue }
            return "\(names[i]) 由其他构造决定"
        }
        return nil
    }

    // 元数据不能单独作为释放顶点的依据，脚本重定义后的交点、中点等须保留。
    private func owned(_ d: Definition, in s: Sketch) -> Bool {
        switch d {
        case .regularVertex(let a, let b, let n, _): return n == count && Set([a,b]) == Set(ids.prefix(2))
        case .pointOnLine(let h, _), .pointOnCircle(let h, _): return s[h]?.name.hasPrefix(Self.prefix) == true
        case .transformed(let source, let tr, _):
            switch tr {
            case .translate(let a, let b): return source == ids[2] && a == ids[1] && b == ids[0]
            case .reflectLine(let h): return s[h]?.name.hasPrefix(Self.prefix) == true
            case .rotate: return info.shape == .rightIsosceles && ids.prefix(2).contains(source)
            default: return false
            }
        default: return false
        }
    }

    public static func helper(_ s: inout Sketch, _ definition: Definition) -> UUID {
        let used = Set(s.objects.map(\.name))
        var i = 1
        while used.contains(prefix + String(i)) { i += 1 }
        return s.add(definition, name: prefix + String(i), label: LabelSpec(visible: false), hidden: true)
    }

    /// 在副本上搭构造，验证后才交给调用方一次替换。
    public func reshape(_ original: Sketch, to shape: Shape, corner: Int = 2) throws -> Sketch {
        if let why = reason(shape, in: original) { throw Failure.noMovablePoint(why) }
        guard (0...2).contains(corner), value(0) > geoEpsilon else { throw Failure.noPosition("请检查第一条边和指定顶点") }
        var s = original, meta = info
        for i in info.shape.outputs(count) { s[ids[i]]?.definition = .freePoint(x: points[i].x, y: points[i].y) }
        FixedValue.removeUnusedHelpers(&s, only: original.ancestors(of: Set(ids)))
        let a = ids[0], b = ids[1], c = ids[2]
        func h(_ d: Definition) -> UUID { Self.helper(&s, d) }
        func put(_ i: Int, _ d: Definition) { s[ids[i]]?.definition = d }
        func onLine(_ i: Int, _ line: UUID) throws {
            s.sortTopologically()
            guard let l = Solver.evaluate(s)[line]?.asLine else { throw Failure.noPosition("无法确定辅助线") }
            var t = l.parameter(of: points[i])
            if i == 3 && t <= geoEpsilon { t = value(0) }
            if abs(t) < geoEpsilon { t = sign * value(0) }
            put(i, .pointOnLine(line: line, t: t))
        }
        func onCircle(_ center: UUID, _ through: UUID, _ p: Vec2) {
            let u = points[2] - p
            put(2, .pointOnCircle(circle: h(.circle(center: center, through: through)), angle: atan2(u.y, u.x)))
        }
        func perpendicular(_ base: UUID) throws {
            let line = h(.lineThrough(a: a, b: b, kind: .line))
            try onLine(2, h(.perpendicular(line: line, point: base)))
        }
        switch shape {
        case .free: break
        case .equilateral, .square, .regular:
            for i in 2..<count {
                put(i, .regularVertex(a: sign > 0 ? a : b, b: sign > 0 ? b : a, n: count, index: sign > 0 ? i : count + 1 - i))
            }
        case .isosceles:
            if corner == 2 { try onLine(2, h(.perpendicularBisector(a: a, b: b))) }
            else { onCircle(ids[corner], ids[1-corner], points[corner]) }
        case .right:
            if corner == 2 { onCircle(h(.midpoint(a: a, b: b)), a, (points[0] + points[1]) / 2) }
            else { try perpendicular(ids[corner]) }
        case .rightIsosceles:
            let base = corner == 2 ? h(.midpoint(a: a, b: b)) : ids[corner]
            let angle = sign * (corner == 1 ? -90 : 90)
            put(2, .transformed(source: corner == 1 ? a : b, transform: .rotate(center: base, angle: String(angle)), kind: .point))
        case .parallelogram, .rectangle, .rhombus:
            if shape == .rectangle { try perpendicular(b) }
            if shape == .rhombus { onCircle(b, a, points[1]) }
            put(3, .transformed(source: c, transform: .translate(from: b, to: a), kind: .point))
        case .trapezoid, .rightTrapezoid:
            if shape == .rightTrapezoid { try perpendicular(b) }
            let line = h(.lineThrough(a: b, b: c, kind: .line))
            try onLine(3, h(.parallel(line: line, point: a)))
        case .isoscelesTrapezoid:
            // 若 A 恰在中垂线上，镜像会与自身重合。沿原方向稍延长可动的 BC。
            let bc = points[2] - points[1]
            let width = bc.length - 2 * (points[0] - points[1]).dot(bc.normalized)
            if width <= geoEpsilon {
                guard case .freePoint = s[c]?.definition, s[c]?.locked == false,
                      !s.ancestors(of: [a,b]).contains(c) else { throw Failure.noMovablePoint("需要移动 " + names[2]) }
                let q = points[2] + bc.normalized * (bc.length / 4 - width)
                put(2, .freePoint(x: q.x, y: q.y))
            }
            let axis = h(.perpendicularBisector(a: b, b: c))
            put(3, .transformed(source: a, transform: .reflectLine(line: axis), kind: .point))
        }
        meta.shape = shape
        meta.corner = corner
        s[id]?.polygonInfo = meta
        s.sortTopologically()
        guard let edited = PolygonEdit(s, id), edited.valid else { throw Failure.noPosition("顶点重合或面积为零，请先移动顶点") }
        return s
    }
    private var valid: Bool {
        abs(area2) > geoEpsilon && ids.indices.allSatisfy { value($0) > geoEpsilon }
    }
}

extension PolygonEdit {
    public func lock(_ key: Int) -> PolygonInfo.Lock? { info.locks.first { $0.key == key } }

    public func dependency(_ key: Int) -> String? {
        let fixed = "由" + info.shape.title + "决定"
        func by(_ k: Int) -> String { "由 " + name(k) + " 决定" }
        switch info.shape {
        case .regular, .square, .equilateral, .rightIsosceles: return key == 0 ? nil : (key < 0 ? fixed : by(0))
        case .rectangle, .parallelogram, .rhombus:
            if key < 0 {
                if info.shape == .rectangle { return fixed }
                return key == ~1 ? nil : by(~1)
            }
            if info.shape == .rhombus && key != 0 { return by(0) }
            return key >= 2 ? by(key - 2) : nil
        case .right: return key == ~info.corner ? fixed : nil
        case .isosceles:
            if key == 2 && info.corner != 1 { return by(info.corner == 2 ? 1 : 0) }
            if key == 1 && info.corner == 1 { return by(0) }
            return nil
        case .rightTrapezoid: return key == ~0 || key == ~1 ? fixed : nil
        case .isoscelesTrapezoid: return key == 2 ? by(0) : nil
        default: return nil
        }
    }

    public func choices(_ key: Int, in s: Sketch) -> [Int] {
        guard (-count..<count).contains(key), s[id]?.locked != true else { return [] }
        if let l = lock(key), ids.indices.contains(l.moved) {
            return s[ids[l.moved]]?.locked == false ? [l.moved] : []
        }
        guard dependency(key) == nil else { return [] }
        let i = key < 0 ? ~key : key
        let pair = [next(i), key < 0 ? prev(i) : i]
        let keep = pair + (key < 0 ? [i] : [])
        let ok = pair.filter { j in
            FixedValue.movable(s, ids[j], keeping: keep.filter { $0 != j }.map { ids[$0] })
        }
        return ok.sorted { x,y in
            func free(_ j: Int) -> Bool { if case .freePoint = s[ids[j]]?.definition { return true }; return false }
            return free(x) && !free(y)
        }
    }

    /// 先退到原来的轨道，再按原顺序重建同一端点上仍要保留的锁。
    private func release(_ key: Int, from s: inout Sketch) throws {
        guard let l = lock(key), ids.indices.contains(l.moved) else { throw Failure.noPosition("没有找到定值") }
        let x = ids[l.moved]
        let siblings = info.locks.filter { $0.moved == l.moved }
        let g = Solver.evaluate(s), p = points[l.moved]
        let parents = s.ancestors(of: [x])
        var d = s[x]?.definition
        for _ in siblings {
            guard let def = d, let h = def.dependencies.first, let o = s[h], SmartSnap.isHelper(o),
                  !o.name.hasPrefix(Self.prefix) else { throw Failure.noPosition("端点构造已更改") }
            switch def {
            case .intersection(_, let track, _): d = FixedValue.pointOn(track, at: p, g)
            case .pointOnCircle, .pointOnLine: d = .freePoint(x: p.x, y: p.y)
            default: throw Failure.noPosition("端点构造已更改")
            }
        }
        guard let d else { throw Failure.noPosition("原轨道已失效") }
        s[x]?.definition = d
        FixedValue.removeUnusedHelpers(&s, only: parents)
        for other in siblings where other.key != key {
            try place(&s, key: other.key, moving: other.moved, expression: other.expression)
        }
        s[id]?.polygonInfo?.locks.removeAll { $0.key == key }
    }

    public func unlock(_ original: Sketch, key: Int) throws -> Sketch {
        guard original[id]?.locked == false else { throw Failure.noMovablePoint("多边形已锁定") }
        var s = original
        try release(key, from: &s)
        return s
    }

    private func place(_ s: inout Sketch, key: Int, moving: Int, expression: String) throws {
        guard (-count..<count).contains(key), ids.indices.contains(moving) else { throw Failure.noPosition("顶点无效") }
        if key >= 0 {
            try FixedValue.setLength(&s, ids[key], ids[next(key)], value: expression, moving: ids[moving])
        } else {
            let i = ~key
            try FixedValue.setAngle(&s, ids[prev(i)], vertex: ids[i], ids[next(i)], value: expression,
                                    moving: ids[moving], counterclockwise: (moving == prev(i)) == (sign > 0))
        }
    }

    public func change(_ original: Sketch, key: Int, expression: String, moving: Int, locked: Bool) throws -> Sketch {
        guard choices(key, in: original).contains(moving) else { throw Failure.noMovablePoint("端点不能移动") }
        let src = expression.trimmingCharacters(in: .whitespacesAndNewlines)
        let ctx = EvalContext.of(original, geometry: Solver.evaluate(original))
        guard let v = try? ExprParser.parse(src).evaluate(ctx), v.isFinite, v > 0, key >= 0 || v < 360 else {
            throw Failure.noPosition(key < 0 ? "内角须在 0° 与 360° 之间" : "请输入大于零的边长")
        }
        var s = original
        if lock(key) != nil { try release(key, from: &s) }
        var meta = s[id]?.polygonInfo ?? PolygonInfo()
        let x = ids[moving], before = s[x]?.definition
        let conflicts = meta.locks.filter { (-count..<count).contains($0.key) }.map { name($0.key) }.joined(separator: "、")
        let why = conflicts.isEmpty ? "与原构造冲突" : "请检查已锁定的 " + conflicts
        let existing = Set(s.objects.map(\.id))
        do { try place(&s, key: key, moving: moving, expression: src) }
        catch { throw Failure.noPosition("\(error)，\(why)") }
        // 自由端点绕顶点旋转时保留原来的臂长，避免钝角一改就缩到射线起点。
        if key < 0, case .freePoint = before, case .pointOnLine(let ray, _) = s[x]?.definition {
            let i = ~key
            let other = moving == next(i) ? prev(i) : next(i)
            let t = points[moving].distance(to: points[i]) / points[other].distance(to: points[i])
            s[x]?.definition = .pointOnLine(line: ray, t: t)
        }
        if locked {
            meta.locks.append(.init(key: key, moved: moving, expression: src))
        } else {
            // 一次修改只留下位置或原轨道的新参数，不留下任何新依赖。
            let g = Solver.evaluate(s)
            guard let p = g[x]?.asPoint else { throw Failure.noPosition(why) }
            if let track = before?.dependencies.first, let d = FixedValue.pointOn(track, at: p, g) {
                s[x]?.definition = d
            } else { s[x]?.definition = .freePoint(x: p.x, y: p.y) }
            FixedValue.removeUnusedHelpers(&s, only: Set(s.objects.map(\.id)).subtracting(existing))
        }
        if !meta.visible(key) { meta.marked.append(key) }
        s[id]?.polygonInfo = meta
        guard let edited = PolygonEdit(s, id), edited.valid, abs(edited.value(key) - v) < 1e-6 else {
            throw Failure.noPosition("无法设置 \(name(key))，\(why)")
        }
        for l in meta.locks where l.key != key && (-count..<count).contains(l.key) {
            if abs(value(l.key) - edited.value(l.key)) > 1e-6 {
                throw Failure.noPosition("与已锁定的 \(name(l.key)) 冲突")
            }
        }
        return s
    }
}
