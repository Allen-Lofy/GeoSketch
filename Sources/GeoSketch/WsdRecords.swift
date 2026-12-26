import Foundation

/// EduEditor 文件（.wsd、剪贴板）里的图形记录 → 简单图形。和 windows/SdeRecords.cs 一一对应，改一边要同时改另一边。
///
/// 格式对照 EduEditor-mac-research 的 WsdContent.swift，画法用 EE 2.0.8 逐种试过。每条记录开头是种类 u16、标志 u32、ffff：
///   330f 路径：线条样子，然后是几组线段   3109、320b、3a03 单独一条线段，线条样子在后面
///   3908 文字框、图片                       3008 组合：外框线段，里面的记录
///   3e00 尺寸标注：一条线段，后面没有线条样子（在样式表里）
/// 线段开头是种类 u16 和变形矩阵（一个字节说明后面有哪几个数）。
struct WsdRecords {
    typealias Point = (x: Double, y: Double)

    /// 先做内层再做外层
    struct Matrix {
        var a = 1.0, b = 0.0, c = 0.0, d = 1.0, x = 0.0, y = 0.0
        func callAsFunction(_ p: Point) -> Point { (a * p.x + c * p.y + x, b * p.x + d * p.y + y) }
        func after(_ i: Matrix) -> Matrix {
            Matrix(a: a * i.a + c * i.b, b: b * i.a + d * i.b, c: a * i.c + c * i.d, d: b * i.c + d * i.d, x: a * i.x + c * i.y + x, y: b * i.x + d * i.y + y)
        }
        var area: Double { a * d - b * c }
        /// 放大的倍数
        var scale: Double { abs(area).squareRoot() }
    }
    /// 描边：颜色（B、G、R、A）、线宽、线型，两端有没有箭头
    struct Stroke {
        var color: [UInt8]
        var width: Int32
        var dash: UInt8 = 0
        var startArrow = false, endArrow = false
    }
    /// EduEditor 的坐标轴。steps 是一格几个数学单位（formulas 是它们的式子，小数为空），unit 是横轴一个数学单位有多长
    struct Axes {
        var points: [Point] = []
        var steps: [Double] = [], formulas: [String] = [], unit = 0.0
        var grid = false, ticks = false, numbers = false, isFrame = false
        var names = ["", "", ""]
        var stroke = Stroke(color: [0, 0, 0, 0xff], width: 80)
    }
    enum Kind {
        case dot(Point)
        /// 几条折线；isClosed 时首尾相接。isGrid：每组只有一条线段
        case lines([[Point]], isClosed: Bool, isGrid: Bool)
        case circle(Point, radius: Double, isRound: Bool)
        case ellipse(Point, Point, through: Point)
        case arc(Point, start: Point, end: Point, isSector: Bool)
        case curve([Point])
        /// isNumber：刻度上的数字，不会是旁边点的名字
        case text(String, Point, isNumber: Bool = false)
        /// 椭圆的一半：中心、t = 0 和 t = π/2 时离中心多远，t 从 0 到 π
        case half(Point, Point, Point)
        case axes(Axes)
    }
    private struct Segment {
        var kind = 0, matrix = Matrix(), points: [Point] = [], numbers: [Double] = [], flag = 0, text = "", axes = Axes(), dimension: WsdDimensions.Content?
    }

    private let b: [UInt8]
    private var p: Int
    /// 2.0.0.46 以前的文件，光线的标志少一位
    private let isOld: Bool
    /// 读到了文件外面
    private var isBad = false
    private(set) var items: [(kind: Kind, stroke: Stroke)] = []

    init(_ b: [UInt8], at p: Int) {
        (self.b, self.p) = (b, p)
        // 版本：文件里在 WSTUDIO 后面，剪贴板里在第一个字节后面
        let at = b.count > 12 && b[1] == 0x57 && b[2] == 0x53 ? 8 : b.count > 12 && b[0] == 4 ? 1 : nil
        isOld = at.map { b[$0 + 3] < 2 || b[$0 + 3] == 2 && b[$0 + 2] == 0 && b[$0 + 1] == 0 && b[$0] < 0x2e } ?? false
    }

