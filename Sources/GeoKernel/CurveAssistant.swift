import Foundation

// MARK: - 曲线输入助手（常用预设、缺少参数识别、函数性质摘要）

/// 曲线预设所属的输入模式（圆锥曲线不提供预设）
public enum CurvePresetMode: String, Hashable, CaseIterable, Sendable {
    case graph
    case parametric
    case polar
    /// 隐函数 F(x, y) = 0、F(r, θ) = 0
    case implicit
}

/// 单条常用曲线预设
public struct CurvePreset: Identifiable, Hashable, Sendable {
    public let id: String
    public let mode: CurvePresetMode
    /// 简洁的中文名称
    public let name: String
    /// y = f(x) 的表达式，或极坐标的 ρ(θ)，或参数方程的 x(t)
    public let primary: String
    /// 仅参数方程使用：y(t)
    public let secondary: String?
    /// 建议的定义域下限（空字符串表示默认/不限）
    public let minText: String
    /// 建议的定义域上限（空字符串表示默认/不限）
    public let maxText: String
    /// 悬停提示时展示的表达式文字
    public let displayExpression: String
    /// 绘制缩略图时使用的参数取值（参数未在此指定时默认取 1）
    public let thumbnailVariables: [String: Double]
    /// 缩略图采样自变量范围
    public let sampleMin: Double
    public let sampleMax: Double
    /// 仅 y = f(x) 缩略图使用的纵坐标显示范围（nil 表示根据采样结果自动等比居中）
    public let yMin: Double?
    public let yMax: Double?
    /// 隐函数写成极坐标
    public let isPolar: Bool

    public init(
        id: String,
        mode: CurvePresetMode,
        name: String,
        primary: String,
        secondary: String? = nil,
        minText: String = "",
        maxText: String = "",
        displayExpression: String,
        thumbnailVariables: [String: Double] = [:],
        sampleMin: Double,
        sampleMax: Double,
        yMin: Double? = nil,
        yMax: Double? = nil,
        isPolar: Bool = false
    ) {
        self.id = id
        self.mode = mode
        self.name = name
        self.primary = primary
        self.secondary = secondary
        self.minText = minText
        self.maxText = maxText
        self.displayExpression = displayExpression
        self.thumbnailVariables = thumbnailVariables
        self.sampleMin = sampleMin
        self.sampleMax = sampleMax
        self.yMin = yMin
        self.yMax = yMax
        self.isPolar = isPolar
    }

    /// 返回指定模式下的常用预设
    public static func presets(for mode: CurvePresetMode) -> [CurvePreset] {
        switch mode {
        case .graph: return graphPresets
        case .parametric: return parametricPresets
        case .polar: return polarPresets
        case .implicit: return implicitPresets
        }
    }

    /// 所有模式的全部预设（便于测试遍历）
    public static var allPresets: [CurvePreset] {
        graphPresets + parametricPresets + polarPresets + implicitPresets
    }

