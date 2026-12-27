import Foundation

// 给模型用：一次报出脚本里的全部错误，并附上那个构造的正确写法；说明书可以只取一部分

extension ConstructionScript {
    /// 三维画板的脚本：有这些构造之一
    public static func isSpace(_ text: String) -> Bool {
        text.split(whereSeparator: \.isNewline).contains { l in
            let line = l.trimmingCharacters(in: .whitespaces)
            if line.hasPrefix("scene(") || line.hasPrefix("view(") || line.hasPrefix("axes3(") { return true }
            guard let eq = line.firstIndex(of: "="), let open = line[eq...].firstIndex(of: "(") else { return false }
            return spaceConstructors.contains(line[line.index(after: eq)..<open].trimmingCharacters(in: .whitespaces))
        }
    }
    private static let spaceConstructors: Set<String> = [
        "point3", "segment3", "line3", "ray3", "vector3", "plane", "planePointLine", "polygon3", "cube", "box", "prism3", "pyramid3",
        "cylinder3", "cone3", "frustum3", "sphere3", "surface3", "paramSurface3", "revolve3", "curve3", "planePatch", "text3",
    ]

    /// 脚本里的全部错误（最多 limit 条）；没有错误时为空。base：在这些对象的基础上执行
    public static func diagnose(_ text: String, to base: [GeoObject]? = nil, limit: Int = 12) -> [String] {
        let space = base == nil && isSpace(text)
        return diagnose(text, limit: limit) { t in
            if space { _ = try parseSpace(t) } else if let base { _ = try apply(t, to: base) } else { _ = try parse(t) }
        }
    }

    /// run：执行一遍脚本，有错就抛出
    static func diagnose(_ text: String, limit: Int = 12, run: (String) throws -> Void) -> [String] {
        var lines = text.components(separatedBy: .newlines), out: [String] = [], lost = Set<String>()
        for _ in 0..<60 where out.count < limit {
            do {
                try run(lines.joined(separator: "\n"))
                return out
            } catch let e as ScriptError {
                guard lines.indices.contains(e.line - 1) else { return out + [e.description] }
                let line = lines[e.line - 1]
                lines[e.line - 1] = ""       // 去掉这一行再看后面的
                // 用到了前面写错的对象：不是新的错误
                if !lost.contains(where: { e.message.hasPrefix("找不到对象 \($0)（") }) { out.append(explain(e, line: line)) }
                for piece in splitSemicolons(line) {
                    var s = Substring(piece.trimmingCharacters(in: .whitespaces))
                    if let n = takeName(&s) { lost.insert(n) }
                }
            } catch { return out + ["\(error)"] }
        }
        return out
    }

    /// 错误 + 那个构造的正确写法
    static func explain(_ e: ScriptError, line: String) -> String {
        guard let ctor = constructor(in: line) else { return e.description }
        let text = "\(e.description)\n    你写的：\(line.trimmingCharacters(in: .whitespaces))"
        if let u = usage(ctor) { return text + "\n    写法：\(u)" }
        let near = suggestions(ctor)
        return near.isEmpty ? text : text + "\n    是不是：" + near.compactMap(usage).joined(separator: "；或 ")
    }

    private static func constructor(in line: String) -> String? {
        guard let open = line.firstIndex(of: "(") else { return nil }
        let head = line[..<open]
        let word = head[(head.lastIndex(of: "=").map { head.index(after: $0) } ?? head.startIndex)...].trimmingCharacters(in: .whitespaces)
        return word.isEmpty ? nil : word
    }

