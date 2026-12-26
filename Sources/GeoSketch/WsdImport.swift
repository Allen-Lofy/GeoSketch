import Foundation

/// EduEditor 文档（.wsd）→ GeoSketch 对象片段的 JSON（Clipboard.Fragment 的格式）。
/// 和 windows/SdeImport.cs 的结果相同（对象的 id 除外）：改一边要同时改另一边。
///
/// 图形由 WsdRecords 读出来，这里把它们变成画板上的对象：
/// 端点重合的线段共用一个点；旁边的短文字当作点的名字；横竖线排成网格的认作网格；有坐标轴就按它的原点和刻度换算坐标。
enum WsdImport {
    /// 1 个坐标单位 = 30bp = 4233.4 个 WSD 单位
    private static let legacyUnit = 4233.4

    /// 没有认得的图形时返回 nil。newID：测试里换成固定的 id
    static func objects(_ wsd: Data, unit: Double = legacyUnit, newID: () -> UUID = UUID.init) -> String? {
        let b = [UInt8](wsd)
        guard unit.isFinite, unit > 0, b.count >= 200 else { return nil }
        // 文件头很大（约 60 KB），EduEditor 存过以后长度还会变：从头找第一条记录
        var from = 0
        for _ in 0..<20 {
            guard let start = WsdRecords.start(b, from: from, to: b.count - 4) else { return nil }
            var records = WsdRecords(b, at: start)
            records.read()
            var r = Reader(unit: unit)
            records.items.forEach { r.add($0.kind, $0.stroke) }
            r.findGrids()
            if !r.isEmpty { return r.json(newID) }
            from = start + 1
        }
        return nil
    }

    private struct Node {
        var x, y: Double
        var name: String?
        var color: [UInt8] = [0, 0, 0, 255]
        /// 有圆点的点；其余的（线段端点、弧的端点等）没有名字时隐藏
        var dot = false
        /// 文件里有名字，不是编号的
        var isNamed = false
    }
    private typealias Stroke = WsdRecords.Stroke
    private typealias Axes = WsdRecords.Axes
    private typealias Point = WsdRecords.Point
    /// 一条路径里的许多线段
    private struct Block { var lines: [(x0: Double, y0: Double, x1: Double, y1: Double)], stroke: Stroke }
    /// 画板上的网格。xs、ys 是各条线的位置，ys 从上往下；left、down 是原点左边、下面的格数
    private struct Grid {
        var x: [Double], y: [Double], blocks: [Block]
        var xs: [Double] = [], ys: [Double] = []
        var left = 0, down = 0, major = 0
        var stroke: Stroke { blocks[0].stroke }
        func fits(_ o: Grid) -> Bool {
            let a: [Double] = x + y, b: [Double] = o.x + o.y
            return a.indices.allSatisfy { abs(a[$0] - b[$0]) <= 2 }
        }
    }

    private struct Reader {
        var nodes: [Node] = []
        var texts: [(text: String, x: Double, y: Double, isNumber: Bool)] = []
        var axes: Axes?
        /// 画板上的坐标轴对象、网格
        private var frames: [(axes: Axes, grid: Grid?)] = [], grids: [Grid] = [], blocks: [Block] = []
        var isEmpty: Bool { nodes.isEmpty && texts.isEmpty && axes == nil && frames.isEmpty && grids.isEmpty && curves.isEmpty && halves.isEmpty }
        private var index: [Int64: Int] = [:]
        private var segments: [(a: Int, b: Int, stroke: Stroke, isVector: Bool)] = []
        private var circles: [(center: Int, radius: Double, stroke: Stroke)] = []
        private var ellipses: [(f1: Int, f2: Int, through: Int, stroke: Stroke)] = []
        private var arcs: [(center: Int, start: Int, end: Int, isSector: Bool, stroke: Stroke)] = []
        private var curves: [(points: [Point], stroke: Stroke)] = []
        private var halves: [(center: Point, right: Point, side: Point, stroke: Stroke)] = []

        let unit: Double
        init(unit: Double) { self.unit = unit }

