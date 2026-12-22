import AppKit
import GeoKernel

/// 拖动、动画时不变的那部分画面。每一帧和上一帧比较，图形或样式变了的对象记为“在动”（只增不减）；
/// 其余对象的图形画进一张缓存的图，每帧直接贴上去，再在上面画在动的对象、全部标注（标注会互相避让，一直重画）。
/// 画面平移缩放、选择或悬停变了、又有对象开始动时重画缓存。在动的对象这时总在不动的对象上面，松手后恢复原来的层次
@MainActor
final class StillLayer {
    private struct Key: Equatable {
        var view: ViewState, size: CGSize, scale: CGFloat, background: RGBA
        var selection: Set<UUID>, hover: UUID?, showHidden: Bool, showInk: Bool
        var pressedButton: UUID?, activeButtons: Set<UUID>
    }
    private var key: Key?
    private var cached: CGImage?
    private var last: [UUID: (GeoObject, Geometry?)] = [:]
    private(set) var moving: Set<UUID> = []
    /// 上一次完整画一帧用的时间（秒）
    var fullDrawTime: Double = 0

    /// 完整地画了一帧（没有在拖动）：记下这一帧，丢掉缓存
    func reset(_ r: SketchRenderer) {
        cached = nil; key = nil; moving = []
        last = snapshot(r)
    }

    func image(for r: SketchRenderer, background: RGBA, size: CGSize, scale: CGFloat) -> CGImage? {
        guard r.opacity.isEmpty, size.width >= 1, size.height >= 1 else { return nil }
        let now = snapshot(r)
        var grew = false
        for (id, v) in now where !moving.contains(id) {
            if let old = last[id], old.0 == v.0, old.1 == v.1 { continue }
            moving.insert(id); grew = true
        }
        for id in last.keys where now[id] == nil && !moving.contains(id) { moving.insert(id); grew = true }
        last = now
        // 几乎全都在动（拖整个图形）就不用缓存了
        if moving.count * 4 > max(now.count, 1) * 3 { cached = nil; return nil }
        let k = Key(view: r.sketch.view, size: size, scale: scale, background: background, selection: r.selection, hover: r.hover, showHidden: r.showHidden, showInk: r.showInk, pressedButton: r.pressedButton, activeButtons: r.activeButtons)
        if let cached, !grew, k == key { return cached }
        let w = Int((size.width * scale).rounded()), h = Int((size.height * scale).rounded())
        guard let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0,
                                  space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue)
        else { return nil }
        ctx.scaleBy(x: scale, y: scale)
        ctx.setFillColor(background.cgColor)
        ctx.fill(CGRect(origin: .zero, size: size))
        var still = r
        still.shapes = Set(now.keys).subtracting(moving)
        still.labels = false
        still.draw(in: ctx)
        cached = ctx.makeImage()
        key = k
        return cached
    }

    private func snapshot(_ r: SketchRenderer) -> [UUID: (GeoObject, Geometry?)] {
        var out: [UUID: (GeoObject, Geometry?)] = [:]
        out.reserveCapacity(r.sketch.objects.count)
        for o in r.sketch.objects { out[o.id] = (o, r.geometry[o.id]) }
        return out
    }
}
