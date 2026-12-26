import Foundation

/// EE 的数轴、刻度、弹簧这类图形：由几个点和几个参数算出一批线。
/// 画法都是把参数各不相同的图形放进 EE 2.0.8，照它导出的 PDF 量的，规则见 docs/EduEditor格式.md。
/// 和 windows/SdeMarks.cs 一一对应，改一边要同时改另一边。
struct WsdMarks {
    typealias Point = WsdRecords.Point

    /// 折线；三次曲线（起点，然后每段三个点）
    var lines: [[Point]] = [], curves: [[Point]] = []
    /// 两端按图形的箭头画的线，从起点到终点
    var arrows: [[Point]] = []
    /// 圆弧：圆心、起点、终点，顺时针；圆
    var arcs: [(center: Point, start: Point, end: Point)] = [], circles: [(center: Point, radius: Double)] = []
    /// 刻度文字：写什么、对着哪一点、0 居中 1 从这一点开始 2 到这一点为止
    var labels: [(text: String, at: Point, align: Int)] = []

    init?(_ kind: Int, _ p: [Point], _ n: [Double], _ flag: Int) {
        func pt(_ x: Double, _ y: Double) -> Point { (x, y) }
        switch kind {
        case 0x5001...0x5003:
            // 第一个点是原点；后面两个是范围，横向从左到右，纵向从下到上（箭头在第二个点的高度）
            guard p.count > (kind == 0x5001 ? 2 : 1), n.count == 2 else { return nil }
            let o = p[0], (left, right) = kind == 0x5001 ? (p[1].x, p[2].x) : (p[1].x, p[1].y)
            arrows.append([pt(left, o.y), pt(right, o.y)])
            for t in Self.ticks(from: left, to: right, at: o.x, step: n[1], style: flag, room: 2000) {
                lines.append([pt(t.at, o.y - Self.up(flag, n[0] * t.part)), pt(t.at, o.y + Self.down(flag, n[0] * t.part))])
            }
            guard kind == 0x5001 else { return }
            arrows.append([pt(o.x, p[2].y), pt(o.x, p[1].y)])
            for t in Self.ticks(from: p[1].y, to: p[2].y, at: o.y, step: n[1], style: flag, room: 2000) {
                lines.append([pt(o.x - Self.down(flag, n[0] * t.part), t.at), pt(o.x + Self.up(flag, n[0] * t.part), t.at)])
            }
        case 0x6007:
            guard p.count > 1, n.count == 2 else { return nil }
            for t in Self.ticks(from: p[1].x, to: p[1].y, at: p[0].x, step: n[1], style: flag, room: 0) {
                lines.append([pt(t.at, p[0].y - Self.up(flag, n[0] * t.part)), pt(t.at, p[0].y + Self.down(flag, n[0] * t.part))])
            }
        case 0x6009:
            guard p.count > 2, n.count == 2 else { return nil }
            guard let c = Self.center(p[0], p[1], p[2]) else { lines.append([p[0], p[2]]); return }
            let r = hypot(p[0].x - c.x, p[0].y - c.y), (start, sweep) = Self.span(p, c)
            func at(_ a: Double, _ r: Double) -> Point { pt(c.x + r * sin(start + a), c.y - r * cos(start + a)) }
            for t in Self.ticks(from: 0, to: sweep * 180 / .pi, at: 0, step: n[1] / 10, style: flag, room: 0) {
                lines.append([at(t.at * .pi / 180, r - Self.down(flag, n[0] * t.part)), at(t.at * .pi / 180, r + Self.up(flag, n[0] * t.part))])
            }
            if flag & 3 == 0 { curves.append(Self.arc(c, r, from: start, sweep: sweep)) }
        case 0x600a, 0x600b:
            guard p.count > 1, n.count == 4, n[1] > 0 else { return nil }
            let isUpright = kind == 0x600b, o = isUpright ? p[0].y : p[0].x
            // 小数位数看一格增加多少，多出来的舍去
            let places = n[3].truncatingRemainder(dividingBy: 100) == 0 ? 1.0 : n[3].truncatingRemainder(dividingBy: 10) == 0 ? 10 : 100
            for t in Self.ticks(from: p[1].x, to: p[1].y, at: o, step: n[1], style: 1, room: 0) {
                let count = ((t.at - o) / (10 * n[1])).rounded() * (isUpright ? -1 : 1), value = ((n[2] + count * n[3]) / 100 * places).rounded(.towardZero) / places
                let text = value == value.rounded() ? String(Int(value)) : String(value)
                labels.append((text.replacingOccurrences(of: "-", with: "−"), isUpright ? pt(p[0].x, t.at) : pt(t.at, p[0].y), flag & 3))
            }
        case 0x5004:
            // 光线：每一段分成几小段。平常箭头只画在分出来的点上，一个也不分时画在拐点上；最高位为 1 时每一小段的末尾都画
            guard p.count > 1 else { return nil }
            let count = flag & 0x7f + 1, isEvery = flag & 0x80 != 0, q = [p[0]] + zip(p, p.dropFirst()).flatMap { a, b in
                (1...count).map { let v = Double($0) / Double(count); return pt(a.x + (b.x - a.x) * v, a.y + (b.y - a.y) * v) }
            }
            for i in 1..<q.count {
                let has = isEvery || i < q.count - 1 && (count == 1 || i % count != 0)
                if has { arrows.append([q[i - 1], q[i]]) } else { lines.append([q[i - 1], q[i]]) }
            }
        case 0x5005:
            // 发散体：从圆周指向圆心，画到里圈为止
            guard let c = p.last, n.count == 5 else { return nil }
            let isFull = abs(n[1] - n[2]) < 1e-4, sign: Double = flag & 1 != 0 ? 1 : -1, count = Int(n[3])
            let step = Self.turn(sign * (n[2] - n[1]), over: 1e-4) / Double(isFull ? max(count, 1) : max(count - 1, 1))
            for i in 0..<count {
                let a = n[1] + sign * Double(i) * step
                arrows.append([n[0], n[4]].map { pt(c.x + $0 * sin(a), c.y - $0 * cos(a)) })
            }
        case 0x410b, 0x410c, 0x410d, 0x6005:
            guard p.count > 1, let size = n.first else { return nil }
            let a = p[0], b = p[1], length = hypot(b.x - a.x, b.y - a.y)
            guard length > 1 else { return nil }
            let u = pt((b.x - a.x) / length, (b.y - a.y) / length)
            /// 沿着线走多远、向右手边偏多少
            func at(_ x: Double, _ y: Double) -> Point { pt(a.x + u.x * x - u.y * y, a.y + u.y * x + u.x * y) }
            if kind == 0x6005 {
                guard size > 10 else { return nil }
                lines.append([a, b])
                for x in stride(from: size, through: length, by: size) { lines.append([at(x, 0), at(x - size, size)]) }
                return
            }
            let lead = min(n[1], length / 2), span = length - 2 * lead
            if kind == 0x410b {
                let count = 2 * Int(n[2]), step = span / Double(max(count, 1)), side: Double = lead > 0 ? 1 : -1
                var path = lead > 0 ? [a, at(lead, 0)] : [a]
                for i in 0..<count { path.append(at(lead + (Double(i) + 0.5) * step, (i % 2 == 0 ? side : -side) * size)) }
                lines.append(path + (lead > 0 ? [at(length - lead, 0), b] : [b]))
                return
            }
            if lead > 0 { lines += [[a, at(lead, 0)], [at(length - lead, 0), b]] }
            // 曲线两个控制点的高是给定高度的 1.37 倍
            var path = [at(lead, 0)], x = lead
            func hump(_ width: Double, _ y: Double) { path += [at(x, y), at(x + width, y), at(x + width, 0)]; x += width }
            if kind == 0x410c {
                let count = Int(n[2]), back = span / Double(2 * count + 3)
                for i in 0...count {
                    hump(3 * back, 1.37 * size)
                    if i < count { hump(-back, -0.685 * size) }
                }
            } else {
                guard size > 10 else { return nil }
                let count = max(Int(span / (2 * size)), 1)
                for _ in 0..<min(count, 1000) { hump(span / Double(count), -1.37 * size) }
            }
            curves.append(path)
        case 0x4c0e:
            guard p.count > 1 else { return nil }
            lines.append(p)
        case 0x6010:
            // 化学键：标志的低 5 位是哪一种，0x20 换一头画，0x40 是以这两点为一边的环；数是粗细
            guard p.count > 1, let d = n.first else { return nil }
            let isBack = flag & 0x20 != 0, a = isBack ? p[1] : p[0], b = isBack ? p[0] : p[1]
            if flag & 0x40 != 0 {
                // 边数是低 4 位加 3，没有七边形
                let count = flag & 0xf == 4 ? 6 : flag & 0xf + 3, turn = -2 * .pi / Double(count)
                var ring = [a, b], step = pt(b.x - a.x, b.y - a.y)
                for _ in 2..<count {
                    step = pt(step.x * cos(turn) - step.y * sin(turn), step.x * sin(turn) + step.y * cos(turn))
                    ring.append(pt(ring[ring.count - 1].x + step.x, ring[ring.count - 1].y + step.y))
                }
                lines.append(ring + [a])
                return
            }
            let length = hypot(b.x - a.x, b.y - a.y)
            guard length > 1, d > 0 else { return nil }
            let u = pt((b.x - a.x) / length, (b.y - a.y) / length)
            // 沿着键走多远、向右手边偏几份
            func at(_ along: Double, _ side: Double) -> Point { pt(a.x + u.x * along - u.y * side * d, a.y + u.y * along + u.x * side * d) }
            let count = min(Int(length / (8 * d)), 1000)
            let kind = flag & 0x1f
            switch kind {
            case 1, 4, 5: lines = [-5, 5].map { [at(0, $0), at(length, $0)] }
            case 2: lines = [-8, 0, 8].map { [at(0, $0), at(length, $0)] }
            case 3: lines = [-12, -4, 4, 12].map { [at(0, $0), at(length, $0)] }
            case 7: lines = [[at(0, -5), at(length, -5), at(length, 5), at(0, 5), at(0, -5)]]
            case 9, 15:
                // 虚楔形键：15 从窄到宽
                for i in 0...count {
                    let half = kind == 9 ? 8 : 8 * Double(i + 1) / Double(count + 1)
                    lines.append([at(Double(i) * 8 * d, -half), at(Double(i) * 8 * d, half)])
                }
            case 10:
                var wave = [at(0, 0)]
                for i in 0..<count {
                    let x = Double(i) * 8 * d, side = i % 2 == 0 ? -5.34 : 5.34
                    wave += [at(x + 2.67 * d, side), at(x + 5.33 * d, side), at(x + 8 * d, 0)]
                }
                curves = [wave]
            case 8: lines = [[at(0, -15), at(length, -15)], [at(0, -5), at(length, -5), at(length, 5), at(0, 5), at(0, -5)]]
            case 11, 16:
                // 中间一个向外开口的方框
                let far = length / 2 + (kind == 11 ? 0 : 9.33 * d), near = far - 18.66 * d
                lines = [[at(0, 0), at(length, 0)], [at(near, -28), at(far, -28), at(far, 28), at(near, 28)]]
            case 17: lines = [[at(0, 0), at(length, 0)], [at(5 * d, -10), at(length - 5 * d, -10)]]
            case 13, 14: lines = [[at(0, 0), at(length + 5 * d / 3, -5), at(length + 5 * d / 3, 5), at(0, 0)]]
            default: lines = [[at(0, 0), at(length, 0)]]
            }
        case 0x6002:
            guard p.count > 1 else { return nil }
            let (a, b) = (p[0], p[1]), columns = max(flag & 0xff, 1), rows = max(flag >> 8, 1)
            for i in 0...columns { let x = a.x + (b.x - a.x) * Double(i) / Double(columns); lines.append([pt(x, a.y), pt(x, b.y)]) }
            for i in 0...rows { let y = a.y + (b.y - a.y) * Double(i) / Double(rows); lines.append([pt(a.x, y), pt(b.x, y)]) }
        case 0x6004:
            // 分段线：第一点的高度上一条横线，每一点一条短竖线
            guard p.count > 1, let size = n.first else { return nil }
            lines = [[pt(min(p[0].x, p[1].x), p[0].y), pt(max(p[0].x, p[1].x), p[0].y)]] + p.map { [pt($0.x, p[0].y), pt($0.x, p[0].y - size)] }
        case 0x600e:
            guard let hip = p.first, n.count == 28, n[1] > 0 else { return nil }
            person(hip, bits: Int(n[0]) >> 24 & 3, unit: n[1] / 2600, angles: Array(n[2..<15]), lengths: Array(n[15...]))
        case 0x4705:
            guard p.count > 1, let radius = n.first else { return nil }
            ribbon(p, radius: radius, half: 0)
        case 0x4489:
            guard p.count > 1, n.count == 2, n[1] > 0 else { return nil }
            ribbon(p, radius: n[0], half: n[1] / 2)
        case 0x4488:
            guard p.count > 1, let size = n.first, size > 0 else { return nil }
            let q = Self.wall(p, half: size / 2)
            lines.append(q + [q[0]])
        default: return nil
        }
    }