        /// 这个位置的点；差一个单位以内的算同一个
        private mutating func node(_ x: Double, _ y: Double, dot color: [UInt8]? = nil) -> Int {
            let kx = WsdExport.round(x), ky = WsdExport.round(y)
            func key(_ x: Int32, _ y: Int32) -> Int64 { Int64(x) << 32 | Int64(UInt32(bitPattern: y)) }
            for dx: Int32 in -1...1 {
                for dy: Int32 in -1...1 {
                    guard let i = index[key(kx &+ dx, ky &+ dy)] else { continue }
                    if let color { nodes[i].dot = true; nodes[i].color = color }
                    return i
                }
            }
            nodes.append(Node(x: x, y: y, color: color ?? [0, 0, 0, 255], dot: color != nil))
            index[key(kx, ky)] = nodes.count - 1
            return nodes.count - 1
        }

        mutating func add(_ kind: WsdRecords.Kind, _ s: Stroke) {
            switch kind {
            case .dot(let p): _ = node(p.x, p.y, dot: s.color)
            case .lines(let chains, _, let isGrid):
                // 每组一条线段：可能是网格，也可能是刻度，读完再认
                if isGrid { return blocks.append(Block(lines: chains.map { ($0[0].x, $0[0].y, $0[1].x, $0[1].y) }, stroke: s)) }
                for (n, chain) in chains.enumerated() {
                    for i in 1..<chain.count {
                        var (p, q) = (chain[i - 1], chain[i])
                        let isLast = n == chains.count - 1 && i == chain.count - 1, isFirst = n == 0 && i == 1
                        let isVector = s.endArrow && isLast || s.startArrow && isFirst
                        // 一条线两头都有箭头：画板上的向量只有一头，从中间分成两条
                        if isFirst, isLast, s.startArrow, s.endArrow {
                            let mid = node((p.x + q.x) / 2, (p.y + q.y) / 2)
                            segments.append((mid, node(p.x, p.y), s, true))
                            segments.append((mid, node(q.x, q.y), s, true))
                            continue
                        }
                        // 只有起点那头有箭头：反过来画
                        if isVector, !(s.endArrow && isLast) { swap(&p, &q) }
                        let a = node(p.x, p.y)
                        segments.append((a, node(q.x, q.y), s, isVector))
                    }
                }
            // 很小的圆是点的圆点
            case .circle(let c, let r, true) where r < 1000 * (unit / legacyUnit): _ = node(c.x, c.y, dot: s.color)
            case .circle(let c, let r, _): circles.append((node(c.x, c.y), r, s))
            case .ellipse(let f, let g, let p):
                let a = node(f.x, f.y), b = node(g.x, g.y)
                ellipses.append((a, b, node(p.x, p.y), s))
            case .arc(let c, let p, let q, let isSector):
                let o = node(c.x, c.y), a = node(p.x, p.y)
                arcs.append((o, a, node(q.x, q.y), isSector, s))
            case .curve(let points): curves.append((points, s))
            case .half(let c, let u, let v): halves.append((c, u, v, s))
            case .text(let t, let p, let isNumber): texts.append((t, p.x, p.y, isNumber))
            case .axes(let a): if a.isFrame { frames.append((a, nil)) } else if axes == nil { axes = a }
            }
        }

        // MARK: 网格

        /// 横竖线排成一张网格的认作网格（粗线、细线各是一条路径），其余的当普通线段
        mutating func findGrids() {
            var found: [Grid] = []
            for block in blocks {
                if isTicks(block) { continue }
                guard let g = Self.outline(block) else { loosen(block); continue }
                if let last = found.last, last.fits(g) { found[found.count - 1].blocks.append(block) } else { found.append(g) }
            }
            blocks = []
            for var g in found {
                g.blocks = g.blocks.enumerated().sorted { ($0.element.stroke.width, $0.offset) < ($1.element.stroke.width, $1.offset) }.map(\.element)
                guard Self.measure(&g) else { g.blocks.forEach { loosen($0) }; continue }
                // 和坐标轴对象的边对得上，就是它的网格
                let at = frames.firstIndex { f in
                    let p = f.axes.points
                    return f.grid == nil && abs(p[1].x - g.xs[0]) <= 2 && abs(p[2].y - g.ys[g.ys.count - 1]) <= 2
                        && g.xs.contains { abs($0 - p[0].x) <= 2 } && g.ys.contains { abs($0 - p[0].y) <= 2 }
                }
                if let at { frames[at].grid = g } else { grids.append(g) }
            }
            texts = texts.filter { !isNumber($0) }
        }