    /// 这里是不是一条记录的开头
    private static func isStart(_ b: [UInt8], _ k: Int) -> Bool {
        guard k + 10 <= b.count, b[k + 6] == 0xff, b[k + 7] == 0xff else { return false }
        // 刻度文字、火柴人和尺寸标注的标志短，最高的字节是 0
        if b[k + 5] == 0 {
            return b[k] == 0x09 && b[k + 1] == 0x31 && b[k + 9] == 0x60 && [0x0a, 0x0b, 0x0e].contains(b[k + 8]) || b[k] == 0 && b[k + 1] == 0x3e && b[k + 9] & 0xfe == 0x80
        }
        guard b[k + 5] == 4 else { return false }
        switch (b[k + 1], b[k]) {
        case (0x33, 0x0f), (0x31, 0x09), (0x32, 0x0b), (0x3a, 0x03), (0x39, 0x08), (0x30, 0x08): return true
        default: return false
        }
    }
    static func start(_ b: [UInt8], from: Int, to: Int) -> Int? {
        let end = min(to, b.count - 10)
        return from < end ? (max(from, 0)..<end).first { isStart(b, $0) } : nil
    }

    /// 从 p 起一条接一条地读。遇到不认识的跳到下一条
    mutating func read() {
        // 前面四个字节是记录的个数。读够了就停：文档里可能还有别的图
        var left = p >= 4 ? Int(Int32(bitPattern: UInt32(b[p - 4]) | UInt32(b[p - 3]) << 8 | UInt32(b[p - 2]) << 16 | UInt32(b[p - 1]) << 24)) : 0
        if !(1...20000).contains(left) { left = 20000 }
        while left > 0, step(Matrix(), 0) { left -= 1 }
    }

    /// 读一条，不认识就停在下一条的开头；后面没有了返回 false
    private mutating func step(_ t: Matrix, _ depth: Int) -> Bool {
        let at = p, count = items.count
        if record(t, depth) { return true }
        // 组合里已经读出来的留着
        if items.count > 20000 { items.removeSubrange(count...); return false }
        // 认得开头、内容读不了的，从它的开头往后找；组合里的已经读过，从停下的地方找
        let from = Self.isStart(b, at) ? (b[at + 1] == 0x30 ? max(p, at + 8) : at + 8) : at
        guard let next = Self.start(b, from: from, to: b.count) else { return false }
        (p, isBad) = (next, false)
        return true
    }

    // MARK: 基本的数

    private mutating func skip(_ n: Int) { if n < 0 || p + n > b.count { isBad = true; p = b.count } else { p += n } }
    private mutating func u8() -> Int { guard p < b.count else { isBad = true; return 0 }; p += 1; return Int(b[p - 1]) }
    private mutating func u16() -> Int { let a = u8(); return a | u8() << 8 }
    private mutating func u32() -> UInt32 { let a = UInt32(u16()); return a | UInt32(u16()) << 16 }
    private mutating func i32() -> Int { Int(Int32(bitPattern: u32())) }
    private mutating func f32() -> Double { let v = Double(Float(bitPattern: u32())); if !v.isFinite { isBad = true; return 0 }; return v }
    private mutating func point() -> Point { let x = Double(i32()); return (x, Double(i32())) }
    private mutating func string(_ n: Int) -> [UInt16] {
        guard n >= 0, p + 2 * n <= b.count else { isBad = true; return [] }
        return (0..<n).map { _ in UInt16(u16()) }
    }
    private mutating func matrix() -> Matrix {
        let bits = u8()
        var m = Matrix()
        if bits & 1 != 0 { m.a = f32() }
        if bits & 2 != 0 { m.b = f32() }
        if bits & 4 != 0 { m.c = f32() }
        if bits & 8 != 0 { m.d = f32() }
        if bits & 0x10 != 0 { m.x = f32() }
        if bits & 0x20 != 0 { m.y = f32() }
        return m
    }

    // MARK: 记录

    private mutating func record(_ t: Matrix, _ depth: Int) -> Bool {
        guard Self.isStart(b, p), depth < 20, items.count <= 20000 else { return false }
        let kind = u16(), flags = u32()
        skip(2)
        switch kind {
        case 0x330f:
            var s = stroke()
            if flags & 0x30 != 0 { s.startArrow = u16() & 0xff != 0; s.endArrow = u16() & 0xff != 0 }
            guard let groups = path() else { return false }
            draw(groups, isClosed: flags & 0x1000 != 0, isPath: true, s, t)
        case 0x3109, 0x320b, 0x3a03, 0x3908:
            guard let g = segment(isShared: false) else { return false }
            var s = stroke()
            if kind == 0x320b || kind == 0x3a03, flags & 0x30 != 0 { s.startArrow = u16() & 0xff != 0; s.endArrow = u16() & 0xff != 0 }
            if kind == 0x3908 {
                let bits = u32()
                if bits & 0x2000_0000 != 0 { skip(2) }
                if bits & 0x8000_0000 != 0 { skip(0x28) }
            }
            guard !isBad else { return false }
            draw([[g]], isClosed: false, s, t)
        case 0x3e00:
            guard let g = segment(isShared: false) else { return false }
            draw([[g]], isClosed: false, Stroke(color: [0, 0, 0, 0xff], width: WsdDimensions.lineWidth), t)
        case 0x3008:
            guard u16() == 0xb001 else { return false }
            // 移动、旋转记在外框上；最后的矩阵 EE 不用
            let inner = t.after(matrix())
            skip(8 * u16())
            skip(5 + 8 + 12)
            if flags & 0x7000 != 0 { skip(24) }
            let count = u16()
            guard !isBad else { return false }
            for _ in 0..<count where !step(inner, depth + 1) { return false }
            _ = matrix()
            skip(2)
        default: return false
        }
        return !isBad
    }

