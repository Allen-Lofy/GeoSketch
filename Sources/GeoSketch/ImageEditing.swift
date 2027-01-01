import AppKit
import GeoKernel

// 缓存只看原图和修图内容。拖动、旋转和缩放不会反复合成位图。
@MainActor
extension ImageCache {
    private struct Entry {
        let original, result: CGImage
        let crop: ImageBox
        let patches: [ImagePatch]
    }
    private static var recent: [Entry] = []
    static let maxPixels = 40_000_000

    static func composite(_ g: ImageGeom) -> CGImage? {
        guard let src = image(g.data) else { return nil }
        let box = g.crop
        if box == .full && g.patches.isEmpty { return src }
        if let i = recent.firstIndex(where: { $0.original === src && $0.crop == box && $0.patches == g.patches }) {
            let hit = recent.remove(at: i)
            recent.append(hit)
            return hit.result
        }
        // 手机的 4800 万像素照片超过上限：缩小了合成，不能让图消失
        let fw = Double(src.width) * box.size.x, fh = Double(src.height) * box.size.y
        let k = min(1, (Double(maxPixels) / max(1, fw * fh)).squareRoot(), 32768 / max(1, fw, fh))
        let w = max(1, Int((fw * k).rounded())), h = max(1, Int((fh * k).rounded()))
        #if os(WASI)
        let ctx = CGContext(width: w, height: h)
        #else
        guard let ctx = bitmap(w, h) else { return nil }
        #endif
        let sx = Double(w) / box.size.x, sy = Double(h) / box.size.y
        let x = -box.lo.x * sx, y = -box.lo.y * sy
        ctx.draw(src, in: CGRect(x: x, y: y, width: sx, height: sy))
        ctx.translateBy(x: x, y: y)
        ctx.scaleBy(x: sx, y: sy)
        for patch in g.patches {
            ctx.setFillColor(patch.color.cgColor)
            switch patch.shape {
            case .box(let b):
                if b.valid { ctx.fill(CGRect(x: b.lo.x, y: b.lo.y, width: b.size.x, height: b.size.y)) }
            case .stroke(let path, let r):
                guard let first = path.first, r.x > 0, r.y > 0 else { continue }
                ctx.saveGState()
                ctx.scaleBy(x: r.x, y: r.y)
                if path.count == 1 {
                    ctx.fillEllipse(in: CGRect(x: first.x / r.x - 1, y: first.y / r.y - 1, width: 2, height: 2))
                } else {
                    ctx.setStrokeColor(patch.color.cgColor)
                    ctx.setLineWidth(2)
                    ctx.setLineCap(.round)
                    ctx.setLineJoin(.round)
                    ctx.beginPath()
                    ctx.addLines(between: path.map { CGPoint(x: $0.x / r.x, y: $0.y / r.y) })
                    ctx.strokePath()
                }
                ctx.restoreGState()
            }
        }
        #if os(WASI)
        guard let bytes = ctx.imageBytes(w, h) else { return nil }
        let output = CGImage(pixels: bytes, width: w, height: h)
        #else
        guard let output = ctx.makeImage() else { return nil }
        #endif
        recent.append(Entry(original: src, result: output, crop: box, patches: g.patches))
        while recent.count > 1 && (recent.count > 8 || recent.reduce(0, { $0 + $1.result.width * $1.result.height }) > 16_000_000) {
            recent.removeFirst()
        }
        return output
    }

    #if !os(WASI)
    private static func bitmap(_ w: Int, _ h: Int) -> CGContext? {
        CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4,
                  space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
    }
    #endif

