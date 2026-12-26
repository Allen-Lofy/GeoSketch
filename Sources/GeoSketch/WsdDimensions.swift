import Foundation

/// EE 的尺寸标注：横竖、角度、折线、序号、直径、半径、引线、接触关系、括号。
/// 算法照 EduEditor-mac-research 的 WsdDimensions.swift（读自 EE 2.0.8，和它导出的 PDF 逐点核对过），规则见 docs/EduEditor格式.md。
/// 和 windows/SdeDimensions.cs 一一对应，改一边要同时改另一边。
///
/// 样式表不在图形记录里，一律按 EE 默认的样式：文字沿着线、在线的上面，两头有箭头，挤在一起的箭头换成圆点。
struct WsdDimensions {
    typealias Point = WsdRecords.Point

    struct Item {
        var text = ""
        /// 手动挪过的文字放在哪里，没挪过为 0；标到哪一点，角度标注是（角度，离圆心多远）
        var place: Point = (0, 0), end: Point = (0, 0)
        /// 角度标注：从起角顺时针到终角
        var isForward = false
        /// 从终点再往外标的，各在自己的一层
        var children: [Item] = []
        /// 标注线在哪一层：第一项是位置，其余相对第一项
        var level = 0.0
        /// 同一层接着往后标的
        var next: [Item] = []
    }
    /// 文件里的内容。角度标注的 angle、radius 是起点的方向和离圆心多远
    struct Content { var angle = 0.0, radius = 0.0, items: [Item] = [], texts: [String] = [] }

    /// 折线，两头有没有箭头
    var strokes: [(points: [Point], start: Bool, end: Bool)] = []
    /// 弧：圆心、半径、起角、顺时针转多少
    var arcs: [(center: Point, radius: Double, from: Double, sweep: Double)] = []
    /// 椭圆：中心、横竖两个半径；三次曲线；圆点；三倍粗的线
    var rounds: [(center: Point, rx: Double, ry: Double)] = [], curves: [[Point]] = [], dots: [Point] = [], bars: [[Point]] = []
    /// 文字的正中在 at；side 不为 0 时在那个方向上避开一条线，at 是线上的点
    var labels: [(text: String, at: Point, side: Point)] = []

    static let lineWidth: Int32 = 40
    // 画法里的固定数
    private static let size = 1481.7, room = 1200.0, gap = 0.4 * size, slack = 0.2 * size, stub = 0.25 * size, head = 780.0
    private static let spacing = 1600.0, sideGap = 252.0, overhang = 500.0
    /// 文字中心离线多远
    static let away = 760.0

    init?(_ kind: Int, _ p: [Point], _ n: [Double], _ d: Content) {
        switch kind {
        case 0x8001:
            guard let start = p.first, let first = d.items.first else { return nil }
            let levels = Self.levels(d.items, first.level)
            side(start, levels)
            for (item, y) in zip(d.items, levels) { row(item, from: start.x, at: y, base: first.level) }
        case 0x8002:
            guard let c = p.first, let first = d.items.first else { return nil }
            let levels = Self.levels(d.items, first.level).enumerated().map { $0.offset == 0 ? $0.element : max($0.element, 400) }
            guard levels.allSatisfy({ $0 > 1 }) else { return nil }
            spoke(c, d.angle, d.radius, levels)
            for (item, r) in zip(d.items, levels) { arcRow(item, c, from: d.angle, radius: r, base: first.level) }
        case 0x8003, 0x8103:
            // 文字写在折线的第几段上
            let k = Int(n.first ?? 0)
            guard k + 1 < p.count, let text = d.texts.first else { return nil }
            let a = p[k], b = p[k + 1], length = hypot(b.x - a.x, b.y - a.y)
            guard length > 0 else { return nil }
            label(text, ((a.x + b.x) / 2, (a.y + b.y) / 2), above: atan2(b.y - a.y, b.x - a.x))
            strokes.append((p, true, true))
        case 0x8004: number(p, d, Int(n.first ?? 0))
        case 0x8006, 0x8007: round(d, n, isDiameter: kind == 0x8006)
        case 0x8008, 0x8009: leader(p, d)
        case 0x800a, 0x800d: relation(d, n, hasBar: kind == 0x800d)
        case 0x800b: brace(p, d, n)
        default: return nil
        }
    }

    /// 文字多宽，按五号字估
    static func width(_ text: String) -> Double { text.utf16.reduce(0) { $0 + ($1 >= 0x2e80 ? size : $1 == 0x2e || $1 == 0x2c ? 370 : $1 == 0xb0 ? 590 : 740) } }

    private static func isFlipped(_ angle: Double) -> Bool {
        let d = (angle * 180 / .pi).truncatingRemainder(dividingBy: 360), v = d < 0 ? d + 360 : d
        return v >= 90 - 1e-3 && v < 270 - 1e-3
    }