    /// 隐函数常用预设：直角坐标 8 个、极坐标 4 个
    public static let implicitPresets: [CurvePreset] = [
        CurvePreset(id: "implicit-ellipse", mode: .implicit, name: "斜椭圆", primary: "x^{2}+xy+y^{2}=3",
                    displayExpression: "x² + xy + y² = 3", sampleMin: -2.4, sampleMax: 2.4),
        CurvePreset(id: "implicit-folium", mode: .implicit, name: "叶形线", primary: "x^{3}+y^{3}=3axy",
                    displayExpression: "x³ + y³ = 3axy", thumbnailVariables: ["a": 1], sampleMin: -2.2, sampleMax: 2.2),
        CurvePreset(id: "implicit-lemniscate", mode: .implicit, name: "双纽线", primary: "(x^{2}+y^{2})^{2}=a^{2}(x^{2}-y^{2})",
                    displayExpression: "(x² + y²)² = a²(x² − y²)", thumbnailVariables: ["a": 2], sampleMin: -2.3, sampleMax: 2.3),
        CurvePreset(id: "implicit-heart", mode: .implicit, name: "心形线", primary: "(x^{2}+y^{2}-1)^{3}=x^{2}y^{3}",
                    displayExpression: "(x² + y² − 1)³ = x²y³", sampleMin: -1.5, sampleMax: 1.5),
        CurvePreset(id: "implicit-elliptic", mode: .implicit, name: "椭圆曲线", primary: "y^{2}=x^{3}+ax+b",
                    displayExpression: "y² = x³ + ax + b", thumbnailVariables: ["a": -2, "b": 1], sampleMin: -3, sampleMax: 3),
        CurvePreset(id: "implicit-cassini", mode: .implicit, name: "卡西尼", primary: "(x^{2}+y^{2})^{2}-2(x^{2}-y^{2})=b",
                    displayExpression: "(x² + y²)² − 2(x² − y²) = b", thumbnailVariables: ["b": 0.3], sampleMin: -1.8, sampleMax: 1.8),
        CurvePreset(id: "implicit-diamond", mode: .implicit, name: "绝对值", primary: #"\left|x\right|+\left|y\right|=a"#,
                    displayExpression: "|x| + |y| = a", thumbnailVariables: ["a": 2], sampleMin: -2.5, sampleMax: 2.5),
        CurvePreset(id: "implicit-super", mode: .implicit, name: "超椭圆", primary: "x^{4}+y^{4}=a",
                    displayExpression: "x⁴ + y⁴ = a", thumbnailVariables: ["a": 1], sampleMin: -1.3, sampleMax: 1.3),
        CurvePreset(id: "implicit-polar-conic", mode: .implicit, name: "圆锥曲线", primary: #"r(1-c\cos\theta)=p"#,
                    displayExpression: "r(1 − c·cosθ) = p（c 是离心率）", thumbnailVariables: ["c": 0.6, "p": 1], sampleMin: -2.6, sampleMax: 2.6, isPolar: true),
        CurvePreset(id: "implicit-polar-lemniscate", mode: .implicit, name: "双纽线", primary: #"r^{2}=a^{2}\cos(2\theta)"#,
                    displayExpression: "r² = a²·cos2θ", thumbnailVariables: ["a": 2], sampleMin: -2.3, sampleMax: 2.3, isPolar: true),
        CurvePreset(id: "implicit-polar-line", mode: .implicit, name: "直线", primary: #"r\cos(\theta-a)=d"#,
                    displayExpression: "r·cos(θ − a) = d", thumbnailVariables: ["a": 0.8, "d": 1], sampleMin: -2.5, sampleMax: 2.5, isPolar: true),
        CurvePreset(id: "implicit-polar-rose", mode: .implicit, name: "四叶玫瑰", primary: #"r=a\cos(2\theta)"#,
                    displayExpression: "r = a·cos2θ", thumbnailVariables: ["a": 2], sampleMin: -2.2, sampleMax: 2.2, isPolar: true),
    ]

    /// y = f(x) 常用预设（8 个）
    public static let graphPresets: [CurvePreset] = [
        CurvePreset(
            id: "graph-linear", mode: .graph, name: "一次",
            primary: "k x+b",
            displayExpression: "y = kx + b",
            thumbnailVariables: ["k": 0.9, "b": 0.4],
            sampleMin: -3, sampleMax: 3, yMin: -3, yMax: 3
        ),
        CurvePreset(
            id: "graph-quadratic", mode: .graph, name: "二次",
            primary: "a x^{2}+b x+c",
            displayExpression: "y = ax² + bx + c",
            thumbnailVariables: ["a": 0.8, "b": 0, "c": -1.2],
            sampleMin: -2.6, sampleMax: 2.6, yMin: -2, yMax: 3.5
        ),
        CurvePreset(
            id: "graph-reciprocal", mode: .graph, name: "反比例",
            primary: #"\frac{k}{x}"#,
            displayExpression: "y = k / x",
            thumbnailVariables: ["k": 1],
            sampleMin: -3.2, sampleMax: 3.2, yMin: -3.2, yMax: 3.2
        ),
        CurvePreset(
            id: "graph-exponential", mode: .graph, name: "指数",
            primary: "a^{x}",
            displayExpression: "y = aˣ",
            thumbnailVariables: ["a": 2],
            sampleMin: -2.5, sampleMax: 2.3, yMin: -0.6, yMax: 4.6
        ),
        CurvePreset(
            id: "graph-logarithmic", mode: .graph, name: "对数",
            primary: #"\log_{a}x"#,
            displayExpression: "y = logₐ x",
            thumbnailVariables: ["a": 2],
            sampleMin: 0.05, sampleMax: 5.5, yMin: -2.6, yMax: 2.6
        ),
        CurvePreset(
            id: "graph-sine", mode: .graph, name: "正弦",
            primary: #"A\sin(\omega x+\varphi)"#,
            displayExpression: "y = A sin(ωx + φ)",
            thumbnailVariables: ["A": 1, "omega": 1, "varphi": 0],
            sampleMin: -Double.pi, sampleMax: Double.pi, yMin: -1.35, yMax: 1.35
        ),
        CurvePreset(
            id: "graph-hook", mode: .graph, name: "对勾",
            primary: #"x+\frac{1}{x}"#,
            displayExpression: "y = x + 1/x",
            sampleMin: -3.8, sampleMax: 3.8, yMin: -5.2, yMax: 5.2
        ),
        CurvePreset(
            id: "graph-abs", mode: .graph, name: "绝对值",
            primary: #"\left|x\right|"#,
            displayExpression: "y = |x|",
            sampleMin: -3, sampleMax: 3, yMin: -0.4, yMax: 3.2
        ),
    ]

