import Foundation

extension SpaceMesh.Surface {
    public enum Contour: Equatable, Sendable {
        case circle(center: Vec3, normal: Vec3, radius: Double)
        case generator(Vec3, Vec3)
    }

    /// 用视线与切平面相切的条件求轮廓。先在世界坐标中解，斜投影下仍使用实际视线。
    public func contours(in view: SpaceView) -> [Contour] {
        let camera = SpaceCamera(view, CGSize(width: 0, height: 0))
        let inv = camera.inverseDistance
        switch self {
        case .sphere(let o, let r):
            let eye = camera.towardEye + (view.center - o) * inv
            guard eye.length > r * inv else { return [] }
            let shift = r * r * inv / eye.length
            return [.circle(center: o + eye.unit * shift, normal: eye.unit, radius: sqrt(r * r - shift * shift))]
        case .revolution(let o, let w, let h, let r, let t):
            let eye = camera.towardEye + (view.center - o) * inv
            let axial = eye.dot(w), radial = eye - w * axial
            guard radial.length > geoEpsilon else { return [] }
            // 侧面法向为径向单位向量减去斜率乘轴向单位向量。
            let cosine = (r * inv + (t - r) / h * axial) / radial.length
            guard abs(cosine) < 1 else { return [] }
            let u = radial.unit, v = w.cross(u)
            return [-1.0, 1.0].map { sign in
                let d = u * cosine + v * (sign * sqrt(1 - cosine * cosine))
                return .generator(o + d * r, o + w * h + d * t)
            }
        }
    }
}
