import Foundation

extension Vec3 {
    public static let zero = Vec3(0, 0, 0)
    public static let unitX = Vec3(1, 0, 0)
    public static let unitY = Vec3(0, 1, 0)
    public static let unitZ = Vec3(0, 0, 1)
    public var isFinite: Bool { x.isFinite && y.isFinite && z.isFinite }
    var unit: Vec3 { length > geoEpsilon ? self * (1 / length) : .zero }
    /// 尽量保留世界 x 方向，保证水平面默认以 x、y 为基。
    var perpendicular: Vec3 {
        let a: Vec3 = abs(x) < 0.95 ? .unitX : .unitY
        return (a - self * dot(a)).unit
    }
}

public struct SpaceView: Codable, Equatable, Sendable {
    public enum Projection: Codable, Equatable, Sendable {
        case parallel
        case perspective(distance: Double)
    }

    public enum Preset: String, CaseIterable, Codable, Sendable {
        case oblique, front, side, top, isometric
    }

    public var yaw: Double { didSet { preset = nil } }
    public var pitch: Double { didSet { preset = nil } }
    public var scale: Double
    public var center: Vec3
    public var projection: Projection
    public private(set) var preset: Preset?

    public init(preset: Preset = .isometric, scale: Double = 50, center: Vec3 = .zero, projection: Projection = .parallel) {
        self.scale = scale
        self.center = center
        self.projection = projection
        yaw = 0
        pitch = 0
        apply(preset)
    }

    public mutating func apply(_ preset: Preset) {
        switch preset {
        case .front: yaw = 0; pitch = 0
        case .side: yaw = -90; pitch = 0
        case .top: yaw = -90; pitch = 90
        case .isometric: yaw = 45; pitch = atan(1 / sqrt(2)) * 180 / .pi
        case .oblique:
            // 只用于从斜二测转为自由旋转时的起始角：和斜二测最接近的正交视角
            // （x 轴在屏幕上指向左下、长度约一半，y 向右，z 向上），切换时画面不跳
            let k = 0.5 / sqrt(2.0)
            yaw = asin(k) * 180 / .pi
            pitch = asin(k / cos(asin(k))) * 180 / .pi
        }
        self.preset = preset
    }

    enum CodingKeys: String, CodingKey { case yaw, pitch, scale, center, projection, preset }
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let selected = try c.decodeIfPresent(Preset.self, forKey: .preset)
        self.init(preset: selected ?? .isometric)
        scale = try c.decodeIfPresent(Double.self, forKey: .scale) ?? scale
        center = try c.decodeIfPresent(Vec3.self, forKey: .center) ?? center
        projection = try c.decodeIfPresent(Projection.self, forKey: .projection) ?? projection
        if selected == nil {
            if let y = try c.decodeIfPresent(Double.self, forKey: .yaw) { yaw = y }
            if let p = try c.decodeIfPresent(Double.self, forKey: .pitch) { pitch = p }
            if c.contains(.yaw) || c.contains(.pitch) { preset = nil }
        }
    }

    /// 屏幕原点在左下，深度越大越近。透视时返回透视除法后的深度，可沿屏幕直线插值。
    public func project(_ p: Vec3, in size: CGSize) -> (point: CGPoint, depth: Double) {
        let q = SpaceCamera(self, size).project(p)
        return (CGPoint(x: q.x, y: q.y), q.z)
    }

    /// 穿过屏幕上一点的视线，d 指向眼睛
    public func ray(_ screen: CGPoint, in size: CGSize) -> (p: Vec3, d: Vec3) {
        let c = SpaceCamera(self, size)
        let offset = c.dx * ((screen.x - size.width / 2) / scale) + c.dy * ((screen.y - size.height / 2) / scale)
        return (center + offset, c.towardEye - offset * c.inverseDistance)
    }

    public func unproject(_ screen: CGPoint, in size: CGSize, onPlane point: Vec3 = .zero,
                          normal: Vec3 = .unitZ) -> Vec3? {
        let c = SpaceCamera(self, size)
        let x = (screen.x - size.width / 2) / scale
        let y = (screen.y - size.height / 2) / scale
        let offset = c.dx * x + c.dy * y
        let dir = c.towardEye - offset * c.inverseDistance
        let denominator = dir.dot(normal)
        guard abs(denominator) > geoEpsilon else { return nil }
        let depth = (point - center - offset).dot(normal) / denominator
        let p = center + offset + dir * depth
        return p.isFinite && c.weight(p) > 0 ? p : nil
    }
}

/// 投影矩阵的三行以及逆矩阵的三列。构建可见性时整帧共用。
struct SpaceCamera {
    let view: SpaceView
    let size: CGSize
    let right, up, depth, dx, dy, towardEye: Vec3
    let inverseDistance: Double

    init(_ view: SpaceView, _ size: CGSize) {
        self.view = view
        self.size = size
        if case .perspective(let d) = view.projection, d > geoEpsilon { inverseDistance = 1 / d }
        else { inverseDistance = 0 }
        if view.preset == .oblique {
            // 课本的空间直角坐标系：x 轴画向左下 45°、长度减半（指向看的人），y 向右，z 向上（右手系）。
            // 屏幕坐标 (y − kx, z − kx)。二维立体模板的“左右、纵深”对应这里的 y、−x
            let k = 0.5 / sqrt(2.0)
            right = Vec3(-k, 1, 0)
            up = Vec3(-k, 0, 1)
            depth = .unitX
            dx = .unitY
            dy = .unitZ
            towardEye = Vec3(1, k, k)
        } else {
            let a = view.yaw * .pi / 180, b = view.pitch * .pi / 180
            depth = Vec3(cos(a) * cos(b), sin(a) * cos(b), sin(b))
            right = Vec3(-sin(a), cos(a), 0)
            up = depth.cross(right)
            dx = right
            dy = up
            towardEye = depth
        }
    }

    func weight(_ p: Vec3) -> Double { 1 - depth.dot(p - view.center) * inverseDistance }

    func project(_ p: Vec3) -> Vec3 {
        let r = p - view.center, z = depth.dot(r), w = 1 - z * inverseDistance
        return Vec3(size.width / 2 + view.scale * right.dot(r) / w,
                    size.height / 2 + view.scale * up.dot(r) / w, z / w)
    }
}