    private mutating func stroke() -> Stroke {
        var color = (0..<4).map { _ in UInt8(u8()) }
        // 最后一个字节为 0 的是配色方案里的第几种，方案不在图形里，按黑色画
        if color[3] == 0, color[1] != 0 { color = [0, 0, 0, 0xff] }
        let dash = u32(), width = i32()
        return Stroke(color: color, width: Int32(width), dash: UInt8(dash & 0xff))
    }

    /// 路径里的线段，一组连成一条。EE 另存时的几种写法：1 只有一组，2 只有一段，8 各段共用一个矩阵（写在最后）；0x10 有填充
    private mutating func path() -> [[Segment]]? {
        let bits = u8(), count = bits & 3 != 0 ? 1 : u16()
        var groups: [[Segment]] = []
        for _ in 0..<count {
            let n = bits & 2 != 0 ? 1 : i32()
            guard !isBad, n >= 0, n <= 20000 else { return nil }
            var group: [Segment] = []
            for _ in 0..<n {
                guard let s = segment(isShared: bits & 8 != 0) else { return nil }
                group.append(s)
            }
            groups.append(group)
        }
        if bits & 8 != 0 {
            let m = matrix()
            for i in groups.indices { for j in groups[i].indices { groups[i][j].matrix = m } }
        }
        if bits & 0x10 != 0 {
            let kind = u8()
            skip(1)
            switch kind {
            case 1: skip(4)
            case 2: skip(10)
            case 0x14: _ = matrix(); skip(11)
            default: return nil                            // 渐变、图片填充
            }
        }
        if bits & 0x20 != 0 { skip(14) }
        return u8() == 0x64 && !isBad ? groups : nil
    }

