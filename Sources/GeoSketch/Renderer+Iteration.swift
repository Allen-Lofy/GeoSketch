import AppKit
import GeoKernel

extension SketchRenderer {
    /// 渲染 / 导出时实际需要绘制的迭代副本（onlyLast 时只保留最后一层）
    static func renderableCopies(of geo: Geometry) -> [IterationCopy] {
        guard case .iterationCopies(let ig) = geo else { return [] }
        return ig.visibleCopies
    }

    func drawIterationCopies(_ geo: Geometry, selected: Bool, hovered: Bool, in ctx: some DrawingSurface) {
        let copies = Self.renderableCopies(of: geo)
        guard !copies.isEmpty else { return }
        let byId = Dictionary(sketch.objects.map { ($0.id, ($0, Self.layer(of: $0))) }, uniquingKeysWith: { a, _ in a })
        // 副本内按原对象图层从底到顶绘制（填充/多边形 → 线/圆/曲线 → 点），避免相互遮挡
        for layer in 2...4 {
            for copy in copies {
                for item in copy.items {
                    guard let (srcObj, srcLayer) = byId[item.sourceID], srcLayer == layer else { continue }
                    drawGeometry(item.geometry, of: srcObj, selected: selected, hovered: hovered, in: ctx)
                }
            }
        }
    }
}