    /// 火柴人：从胯开始一节一节接上去，每一节的方向是一路上角度的和（从正上方顺时针）
    private mutating func person(_ hip: Point, bits: Int, unit: Double, angles: [Double], lengths: [Double]) {
        // 腰、肩、头，两条手臂，两条腿，两只脚各接在哪一节后面
        let parents = [0, 0, 1, 2, 2, 4, 2, 6, 0, 8, 0, 10, 9, 11]
        var joints = [hip], turns = [0.0]
        for i in 1..<14 {
            let turn = turns[parents[i]] + angles[i - 1], from = joints[parents[i]], d = lengths[i - 1] * unit
            turns.append(turn)
            joints.append((x: from.x + d * sin(turn), y: from.y - d * cos(turn)))
        }
        func mix(_ a: Point, _ b: Point, _ v: Double) -> Point { (x: a.x + (b.x - a.x) * v, y: a.y + (b.y - a.y) * v) }
        // 脖子比肩高出一点，头从那里接起
        let waist = joints[1], shoulder = joints[2], torso = max(hypot(shoulder.x - waist.x, shoulder.y - waist.y), 1), neck = mix(waist, shoulder, 1 + 100 * unit / torso)
        let top = (x: neck.x + joints[3].x - shoulder.x, y: neck.y + joints[3].y - shoulder.y)
        circles.append((mix(neck, top, 0.5), lengths[2] * unit / 2))
        curves.append([hip, waist, waist, neck])
        for i in [4, 6, 8, 10] {
            let a = joints[parents[i]], elbow = joints[i], b = joints[i + 1]
            switch bits {
            case 0: lines.append([a, elbow, b])
            case 3: curves.append([a, elbow, elbow, b])
            default:
                // 靠近关节的一段弯过去：1 弯得少，2 弯得多
                let v = bits == 1 ? 0.7 : 0.5, from = mix(a, elbow, v), to = mix(b, elbow, v)
                lines += [[a, from], [to, b]]
                curves.append([from, elbow, elbow, to])
            }
        }
        lines += [[joints[9], joints[12]], [joints[11], joints[13]]]
    }

