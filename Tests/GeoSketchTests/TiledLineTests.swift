import Testing
import AppKit
import GeoKernel
@testable import GeoSketch

/// 画布上长斜线分块画，要和一笔画完的一模一样：以前只擦过方块一角时会漏掉，线上缺一小截
@MainActor struct TiledLineTests {
    private func pixels(_ s: Sketch, raster: Bool) -> [UInt8] {
        let w = 900, h = 700
        var data = [UInt8](repeating: 255, count: w * h)
        data.withUnsafeMutableBytes { p in
            let ctx = CGContext(data: p.baseAddress, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w, space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue)!
            var r = SketchRenderer(sketch: s, geometry: Solver.solve(s).geometry, viewport: Viewport(ViewState(center: Vec2(0, 0), scale: 50), size: CGSize(width: w, height: h)))
            r.raster = raster
            r.draw(in: ctx)
        }
        return data
    }

    @Test func longLinesHaveNoGaps() throws {
        // 用户看到缺口的那条：A(430,340) 到 B(260,700) 一带；再加各种斜率
        for k in 0..<24 {
            let t = Double(k) * 0.261 + 0.05, r = 5.5 + Double(k % 7) * 0.31
            let s = Sketch(objects: try ConstructionScript.parse("""
            A = point(\(r * cos(t) + 0.013 * Double(k)), \(r * sin(t)))
            B = point(\(-r * cos(t)), \(-r * sin(t) + 0.021 * Double(k)))
            s = segment(A, B)
            """))
            let a = pixels(s, raster: true), b = pixels(s, raster: false)
            let worst = a.withUnsafeBufferPointer { x in b.withUnsafeBufferPointer { y in
                var m = 0, i = 0
                while i < x.count { m = max(m, abs(Int(x[i]) - Int(y[i]))); i += 1 }
                return m
            } }
            #expect(worst <= 40, "第 \(k) 条线有缺口：\(worst)")
        }
    }
}
