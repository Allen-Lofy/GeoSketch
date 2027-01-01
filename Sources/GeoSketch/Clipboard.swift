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
    /// 只在网页内核里传：要转成 EduEditer 图形的 TikZ
    static let eeType = NSPasteboard.PasteboardType("local.geosketch.ee-tikz")
    static let svgType = NSPasteboard.PasteboardType("public.svg-image")
    nonisolated static let keyword = "GeoSketch"

    /// 一组对象（带上它们依赖的）
    struct Fragment: Codable {
        var objects: [GeoObject]
        /// 从 EE 读回来、带坐标轴的：坐标就是原来的，不挪到画面中间
        var fixed: Bool?
        /// 三维画板里选中的几个对象：objects 是它们的图，粘回三维画板用这段构造脚本加进当前场景
        var script: String?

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

    /// 每个画布点最多用 6 个像素（432 dpi），大图限制在约 3000 万像素内，避免剪贴板的多份位图占用过多内存。
    static func pngScale(for size: CGSize, requested: CGFloat) -> CGFloat {
        let area = max(1, size.width * size.height)
        return min(requested, (30_000_000 / area).squareRoot(), 16_384 / max(1, size.width, size.height))
    }

    /// 要拷贝的对象：所选的（多边形带上它的边）；没有选中就是整个画板
    static func sourceIDs(_ e: EditorModel) -> Set<UUID> {
        var ids = e.selection
        if ids.isEmpty { return Set(e.sketch.objects.filter { !$0.hidden && ($0.kind != .ink || e.showInk) }.map(\.id)) }
        for o in e.selectedObjects where e.hasOwnEdges(o) { ids.formUnion(e.edges(ofPolygon: o.id)) }
        return e.sketch.withImageLabels(ids)
    }

    @discardableResult
    static func copy(_ e: EditorModel, to pb: NSPasteboard = .general, script: String? = nil) -> Bool {
        let ids = sourceIDs(e)
        var f = Fragment(objects: e.sketch.extract(ids))
        f.script = script
        guard !f.objects.isEmpty, let text = f.text else {
            e.status.message = "画板是空的，没有可以拷贝的内容"
            return false
        }
        pb.clearContents()
        pb.setString(text, forType: objectsType)
        Exporter.addCopyFormats(e, ids: ids, to: pb)
        // 选了 SVG 就不放 PNG：Affinity 等软件只要剪贴板里有图片就粘成图片，SVG 源码（纯文本）排在图片后面
        if e.settings.value.copyFormat != .svg, let png = Exporter.pngData(e, only: ids) {
            pb.setData(PNGMetadata.embed(text, keyword: keyword, in: png), forType: .png)
        }
        let what = e.selection.isEmpty ? "整个画板" : "所选的 \(e.selection.count) 个对象"
        switch e.settings.value.copyFormat {
        case .png: e.status.message = "已拷贝\(what)，可粘贴到 Word 等软件"
        case .pdf: e.status.message = "已拷贝\(what)（PDF），可粘贴到 Pages、Keynote、Illustrator 等软件"
        case .svg: e.status.message = "已拷贝\(what)（SVG），可粘贴到 Affinity、Illustrator、Figma、Inkscape；Word 请用 PNG 或 PDF"
        case .emf: e.status.message = "已拷贝\(what)（EMF 矢量），粘到 Word、WPS 里放大也清楚"
        case .sde: e.status.message = "已拷贝\(what)（SDE Graphics），粘到 EduEditer 绘图页就是可编辑图形"
        }
        return true
    }

    static func cut(_ e: EditorModel, to pb: NSPasteboard = .general) {
        guard !e.selection.isEmpty, copy(e, to: pb) else { return }
        e.deleteSelection()
        e.status.message = "已剪切"
    }

    // MARK: 粘贴和导入

    static func canPaste(_ pb: NSPasteboard = .general) -> Bool {
        pb.availableType(from: [objectsType, svgType, .png, .tiff, .fileURL, NSPasteboard.PasteboardType(UTType.jpeg.identifier)]) != nil
    }

    /// at：放到这个位置（拖放）；nil 为粘贴
    @discardableResult
    static func paste(_ e: EditorModel, from pb: NSPasteboard = .general, at w: Vec2? = nil) -> Bool {
        if let t = pb.string(forType: objectsType), let f = Fragment(text: t) { return insert(f, into: e, at: w) }
        // GeoSketch 导出的 SVG（从别的软件、文本编辑器拷回来）
        for svg in [pb.data(forType: svgType).map { String(decoding: $0, as: UTF8.self) }, pb.string(forType: .string)].compactMap({ $0 }) {
            if let meta = SVGSurface.metadata(in: svg), let f = Fragment(text: meta) {
                guard insert(f, into: e, at: w) else { return false }
                e.status.message = "已还原 SVG 里的图形，可以继续编辑"
                return true
            }
        }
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
        #if !os(WASI)
        if url.pathExtension.lowercased() == "ggb" {
            // GeoGebra 文件：在新窗口里打开（转换成新的画板）。网页版由 app.js 处理
            NSDocumentController.shared.openDocument(withContentsOf: url, display: true) { _, _, error in
                if let error { NSAlert(error: error).runModal() }
            }
            return true
        }
        #endif
        if url.pathExtension.lowercased() == "svg" {
            guard let meta = SVGSurface.metadata(in: String(decoding: d, as: UTF8.self)), let f = Fragment(text: meta) else {
                e.status.message = "\(url.lastPathComponent) 不是 GeoSketch 导出的 SVG，打不开"
                return false
            }
            guard insert(f, into: e, at: w) else { return false }
            e.status.message = "已从 \(url.lastPathComponent) 取回图形，可以继续编辑"
            return true
        }
        #if os(macOS)
        if url.pathExtension.lowercased() == "wsd" {
            // EduEditor 文档。Windows 版由 app.js 处理
            // 空的文字标注在文件里是一个 NUL，JSON 里不能有
            guard let json = WsdImport.objects(d, unit: e.prefs.eeImportUnit), let f = Fragment(text: json.replacingOccurrences(of: "\0", with: "")) else {
                e.status.message = "\(url.lastPathComponent) 里没有可识别的图形"
                return false
            }
            guard insert(f, into: e, at: w) else { return false }
            e.status.message = "已把 \(url.lastPathComponent) 里的图形还原成可编辑对象"
            return true
        }
        #endif
        if url.pathExtension.lowercased() == "docx" {
            #if os(macOS)
            // 有题目的：弹窗选要哪些题，每道题一张画板
            if ProblemFeature.on, let r = try? DocxText.read(d), r.problems.contains(where: { !$0.text.isEmpty }) {
                e.wordImport = WordImport(name: url.lastPathComponent, result: r)
                return true
            }
            #endif
            do {
                // GeoSketch 画的图还原成图形，普通图片照样放进来，从左到右排开
                let all = try Docx.images(d)
                let (board, lost) = ProblemBoard.sketch("", all)
                guard !board.objects.isEmpty else {
                    e.status.message = lost > 0 ? "\(url.lastPathComponent) 里的图是 WMF、EMF 格式，放不进来，可以截图后粘贴" : "\(url.lastPathComponent) 里没有图。文字暂时不能导入"
                    return false
                }
                let blank = e.sketch.objects.isEmpty
                guard insert(Fragment(objects: board.objects), into: e, at: w) else { return false }
                if blank { e.zoomToFitIfOffscreen() }
                e.status.message = "已从 \(url.lastPathComponent) 放进 \(all.count - lost) 张图" + (lost > 0 ? "，还有 \(lost) 张是 WMF、EMF 格式，放不进来" : "")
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

    /// 放进画板。同一个画板里再粘贴时错开一点；别处来的、在画面外的放到画面中央
    @discardableResult
    static func insert(_ f: Fragment, into e: EditorModel, at w: Vec2? = nil) -> Bool {
        e.cancelSession()
        e.tool = .select
        let frag = Sketch(objects: f.objects)
        let bounds = SketchRenderer.fittingView(for: frag, geometry: Solver.evaluate(frag), size: CGSize(width: 400, height: 400))
        let vp = e.viewport
        var delta = Vec2.zero
        if f.fixed == true {
        } else if let w, let b = bounds {
            delta = w - b.center
        } else if f.objects.contains(where: { e.sketch.contains($0.id) }) {
            e.pasteCount += 1
            delta = Vec2(1, -1) * (20 * Double(e.pasteCount) / vp.scale)
        } else if let b = bounds, !vp.bounds.contains(vp.toScreen(b.center)) {
            delta = e.sketch.view.center - b.center
        }
        var ids: [UUID] = []
        e.pasting = true
        defer { e.pasting = false }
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
