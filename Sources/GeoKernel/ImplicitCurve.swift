import Foundation

/// 方程保留用户的写法。求值用原式，追踪零集时可以先去掉外层的幂。
public struct ImplicitGeom: Equatable, Sendable {
    public let equation: String, polar: Bool
    public var variables: [String: Double] {
        didSet { program = Program(expr, polar, variables) }
    }
    public var map: Similarity?
    /// 反演的像：最后再作这个反演
    public var inversion: Inversion?
    private let expr: Expr
    private var program: Program

    public static func == (a: Self, b: Self) -> Bool {
        a.polar == b.polar && a.equation == b.equation && a.variables == b.variables && a.map == b.map && a.inversion == b.inversion
    }

    public init(equation: String, polar: Bool, variables: [String: Double] = [:], map: Similarity? = nil) {
        let e = (try? Self.parse(equation, polar: polar)) ?? .number(.nan)
        self.init(equation, polar, variables, map, e)
    }

    private init(_ equation: String, _ polar: Bool, _ variables: [String: Double], _ map: Similarity?, _ expr: Expr) {
        self.equation = equation
        self.polar = polar
        self.variables = variables
        self.map = map
        self.expr = expr
        program = Program(expr, polar, variables)
    }

    init(validating equation: String, polar: Bool, variables: [String: Double]) throws {
        let e = try Self.parse(equation, polar: polar)
        let names = Self.names(e, polar, known: Set(variables.keys))
        var used = [String: Double]()
        for m in ObjectRefs.of(equation).measures { if let v = variables[m.key] { used[m.key] = v } }
        for name in names {
            guard let v = variables[name] else { throw ExprError("式子里有没定义的字母 \(name)") }
            used[name] = v
        }
        self.init(equation, polar, used, nil, e)
    }

    public static func parse(_ equation: String, polar: Bool) throws -> Expr {
        let parts = equation.replacingOccurrences(of: "θ", with: " theta ").components(separatedBy: "=")
        guard parts.count <= 2 else { throw ExprError("方程只能有一个等号") }
        let a = try DynamicText.cachedParse(parts[0])
        let b = parts.count == 2 ? try DynamicText.cachedParse(parts[1]) : .number(0)
        let e = Expr.binary("-", a, b)
        let vars = Dictionary(uniqueKeysWithValues: names(e, polar).map { ($0, 1.0) })
        // 度量（x(A)、dist(A,B)）随便给个数，这里只看写法对不对
        let probe = e.mappingMeasures { _, _, _ in .number(1) }
        guard CompiledExpr(probe, variable: polar ? "r" : "x", vars: vars, second: polar ? "theta" : "y") != nil else {
            throw ExprError("隐函数方程只能用坐标、滑块、数学函数和 x(A)、dist(A,B) 这样的量")
        }
        return e
    }

    /// known：已经有值的名字和度量（"x(A)"），其中的 A 不再算没定义的字母
    public static func freeVariables(_ equation: String, polar: Bool, known: Set<String> = []) -> Set<String> {
        guard let e = try? parse(equation, polar: polar) else { return [] }
        return names(e, polar, known: known)
    }

    private static func names(_ expr: Expr, _ polar: Bool, known: Set<String> = []) -> Set<String> {
        var result = Set<String>()
        func add(_ name: String) {
            if ExprParser.greek.contains(name) || !name.allSatisfy(\.isLetter) { result.insert(name) }
            else { result.formUnion(name.map(String.init)) }
        }
        func visit(_ e: Expr) {
            switch e {
            case .variable(let s): add(s)
            case .negate(let a): visit(a)
            case .binary(_, let a, let b): visit(a); visit(b)
            case .call(let f, let args):
                if let m = e.measure, known.contains(m.key) { return }
                if !ExprParser.isBuiltinFunction(f) { add(f) }
                args.forEach(visit)
            case .number, .integral: break
            }
        }
        visit(expr)
        return result.subtracting(polar ? ["r", "theta", "e", "pi"] : ["x", "y", "e", "pi"])
    }

    public func value(at w: Vec2) -> Double {
        guard let p = inversion.map({ $0.apply(w) }) ?? w else { return .nan }
        let q = map?.inverse.apply(p) ?? p
        let v = polar ? program.original(q.length, Self.angle(q)) : program.original(q.x, q.y)
        return v.isFinite ? v : .nan
    }

    private static func angle(_ q: Vec2) -> Double {
        let t = atan2(q.y, q.x)
        return t == -.pi ? .pi : t
    }