    private mutating func segment(isShared: Bool) -> Segment? {
        var s = Segment(kind: u16())
        func points(_ r: inout Self) {
            if !isShared { s.matrix = r.matrix() }
            let n = r.u16()
            guard r.p + 8 * n <= r.b.count else { r.isBad = true; return }
            s.points = (0..<n).map { _ in r.point() }
        }
        switch s.kind {
        case 0x4285, 0x4701...0x4704, 0x4708, 0x4a8a, 0x6001, 0x7001, 0x7002: points(&self)
        case 0x4281: points(&self); skip(5)
        case 0x4283: points(&self); skip(16)
        // 墙的厚、圆角的半径、分段线的高；导管是圆角的半径和粗
        case 0x4488, 0x4705, 0x6004: points(&self); s.numbers = [Double(i32())]
        case 0x4489: points(&self); s.numbers = [Double(i32()), Double(i32())]
        case 0x4284: points(&self); s.numbers = (0..<4).map { _ in f32() }
        case 0x4282, 0x42c1, 0x4306, 0x4307, 0x5005, 0x6003:
            points(&self)
            s.flag = i32()
            s.numbers = (0..<3).map { _ in f32() }
            s.points.append(point())
            // 条数或间隔，里圈的半径
            if s.kind == 0x5005 { s.numbers += [Double(u8()), f32()] }
            if s.kind == 0x6003 { s.numbers += [Double(i32()), f32()] }
        case 0x5001...0x5003, 0x6007, 0x6009, 0x600a, 0x600b:
            // 刻度的高（文字刻度是字体）、一小格、标志；文字刻度再加原点处的数、一大格增加多少
            points(&self)
            s.numbers = [Double(u16()), Double(u16())]
            s.flag = u8()
            if s.kind == 0x600a || s.kind == 0x600b { s.numbers += [Double(i32()), Double(i32())] }
        case 0x5004: points(&self); s.flag = u8() | (isOld ? 0x80 : 0)
        case 0x410b, 0x410c: points(&self); s.numbers = [Double(i32()), Double(i32()), Double(u8())]
        case 0x410d: points(&self); s.numbers = [Double(i32()), Double(i32())]
        case 0x4c0e, 0x480f: points(&self); s.numbers = [Double(u16())]; s.flag = u8()
        case 0x6005: points(&self); s.numbers = [Double(u16())]
        // 四肢直的还是弯的、身高，13 个关节的角度和长度
        case 0x600e: points(&self); s.numbers = [Double(u32()), Double(i32())]; for _ in 0..<13 { s.numbers.append(f32()) }; for _ in 0..<13 { s.numbers.append(Double(u16())) }
        case 0x8001...0x8004, 0x8006...0x800d, 0x800f, 0x8103:
            points(&self)
            skip(2)
            guard let d = dimension(s.kind) else { return nil }
            s.dimension = d
            switch s.kind {
            case 0x8003, 0x8103: s.numbers = [Double(u16())]
            case 0x800f: skip(2)
            case 0x8004: s.numbers = [Double(u8())]
            case 0x8006, 0x8007: for _ in 0..<4 { s.numbers.append(Double(i32())) }; s.numbers.append(f32())
            case 0x8008: skip(4)
            case 0x800a, 0x800d: s.numbers = [f32(), Double(i32()), Double(i32())]
            case 0x800b: s.numbers = [Double(i32()), f32()]
            case 0x800c: skip(6)
            default: break
            }
        case 0x6010: points(&self); s.flag = u8(); s.numbers = [Double(u16())]
        case 0x6002: points(&self); skip(5); s.flag = u16()
        case 0x4286, 0x4087:
            if !isShared { s.matrix = matrix() }
            s.flag = u8()
            s.points = [point()]
            s.numbers = [f32(), Double(i32())]
            if s.kind == 0x4087 { s.numbers += [f32(), Double(i32())] }
        case 0x600d:
            // 正文、上标、下标的字数
            points(&self)
            skip(4)
            let counts = [u8(), u8(), u8()]
            skip(10)
            s.text = String(decoding: string(counts.reduce(0, +)), as: UTF16.self)
        case 0xa002:
            s.flag = u8()
            skip(4)
            s.points = [point()]
            s.numbers = [f32(), f32()]
            if !isShared { s.matrix = matrix() }
            guard let text = box() else { return nil }
            s.text = text
        case 0xa010, 0xa100:
            points(&self)
            skip(5)
            guard u16() == 0 else { return nil }
            skip(11)
        case 0x5006:
            points(&self)
            guard let a = axes() else { return nil }
            s.axes = a
        default: return nil
        }
        return isBad ? nil : s
    }

    /// 标注的文字：横竖标注和角度标注是一棵树，其余的只有几段文字
    private mutating func dimension(_ kind: Int) -> WsdDimensions.Content? {
        var d = WsdDimensions.Content()
        let isArc = kind == 0x8002
        if kind == 0x8001 || isArc {
            d.angle = f32()
            if isArc { d.radius = Double(i32()) }
            for _ in 0..<u8() { guard let item = item(isArc, isMain: true, 0) else { return nil }; d.items.append(item) }
        } else {
            for _ in 0..<u8() { guard let text = box() else { return nil }; d.texts.append(text) }
        }
        return isBad ? nil : d
    }

    /// 一项标注。各层的第一项（isMain）后面还有层高和接着往后标的几项
    private mutating func item(_ isArc: Bool, isMain: Bool, _ depth: Int) -> WsdDimensions.Item? {
        guard depth < 20, let text = box() else { return nil }
        var one = WsdDimensions.Item(text: text, place: point(), end: isArc ? (f32(), Double(i32())) : point())
        let count = u8()
        if isArc { one.isForward = u8() & 1 != 0 }
        for _ in 0..<count { guard let child = item(isArc, isMain: true, depth + 1) else { return nil }; one.children.append(child) }
        if isMain {
            one.level = Double(i32())
            for _ in 0..<u8() { guard let next = item(isArc, isMain: false, depth + 1) else { return nil }; one.next.append(next) }
        }
        return isBad ? nil : one
    }

