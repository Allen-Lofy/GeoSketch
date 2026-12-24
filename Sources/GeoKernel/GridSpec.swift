import Foundation

extension Definition {
    /// 坐标系、放在画板上的坐标轴共有的部分（名字、刻度、箭头这些）
    public var axesPart: AxesSpec? {
        get {
            switch self {
            case .axes(let s): return s
            case .grid(let g): return g.axes
            default: return nil
            }
        }
        set {
            guard let newValue else { return }
            switch self {
            case .axes: self = .axes(newValue)
            case .grid(var g): g.axes = newValue; self = .grid(g)
            default: break
            }
        }
    }
}

/// 放在画板上的网格、坐标轴：普通对象，可以放多个、拖动、删除，和“画板的坐标系”互不影响。
/// 大小按格子数算，坐标都相对自己的原点
public struct GridSpec: Codable, Equatable, Sendable {
    /// 自己的原点在画板上的位置
    public var origin: Vec2
    /// 一格的宽和高（数学单位）
    public var cell = Vec2(1, 1)
    /// 原点左、右、下、上各有几格
    public var left = 0, right = 8, down = 0, up = 6
    public var showGrid = true
    /// 每几格画一条粗线，0 表示不画
    public var major = 0
    /// 坐标轴的部分：画不画、刻度、数字、箭头、名字（范围和间距按格子算，不看这里的）
    public var axes = AxesSpec(showXAxis: false, showYAxis: false)

    public init(origin: Vec2, columns: Int = 8, rows: Int = 6) {
        self.origin = origin; right = columns; up = rows
        normalize()
    }

    /// 原点在中间的坐标轴
    public static func frame(origin: Vec2, columns: Int = 10, rows: Int = 10) -> GridSpec {
        var s = GridSpec(origin: origin)
        (s.left, s.right, s.down, s.up) = (columns / 2, columns - columns / 2, rows / 2, rows - rows / 2)
        s.showGrid = false
        (s.axes.showXAxis, s.axes.showYAxis) = (true, true)
        s.normalize()
        return s
    }

    public var hasAxes: Bool { axes.showXAxis || axes.showYAxis }
    public var columns: Int { left + right }
    public var rows: Int { down + up }
    public var lo: Vec2 { origin - Vec2(Double(left) * cell.x, Double(down) * cell.y) }
    public var hi: Vec2 { origin + Vec2(Double(right) * cell.x, Double(up) * cell.y) }

    public static let maxCells = 200

    /// 各个方向 0 格以上，一共 1…200 格；格子有大小
    public mutating func normalize() {
        func fit(_ a: inout Int, _ b: inout Int) {
            a = min(Self.maxCells, max(0, a)); b = min(Self.maxCells - a, max(0, b))
            if a + b == 0 { b = 1 }
        }
        fit(&left, &right); fit(&down, &up)
        major = min(50, max(0, major))
        cell = Vec2(cell.x.isFinite && cell.x > 1e-6 ? cell.x : 1, cell.y.isFinite && cell.y > 1e-6 ? cell.y : 1)
    }

    /// 网格线（画板坐标）。粗线从原点数起
    public var lines: [(a: Vec2, b: Vec2, major: Bool)] {
        guard showGrid else { return [] }
        let l = lo, h = hi
        func heavy(_ i: Int) -> Bool { major > 0 && i % major == 0 }
        return (-left...right).map { i in let x = origin.x + Double(i) * cell.x; return (Vec2(x, l.y), Vec2(x, h.y), heavy(i)) }
            + (-down...up).map { i in let y = origin.y + Double(i) * cell.y; return (Vec2(l.x, y), Vec2(h.x, y), heavy(i)) }
    }

    /// 交给坐标系的画法用：以自己的原点为 0 的有限坐标轴；有箭头时正方向多伸出半格
    public var axesSpec: AxesSpec {
        var s = axes
        s.showGrid = false; s.polar = false
        s.xFinite = true; s.yFinite = true
        let more = s.showArrows ? 0.6 : 0
        s.xMin = -Double(left) * cell.x; s.xMax = (Double(right) + more) * cell.x
        s.yMin = -Double(down) * cell.y; s.yMax = (Double(up) + more) * cell.y
        s.setStep(axis: 0, cell.x, ""); s.setStep(axis: 1, cell.y, "")
        return s
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.init(origin: try c.decode(Vec2.self, forKey: .origin))
        cell = try c.decodeIfPresent(Vec2.self, forKey: .cell) ?? cell
        left = try c.decodeIfPresent(Int.self, forKey: .left) ?? left
        right = try c.decodeIfPresent(Int.self, forKey: .right) ?? right
        down = try c.decodeIfPresent(Int.self, forKey: .down) ?? down
        up = try c.decodeIfPresent(Int.self, forKey: .up) ?? up
        showGrid = try c.decodeIfPresent(Bool.self, forKey: .showGrid) ?? showGrid
        major = try c.decodeIfPresent(Int.self, forKey: .major) ?? major
        axes = try c.decodeIfPresent(AxesSpec.self, forKey: .axes) ?? axes
        normalize()
    }
}
