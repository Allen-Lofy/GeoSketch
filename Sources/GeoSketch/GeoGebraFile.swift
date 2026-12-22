import Foundation
import GeoKernel

/// 打开 GeoGebra 的 .ggb 文件：zip 里取出 geogebra.xml 和图片，交给内核转换（三个平台共用）
enum GeoGebraFile {
    static func sketch(from data: Data) throws -> (sketch: Sketch, report: GeoGebraImport.Report) {
        guard let files = try? Docx.files(data) else { throw GeoGebraImport.Failure("这不是有效的 GeoGebra 文件（.ggb）") }
        guard let xml = files["geogebra.xml"] else {
            throw GeoGebraImport.Failure(files.keys.contains { $0.hasPrefix("geogebra") } ? "这个 GeoGebra 文件里没有平面图形" : "这不是 GeoGebra 文件")
        }
        var (s, r) = try GeoGebraImport.convert(xml: String(decoding: xml, as: UTF8.self), files: files)
        if s.objects.isEmpty, s.space?.scenes.first?.objects.isEmpty ?? true, r.skipped.isEmpty { r.notes.append("文件里没有可以导入的图形") }
        if s.space == nil { _ = s.ensureAxisLines() }
        return (s, r)
    }
}