    private mutating func axes() -> Axes? {
        var a = Axes()
        for i in 0..<2 {
            let flags = u16(), step = Double(u16())
            skip(4)
            let inc = u32(), isPi = flags >> 1 & 7 == 1, isFraction = inc >> 31 == 1
            // 一格是几：小数，或者写成分数
            var (n, d) = isFraction ? (Int(inc >> 16 & 0x7fff), max(Int(inc & 0xffff), 1)) : (Int(inc), 10000)
            if n == 0 { (n, d) = (1, 1) }
            var (g, r) = (n, d)
            while r != 0 { (g, r) = (r, g % r) }
            (n, d) = (n / g, d / g)
            let ratio = Double(n) / Double(d), pi = isPi ? Double.pi : 1, top = isPi ? (n == 1 ? "\\pi" : "\(n)\\pi") : "\(n)"
            a.steps.append(ratio * pi)
            a.formulas.append(!isPi && (!isFraction || d == 1) ? "" : d == 1 ? top : "\\frac{\(top)}{\(d)}")
            guard i == 0 else { continue }
            // 间距小于 400 的以 0.25 毫米为单位，π 和分数另外乘上，小数不乘
            a.unit = (step >= 400 ? step : (step == 0 ? 4000 : step * 100) * pi * (isFraction ? ratio : 1)) / (ratio * pi)
            (a.grid, a.ticks, a.numbers) = (flags >> 6 & 3 != 0, flags >> 8 & 3 != 0, flags >> 4 & 3 != 0)
        }
        skip(9 * u8())
        skip(4)
        a.isFrame = u16() == 39
        skip(8 + 6 + 3 + 12 + 4 + 1 + 8 + 2 + 24)
        let bits = u8()
        for i in 0..<3 where bits >> i & 1 != 0 {
            guard let name = box() else { return nil }
            a.names[i] = name
        }
        return !isBad && a.unit.isFinite && a.unit > 0 ? a : nil
    }

    /// 公式框里的字；里面有分式之类时返回 nil
    private mutating func box() -> String? {
        skip(2)
        let lines = i32()
        guard !isBad, (0...20).contains(lines) else { return nil }
        var units: [UInt16] = []
        for _ in 0..<lines {
            skip(2)
            let n = i32()
            guard (0...1000).contains(n) else { return nil }
            let line = string(n)
            guard !isBad, line.allSatisfy({ $0 >= 0x20 }) else { return nil }
            // 每段同字体的字：个数、字体
            var left = n
            while left > 0 {
                let run = u16()
                skip(2)
                guard !isBad, run > 0 else { return nil }
                left -= run
            }
            units += line
            skip(2)
        }
        skip(4)
        return isBad ? nil : String(decoding: units, as: UTF16.self)
    }

    // MARK: 画法

    private static func isNear(_ a: Point, _ b: Point) -> Bool { abs(a.x - b.x) <= 2 && abs(a.y - b.y) <= 2 }

    private mutating func draw(_ groups: [[Segment]], isClosed: Bool, isPath: Bool = false, _ s: Stroke, _ outer: Matrix) {
        var chains: [[Point]] = [], isGrid = isClosed
        for group in groups {
            var chain: [Point] = [], first: Point?, last: Point?, count = 0
            if group.count != 1 || group[0].kind != 0x4701 || group[0].points.count != 2 { isGrid = false }
            func flush() { if chain.count > 1 { chains.append(chain) }; chain = [] }
            for g in group {
                let t = outer.after(g.matrix)
                if let d = g.dimension { if let d = WsdDimensions(g.kind, g.points, g.numbers, d) { dimension(d, t, s) }; continue }
                if g.kind == 0x4705 {
                    // 圆角线和别的线段一样接在前一段后面
                    var q = g.points.map { t($0) }
                    if let last, !q.isEmpty { q[0] = last }
                    guard let m = WsdMarks(g.kind, q, [g.numbers[0] * t.scale], 0) else { continue }
                    flush()
                    marks(m, Matrix(), s, isLine: true)
                    count += q.count
                    first = first ?? q[0]
                    last = q[q.count - 1]
                    continue
                }
                // 光线放在路径里时就是一条折线，箭头归整条路径管
                if !isPath || g.kind != 0x5004, let m = WsdMarks(g.kind, g.points, g.numbers, g.flag) { marks(m, t, s, isGrid: g.kind == 0x6002); continue }
                let line = straight(g, t)
                // 曲线、弧另外记下，这里只管它们的两端
                guard let points = line ?? bent(g, t, s, from: last), !points.isEmpty else { continue }
                count += points.count
                if line == nil {
                    flush()
                } else if let last, g.kind != 0x4281, g.kind != 0x4283, g.kind != 0x4286, g.kind != 0x4087 {
                    // 后一段的起点不算数，EE 直接从前一段的终点画过去
                    if chain.isEmpty { chain = [last] }
                    chain += points.dropFirst()
                } else {
                    flush()
                    chain = points
                }
                first = first ?? points[0]
                last = points[points.count - 1]
            }
            // 封闭的路径 EE 自动连上最后一条
            if isClosed, count > 2, let first, let last, !Self.isNear(first, last) {
                if chain.isEmpty { chain = [last] }
                chain.append(first)
            }
            flush()
        }
        if !chains.isEmpty { items.append((.lines(chains, isClosed: isClosed, isGrid: isGrid), s)) }
    }

