import Foundation

/// 二维向量 / 世界坐标中的点（数学坐标系，y 轴向上）
public struct Vec2: Codable, Hashable, Sendable {
    public var x: Double
    public var y: Double

    public init(_ x: Double, _ y: Double) { self.x = x; self.y = y }
    public init(x: Double, y: Double) { self.x = x; self.y = y }

    public static let zero = Vec2(0, 0)

    public static func + (a: Vec2, b: Vec2) -> Vec2 { Vec2(a.x + b.x, a.y + b.y) }
    public static func - (a: Vec2, b: Vec2) -> Vec2 { Vec2(a.x - b.x, a.y - b.y) }
    public static prefix func - (a: Vec2) -> Vec2 { Vec2(-a.x, -a.y) }
    public static func * (a: Vec2, s: Double) -> Vec2 { Vec2(a.x * s, a.y * s) }
    public static func * (s: Double, a: Vec2) -> Vec2 { Vec2(a.x * s, a.y * s) }
    public static func / (a: Vec2, s: Double) -> Vec2 { Vec2(a.x / s, a.y / s) }
    public static func += (a: inout Vec2, b: Vec2) { a = a + b }
    public static func -= (a: inout Vec2, b: Vec2) { a = a - b }

    public func dot(_ o: Vec2) -> Double { x * o.x + y * o.y }
    /// 二维叉积（z 分量）
    public func cross(_ o: Vec2) -> Double { x * o.y - y * o.x }
    public var lengthSquared: Double { x * x + y * y }
    public var length: Double { lengthSquared.squareRoot() }
    public var normalized: Vec2 { let l = length; return l > 0 ? self / l : .zero }
    /// 逆时针旋转 90°
    public var perp: Vec2 { Vec2(-y, x) }
    public func distance(to o: Vec2) -> Double { (self - o).length }
    public var isFinite: Bool { x.isFinite && y.isFinite }
    public static func lerp(_ a: Vec2, _ b: Vec2, _ t: Double) -> Vec2 { a + (b - a) * t }
}

public let geoEpsilon = 1e-9
