import AppKit
import UniformTypeIdentifiers
import GeoKernel

/// 拷贝、粘贴、导入图片。
/// 拷贝同时放两份：GeoSketch 自己的图形数据（粘回来可以继续编辑），和内嵌了同样数据的 PNG（粘到 Word 等）
@MainActor
enum Clipboard {
    /// Word、PowerPoint 复制图片时的私有格式：里面有原图（同时给出的 PNG 是重新压缩过的，内嵌数据已经丢了）
    static let officeType = NSPasteboard.PasteboardType("com.microsoft.Art--GVML-ClipFormat")
    static let objectsType = NSPasteboard.PasteboardType("local.geosketch.objects")
    nonisolated static let keyword = "GeoSketch"

    /// 一组对象（带上它们依赖的）
    struct Fragment: Codable {
        var objects: [GeoObject]

        var text: String? { (try? JSONEncoder().encode(self)).flatMap { String(data: $0, encoding: .utf8) } }
        init(objects: [GeoObject]) { self.objects = objects }
        init?(text: String) {
            guard let f = try? JSONDecoder().decode(Fragment.self, from: Data(text.utf8)), !f.objects.isEmpty,
                  Sketch(objects: f.objects).isWellFormed else { return nil }
            self = f
        }
        init?(png: Data) {
            guard let t = PNGMetadata.extract(keyword: Clipboard.keyword, from: png) else { return nil }
            self.init(text: t)
        }
    }

    // MARK: 拷贝

    /// 要拷贝的对象：所选的（多边形带上它的边）；没有选中就是整个画板
    static func sourceIDs(_ e: EditorModel) -> Set<UUID> {
        var ids = e.selection
        if ids.isEmpty { return Set(e.sketch.objects.filter { !$0.hidden }.map(\.id)) }
        for o in e.selectedObjects where e.hasOwnEdges(o) { ids.formUnion(e.edges(ofPolygon: o.id)) }
        return ids
    }

    @discardableResult
    static func copy(_ e: EditorModel, to pb: NSPasteboard = .general) -> Bool {
        let ids = sourceIDs(e)
        let f = Fragment(objects: e.sketch.extract(ids))
        guard !f.objects.isEmpty, let text = f.text else {
            e.status.message = "画板是空的，没有可以拷贝的内容"
            return false
        }
        pb.clearContents()
        pb.setString(text, forType: objectsType)
        if let png = Exporter.pngData(e, only: ids) { pb.setData(PNGMetadata.embed(text, keyword: keyword, in: png), forType: .png) }
        e.status.message = e.selection.isEmpty ? "已拷贝整个画板，可粘贴到 Word 等软件" : "已拷贝所选的 \(e.selection.count) 个对象，可粘贴到 Word 等软件"
        return true
    }

    static func cut(_ e: EditorModel, to pb: NSPasteboard = .general) {
        guard !e.selection.isEmpty, copy(e, to: pb) else { return }
        e.deleteSelection()
        e.status.message = "已剪切"
    }

    // MARK: 粘贴和导入

    static func canPaste(_ pb: NSPasteboard = .general) -> Bool {
        pb.availableType(from: [objectsType, .png, .tiff, .fileURL, NSPasteboard.PasteboardType(UTType.jpeg.identifier)]) != nil
    }