    /// 从 a 到 b 的圆弧，a、b、c 是变形以前的位置。画板上的弧逆时针从起点到终点，翻过面的再反过来
    private mutating func arc(_ c: Point, _ a: Point, _ b: Point, isClockwise: Bool, isSector: Bool = false, _ t: Matrix, _ s: Stroke) {
        let isSwapped = isClockwise != (t.area < 0)
        items.append((.arc(t(c), start: t(isSwapped ? b : a), end: t(isSwapped ? a : b), isSector: isSector), s))
    }

    /// 尺寸标注：线、弧、圆圈和文字
    private mutating func dimension(_ d: WsdDimensions, _ t: Matrix, _ s: Stroke) {
        for l in d.strokes {
            var one = s
            (one.startArrow, one.endArrow) = (l.start, l.end)
            items.append((.lines([l.points.map { t($0) }], isClosed: false, isGrid: false), one))
        }
        for a in d.arcs {
            func at(_ v: Double) -> Point { (a.center.x + a.radius * sin(a.from + v), a.center.y - a.radius * cos(a.from + v)) }
            if a.sweep > 2 * .pi - 1e-4 { ellipse(a.center, a.radius, a.radius, t, s, isRound: false) } else { arc(a.center, at(0), at(a.sweep), isClockwise: true, t, s) }
        }
        for r in d.rounds { ellipse(r.center, r.rx, r.ry, t, s, isRound: false) }
        for c in d.curves { items.append((.curve(Self.sampled(c.map { t($0) })), s)) }
        for p in d.dots { items.append((.dot(t(p)), s)) }
        for l in d.bars { var bold = s; bold.width *= 3; items.append((.lines([l.map { t($0) }], isClosed: false, isGrid: false), bold)) }
        for l in d.labels {
            // 画板上的字总是横着写：离斜的、竖的线按字的宽度让开
            var p = t(l.at)
            let x = t.a * l.side.x + t.c * l.side.y, y = t.b * l.side.x + t.d * l.side.y, k = (x * x + y * y).squareRoot()
            if k > 0 { let d = abs(x) / k * (WsdDimensions.width(l.text) / 2 + 200) + abs(y) / k * WsdDimensions.away; p = (p.x + x / k * d, p.y + y / k * d) }
            items.append((.text(l.text, p, isNumber: true), s))
        }
    }

    /// 数轴、刻度、弹簧这类由许多线组成的。isLine：连成一条，两头的箭头要留着
    private mutating func marks(_ m: WsdMarks, _ t: Matrix, _ s: Stroke, isGrid: Bool = false, isLine: Bool = false) {
        var plain = s
        (plain.startArrow, plain.endArrow) = (false, false)
        for a in m.arrows { items.append((.lines([a.map { t($0) }], isClosed: false, isGrid: false), s)) }
        if !m.lines.isEmpty { items.append((.lines(m.lines.map { l in l.map { t($0) } }, isClosed: false, isGrid: isGrid), isLine ? s : plain)) }
        for a in m.arcs { arc(a.center, a.start, a.end, isClockwise: true, t, plain) }
        for c in m.circles { ellipse(c.center, c.radius, c.radius, t, plain, isRound: false) }
        for c in m.curves { items.append((.curve(Self.sampled(c.map { t($0) })), plain)) }
        // 字的正中比对着的点偏右、偏下一点，靠边对齐的按小五号估宽度
        for l in m.labels {
            let p = t(l.at), half = 300 * Double(l.text.utf16.count)
            items.append((.text(l.text, (p.x + [150, half, 300 - half][min(l.align, 2)], p.y + 300), isNumber: true), plain))
        }
    }

    /// 三次曲线上取点
    private static func sampled(_ q: [Point]) -> [Point] {
        guard q.count > 3, q.count % 3 == 1 else { return q }
        var out = [q[0]]
        for i in stride(from: 0, to: q.count - 1, by: 3) {
            for k in 1...12 {
                let v = Double(k) / 12, u = 1 - v, w = [u * u * u, 3 * u * u * v, 3 * u * v * v, v * v * v]
                out.append((w[0] * q[i].x + w[1] * q[i + 1].x + w[2] * q[i + 2].x + w[3] * q[i + 3].x, w[0] * q[i].y + w[1] * q[i + 1].y + w[2] * q[i + 2].y + w[3] * q[i + 3].y))
            }
        }
        return out
    }

