import Foundation

// MARK: - 反投影与附着参数（和求解、投影使用同一套基向量）

extension SpaceView {
    public var screenNormal: Vec3 { SpaceCamera(self, CGSize(width: 0, height: 0)).depth }

    public func placement(_ screen: CGPoint, in size: CGSize) -> Vec3? {
        unproject(screen, in: size) ?? unproject(screen, in: size, normal: screenNormal)
    }

    /// 先在屏幕上取最近点，再解透视除法得到世界参数。不能直接把像素比例当成棱上的比例。
    public func nearestParameter(_ screen: CGPoint, in size: CGSize, p: Vec3, d: Vec3, kind: LineKind) -> Double? {
        let c = SpaceCamera(self, size)
        let r = p - center, w = c.weight(p), dw = -c.depth.dot(d) * c.inverseDistance
        let a = Vec2(r.dot(c.right), r.dot(c.up)), b = Vec2(d.dot(c.right), d.dot(c.up))
        let axis = b * w - a * dw
        let q = Vec2(screen.x - size.width / 2, screen.y - size.height / 2) / scale
        let denominator = (b - q * dw).dot(axis)
        guard abs(denominator) > 1e-20 else { return nil }
        var t = (q * w - a).dot(axis) / denominator
        if kind != .line { t = max(0, t) }
        if kind.isFinite { t = min(1, t) }
        return t.isFinite && w + t * dw > 0 ? t : nil
    }

    public func planeCoordinates(_ screen: CGPoint, in size: CGSize, on geometry: SpaceGeometry) -> Vec2? {
        guard case .plane(let p, let n, let u, let v) = geometry.supportingPlane,
              let hit = unproject(screen, in: size, onPlane: p, normal: n) else { return nil }
        return Vec2((hit - p).dot(u), (hit - p).dot(v))
    }

    /// 面上离鼠标最近的点：拖到面外时停在边上
    public func closestPoint(_ screen: CGPoint, in size: CGSize, outline f: [Vec3]) -> Vec3? {
        let n = spaceAreaVector(f).unit
        guard f.count > 2, n != .zero else { return nil }
        if let hit = unproject(screen, in: size, onPlane: f[0], normal: n), spaceContains(f, hit) { return hit }
        var best: (error: Double, point: Vec3)?
        for i in f.indices {
            let p = f[i], d = f[(i + 1) % f.count] - p
            guard let t = nearestParameter(screen, in: size, p: p, d: d, kind: .segment) else { continue }
            let q = p + d * t, s = project(q, in: size).point
            let error = Vec2(s.x - screen.x, s.y - screen.y).lengthSquared
            if best == nil || error < best!.error { best = (error, q) }
        }
        return best?.point
    }

    /// 面内的两条基边不一定垂直。拖出边界时吸附到最近的边，避免产生未定义点。
    public func faceAttachment(_ screen: CGPoint, in size: CGSize, mesh: SpaceMesh, index: Int) -> SpaceAttachment? {
        guard mesh.faces.indices.contains(index) else { return nil }
        let f = mesh.faces[index].map { mesh.vertices[$0] }
        let a = f[0], u = f[1] - a, v = f[f.count - 1] - a, n = u.cross(v)
        guard n.length > geoEpsilon,
              var hit = unproject(screen, in: size, onPlane: a, normal: n.unit) else { return nil }
        if !spaceContains(f, hit) {
            var best = Double.infinity
            for i in f.indices {
                let p = f[i], d = f[(i + 1) % f.count] - p
                guard let t = nearestParameter(screen, in: size, p: p, d: d, kind: .segment) else { continue }
                let candidate = p + d * t
                let dist = project(candidate, in: size).point
                let error = Vec2(dist.x - screen.x, dist.y - screen.y).lengthSquared
                if error < best { best = error; hit = candidate }
            }
        }
        let delta = hit - a
        return .face(index: index, u: delta.cross(v).dot(n) / n.dot(n), v: u.cross(delta).dot(n) / n.dot(n))
    }
}

// MARK: - 编辑时的表达式依赖

extension SpaceObject {
    /// 动态测量文本也随被测对象复制、删除。普通标注仅在复制时补齐引用。
    public func parents(in scene: SpaceScene, includeLabel: Bool = true) -> Set<UUID> {
        var ids = Set(definition.dependencies)
        let names = Dictionary(scene.objects.map { ($0.name, $0.id) }, uniquingKeysWith: { a, _ in a })
        func collect(_ source: String, except bound: Set<String> = []) {
            guard let e = try? ExprParser.parse(source) else { return }
            e.collectSpaceParents(names, into: &ids)
            for o in scene.objects where o.definition.kind == .slider && !bound.contains(o.name) && e.variableLetters.contains(o.name) {
                ids.insert(o.id)
            }
        }
        let (sources, bound) = definition.expressions
        for s in sources { collect(s, except: bound) }
        if includeLabel || definition.kind == .text, let text = label.text {
            var rest = Substring(text)
            while let start = rest.range(of: "{{"),
                  let end = rest.range(of: "}}", range: start.upperBound..<rest.endIndex) {
                collect(String(rest[start.upperBound..<end.lowerBound].prefix { $0 != ":" }))
                rest = rest[end.upperBound...]
            }
        }
        return ids
    }

    public mutating func renameReferences(_ names: [String: String]) {
        guard !names.isEmpty else { return }
        if let text = label.text { label.text = Sketch.renamingDynamic(text, names, calls: []) }
        if case .net(let solid, let pattern, let amount) = definition {
            definition = .net(solid: solid, pattern: pattern, amount: Sketch.replacing(amount, names, calls: []))
        }
        let bound = definition.expressions.bound
        func swap(_ s: inout String) { s = Sketch.replacing(s, names.filter { !bound.contains($0.key) }, calls: []) }
        if case .surface(var s) = definition {
            for k in [\SpaceSurfaceSpec.x, \.y, \.z, \.u0, \.u1, \.v0, \.v1] { swap(&s[keyPath: k]) }
            definition = .surface(s)
        }
        if case .curve(var c) = definition {
            for k in [\SpaceCurveSpec.x, \.y, \.z, \.t0, \.t1] { swap(&c[keyPath: k]) }
            definition = .curve(c)
        }
        if case .point(let x, let y, let z) = definition {
            func replace(_ s: String) -> String { Sketch.replacing(s, names, calls: []) }
            definition = .point(x: replace(x), y: replace(y), z: replace(z))
        }
    }
}
