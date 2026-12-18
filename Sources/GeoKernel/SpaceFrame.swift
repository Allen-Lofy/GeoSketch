import Foundation

/// 空间直角坐标系：原点、三个两两正交的单位基向量、原点到三个参考点的距离。
public struct SpaceFrame: Equatable, Sendable {
    public var origin: Vec3
    public var ex, ey, ez: Vec3
    /// 原点到三个参考点的距离（z 省略时取前两个的较大者）
    public var lengths: Vec3

    public init(origin: Vec3, ex: Vec3, ey: Vec3, ez: Vec3, lengths: Vec3 = Vec3(1, 1, 1)) {
        self.origin = origin
        self.ex = ex
        self.ey = ey
        self.ez = ez
        self.lengths = lengths
    }

    public static let world = SpaceFrame(origin: .zero, ex: .unitX, ey: .unitY, ez: .unitZ, lengths: Vec3(1, 1, 1))

    /// 右手系：(ex × ey) · ez > 0
    public var isRightHanded: Bool { ex.cross(ey).dot(ez) > 0 }

    /// 点 p 在该坐标系下的坐标
    public func coordinates(of p: Vec3) -> Vec3 { components(of: p - origin) }

    /// 向量 v 在该坐标系下的分量
    public func components(of v: Vec3) -> Vec3 { Vec3(v.dot(ex), v.dot(ey), v.dot(ez)) }

    /// 第 i 条轴的单位方向（0: x, 1: y, 2: z）
    public func axisVector(_ index: Int) -> Vec3 { index == 0 ? ex : index == 1 ? ey : ez }

    /// 第 i 条轴画出来的长度：对应 lengths + max(0.6, 25%)
    public func axisLength(_ index: Int) -> Double {
        let l = index == 0 ? lengths.x : index == 1 ? lengths.y : lengths.z
        return l + Swift.max(0.6, l * 0.25)
    }

    /// 夹角余弦绝对值小于 1e-6 认为垂直
    public static let orthoTolerance = 1e-6

    /// 以 origin 为原点，原点指向 x、y、z 为坐标轴正方向建系；z 省略时 ez = ex × ey。
    public static func make(origin: Vec3, x: Vec3, y: Vec3, z: Vec3? = nil) -> SpaceFrame? {
        guard origin.isFinite, x.isFinite, y.isFinite, z?.isFinite ?? true else { return nil }
        let vx = x - origin, vy = y - origin
        let lx = vx.length, ly = vy.length
        guard lx > geoEpsilon, ly > geoEpsilon else { return nil }
        let ex = vx * (1 / lx), ey = vy * (1 / ly)
        guard abs(ex.dot(ey)) < orthoTolerance else { return nil }
        if let z {
            let vz = z - origin
            let lz = vz.length
            guard lz > geoEpsilon else { return nil }
            let ez = vz * (1 / lz)
            guard abs(ex.dot(ez)) < orthoTolerance, abs(ey.dot(ez)) < orthoTolerance else { return nil }
            return SpaceFrame(origin: origin, ex: ex, ey: ey, ez: ez, lengths: Vec3(lx, ly, lz))
        }
        let ez = ex.cross(ey).unit
        guard ez.length > 0.5 else { return nil }
        return SpaceFrame(origin: origin, ex: ex, ey: ey, ez: ez, lengths: Vec3(lx, ly, Swift.max(lx, ly)))
    }

    /// 说明建系失败的原因（供界面提示）；可以建系时返回 nil。
    public static func problem(origin: Vec3, x: Vec3, y: Vec3, z: Vec3? = nil,
                               originName: String = "O", xName: String = "X", yName: String = "Y",
                               zName: String? = nil) -> String? {
        guard origin.isFinite, x.isFinite, y.isFinite, z?.isFinite ?? true else { return "点的位置未定义，不能作坐标轴" }
        let vx = x - origin, vy = y - origin
        let lx = vx.length, ly = vy.length
        if lx <= geoEpsilon { return "\(originName) 和 \(xName) 两个点重合，不能作 x 轴" }
        if ly <= geoEpsilon { return "\(originName) 和 \(yName) 两个点重合，不能作 y 轴" }
        let ex = vx * (1 / lx), ey = vy * (1 / ly)
        if abs(ex.dot(ey)) >= orthoTolerance { return "\(originName)\(xName) 和 \(originName)\(yName) 不垂直，不能作坐标轴" }
        if let z {
            let zn = zName ?? "Z"
            let vz = z - origin
            let lz = vz.length
            if lz <= geoEpsilon { return "\(originName) 和 \(zn) 两个点重合，不能作 z 轴" }
            let ez = vz * (1 / lz)
            if abs(ex.dot(ez)) >= orthoTolerance { return "\(originName)\(xName) 和 \(originName)\(zn) 不垂直，不能作坐标轴" }
            if abs(ey.dot(ez)) >= orthoTolerance { return "\(originName)\(yName) 和 \(originName)\(zn) 不垂直，不能作坐标轴" }
        }
        return nil
    }
}
