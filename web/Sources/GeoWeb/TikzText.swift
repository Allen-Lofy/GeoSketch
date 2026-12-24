// [改动] 给「导出 WSD / 拷贝 WSD」用：当前图的 TikZ 文本（和「导出 TikZ…」对话框用同一套参数）
import AppKit
import GeoKernel

@MainActor
func tikzTeXForExport(_ e: EditorModel, fixedUnit: Bool = false, clipWorld: [Double]? = nil) -> String? {
    let d = UserDefaults.standard
    let percent = d.string(forKey: "tikzFactor").flatMap(Double.init) ?? 60
    let doc = d.string(forKey: "tikzDocumentFont") == "1"
    let includeButtons = e.settings.value.exportButtons
    let r = SketchRenderer(sketch: e.sketch, geometry: e.geometry, viewport: e.viewport, showInk: e.showInk, showButtons: includeButtons)
    let rect: CGRect
    if let c = clipWorld, c.count == 4 {
        // [改动 2026-12-24] 有坐标系：裁切范围沿用带坐标轴时算出的 clip（world 坐标）。
        // 不再用隐藏坐标轴后的 content bounds —— 只有一个点的图 canvas 只剩 2806 宽，而原点坐标是 11840，原点标记会落到画布外看不见。
        let a = e.viewport.toScreen(Vec2(x: c[0], y: c[1]))
        let b = e.viewport.toScreen(Vec2(x: c[2], y: c[3]))
        rect = CGRect(x: min(a.x, b.x), y: min(a.y, b.y), width: abs(b.x - a.x), height: abs(b.y - a.y))
    } else {
        guard let rr = TikZExporter.exportRect(r) else { return nil }
        rect = rr
    }
    var o = TikZExporter.Options(settings: e.settings)
    o.factor = percent / 100; o.documentFontSize = doc; o.background = e.settings.value.exportBackground
    if fixedUnit { o.fixedUnitBp = 28.34645 }   // [改动 2026-12-23] 有坐标系：1 单位=10mm 固定，对齐 EE 默认刻度
    let res = TikZExporter(sketch: e.sketch, geometry: e.geometry, viewport: e.viewport, rect: rect, options: o, showInk: e.showInk, showButtons: includeButtons).export()
    return res.tex(standalone: false)
}