    /// 参数方程常用预设（6 个）
    public static let parametricPresets: [CurvePreset] = [
        CurvePreset(
            id: "param-circle", mode: .parametric, name: "圆",
            primary: #"r\cos t"#, secondary: #"r\sin t"#,
            displayExpression: "(r cos t, r sin t)",
            thumbnailVariables: ["r": 1],
            sampleMin: 0, sampleMax: 2 * .pi
        ),
        CurvePreset(
            id: "param-ellipse", mode: .parametric, name: "椭圆",
            primary: #"a\cos t"#, secondary: #"b\sin t"#,
            displayExpression: "(a cos t, b sin t)",
            thumbnailVariables: ["a": 1.7, "b": 1],
            sampleMin: 0, sampleMax: 2 * .pi
        ),
        CurvePreset(
            id: "param-cycloid", mode: .parametric, name: "摆线",
            primary: #"r(t-\sin t)"#, secondary: #"r(1-\cos t)"#,
            minText: "0", maxText: #"4\pi"#,
            displayExpression: "(r(t - sin t), r(1 - cos t))",
            thumbnailVariables: ["r": 1],
            sampleMin: 0, sampleMax: 4 * .pi
        ),
        CurvePreset(
            id: "param-astroid", mode: .parametric, name: "星形线",
            primary: #"\cos^{3} t"#, secondary: #"\sin^{3} t"#,
            displayExpression: "(cos³ t, sin³ t)",
            sampleMin: 0, sampleMax: 2 * .pi
        ),
        CurvePreset(
            id: "param-lissajous", mode: .parametric, name: "利萨如",
            primary: #"\sin(a t)"#, secondary: #"\sin(b t)"#,
            displayExpression: "(sin(at), sin(bt))",
            thumbnailVariables: ["a": 3, "b": 2],
            sampleMin: 0, sampleMax: 2 * .pi
        ),
        CurvePreset(
            id: "param-spiral", mode: .parametric, name: "螺旋线",
            primary: #"t\cos t"#, secondary: #"t\sin t"#,
            minText: "0", maxText: #"4\pi"#,
            displayExpression: "(t cos t, t sin t)",
            sampleMin: 0, sampleMax: 4 * .pi
        ),
    ]

