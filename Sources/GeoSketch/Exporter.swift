import AppKit
import UniformTypeIdentifiers
import GeoKernel

/// 导出：PDF（矢量，LaTeX 字形也是矢量）/ PNG / 拷贝到剪贴板
@MainActor
enum Exporter {
    /// 导出用的渲染器和裁剪范围：有坐标轴时导出当前视图，否则裁到内容范围
    /// only：只画这些对象（拷贝所选）
    private static func prepare(_ editor: EditorModel, only: Set<UUID>? = nil) -> (SketchRenderer, CGRect)? {
        var sketch = editor.sketch
        if let only {
            for i in sketch.objects.indices where !only.contains(sketch.objects[i].id) { sketch.objects[i].hidden = true }
        }
        var r = SketchRenderer(sketch: sketch, geometry: editor.geometry, viewport: editor.viewport,
                               showInk: editor.showInk, showButtons: editor.settings.value.exportButtons)
        r.traces = editor.shownTraces(only: only)
        guard let content = r.contentBounds() else { return nil }
        var rect = content.insetBy(dx: -12, dy: -12).intersection(editor.viewport.bounds)
        rect = rect.integral
        guard rect.width > 1, rect.height > 1 else { return nil }
        return (r, rect)
    }

    static func pdfData(_ editor: EditorModel, only: Set<UUID>? = nil) -> Data? {
        guard let (r, rect) = prepare(editor, only: only) else { return nil }
        let data = NSMutableData()
        guard let consumer = CGDataConsumer(data: data as CFMutableData) else { return nil }
        var box = CGRect(origin: .zero, size: rect.size)
        guard let ctx = CGContext(consumer: consumer, mediaBox: &box, nil) else { return nil }
        ctx.beginPDFPage(nil)
        if let bg = background(editor) {
            ctx.setFillColor(bg.cgColor)
            ctx.fill(box)
        }
        ctx.translateBy(x: -rect.minX, y: -rect.minY)
        r.draw(in: ctx)
        ctx.endPDFPage()
        ctx.closePDF()
        return data as Data
    }

    /// SVG：和屏幕上画出来的一样；每个对象一组，带着图形数据（拖回 GeoSketch 可以继续编辑）
    static func svgData(_ editor: EditorModel, only: Set<UUID>? = nil) -> Data? {
        guard let (r, rect) = prepare(editor, only: only) else { return nil }
        let svg = SVGSurface(size: rect.size)
        svg.translateBy(x: -rect.minX, y: -rect.minY)
        r.draw(in: svg)
        let ids = only ?? Set(editor.sketch.objects.filter { !$0.hidden && ($0.kind != .ink || editor.showInk) }.map(\.id))
        let meta = Clipboard.Fragment(objects: editor.sketch.extract(ids)).text
        return Data(svg.document(background: background(editor)?.cgColor, metadata: meta).utf8)
    }

    /// 导出时要画的底色；白色就是透明底，不画
    static func background(_ editor: EditorModel) -> RGBA? {
        let bg = editor.sketch.background
        return editor.settings.value.exportBackground && bg != .white ? bg : nil
    }

    static func pngData(_ editor: EditorModel, scale: CGFloat = 6, only: Set<UUID>? = nil, opaque: Bool = false) -> Data? {
        guard let (r, rect) = prepare(editor, only: only) else { return nil }
        let scale = Clipboard.pngScale(for: rect.size, requested: scale)
        let w = Int((rect.width * scale).rounded()), h = Int((rect.height * scale).rounded())
        guard let cs = CGColorSpace(name: CGColorSpace.sRGB),
              let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0, space: cs,
                                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        ctx.scaleBy(x: scale, y: scale)
        if let bg = background(editor) ?? (opaque ? .white : nil) {
            ctx.setFillColor(bg.cgColor)
            ctx.fill(CGRect(origin: .zero, size: rect.size))
        }
        ctx.translateBy(x: -rect.minX, y: -rect.minY)
        r.draw(in: ctx)
        guard let img = ctx.makeImage() else { return nil }
        let rep = NSBitmapImageRep(cgImage: img)
        rep.size = rect.size   // 写进分辨率：粘到 Word 里和画布上一样大
        return rep.representation(using: .png, properties: [:])
    }

    static func exportPDF(_ editor: EditorModel) {
        save(editor, type: .pdf, ext: "pdf") { pdfData(editor) }
    }

    static func exportPNG(_ editor: EditorModel) {
        // 内嵌图形数据：这个 PNG 拖回 GeoSketch 可以继续编辑
        save(editor, type: .png, ext: "png") {
            guard let png = pngData(editor) else { return nil }
            let f = Clipboard.Fragment(objects: editor.sketch.objects)
            return f.text.map { PNGMetadata.embed($0, keyword: Clipboard.keyword, in: png) } ?? png
        }
    }

