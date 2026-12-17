import AppKit
import Foundation
import Testing
import GeoKernel
@testable import GeoSketch

/// 填充样式：斜线、交叉线、点……（黑白讲义用）
@MainActor struct FillPatternTests {
    private let script = """
        A = (0, 0)
        c = circleRadius(A, "1") [fill=0.25, pattern=crossHatch]
        B = (2, 0)
        C = (4, 0)
        D = (3, 2)
        P = polygon(B, C, D) [fill=0.1, pattern=hatch]
        """

    @Test func scriptRoundTrip() throws {
        let objs = try ConstructionScript.parse(script)
        #expect(objs.first { $0.name == "c" }?.style.pattern == .crossHatch)
        let text = ConstructionScript.export(objs)
        #expect(text.contains("pattern=crossHatch") && text.contains("pattern=hatch"))
        #expect(try ConstructionScript.parse(text).map(\.style.pattern) == objs.map(\.style.pattern))
        #expect(throws: (any Error).self) { try ConstructionScript.parse("A = (0, 0) [pattern=zigzag]") }
    }

    @Test func oldFilesAreSolid() throws {
        let json = #"{"color":{"r":0,"g":0,"b":1,"a":1},"fillOpacity":0.2}"#
        let st = try JSONDecoder().decode(Style.self, from: Data(json.utf8))
        #expect(st.pattern == .solid)
        let back = try JSONDecoder().decode(Style.self, from: JSONEncoder().encode(Style(color: .blue, pattern: .dots)))
        #expect(back.pattern == .dots)
    }

    @Test func hatchLinesCoverTheBox() {
        let r = CGRect(x: 0, y: 0, width: 60, height: 60)
        let hatch = SketchRenderer.patternSegments(.hatch, in: r, origin: .zero)
        // 对角线长 60√2，间距 6：约 15 条
        #expect((14...17).contains(hatch.count))
        if case .line(let a, let b) = hatch[0] {
            #expect(abs((b.y - a.y) - (b.x - a.x)) < 1e-6)   // ／：y 向上，x 增大 y 也增大
        }
        #expect(abs(SketchRenderer.patternSegments(.crossHatch, in: r, origin: .zero).count - 2 * hatch.count) <= 2)
        let h = SketchRenderer.patternSegments(.horizontal, in: r, origin: .zero)
        #expect((10...12).contains(h.count))
        let dots = SketchRenderer.patternSegments(.dots, in: r, origin: .zero)
        #expect(dots.count > 80 && dots.allSatisfy { if case .dot = $0 { return true }; return false })
        #expect(SketchRenderer.patternSegments(.solid, in: r, origin: .zero).isEmpty)
        // 平移画布：线跟着原点走，不会游动
        let moved = SketchRenderer.patternSegments(.vertical, in: r, origin: CGPoint(x: 3, y: 0))
        if case .line(let a, _) = moved[0] { #expect(abs((a.x - 3).truncatingRemainder(dividingBy: 6)) < 1e-6) }
    }

    @Test func tikzUsesPatternsLibrary() throws {
        let e = try makeEditor(script)
        let r = SketchRenderer(sketch: e.sketch, geometry: e.geometry, viewport: e.viewport)
        let res = TikZExporter(sketch: e.sketch, geometry: e.geometry, viewport: e.viewport, rect: TikZExporter.exportRect(r)!).export()
        #expect(res.code.contains("pattern=crosshatch"))
        // fill=0.1 → 线条深浅 0.4
        #expect(res.code.contains("pattern=north east lines") && res.code.contains("fill opacity=0.4"))
        #expect(res.preamble.contains("\\usetikzlibrary{patterns}"))
        // 纯色不需要 patterns 库
        let plain = try makeEditor("A = (0, 0)\nc = circleRadius(A, \"1\") [fill=0.25]")
        let r2 = SketchRenderer(sketch: plain.sketch, geometry: plain.geometry, viewport: plain.viewport)
        let res2 = TikZExporter(sketch: plain.sketch, geometry: plain.geometry, viewport: plain.viewport, rect: TikZExporter.exportRect(r2)!).export()
        #expect(!res2.preamble.contains("\\usetikzlibrary{patterns}"))
    }

    @Test func svgClipsThePattern() throws {
        let e = try makeEditor(script)
        let svg = String(decoding: try #require(Exporter.svgData(e)), as: UTF8.self)
        #expect(svg.contains("clip-path"))
        // 图案线合在一条路径里：数一数线段
        #expect(svg.components(separatedBy: "M").count > 40)
    }

    @Test func fillToolRegionTakesPattern() throws {
        let e = try makeEditor("""
            A = (0, 0)
            B = (1, 0)
            c = circleRadius(A, "1")
            d = circleRadius(B, "1")
            S = fillRegion(c, d, 0.5, 0) [pattern=backHatch]
            """)
        let s = try #require(e.sketch.objects.first { $0.name == "S" })
        #expect(s.style.pattern == .backHatch)
        let r = SketchRenderer(sketch: e.sketch, geometry: e.geometry, viewport: e.viewport)
        let code = TikZExporter(sketch: e.sketch, geometry: e.geometry, viewport: e.viewport, rect: TikZExporter.exportRect(r)!).export().code
        #expect(code.contains("even odd rule, pattern=north west lines"))
    }
}