    /// 极坐标常用预设（6 个）
    public static let polarPresets: [CurvePreset] = [
        CurvePreset(
            id: "polar-cardioid", mode: .polar, name: "心形线",
            primary: #"a(1+\cos\theta)"#,
            displayExpression: "ρ = a(1 + cos θ)",
            thumbnailVariables: ["a": 1],
            sampleMin: 0, sampleMax: 2 * .pi
        ),
        CurvePreset(
            id: "polar-rose", mode: .polar, name: "玫瑰线",
            primary: #"a\cos(k\theta)"#,
            displayExpression: "ρ = a cos(kθ)",
            thumbnailVariables: ["a": 1, "k": 3],
            sampleMin: 0, sampleMax: 2 * .pi
        ),
        CurvePreset(
            id: "polar-archimedes", mode: .polar, name: "螺线",
            primary: #"a\theta"#,
            minText: "0", maxText: #"4\pi"#,
            displayExpression: "ρ = aθ",
            thumbnailVariables: ["a": 1],
            sampleMin: 0, sampleMax: 4 * .pi
        ),
        CurvePreset(
            id: "polar-lemniscate", mode: .polar, name: "双纽线",
            primary: #"\sqrt{2\cos(2\theta)}"#,
            displayExpression: "ρ = √(2 cos 2θ)",
            sampleMin: 0, sampleMax: 2 * .pi
        ),
        CurvePreset(
            id: "polar-circle", mode: .polar, name: "极坐标圆",
            primary: #"2a\cos\theta"#,
            minText: "0", maxText: #"\pi"#,
            displayExpression: "ρ = 2a cos θ",
            thumbnailVariables: ["a": 1],
            sampleMin: 0, sampleMax: .pi
        ),
        CurvePreset(
            id: "polar-limacon", mode: .polar, name: "蜗线",
            primary: #"a+b\cos\theta"#,
            displayExpression: "ρ = a + b cos θ",
            thumbnailVariables: ["a": 1, "b": 2],
            sampleMin: 0, sampleMax: 2 * .pi
        ),
    ]

    /// 在固定范围内采样曲线点，返回若干条连续折线（间断或大跳变处断开），供缩略图绘制使用
    public func samplePolylines(samples: Int = 80) -> [[Vec2]] {
        let n = max(16, samples)
        switch mode {
        case .implicit:
            let g = ImplicitGeom(equation: primary, polar: isPolar, variables: thumbnailVariables)
            return g.samples(in: Vec2(sampleMin, sampleMin), Vec2(sampleMax, sampleMax), pixel: (sampleMax - sampleMin) / 60)
        case .graph:
            guard let e = try? ExprParser.parse(primary) else { return [] }
            let lo = sampleMin, hi = sampleMax
            let yLo = yMin ?? -3, yHi = yMax ?? 3
            let ySpan = max(1e-6, yHi - yLo)
            var polylines: [[Vec2]] = []
            var current: [Vec2] = []
            var vars = thumbnailVariables
            for i in 0...n {
                let x = lo + (hi - lo) * Double(i) / Double(n)
                vars["x"] = x
                if let y = try? e.evaluate(EvalContext(variables: vars)), y.isFinite,
                   y >= yLo - ySpan * 0.6, y <= yHi + ySpan * 0.6 {
                    if let prev = current.last, abs(y - prev.y) > ySpan * 0.85 {
                        if current.count >= 2 { polylines.append(current) }
                        current = [Vec2(x, y)]
                    } else {
                        current.append(Vec2(x, y))
                    }
                } else {
                    if current.count >= 2 { polylines.append(current) }
                    current = []
                }
            }
            if current.count >= 2 { polylines.append(current) }
            return polylines

        case .parametric:
            guard let secondary,
                  let ex = try? ExprParser.parse(primary),
                  let ey = try? ExprParser.parse(secondary) else { return [] }
            let lo = sampleMin, hi = sampleMax
            var polylines: [[Vec2]] = []
            var current: [Vec2] = []
            var vars = thumbnailVariables
            for i in 0...n {
                let t = lo + (hi - lo) * Double(i) / Double(n)
                vars["t"] = t
                let ctx = EvalContext(variables: vars)
                if let x = try? ex.evaluate(ctx), let y = try? ey.evaluate(ctx), x.isFinite, y.isFinite {
                    current.append(Vec2(x, y))
                } else {
                    if current.count >= 2 { polylines.append(current) }
                    current = []
                }
            }
            if current.count >= 2 { polylines.append(current) }
            return polylines

        case .polar:
            guard let er = try? ExprParser.parse(primary) else { return [] }
            let lo = sampleMin, hi = sampleMax
            var polylines: [[Vec2]] = []
            var current: [Vec2] = []
            var vars = thumbnailVariables
            for i in 0...n {
                let theta = lo + (hi - lo) * Double(i) / Double(n)
                vars["theta"] = theta
                vars["t"] = theta
                if let r = try? er.evaluate(EvalContext(variables: vars)), r.isFinite {
                    current.append(Vec2(r * cos(theta), r * sin(theta)))
                } else {
                    if current.count >= 2 { polylines.append(current) }
                    current = []
                }
            }
            if current.count >= 2 { polylines.append(current) }
            return polylines
        }
    }
}

