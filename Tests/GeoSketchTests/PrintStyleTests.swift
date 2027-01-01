import AppKit
import Testing
@testable import GeoKernel
@testable import GeoSketch

/// 打印清楚：默认粗细、纯黑、黑白导出、点只留字母
@MainActor @Suite struct PrintStyle {
    private let black = RGBA(0, 0, 0)

    @Test func defaultsPrintBlackAndThick() throws {
        let s = try ConstructionScript.parse("A = (0,0)\nB = (3,1)\ns = segment(A,B)\nax = axes()")
        #expect(s[2].style.color == black && s[2].style.lineWidth == 2 && s[0].label.fontSize == 20)
        #expect(s.first { $0.kind == .axes }?.style.color == black)
        #expect(SketchRenderer.labelDefault == black && AxesPlan.numberColor == black)
        // 旧文件：粗细、字号不动，深灰换成纯黑，别的颜色不动
        let old = #"{"objects":[{"id":"00000000-0000-0000-0000-000000000001","name":"a","definition":{"axes":{"_0":{"ownSteps":true}}},"style":{"color":{"r":0.16,"g":0.18,"b":0.24,"a":1},"lineWidth":1.5},"label":{"fontSize":16,"color":{"r":0.3,"g":0.3,"b":0.3,"a":1}}}]}"#
        let o = try #require(try JSONDecoder().decode(Sketch.self, from: Data(old.utf8)).objects.first)
        #expect(o.style.color == black && o.style.lineWidth == 1.5 && o.label.fontSize == 16 && o.label.color == RGBA(0.3, 0.3, 0.3))
        #expect(o.definition.axesPart?.textScale == 1)
    }

    /// 存下来的旧默认值不算用户改过；真改过的留着
    @Test func savedSettingsMove() {
        let a = AppSettings(merging: ["labelSize": 16.0, "polygonWidth": 1.5])
        #expect(a.labelSize == 20 && a.polygonWidth == 2)
        let b = AppSettings(merging: ["labelSize": 13.0, "polygonWidth": 1.0])
        #expect(b.labelSize == 13 && b.polygonWidth == 1)
        #expect(AppSettings(merging: ["labelSize": 16.0, "textWeight": "medium"]).labelSize == 16)
    }

    @Test func blackAndWhiteExport() throws {
        let e = try makeEditor("A = (0,0)\nB = (3,1)\nf = function(\"x^2\", xMin=-1, xMax=1)\np = polygon(A,B,(1,2)) [fill=0.3]")
        let before = e.sketch
        func colors() throws -> Set<String> {
            let svg = String(decoding: try #require(Exporter.svgData(e)), as: UTF8.self)
            let head = svg.components(separatedBy: "<metadata").first! + (svg.components(separatedBy: "</metadata>").last ?? "")
            return Set(head.matches(of: #/(?:stroke|fill)="(#[0-9a-f]+|rgb[^"]*)"/#).map { String($0.1) })
        }
        #expect(try colors().count > 1)
        e.settings.value.exportBlack = true
        #expect(try colors() == ["#000000"])
        #expect(e.sketch == before)
        // 拖回来还是彩色的
        let svg = String(decoding: try #require(Exporter.svgData(e)), as: UTF8.self)
        let back = try #require(SVGSurface.metadata(in: svg).flatMap(Clipboard.Fragment.init(text:)))
        #expect(back.objects.map(\.style.color) == before.objects.map(\.style.color))
        let tex = try #require(TikZExporter.sheet(e, percent: 100, documentFont: false)).export().code
        #expect(!tex.contains("gsBlue") && !tex.contains("gsBrown"))
    }

    @Test func pointsWithoutDots() throws {
        let e = try makeEditor("A = (0,0)\nB = (3,1)")
        #expect(e.showsDots)
        e.setDots(false)
        #expect(!e.showsDots && e.sketch.objects.allSatisfy { !$0.style.showDot } && !e.prefs.pointDots)
        // 之后新建的、脚本作的也不画；粘贴的照原样
        e.perform("点") { $0.add(.freePoint(x: 1, y: 1)) }
        #expect(e.sketch.objects.last?.style.showDot == false)
        #expect(e.runInput("C = (2,2)") && e.sketch.objects.last?.style.showDot == false)
        let f = Clipboard.Fragment(objects: [GeoObject(name: "Z", definition: .freePoint(x: 4, y: 4))])
        #expect(Clipboard.insert(f, into: e) && e.sketch.objects.last?.style.showDot == true)
        e.setDots(true)
        #expect(e.showsDots && e.prefs.pointDots)
    }

    @Test func strokeWeight() throws {
        let e = try makeEditor("t = text(0,0) [label=\"\\frac{x}{2}\"]")
        defer { LatexRenderer.stroke = TextWeight.medium.stroke }
        LatexRenderer.stroke = 0
        let thin = String(decoding: try #require(Exporter.svgData(e)), as: UTF8.self)
        LatexRenderer.stroke = TextWeight.bold.stroke
        let bold = String(decoding: try #require(Exporter.svgData(e)), as: UTF8.self)
        #expect(!thin.contains("stroke-width") && bold.contains("stroke-width"))
        #expect(thin.components(separatedBy: "<path").count == bold.components(separatedBy: "<path").count)   // 一个字一条，不加倍
    }
}
