import Foundation
import Testing
import AppKit
import GeoKernel
@testable import GeoSketch

/// 导出 / 拷贝 SVG
@MainActor
@Suite struct SVGExportTests {
    static let script = """
        A = point(0, 0)
        B = point(4, 0)
        C = point(1, 3)
        p = polygon(A, B, C) [fill=0.2, color=blue]
        s = segment(A, C) [dash=dashed, width=2]
        c = circle(A, B)
        T = text(-3, 4) [label="\\\\text{在 }\\\\triangle ABC\\\\text{ 中，}\\\\frac{|BC|}{\\\\sin A} = \\\\mathbb{R}"]
        """

    private func svg(_ e: EditorModel, only: Set<UUID>? = nil) throws -> String {
        String(decoding: try #require(Exporter.svgData(e, only: only)), as: UTF8.self)
    }

    @Test func wellFormedWithNamedGroups() throws {
        let e = try makeEditor(Self.script)
        let s = try svg(e)
        #expect(XMLParser(data: Data(s.utf8)).parse(), "SVG 不是合法的 XML")
        for id in ["A", "B", "C", "p", "s", "c", "T", "A 标注".replacingOccurrences(of: " ", with: "_")] {
            #expect(s.contains("<g id=\"\(id)\""), "缺少分组 \(id)")
        }
        // 尺寸和 PDF 一样（pt）
        #expect(s.contains("pt\" viewBox=\"0 0 "))
    }

    @Test func strokesStayEditable() throws {
        let e = try makeEditor(Self.script)
        let s = try svg(e)
        // 虚线是 stroke-dasharray，线是描边，不是轮廓
        let seg = try #require(group("s", in: s))
        #expect(seg.contains("stroke-dasharray"))
        #expect(seg.contains("stroke-width=\"2"))
        // 多边形的填充带透明度
        #expect(try #require(group("p", in: s)).contains("fill-opacity"))
        // 中文保持为文字，公式是路径
        let t = try #require(group("T", in: s))
        #expect(t.contains("<text") && t.contains(">在 <") || t.contains(">在<"))
        #expect(t.components(separatedBy: "<path").count > 10)
    }

    /// 在别的软件里好改：线段是 line、圆是 circle、点是一个带填充和描边的 circle、点名是文字
    @Test func shapesAndLabelsAreEditable() throws {
        let e = try makeEditor(Self.script)
        let s = try svg(e)
        #expect(try #require(group("s", in: s)).hasPrefix("<line "))
        #expect(try #require(group("c", in: s)).hasPrefix("<circle "))
        #expect(try #require(group("p", in: s)).contains("<polygon "))
        let a = try #require(group("A", in: s))
        #expect(a.components(separatedBy: "<").count == 2, "点应该是一个元素：\(a)")
        #expect(a.hasPrefix("<circle ") && a.contains("fill=") && a.contains("stroke="))
        let label = try #require(group("A_标注", in: s))
        #expect(label.hasPrefix("<text ") && label.contains(">A</tspan>"), "\(label)")
        #expect(label.contains(" x=\"") && !label.contains("transform"))
    }

    /// Affinity 把“A, B, serif”整串当成一个字体名，找不到就用默认的无衬线体：字体只能写一个
    @Test func fontFamiliesAreSingleNames() throws {
        let e = try makeEditor(Self.script)
        let s = try svg(e)
        let families = s.matches(of: #/font-family="([^"]*)"/#).map { String($0.1) }
        #expect(families.contains("Times New Roman"))
        #expect(families.contains(SVGSurface.textFont), "\(Set(families))")
        for f in families { #expect(!f.contains(","), "\(f)") }
    }

    @Test func plainLabels() {
        #expect(SVGSurface.plainLabel("A") == .init(main: "A", italic: true))
        #expect(SVGSurface.plainLabel("A_1") == .init(main: "A", italic: true, sub: "1"))
        #expect(SVGSurface.plainLabel("B_{12}'") == .init(main: "B", italic: true, primes: "′", sub: "12"))
        #expect(SVGSurface.plainLabel("\\alpha") == .init(main: "α", italic: true))
        #expect(SVGSurface.plainLabel("\\Delta") == .init(main: "Δ", italic: false))
        #expect(SVGSurface.plainLabel("-2") == .init(main: "−2", italic: false))
        #expect(SVGSurface.plainLabel("60^\\circ") == .init(main: "60°", italic: false))
        for complex in ["\\frac{1}{2}", "AB", "x^2", "\\triangle ABC", "A_{1}^{2}", "\\mathbb{R}", "2-3"] {
            #expect(SVGSurface.plainLabel(complex) == nil, "\(complex)")
        }
    }

    @Test func roundTripsBackIntoGeoSketch() throws {
        let e = try makeEditor(Self.script)
        let s = try svg(e, only: [e.id("A"), e.id("B"), e.id("c")])
        let meta = try #require(SVGSurface.metadata(in: s))
        let f = try #require(Clipboard.Fragment(text: meta))
        #expect(Set(f.objects.map(\.name)) == ["A", "B", "c"])
        // 粘贴：剪贴板里只有 SVG 文字时也能还原
        let pb = NSPasteboard(name: .init("geosketch.test.svg"))
        pb.clearContents()
        pb.setString(s, forType: .string)
        let other = try makeEditor("")
        #expect(Clipboard.paste(other, from: pb))
        #expect(other.sketch.objects.count == 3)
        pb.releaseGlobally()
    }

    @Test func copyFormatSetting() throws {
        let e = try makeEditor(Self.script)
        let pb = NSPasteboard(name: .init("geosketch.test.copy"))
        defer { pb.releaseGlobally() }
        for (format, has) in [(CopyFormat.png, NSPasteboard.PasteboardType?.none), (.pdf, .pdf), (.svg, Clipboard.svgType)] {
            e.settings.value.copyFormat = format
            #expect(Clipboard.copy(e, to: pb))
            // 选 SVG 时不放 PNG，否则 Affinity 会粘成图片
            #expect((pb.data(forType: .png) != nil) == (format != .svg))
            if format == .svg { #expect(pb.string(forType: .string)?.hasPrefix("<?xml") == true || pb.string(forType: .string)?.contains("<svg") == true) }
            #expect(pb.string(forType: Clipboard.objectsType) != nil, "总能粘回 GeoSketch")
            if let has { #expect(pb.data(forType: has) != nil, "\(format) 缺少 \(has.rawValue)") }
            if format == .png { #expect(pb.data(forType: .pdf) == nil && pb.data(forType: Clipboard.svgType) == nil) }
        }
    }

    @Test func numberFormatting() {
        #expect(SVGSurface.f(1.0) == "1")
        #expect(SVGSurface.f(1.234) == "1.23")
        #expect(SVGSurface.f(-0.001) == "0")
        #expect(SVGSurface.f(2.5) == "2.5")
    }

    /// GEOSKETCH_SVG_DIR=目录 时，把 README 里的示例都导出成 SVG 和 PNG，人工比对
    @Test func exportSamples() throws {
        guard let dir = ProcessInfo.processInfo.environment["GEOSKETCH_SVG_DIR"] else { return }
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        for name in ["plane", "func", "solid", "limits"] {
            let url = root.appendingPathComponent("build/readme/\(name).geosketch")
            guard let data = try? Data(contentsOf: url) else { continue }
            let sketch = try JSONDecoder().decode(Sketch.self, from: data)
            let e = EditorModel(document: SketchDocument(sketch: sketch))
            e.settings = SettingsStore(defaults: scratchDefaults())
            e.viewSize = CGSize(width: 1000, height: 700)
            e.zoomToFit()
            try Exporter.svgData(e)?.write(to: URL(fileURLWithPath: "\(dir)/\(name).svg"))
            try Exporter.pngData(e, scale: 2)?.write(to: URL(fileURLWithPath: "\(dir)/\(name).png"))
        }
    }

    /// 某个对象那一组的内容
    private func group(_ id: String, in s: String) -> String? {
        guard let a = s.range(of: "<g id=\"\(id)\">\n") else { return nil }
        guard let b = s.range(of: "\n</g>", range: a.upperBound..<s.endIndex) else { return nil }
        return String(s[a.upperBound..<b.lowerBound])
    }
}
