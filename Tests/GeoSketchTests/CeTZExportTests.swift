import Foundation
import Testing
import GeoKernel
@testable import GeoSketch

/// 导出 CeTZ（Typst）
@MainActor struct CeTZExportTests {
    private func export(_ script: String) throws -> CeTZExporter.Result {
        let e = try makeEditor(script)
        let r = SketchRenderer(sketch: e.sketch, geometry: e.geometry, viewport: e.viewport)
        return CeTZExporter(sketch: e.sketch, geometry: e.geometry, viewport: e.viewport, rect: try #require(TikZExporter.exportRect(r))).export()
    }

    @Test func basicShapesAndLabels() throws {
        let r = try export("""
            ax = axes()
            A = (0, 0) [label="A_1"]
            B = (3, 0)
            C = (1, 2)
            s = segment(A, B) [dash=dashed]
            k = circle(A, C) [fill=0.2, pattern=hatch]
            m = angleMark(B, A, C)
            t = text(1, 3) [label="\\\\angle ABC=60^\\\\circ"]
            """)
        let c = r.code
        #expect(c.hasPrefix("// GeoSketch") && c.contains("#import \"@preview/cetz:") && c.contains("#cetz.canvas(length:"))
        #expect(c.contains("import cetz.draw: *") && c.hasSuffix("})"))
        #expect(c.contains("line((0, 0), (3, 0), stroke: (") && c.contains("dash: ("))          // 虚线
        #expect(c.contains("circle((0, 0), radius: 2.2361, fill: tiling("))                    // 斜线图案
        #expect(c.contains("arc((0, 0), start:") && c.contains("anchor: \"origin\""))           // 角标记
        #expect(c.contains("[$A_1$]") || c.contains("$A_1$]"))
        #expect(c.contains("$angle A B C=60^degree$"))
        #expect(r.unknownCommands.isEmpty)
        // 括号配对
        #expect(c.filter { $0 == "(" }.count == c.filter { $0 == ")" }.count)
    }

    @Test func mathLiveDaggersExportFromOldLabels() throws {
        let e = try makeEditor(#"t = text(0, 0) [label="A^\\dag+B^\\ddag"]"#)
        let r = SketchRenderer(sketch: e.sketch, geometry: e.geometry, viewport: e.viewport)
        let rect = try #require(TikZExporter.exportRect(r))
        let tikz = TikZExporter(sketch: e.sketch, geometry: e.geometry, viewport: e.viewport, rect: rect).export()
        let cetz = CeTZExporter(sketch: e.sketch, geometry: e.geometry, viewport: e.viewport, rect: rect).export()
        #expect(tikz.code.contains(#"A^\dagger+B^\ddagger"#))
        #expect(cetz.code.contains("A^†+B^‡") && cetz.unknownCommands.isEmpty)
    }

    @Test func holesBecomeKeyholePolygon() {
        let outer = [Vec2(-2, -2), Vec2(2, -2), Vec2(2, 2), Vec2(-2, 2)]
        let hole = (0..<36).map { Vec2(cos(Double($0) * .pi / 18), sin(Double($0) * .pi / 18)) }
        let k = CeTZExporter.keyhole(outer, holes: [hole])
        let area = k.indices.reduce(0.0) { $0 + k[$1].cross(k[($1 + 1) % k.count]) } / 2
        let holeArea = hole.indices.reduce(0.0) { $0 + hole[$1].cross(hole[($1 + 1) % hole.count]) } / 2
        #expect(abs(area - (16 - holeArea)) < 1e-9)                                            // 面积 = 外圈 − 洞
        // 凸多边形裁剪：两个错开的正方形的公共部分
        let sq2 = outer.map { $0 + Vec2(1, 1) }
        let ins = CeTZExporter.clipConvex(outer, by: sq2)
        let ia = ins.indices.reduce(0.0) { $0 + ins[$1].cross(ins[($1 + 1) % ins.count]) } / 2
        #expect(abs(ia - 9) < 1e-9)
    }

    @Test func fillToolRegionAndUnknownCommand() throws {
        let r = try export("""
            A = (0, 0)
            B = (1, 0)
            c = circleRadius(A, "1")
            d = circleRadius(B, "1")
            S = fillRegion(c, d, 0.5, 0)
            T = text(2, 2) [label="\\\\mycmd{x}"]
            """)
        #expect(r.code.contains("// S：填充") && r.code.contains("close: true, fill: rgb("))
        #expect(r.unknownCommands == ["mycmd"])
    }
}