    /// at：放到这个位置（拖放）；nil 为粘贴
    @discardableResult
    static func paste(_ e: EditorModel, from pb: NSPasteboard = .general, at w: Vec2? = nil) -> Bool {
        if let t = pb.string(forType: objectsType), let f = Fragment(text: t) { return insert(f, into: e, at: w) }
        if let d = pb.data(forType: officeType), let found = try? Docx.images(d).compactMap(Fragment.init(png:)), !found.isEmpty {
            for f in found { insert(f, into: e, at: w) }
            e.status.message = "已还原 Office 图片里的图形，可以继续编辑"
            return true
        }
        let urls = (pb.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL]) ?? []
        if !urls.isEmpty {
            var done = false
            for u in urls { done = importFile(u, into: e, at: w) || done }
            return done
        }
        for type in [NSPasteboard.PasteboardType.png, .init(UTType.jpeg.identifier), .tiff] {
            if let d = pb.data(forType: type) { return importImage(d, into: e, at: w) }
        }
        e.status.message = "剪贴板里没有可以粘贴的图形或图片"
        return false
    }

    @discardableResult
    static func importFile(_ url: URL, into e: EditorModel, at w: Vec2? = nil) -> Bool {
        guard let d = try? Data(contentsOf: url) else {
            e.status.message = "读不了 \(url.lastPathComponent)"
            return false
        }
        if url.pathExtension.lowercased() == "docx" {
            do {
                let found = try Docx.images(d).compactMap(Fragment.init(png:))
                guard !found.isEmpty else {
                    e.status.message = "\(url.lastPathComponent) 里没有 GeoSketch 的图"
                    return false
                }
                for f in found { insert(f, into: e, at: w) }
                e.status.message = "已从 \(url.lastPathComponent) 取回 \(found.count) 个图形"
                return true
            } catch {
                e.status.message = error.localizedDescription
                return false
            }
        }
        return importImage(d, into: e, at: w)
    }

    /// 内嵌图形的 PNG 还原成图形；其他图片作为图片对象
    @discardableResult
    static func importImage(_ data: Data, into e: EditorModel, at w: Vec2? = nil) -> Bool {
        if let f = Fragment(png: data) {
            guard insert(f, into: e, at: w) else { return false }
            e.status.message = "已还原图片里的图形，可以继续编辑"
            return true
        }
        guard let (png, size) = normalized(data) else {
            e.status.message = "这不是能识别的图片"
            return false
        }
        // 原始大小；放不下就缩到画面的六成
        let vp = e.viewport
        let k = min(1, vp.size.width * 0.6 / size.width, vp.size.height * 0.6 / size.height)
        let spec = ImageSpec(center: w ?? e.sketch.view.center, width: size.width * k / vp.scale, height: size.height * k / vp.scale, data: png)
        var id: UUID?
        e.perform("插入图片") { id = $0.add(.image(spec)) }
        e.tool = .select
        if let id { e.selection = [id] }
        e.status.message = "已插入图片：拖动四角缩放；锁定后不会被误拖"
        return true
    }

    /// 转成 PNG 或原样的 JPEG，长边不超过 2400 像素；size 为点数
    static func normalized(_ data: Data) -> (Data, CGSize)? {
        guard let src = CGImageSourceCreateWithData(data as CFData, nil), CGImageSourceGetCount(src) > 0,
              let img = CGImageSourceCreateImageAtIndex(src, 0, nil), img.width > 0, img.height > 0 else { return nil }
        let props = CGImageSourceCopyPropertiesAtIndex(src, 0, nil) as? [CFString: Any]
        let dpi = (props?[kCGImagePropertyDPIWidth] as? Double).flatMap { $0 > 20 ? $0 : nil } ?? 72
        let size = CGSize(width: Double(img.width) * 72 / dpi, height: Double(img.height) * 72 / dpi)
        let type = CGImageSourceGetType(src) as String?
        let k = min(1, 2400 / Double(max(img.width, img.height)))
        if k == 1, type == UTType.png.identifier || type == UTType.jpeg.identifier { return (data, size) }
        let w = max(1, Int(Double(img.width) * k)), h = max(1, Int(Double(img.height) * k))
        guard let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        ctx.interpolationQuality = .high
        ctx.draw(img, in: CGRect(x: 0, y: 0, width: w, height: h))
        guard let out = ctx.makeImage(), let png = NSBitmapImageRep(cgImage: out).representation(using: .png, properties: [:]) else { return nil }
        return (png, size)
    }

    /// 放进画板。同一个画板里再粘贴时错开一点；别处来的、在画面外的放到画面中央
    @discardableResult
    static func insert(_ f: Fragment, into e: EditorModel, at w: Vec2? = nil) -> Bool {
        e.cancelSession()
        e.tool = .select
        let frag = Sketch(objects: f.objects)
        let bounds = SketchRenderer.fittingView(for: frag, geometry: Solver.evaluate(frag), size: CGSize(width: 400, height: 400))
        let vp = e.viewport
        var delta = Vec2.zero
        if let w, let b = bounds {
            delta = w - b.center
        } else if f.objects.contains(where: { e.sketch.contains($0.id) }) {
            e.pasteCount += 1
            delta = Vec2(1, -1) * (20 * Double(e.pasteCount) / vp.scale)
        } else if let b = bounds, !vp.bounds.contains(vp.toScreen(b.center)) {
            delta = e.sketch.view.center - b.center
        }
        var ids: [UUID] = []
        e.performKeepingLabels("粘贴") { s in
            ids = s.insert(f.objects)
            guard delta != .zero else { return }
            for id in s.freeHandles(for: Set(ids)).intersection(ids) {
                if let d = s[id]?.definition { s[id]?.definition = d.translated(by: delta) }
            }
        }
        guard !ids.isEmpty else {
            e.status.message = "没有可以粘贴的内容"
            return false
        }
        e.selection = Set(ids.filter { e.sketch[$0].map { !$0.hidden && $0.kind != .axes } ?? false })
        e.status.message = "已粘贴 \(ids.count) 个对象"
        return true
    }
}

/// 解码后的图片（按内容缓存）
@MainActor
enum ImageCache {
    private static let cache = NSCache<NSData, CGImage>()

    static func image(_ d: Data) -> CGImage? {
        let key = d as NSData
        if let i = cache.object(forKey: key) { return i }
        guard let src = CGImageSourceCreateWithData(d as CFData, nil), let i = CGImageSourceCreateImageAtIndex(src, 0, nil) else { return nil }
        cache.setObject(i, forKey: key)
        return i
    }
}