    private mutating func label(_ text: String, _ at: Point, _ side: Point = (0, 0)) {
        if !text.isEmpty { labels.append((text, at, side)) }
    }
    /// 沿着 angle 方向写在线的上面；倒过来的一侧换到另一边
    private mutating func label(_ text: String, _ at: Point, above angle: Double) {
        let k: Double = Self.isFlipped(angle) ? 1 : -1
        label(text, at, (-sin(angle) * k, cos(angle) * k))
    }

    /// 各层的位置：第一项以外的按间隔取整，从第一项数起
    private static func levels(_ items: [Item], _ base: Double) -> [Double] { items.enumerated().map { $0.offset == 0 ? base : level($0.element.level, base) } }
    private static func level(_ value: Double, _ base: Double) -> Double {
        let steps = (abs(value) / spacing).rounded() * spacing
        return value < 0 ? base - steps : base + steps
    }

    /// 界线从标注的点外一点画到最远一层标注线外一点；点就在标注线旁边时两头都画出去
    private static func span(_ point: Double, _ levels: [Double]) -> (Double, Double) {
        var low = (levels.min() ?? point) - overhang, high = (levels.max() ?? point) + overhang
        if point > high { high = point - sideGap } else if point < low { low = point + sideGap }
        return (low, high)
    }
    private mutating func side(_ p: Point, _ levels: [Double]) {
        let (low, high) = Self.span(p.y, levels)
        strokes.append(([(p.x, low), (p.x, high)], false, false))
    }
    private mutating func spoke(_ c: Point, _ angle: Double, _ r: Double, _ levels: [Double]) {
        let (low, high) = Self.span(r, levels)
        strokes.append(([Self.polar(c, angle, max(low, 0)), Self.polar(c, angle, high)], false, false))
    }

    /// 放不下时，箭头和文字哪个移到外面去
    private static func overflow(text: Double, arrows: Double, room: Double) -> (text: Bool, arrows: Bool) {
        guard text + arrows > room else { return (false, false) }
        if text > room || arrows > room { return (text > room, arrows > room) }
        return arrows >= text ? (true, false) : (false, true)
    }

    // MARK: 横竖标注

    private mutating func row(_ item: Item, from x0: Double, at y: Double, base: Double) {
        let chain = [item] + item.next
        var x = x0
        for (i, one) in chain.enumerated() {
            let levels = one.children.map { Self.level($0.level, base) }
            side(one.end, [y] + levels)
            span(one, from: x, at: y, isFirst: i == 0, isLast: i == chain.count - 1)
            for (child, at) in zip(one.children, levels) { row(child, from: one.end.x, at: at, base: base) }
            x = one.end.x
        }
    }

    private mutating func span(_ item: Item, from x0: Double, at y: Double, isFirst: Bool, isLast: Bool) {
        let x1 = item.end.x, way: Double = x1 < x0 ? -1 : 1, text = Self.width(item.text), mid = (x0 + x1) / 2, isAbove = y < item.end.y
        let (isTextOut, isArrowOut) = Self.overflow(text: text, arrows: 2 * Self.room, room: abs(x1 - x0) - Self.slack)
        var tail = Self.room + Self.gap
        if isTextOut, !isFirst, !isLast {
            // 接在中间的一段两边都没有空位，文字用引线拉出去
            let at: Point = item.place.x != 0 || item.place.y != 0 ? item.place : (mid + text / 2 + Self.size, y + (isAbove ? -1.5 : 1.5) * Self.size)
            let near: Double = at.x < mid ? 1 : -1, edge = at.x + near * text / 2
            strokes.append(([(mid, y), (edge + near * Self.size / 2, at.y), (edge, at.y)], false, false))
            label(item.text, at)
        } else if isTextOut {
            let far = text / 2 + Self.gap + (isArrowOut ? Self.room : 0)
            label(item.text, (isLast ? x1 + way * far : x0 - way * far, y), (0, -1))
            if isArrowOut { tail += text }
        } else {
            label(item.text, (mid, y), (0, -1))
        }
        strokes.append(([(x0, y), (x1, y)], !isArrowOut, !isArrowOut))
        guard isArrowOut else { return }
        // 接着标的地方两边的箭头会挤在一起，换成圆点
        for (x, way, isFree, isLong) in [(x0, -way, isFirst, isTextOut && isFirst && !isLast), (x1, way, isLast, isTextOut && isLast)] {
            if isFree { strokes.append(([(x, y), (x + way * (isLong ? tail : Self.room + Self.gap), y)], true, false)) } else { dots.append((x, y)) }
        }
    }

