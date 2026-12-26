import AppKit
import UniformTypeIdentifiers
import GeoKernel

/// 三维画板的导出：当前视角下的矢量图（PDF、SVG）、PNG、TikZ。
/// 只导出有内容的范围（四周留一点边），不画选中和悬停高亮
@MainActor
enum SpaceExporter {
    static let margin: CGFloat = SpaceExportCore.margin

    /// 渲染器和内容范围（屏幕坐标）
    static func prepare(_ editor: SpaceEditorModel, picked: Bool = false) -> (SpaceRenderer, CGRect)? {
        SpaceExportCore.prepare(editor, picked: picked)
    }

    static func contentRect(_ plan: SpacePlan, size: CGSize) -> CGRect? {
        SpaceExportCore.contentRect(plan, size: size)
    }

    static func pdfData(_ editor: SpaceEditorModel, picked: Bool = false) -> Data? {
        guard let (r, rect) = prepare(editor, picked: picked) else { return nil }
        let data = NSMutableData()
        guard let consumer = CGDataConsumer(data: data as CFMutableData) else { return nil }
        var box = CGRect(origin: .zero, size: rect.size)
        guard let ctx = CGContext(consumer: consumer, mediaBox: &box, nil) else { return nil }
        ctx.beginPDFPage(nil)
        ctx.translateBy(x: -rect.minX, y: -rect.minY)
        r.draw(in: ctx)
        ctx.endPDFPage()
        ctx.closePDF()
        return data as Data
    }

    static func pngData(_ editor: SpaceEditorModel, scale: CGFloat = 6, opaque: Bool = false, picked: Bool = false) -> Data? {
        guard let (r, rect) = prepare(editor, picked: picked) else { return nil }
        let scale = Clipboard.pngScale(for: rect.size, requested: scale)
        let w = Int((rect.width * scale).rounded()), h = Int((rect.height * scale).rounded())
        guard let cs = CGColorSpace(name: CGColorSpace.sRGB),
              let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0, space: cs,
                                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        if opaque { ctx.setFillColor(.white); ctx.fill(CGRect(x: 0, y: 0, width: w, height: h)) }
        ctx.scaleBy(x: scale, y: scale)
        ctx.translateBy(x: -rect.minX, y: -rect.minY)
        r.draw(in: ctx)
        guard let img = ctx.makeImage() else { return nil }
        let rep = NSBitmapImageRep(cgImage: img)
        rep.size = rect.size
        return rep.representation(using: .png, properties: [:])
    }

    static func svgData(_ editor: SpaceEditorModel) -> Data? {
        SpaceExportCore.svgData(editor)
    }

    // MARK: TikZ：投影后的二维图，点命名成 \coordinate，看得见的线实线、看不见的虚线

    static func tikz(_ editor: SpaceEditorModel, factor: Double = 1, picked: Bool = false) -> String? {
        SpaceExportCore.tikz(editor, factor: factor, picked: picked)
    }

    // MARK: 菜单

    static func exportPDF(_ editor: SpaceEditorModel) { save(editor, type: .pdf, ext: "pdf") { pdfData(editor) } }
    static func exportPNG(_ editor: SpaceEditorModel) { save(editor, type: .png, ext: "png") { pngData(editor) } }
    static func exportSVG(_ editor: SpaceEditorModel) { save(editor, type: .svg, ext: "svg") { svgData(editor) } }

    /// 拷贝为 PDF、拷贝 TikZ：选中了就只要所选的
    static func copyPDF(_ editor: SpaceEditorModel, to pb: NSPasteboard = .general) {
        guard let pdf = pdfData(editor, picked: true) else { NSSound.beep(); return }
        pb.clearContents()
        pb.setData(pdf, forType: .pdf)
        if let png = pngData(editor, picked: true) { pb.setData(png, forType: .png) }
        editor.status.message = "已拷贝为 PDF，可直接粘贴到 Keynote / Word / 预览"
    }

    static func copyTikZ(_ editor: SpaceEditorModel) {
        guard let t = tikz(editor, picked: true) else { NSSound.beep(); return }
        let pb = NSPasteboard.general
        pb.clearContents()
        pb.setString(t, forType: .string)
        editor.status.message = "TikZ 代码已拷贝（当前视角下的图，导言区需要 \\usepackage{tikz}）"
    }

    private static func save(_ editor: SpaceEditorModel, type: UTType, ext: String, make: @escaping () -> Data?) {
        let panel = NSSavePanel()
        panel.allowedContentTypes = [type]
        panel.nameFieldStringValue = "\(editor.scene.name).\(ext)"
        panel.canCreateDirectories = true
        guard panel.runModal() == .OK, let url = panel.url else { return }
        guard let data = make() else { editor.status.message = "场景是空的，没有可导出的内容"; return }
        do { try data.write(to: url) } catch { editor.status.message = "导出失败：\(error.localizedDescription)" }
    }
}