        /// EE 画不了、由我们画的刻度和数字：位置都对得上时并回坐标轴
        private mutating func isTicks(_ block: Block) -> Bool {
            func fits(_ a: Axes) -> Bool {
                let o = a.points[0]
                return block.lines.allSatisfy { l in
                    let up = o.y - l.y1, right = l.x1 - o.x
                    return l.x0 == l.x1 && abs(l.y0 - o.y) <= 2 && up > 0 && up <= 600 || l.y0 == l.y1 && abs(l.x0 - o.x) <= 2 && right > 0 && right <= 600
                }
            }
            if let a = axes, fits(a) { axes?.ticks = true; return true }
            guard let i = frames.firstIndex(where: { fits($0.axes) }) else { return false }
            frames[i].axes.ticks = true
            return true
        }

        private mutating func isNumber(_ t: (text: String, x: Double, y: Double, isNumber: Bool)) -> Bool {
            guard t.text.range(of: "^-?[0-9]{1,9}([.][0-9]{1,9})?$", options: .regularExpression) != nil, let v = Double(t.text) else { return false }
            func fits(_ a: Axes) -> Bool {
                let o = a.points[0], down = t.y - o.y, left = o.x - t.x
                return abs(t.x - o.x - v * a.unit) <= 600 && down > 0 && down <= 2400 || abs(o.y - t.y - v * a.unit) <= 600 && left > 0 && left <= 2400
            }
            if let a = axes, fits(a) { axes?.numbers = true; return true }
            guard let i = frames.firstIndex(where: { fits($0.axes) }) else { return false }
            frames[i].axes.numbers = true
            return true
        }

        private mutating func loosen(_ block: Block) {
            for l in block.lines {
                let a = node(l.x0, l.y0)
                segments.append((a, node(l.x1, l.y1), block.stroke, false))
            }
        }

        /// 全是横线、竖线，竖线一样长、横线一样长：占的范围
        private static func outline(_ block: Block) -> Grid? {
            var x: [Double] = [], y: [Double] = []
            for l in block.lines {
                if l.x0 == l.x1, l.y0 != l.y1 {
                    let span = [min(l.y0, l.y1), max(l.y0, l.y1)]
                    if y.isEmpty { y = span } else if abs(y[0] - span[0]) > 2 || abs(y[1] - span[1]) > 2 { return nil }
                } else if l.y0 == l.y1, l.x0 != l.x1 {
                    let span = [min(l.x0, l.x1), max(l.x0, l.x1)]
                    if x.isEmpty { x = span } else if abs(x[0] - span[0]) > 2 || abs(x[1] - span[1]) > 2 { return nil }
                } else { return nil }
            }
            return x.isEmpty || y.isEmpty ? nil : Grid(x: x, y: y, blocks: [block])
        }

        /// 各条线间隔相等、到边为止时算出格数，否则返回 false
        private static func measure(_ g: inout Grid) -> Bool {
            func positions(_ blocks: ArraySlice<Block>, vertical: Bool) -> [Double] {
                var out: [Double] = []
                for v in blocks.flatMap({ $0.lines.filter { ($0.x0 == $0.x1) == vertical }.map { vertical ? $0.x0 : $0.y0 } }).sorted() where out.last.map({ v - $0 > 2 }) ?? true { out.append(v) }
                return out
            }
            func isEven(_ p: [Double], _ span: [Double]) -> Bool {
                guard p.count > 1, p.count <= 201, abs(p[0] - span[0]) <= 2, abs(p[p.count - 1] - span[1]) <= 2 else { return false }
                let step = (p[p.count - 1] - p[0]) / Double(p.count - 1)
                return p.indices.allSatisfy { abs(p[$0] - p[0] - step * Double($0)) <= 2 }
            }
            (g.xs, g.ys) = (positions(g.blocks[...], vertical: true), positions(g.blocks[...], vertical: false))
            guard isEven(g.xs, g.x), isEven(g.ys, g.y) else { return false }
            if g.blocks.count > 1 {
                // 粗线从原点数起，每隔几格一条
                let bold = g.blocks[(g.blocks.count - 1)...], xs = g.xs, ys = g.ys
                let i = positions(bold, vertical: true).compactMap { v in xs.firstIndex { abs($0 - v) <= 2 } }
                let j = positions(bold, vertical: false).compactMap { v in ys.firstIndex { abs($0 - v) <= 2 } }.map { ys.count - 1 - $0 }.sorted()
                guard !i.isEmpty, !j.isEmpty else { return false }
                (g.left, g.down) = (i[0], j[0])
                g.major = min(50, i.count > 1 ? i[1] - i[0] : j.count > 1 ? j[1] - j[0] : max(xs.count, ys.count))
            }
            return true
        }

