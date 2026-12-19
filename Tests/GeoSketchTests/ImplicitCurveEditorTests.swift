import AppKit
import Testing
import GeoKernel
@testable import GeoSketch

@MainActor
struct ImplicitCurveEditorTests {
    @Test func export() throws {
        var o = GeoObject(name: "k", definition: .implicit(equation: "x^2+y^2=4", polar: false))
        o.style.dash = .dashed
        let sketch = Sketch(objects: [o]), geometry = Solver.evaluate(sketch)
        let vp = Viewport(sketch.view, size: CGSize(width: 600, height: 400))
        let tikz = TikZExporter(sketch: sketch, geometry: geometry, viewport: vp, rect: vp.bounds).export().code
        let cetz = CeTZExporter(sketch: sketch, geometry: geometry, viewport: vp, rect: vp.bounds).export().code
        #expect(tikz.components(separatedBy: "dash pattern=").count == 2)
        #expect(cetz.components(separatedBy: "dash: (").count == 2)
        let bounds = try #require(SketchRenderer(sketch: sketch, geometry: geometry, viewport: vp).contentBounds())
        #expect(abs(bounds.width - 200) < 10 && abs(bounds.height - 200) < 10)
    }

    @Test func pdf() throws {
        let o = GeoObject(name: "k", definition: .implicit(equation: "x^2+y^2=4", polar: false))
        let sketch = Sketch(objects: [o])
        let vp = Viewport(sketch.view, size: CGSize(width: 600, height: 400))
        let renderer = SketchRenderer(sketch: sketch, geometry: Solver.evaluate(sketch), viewport: vp)
        let data = NSMutableData()
        let consumer = try #require(CGDataConsumer(data: data))
        var box = vp.bounds
        let context = try #require(CGContext(consumer: consumer, mediaBox: &box, nil))
        context.beginPDFPage(nil)
        renderer.draw(in: context)
        context.endPDFPage()
        context.closePDF()
        let provider = try #require(CGDataProvider(data: data))
        let pdf = try #require(CGPDFDocument(provider))
        let page = try #require(pdf.page(at: 1))
        let bitmap = try #require(CGContext(data: nil, width: 600, height: 400, bitsPerComponent: 8,
                                            bytesPerRow: 600, space: CGColorSpaceCreateDeviceGray(), bitmapInfo: 0))
        bitmap.setFillColor(gray: 1, alpha: 1)
        bitmap.fill(box)
        bitmap.drawPDFPage(page)
        let bytes = try #require(bitmap.data)
        let pixels = bytes.assumingMemoryBound(to: UInt8.self)
        #expect(pixels[200 * 600 + 400] < 240)
        #expect(pixels[200 * 600 + 300] == 255)
    }

    @Test func hit() {
        let editor = EditorModel(document: .init())
        editor.viewSize = CGSize(width: 600, height: 400)
        let o = GeoObject(name: "k", definition: .implicit(equation: "x^2+y^2=4", polar: false))
        editor.document.sketch = Sketch(objects: [o])
        let vp = editor.viewport
        #expect(editor.hitTest(vp.toScreen(Vec2(2, 0))) == o.id)
        #expect(editor.hitTest(vp.toScreen(Vec2.zero)) == nil)
        #expect(editor.objects(in: CGRect(x: 190, y: 90, width: 220, height: 220)).contains(o.id))
        #expect(!editor.objects(in: CGRect(x: 290, y: 190, width: 30, height: 30)).contains(o.id))
        for tool in [Tool.point, .tangent, .trim, .fill, .region] {
            editor.tool = tool
            #expect(editor.hitTest(vp.toScreen(Vec2(2, 0))) == nil)
        }
    }
}