    static func exportSVG(_ editor: EditorModel) {
        save(editor, type: .svg, ext: "svg") { svgData(editor) }
    }

    #if os(macOS)
    /// EduEditor 文档：从 TikZ 代码转换，大小和“导出 TikZ”里选的比例一致（和 Windows 版的 tikzTeXForExport 用同一套参数）
    static func wsd(_ editor: EditorModel, defaults: UserDefaults = .standard) throws -> WsdExport.Result? {
        let includeButtons = editor.settings.value.exportButtons
        let r = SketchRenderer(sketch: editor.sketch, geometry: editor.geometry, viewport: editor.viewport, showInk: editor.showInk, showButtons: includeButtons)
        guard let rect = TikZExporter.exportRect(r) else { return nil }
        var o = TikZExporter.Options(settings: editor.settings)
        o.factor = (defaults.object(forKey: "tikzFactor") as? Double ?? 60) / 100
        o.documentFontSize = defaults.bool(forKey: "tikzDocumentFont")
        o.background = editor.settings.value.exportBackground
        let res = TikZExporter(sketch: editor.sketch, geometry: editor.geometry, viewport: editor.viewport, rect: rect, options: o,
                               showInk: editor.showInk, showButtons: includeButtons).export()
        guard let wsd = try WsdExport.convert(res.tex(standalone: false)) else { throw WsdExport.Failure(reason: "图太大，放不进 EduEditor 文档") }
        return wsd
    }

    static func exportWSD(_ editor: EditorModel) {
        var skipped: [String] = []
        let saved = save(editor, type: UTType(filenameExtension: "wsd") ?? .data, ext: "wsd") {
            let r = try wsd(editor)
            skipped = r?.skipped ?? []
            return r?.data
        }
        if saved, !skipped.isEmpty { editor.status.message = (editor.status.message ?? "") + "；没能写进去：" + skipped.joined(separator: "、") }
    }
    #endif

    /// 拷贝为 SVG：Illustrator、Affinity、Figma、Inkscape 粘贴后是可以编辑的路径和文字
    static func copySVG(_ editor: EditorModel) {
        let ids = Clipboard.sourceIDs(editor)
        guard let svg = svgData(editor, only: ids) else { NSSound.beep(); return }
        let pb = NSPasteboard.general
        pb.clearContents()
        pb.setData(svg, forType: Clipboard.svgType)
        pb.setString(String(decoding: svg, as: UTF8.self), forType: .string)
        editor.status.message = "已拷贝为 SVG，可粘贴到 Illustrator、Affinity、Figma、Inkscape"
    }

    /// ⌘C 时按设置附带的矢量格式（PNG 由 Clipboard.copy 自己放）
    static func addCopyFormats(_ editor: EditorModel, ids: Set<UUID>, to pb: NSPasteboard) {
        switch editor.settings.value.copyFormat {
        case .png, .emf, .sde: break   // EMF / SDE Graphics 只在 Windows 版有
        case .pdf: if let pdf = pdfData(editor, only: ids) { pb.setData(pdf, forType: .pdf) }
        case .svg:
            // Affinity、Figma 只认纯文本形式的 SVG 源码，Inkscape 等认 SVG 类型，两样都放
            if let svg = svgData(editor, only: ids) {
                pb.setData(svg, forType: Clipboard.svgType)
                pb.setString(String(decoding: svg, as: UTF8.self), forType: .string)
            }
        }
    }

    static func copyToPasteboard(_ editor: EditorModel) {
        guard let pdf = pdfData(editor) else { NSSound.beep(); return }
        let pb = NSPasteboard.general
        pb.clearContents()
        pb.setData(pdf, forType: .pdf)
        if let png = pngData(editor) { pb.setData(png, forType: .png) }
        editor.status.message = "已拷贝为 PDF，可直接粘贴到 Keynote / Word / 预览"
    }

    /// 返回 true 表示已经存好
    @discardableResult
    private static func save(_ editor: EditorModel, type: UTType, ext: String, make: () throws -> Data?) -> Bool {
        let panel = NSSavePanel()
        panel.allowedContentTypes = [type]
        panel.nameFieldStringValue = "图形.\(ext)"
        panel.canCreateDirectories = true
        guard panel.runModal() == .OK, let url = panel.url else { return false }
        let made: Data?
        do { made = try make() } catch {
            editor.status.message = "转换 \(ext.uppercased()) 失败：\(error.localizedDescription)"
            return false
        }
        guard let data = made else {
            editor.status.message = "画板是空的，没有可导出的内容"
            return false
        }
        do {
            try data.write(to: url)
            editor.status.message = "已导出到 \(url.lastPathComponent)"
            return true
        } catch {
            NSAlert(error: error).runModal()
            return false
        }
    }
}