    /// 只读目标周围的一块。像素行从上往下，图片局部坐标从下往上。
    static func sample(_ spec: ImageSpec, around box: ImageBox, exact: Bool = false) -> RGBA? {
        guard let img = composite(ImageGeom(spec)) else { return nil }
        let visible = spec.visibleBox
        func pixel(_ p: Vec2) -> Vec2 {
            let d = p - visible.lo
            return Vec2(d.x * Double(img.width) / visible.size.x, d.y * Double(img.height) / visible.size.y)
        }
        let lo = pixel(box.lo), hi = pixel(box.hi)
        let extra = exact ? 0 : 3
        let x = min(img.width - 1, max(0, Int(floor(lo.x)) - extra))
        let y = min(img.height - 1, max(0, Int(floor(lo.y)) - extra))
        let width = exact ? 1 : max(1, min(img.width, Int(ceil(hi.x)) + extra) - x)
        let height = exact ? 1 : max(1, min(img.height, Int(ceil(hi.y)) + extra) - y)
        let factor = min(1, 1024 / Double(max(width, height)))
        let w = max(1, Int(Double(width) * factor)), h = max(1, Int(Double(height) * factor))
        #if os(WASI)
        let ctx = CGContext(width: w, height: h)
        #else
        guard let ctx = bitmap(w, h) else { return nil }
        #endif
        let sx = Double(w) / Double(width), sy = Double(h) / Double(height)
        ctx.draw(img, in: CGRect(x: -Double(x) * sx, y: -Double(y) * sy,
                                 width: Double(img.width) * sx, height: Double(img.height) * sy))
        #if os(WASI)
        guard let bytes = ctx.imageBytes(w, h) else { return nil }
        #else
        guard let ptr = ctx.data else { return nil }
        let bytes = UnsafeBufferPointer(start: ptr.assumingMemoryBound(to: UInt8.self), count: w * h * 4)
        defer { withExtendedLifetime(ctx) {} }
        #endif
        var red = [UInt8](), green = red, blue = red
        func read(_ i: Int, _ j: Int) {
            let n = ((h - 1 - j) * w + i) * 4
            guard bytes[n + 3] >= 128 else { return }
            red.append(bytes[n]); green.append(bytes[n+1]); blue.append(bytes[n+2])
        }
        for i in 0..<w {
            if exact || y < Int(floor(lo.y)) { read(i, 0) }
            if y + height > Int(ceil(hi.y)) { read(i, h - 1) }
        }
        for j in 0..<h {
            if x < Int(floor(lo.x)) { read(0, j) }
            if x + width > Int(ceil(hi.x)) { read(w - 1, j) }
        }
        guard !red.isEmpty else { return nil }
        func median(_ v: [UInt8]) -> Double { Double(v.sorted()[v.count / 2]) / 255 }
        return RGBA(median(red), median(green), median(blue))
    }
}

enum PictureTool: String {
    case replace = "换字", words = "自动找字", pen = "钢笔", marker = "荧光笔", erase = "橡皮擦", pick = "吸管", crop = "裁剪"

    static var available: [Self] {
        #if os(macOS)
        [.replace, .words, .pen, .marker, .erase, .pick, .crop]
        #else
        [.replace, .pen, .marker, .erase, .pick, .crop]
        #endif
    }

    var brush: Bool { self == .pen || self == .marker || self == .erase }

    var hint: String {
        switch self {
        case .replace: return "紧贴旧字拖框，框内线条也会被盖住。留空确认只擦除。"
        case .pen: return "在图片上书写，笔迹随图片一起移动。"
        case .marker: return "用半透明笔迹标记重点。"
        case .erase: return "用底色覆盖原图和笔迹，可用吸管指定颜色。"
        case .crop: return "拖动任一边或框选要保留的区域。"
        case .pick: return "点击图片取色，取色后回到上一个工具。"
        case .words: return "点蓝框换字，也可以手动框选。"
        }
    }
}

struct ImageReplacement {
    let id: UUID
    let box: ImageBox
    let color: RGBA
    let size: Double
}

struct PictureDrag {
    let start: Vec2
    var end: Vec2
    var edge: Int?
    var points: [Vec2] = []
    var radius = Vec2.zero
    var color = RGBA.white

    func box(in b: ImageBox) -> ImageBox {
        var range = b
        switch edge {
        case 0: range.lo.y = end.y
        case 1: range.hi.x = end.x
        case 2: range.hi.y = end.y
        case 3: range.lo.x = end.x
        default: return ImageBox(start, end)
        }
        return range
    }
}

extension Sketch {
    /// 新字仍是独立标注。图片改尺寸或转角时，标注锚点跟着走，文字保持正向。
    mutating func adjustPicture(_ id: UUID, to spec: ImageSpec) {
        guard case .image(let old)? = self[id]?.definition, old.width > 0, old.height > 0 else { return }
        self[id]?.definition = .image(spec)
        for i in objects.indices where objects[i].imageOwner == id && !objects[i].locked {
            guard case .text(let x, let y) = objects[i].definition else { continue }
            let p = spec.world(old.local(Vec2(x, y)))
            objects[i].definition = .text(x: p.x, y: p.y)
        }
    }
}

