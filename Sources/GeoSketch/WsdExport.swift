import Foundation

/// GeoSketch 导出的 TikZ → EduEditor 文档（.wsd）。
/// 和 windows/TikzWsd.cs 逐字节一致（测试里有对照数据）：改一边要同时改另一边。
/// 文字一律按 UTF-16 处理，舍入一律四舍六入五成双，都是为了和 C# 的结果相同。
/// 线宽和标签字号不跟画板走：默认 0.2 毫米、9 磅，设置里可以改，写在 tikzpicture 的选项里（ee line、ee label）。
enum WsdExport {
    typealias Units = [UInt16]

    struct Failure: LocalizedError {
        var reason: String
        var errorDescription: String? { reason }
    }

    struct Result {
        var data: Data
        var sizeMM: CGSize
        /// 画板上有、但没有（完整）写进文件的内容，给状态栏提示用；不影响写出来的字节
        var skipped: [String]
    }

    /// 1 毫米 = 400 个 WSD 单位
    private static let mm = 400.0
    private static let bpInMM = 25.4 / 72.0
    private static let bpInUnits = bpInMM * mm
    /// 图形四周留的空白
    private static let padding = 2.0 * mm

    /// 没有东西可以写、或者画布太大时返回 nil；TikZ 里有不认识的坐标写法时抛出错误
    static func convert(_ tex: String) throws -> Result? {
        guard !Text.trim(Units(tex.utf16)).isEmpty else { return nil }
        let tikz = try TikZReader(tex)
        let u = tikz.unitBp * bpInUnits, lineWidth = round(tikz.lineMM * mm)
        let box = tikz.bounds()
        let w = round((box.x1 - box.x0) * u + 2 * padding), h = round((box.y1 - box.y0) * u + 2 * padding)
        guard w > 0, h > 0, w <= 0xffffff, h <= 0xffffff else { return nil }
        func place(_ p: Point) -> Point { Point(x: padding + (p.x - box.x0) * u, y: padding + (box.y1 - p.y) * u) }

        var records: [[UInt8]] = []
        for s in tikz.shapes {
            // \fill[fill=c]：颜色在 fill 里
            let rgb = tikz.colors[(s.style.isFill ? s.style.fill : nil) ?? s.style.color] ?? [0, 0, 0]
            var stroke = bgra(rgb)
            if let a = s.style.opacity, !s.isCircle { stroke[3] = alpha(a) }
            switch s.kind {
            case .axes(let a): records.append(axesRecord(a, place, unit: u, color: { tikz.colors[$0].map(bgra) }, lineWidth))
            case .lines(let groups):
                // 一条路径里放很多组线段：在 EduEditor 里是一个对象
                let width = Int32(max(1, round((s.style.group ?? 1) * tikz.lineMM * mm)))
                var b = Bytes(hex: "0f33cf100704ffff")
                b.data += stroke
                b.i32(s.style.dotted ? 1 : s.style.dashed ? 3 : 0)
                b.i32(width)
                b.data.append(0)
                b.u16(groups.count)
                for g in groups {
                    b.i32(1)
                    b.data += [0x01, 0x47, 0x00]
                    b.u16(g.count)
                    for p in g { b.point(place(p)) }
                }
                b.data.append(0x64)
                records.append(b.data)
            case .line(let points) where s.style.isFill:
                // \fill：带填充的闭合多边形（坐标轴箭头、多边形的填充）
                var pts = points.map(place)
                guard pts.count >= 3 else { continue }
                if pts[0] == pts[pts.count - 1] { pts.removeLast() }
                var fill = bgra(rgb)
                if let a = s.style.fillOpacity { fill[3] = alpha(a) }
                var edge = fill
                edge[3] = 0x40
                var seg = Bytes([0x02, 0x47, 0x00])
                seg.u16(pts.count)
                for p in pts { seg.point(p) }
                records.append(shapeRecord(seg.data, stroke: edge, lineWidth: 1, fill: fill))
            case .line(let points):
                let pts = points.map(place)
                let dash: UInt8 = s.style.dotted ? 1 : s.style.dashed ? 3 : 0   // EduEditor 的线型：1 点线，3 虚线
                let closed = pts.count >= 4 && pts[0] == pts[pts.count - 1]
                var rec = closed ? closedLineRecord(pts, dash: dash, lineWidth) : openLineRecord(pts, dash: dash, lineWidth)
                rec.replaceSubrange(0x08..<0x0c, with: stroke)
                records.append(rec)
            case .arc(let start, let r, let a0, let a1):
                let c = place(arcCenter(start, r, a0))
                records.append(arcRecord(center: c, radius: r * u, from: a0 * .pi / 180, to: a1 * .pi / 180, stroke: stroke, lineWidth))
            case .circle(let center, _) where s.style.point != nil:
                records.append(pointRecord(place(center), size: s.style.point ?? 4, color: s.style.fill.flatMap { tikz.colors[$0] }.map(bgra) ?? stroke))
            case .circle(let center, let r):
                let c = place(center)
                var seg = Bytes([0x84, 0x42, 0x00, 0, 0])
                for v in [r * u, c.x, c.y, 0] { seg.f32(Float(v)) }
                if s.style.isFill {
                    var fill = bgra(rgb), edge = fill
                    if let a = s.style.fillOpacity { fill[3] = alpha(a) }
                    edge[3] = 0x40
                    records.append(shapeRecord(seg.data, stroke: edge, lineWidth: 1, fill: fill))
                } else {
                    records.append(shapeRecord(seg.data, stroke: stroke, lineWidth: Double(lineWidth), fill: s.style.fill.flatMap { tikz.colors[$0] }.map(bgra)))
                }
            }
        }
        // 字数只占一个字节；空的 EE 读到会错位
        for t in tikz.texts where !t.text.isEmpty {
            records.append(textRecord(t.text.count > 255 ? Units(t.text.prefix(255)) : t.text, at: place(t.at)))
        }
        return Result(data: Data(file(records.map(sanitize), width: w, height: h, labelSize: tikz.labelPT)), sizeMM: CGSize(width: Double(w) / mm, height: Double(h) / mm), skipped: tikz.skipped)
    }