    /// 由直线组成的线段经过的点
    private func straight(_ g: Segment, _ t: Matrix) -> [Point]? {
        switch g.kind {
        case 0x4701, 0x4702, 0x4704, 0x5004: return g.points.map { t($0) }
        case 0x4281, 0x4283:
            guard g.points.count > 1 else { return [] }
            let (a, c) = (g.points[0], g.points[1])
            return [a, (c.x, a.y), c, (a.x, c.y), a].map { t($0) }
        case 0x4286:
            // 个数里起点算了两次
            let n = g.flag - 1, c = g.points[0]
            guard n > 2 else { return [] }
            return (0...n).map { i in
                let a = g.numbers[0] + Double(i % n) * 2 * .pi / Double(n)
                return t((c.x + g.numbers[1] * sin(a), c.y - g.numbers[1] * cos(a)))
            }
        case 0x4087:
            // 角的个数是（记的数 − 1）÷ 2，里外交替
            let n = (g.flag - 1) / 2, c = g.points[0]
            guard n > 1 else { return [] }
            return (0...2 * n).map { i in
                let k = i % (2 * n), a = g.numbers[k % 2 * 2] + Double(k / 2) * 2 * .pi / Double(n), r = g.numbers[k % 2 * 2 + 1]
                return t((c.x + r * sin(a), c.y - r * cos(a)))
            }
        case 0x4282, 0x42c1, 0x4306, 0x4307: return g.numbers[0] > 0 ? nil : g.points.dropLast().map { t($0) }
        default: return nil
        }
    }

    /// 圆、弧、曲线、点、文字、坐标轴，直接记下；曲线和弧返回经过的点。from 是同组前一段的终点
    private mutating func bent(_ g: Segment, _ t: Matrix, _ s: Stroke, from: Point?) -> [Point]? {
        let p = g.points
        switch g.kind {
        case 0x6001: for q in p { items.append((.dot(t(q)), s)) }
        case 0x4284: ellipse((g.numbers[1], g.numbers[2]), g.numbers[0], g.numbers[0], t, s, isRound: true)
        case 0x4285:
            guard p.count > 1 else { return nil }
            ellipse(((p[0].x + p[1].x) / 2, (p[0].y + p[1].y) / 2), abs(p[1].x - p[0].x) / 2, abs(p[1].y - p[0].y) / 2, t, s, isRound: false)
        case 0x4282, 0x42c1, 0x4306, 0x4307:
            let c = p[p.count - 1], r = g.numbers[0]
            func at(_ a: Double) -> Point { (c.x + r * sin(a), c.y - r * cos(a)) }
            // 角度从正上方顺时针算；标志为 1 时从第一个顺时针画到第二个
            arc(c, at(g.numbers[1]), at(g.numbers[2]), isClockwise: g.flag & 1 != 0, isSector: g.kind == 0x4282, t, s)
            return g.kind == 0x4282 ? nil : [at(g.numbers[1]), at((g.numbers[1] + g.numbers[2]) / 2), at(g.numbers[2])].map { t($0) }
        case 0x6003:
            // 同心圆：从外向里，每隔一段一个，画到里圈为止；没画满一格的也补一个。两头的半径哪个大都行
            let c = p[p.count - 1], n = g.numbers, isFull = abs(n[2] - n[1]) < 1e-4 || abs(n[2] - n[1]) > 2 * .pi - 1e-4
            let big = max(n[0], n[4]), small = max(min(n[0], n[4]), 0), step = max(n[3], big / 200), gap = big - small
            guard big > 0, big < 1e9, n[3] > 1 else { return nil }
            for i in 0..<(Int(gap / step) + 1 + (gap.truncatingRemainder(dividingBy: step) > 10 && small > step ? 1 : 0)) {
                let r = big - Double(i) * step
                guard r > 0 else { break }
                if isFull { ellipse(c, r, r, t, s, isRound: false); continue }
                func at(_ a: Double) -> Point { (c.x + r * sin(a), c.y - r * cos(a)) }
                arc(c, at(n[1]), at(n[2]), isClockwise: g.flag & 1 != 0, t, s)
            }
        case 0x480f:
            // 物体表面：经过三点的弧，旁边填充的带子不要
            guard p.count > 2 else { return nil }
            guard let c = WsdMarks.center(p[0], p[1], p[2]) else { items.append((.lines([[t(p[0]), t(p[2])]], isClosed: false, isGrid: false), s)); return nil }
            arc(c, p[0], p[2], isClockwise: (p[1].x - p[0].x) * (p[2].y - p[0].y) - (p[1].y - p[0].y) * (p[2].x - p[0].x) > 0, t, s)
        case 0x4a8a:
            // 半虚椭圆：上半边按图形的线型，下半边总是实线
            guard p.count > 1 else { return nil }
            let c: Point = ((p[0].x + p[1].x) / 2, (p[0].y + p[1].y) / 2), rx = abs(p[1].x - p[0].x) / 2, ry = abs(p[1].y - p[0].y) / 2
            var solid = s
            solid.dash = 0
            items.append((.half(t(c), (t.a * rx, t.b * rx), (-t.c * ry, -t.d * ry)), s))
            items.append((.half(t(c), (t.a * rx, t.b * rx), (t.c * ry, t.d * ry)), solid))
        case 0x4703, 0x4708:
            var q = (g.kind == 0x4708 ? Self.smooth(p) : p).map { t($0) }
            if let from, !q.isEmpty { q[0] = from }
            guard q.count > 3, q.count % 3 == 1 else { return q }
            let out = Self.sampled(q)
            items.append((.curve(out), s))
            return out
        case 0x600d: if let c = p.first, !g.text.isEmpty { items.append((.text(g.text, t(c)), s)) }
        case 0xa002:
            guard !g.text.isEmpty else { return nil }
            // 对齐点换成文字的正中，字按五号估大小
            let code = g.flag & 0xf, free = [0.5, 0, 1, 0]
            var pin = code == 0xf ? [free[g.flag >> 4 & 3], free[g.flag >> 6 & 3]] : code < 9 ? [Double(code % 3) / 2, Double(code / 3) / 2] : [0, 0], q = [0.0, 0]
            if code == 4 {
                for i in 0..<2 {
                    switch g.flag >> (4 + 2 * i) & 3 {
                    case 1: pin[i] = g.numbers[i]
                    case 2: (pin[i], q[i]) = (1, -g.numbers[i])
                    case 3: (pin[i], q[i]) = (0, g.numbers[i])
                    default: break
                    }
                }
            }
            let width = 740 * Double(g.text.utf16.count)
            items.append((.text(g.text, t((p[0].x + q[0] + (0.5 - pin[0]) * width, p[0].y + q[1] + (0.5 - pin[1]) * 1480))), s))
        case 0x5006:
            guard p.count == 3 else { return nil }
            var a = g.axes
            a.points = p.map { t($0) }
            a.unit *= t.scale
            a.stroke = s
            items.append((.axes(a), s))
        default: break
        }
        return nil
    }

