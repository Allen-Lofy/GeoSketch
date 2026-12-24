// EE 导出与复制共用的 TikZ 内容。关闭固定比例后沿用普通 TikZ 的比例。
import AppKit
import GeoKernel

@MainActor
func tikzTeXForExport(_ e: EditorModel, originOnly: Bool) -> String? {
    let d = UserDefaults.standard
    let percent = d.string(forKey: "tikzFactor").flatMap(Double.init) ?? 60
    let doc = d.string(forKey: "tikzDocumentFont") == "1"
    return TikZExporter.eeDrawing(e, percent: percent, documentFont: doc, originOnly: originOnly)?.tex(standalone: false)
}