    // MARK: - 数

    struct Point: Equatable { var x, y: Double }

    /// EduEditor 自带的坐标轴
    struct Axes {
        var origin, lo, hi: Point
        var color = "black"
        /// 网格的颜色；没有就不画
        var grid: String?, minor: String?
        var ticks = false, numbers = false, arrows = false, isFrame = false
        var xStep = 1.0, yStep = 1.0
        /// 原点、x 轴、y 轴的字
        var names: [Units] = []
    }

    /// 四舍六入五成双；超出 Int32 时和 C#（x64）一样得到最小的整数
    static func round(_ v: Double) -> Int32 { truncate(v.rounded(.toNearestOrEven)) }
    static func truncate(_ v: Double) -> Int32 { v > -2147483649 && v < 2147483648 ? Int32(v) : .min }

    private static func bgra(_ rgb: [Double]) -> [UInt8] {
        [rgb[2], rgb[1], rgb[0]].map { UInt8(truncatingIfNeeded: round($0 * 255)) } + [0xff]
    }
    private static func alpha(_ v: Double) -> UInt8 { UInt8(max(0, min(255, round(255 * v)))) }

    /// TikZ 的圆弧写的是起点和半径
    fileprivate static func arcCenter(_ start: Point, _ r: Double, _ degrees: Double) -> Point {
        let a = degrees * .pi / 180
        return Point(x: start.x - r * cos(a), y: start.y - r * sin(a))
    }

    // MARK: - 记录

    /// 小端字节
    struct Bytes {
        var data: [UInt8]
        init(_ d: [UInt8] = []) { data = d }
        init(hex: String) {
            let h = Array(hex.utf8).map { $0 < 58 ? $0 - 48 : $0 - 87 }
            data = stride(from: 0, to: h.count - 1, by: 2).map { h[$0] << 4 | h[$0 + 1] }
        }
        mutating func u16(_ v: Int) { data += [UInt8(truncatingIfNeeded: v), UInt8(truncatingIfNeeded: v >> 8)] }
        mutating func i32(_ v: Int32) { withUnsafeBytes(of: v.littleEndian) { data += $0 } }
        mutating func f32(_ v: Float) { i32(Int32(bitPattern: v.bitPattern)) }
        mutating func point(_ p: Point) { i32(round(p.x)); i32(round(p.y)) }
        mutating func put(u16 v: Int, at i: Int) {
            data[i] = UInt8(truncatingIfNeeded: v)
            data[i + 1] = UInt8(truncatingIfNeeded: v >> 8)
        }
        mutating func put(i32 v: Int32, at i: Int) { withUnsafeBytes(of: v.littleEndian) { data.replaceSubrange(i..<i + 4, with: $0) } }
        mutating func put(f32 v: Float, at i: Int) { put(i32: Int32(bitPattern: v.bitPattern), at: i) }
    }

    /// 开放折线：EduEditor 的“线段”，始端、末端的线帽可以在属性里改
    private static func openLineRecord(_ pts: [Point], dash: UInt8, _ lineWidth: Int32) -> [UInt8] {
        var b = Bytes(hex: "0f33ff000704ffff")
        b.data += [0, 0, 0, 0]                       // 0x08 颜色，调用的地方填
        b.data += [dash, 0x22, 0, 0]                 // 0x0c 线型；0x22 = 两端圆头
        b.i32(lineWidth)                             // 0x10
        b.data += Bytes(hex: "0004000400010001000000").data
        b.data += [0x01, 0x47, 0x3f]                 // 0x1f 线段；六个矩阵分量都有
        for v: Float in [1, 0, 0, 1, 0, 0] { b.f32(v) }
        b.u16(pts.count)
        for p in pts { b.point(p) }
        b.data.append(0x64)
        return b.data
    }

    /// 闭合的折线（首尾是同一点）
    private static func closedLineRecord(_ pts: [Point], dash: UInt8, _ lineWidth: Int32) -> [UInt8] {
        var b = Bytes(Array(Bytes(hex: WsdData.polyline).data.prefix(32)))
        b.data[0x02] = 0xcf
        b.data[0x03] = 0x10
        b.put(i32: Int32(dash), at: 0x0c)
        b.put(i32: lineWidth, at: 0x10)
        b.data.replaceSubrange(0x14..<0x18, with: [0, 1, 0, 1])
        b.put(u16: pts.count, at: 0x1e)
        for p in pts { b.point(p) }
        b.data.append(0x64)
        return b.data
    }

    /// 圆弧：EduEditor 的角从正上方起、顺时针量
    private static func arcRecord(center c: Point, radius r: Double, from start: Double, to end: Double, stroke: [UInt8], _ lineWidth: Int32) -> [UInt8] {
        func clockwise(_ a: Double) -> Double {
            var v = Double.pi / 2 - a
            while v < 0 { v += 2 * .pi }
            while v >= 2 * .pi { v -= 2 * .pi }
            return v
        }
        let a1 = clockwise(start), a2 = clockwise(end)
        var sweep = a1 - a2
        if sweep <= 0 { sweep += 2 * .pi }
        var b = Bytes(hex: "0f33ff000704ffff")
        b.data += stroke
        b.data += [0, 0x22, 0, 0]
        b.i32(lineWidth)
        b.data += Bytes(hex: "0004000400010001000000").data
        b.data += [0x07, 0x43, 0x00, 0x03, 0x00]     // 0x1f 圆弧，三个点
        for i in 0..<3 {
            let t = Double(i) / 2
            var a = a2 + t * sweep
            if a >= 2 * .pi { a -= 2 * .pi }
            b.point(Point(x: c.x + r * sin(a), y: c.y - r * cos(a)))
        }
        b.data += [0, 0, 0, 0]
        for v in [r, a1, a2] { b.f32(Float(v)) }
        b.point(c)
        b.data.append(0x64)
        return b.data
    }