    private mutating func ellipse(_ c: Point, _ rx: Double, _ ry: Double, _ t: Matrix, _ s: Stroke, isRound: Bool) {
        // 变形以后仍是椭圆：两条共轭半径换成长、短半轴
        let u = (x: t.a * rx, y: t.b * rx), v = (x: t.c * ry, y: t.d * ry), o = t(c)
        let angle = 0.5 * atan2(2 * (u.x * v.x + u.y * v.y), u.x * u.x + u.y * u.y - v.x * v.x - v.y * v.y), (i, j) = (cos(angle), sin(angle))
        let long = (x: u.x * i + v.x * j, y: u.y * i + v.y * j), short = (x: v.x * i - u.x * j, y: v.y * i - u.y * j)
        let m = (long.x * long.x + long.y * long.y).squareRoot(), n = (short.x * short.x + short.y * short.y).squareRoot()
        guard m > 0 else { return }
        if m - n <= 2 {
            items.append((.circle(o, radius: isRound && t.a == 1 && t.d == 1 ? rx : (m + n) / 2, isRound: isRound), s))
        } else {
            let f = (m * m - n * n).squareRoot() / m
            items.append((.ellipse((o.x - long.x * f, o.y - long.y * f), (o.x + long.x * f, o.y + long.y * f), through: (o.x + long.x, o.y + long.y)), s))
        }
    }

    /// 经过各点的平滑曲线，换成三次曲线的控制点
    private static func smooth(_ p: [Point]) -> [Point] {
        guard p.count > 2 else { return p }
        func length(_ a: Point, _ b: Point) -> Double { ((a.x - b.x) * (a.x - b.x) + (a.y - b.y) * (a.y - b.y)).squareRoot() }
        var out = [p[0], p[0]]
        for i in 1..<(p.count - 1) {
            let (a, b, c) = (p[i - 1], p[i], p[i + 1]), d1 = length(a, b), d2 = length(b, c), k = 0.5 / max(d1 + d2, 1)
            out += [(b.x - (c.x - a.x) * k * d1, b.y - (c.y - a.y) * k * d1), b, (b.x + (c.x - a.x) * k * d2, b.y + (c.y - a.y) * k * d2)]
        }
        return out + [p[p.count - 1], p[p.count - 1]]
    }
}
