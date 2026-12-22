import SwiftUI
import GeoKernel

/// 三维小图：把整个场景画在一小块白底上
enum SpacePreset {
    @MainActor
    static func draw(_ s: SpaceScene, in ctx: some DrawingSurface, size small: CGSize, shrink: Double = 1.5) {
        // 按大一些的图画好再缩小，字和点不会显得太大、挤在一起
        let size = CGSize(width: small.width * shrink, height: small.height * shrink)
        ctx.saveGState()
        ctx.scaleBy(x: 1 / shrink, y: 1 / shrink)
        defer { ctx.restoreGState() }
        guard let b = SpaceFigure.box(s), b.width > 0 else { return }
        let k = min((size.width - 48) / b.width, (size.height - 56) / b.height)
        let w = b.width * k, h = b.height * k
        let spec = ImageSpec(center: .zero, width: b.width, height: b.height, data: Data(), space: s)
        SpaceFigure.draw(spec, in: CGRect(x: (size.width - w) / 2, y: (size.height - h) / 2, width: w, height: h), ctx: ctx)
    }
}

extension SpaceEditorModel: TemplateHost {
    var isSpaceBoard: Bool { true }
    var hasTemplateSelection: Bool { !selection.isEmpty }
    var hasTemplateContent: Bool { !scene.objects.isEmpty }

    /// 放进当前场景。空场景连同坐标轴、视角、动画一起用；已经有图形时放到右边
    func insertTemplate(_ t: SketchTemplate) {
        guard let source = t.space else { status.message = "“\(t.name)”是平面图形，请在二维画板里插入"; return }
        var s = source.renewed().textPlaced(in: viewSize)
        let empty = scene.objects.isEmpty
        if !empty {
            let used = extent(scene, geometry), new = extent(s, SpaceSolver.solve(s))
            s = s.shifted(y: ((used.upperBound - new.lowerBound + 1) * 2).rounded(.up) / 2) ?? s
        }
        activeSheet = nil
        tool = .select
        // 视角只留一条动画
        let turning = scene.motion.contains { $0.target == nil }
        insert(s.objects, motion: s.motion.filter { !(turning && $0.target == nil) }, action: "放入" + t.name)
        selection = []
        if empty {
            updateScene {
                $0.axes = s.axes
                if s.view != .standard { $0.view = s.view }
            }
            // 带度数的角：告诉人度数在哪改
            let angle = scene.objects.contains { o in
                if case .angle? = geometry[o.id] { return o.label.visible && canEditAngle(o.id) } else { return false }
            }
            status.message = (angle ? "单击标着度数的角，右侧可以改度数；点、线的端点、平面的角都能拖" : "点、线的端点、平面的角都能拖")
                + (s.axes.showAxes ? "" : "；坐标轴已收起，顶栏可以再打开")
        } else { status.message = "已放入“\(t.name)”" }
        // 新图形在画面外时把图放回画面
        let bounds = CGRect(origin: .zero, size: viewSize).insetBy(dx: -1, dy: -1)
        let points = plan.points.map(\.position) + plan.faces.flatMap(\.points)
        if points.contains(where: { !bounds.contains($0) }) { if view.preset == .oblique { resetView() } else { zoomToFit() } }
    }

    /// 刚打开来编辑的模板：文本按现在的窗口大小重新放好
    func settleTemplate(_ t: SketchTemplate?) {
        guard let t, let source = t.space, scene.objects == t.asSketch.space?.scenes[0].objects else { return }
        updateScene { $0.objects = source.textPlaced(in: viewSize).objects }
    }

    /// 图形在左右方向（y）上占的范围
    private func extent(_ s: SpaceScene, _ g: [UUID: SpaceGeometry]) -> ClosedRange<Double> {
        var ys: [Double] = []
        for o in s.objects where !o.hidden {
            if case .planePatch(let p) = o.definition { ys += p.corners.map(\.y); continue }
            switch g[o.id] ?? .undefined {
            case .point(let p): ys.append(p.y)
            case .solid(let m): ys += m.vertices.map(\.y)
            case .polygon(let pts): ys += pts.map(\.y)
            default: break
            }
        }
        return (ys.min() ?? 0)...(ys.max() ?? 0)
    }
}