    /// 转角换成圆弧的折线；half 不为 0 时是两侧各偏这么多的一条带子（圆角线和导管）。
    /// 半径是夹角 90° 时的，别的角度按比例折算，导管折算的是内侧
    private mutating func ribbon(_ p: [Point], radius: Double, half: Double) {
        typealias Corner = (at: Point, u: Point, v: Point, turn: Double, radius: Double?)
        func far(_ a: Point, _ b: Point) -> Double { hypot(b.x - a.x, b.y - a.y) }
        func unit(_ a: Point, _ b: Point) -> Point { let d = max(far(a, b), 1e-6); return ((b.x - a.x) / d, (b.y - a.y) / d) }
        /// 沿着 u 走多远、向右手边偏多少
        func move(_ a: Point, _ u: Point, _ along: Double, _ side: Double) -> Point { (a.x + u.x * along - u.y * side, a.y + u.y * along + u.x * side) }
        let last = p[p.count - 1], isRound = half == 0 && p.count > 3 && p[0] == last, inner = max(radius - half, 0)
        var corners: [Corner] = [], from = p[0]
        for i in 1..<(isRound ? p.count : max(p.count - 1, 1)) {
            let c = p[i], next = p[i + 1 < p.count ? i + 1 : 1], u = unit(from, c), v = unit(c, next)
            let turn = atan2(u.x * v.y - u.y * v.x, u.x * v.x + u.y * v.y), r = half + inner * (.pi - abs(turn)) / (.pi / 2), reach = r * tan(abs(turn) / 2)
            guard far(from, c) > 0, far(c, next) > 0 else { continue }
            // 圆弧放不下时 EE 不弯：线直接略过这一点，带子在这里断成尖角
            if abs(turn) < 1e-3 || reach > far(from, c) || reach > far(from, next) {
                if half > 0 { corners.append((c, u, v, turn, nil)); from = c }
                continue
            }
            corners.append((c, u, v, turn, r))
            from = move(c, v, reach, 0)
        }
        var first: Point?, here: Point = (0, 0)
        func to(_ q: Point, _ me: inout Self) {
            if first == nil { first = q } else if far(here, q) > 1 { me.lines.append([here, q]) }
            here = q
        }
        /// 沿着折线走一遍，往左手边偏 half。回头走的时候 isBack，断开的地方仍按去的方向偏
        func side(_ a: Point, _ b: Point, _ start: Point, _ end: Point, _ corners: [Corner], isBack: Bool, _ me: inout Self) {
            if !isRound { to(move(a, start, 0, -half), &me) }
            for c in corners {
                guard let r = c.radius else { to(move(c.at, isBack ? c.v : c.u, 0, -half), &me); continue }
                let reach = r * tan(abs(c.turn) / 2), a = move(c.at, c.u, -reach, -half), b = move(c.at, c.v, reach, -half)
                to(a, &me)
                let center = move(c.at, c.u, -reach, c.turn > 0 ? r : -r)
                if far(a, b) > 1 { me.arcs.append(c.turn > 0 ? (center, a, b) : (center, b, a)) }
                here = b
            }
            if !isRound { to(move(b, end, 0, -half), &me) }
        }
        let start = unit(p[0], p[1]), end = unit(from, last)
        side(p[0], last, start, end, corners, isBack: false, &self)
        if half > 0 {
            func minus(_ u: Point) -> Point { (-u.x, -u.y) }
            side(last, p[0], minus(unit(p[p.count - 2], last)), minus(start), corners.reversed().map { ($0.at, minus($0.v), minus($0.u), -$0.turn, $0.radius) }, isBack: true, &self)
        }
        if half > 0 || isRound, let first { to(first, &self) }
    }