    /// 同一点的所有极坐标表示。每个分支单独找根，不在相邻两圈之间插值。
    var intersectionBranches: [(Vec2) -> Double] {
        if inversion != nil { return [value] }
        let inv = map?.inverse ?? .identity
        let f = program.field
        if !polar { return [{ p in let q = inv.apply(p); return f(q.x, q.y) }] }
        let range = program.periodic ? (program.symmetric ? 0...0 : 0...1) : -5...5
        var branches: [(Vec2) -> Double] = range.map { k in
            { p in
                let q = inv.apply(p), t = Self.angle(q) + Double(k) * .pi
                if abs(t) > 4 * .pi + 1e-12 { return .nan }
                return f(k.isMultiple(of: 2) ? q.length : -q.length, t)
            }
        }
        // 原点没有唯一的极角，直线穿过原点时的方向也未必是曲线在原点的方向。
        if hasPolarOrigin {
            branches.append { p in inv.apply(p).length }
        }
        return branches
    }

    private var hasPolarOrigin: Bool {
        let f = program.field
        let end = program.periodic ? Double.pi : 4 * Double.pi
        var a = -end, u = f(0, a)
        for i in 1...256 {
            let b = end * (Double(i) / 128 - 1), v = f(0, b)
            if u == 0 || v == 0 { return true }
            if u.isFinite && v.isFinite && u.sign != v.sign,
               let root = FunctionFeatures.brentRoot({ f(0, $0) }, a, b, u, v),
               abs(f(0, root)) < max(abs(u), abs(v)) * 1e-5 { return true }
            a = b; u = v
        }
        return false
    }

    private struct Program: Sendable {
        typealias Field = @Sendable (Double, Double) -> Double
        let original: Field, field: Field
        let periodic: Bool, symmetric: Bool
        let factors: [Field]

        init(_ e: Expr, _ polar: Bool, _ vars: [String: Double]) {
            func compile(_ expr: Expr) -> Field {
                guard let c = CompiledExpr(expr, variable: polar ? "r" : "x", vars: vars, second: polar ? "theta" : "y") else {
                    return { _, _ in .nan }
                }
                return { c($0, $1) }
            }
            original = compile(e)
            let reduced = Self.reduce(e)
            let f = reduced == e ? original : compile(reduced)
            if !polar, let c = CompiledExpr(reduced, variable: "x", vars: vars, second: "y"),
               let polynomial = c.polynomialField() { field = polynomial }
            else { field = f }
            // 和差化积。两簇等高线相交时分别追踪，否则同一格边可能有两个非常接近的根。
            func phase(_ expr: Expr) -> Expr? {
                guard case .call(let name, let args) = expr, args.count == 1 else { return nil }
                if name == "sin" { return args[0] }
                if name == "cos" { return .binary("-", .number(.pi / 2), args[0]) }
                return nil
            }
            if !polar, case .binary("-", let a, let b) = reduced, let x = phase(a), let y = phase(b), x != y {
                func factor(_ e: Expr) -> Field {
                    let g = CompiledExpr(e, variable: "x", vars: vars, second: "y")?.polynomialField(reduceSquare: false) ?? compile(e)
                    return { sin(g($0, $1) * 0.5) }
                }
                factors = [factor(.binary("-", x, y)), factor(.binary("-", .binary("+", x, y), .number(.pi)))]
            } else { factors = [] }
            // 比较多个非整角，允许方程两边同时变号。
            func equivalent(_ reverse: Bool) -> Bool {
                var same = true, opposite = true
                for i in 1...9 {
                    let r = Double(i) * 0.381, t = Double(i) * 1.139 - 5.7
                    let a = f(r, t), b = f(reverse ? -r : r, t + (reverse ? .pi : 2 * .pi))
                    let eps = 1e-10 * max(abs(a), abs(b))
                    same = same && abs(a - b) <= eps
                    opposite = opposite && abs(a + b) <= eps
                    if !same && !opposite { return false }
                }
                return true
            }
            periodic = polar && equivalent(false)
            symmetric = periodic && equivalent(true)
        }

        private static func reduce(_ e: Expr) -> Expr {
            switch e {
            case .binary("-", let a, .number(0)), .binary("-", .number(0), let a), .negate(let a):
                return reduce(a)
            case .binary("^", let a, .number(let n)) where n > 0 && n.rounded() == n:
                return reduce(a)
            case .call("abs", let args) where args.count == 1: return reduce(args[0])
            case .binary("*", let a, let b) where a == b: return reduce(a)
            default: return e
            }
        }
    }