        // MARK: 名字和输出

        mutating func json(_ newID: () -> UUID) -> String {
            var used = Set<String>()
            // 点旁边的短文字当作点的名字：先在有圆点的点里找，再找其他的点
            var isName = [Bool](repeating: false, count: texts.count)
            for (i, t) in texts.enumerated() where !t.isNumber {
                let units = t.text.utf16
                guard (1...12).contains(units.count), units.allSatisfy({ $0 > 0x20 && $0 < 0x2e80 }) else { continue }
                var best: Int?
                var distance = 2000 * (unit / legacyUnit)
                for dotsOnly in [true, false] where best == nil {
                    for (k, n) in nodes.enumerated() where n.dot || !dotsOnly {
                        let d = ((n.x - t.x) * (n.x - t.x) + (n.y - t.y) * (n.y - t.y)).squareRoot()
                        if d < distance { distance = d; best = k }
                    }
                }
                guard let best, nodes[best].name == nil, !used.contains(t.text) else { continue }
                (nodes[best].name, nodes[best].isNamed) = (t.text, true)
                used.insert(t.text)
                isName[i] = true
            }
            /// 编号的名字，跳过已经用掉的
            func names(_ prefix: String, _ count: Int) -> [String] {
                var i = 0
                return (0..<count).map { _ in
                    repeat { i += 1 } while used.contains(prefix + "\(i)")
                    used.insert(prefix + "\(i)")
                    return prefix + "\(i)"
                }
            }
            let unnamed = nodes.indices.filter { nodes[$0].name == nil }
            for (i, name) in zip(unnamed, names("P", unnamed.count)) {
                nodes[i].name = name
            }

            let ids = nodes.map { _ in newID().uuidString }
            func object(_ id: String, _ name: String, _ definition: String, _ style: String, _ label: String, hidden: Bool = false) -> String {
                "{\"id\":\"\(id)\",\"name\":\"\(escaped(name))\",\"definition\":{\(definition)},\"style\":\(style),\"label\":\(label),\"hidden\":\(hidden),\"locked\":false}"
            }
            func style(_ color: [UInt8], _ width: Double, dash: String = "solid", showDot: Bool = true) -> String {
                let c = [2, 1, 0, 3].map { number(Double(color[$0]) / 255) }
                return "{\"color\":{\"r\":\(c[0]),\"g\":\(c[1]),\"b\":\(c[2]),\"a\":\(c[3])},\"lineWidth\":\(number(width)),\"dash\":\"\(dash)\",\"pointSize\":4,"
                    + "\"fillOpacity\":0,\"marks\":0,\"showDot\":\(showDot),\"arrowSize\":1,\"pattern\":\"solid\"}"
            }
            /// 线宽换成 pt；线型：1 点线，其余的都算虚线
            func style(_ s: Stroke) -> String {
                style(s.color, Double(s.width) * 72.0 / 25.4 / 400.0, dash: s.dash == 0 ? "solid" : s.dash == 1 ? "dotted" : "dashed")
            }
            func label(_ visible: Bool) -> String { "{\"visible\":\(visible),\"offset\":{\"x\":6,\"y\":6},\"fontSize\":16,\"auto\":false}" }

            // 先是坐标轴、点，再依次是线段、圆、圆弧、文字
            var out: [String] = []
            let unit = axes?.unit ?? frames.first?.axes.unit ?? self.unit, ox = axes?.points[0].x ?? 0, oy = axes?.points[0].y ?? 0
            func plain(_ s: String) -> String { String(String.UnicodeScalarView(s.unicodeScalars.filter { !"\\{}".unicodeScalars.contains($0) })) }
            /// 间距是 π、分数时写够位数，和式子才对得上
            func step(_ a: Axes, _ i: Int) -> String { a.formulas[i].isEmpty ? number(a.steps[i]) : String(format: "%.14e", a.steps[i]) }
            /// 坐标轴的刻度、名字；画板的坐标系再加上范围
            func spec(_ a: Axes) -> String {
                "\"showGrid\":\(a.grid),\"showTicks\":\(a.ticks),\"showNumbers\":\(a.numbers),\"showArrows\":\(a.stroke.endArrow),"
                    + "\"tickStep\":\(step(a, 0)),\"yTickStep\":\(step(a, 1)),\"tickText\":\"\(escaped(a.formulas[0]))\",\"yTickText\":\"\(escaped(a.formulas[1]))\",\"ownSteps\":true,"
                    + "\"originLabel\":\"\(escaped(plain(a.names[0])))\",\"xLabel\":\"\(escaped(plain(a.names[1])))\",\"yLabel\":\"\(escaped(plain(a.names[2])))\","
                    + "\"showOrigin\":\(!a.names[0].isEmpty)"
            }
            if let a = axes {
                let spec = spec(a) + ",\"xFinite\":true,\"yFinite\":true,"
                    + "\"xMin\":\(number((a.points[1].x - ox) / unit)),\"xMax\":\(number((a.points[2].x - ox) / unit)),"
                    + "\"yMin\":\(number(-(a.points[2].y - oy) / unit)),\"yMax\":\(number(-(a.points[1].y - oy) / unit))"
                out.append(object(newID().uuidString, "axes", "\"axes\":{\"_0\":{\(spec)}}", style(a.stroke), label(false)))
            }
            let gridNames = names("grid", frames.count + grids.count)
            func grid(_ name: String, x: Double, y: Double, cell: (Double, Double), _ left: Int, _ right: Int, _ down: Int, _ up: Int, major: Int, shows: Bool, axes: String, _ stroke: Stroke) {
                let body = "\"origin\":{\"x\":\(number((x - ox) / unit)),\"y\":\(number(-(y - oy) / unit))},\"cell\":{\"x\":\(number(cell.0)),\"y\":\(number(cell.1))},"
                    + "\"left\":\(left),\"right\":\(right),\"down\":\(down),\"up\":\(up),\"showGrid\":\(shows),\"major\":\(major),\"axes\":{\(axes)}"
                out.append(object(newID().uuidString, name, "\"grid\":{\"_0\":{\(body)}}", style(stroke), label(false)))
            }
            for (f, name) in zip(frames, gridNames) {
                let a = f.axes, p = a.points, cx = a.steps[0] * unit, cy = a.steps[1] * unit
                func cells(_ length: Double, _ cell: Double) -> Int { Int(max(0, min(200, (length / cell + 0.2).rounded(.down)))) }
                grid(name, x: p[0].x, y: p[0].y, cell: (a.steps[0], a.steps[1]), cells(p[0].x - p[1].x, cx), cells(p[2].x - p[0].x, cx), cells(p[2].y - p[0].y, cy), cells(p[0].y - p[1].y, cy),
                     major: f.grid?.major ?? 0, shows: f.grid != nil, axes: spec(a), a.stroke)
            }
            for (g, name) in zip(grids, gridNames.dropFirst(frames.count)) {
                let nx = g.xs.count - 1, ny = g.ys.count - 1
                grid(name, x: g.xs[g.left], y: g.ys[ny - g.down], cell: ((g.xs[nx] - g.xs[0]) / Double(nx) / unit, (g.ys[ny] - g.ys[0]) / Double(ny) / unit),
                     g.left, nx - g.left, g.down, ny - g.down, major: g.major, shows: true, axes: "\"showXAxis\":false,\"showYAxis\":false,\"ownSteps\":true", g.stroke)
            }
            for (n, id) in zip(nodes, ids) {
                out.append(object(id, n.name ?? "", "\"freePoint\":{\"x\":\(number((n.x - ox) / unit)),\"y\":\(number(-(n.y - oy) / unit))}",
                                  style(n.color, 1.5, showDot: n.dot), label(n.isNamed), hidden: !n.isNamed && !n.dot))
            }
            let lineNames = names("s", segments.count), circleNames = names("c", circles.count), ellipseNames = names("e", ellipses.count)
            let arcNames = names("a", arcs.count), curveNames = names("k", curves.count), halfNames = names("h", halves.count)
            let others = texts.indices.filter { !isName[$0] }
            let textNames = names("t", others.count)
            for (s, name) in zip(segments, lineNames) {
                out.append(object(newID().uuidString, name, "\"lineThrough\":{\"a\":\"\(ids[s.a])\",\"b\":\"\(ids[s.b])\",\"kind\":\"\(s.isVector ? "vector" : "segment")\"}", style(s.stroke), label(false)))
            }
            for (c, name) in zip(circles, circleNames) {
                out.append(object(newID().uuidString, name, "\"circleRadius\":{\"center\":\"\(ids[c.center])\",\"radius\":\"\(number(c.radius / unit))\"}", style(c.stroke), label(false)))
            }
            for (e, name) in zip(ellipses, ellipseNames) {
                out.append(object(newID().uuidString, name, "\"ellipse\":{\"f1\":\"\(ids[e.f1])\",\"f2\":\"\(ids[e.f2])\",\"through\":\"\(ids[e.through])\"}", style(e.stroke), label(false)))
            }
            for (a, name) in zip(arcs, arcNames) {
                out.append(object(newID().uuidString, name, "\"arc\":{\"center\":\"\(ids[a.center])\",\"start\":\"\(ids[a.start])\",\"end\":\"\(ids[a.end])\",\"sector\":\(a.isSector)}",
                                  style(a.stroke), label(false)))
            }
            // 曲线照原样子写成一笔批注，能拖动、改颜色和粗细
            for (c, name) in zip(curves, curveNames) {
                let points = c.points.map { "{\"x\":\(number(($0.x - ox) / unit)),\"y\":\(number(-($0.y - oy) / unit))}" }.joined(separator: ",")
                out.append(object(newID().uuidString, name, "\"ink\":{\"_0\":{\"points\":[\(points)],\"highlighter\":false}}", style(c.stroke), label(false)))
            }
            for (h, name) in zip(halves, halfNames) {
                func term(_ c: Double, _ a: Double, _ b: Double) -> String { "(\(number(c)))+(\(number(a)))*cos(t)+(\(number(b)))*sin(t)" }
                let x = term((h.center.x - ox) / unit, h.right.x / unit, h.side.x / unit), y = term(-(h.center.y - oy) / unit, -h.right.y / unit, -h.side.y / unit)
                out.append(object(newID().uuidString, name, "\"parametric\":{\"x\":\"\(x)\",\"y\":\"\(y)\",\"tMin\":0,\"tMax\":3.141593}", style(h.stroke), label(false)))
            }
            for (i, name) in zip(others, textNames) {
                let t = texts[i]
                let latex = "\\text{" + plain(t.text) + "}"
                // 位置是字的正中，画板从左下角放起：按 16 号字往左、往下挪半个字框
                let left = number(-WsdDimensions.width(t.text) * 8 / 1481.7)
                out.append(object(newID().uuidString, name, "\"text\":{\"x\":\(number((t.x - ox) / unit)),\"y\":\(number(-(t.y - oy) / unit))}", style([0x29, 0x2e, 0x3d, 0xff], 1.5),
                                  "{\"visible\":true,\"offset\":{\"x\":\(left),\"y\":-6},\"fontSize\":16,\"auto\":false,\"text\":\"\(escaped(latex))\"}"))
            }
            return "{" + (axes == nil ? "" : "\"fixed\":true,") + "\"objects\":[" + out.joined(separator: ",") + "]}"
        }
    }