    // MARK: 角度标注

    private static func polar(_ c: Point, _ a: Double, _ r: Double) -> Point { (c.x + r * sin(a), c.y - r * cos(a)) }

    private mutating func arcRow(_ item: Item, _ c: Point, from start: Double, radius r: Double, base: Double) {
        let chain = [item] + item.next
        var a = start
        for (i, one) in chain.enumerated() {
            let levels = one.children.map { max(Self.level($0.level, base), 400) }
            spoke(c, one.end.x, one.end.y, [r] + levels)
            arcSpan(one, c, from: a, radius: r, isFirst: i == 0, isLast: i == chain.count - 1)
            for (child, at) in zip(one.children, levels) { arcRow(child, c, from: one.end.x, radius: at, base: base) }
            a = one.end.x
        }
    }

    private mutating func arcSpan(_ item: Item, _ c: Point, from a0: Double, radius r: Double, isFirst: Bool, isLast: Bool) {
        let a1 = item.end.x, text = Self.width(item.text), room = Self.room
        // 总是顺时针从 low 画到 high
        var low = item.isForward ? a0 : a1
        let high = item.isForward ? a1 : a0
        guard abs(low) < 1000, abs(high) < 1000 else { return }
        while low > high { low -= 2 * .pi }
        let chord = 2 * asin(min(text / 2 / r, 1)), turn: Double = item.isForward ? 1 : -1, center = (low + high) / 2
        let (isTextOut, isArrowOut) = Self.overflow(text: chord + 0.6 * room / r, arrows: 2 * room / r, room: high - low)
        /// 弧的一头沿切线往外多远
        func beyond(_ a: Double, _ way: Double, _ d: Double) -> Point { let p = Self.polar(c, a, r); return (p.x + way * d * cos(a), p.y + way * d * sin(a)) }
        if isTextOut, isFirst || isLast {
            let a = isLast ? a1 : a0, way = isLast ? turn : -turn, reach = isArrowOut ? room * 4 / 3 : room / 2
            if !isArrowOut { strokes.append(([Self.polar(c, a, r), beyond(a, way, reach)], false, false)) }
            label(item.text, beyond(a, way, reach + text / 2 + 40))
        } else if isTextOut {
            label(item.text, Self.polar(c, center, r + 1.5 * Self.size))
        } else {
            // 竖着写容易倒过来的那一侧，文字放到弧的里面
            let k: Double = Self.isFlipped(center) && center >= 0 ? -1 : 1
            label(item.text, Self.polar(c, center, r), (sin(center) * k, -cos(center) * k))
        }
        if high > low { arcs.append((c, r, low, high - low)) }
        for (a, way, isFree) in [(a0, -turn, isFirst), (a1, turn, isLast)] {
            if !isArrowOut { strokes.append(([Self.polar(c, a, r), Self.polar(c, a - way * Self.head / r, r)], true, false)); continue }
            if isFree { strokes.append(([Self.polar(c, a, r), beyond(a, way, room * 4 / 3)], true, false)) } else { dots.append(Self.polar(c, a, r)) }
        }
    }

    // MARK: 直径和半径

    /// n：圆心、半径、文字离圆心多远、方向
    private mutating func round(_ d: Content, _ n: [Double], isDiameter: Bool) {
        guard n.count == 5, let text = d.texts.first else { return }
        let r = n[2], reach = n[3], a = n[4], width = Self.width(text), need = Self.room + Self.stub
        /// 沿着线离圆心多远
        func at(_ x: Double) -> Point { (n[0] + x * cos(a), n[1] + x * sin(a)) }
        // 文字在圆外时线接着画出去；放不下箭头时箭头从外面指进来
        let isOut = reach >= r, isTight = isOut ? need > r : r - reach < need
        let tail = isOut ? (isTight ? max(reach, r + need) : reach) + width : r + need, near = isDiameter ? -r : isOut ? 0 : min(reach - width, 0)
        if isTight {
            strokes.append(([at(tail), at(r)], false, true))
            strokes.append(([at(r), at(near)], false, false))
            if isDiameter { strokes.append(([at(-r - need), at(-r)], false, true)) }
        } else {
            strokes.append(([at(near), at(r)], isDiameter, true))
            if isOut { strokes.append(([at(r), at(tail)], false, false)) }
        }
        label(text, at((isOut ? tail : reach) - width / 2), above: a)
    }

    // MARK: 引线、序号、括号