// MARK: - 函数性质摘要

/// 单个极值点及其极大/极小分类
public struct CurveExtremum: Equatable, Sendable {
    public let point: Vec2
    public let isMaximum: Bool

    public init(point: Vec2, isMaximum: Bool) {
        self.point = point
        self.isMaximum = isMaximum
    }
}

/// y = f(x) 在可见区间内的性质摘要
public struct CurveProperties: Equatable, Sendable {
    public let zeros: [Vec2]
    public let totalZeros: Int
    public let extrema: [CurveExtremum]
    public let totalExtrema: Int
    public let yIntercept: Vec2?

    public init(zeros: [Vec2], totalZeros: Int, extrema: [CurveExtremum], totalExtrema: Int, yIntercept: Vec2?) {
        self.zeros = zeros
        self.totalZeros = totalZeros
        self.extrema = extrema
        self.totalExtrema = totalExtrema
        self.yIntercept = yIntercept
    }

    // 下面三项给界面用，公式写在 $…$ 里
    public var zerosText: String {
        guard !zeros.isEmpty else { return "无" }
        let items = zeros.map { AxesLayoutFormat.format($0.x, decimals: 3) }
        return "$x=" + items.joined(separator: "$，$") + "$"   // 每个数各成一个公式，窄的地方能折行
            + (totalZeros > zeros.count ? " …" : "")
    }

    public var extremaText: String {
        guard !extrema.isEmpty else { return "无" }
        let items = extrema.map { item in
            let tag = item.isMaximum ? "极大" : "极小"
            let x = AxesLayoutFormat.format(item.point.x, decimals: 3)
            let y = AxesLayoutFormat.format(item.point.y, decimals: 3)
            return "\(tag) $(\(x),\\,\(y))$"
        }
        return items.joined(separator: "，") + (totalExtrema > extrema.count ? " …" : "")
    }

    public var yInterceptText: String {
        guard let p = yIntercept else { return "无" }
        return "$(0,\\,\(AxesLayoutFormat.format(p.y, decimals: 3)))$"
    }
}

// MARK: - 曲线助手纯函数（缺少参数提取 & 函数性质计算）

/// 新建时跟随分段范围。手动改过或从已保存的定义载入后，保留用户的输入（包括清空）。
public struct PeriodDraft {
    private var automatic = true
    public var lo = "" { didSet { automatic = false } }
    public var hi = "" { didSet { automatic = false } }
    public var loClosed = true, hiClosed = false
    public var rangeLo = "", rangeHi = ""

    public init() {}
    public init(_ spec: PiecewiseSpec) {
        automatic = false
        lo = spec.periodLo
        hi = spec.periodHi
        loClosed = spec.periodLoClosed
        hiClosed = spec.periodHiClosed
        rangeLo = spec.rangeLo
        rangeHi = spec.rangeHi
    }

    public mutating func suggest(_ pieces: [PiecewisePiece]) {
        guard automatic else { return }
        let a = pieces.first?.lo.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let b = pieces.last?.hi.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let bounded = pieces.allSatisfy {
            !$0.lo.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty &&
            !$0.hi.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        }
        lo = bounded ? a : ""
        hi = bounded ? b : ""
        automatic = true
    }

    public var expressions: [String] { [lo, hi, rangeLo, rangeHi] }

    public func spec(_ pieces: [PiecewisePiece], showEndpoints: Bool) -> PiecewiseSpec {
        PiecewiseSpec(pieces: pieces, periodLo: lo, periodHi: hi, periodLoClosed: loClosed, periodHiClosed: hiClosed,
                      rangeLo: rangeLo, rangeHi: rangeHi, showEndpoints: showEndpoints)
    }
}

public enum CurveAssistant {
    /// 始终保留、不可作为滑块参数的标识符（与 EditorModel.reservedNames 对齐）
    public static let reservedIdentifiers: Set<String> = ["x", "y", "t", "e", "pi", "theta", "θ"]

    /// 参数为几何对象名的度量函数（其参数不是滑块变量）
    private static let geometryFunctions: Set<String> = [
        "len", "dist", "angle", "area", "perimeter", "slope", "radius", "len3d", "angle3d"
    ]