    private static func escaped(_ s: String) -> String {
        var out = String.UnicodeScalarView()
        for c in s.unicodeScalars {
            switch c {
            case "\\", "\"": out += ["\\", c]
            case "\n": out += ["\\", "n"]
            case "\r": out += ["\\", "r"]
            case "\t": out += ["\\", "t"]
            default: out.append(c)
            }
        }
        return String(out)
    }

    /// 和 .NET Framework 的 ToString("0.######") 相同：先取 15 位有效数字，再四舍五入到六位小数
    static func number(_ v: Double) -> String {
        guard v.isFinite else { return "NaN" }
        let parts = String(format: "%.14e", abs(v)).split(separator: "e")
        guard parts.count == 2, let exponent = Int(parts[1]) else { return "0" }
        var digits = parts[0].utf8.filter { $0 != 46 }.map { Int($0) - 48 }
        /// 小数点前有几位
        var point = exponent + 1
        if point < -6 { return "0" }
        if point < 0 { digits = [Int](repeating: 0, count: -point) + digits; point = 0 }
        let keep = point + 6
        if keep < digits.count {
            let up = digits[keep] >= 5
            digits.removeSubrange(keep...)
            if up {
                var i = keep - 1
                while i >= 0, digits[i] == 9 { digits[i] = 0; i -= 1 }
                if i >= 0 { digits[i] += 1 } else { digits.insert(1, at: 0); point += 1 }
            }
        }
        digits += [Int](repeating: 0, count: max(0, point - digits.count))
        let whole = digits[..<point].map(String.init).joined()
        var fraction = digits[point...]
        while fraction.last == 0 { fraction.removeLast() }
        let text = (whole.isEmpty ? "0" : whole) + (fraction.isEmpty ? "" : "." + fraction.map(String.init).joined())
        return v < 0 && text != "0" ? "-" + text : text
    }
}
