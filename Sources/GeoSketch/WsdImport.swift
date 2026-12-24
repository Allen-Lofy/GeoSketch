import Foundation

/// EduEditor 文档（.wsd）→ GeoSketch 对象片段的 JSON（Clipboard.Fragment 的格式）。
/// 和 windows/SdeImport.cs 的结果相同（对象的 id 除外）：改一边要同时改另一边。
///
/// 文件里依次排着这些记录：
///   0f 33 ff 00 … 0x4701 线段（0x0c 线型、0x10 线宽、0x21 起是变换矩阵和点）；0x4307 圆弧
///   0f 33 cf 10 … 闭合形状：0x4284 圆、0x4702 多边形
///   09 31 … 01 60 点：0x0d 起是坐标，然后是颜色
///   09 31 … 0d 60 文字标注：0x0d、0x11 是中心，0x26 起是 UTF-16LE 文字，到 01 ff 为止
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
            guard let start = firstRecord(b, from: from, to: b.count - 4) else { return nil }
            var r = Reader(b: b, p: start, unit: unit)
            r.read()
            if !r.nodes.isEmpty || !r.texts.isEmpty { return r.json(newID) }
            from = start + 1
        }
        return nil
    }

    private static func firstRecord(_ b: [UInt8], from: Int, to: Int) -> Int? {
        let end = min(to, b.count - 6)
        guard from < end else { return nil }
        // 连后面的固定字节一起看：文件头里也有 09 31 这样的巧合
        return (from..<end).first { k in
            if b[k] == 0x0f, b[k + 1] == 0x33, b[k + 4] == 0x07, b[k + 5] == 0x04 {
                return b[k + 2] == 0xff && b[k + 3] == 0x00 || b[k + 2] == 0xcf && b[k + 3] == 0x10
            }
            return b[k] == 0x09 && b[k + 1] == 0x31 && (b[k + 2] == 0x07 && b[k + 3] == 0x10 || b[k + 2] == 0x05 && b[k + 3] == 0 && b[k + 5] == 0x04)
        }
    }

    private struct Node {
        var x, y: Double
        var name: String?
        var color: [UInt8] = [0, 0, 0, 255]
        /// 有圆点的点；其余的（线段端点、弧的端点等）没有名字时隐藏
        var dot = false
        var hidden = false
    }
    /// 描边：颜色（B、G、R、A）、线宽、线型
    private struct Stroke {
        var color: [UInt8]
        var width: Int32
        var dash: UInt8 = 0
    }

    private struct Reader {
        let b: [UInt8]
        var p: Int
        var nodes: [Node] = []
        var texts: [(text: String, x: Double, y: Double)] = []
        private var index: [Int64: Int] = [:]
        private var segments: [(a: Int, b: Int, stroke: Stroke)] = []
        private var circles: [(center: Int, radius: Double, stroke: Stroke)] = []
        private var arcs: [(center: Int, start: Int, end: Int, stroke: Stroke)] = []

        let unit: Double
        init(b: [UInt8], p: Int, unit: Double) { self.b = b; self.p = p; self.unit = unit }

        private func u16(_ i: Int) -> Int { Int(b[i]) | Int(b[i + 1]) << 8 }
        private func i32(_ i: Int) -> Int32 { Int32(bitPattern: UInt32(b[i]) | UInt32(b[i + 1]) << 8 | UInt32(b[i + 2]) << 16 | UInt32(b[i + 3]) << 24) }
        private func f32(_ i: Int) -> Double { Double(Float(bitPattern: UInt32(bitPattern: i32(i)))) }
        /// 变换矩阵占的字节数（mflag 的每一位对应一个 float）。
        /// EduEditor 改过属性后写的变换不能直接加到坐标上（坐标和显示都没有变），所以只跳过，位置以记录里的点为准
        private func matrixSize(_ flags: UInt8) -> Int { 4 * (flags & 0x3f).nonzeroBitCount }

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

        private mutating func polyline(_ q: Int, _ count: Int, _ stroke: Stroke) {
            let pts = (0..<count).map { (Double(i32(q + 8 * $0)), Double(i32(q + 8 * $0 + 4))) }
            for (s, e) in zip(pts, pts.dropFirst()) {
                let a = node(s.0, s.1)
                segments.append((a, node(e.0, e.1), stroke))
            }
        }

        /// 从 p 起一条接一条地读，遇到不认识的记录为止
        mutating func read() {
            var count = 0
            while p + 8 <= b.count, count < 20000 {
                count += 1
                let ok: Bool
                switch (b[p], b[p + 1], b[p + 2], b[p + 3]) {
                case (0x0f, 0x33, 0xff, 0x00): ok = readOpen()
                case (0x0f, 0x33, 0xcf, 0x10): ok = readShape()
                case (0x09, 0x31, _, _): ok = p + 0x0b <= b.count && u16(p + 8) == 0x6001 ? readPoint() : readText()
                default: ok = false
                }
                if !ok { return }
            }
        }

        /// 线段、折线、圆弧
        private mutating func readOpen() -> Bool {
            guard p + 0x24 <= b.count else { return false }
            let tag = u16(p + 0x1f)
            var q = p + 0x22 + matrixSize(b[p + 0x21])
            guard q + 2 <= b.count else { return false }
            let count = u16(q), points = q + 2
            q = points + 8 * count
            guard q <= b.count else { return false }
            var stroke = Stroke(color: Array(b[p + 8..<p + 12]), width: i32(p + 0x10))
            switch tag {
            case 0x4701:
                guard q < b.count, b[q] == 0x64 else { return false }
                stroke.dash = b[p + 0x0c]
                polyline(points, count, stroke)
                p = q + 1
            case 0x4307:
                guard q + 25 <= b.count, b[q + 24] == 0x64 else { return false }
                // EduEditor 的弧顺时针从 a2 到 a1；GeoSketch 逆时针从起点到终点，起点是 a1
                let r = f32(q + 4), a1 = f32(q + 8), a2 = f32(q + 12), cx = Double(i32(q + 16)), cy = Double(i32(q + 20))
                let c = node(cx, cy), s = node(cx + r * sin(a1), cy - r * cos(a1)), e = node(cx + r * sin(a2), cy - r * cos(a2))
                arcs.append((c, s, e, stroke))
                p = q + 25
            default: return false
            }
            return true
        }

        /// 圆、多边形；多边形连成首尾相接的线段
        private mutating func readShape() -> Bool {
            var q = p + 0x14
            guard q + 3 <= b.count else { return false }
            let filled = b[q] != 0, groups = u16(q + 1)
            q += 3
            let color = Array(b[p + 8..<p + 12]), width = i32(p + 0x10)
            for _ in 0..<groups {
                guard q + 4 <= b.count else { return false }
                let count = i32(q)
                q += 4
                for _ in 0..<max(0, count) {
                    guard q + 5 <= b.count else { return false }
                    let tag = u16(q)
                    q += 3 + matrixSize(b[q + 2])
                    guard q + 2 <= b.count else { return false }
                    let n = u16(q)
                    q += 2
                    switch tag {
                    case 0x4284:
                        guard q + 16 <= b.count else { return false }
                        let r = f32(q), x = f32(q + 4), y = f32(q + 8)
                        q += 16
                        // 很小的圆是点的圆点
                        if r < 1000 * (unit / legacyUnit) {
                            _ = node(x, y, dot: color)
                        } else {
                            circles.append((node(x, y), r, Stroke(color: color, width: width)))
                        }
                    case 0x4702:
                        guard q + 8 * n <= b.count else { return false }
                        polyline(q, n, Stroke(color: color, width: width, dash: b[p + 0x0c]))
                        q += 8 * n
                    default: return false
                    }
                }
            }
            if filled, q + 6 <= b.count, b[q] == 0x01, b[q + 1] == 0xff { q += 6 }
            guard q < b.count, b[q] == 0x64 else { return false }
            p = q + 1
            return true
        }

        /// EduEditor 的“点”
        private mutating func readPoint() -> Bool {
            var q = p + 0x0b + matrixSize(b[p + 0x0a])
            guard q + 2 <= b.count else { return false }
            let n = u16(q)
            q += 2
            guard q + 8 * n + 12 <= b.count else { return false }
            let color = Array(b[q + 8 * n..<q + 8 * n + 4])
            for i in 0..<n { _ = node(Double(i32(q + 8 * i)), Double(i32(q + 8 * i + 4)), dot: color) }
            p = q + 8 * n + 12
            return true
        }

        private mutating func readText() -> Bool {
            guard p + 0x26 <= b.count else { return false }
            // EduEditor 改过属性后 0x0a 会插进变换矩阵，后面的内容跟着后移
            let shift = matrixSize(b[p + 0x0a]), start = p + 0x26 + shift
            guard start <= b.count, let end = (start..<max(start, b.count - 1)).first(where: { b[$0] == 0x01 && b[$0 + 1] == 0xff }) else { return false }
            var units = stride(from: start, to: end - 1, by: 2).map { UInt16(u16($0)) }
            if (end - start) % 2 == 1 { units.append(0xfffd) }
            texts.append((String(decoding: units, as: UTF16.self), Double(i32(p + 0x0d + shift)), Double(i32(p + 0x11 + shift))))
            p = end + 12
            return true
        }

        // MARK: 名字和输出

        mutating func json(_ newID: () -> UUID) -> String {
            var used = Set<String>()
            // 点旁边的短文字当作点的名字：先在有圆点的点里找，再找其他的点
            var isName = [Bool](repeating: false, count: texts.count)
            for (i, t) in texts.enumerated() {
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
                nodes[best].name = t.text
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
                nodes[i].hidden = true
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

            // 先画点，再依次是线段、圆、圆弧、文字
            var out: [String] = []
            for (n, id) in zip(nodes, ids) {
                out.append(object(id, n.name ?? "", "\"freePoint\":{\"x\":\(number(n.x / unit)),\"y\":\(number(-n.y / unit))}",
                                  style(n.color, 1.5, showDot: n.dot), label(!n.hidden), hidden: n.hidden))
            }
            let lineNames = names("s", segments.count), circleNames = names("c", circles.count), arcNames = names("a", arcs.count)
            let others = texts.indices.filter { !isName[$0] }
            let textNames = names("t", others.count)
            for (s, name) in zip(segments, lineNames) {
                out.append(object(newID().uuidString, name, "\"lineThrough\":{\"a\":\"\(ids[s.a])\",\"b\":\"\(ids[s.b])\",\"kind\":\"segment\"}", style(s.stroke), label(false)))
            }
            for (c, name) in zip(circles, circleNames) {
                out.append(object(newID().uuidString, name, "\"circleRadius\":{\"center\":\"\(ids[c.center])\",\"radius\":\"\(number(c.radius / unit))\"}", style(c.stroke), label(false)))
            }
            for (a, name) in zip(arcs, arcNames) {
                out.append(object(newID().uuidString, name, "\"arc\":{\"center\":\"\(ids[a.center])\",\"start\":\"\(ids[a.start])\",\"end\":\"\(ids[a.end])\",\"sector\":false}",
                                  style(a.stroke), label(false)))
            }
            for (i, name) in zip(others, textNames) {
                let t = texts[i]
                let latex = "\\text{" + String(String.UnicodeScalarView(t.text.unicodeScalars.filter { !"\\{}".unicodeScalars.contains($0) })) + "}"
                out.append(object(newID().uuidString, name, "\"text\":{\"x\":\(number(t.x / unit)),\"y\":\(number(-t.y / unit))}", style([0x29, 0x2e, 0x3d, 0xff], 1.5),
                                  "{\"visible\":true,\"offset\":{\"x\":0,\"y\":0},\"fontSize\":16,\"auto\":false,\"text\":\"\(escaped(latex))\"}"))
            }
            return "{\"objects\":[" + out.joined(separator: ",") + "]}"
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