    /// 墙的轮廓。每一段只算横的或竖的，转角往两个方向各让半个厚度，斜的墙两头也是平的；和前一段同方向的点略过
    private static func wall(_ p: [Point], half: Double) -> [Point] {
        func way(_ a: Point, _ b: Point) -> Point { abs(b.x - a.x) > abs(b.y - a.y) ? (b.x < a.x ? -1 : 1, 0) : (0, b.y < a.y ? -1 : 1) }
        var one: [Point] = [], other: [Point] = []
        /// u 是走的方向，w 是往前（往后）让的方向
        func add(_ c: Point, _ u: Point, _ w: Point) {
            one.append((c.x + (u.y + w.x) * half, c.y + (-u.x + w.y) * half))
            other.append((c.x + (-u.y + w.x) * half, c.y + (u.x + w.y) * half))
        }
        var d = way(p[0], p[1])
        add(p[0], d, (-d.x, -d.y))
        for i in 1..<max(p.count - 1, 1) {
            let next = way(p[i], p[i + 1])
            guard next.x * d.x + next.y * d.y == 0 else { continue }
            one.append((p[i].x + (d.y + next.y) * half, p[i].y - (d.x + next.x) * half))
            other.append((p[i].x - (d.y + next.y) * half, p[i].y + (d.x + next.x) * half))
            d = next
        }
        add(p[p.count - 1], d, d)
        return one + other.reversed()
    }