    /// 闭合形状（圆、带填充的多边形）
    private static func shapeRecord(_ segment: [UInt8], stroke: [UInt8], lineWidth: Double, fill: [UInt8]?) -> [UInt8] {
        var b = Bytes(hex: "0f33cf100704ffff")
        b.data += stroke
        b.i32(0)
        b.i32(round(lineWidth))
        b.data.append(fill == nil ? 0x00 : 0x10)
        b.u16(1)
        b.i32(1)
        b.data += segment
        if let fill { b.data += [0x01, 0xff] + fill }
        b.data.append(0x64)
        return b.data
    }

    /// EduEditor 的“点”。大小就是线宽：画布上默认的点（半径 4）对应它默认的 0.4 毫米
    private static func pointRecord(_ p: Point, size: Double, color: [UInt8]) -> [UInt8] {
        var b = Bytes(hex: "093105000004ffff0160000100")
        b.point(p)
        b.data += color + [0, 0x22, 0, 0]
        b.i32(round(size * 40))
        return b.data
    }

    /// 文字标注，x、y 是文字的中心，各占 4 字节
    private static func textRecord(_ text: Units, at p: Point) -> [UInt8] {
        var b = Bytes(hex: WsdData.text)
        b.data[0x15] = 0x4a                          // 字体样式，见 header
        b.put(i32: truncate(p.x), at: 0x0d)
        b.put(i32: truncate(p.y), at: 0x11)
        var chars = Bytes()
        for c in String(decoding: text, as: UTF16.self).utf16 { chars.u16(Int(c)) }   // 落单的代理项换成 U+FFFD
        let count = chars.data.count / 2
        let start = 0x26
        let end = (start..<b.data.count - 1).first { b.data[$0] == 0x01 && b.data[$0 + 1] == 0xff } ?? start + 4
        chars.data += [UInt8](repeating: 0, count: max(0, end - start - chars.data.count))
        b.data.replaceSubrange(start..<end, with: chars.data)
        b.put(u16: count << 8 | 0x01, at: 0x18)
        b.data[0x1c] = (b.data[0x1c] | 0x80) & 0xe0 | 4
        b.data[0x1d] = 0x54
        b.put(f32: 0.5, at: 0x1e)
        b.put(f32: 0.5, at: 0x22)
        return b.data
    }

    /// EduEditor 自带的“坐标轴和曲线”。每根轴写着一格多长（1/400 毫米）、一格是几
    private static func axesRecord(_ a: Axes, _ place: (Point) -> Point, unit: Double, color: (String) -> [UInt8]?, _ lineWidth: Int32) -> [UInt8] {
        var b = Bytes(hex: "0b32b7000704ffff065000")
        b.u16(3)
        for p in [a.origin, Point(x: a.lo.x, y: a.hi.y), Point(x: a.hi.x, y: a.lo.y)] { b.point(place(p)) }
        let grid = a.grid.flatMap(color), minor = a.minor.flatMap(color)
        for step in [a.xStep, a.yStep] {
            // 刻度朝上、朝右；数字在下面、左面；网格一级或两级
            b.u16((a.numbers ? 2 << 4 : 0) | (grid == nil ? 0 : minor == nil ? 1 : 2) << 6 | (a.ticks ? 1 << 8 : 0))
            let length = Int(max(400, min(40000, round(step * unit))))
            // 小于 400 的以 0.25 毫米为单位，在 EduEditor 的对话框里显示成整齐的毫米数
            b.u16(length % 100 == 0 && length < 40000 ? length / 100 : length)
            b.i32(10)
            b.i32(round(step * 10000))
        }
        b.data.append(0)
        // 刻度的高度。最小的一种用不到，借来记住这是画板上的一个对象，不是画板的坐标系
        for v in [400, 80, a.isFrame ? 39 : 40] { b.u16(v) }
        b.data += Bytes(hex: "01ff000001ff0000280028002800000000").data
        b.data += (grid ?? [0x5b, 0xad, 0xff, 0xff]) + (minor ?? [0xff, 0xcc, 0x99, 0xff]) + [0xdc, 0xdc, 0xdc, 0xff]
        b.data += [0, 0, 0, 0, 1]
        for v: Float in [1, 1] { b.f32(v) }
        b.u16(0x4b)                                        // 数字的字体样式，见 header
        for v: Float in [-400, 400, 0, 100, -400, 0] { b.f32(v) }
        b.data.append(a.names.enumerated().reduce(0) { $1.element.isEmpty ? $0 : $0 | 1 << UInt8($1.offset) })
        for name in a.names where !name.isEmpty {
            b.data += Bytes(hex: "0800010000000000").data
            b.i32(Int32(name.count))
            for c in name { b.u16(Int(c)) }
            b.u16(name.count)
            b.data += Bytes(hex: "4c000000ffff0000").data   // 名字的字体样式，见 header
        }
        b.data += color(a.color) ?? [0, 0, 0, 0xff]
        b.data += Bytes(hex: "00110000").data
        b.i32(lineWidth)
        b.data += [0, 4] + (a.arrows ? [2, 3] : [0, 4])
        return b.data
    }

    /// 数据里碰巧出现记录开头的标记时改掉一个字节（坐标差 1/400 毫米）
    private static func sanitize(_ rec: [UInt8]) -> [UInt8] {
        var r = rec
        var i = 2
        while i < r.count - 1 {
            if r[i] == 0x0f && r[i + 1] == 0x33 || r[i] == 0x09 && r[i + 1] == 0x31 { r[i] += 1 } else { i += 1 }
        }
        return r
    }

