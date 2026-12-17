import Foundation
import CoreGraphics
import Testing
import GeoKernel
@testable import GeoSketch

@MainActor struct LabelAndWidthSettingsTests {
    @Test func oldSettingsAndDraft() throws {
        let defaults = scratchDefaults()
        defaults.set(try JSONEncoder().encode(["labelPoints": false]), forKey: SettingsStore.key)
        let st = SettingsStore(defaults: defaults, live: false)
        #expect(!st.value.labelPoints && st.value.lineWidthUnit == .pt)
        #expect(st.value.latexMacros.isEmpty && st.value.tikzPreamble.isEmpty)
        let session = SettingsSession(settings: st, shortcuts: ShortcutStore(defaults: defaults), workspaces: WorkspaceStore(defaults: defaults))
        session.settings.value.lineWidthUnit = .mm
        session.settings.value.latexMacros = AppSettings.macroExample
        session.settings.value.tikzPreamble = AppSettings.preambleExample
        #expect(st.value.lineWidthUnit == .pt && st.macros.definitions.isEmpty)
        st.value.labelLines = true
        session.save()
        let saved = SettingsStore.stored(defaults)
        #expect(saved.labelLines && saved.lineWidthUnit == .mm)
        #expect(saved.latexMacros == AppSettings.macroExample && saved.tikzPreamble == AppSettings.preambleExample)
    }

    @Test func inspectorUnits() throws {
        for unit in LineWidthUnit.allCases {
            for value in [0.0, 0.25, 1.5, 20] {
                #expect(abs(unit.points(unit.display(value)) - value) < 1e-12)
            }
        }
        #expect(LineWidthUnit.mm.display(72) == 25.4)
        #expect(LineWidthUnit.px.display(72) == 96)
        let editor = try makeEditor("A=(0,0)\nB=(2,1)\ns=segment(A,B)\nax=axes()")
        editor.selection = [editor.id("s")]
        editor.settings.value.lineWidthUnit = .px
        let field = editor.lineWidthField()
        #expect(field.range == 0...8 && field.step == 1.0 / 3)
        field.value.wrappedValue = 4
        #expect(editor.sketch[editor.id("s")]?.style.lineWidth == 3)
        editor.settings.value.lineWidthUnit = .mm
        #expect(abs(editor.lineWidthField().value.wrappedValue - 3 * 25.4 / 72) < 1e-12)
        editor.selection = [editor.id("ax")]
        let axis = editor.lineWidthField(axes: true)
        #expect(axis.limits == LineWidthUnit.mm.display(0.25...20))
        axis.value.wrappedValue = 1.27
        let width = try #require(editor.sketch[editor.id("ax")]?.style.lineWidth)
        #expect(abs(width - 3.6) < 1e-12)
    }

    @Test func unitDoesNotChangeExport() throws {
        let e = try makeEditor("A=(0,0)\nB=(2,1)\ns=segment(A,B) [width=2.25]")
        let r = SketchRenderer(sketch: e.sketch, geometry: e.geometry, viewport: e.viewport)
        let rect = try #require(TikZExporter.exportRect(r))
        func export(_ unit: LineWidthUnit) throws -> [Data] {
            e.settings.value.lineWidthUnit = unit
            let o = TikZExporter.Options(settings: e.settings)
            let tikz = TikZExporter(sketch: e.sketch, geometry: e.geometry, viewport: e.viewport, rect: rect, options: o).export()
            let cetz = CeTZExporter(sketch: e.sketch, geometry: e.geometry, viewport: e.viewport, rect: rect, options: o).export()
            // 比较实际绘图指令，排除 PDF 时间戳和 SVG 内嵌 JSON 的键顺序。
            let svg = String(decoding: try #require(Exporter.svgData(e)), as: UTF8.self)
                .split(separator: "\n").filter { !$0.hasPrefix("<metadata>") }.joined()
            let data = try #require(Exporter.pdfData(e))
            let provider = try #require(CGDataProvider(data: data as CFData))
            let pdf = try #require(CGPDFDocument(provider))
            let page = try #require(pdf.page(at: 1))
            var stream: CGPDFStreamRef?
            let dictionary = try #require(page.dictionary)
            let found = CGPDFDictionaryGetStream(dictionary, "Contents", &stream)
            try #require(found)
            let drawing = try #require(stream)
            var format = CGPDFDataFormat.raw
            let decoded = CGPDFStreamCopyData(drawing, &format)
            let contents = try #require(decoded)
            return [Data(tikz.tex(standalone: true).utf8), Data(cetz.code.utf8), Data(svg.utf8), contents as Data]
        }
        let original = try export(.pt)
        #expect(try export(.mm) == original)
        #expect(try export(.px) == original)
    }

    @Test func mathJaxAndCache() throws {
        let settings = SettingsStore(defaults: scratchDefaults())
        defer { settings.value.latexMacros = "" }
        let renderer = LatexRenderer.shared
        func item() -> LatexRenderer.Item { renderer.item(#"\geoTestMacro"#, size: 18, color: .black) }
        #expect(item().errorText != nil)
        settings.value.latexMacros = #"\def\geoTestMacro{\mathbb{R}}"#
        let engine = try #require(MathJaxEngine.shared)
        let reference = try engine.formula(#"\mathbb{R}"#, display: false).get()
        let first = item()
        #expect(first.errorText == nil && abs(first.size.width - reference.width * 18) < 1e-8)
        settings.value.latexMacros = #"\def\geoTestMacro{ABCD}"#
        #expect(item().size.width > first.size.width)
        settings.value.latexMacros = ""
        #expect(item().errorText != nil)
    }

    @Test func exportPreambleAndTypst() throws {
        let e = try makeEditor(#"t = text(0,0) [label="\\geoR+\\sgn(x)"]"#)
        defer { e.settings.value.latexMacros = "" }
        let macros = "\\newcommand{\\geoR}{\\mathbb{R}}\n\\DeclareMathOperator{\\sgn}{sgn}"
        e.settings.value.latexMacros = macros
        e.settings.value.tikzPreamble = AppSettings.preambleExample
        let r = SketchRenderer(sketch: e.sketch, geometry: e.geometry, viewport: e.viewport)
        let rect = try #require(TikZExporter.exportRect(r))
        let options = TikZExporter.Options(settings: e.settings)
        let tikz = TikZExporter(sketch: e.sketch, geometry: e.geometry, viewport: e.viewport, rect: rect, options: options).export()
        let pre = tikz.preamble.joined(separator: "\n")
        #expect(pre.contains(AppSettings.preambleExample + "\n" + macros))
        #expect(tikz.code.contains(#"\geoR+\sgn(x)"#))
        let document = tikz.tex(standalone: true)
        #expect(document.contains(pre) && document.contains("\\begin{document}\n" + tikz.code))
        #expect(tikz.tex(standalone: false).contains("% 导言区：\\DeclareMathOperator"))
        let cetz = CeTZExporter(sketch: e.sketch, geometry: e.geometry, viewport: e.viewport, rect: rect, options: options).export()
        #expect(cetz.unknownCommands.isEmpty && cetz.code.contains("bb(R)") && cetz.code.contains("op(\"sgn\")"))
    }
}