    /// 低两位：1 朝上（右、外），2 朝下（左、里），3 两边
    private static func up(_ flag: Int, _ size: Double) -> Double { flag & 1 != 0 ? size : 0 }
    private static func down(_ flag: Int, _ size: Double) -> Double { flag & 2 != 0 ? size : 0 }

    /// 从原点向两边数的刻度，离两头不到 room 的不画。step 是最细的一格，每 10 格一条大刻度。
    /// 样式是标志的第 2、3 位：0 只有大刻度，1 每 5 格一条高的，2 只加上中间那条，3 中间那条四分之三高
    private static func ticks(from low: Double, to high: Double, at origin: Double, step: Double, style flag: Int, room: Double) -> [(at: Double, part: Double)] {
        guard flag & 3 != 0, step > 0.01, max(high, origin) - min(low, origin) < step * 20000 else { return [] }
        let style = flag >> 2 & 3, every = style == 0 ? 10 : style == 2 ? 5 : 1, slack = step * 1e-6
        let first = min(Int(((low + room - origin - slack) / step / Double(every)).rounded(.up)), 0), last = max(Int(((high - room - origin + slack) / step / Double(every)).rounded(.down)), 0)
        return (first...last).map { i in
            let k = i * every
            return (origin + Double(k) * step, k % 10 == 0 ? 1 : k % 5 == 0 ? [1, 1, 0.5, 0.75][style] : 0.5)
        }
    }