    private final class Cache: @unchecked Sendable {
        let lock = NSLock()
        var entries: [(ImplicitGeom, Vec2, Vec2, Double, [[Vec2]])] = []
    }
    private static let cache = Cache()

    public func samples(in lo: Vec2, _ hi: Vec2, pixel: Double) -> [[Vec2]] {
        let span = hi - lo
        guard pixel > 0, pixel.isFinite, span.x > 0, span.y > 0, span.length.isFinite else { return [] }
        let cache = Self.cache
        cache.lock.lock()
        let hit = cache.entries.first { $0.1 == lo && $0.2 == hi && $0.3 == pixel && $0.0 == self }
        cache.lock.unlock()
        if let hit { return hit.4 }
        let runs = trace(lo, hi, max(pixel, span.length / 4096))
        cache.lock.lock()
        if cache.entries.count >= 6 { cache.entries.removeFirst() }
        cache.entries.append((self, lo, hi, pixel, runs))
        cache.lock.unlock()
        return runs
    }

    public func closestPoint(to p: Vec2, within distance: Double) -> Vec2? {
        guard distance > 0, distance.isFinite else { return nil }
        let d = Vec2(distance, distance) * 1.1
        var best: Vec2?, gap = distance
        for run in samples(in: p - d, p + d, pixel: distance / 64) {
            for i in 1..<run.count {
                let q = LineGeom(p: run[i - 1], q: run[i], kind: .segment).closestPoint(to: p)
                if q.distance(to: p) <= gap { best = q; gap = q.distance(to: p) }
            }
        }
        guard var q = best else { return nil }
        // 弦上的垂足与曲线还有小量偏差，沿法向修正。极坐标取修正量最小的那一支。
        let h = distance * 1e-6
        let branches = intersectionBranches
        for _ in 0..<4 {
            var step: Vec2?
            for f in branches {
                let v = f(q)
                if v == 0 { return q }
                let gx = f(q + Vec2(h, 0)) - f(q - Vec2(h, 0))
                let gy = f(q + Vec2(0, h)) - f(q - Vec2(0, h))
                let g = Vec2(gx, gy)
                let move = g * (2 * h * v / g.lengthSquared)
                if move.length < (step?.length ?? distance / 32) { step = move }
            }
            guard let step else { break }
            q = q - step
            if step.length < h { break }
        }
        return q.distance(to: p) <= distance ? q : nil
    }
}

extension ImplicitGeom {
    /// 极坐标直接在展开的 (θ, r) 平面上取等高线，过负半径、过分支切口都不用换坐标。
    /// 有半周对称性时只取半周，左右边界按反向的半径接起来。
    private func trace(_ lo: Vec2, _ hi: Vec2, _ pixel: Double) -> [[Vec2]] {
        let inv = map?.inverse ?? .identity
        if inversion != nil { return trace(lo, hi, pixel, inv, program.field) }
        let fields = program.factors.isEmpty ? [program.field] : program.factors
        return fields.flatMap { trace(lo, hi, pixel, inv, $0) }
    }

