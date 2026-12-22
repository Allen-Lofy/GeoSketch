import AppKit
import Foundation
import GeoKernel
import Testing
@testable import GeoSketch

@MainActor
struct GeoGebraFileTests {
    /// 设了 GGB_DIR、GGB_OUT 时：把文件夹里的 .ggb 都转一遍，报告和图存下来看
    @Test func realFiles() throws {
        let env = ProcessInfo.processInfo.environment
        guard let dir = env["GGB_DIR"], let out = env["GGB_OUT"] else { return }
        for f in try FileManager.default.contentsOfDirectory(atPath: dir).sorted() where f.hasSuffix(".ggb") {
            let url = URL(fileURLWithPath: dir).appendingPathComponent(f)
            guard let r = try? GeoGebraFile.sketch(from: Data(contentsOf: url)) else { print("== \(f)：打不开"); continue }
            print("== \(f)：转换 \(r.report.converted)，按位置 \(r.report.approximated)，没有 \(r.report.skipped)，不符 \(r.report.mismatched)")
            let size = CGSize(width: 700, height: 520)
            let png: Data?
            if let b = r.sketch.space {
                let e = SpaceEditorModel(document: SketchDocument(sketch: r.sketch)); e.viewSize = size
                let g = SpaceSolver.solve(b.scenes[0])
                for o in b.scenes[0].objects where g[o.id] == nil && ![.slider, .text].contains(o.definition.kind) { print("   没算出来：\(o.name)") }
                png = SpaceExporter.pngData(e, scale: 1.5)
            } else {
                let e = EditorModel(document: SketchDocument(sketch: r.sketch)); e.viewSize = size; e.zoomToFit()
                png = Exporter.pngData(e, scale: 1.5, opaque: true)
            }
            try png?.write(to: URL(fileURLWithPath: out).appendingPathComponent(f + ".png"))
        }
    }
}