    /// 按裁剪后的区间并集检查覆盖，两个相邻的开端点也会留下缺口。
    public static func periodHint(_ spec: PiecewiseSpec, variables: [String: Double] = [:])
        -> (text: String, fits: Bool, length: String?)? {
        guard spec.hasPeriodInput else { return nil }
        let pw: PiecewiseGeom
        do { pw = try PiecewiseGeom(spec: spec, variables: variables) }
        catch { return (String(describing: error), false, nil) }
        guard let b = pw.periodEnd, let t = pw.period else { return nil }
        let a = pw.periodStart
        func f(_ x: Double) -> String {
            let s = x != 0 && abs(x) < 1e-6 ? String(x) : AxesLayoutFormat.format(x, decimals: 6)
            return s.replacingOccurrences(of: "-", with: "−")
        }
        let span = (pw.periodLoClosed ? "[" : "(") + f(a) + ", " + f(b) + (pw.periodHiClosed ? "]" : ")")
        let active = pw.activeBasePieces().map(\.piece)
        var warnings: [String] = []
        if pw.periodLoClosed && pw.periodHiClosed,
           let l = active.first(where: { $0.contains(a) })?.evalRaw(a, variables: variables),
           let r = active.first(where: { $0.contains(b) })?.evalRaw(b, variables: variables),
           !PiecewiseGeom.sameEndpointValue(l, r) {
            warnings.append("两端的值不同，x = \(f(a)) + kT 处会有两个值")
        }

        var end = a, closed = !pw.periodLoClosed
        let sorted = active.sorted {
            if $0.lo == $1.lo { return $0.loClosed && !$1.loClosed }
            return ($0.lo ?? a) < ($1.lo ?? a)
        }
        for p in sorted {
            guard let lo = p.lo, let hi = p.hi else { continue }
            if lo > end || (lo == end && !closed && !p.loClosed) { break }
            if hi > end { end = hi; closed = p.hiClosed }
            else if hi == end { closed = closed || p.hiClosed }
        }
        if end < b || (pw.periodHiClosed && !closed) {
            warnings.append("周期区间有未覆盖的部分，那里无定义")
        }
        if !warnings.isEmpty { return (warnings.joined(separator: "。"), false, f(t)) }
        var text = "把 \(span) 上的图像每隔 \(f(t)) 重复一次"
        if let l = pw.rangeLo, let h = pw.rangeHi { text += "（在 [\(f(l)), \(f(h))] 内）" }
        else if let l = pw.rangeLo { text += "（x ≥ \(f(l))）" }
        else if let h = pw.rangeHi { text += "（x ≤ \(f(h))）" }
        return (text, true, f(t))
    }

    /// 新建参数滑块的初值：一般取 1；作对数底数时取 2（底数为 1 时没有图像）
    public static func suggestedValue(for name: String, in expressions: [String]) -> Double {
        let heads = ["\\log_{" + name + "}", "\\log_" + name]
        for e in expressions {
            for h in heads {
                var rest = Substring(e)
                while let r = rest.range(of: h) {
                    let after = rest[r.upperBound...]
                    // \log_a 后面不能紧跟字母（\log_ab 的底数不是 a）；带花括号的写法已经完整
                    if h.hasSuffix("}") || after.first.map({ !$0.isLetter }) ?? true { return 2 }
                    rest = after
                }
            }
        }
        return 1
    }

