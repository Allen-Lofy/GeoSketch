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
        let r = SketchRenderer(sketch: sketch, geometry: editor.geometry, viewport: editor.viewport)
        guard let content = r.contentBounds() else { return nil }
        var rect = content.insetBy(dx: -12, dy: -12).intersection(editor.viewport.bounds)
        rect = rect.integral
        guard rect.width > 1, rect.height > 1 else { return nil }
        return (r, rect)
    }

    static func pdfData(_ editor: EditorModel) -> Data? {
        guard let (r, rect) = prepare(editor) else { return nil }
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

    /// 导出时要画的底色；白色就是透明底，不画
    static func background(_ editor: EditorModel) -> RGBA? {
        let bg = editor.sketch.background
        return editor.settings.value.exportBackground && bg != .white ? bg : nil
    }

    static func pngData(_ editor: EditorModel, scale: CGFloat = 3, only: Set<UUID>? = nil, opaque: Bool = false) -> Data? {
        guard let (r, rect) = prepare(editor, only: only) else { return nil }
        let w = Int(rect.width * scale), h = Int(rect.height * scale)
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

    static func copyToPasteboard(_ editor: EditorModel) {
        guard let pdf = pdfData(editor) else { NSSound.beep(); return }
        let pb = NSPasteboard.general
        pb.clearContents()
        pb.setData(pdf, forType: .pdf)
        if let png = pngData(editor) { pb.setData(png, forType: .png) }
        editor.status.message = "已拷贝为 PDF，可直接粘贴到 Keynote / Word / 预览"
    }

    private static func save(_ editor: EditorModel, type: UTType, ext: String, make: @escaping () -> Data?) {
        let panel = NSSavePanel()
        panel.allowedContentTypes = [type]
        panel.nameFieldStringValue = "图形.\(ext)"
        panel.canCreateDirectories = true
        guard panel.runModal() == .OK, let url = panel.url else { return }
        guard let data = make() else {
            editor.status.message = "画板是空的，没有可导出的内容"
            return
        }
        do {
            try data.write(to: url)
            editor.status.message = "已导出到 \(url.lastPathComponent)"
        } catch {
            NSAlert(error: error).runModal()
        }
    }
}