    /// 三点定的弧：总是从一头顺时针数到另一头
    private static func span(_ p: [Point], _ c: Point) -> (start: Double, sweep: Double) {
        func angle(_ q: Point) -> Double { atan2(q.x - c.x, c.y - q.y) }
        func turn(_ a: Double, _ b: Double) -> Double { let d = (b - a).truncatingRemainder(dividingBy: 2 * .pi); return d < 0 ? d + 2 * .pi : d }
        let isForward = turn(angle(p[0]), angle(p[1])) <= turn(angle(p[0]), angle(p[2])), start = angle(isForward ? p[0] : p[2])
        return (start, turn(start, angle(isForward ? p[2] : p[0])))
    }

    static func center(_ a: Point, _ b: Point, _ c: Point) -> Point? {
        let (bx, by, cx, cy) = (b.x - a.x, b.y - a.y, c.x - a.x, c.y - a.y), d = 2 * (bx * cy - by * cx), m = bx * bx + by * by, n = cx * cx + cy * cy
        return abs(d) < 1e-3 * (m + n) ? nil : (x: a.x + (cy * m - by * n) / d, y: a.y + (bx * n - cx * m) / d)
    }

    /// 转过的角度不到 least 时加上几整圈。坏文件里的角度可能大得离谱，当成一整圈
    static func turn(_ sweep: Double, over least: Double) -> Double {
        guard abs(sweep) < 1000 else { return 2 * .pi }
        var sweep = sweep
        while sweep <= least { sweep += 2 * .pi }
        return sweep
    }

    /// 从 from 顺时针转 sweep，角度从正上方算起
    private static func arc(_ c: Point, _ r: Double, from: Double, sweep: Double) -> [Point] {
        let count = max(Int((sweep / (.pi / 2)).rounded(.up)), 1), step = sweep / Double(count), k = 4 / 3 * tan(step / 4)
        func at(_ a: Double, _ d: Double) -> Point { (x: c.x + r * (sin(a) + d * cos(a)), y: c.y - r * (cos(a) - d * sin(a))) }
        return [at(from, 0)] + (0..<count).flatMap { i in let a = from + Double(i) * step; return [at(a, k), at(a + step, -k), at(a + step, 0)] }
    }
}