    /// 文件头。文字用的字体样式（0x4a 号）是 Times New Roman 斜体加字号：
    /// 正好 9 磅时 EduEditor 的“文字标注”认成它自带的“几何”样式，别的字体、字号认不出来。
    /// 0x4b 号是正体，给坐标轴的数字用；0x4c 号是坐标轴的名字，和 EduEditor 自己画的一样是五号，标签设得更大时跟着标签
    private static func header(labelSize: Double) -> [UInt8] {
        let style = Bytes(hex: "4a0002003b0002000000").data
        guard let at = WsdData.fileHeader.firstRange(of: style) else { return WsdData.fileHeader }
        var b = Bytes(Array(WsdData.fileHeader[..<at.lowerBound]))
        b.put(u16: 77, at: 415)                      // 字体表里样式的个数、最大的编号
        b.put(u16: 0x4c, at: 1115)
        for (s, size) in [("4a002200900002000000", labelSize), ("4b002200900000000000", labelSize), ("4c002200900002000000", max(10.5, labelSize))] {
            b.data += Bytes(hex: s).data
            b.i32(round(size * 100))
            b.u16(0)
        }
        return b.data + Array(WsdData.fileHeader[at.upperBound...])
    }

    private static func file(_ records: [[UInt8]], width: Int32, height: Int32, labelSize: Double) -> [UInt8] {
        var b = Bytes(header(labelSize: labelSize))
        b.data += [0, 0, 0, 0x10, 0, 0, 0, 0, 0, 0]
        b.u16(records.count)
        b.u16(0)
        for r in records { b.data += r }
        var tail = Bytes(hex: WsdData.blockTail)
        tail.put(i32: width, at: 0x08)
        tail.put(i32: height, at: 0x0c)
        b.data += tail.data
        b.i32(Int32(truncatingIfNeeded: b.data.count + 8))
        b.data += [0xff, 0xff, 0xff, 0xff]
        return b.data
    }
}

// MARK: - 读 TikZ

/// 只认 TikZExporter 写出来的写法
private struct TikZReader {
    typealias Units = WsdExport.Units
    typealias Point = WsdExport.Point

    struct Style {
        var color = "black"
        var fill: String?
        var dashed = false, dotted = false
        var opacity: Double?, fillOpacity: Double?
        /// 整条命令是 \fill
        var isFill = false
        /// 画板上的点（ee point=半径）
        var point: Double?
        /// 整条命令是一个对象（ee group=线宽的倍数）
        var group: Double?
    }
    enum Kind {
        case line([Point])
        case lines([[Point]])
        /// 起点、半径、起止角（度）
        case arc(Point, Double, Double, Double)
        case circle(Point, Double)
        case axes(WsdExport.Axes)
    }
    struct Shape {
        var kind: Kind
        var style: Style
        var isCircle: Bool { if case .circle = kind { return true }; return false }
    }

    var unitBp = 28.4527
    /// 图形的线宽（毫米）、标签的字号（磅）
    var lineMM = 0.2, labelPT = 9.0
    var colors: [String: [Double]] = [
        "black": [0, 0, 0], "white": [1, 1, 1], "red": [1, 0, 0], "green": [0, 0.5, 0], "blue": [0, 0, 1], "cyan": [0, 1, 1],
        "magenta": [1, 0, 1], "yellow": [1, 1, 0], "gray": [0.5, 0.5, 0.5], "darkgray": [0.25, 0.25, 0.25], "orange": [1, 0.5, 0],
    ]
    var shapes: [Shape] = []
    var texts: [(text: Units, at: Point, fontSize: Double)] = []
    var skipped: [String] = []
    private var coordinates: [String: Point] = [:]

    init(_ source: String) throws {
        let s = Rx.comment.remove(from: source)
        if let options = Rx.picture.first(in: s)?[1] {
            if let m = Rx.unitBp.first(in: options), let v = m[1] {
                unitBp = try Self.number(v)
            } else if let m = Rx.unitOther.first(in: options), let v = m[1] {
                unitBp = try Self.number(v) * (m[2] == "cm" ? 28.4527 : m[2] == "mm" ? 2.84527 : 1)
            }
            if let v = Rx.eeLine.first(in: options)?[1] { lineMM = try Self.number(v) }
            if let v = Rx.eeLabel.first(in: options)?[1] { labelPT = try Self.number(v) }
        }
        for m in Rx.defineColor.all(in: s) { defineColor(m[1] ?? "", m[2] ?? "", m[3] ?? "") }
        let statements = Rx.pictureBegin.remove(from: s).utf16.split(separator: Text.semicolon)
            .map { Text.trim(Units($0)) }.filter { !$0.isEmpty }
        for st in statements where st.starts(with: "\\coordinate".utf16) {
            if let m = Rx.coordinate.first(in: Text.string(st)), let name = m[1], let at = m[2] {
                coordinates[Text.trim(name)] = try point(at)
            }
        }
        for st in statements {
            if ["\\draw", "\\fill", "\\path"].contains(where: { st.starts(with: $0.utf16) }) {
                try draw(Text.string(st))
            } else if st.starts(with: "\\node".utf16) {
                try node(Text.string(st))
            } else if st.starts(with: "\\eeaxes".utf16) {
                try axes(Text.string(st))
            } else if st.starts(with: "\\foreach".utf16) {
                skip("数列")
            } else if st.starts(with: "\\begin{scope}".utf16) {
                skip("公共部分、挖空的填充")
            }
        }
    }

    private mutating func skip(_ what: String) { if !skipped.contains(what) { skipped.append(what) } }

    // MARK: 数、颜色、坐标

    private static func number(_ s: String) throws -> Double {
        let t = Text.trim(Text.trim(s).replacingOccurrences(of: "pt", with: "").replacingOccurrences(of: "bp", with: ""))
        guard t.utf8.allSatisfy({ (48...57).contains($0) || "+-.eE".utf8.contains($0) }), let v = Double(t) else {
            throw WsdExport.Failure(reason: "图里有转换器不支持的写法（分段函数、数列的图象等）")
        }
        return v
    }

    /// 带 bp、pt 的长度换算成坐标单位
    private func length(_ s: String) throws -> Double {
        let v = try Self.number(s)
        return s.contains("bp") || s.contains("pt") ? v / unitBp : v
    }