    /// 找出表达式列表中用到、但画板上尚未定义的参数名（按首次出现顺序去重）。
    /// - Parameters:
    ///   - expressions: 需要检查的表达式字符串（例如 `[expr]` 或 `[xExpr, yExpr]`；无法解析的项会被跳过）
    ///   - independentVariables: 当前模式的自变量（如 `["x"]`、`["t"]`、`["theta", "θ", "t"]`）
    ///   - existingVariables: 画板上已有的滑块变量名（如 `Set(editor.solved.variables.keys)`）
    ///   - existingObjectNames: 画板上已有对象的名字（如 `Set(editor.sketch.objects.map(\.name))`）
    public static func missingParameters(
        expressions: [String],
        independentVariables: Set<String>,
        existingVariables: Set<String>,
        existingObjectNames: Set<String>
    ) -> [String] {
        let excluded = reservedIdentifiers
            .union(independentVariables)
            .union(existingVariables)
            .union(existingObjectNames)
        let singleIndep = Set(independentVariables.filter { $0.count == 1 })

        var result: [String] = []
        var seen: Set<String> = []

        func record(_ raw: String) {
            guard !excluded.contains(raw), !seen.contains(raw), isValidParameterName(raw) else { return }
            seen.insert(raw)
            result.append(raw)
        }

        func inspectVariable(_ name: String, bound: Set<String>) {
            if bound.contains(name) || excluded.contains(name) { return }
            // 与 Expr.lookup 一致：若用户输入 kx / ax / sin(at) 这样将参数与自变量连写的纯 ASCII 字母串
            // （且不是已知希腊字母），拆分为单字母再提取参数，避免误把 "kx" 当作整体滑块名。
            if name.count > 1,
               !ExprParser.greek.contains(name),
               name.allSatisfy({ $0.isASCII && $0.isLetter }),
               name.contains(where: { singleIndep.contains(String($0)) }) {
                for ch in name {
                    let s = String(ch)
                    if !bound.contains(s) { record(s) }
                }
                return
            }
            record(name)
        }

        func walk(_ expr: Expr, bound: Set<String>) {
            switch expr {
            case .number:
                break
            case .variable(let name):
                inspectVariable(name, bound: bound)
            case .negate(let inner):
                walk(inner, bound: bound)
            case .binary(_, let lhs, let rhs):
                walk(lhs, bound: bound)
                walk(rhs, bound: bound)
            case .integral(let v, let lower, let upper, let body):
                walk(lower, bound: bound)
                walk(upper, bound: bound)
                var nextBound = bound
                nextBound.insert(v)
                walk(body, bound: nextBound)
            case .call(let fn, let args):
                // 几何度量函数的参数是对象名，不视为滑块参数
                if geometryFunctions.contains(fn) { return }
                // x(A) / y(A) 若参数是已有对象名，则是坐标度量；否则当作乘法展开检查子表达式
                if (fn == "x" || fn == "y"), args.count == 1,
                   case .variable(let argName) = args[0], existingObjectNames.contains(argName) || argName.first?.isUppercase == true {
                    return
                }
                // 非内置单参数调用：若 fn 不是已有对象或 S_<对象>，视为隐式乘法中的变量检查
                if !ExprParser.isBuiltinFunction(fn) {
                    let isSeqSum = fn.hasPrefix("S_") && existingObjectNames.contains(String(fn.dropFirst(2)))
                    if !existingObjectNames.contains(fn) && !isSeqSum && fn != "S" {
                        inspectVariable(fn, bound: bound)
                    }
                }
                for arg in args { walk(arg, bound: bound) }
            }
        }

        for src in expressions {
            let trimmed = src.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty, let ast = try? ExprParser.parse(trimmed) else { continue }
            walk(ast, bound: [])
        }
        return result
    }

    /// 便捷重载：直接从 Sketch 提取已有滑块变量与对象名
    public static func missingParameters(
        expressions: [String],
        independentVariables: Set<String>,
        in sketch: Sketch
    ) -> [String] {
        missingParameters(
            expressions: expressions,
            independentVariables: independentVariables,
            existingVariables: Set(Solver.variables(of: sketch).keys),
            existingObjectNames: Set(sketch.objects.map(\.name))
        )
    }

    /// 检查名称是否符合滑块命名规范（与 EditorModel.sliderNameProblem 保持一致）
    public static func isValidParameterName(_ name: String) -> Bool {
        guard let first = name.first, first.isLetter,
              name.allSatisfy({ $0.isLetter || $0.isNumber || $0 == "_" }) else { return false }
        if reservedIdentifiers.contains(name) { return false }
        if ExprParser.mathFunctions.contains(name) || ExprParser.otherFunctions.contains(name) { return false }
        return true
    }