    private func trace(_ lo: Vec2, _ hi: Vec2, _ pixel: Double, _ inv: Similarity, _ f: @escaping Program.Field) -> [[Vec2]] {
        var start = lo, size = hi - lo, resolution = size / pixel
        let evaluate: Program.Field, polar = polar && inversion == nil
        if inversion != nil {
            evaluate = { value(at: Vec2($0, $1)) }
        } else if polar {
            let radius = [lo, hi, Vec2(lo.x, hi.y), Vec2(hi.x, lo.y)].map { inv.apply($0).length }.max()!
            let angle = program.symmetric ? Double.pi : (program.periodic ? 2 : 8) * Double.pi
            guard radius > 0, radius.isFinite, inv.scale > 0 else { return [] }
            start = Vec2(program.periodic ? -0.371 : -4 * .pi, -radius)
            size = Vec2(angle, 2 * radius)
            resolution = Vec2(angle, 2) * min(1400, radius / (inv.scale * pixel))
            evaluate = { f($1, $0) }
        } else if map != nil {
            evaluate = { x, y in let p = inv.apply(Vec2(x, y)); return f(p.x, p.y) }
        } else {
            evaluate = f
        }

        // 密集曲线按整个视口重试，避免耗尽预算时只画出左下角。
        var dense = false
        if !polar {
            var horizontal = 0, vertical = 0
            var previous = [Double](repeating: 0, count: 25)
            for j in 0..<16 {
                let y = lo.y + (Double(j) + 0.5) * size.y / 16
                var last = evaluate(lo.x, y)
                for i in 1...24 {
                    let next = evaluate(lo.x + Double(i) * size.x / 24, y)
                    if (next < 0) != (last < 0) { horizontal += 1 }
                    if j > 0 && (next < 0) != (previous[i] < 0) { vertical += 1 }
                    previous[i] = next
                    last = next
                }
            }
            dense = max(horizontal, vertical) > 64
        }
        var step = dense ? 4.0 : 2.0
        for _ in 0..<5 {
            let nx = 16 * max(1, Int(limited: ceil(resolution.x / (16 * step)), 1e4))
            let ny = 16 * max(1, Int(limited: ceil(resolution.y / (16 * step)), 1e4))
            let grid = Grid(start: start, dx: size.x / Double(nx), dy: size.y / Double(ny),
                            nx: nx, ny: ny, wrap: program.periodic, reverse: program.symmetric,
                            evaluate: evaluate)
            if let runs = grid.contours(tile: dense ? 1 : 16) {
                if !polar { return grid.joinCrossings(runs) }
                return clip(runs.map { run in
                    run.map { p in
                        let q = Vec2(cos(p.x), sin(p.x)) * p.y
                        return map?.apply(q) ?? q
                    }
                }, lo, hi)
            }
            dense = !polar
            step *= 2
        }
        return []
    }

    private func clip(_ runs: [[Vec2]], _ lo: Vec2, _ hi: Vec2) -> [[Vec2]] {
        func inside(_ p: Vec2) -> Bool { p.x >= lo.x && p.y >= lo.y && p.x <= hi.x && p.y <= hi.y }
        var out = [[Vec2]]()
        for run in runs {
            let first = out.count
            var part = [Vec2]()
            func flush() {
                if part.count > 1 { out.append(part) }
                part = []
            }
            for i in 1..<run.count {
                let a = run[i - 1], b = run[i]
                if inside(a) && inside(b) {
                    if part.isEmpty { part.append(a) }
                    part.append(b)
                } else if let (u, v) = LineGeom(p: a, q: b, kind: .segment).clipped(to: lo, hi) {
                    if part.isEmpty { part.append(u) }
                    part.append(v)
                    if !inside(b) { flush() }
                } else { flush() }
            }
            flush()
            if out.count > first + 1, out[first].first == out.last?.last {
                let tail = out.removeLast()
                out[first] = tail + out[first].dropFirst()
            }
        }
        return out
    }

    private final class Grid {
        let start: Vec2, dx: Double, dy: Double
        let nx: Int, ny: Int, wrap: Bool, reverse: Bool
        let evaluate: Program.Field
        private var budget = 360_000

        /// 每条格边至多一个交点，两边的方格共用编号，用邻接表串成折线。
        private var edges = [Int: Int]()
        private var points = [Vec2]()
        private var neighbors = [(Int, Int)]()

        init(start: Vec2, dx: Double, dy: Double, nx: Int, ny: Int, wrap: Bool, reverse: Bool,
             evaluate: @escaping Program.Field) {
            self.start = start; self.dx = dx; self.dy = dy
            self.nx = nx; self.ny = ny; self.wrap = wrap; self.reverse = reverse
            self.evaluate = evaluate
        }

        private func at(_ i: Int, _ j: Int) -> Vec2 {
            Vec2(start.x + Double(i) * dx, start.y + Double(j) * dy)
        }

        private func value(_ i: Int, _ j: Int) -> Double {
            budget -= 1
            return evaluate(start.x + Double(i) * dx, start.y + Double(j) * dy)
        }

        func contours(tile: Int) -> [[Vec2]]? {
            var row = stride(from: 0, through: nx, by: tile).map { value($0, 0) }
            for j in stride(from: 0, to: ny, by: tile) {
                var left = value(0, j + tile)
                for k in 0..<(nx / tile) {
                    let right = value(tile * (k + 1), j + tile)
                    visit(tile * k, j, tile, row[k], row[k + 1], right, left)
                    if budget < 0 { return nil }
                    row[k] = left
                    left = right
                }
                row[nx / tile] = left
            }
            return paths()
        }