    private mutating func defineColor(_ name: String, _ model: String, _ values: String) {
        switch model.lowercased() {
        case "html":
            let h = Array(Text.trim(values).utf8)
            guard h.count >= 6 else { return }
            let v = [0, 2, 4].compactMap { Int(String(decoding: h[$0..<$0 + 2], as: UTF8.self), radix: 16) }
            if v.count == 3 { colors[name] = v.map { Double($0) / 255 } }
        case "rgb", "rgb1":
            guard let v = try? values.split(separator: ",", omittingEmptySubsequences: false).map({ try Self.number(String($0)) }), v.count >= 3 else { return }
            colors[name] = Array(v.prefix(3))
        default: break
        }
    }

    private func point(_ s: String) throws -> Point {
        let s = Text.trim(s)
        if let p = coordinates[s] { return p }
        let parts = Text.splitCommas(s)
        guard parts.count >= 2 else { throw WsdExport.Failure(reason: "认不出坐标 (\(s))") }
        return Point(x: try Self.number(parts[0]), y: try Self.number(parts[1]))
    }

    // MARK: \draw、\fill

    private func style(_ options: String) throws -> Style {
        var st = Style()
        for option in Text.splitCommas(options) {
            let k = option.lowercased()
            /// 等号后面的内容
            var value: String {
                let parts = option.split(separator: "=", omittingEmptySubsequences: false)
                return parts.count > 1 ? Text.trim(String(parts[1])) : ""
            }
            if k.hasPrefix("line width") || ["very thick", "thick", "thin"].contains(k) {
                continue   // 线宽一律用 ee line
            } else if k.hasPrefix("ee point=") {
                st.point = try? Self.number(value)
            } else if k.hasPrefix("ee group=") {
                st.group = try? Self.number(value)
            } else if ["dashed", "dotted", "dashdotted", "loosely dashed"].contains(k) {
                st.dashed = true
                st.dotted = k == "dotted"
            } else if k.hasPrefix("dash pattern") {
                // 点线写成“on 0.01bp off …”，虚线的 on 有几 bp
                st.dashed = true
                st.dotted = try Rx.dashOn.first(in: k)?[1].map { try Self.number($0) < 0.1 } ?? false
            } else if k.hasPrefix("fill=") {
                st.fill = value
            } else if k.hasPrefix("draw=") {
                st.color = value
            } else if colors[option] != nil {
                st.color = option
            } else if k.hasPrefix("draw opacity=") {
                if let v = try? Self.number(value) { st.opacity = v }
            } else if k.hasPrefix("fill opacity=") {
                if let v = try? Self.number(value) { st.fillOpacity = v }
            } else if k.hasPrefix("opacity=") {
                if let v = try? Self.number(value) { st.opacity = v; st.fillOpacity = v }
            }
        }
        return st
    }

    private mutating func draw(_ statement: String) throws {
        guard let m = Rx.draw.first(in: statement) else { return }
        var st = try style(String((m[2] ?? "").dropFirst().dropLast()))
        st.isFill = m[1] == "fill"
        let before = shapes.count
        try path(Units((m[3] ?? "").utf16), st)
        if st.group != nil {
            let groups = shapes[before...].compactMap { s -> [Point]? in if case .line(let p) = s.kind { return p }; return nil }
            shapes.removeSubrange(before...)
            if !groups.isEmpty { shapes.append(Shape(kind: .lines(groups), style: st)) }
        }
    }

    private mutating func path(_ body: Units, _ style: Style) throws {
        let tokens = Self.tokens(body)
        var pts: [Point] = []
        /// 连着两个坐标（中间没有 --）：新的一条子路径
        var afterPoint = false
        /// 这条子路径的起点，cycle 回到这里
        var origin: Point?

        func flush(_ shapes: inout [Shape]) {
            if pts.count >= 2 { shapes.append(Shape(kind: .line(pts), style: style)) }
            pts = []
        }

        var i = 0
        loop: while i < tokens.count {
            let t = tokens[i]
            i += 1
            switch t.name {
            case "pt":
                if afterPoint { flush(&shapes) }
                let p = try point(Text.string(t.value))
                if pts.isEmpty { origin = p }
                pts.append(p)
                afterPoint = true
                continue
            case "arc":
                guard let start = pts.last else { break loop }
                guard let a = try arc(from: start, Text.string(t.value)) else { pts = []; break }
                if style.isFill {
                    // 填充的弧（扇形、弓形）：每 5° 取一点，和别的边一起围成多边形
                    let n = max(2, Int((abs(a.a1 - a.a0) / 5).rounded(.up)))
                    pts += (1...n).map { Self.arcPoint(start, a, a.a0 + (a.a1 - a.a0) * Double($0) / Double(n)) }
                } else {
                    flush(&shapes)
                    shapes.append(Shape(kind: .arc(start, a.r, a.a0, a.a1), style: style))
                    pts = [Self.arcPoint(start, a, a.a1)]
                }
                afterPoint = true
                continue
            case "circle":
                guard let center = pts.last else { break loop }
                var r: Double?
                let value = Text.string(t.value)
                if value.contains("=") {
                    r = try length(String(value.split(separator: "=", omittingEmptySubsequences: false)[1]))
                } else if !Text.trim(value).isEmpty {
                    r = try length(value)
                } else if i < tokens.count, tokens[i].name == "pt" {
                    r = try length(Text.string(tokens[i].value))
                    i += 1
                }
                if let r, r != 0 { shapes.append(Shape(kind: .circle(center, r), style: style)) }
                pts = []
            case "cycle":
                // 回到起点：补上最后一条边
                if let origin, let last = pts.last, pts.count >= 2 || hypot(last.x - origin.x, last.y - origin.y) > 1e-9 { pts.append(origin) }
                flush(&shapes)
            case "ellipse": skip("椭圆")
            case "plot": skip("手写笔迹")
            case "rectangle": skip("矩形（底色、按钮等）")
            default: break
            }
            afterPoint = false
        }
        flush(&shapes)
    }