    /// 说明书里这个构造的写法（第一处）
    public static func usage(_ ctor: String) -> String? {
        for l in reference.split(separator: "\n") where l.contains("= \(ctor)(") || l.contains("\(ctor)(") {
            guard let r = l.range(of: "= \(ctor)(") ?? l.range(of: "\(ctor)(") else { continue }
            if r.lowerBound > l.startIndex, let c = l[..<r.lowerBound].last, c.isLetter { continue }
            // 从名字开始，到下一个写法之前
            var start = r.lowerBound
            if l[r].hasPrefix("=") {
                while start > l.startIndex, l[l.index(before: start)] == " " { start = l.index(before: start) }
                while start > l.startIndex, l[l.index(before: start)] != " " { start = l.index(before: start) }
            }
            let rest = String(l[start...])
            let end = rest.range(of: "   ", range: rest.index(rest.startIndex, offsetBy: min(rest.count, 4))..<rest.endIndex)
            let head = end.map { String(rest[..<$0.lowerBound]) } ?? rest, tail = end.map { rest[$0.upperBound...].trimmingCharacters(in: .whitespaces) } ?? ""
            return tail.isEmpty || tail.contains(" = ") ? head.trimmingCharacters(in: .whitespaces) : "\(head.trimmingCharacters(in: .whitespaces))　\(tail)"
        }
        return nil
    }

    /// 写错的构造名 → 像的几个
    static func suggestions(_ name: String) -> [String] {
        let aliases = ["circumcircle": "circle3", "circumcenter": "triangleCenter", "incenter": "triangleCenter", "centroid": "triangleCenter", "orthocenter": "triangleCenter",
                       "perpendicularFoot": "foot", "projection": "foot", "angle": "angleMark", "rightAngle": "angleMark", "label": "text", "curve": "parametric",
                       "graph": "function", "plot": "function", "func": "function", "regularPolygon": "regularVertex", "triangle": "polygon", "square": "regularVertex",
                       "rectangle": "polygon", "intersect": "intersection", "bisector": "angleBisector", "sector": "arc", "semicircle": "arc", "grid": "axes",
                       "pointOnSegment": "pointOnLine", "pointOn": "pointOnLine", "mirror": "reflect", "scale": "dilate", "shade": "region", "area": "region",
                       "tetrahedron": "solid", "cylinder": "solid", "cone": "solid", "sphere": "solid", "prism": "solid", "pyramid": "solid", "cuboid": "solid"]
        if let a = aliases[name] { return [a] }
        let low = name.lowercased()
        return constructors.map { ($0, distance(low, $0.lowercased())) }.filter { $0.1 <= max(1, name.count / 3) || $0.0.lowercased().hasPrefix(low) || low.hasPrefix($0.0.lowercased()) && $0.0.count > 3 }
            .sorted { ($0.1, $0.0) < ($1.1, $1.0) }.prefix(3).map(\.0)
    }

    /// 说明书里出现过的全部构造名
    static let constructors: [String] = {
        var out: [String] = [], seen = Set<String>()
        for l in reference.split(separator: "\n") {
            for part in l.components(separatedBy: " = ").dropFirst() {
                let w = String(part.prefix { $0.isLetter || $0.isNumber })
                if part.dropFirst(w.count).first == "(", w.count > 2, seen.insert(w).inserted { out.append(w) }
            }
        }
        return out
    }()

    private static func distance(_ a: String, _ b: String) -> Int {
        let x = Array(a), y = Array(b)
        var row = Array(0...y.count)
        for i in x.indices {
            var last = row[0]
            row[0] = i + 1
            for j in y.indices { (last, row[j + 1]) = (row[j + 1], min(row[j + 1] + 1, row[j] + 1, last + (x[i] == y[j] ? 0 : 1))) }
        }
        return row[y.count]
    }

    // MARK: 说明书分主题

    /// 主题 → 说明书里的小标题
    public static let topics: [(key: String, title: String, sections: [String])] = [
        ("examples", "八道题目和它们的写法对照，第一次画图先看这个", []),
        ("plane", "平面几何：点、线、圆、多边形、角标记、文本", ["点", "线", "圆、弧、多边形", "常见图形", "标注、参数", "网格、小坐标系"]),
        ("function", "坐标轴、函数、圆锥曲线、数列", ["坐标轴、函数、圆锥曲线", "网格、小坐标系"]),
        ("transform", "变换、迭代", ["变换"]),
        ("solid", "平面画板里的立体图形（课本斜二测）", ["立体几何"]),
        ("3d", "独立的三维画板（可以旋转视角，有曲面、向量、二面角）", ["独立三维画板"]),
        ("attributes", "颜色、线型、标注等属性", ["属性"]),
    ]