    /// 尖、拐点、末端。拐点以后横着或竖着写，线不够长就加长
    private mutating func leader(_ p: [Point], _ d: Content) {
        guard p.count > 2 else { if p.count == 2 { strokes.append((p, true, false)) }; return }
        let elbow = p[p.count - 2], end = p[p.count - 1], dx = end.x - elbow.x, dy = end.y - elbow.y, isFlat = abs(dx) >= abs(dy)
        let u: Point = isFlat ? (dx < 0 ? -1 : 1, 0) : (0, dy < 0 ? -1 : 1), length = max(abs(dx), abs(dy)), k: Double = u.x < 0 || u.y > 0 ? 1 : -1
        var reach = d.texts.isEmpty ? length : 0
        for (i, text) in d.texts.prefix(2).enumerated() {
            let room = Self.width(text) + Self.stub, x = max(room / 2 + Self.stub, length - room / 2), side = i == 0 ? k : -k
            label(text, (elbow.x + u.x * x, elbow.y + u.y * x), (-u.y * side, u.x * side))
            reach = max(reach, x + room / 2)
        }
        strokes.append((p.dropLast() + [(elbow.x + u.x * reach, elbow.y + u.y * reach)], true, false))
    }

    /// 序号：0 短横线、1 长横线，2 大圆圈、3 小圆圈
    private mutating func number(_ p: [Point], _ d: Content, _ kind: Int) {
        guard p.count > 1, let text = d.texts.first else { return }
        let h = Self.size, width = Self.width(text), elbow = p[p.count - 1], before = p[p.count - 2], way: Double = elbow.x < before.x ? -1 : 1
        if kind & 2 == 0 {
            label(text, (elbow.x + way * (Self.stub + width / 2), elbow.y), (0, -1))
            strokes.append((p + [(elbow.x + way * (width + (kind & 1 == 0 ? h / 12 : h / 2)), elbow.y)], true, false))
            return
        }
        let tall = kind & 1 == 0 ? max(0.811 * h, width / 2 + h / 16) : h / 2, length = hypot(before.x - elbow.x, before.y - elbow.y)
        label(text, elbow)
        rounds.append((elbow, max(tall, width / 2 + h / 16), tall))
        guard length > tall else { return }
        let v = tall / length
        strokes.append((p.dropLast() + [(elbow.x + (before.x - elbow.x) * v, elbow.y + (before.y - elbow.y) * v)], true, false))
    }

    /// 圆圈里写着接触关系，下面一条线指着接触的地方。n：方向、指着的点
    private mutating func relation(_ d: Content, _ n: [Double], hasBar: Bool) {
        guard n.count == 3, let text = d.texts.first else { return }
        let r = max(0.706 * Self.size, hypot(Self.width(text) / 2, 0.572 * Self.size))
        func at(_ x: Double, _ y: Double) -> Point { (n[1] + x * cos(n[0]) - y * sin(n[0]), n[2] + x * sin(n[0]) + y * cos(n[0])) }
        label(text, at(0, -2.8 * r))
        rounds.append((at(0, -2.8 * r), r, r))
        strokes.append(([at(0, hasBar ? -0.4 * r : 0), at(0, -1.8 * r)], !hasBar, false))
        if hasBar { bars.append([at(-r, -0.4 * r), at(r, -0.4 * r)]) }
    }

    /// 花括号朝 n[0] 那一侧凸出去
    private mutating func brace(_ p: [Point], _ d: Content, _ n: [Double]) {
        guard p.count > 1, n.count == 2 else { return }
        let a = p[0], length = p[1].x - a.x, h = n[0], mid = a.x + length / 2, sign: Double = h < 0 ? -1 : 1
        guard length != 0 else { return }
        // 离点五分之二，肩五分之二，尖五分之一；太窄时肩和尖一起变窄
        var shoulder = abs(h) * 0.4, point = abs(h) * 0.2
        if abs(length) < abs(h) { (shoulder, point) = (0, 0) } else if abs(length) < 2 * abs(h) { let k = abs(length) / (2 * abs(h)); shoulder *= k; point *= k }
        let near = a.y + 0.4 * h, far = near + 0.4 * h, way: Double = length < 0 ? -1 : 1, bend = 0.5523
        for (x0, way) in [(a.x, way), (p[1].x, -way)] {
            let k = shoulder * bend, x1 = x0 + way * shoulder, y0 = far - sign * shoulder
            func flat(_ a: Point, _ b: Point) -> [Point] { (1...3).map { let v = Double($0) / 3; return (a.x + (b.x - a.x) * v, a.y + (b.y - a.y) * v) } }
            var half: [Point] = [(x0, near)] + flat((x0, near), (x0, y0))
            half += [(x0, y0 + sign * k), (x1 - way * k, far), (x1, far)]
            half += flat((x1, far), (mid - way * point, far)) + flat((mid - way * point, far), (mid, a.y + h))
            curves.append(half)
        }
        if let text = d.texts.first { label(text, (mid, a.y + h), (0, sign)) }
    }
}