    /// 弧上角度为 degrees 的点
    private static func arcPoint(_ start: Point, _ a: (r: Double, a0: Double, a1: Double), _ degrees: Double) -> Point {
        let c = WsdExport.arcCenter(start, a.r, a.a0), d = degrees * .pi / 180
        return Point(x: c.x + a.r * cos(d), y: c.y + a.r * sin(d))
    }

    private mutating func arc(from start: Point, _ options: String) throws -> (r: Double, a0: Double, a1: Double)? {
        var v: [String: Double] = [:]
        for option in Text.splitCommas(options) where option.contains("=") {
            let parts = option.split(separator: "=", omittingEmptySubsequences: false).map { Text.trim(String($0)) }
            if ["start angle", "end angle", "delta angle", "radius"].contains(parts[0]) { v[parts[0]] = try Self.number(parts[1]) }
        }
        guard let a0 = v["start angle"], let r = v["radius"], let a1 = v["end angle"] ?? v["delta angle"].map({ a0 + $0 }) else {
            skip("椭圆弧")
            return nil
        }
        return (r, a0, a1)
    }

    private static func tokens(_ s: Units) -> [(name: String, value: Units)] {
        var out: [(name: String, value: Units)] = []
        /// 从 i 处的左括号到配对的右括号：里面的内容，和右括号后面的位置
        func bracket(_ i: Int, _ open: UInt16, _ close: UInt16) -> (Units, Int) {
            var depth = 1, j = i + 1
            while j < s.count, depth > 0 {
                if s[j] == open { depth += 1 } else if s[j] == close { depth -= 1 }
                j += 1
            }
            return (Units(s[i + 1..<max(i + 1, j - 1)]), j)
        }
        var i = 0
        while i < s.count {
            if s[i] == Text.leftParen {
                let (value, next) = bracket(i, Text.leftParen, Text.rightParen)
                out.append(("pt", Text.trim(value)))
                i = next
            } else if i + 1 < s.count, s[i] == s[i + 1], s[i] == Text.minus || s[i] == Text.dot {
                out.append((s[i] == Text.minus ? "--" : "..", []))
                i += 2
            } else if Text.isASCIILetter(s[i]) {
                let start = i
                while i < s.count, Text.isASCIILetter(s[i]) { i += 1 }
                let name = String(decoding: s[start..<i], as: UTF16.self)
                var k = i
                while k < s.count, s[k] == Text.space { k += 1 }
                var value: Units = []
                if k < s.count, s[k] == Text.leftSquare { (value, i) = bracket(k, Text.leftSquare, Text.rightSquare) }
                out.append((name, value))
            } else {
                i += 1
            }
        }
        return out
    }

    // MARK: 坐标轴

    private mutating func axes(_ statement: String) throws {
        guard let m = Rx.axes.first(in: statement) else { return }
        var a = try WsdExport.Axes(origin: point(m[2] ?? ""), lo: point(m[3] ?? ""), hi: point(m[4] ?? ""))
        for option in Text.splitCommas(m[1] ?? "") {
            let parts = option.split(separator: "=", omittingEmptySubsequences: false).map(String.init)
            switch parts[0] {
            case "ticks": a.ticks = true
            case "numbers": a.numbers = true
            case "arrows": a.arrows = true
            case "frame": a.isFrame = true
            case "grid": a.grid = parts[1]
            case "minor": a.minor = parts[1]
            case "xstep": a.xStep = try Self.number(parts[1])
            case "ystep": a.yStep = try Self.number(parts[1])
            default: a.color = option
            }
        }
        a.names = (5...7).map { Self.plain(m[$0] ?? "") }
        shapes.append(Shape(kind: .axes(a), style: Style()))
    }

    private static func plain(_ latex: String) -> Units { LatexPlainText.convert(Units(latex.utf16)).map { $0 == Text.apostrophe ? 0x2032 : $0 } }

    // MARK: \node

    private mutating func node(_ statement: String) throws {
        guard let m = Rx.node.first(in: statement) else { return skip("含分号的文字") }
        guard let at = try? point(m[3] ?? "") else { return }
        let text = Self.plain(m[4] ?? "")
        let size = try Rx.fontSize.first(in: m[1] ?? "")?[1].map(Self.number) ?? 10
        texts.append((text, at, size))
    }

    // MARK: 范围

    func bounds() -> (x0: Double, y0: Double, x1: Double, y1: Double) {
        var xs: [Double] = [], ys: [Double] = []
        for s in shapes {
            switch s.kind {
            case .line(let pts):
                xs += pts.map(\.x)
                ys += pts.map(\.y)
            case .lines(let groups):
                for g in groups { xs += g.map(\.x); ys += g.map(\.y) }
            case .arc(let start, let r, let d0, let d1):
                let c = WsdExport.arcCenter(start, r, d0)
                var a0 = d0 * .pi / 180, a1 = d1 * .pi / 180
                if a1 < a0 { swap(&a0, &a1) }
                for (count, steps) in [(33, 32.0), (4, 3.0)] {
                    for i in 0..<count {
                        let a = a0 + (a1 - a0) * Double(i) / steps
                        xs.append(c.x + r * cos(a))
                        ys.append(c.y + r * sin(a))
                    }
                }
            case .circle(let c, let r):
                xs += [c.x - r, c.x + r]
                ys += [c.y - r, c.y + r]
            case .axes(let a):
                // 坐标轴下面、左面还有字：留 4.5 毫米
                let room = 4.5 / (unitBp * 25.4 / 72.0)
                xs += [a.lo.x, a.hi.x, a.origin.x - room]
                ys += [a.lo.y, a.hi.y, a.origin.y - room]
            }
        }
        // 文字的大小是估计的
        let bpInMM = 25.4 / 72.0, unitInMM = unitBp * bpInMM
        for t in texts {
            let w = 0.55 * t.fontSize * bpInMM * Double(t.text.count) / unitInMM, h = 0.50 * t.fontSize * bpInMM / unitInMM
            xs += [t.at.x - w / 2, t.at.x + w / 2]
            ys += [t.at.y - h / 2, t.at.y + h / 2]
        }
        guard let x0 = xs.min(), let x1 = xs.max(), let y0 = ys.min(), let y1 = ys.max() else { return (0, 0, 1, 1) }
        return (x0, y0, x1, y1)
    }
}