        /// 从左下角逆时针编号。同号时看中心偏离双线性插值多少，极小值附近也要细分。
        private func visit(_ i: Int, _ j: Int, _ n: Int, _ a: Double, _ b: Double, _ c: Double, _ d: Double) {
            let mask = (a < 0 ? 1 : 0) | (b < 0 ? 2 : 0) | (c < 0 ? 4 : 0) | (d < 0 ? 8 : 0)
            if n == 1 {
                if mask != 0 && mask != 15 { cell(i, j, mask, a, b, c, d) }
                return
            }
            let h = n / 2
            let m = value(i + h, j + h)
            if mask == 0 || mask == 15 {
                if !a.isFinite && !b.isFinite && !c.isFinite && !d.isFinite && !m.isFinite { return }
                if a.isFinite && b.isFinite && c.isFinite && d.isFinite && m.isFinite && (m < 0) == (a < 0) {
                    let near = min(min(abs(a), abs(b)), min(abs(c), abs(d)))
                    let curvature = abs((a + b + c + d) * 0.25 - m)
                    if min(near, abs(m)) >= 1.5 * curvature && near > 0 { return }
                    if a == b && b == c && c == d && d == m { return }
                }
            }
            let bottom = value(i + h, j), right = value(i + n, j + h)
            let top = value(i + h, j + n), left = value(i, j + h)
            visit(i, j, h, a, bottom, m, left)
            visit(i + h, j, h, bottom, b, right, m)
            visit(i + h, j + h, h, m, right, c, top)
            visit(i, j + h, h, left, m, top, d)
        }

        private func cell(_ i: Int, _ j: Int, _ mask: Int, _ a: Double, _ b: Double, _ c: Double, _ d: Double) {
            func bottom() -> Int { edge(i, j, false, a, b) }
            func right() -> Int { edge(i + 1, j, true, b, c) }
            func top() -> Int { edge(i, j + 1, false, d, c) }
            func left() -> Int { edge(i, j, true, a, d) }
            switch mask {
            case 1, 14: link(left(), bottom())
            case 2, 13: link(bottom(), right())
            case 3, 12: link(left(), right())
            case 4, 11: link(right(), top())
            case 6, 9: link(bottom(), top())
            case 7, 8: link(left(), top())
            default:
                // 双线性插值的鞍点，恰好为零时两支交叉。
                let ac = a * c, bd = b * d
                if abs(ac - bd) <= 1e-12 * (ac + bd) {
                    link(left(), right()); link(bottom(), top())
                } else if ac > bd {
                    link(bottom(), right()); link(top(), left())
                } else {
                    link(left(), bottom()); link(right(), top())
                }
            }
        }

        private func edge(_ i: Int, _ j: Int, _ vertical: Bool, _ a: Double, _ b: Double) -> Int {
            let seam = wrap && vertical && i == nx
            let x = seam ? 0 : i, y = seam && reverse ? ny - j - 1 : j
            let id = 2 * (y * (nx + 1) + x) + (vertical ? 1 : 0)
            if let index = edges[id] { return index }
            let p = at(i, j), delta = vertical ? Vec2(0, dy) : Vec2(dx, 0)
            guard let q = root(p, delta, a, b) else { edges[id] = -1; return -1 }
            let index = points.count
            points.append(q)
            neighbors.append((-1, -1))
            edges[id] = index
            return index
        }

        /// 割线法，进展不够时二分。除了区间变小，还要检查残差确实趋于零，排除极点。
        private func root(_ p: Vec2, _ delta: Vec2, _ a: Double, _ b: Double) -> Vec2? {
            guard a.isFinite && b.isFinite else { return nil }
            if a == 0 { return p }
            if b == 0 { return p + delta }
            var lo = 0.0, hi = 1.0, u = a, v = b
            let limit = min(abs(a), abs(b))
            for k in 0..<18 {
                var r = u / (u - v)
                if k >= 6 || (k % 3 == 2 && (r < 0.2 || r > 0.8)) { r = 0.5 }
                let t = lo + (hi - lo) * r, q = p + delta * t
                budget -= 1
                let w = evaluate(q.x, q.y)
                guard w.isFinite else { return nil }
                if w == 0 || abs(w) < 1e-6 * limit { return q }
                if (w < 0) == (u < 0) { lo = t; u = w } else { hi = t; v = w }
                if hi - lo < 0.00001 && k >= 2 { break }
                if k >= 1 && hi - lo < 0.0001 && abs(w) < 0.001 * limit { return q }
            }
            guard min(abs(u), abs(v)) < limit * 0.05 else {
                if limit < 1e-11 * max(abs(a), abs(b)), max(abs(u), abs(v)) < 1e-4 * max(abs(a), abs(b)) {
                    return abs(a) < abs(b) ? p : p + delta
                }
                return nil
            }
            return p + delta * (abs(u) < abs(v) ? lo : hi)
        }