    /// 只取几个主题；开头的规则和属性总是带上。认不出的主题返回 nil
    public static func reference(topics keys: [String]) -> String? {
        guard !keys.isEmpty else { return reference }
        if keys.map({ $0.lowercased() }) == ["examples"] { return exampleText }
        let parts = reference.components(separatedBy: "\n## ")
        var want: [String] = ["属性"]
        for k in keys {
            guard let t = topics.first(where: { $0.key == k.lowercased() }) else { return nil }
            want += t.sections
        }
        return (keys.contains { $0.lowercased() == "examples" } ? exampleText + "\n\n" : "") + ([parts[0]] + parts.dropFirst().filter { p in want.contains { p.hasPrefix($0) } }.map { "## " + $0 }).joined(separator: "\n")
    }

    /// 最常用的写法，放在工具说明里：画普通的图不用再读说明书
    public static let quick = #"""
    脚本一行一个对象，先定义后引用；属性写在方括号里。常用写法：
    A = point(0,0)  P = pointOnLine(l,0.3)  M = midpoint(A,B)  X = intersection(a,b,0)  H = foot(P,A,B)  I = triangleCenter(A,B,C,incenter|circumcenter|centroid|orthocenter)
    s = segment(A,B)  l = line(A,B)  v = vector(A,B)  p = perpendicular(l,P)  q = parallel(l,P)  b = angleBisector(A,V,C)  t = tangent(c,P,0)
    c = circle(O,A)  c = circleRadius(O,"2")  c = circle3(A,B,C)  k = incircle(A,B,C)  a = arc(O,A,B)  g = polygon(A,B,C)（边另用 segment 画）
    ax = axes()（要网格写 axes(grid=true)，要刻度数字写 ticks=true, numbers=true）  gr = grid(0,0,8,6)（方格纸：左下角、列数、行数）  fr = frame(0,0,10,8,lines=true)（独立的小坐标系：原点、格数、带网格）
    f = function("x^2-2x", xMin=-1, xMax=3)  k = conic(ellipse,"3","2")  S = region(f,"0","2")  k = implicit("x^2+y^2=4")
    ang = angleMark(A,V,C)（90° 自动画直角）  T = text(x,y) [label="\text{文字}\frac{a}{b}"]  A' = rotate(A,O,"60")  reflect(src,l)  translate(src,A,B)  dilate(src,O,"2")
    折叠：沿 CD 翻折写 A′ = reflect(A,CD)，折痕上的点直接复用。若已知像点在某边上，先用以折痕上不动点为圆心、过折叠前的点的圆与该边求交，再作原像两点的中垂线求折痕。延长线求交用 line(E,F) [hidden]，不要用线段。
    定长：B = polarPoint(A,"6","0")，D = polarPoint(A,"10","90")，C = translate(B,A,D)，再画四边。rectangle 的高和两端自由点的距离只是初值。有等长又在边上的点用圆和边的交点，不要猜比例。
    S = solid(cuboid, width=4, depth=3, height=3)（顶点自动叫 A B C D A_1…；还有 pyramid prism cylinder cone sphere）  sec = section(P,Q,R)
    坐标轴、函数的范围：axes() 不写范围会自动合适；函数只画有代表性的一段。辅助线用虚线，只为作图服务的加 hidden；三角形底边水平；立体的棱不用自己画。字母自动避让，不要写 labelDx、labelDy；题里有字母的点不要写 showLabel=false。
    图要能拖动：只有可以随便拖的两三个点写坐标，其余的作出来。一行画完、边叫 AB、BC……：triangle(A,B,C)  square(A,B,C,D)（只写 A、B 的坐标）  rectangle(A,B,C,D,3)  parallelogram(A,B,C,D)（写 A、B、C）  rhombus(A,B,C,D,60)  equilateral(A,B,C)；边上的点 F = pointOnLine(BC,0.3)（整条边画成一条）；垂足 H = foot(A,BC)；CF=AE：k = compass(C,A,E) [hidden]  F = intersection(k,BC)。
    属性：[color=red, width=2, dash=dashed, size=4, fill=0.2, label="A_1", showLabel=false, autoLabel, hidden, marks=1]
    """#
}