// MARK: - LaTeX → 纯文字

/// EduEditor 的文字标注不认 LaTeX：常见的写法换成字符，其余的命令去掉
private enum LatexPlainText {
    typealias Units = WsdExport.Units

    static func convert(_ s: Units) -> Units {
        var out = Units()
        var i = 0
        while i < s.count {
            let c = s[i]
            if c == Text.dollar || c == Text.leftBrace || c == Text.rightBrace { i += 1; continue }
            if c == Text.caret || c == Text.underscore {
                i += 1
                let arg = Text.trim(convert(argument(s, &i)))
                if c == Text.caret, ["∘", "o", "°"].contains(Text.string(arg)) { out += "°".utf16 } else { out += script(arg, up: c == Text.caret) }
                continue
            }
            guard c == Text.backslash else { out.append(c); i += 1; continue }
            let (name, isWord) = command(s, &i)
            if isWord { while i < s.count, s[i] == Text.space { i += 1 } }
            switch name {
            case " ", ",", ";", ":", "!", "quad", "qquad", "enspace": out.append(Text.space)
            case "displaystyle", "textstyle", "scriptstyle", "scriptscriptstyle", "limits", "nolimits", "left", "right", "big", "Big", "bigg", "Bigg": break
            case "text", "textrm", "textbf", "textit", "textup", "mathrm", "mathbf", "mathit", "mathsf", "operatorname", "mbox", "hbox",
                 "overline", "underline", "vec", "widehat", "hat", "bar", "tilde", "widetilde":
                out += convert(argument(s, &i))
            case "frac", "dfrac", "tfrac":
                let a = Text.string(convert(argument(s, &i))), b = Text.string(convert(argument(s, &i)))
                let short = (1...2).contains(a.utf16.count) && (1...2).contains(b.utf16.count)
                out += (short ? "\(a)/\(b)" : "(\(a))/(\(b))").utf16
            case "sqrt": out += "√".utf16 + convert(argument(s, &i))
            default:
                if let sym = symbols[name] { out += sym.utf16 } else if i < s.count, s[i] == Text.leftBrace { out += convert(argument(s, &i)) }
            }
        }
        return out
    }

    /// i 处的反斜杠和后面的命令名
    private static func command(_ s: Units, _ i: inout Int) -> (name: String, isWord: Bool) {
        var j = i + 1
        let isWord = j < s.count && Text.isLetter(s[j])
        if isWord { while j < s.count, Text.isLetter(s[j]) { j += 1 } } else if j < s.count { j += 1 }
        defer { i = j }
        return (String(decoding: s[i + 1..<j], as: UTF16.self), isWord)
    }

    /// 命令的一个参数：花括号里的内容、一条命令、或者一个字符
    private static func argument(_ s: Units, _ i: inout Int) -> Units {
        while i < s.count, Text.isSpace(s[i]) { i += 1 }
        guard i < s.count else { return [] }
        let start = i
        if s[i] == Text.backslash {
            _ = command(s, &i)
            return Units(s[start..<i])
        }
        guard s[i] == Text.leftBrace else { i += 1; return [s[start]] }
        var depth = 0
        while i < s.count {
            if s[i] == Text.backslash { i += 2; continue }
            if s[i] == Text.leftBrace { depth += 1 } else if s[i] == Text.rightBrace { depth -= 1 }
            i += 1
            if depth == 0 { break }
        }
        let end = min(i - 1, s.count)
        return end > start ? Units(s[start + 1..<end]) : []
    }

    /// 上标、下标：全部能写成小字符才换，否则原样
    private static func script(_ t: Units, up: Bool) -> Units {
        let table = up ? superscripts : subscripts
        let out = t.compactMap { table[$0] }
        return out.count == t.count ? out : t
    }
    private static func table(_ from: String, _ to: String) -> [UInt16: UInt16] { Dictionary(uniqueKeysWithValues: zip(from.utf16, to.utf16)) }
    private static let superscripts = table("0123456789+-=()nix", "⁰¹²³⁴⁵⁶⁷⁸⁹⁺⁻⁼⁽⁾ⁿⁱˣ")
    private static let subscripts = table("0123456789+-=()aeiox", "₀₁₂₃₄₅₆₇₈₉₊₋₌₍₎ₐₑᵢₒₓ")

    private static let symbols: [String: String] = [
        "circ": "∘", "degree": "°", "angle": "∠", "triangle": "△", "perp": "⊥", "parallel": "∥",
        "times": "×", "cdot": "·", "div": "÷", "pm": "±", "mp": "∓", "le": "≤", "leq": "≤", "ge": "≥", "geq": "≥", "ne": "≠", "neq": "≠",
        "approx": "≈", "equiv": "≡", "sim": "∽", "simeq": "≃", "cong": "≅", "propto": "∝",
        "infty": "∞", "partial": "∂", "nabla": "∇", "forall": "∀", "exists": "∃", "in": "∈", "notin": "∉", "subset": "⊂", "subseteq": "⊆",
        "supset": "⊃", "supseteq": "⊇", "cup": "∪", "cap": "∩", "emptyset": "∅", "varnothing": "∅",
        "to": "→", "rightarrow": "→", "leftarrow": "←", "Rightarrow": "⇒", "Leftarrow": "⇐", "leftrightarrow": "↔", "Leftrightarrow": "⇔",
        "mapsto": "↦", "uparrow": "↑", "downarrow": "↓",
        "cdots": "…", "ldots": "…", "dots": "…", "vdots": "⋮", "ddots": "⋱", "prime": "′",
        "because": "∵", "therefore": "∴", "sum": "∑", "prod": "∏", "int": "∫",
        "alpha": "α", "beta": "β", "gamma": "γ", "delta": "δ", "epsilon": "ε", "varepsilon": "ε", "zeta": "ζ", "eta": "η", "theta": "θ",
        "vartheta": "ϑ", "iota": "ι", "kappa": "κ", "lambda": "λ", "mu": "μ", "nu": "ν", "xi": "ξ", "pi": "π", "rho": "ρ", "sigma": "σ",
        "tau": "τ", "upsilon": "υ", "phi": "φ", "varphi": "φ", "chi": "χ", "psi": "ψ", "omega": "ω",
        "Gamma": "Γ", "Delta": "Δ", "Theta": "Θ", "Lambda": "Λ", "Xi": "Ξ", "Pi": "Π", "Sigma": "Σ", "Upsilon": "Υ", "Phi": "Φ", "Psi": "Ψ", "Omega": "Ω",
    ]
}

