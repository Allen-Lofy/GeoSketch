// [改动] 给「导出 WSD / 拷贝 WSD」用：当前图的 TikZ 文本（和「导出 TikZ…」对话框用同一套参数）
import AppKit
import GeoKernel

@MainActor
func tikzTeXForExport(_ e: EditorModel, fixedUnit: Bool = false) -> String? {
    let d = UserDefaults.standard
    let percent = d.string(forKey: "tikzFactor").flatMap(Double.init) ?? 60
    let doc = d.string(forKey: "tikzDocumentFont") == "1"
    let includeButtons = e.settings.value.exportButtons
    let r = SketchRenderer(sketch: e.sketch, geometry: e.geometry, viewport: e.viewport, showInk: e.showInk, showButtons: includeButtons)
    guard let rect = TikZExporter.exportRect(r) else { return nil }
    var o = TikZExporter.Options(settings: e.settings)
    o.factor = percent / 100; o.documentFontSize = doc; o.background = e.settings.value.exportBackground
    if fixedUnit { o.fixedUnitBp = 28.34645 }   // [改动 2026-12-23] 有坐标系：1 单位=10mm 固定，对齐 EE 默认刻度
    let res = TikZExporter(sketch: e.sketch, geometry: e.geometry, viewport: e.viewport, rect: rect, options: o, showInk: e.showInk, showButtons: includeButtons).export()
    return res.tex(standalone: false)
}