extension EditorModel {
    var pictureDiameter: Double {
        get {
            switch imageEdit {
            case .pen: return picturePenWidth
            case .marker: return pictureMarkerWidth
            default: return imageBrush
            }
        }
        set {
            switch imageEdit {
            case .pen: picturePenWidth = newValue
            case .marker: pictureMarkerWidth = newValue
            default: imageBrush = newValue
            }
        }
    }

    var pictureColor: RGBA {
        get {
            switch imageEdit {
            case .pen: return picturePen
            case .marker: return pictureMarker
            default: return imagePaint ?? .white
            }
        }
        set {
            switch imageEdit {
            case .pen: picturePen = newValue
            case .marker: pictureMarker = newValue
            default: imagePaint = newValue
            }
        }
    }

    var picture: (UUID, ImageSpec)? {
        guard selection.count == 1, let id = selection.first, let o = sketch[id], !o.locked,
              case .image(let spec) = o.definition, spec.space == nil,
              spec.width > 0, spec.height > 0 else { return nil }
        return (id, spec)
    }

    func finishPictureTool() {
        imageEdit = nil
        previousPictureTool = nil
        imagePaint = nil
        pictureDrag = nil
        imageSearchID = nil
        wordBoxes = []
        status.message = nil
        canvasChanged.send()
    }

    func startPictureTool(_ mode: PictureTool) {
        guard let (id, spec) = picture else { return }
        tool = .select
        rotating = nil
        if mode == .pick && imageEdit == .pick { return }
        previousPictureTool = mode == .pick ? imageEdit : nil
        pictureDrag = nil
        wordBoxes = []
        imageSearchID = nil
        imageEdit = mode
        status.message = mode.hint
        canvasChanged.send()
        #if os(macOS)
        if mode == .words, let img = ImageCache.composite(ImageGeom(spec)) {
            let token = UUID(), b = spec.visibleBox
            imageSearchID = token
            status.message = "正在识别图片中的文字…"
            Task { [weak self] in
                let results = await Task.detached(priority: .userInitiated) {
                    FigureBatch.recognizedBoxes(img).map { $0.box }
                }.value
                guard let self, imageSearchID == token, picture?.0 == id, picture?.1 == spec else { return }
                func point(_ x: Double, _ y: Double) -> Vec2 {
                    b.clamp(b.lo + Vec2(x * b.size.x, y * b.size.y))
                }
                wordBoxes = results.map { ImageBox(point($0.minX, $0.minY), point($0.maxX, $0.maxY)) }
                status.message = wordBoxes.isEmpty ? "没有识别到字，请手动框选。" : mode.hint
                canvasChanged.send()
            }
        }
        #endif
    }

    func pictureDown(_ p: CGPoint) -> Bool {
        guard let mode = imageEdit, let (id, s) = picture else { finishPictureTool(); return false }
        mouseScreen = p
        let q = s.local(viewport.toWorld(p)), b = s.visibleBox, v = b.clamp(q)
        var d = PictureDrag(start: v, end: v)
        let sx = viewport.scale * s.width / b.size.x, sy = viewport.scale * s.height / b.size.y
        if mode == .crop {
            let distances = [(q.y - b.lo.y) * sy, (q.x - b.hi.x) * sx,
                             (q.y - b.hi.y) * sy, (q.x - b.lo.x) * sx].map { abs($0) }
            if let m = distances.min(), m <= 10, abs(v.x - q.x) * sx <= 10, abs(v.y - q.y) * sy <= 10 {
                d.edge = distances.firstIndex(of: m)
            }
        }
        guard v == q || d.edge != nil else { return false }
        switch mode {
        case .pick:
            let c = ImageCache.sample(s, around: ImageBox(v, v), exact: true)
            startPictureTool(previousPictureTool ?? .replace)
            if let c { pictureColor = c }
            return true
        case .words:
            if let box = wordBoxes.first(where: { $0.clamp(v) == v }) {
                requestReplacement(id, s, box)
                return true
            }
        case .pen, .marker, .erase:
            let r = Vec2(pictureDiameter / (2 * sx), pictureDiameter / (2 * sy))
            d.radius = r
            d.points = [v]
            if mode == .erase {
                d.color = imagePaint ?? ImageCache.sample(s, around: ImageBox(b.clamp(v - r), b.clamp(v + r))) ?? .white
            } else {
                d.color = pictureColor
                d.color.a = mode == .marker ? 0.38 : 1
            }
        default: break
        }
        pictureDrag = d
        canvasChanged.send()
        return true
    }