    /// 计算 y = f(x) 在可见区间内的性质（零点、极值点、与 y 轴交点），各最多返回 limit 个
    public static func properties(
        expr source: String,
        xMin: Double?,
        xMax: Double?,
        visibleX: ClosedRange<Double>,
        variables: [String: Double],
        limit: Int = 3
    ) -> CurveProperties? {
        guard let ast = try? ExprParser.parse(source) else { return nil }
        let lo = max(xMin ?? visibleX.lowerBound, visibleX.lowerBound)
        let hi = min(xMax ?? visibleX.upperBound, visibleX.upperBound)
        guard hi.isFinite, lo.isFinite, hi > lo else { return nil }

        let fn = FunctionGeom(form: .graph(ast), tMin: lo, tMax: hi, variables: variables)
        let mid = (lo + hi) / 2

        // 与 y 轴交点：x = 0 落在有效区间内且函数值有限
        var yIntercept: Vec2? = nil
        if lo <= 1e-12 && hi >= -1e-12, let p0 = fn.point(at: 0), p0.y.isFinite {
            yIntercept = Vec2(0, abs(p0.y) < 1e-12 ? 0 : p0.y)
        }

        // 含定积分的表达式单点求值代价很高，跳过 8000 点数值扫描以避免输入卡顿
        if containsIntegral(ast) {
            return CurveProperties(zeros: [], totalZeros: 0, extrema: [], totalExtrema: 0, yIntercept: yIntercept)
        }

        let allZeros = FunctionFeatures.zeros(fn)
        let pickedZeros = pickNearest(allZeros, to: mid, limit: limit)

        let rawExtrema = FunctionFeatures.extrema(fn)
        let classifiedExtrema: [CurveExtremum] = rawExtrema.compactMap { pt in
            guard let isMax = classifyExtremum(fn, at: pt, span: hi - lo) else { return nil }
            return CurveExtremum(point: pt, isMaximum: isMax)
        }
        let pickedExtrema = pickNearestExtrema(classifiedExtrema, to: mid, limit: limit)

        return CurveProperties(
            zeros: pickedZeros,
            totalZeros: allZeros.count,
            extrema: pickedExtrema,
            totalExtrema: classifiedExtrema.count,
            yIntercept: yIntercept
        )
    }

    /// 式子开头多写的 "y ="（输入框左边已经有了）
    public static func droppingLeftSide(_ s: String, _ name: String = "y") -> String {
        let t = s.drop { $0 == " " }
        guard t.hasPrefix(name) else { return s }
        let r = t.dropFirst(name.count).drop { $0 == " " }
        return r.first == "=" ? String(r.dropFirst()) : s
    }

    private static func containsIntegral(_ expr: Expr) -> Bool {
        switch expr {
        case .integral: return true
        case .number, .variable: return false
        case .negate(let e): return containsIntegral(e)
        case .binary(_, let l, let r): return containsIntegral(l) || containsIntegral(r)
        case .call(_, let args): return args.contains(where: containsIntegral)
        }
    }

    /// 比较极值点左右邻域的函数值，区分极大值点与极小值点
    private static func classifyExtremum(_ fn: FunctionGeom, at pt: Vec2, span: Double) -> Bool? {
        var step = max(1e-5, min(1e-2, span * 1e-4))
        for _ in 0..<4 {
            let yl = fn.point(at: pt.x - step)?.y
            let yr = fn.point(at: pt.x + step)?.y
            if let yl, let yr, yl.isFinite, yr.isFinite {
                if yl < pt.y && yr < pt.y { return true }
                if yl > pt.y && yr > pt.y { return false }
            }
            step *= 0.2
        }
        // 单侧可求值时按有效侧判断
        let yl = fn.point(at: pt.x - 1e-5)?.y
        let yr = fn.point(at: pt.x + 1e-5)?.y
        if let y = yl ?? yr, y.isFinite, y != pt.y { return y < pt.y }
        return nil
    }

    /// 从结果中选取离视图中点最近的 limit 个点，再按 x 从小到大排序
    private static func pickNearest(_ pts: [Vec2], to center: Double, limit: Int) -> [Vec2] {
        guard pts.count > limit else { return pts }
        return pts.sorted { abs($0.x - center) < abs($1.x - center) }
            .prefix(limit)
            .sorted { $0.x < $1.x }
    }

    private static func pickNearestExtrema(_ pts: [CurveExtremum], to center: Double, limit: Int) -> [CurveExtremum] {
        guard pts.count > limit else { return pts }
        return pts.sorted { abs($0.point.x - center) < abs($1.point.x - center) }
            .prefix(limit)
            .sorted { $0.point.x < $1.point.x }
    }
}
