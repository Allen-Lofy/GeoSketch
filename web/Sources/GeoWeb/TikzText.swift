// EE 导出与复制共用的 TikZ 内容。比例固定，见 eeDrawing。
import AppKit
import GeoKernel

@MainActor
func tikzTeXForExport(_ e: EditorModel, originOnly: Bool) -> String? {
    let d = UserDefaults.standard
    let doc = d.string(forKey: "tikzDocumentFont") == "1"
    return TikZExporter.eeDrawing(e, documentFont: doc, originOnly: originOnly)?.tex(standalone: false)
}