    func pictureMove(_ p: CGPoint) {
        guard let (_, s) = picture, let prev = pictureDrag?.end else { return }
        mouseScreen = p
        let v = s.visibleBox.clamp(s.local(viewport.toWorld(p)))
        if imageEdit?.brush == true {
            guard (s.world(prev) - s.world(v)).length * viewport.scale >= 1 else { return }
            pictureDrag?.points.append(v)
        }
        pictureDrag?.end = v
        canvasChanged.send()
    }

    func pictureUp(_ p: CGPoint) {
        pictureMove(p)
        defer { pictureDrag = nil; canvasChanged.send() }
        guard let (id, original) = picture, let mode = imageEdit, let d = pictureDrag else { return }
        var s = original
        if mode.brush {
            s.patches = (s.patches ?? []) + [ImagePatch(.stroke(points: d.points, radius: d.radius), color: d.color)]
        } else {
            let b = d.box(in: s.visibleBox)
            guard b.valid, b.size.x * s.width * viewport.scale / s.visibleBox.size.x >= 2,
                  b.size.y * s.height * viewport.scale / s.visibleBox.size.y >= 2 else { return }
            if mode != .crop { requestReplacement(id, s, b); return }
            s.setCrop(b)
        }
        edit([id], action: mode.rawValue) { $0.definition = .image(s) }
    }

    private func requestReplacement(_ id: UUID, _ s: ImageSpec, _ b: ImageBox) {
        let size = min(60, max(8, (b.size.y * s.height / s.visibleBox.size.y * viewport.scale / pictureFontScale * 0.8).rounded()))
        let c = imagePaint ?? ImageCache.sample(s, around: b) ?? .white
        let req = ImageReplacement(id: id, box: b, color: c, size: size)
        editRequest = LabelEditRequest(target: .newText(s.world(b.lo)), replacement: req)
    }

    func applyReplacement(_ r: ImageReplacement, text: String, size: Double) {
        guard let (id, original) = picture, id == r.id else { return }
        var s = original
        s.patches = (s.patches ?? []) + [ImagePatch(.box(r.box), color: r.color)]
        performKeepingLabels("图片换字") { sketch in
            sketch[id]?.definition = .image(s)
            if !text.isEmpty {
                let w = s.world(r.box.lo)
                let label = sketch.add(.text(x: w.x, y: w.y), label: LabelSpec(text: text, offset: .zero, fontSize: size))
                sketch[label]?.imageOwner = id
            }
        }
        imageSearchID = nil
        wordBoxes.removeAll { $0 == r.box }
        canvasChanged.send()
    }

    func restorePicture() {
        guard let (id, original) = picture else { return }
        finishPictureTool()
        var s = original
        s.setCrop(.full)
        s.patches = nil
        performKeepingLabels("恢复原图") { sketch in
            sketch[id]?.definition = .image(s)
            let labels = sketch.withImageLabels([id]).subtracting([id])
            if !labels.isEmpty { _ = sketch.remove(labels) }
        }
    }

    func drawPictureEdit(in ctx: CGContext) {
        guard let mode = imageEdit, let (_, s) = picture else { return }
        ctx.saveGState()
        defer { ctx.restoreGState() }
        func screen(_ v: Vec2) -> CGPoint { viewport.toScreen(s.world(v)) }
        func path(_ b: ImageBox) {
            ctx.beginPath()
            ctx.addLines(between: b.corners().map(screen))
            ctx.closePath()
        }
        func circle(_ p: CGPoint, _ r: Double) -> CGRect {
            CGRect(x: p.x - r, y: p.y - r, width: 2 * r, height: 2 * r)
        }
        ctx.setLineWidth(1.5)
        ctx.setStrokeColor(RGBA.blue.cgColor)
        if mode.brush {
            if let d = pictureDrag {
                ctx.saveGState()
                path(s.visibleBox)
                ctx.clip()
                if d.points.count == 1 {
                    ctx.setFillColor(d.color.cgColor)
                    ctx.fillEllipse(in: circle(screen(d.start), pictureDiameter / 2))
                } else {
                    ctx.setStrokeColor(d.color.cgColor)
                    ctx.setLineWidth(pictureDiameter)
                    ctx.setLineCap(.round)
                    ctx.setLineJoin(.round)
                    ctx.beginPath()
                    ctx.addLines(between: d.points.map(screen))
                    ctx.strokePath()
                }
                ctx.restoreGState()
            }
            if let p = mouseScreen { ctx.strokeEllipse(in: circle(p, pictureDiameter / 2)) }
            return
        }
        for b in wordBoxes { path(b); ctx.strokePath() }
        if mode == .crop || pictureDrag != nil {
            let b = pictureDrag?.box(in: s.visibleBox) ?? s.visibleBox
            path(b)
            ctx.strokePath()
            if mode == .crop {
                ctx.setFillColor(RGBA.blue.cgColor)
                let corners = b.corners()
                for i in 0..<4 {
                    ctx.fillEllipse(in: circle(screen((corners[i] + corners[(i + 1) % 4]) / 2), 4))
                }
            }
        }
    }
}