        private func link(_ a: Int, _ b: Int) {
            guard a >= 0 && b >= 0 else { return }
            if neighbors[a].0 < 0 { neighbors[a].0 = b } else { neighbors[a].1 = b }
            if neighbors[b].0 < 0 { neighbors[b].0 = a } else { neighbors[b].1 = a }
        }

        /// 自交处四条边相接，格子的配对有时会留下一个单独的闭环。
        /// 只在确认为零值鞍点时接回去，避免合并相距很近的两支双曲线。
        func joinCrossings(_ paths: [[Vec2]]) -> [[Vec2]] {
            guard paths.count > 1, paths.count <= 32 else { return paths }
            var runs = paths
            let radius = 1.6 * max(dx, dy)
            for i in runs.indices.reversed() where runs[i].first == runs[i].last {
                let loop = Array(runs[i].dropLast())
                guard loop.count > 2 else { continue }
                for k in loop.indices {
                    let p = loop[k], u = p - loop[(k + loop.count - 1) % loop.count]
                    let v = loop[(k + 1) % loop.count] - p
                    guard u.dot(v) < 0.95 * u.length * v.length, let q = saddle(p, radius) else { continue }
                    guard let j = (0..<i).first(where: { index in
                        runs[index].contains { $0.distance(to: q) < radius }
                    }) else { continue }
                    let line = runs[j]
                    func split(_ run: [Vec2]) -> Int {
                        func distance(_ n: Int) -> Double {
                            ((run[n - 1] + run[n]) * 0.5).distance(to: q)
                        }
                        return (1..<run.count).min { distance($0) < distance($1) } ?? 1
                    }
                    let a = split(line), b = split(runs[i])
                    var turn = Array(loop[b...] + loop[..<b])
                    if (q - line[a - 1]).dot(turn[0] - turn[turn.count - 1]) < 0 { turn.reverse() }
                    var merged = Array(line[..<a])
                    for p in [q] + turn + [q] + Array(line[a...]) where merged.last != p { merged.append(p) }
                    runs[j] = merged
                    runs.remove(at: i)
                    break
                }
            }
            return runs
        }

        /// 对梯度做牛顿迭代，二阶差分同时用来判别鞍点。
        private func saddle(_ seed: Vec2, _ limit: Double) -> Vec2? {
            var p = seed
            let h = limit * 0.002
            for _ in 0..<6 {
                budget -= 9
                if budget < 0 { return nil }
                let x = p.x, y = p.y, f = evaluate(x, y)
                let a = evaluate(x + h, y), b = evaluate(x - h, y)
                let c = evaluate(x, y + h), d = evaluate(x, y - h)
                let xx = a + b - 2 * f, yy = c + d - 2 * f
                let xy = (evaluate(x + h, y + h) - evaluate(x + h, y - h)
                         - evaluate(x - h, y + h) + evaluate(x - h, y - h)) / 4
                let det = xx * yy - xy * xy
                guard det < 0 else { return nil }
                let delta = Vec2(yy * (a - b) - xy * (c - d), xx * (c - d) - xy * (a - b)) * (h / (2 * det))
                p = p - delta
                guard p.distance(to: seed) < limit else { return nil }
                if delta.length < h * 0.001 {
                    return abs(evaluate(p.x, p.y)) < max(abs(xx), abs(yy), abs(xy)) * 1e-4 ? p : nil
                }
            }
            return nil
        }

        private func paths() -> [[Vec2]] {
            var runs = [[Vec2]]()
            // 先从端点出发，余下的都是闭环。
            for open in [true, false] {
                for i in points.indices where neighbors[i].0 >= 0 && (!open || neighbors[i].1 < 0) {
                    var run = [points[i]]
                    var prev = -1, cur = i
                    repeat {
                        let (a, b) = neighbors[cur]
                        neighbors[cur] = (-1, -1)
                        let next = a == prev ? b : a
                        if next < 0 { break }
                        if run.last != points[next] { run.append(points[next]) }
                        prev = cur; cur = next
                    } while cur != i
                    if run.count > 1 { runs.append(run) }
                }
            }
            return runs
        }
    }
}