// MARK: - 文字工具

private enum Text {
    typealias Units = WsdExport.Units

    static let space: UInt16 = 32, dollar: UInt16 = 36, apostrophe: UInt16 = 39, leftParen: UInt16 = 40, rightParen: UInt16 = 41
    static let comma: UInt16 = 44, minus: UInt16 = 45, dot: UInt16 = 46, semicolon: UInt16 = 59
    static let leftSquare: UInt16 = 91, backslash: UInt16 = 92, rightSquare: UInt16 = 93, caret: UInt16 = 94, underscore: UInt16 = 95
    static let leftBrace: UInt16 = 123, rightBrace: UInt16 = 125

    static func string(_ u: Units) -> String { String(decoding: u, as: UTF16.self) }
    static func isASCIILetter(_ c: UInt16) -> Bool { (65...90).contains(c) || (97...122).contains(c) }
    static func isLetter(_ c: UInt16) -> Bool {
        if c < 128 { return isASCIILetter(c) }
        switch Unicode.Scalar(c)?.properties.generalCategory {
        case .uppercaseLetter, .lowercaseLetter, .titlecaseLetter, .modifierLetter, .otherLetter: return true
        default: return false
        }
    }
    static func isSpace(_ c: UInt16) -> Bool { Unicode.Scalar(c)?.properties.isWhitespace ?? false }
    static func trim(_ u: Units) -> Units {
        guard let a = u.firstIndex(where: { !isSpace($0) }), let b = u.lastIndex(where: { !isSpace($0) }) else { return [] }
        return Units(u[a...b])
    }
    static func trim(_ s: String) -> String { string(trim(Units(s.utf16))) }

    /// 按逗号分开，括号里的逗号不算
    static func splitCommas(_ s: String) -> [String] {
        var out: [Units] = [[]]
        var depth = 0
        for c in s.utf16 {
            switch c {
            case leftParen, leftSquare, leftBrace: depth += 1
            case rightParen, rightSquare, rightBrace: depth -= 1
            default: break
            }
            if c == comma, depth == 0 { out.append([]) } else { out[out.count - 1].append(c) }
        }
        return out.map(trim).filter { !$0.isEmpty }.map(string)
    }
}

/// 和 C# 版相同的正则（“.”只有换行不认）
private struct Rx: @unchecked Sendable {
    private let regex: NSRegularExpression
    private init(_ pattern: String, dotAll: Bool = false) {
        regex = try! NSRegularExpression(pattern: pattern, options: dotAll ? [.dotMatchesLineSeparators, .useUnixLineSeparators] : .useUnixLineSeparators)
    }

    static let comment = Rx(#"(?<!\\)%.*"#)
    static let picture = Rx(#"\\begin\{tikzpicture\}\s*\[(.*?)\]"#, dotAll: true)
    static let pictureBegin = Rx(#"\\begin\{tikzpicture\}.*?\]"#, dotAll: true)
    static let unitBp = Rx(#"x\s*=\s*(-?[\d.]+)\s*bp"#)
    static let unitOther = Rx(#"x\s*=\s*(-?[\d.]+)\s*(cm|mm|pt)"#)
    static let eeLine = Rx(#"ee line=([\d.]+)"#)
    static let eeLabel = Rx(#"ee label=([\d.]+)"#)
    static let defineColor = Rx(#"\\definecolor\s*\{(\w+)\}\s*\{(\w+)\}\s*\{([^}]*)\}"#)
    static let coordinate = Rx(#"\\coordinate\s*\(([^)]*)\)\s*at\s*\(([^)]*)\)"#)
    static let dashOn = Rx(#"\bon\s+([0-9.]+)"#)
    static let draw = Rx(#"\\(draw|filldraw|fill|path)\s*(\[[^\]]*\])?\s*(.*)$"#, dotAll: true)
    static let node = Rx(#"\\node\s*(\[[^\]]*\])?\s*(\([^)]*\))?\s*at\s*\(([^)]*)\)\s*\{(.*)\}\s*$"#, dotAll: true)
    static let axes = Rx(#"\\eeaxes\[([^\]]*)\]\s*\(([^)]*)\)\s*\(([^)]*)\)\s*\(([^)]*)\)\s*\{(.*?)\}\|\{(.*?)\}\|\{(.*)\}\s*$"#, dotAll: true)
    static let fontSize = Rx(#"fontsize\\?\{?([\d.]+)"#)

    private func groups(_ m: NSTextCheckingResult, _ s: NSString) -> [String?] {
        (0..<m.numberOfRanges).map { m.range(at: $0).location == NSNotFound ? nil : s.substring(with: m.range(at: $0)) }
    }
    func first(in s: String) -> [String?]? {
        let ns = s as NSString
        return regex.firstMatch(in: s, range: NSRange(location: 0, length: ns.length)).map { groups($0, ns) }
    }
    func all(in s: String) -> [[String?]] {
        let ns = s as NSString
        return regex.matches(in: s, range: NSRange(location: 0, length: ns.length)).map { groups($0, ns) }
    }
    func remove(from s: String) -> String {
        regex.stringByReplacingMatches(in: s, range: NSRange(location: 0, length: (s as NSString).length), withTemplate: "")
    }
}