/// 弹窗有自己的视图、撤销栈和临时文档。沿用原文档的名字，避免新标注重名。
@MainActor
final class PictureSession: Identifiable {
    let id = UUID()
    let editor: EditorModel
    let undo = UndoManager()
    private let imageID: UUID
    private let original: ImageSpec
    private let initialScale: Double

    init?(_ owner: EditorModel) {
        guard let (id, spec) = owner.picture else { return nil }
        imageID = id
        original = spec
        initialScale = owner.viewport.scale
        editor = EditorModel(document: SketchDocument(sketch: owner.sketch))
        editor.viewSize = .zero
        editor.settings = owner.settings
        editor.selection = [id]
        editor.undoManager = undo
        editor.startPictureTool(.replace)
    }

    func resize(_ size: CGSize) {
        guard size.width > 0, size.height > 0, let (_, spec) = editor.picture else { return }
        let c = abs(cos(spec.radians)), s = abs(sin(spec.radians))
        let w = spec.width * c + spec.height * s, h = spec.height * c + spec.width * s
        let scale = min(max(1, size.width - 56) / w, max(1, size.height - 56) / h)
        guard scale.isFinite, scale > 0 else { return }
        editor.viewSize = size
        editor.pictureFontScale = scale / initialScale
        let view = ViewState(center: spec.center, scale: scale)
        if editor.sketch.view != view { editor.document.sketch.view = view }
    }

    func draw(in ctx: CGContext) {
        var s = editor.sketch
        let ids = s.withImageLabels([imageID])
        s.objects.removeAll { !ids.contains($0.id) }
        for i in s.objects.indices where s.objects[i].kind == .text {
            s.objects[i].label.fontSize *= editor.pictureFontScale
        }
        SketchRenderer(sketch: s, geometry: editor.geometry, viewport: editor.viewport).draw(in: ctx)
        editor.drawPictureEdit(in: ctx)
    }

    func changeHistory(redo: Bool) {
        guard redo ? undo.canRedo : undo.canUndo else { return }
        let tool = editor.imageEdit ?? .replace, paint = editor.imagePaint
        if redo { undo.redo() } else { undo.undo() }
        editor.imagePaint = paint
        editor.startPictureTool(tool == .pick ? .replace : tool)
        resize(editor.viewSize)
    }

    func restore() {
        editor.restorePicture()
        editor.startPictureTool(.replace)
        resize(editor.viewSize)
    }

    func commit(to owner: EditorModel) {
        guard let (id, current) = owner.picture, id == imageID, current == original,
              let (_, spec) = editor.picture else { return }
        let draft = editor.sketch
        let labels = draft.withImageLabels([id]).subtracting([id])
        owner.performKeepingLabels("编辑图片") { s in
            s[id]?.definition = .image(spec)
            let before = s.withImageLabels([id]).subtracting([id])
            let removed = before.subtracting(labels)
            if !removed.isEmpty { _ = s.remove(removed) }
            for o in draft.objects where labels.contains(o.id) && !before.contains(o.id) {
                s.objects.append(o)
            }
        }
    }
}

extension EditorModel {
    func openPictureEditor() {
        pictureSession = PictureSession(self)
    }

    func closePictureEditor(save: Bool) {
        guard let session = pictureSession else { return }
        if save { session.commit(to: self) }
        session.editor.finishPictureTool()
        pictureSession = nil
        canvasChanged.send()
    }
}
