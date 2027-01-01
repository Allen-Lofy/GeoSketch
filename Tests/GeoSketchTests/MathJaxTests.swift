import Foundation
import Testing
import AppKit
import GeoKernel
@testable import GeoSketch

/// 标注用 MathJax 排版（和 Windows 版一致、和 LaTeX 一致）
@MainActor
@Suite struct MathJaxTests {
    let r = LatexRenderer.shared

    @Test func engineLoads() {
        #expect(MathJaxEngine.shared != nil)
    }

    /// 以前 SwiftMath 不认、或者样子不对的命令
    @Test func fontCommands() {
        for s in ["\\mathbb{NZQRC}", "\\mathcal{ABC}", "\\mathscr{L}", "\\mathfrak{g}", "\\boldsymbol{x}", "\\bm{x\\alpha}",
                  "\\mathsf{A}", "\\mathtt{A}", "\\mathit{diff}", "\\overrightarrow{AB}", "\\frac{\\sqrt{3}}{2}"] {
            let item = r.item(s, size: 16, color: .black)
            #expect(item.errorText == nil, "\(s)：\(item.errorText ?? "")")
            #expect(item.size.width > 4 && item.size.height > 4, "\(s)")
        }
    }

    /// physics、cancel、extpfeil，以及补上的 esvect（\vv）、extarrows（长箭头）
    @Test func extraPackages() {
        for s in ["\\abs{x}", "\\norm{\\vec v}", "\\qty(\\frac{1}{2})", "\\dv{y}{x}", "\\pdv{f}{x}", "\\eval{f}_0^1", "\\vb{a}",
                  "\\cancel{x}", "\\xlongequal{\\text{化简}}", "\\vv{AB}", "\\xLongrightarrow{a}", "\\xLongleftarrow[b]{a}",
                  "\\xLongleftrightarrow{a}", "\\xlongrightarrow{a}", "\\xlongleftarrow{a}", "\\xlongleftrightarrow{a}"] {
            let item = r.item(s, size: 16, color: .black)
            #expect(item.errorText == nil, "\(s)：\(item.errorText ?? "")")
            #expect(item.size.width > 4, "\(s)")
        }
        // physics 会把这几个改成散度、Re、Im；要保持原来的 ÷、ℜ、ℑ（以前的图不能变）
        let fresh = MathJaxEngine.shared!
        for (s, w) in [("a\\div b", 2180.4), ("\\Re z", 1293.0), ("\\Im z", 1019.0)] {
            guard case .success(let f) = fresh.formula(s, display: false) else { Issue.record("\(s)"); continue }
            // 打开 physics 之前的宽度（MathJax 给的是 1/1000 em，Formula 里是 em）
            #expect(abs(f.width - w / 1000) < 0.002, "\(s)：\(f.width)")
        }
    }

    @Test func mathLiveAliasesRenderInLabels() throws {
        for (alias, standard) in [(#"\dag"#, #"\dagger"#), (#"\ddag"#, #"\ddagger"#)] {
            let item = r.item(alias, size: 28, color: .black)
            #expect(item.errorText == nil)
            #expect(try inkBounds(item) == inkBounds(r.item(standard, size: 28, color: .black)))
        }
        for s in [#"点 A^{\dag}、B^{\ddag}"#, #"x^{\doubleprime}+\backdoubleprime\mathellipsis"#,
                  #"a\divides b\mvert c\mVert d\biconditional e\nor f\colonequals g"#,
                  #"A\nsubset B\nsupset C"#, #"\differentialD x+\capitalDifferentialD y+\imaginaryJ"#] {
            #expect(r.item(s, size: 16, color: .black).errorText == nil, "\(s)")
        }
    }

    @Test func errorsShowSource() {
        let item = r.item("\\frac{1}{", size: 16, color: .black)
        #expect(item.errorText != nil)
        #expect(r.item("\\notacommand x", size: 16, color: .black).errorText != nil)
    }

    /// 大小和原来的 SwiftMath 一致（单个字母完全一样）
    @Test func metricsMatchLatinModern() throws {
        let a = r.item("A", size: 40, color: .black)
        #expect(abs(a.size.width - 30.0) < 0.5)
        #expect(abs(a.size.height - 28.6) < 0.5)
        #expect(a.baseline < 0.5)
        let sub = r.item("A_1", size: 40, color: .black)
        #expect(sub.baseline > 4)                  // 下标在基线下面
    }

    @Test func chineseAndMathTogether() {
        let mixed = r.item("\\text{在 }\\triangle ABC\\text{ 中}", size: 16, color: .black)
        let math = r.item("\\triangle ABC", size: 16, color: .black)
        #expect(mixed.errorText == nil)
        #expect(mixed.size.width > math.size.width + 20)
        // 中文在花括号里，整体交给 MathJax，汉字由系统字体补上
        let inside = r.item("\\frac{中}{文}", size: 16, color: .black)
        #expect(inside.errorText == nil && inside.size.height > 16)
    }

    /// 拉长的箭头靠嵌套 svg 裁剪，不能伸到公式左边外面
    @Test func stretchyArrowStaysInside() throws {
        let item = r.item("\\overrightarrow{AB}", size: 40, color: .black)
        let ink = try inkBounds(item)
        #expect(ink.minX >= -1 && ink.maxX <= item.size.width + 1, "\(ink) vs \(item.size)")
        #expect(ink.maxY <= item.size.height + 1)
    }

    @Test func transformsComposeLikeSVG() {
        let t = SVGFlattener.transform("translate(10,0) scale(2)")
        #expect(CGPoint(x: 1, y: 0).applying(t) == CGPoint(x: 12, y: 0))
        #expect(SVGFlattener.number("1.633ex") == 1.633)
        let p = SVGFlattener.path("M10 10L20 10Q25 15 20 20T10 30Z").boundingBoxOfPath
        #expect(p.minX == 10 && p.maxY >= 25)
    }

    /// 拖动时每帧要重排的是动态数值标注
    @Test func fastEnoughForDragging() {
        // 三批里最快的一批：别的测试同时在跑，单看一次会忽快忽慢
        let best = (0..<3).map { k in
            let start = Date()
            for i in 0..<100 { _ = r.item("|AB| = \(String(format: "%.3f", 3 + Double(k * 100 + i) * 0.001))", size: 16, color: .black) }
            return Date().timeIntervalSince(start)
        }.min()!
        #expect(best < 0.5)
    }

    /// GEOSKETCH_MATHJAX_SHEET=路径 时画一张样张，人工比对
    @Test func sampleSheet() throws {
        guard let out = ProcessInfo.processInfo.environment["GEOSKETCH_MATHJAX_SHEET"] else { return }
        let samples = ["\\mathcal{ABCDEFGHLMNPRST}", "\\mathbb{NZQRC}\\ \\mathbb{ABH}", "\\mathscr{ABCFL}", "\\mathfrak{abgAB}\\quad \\mathit{diff}",
                       "\\mathsf{ABx}\\ \\mathtt{ABx}\\ \\mathbf{ABx}\\ \\bm{x\\alpha}\\ \\boldsymbol{x}", "\\frac{|BC|}{\\sin A}=\\frac{6.44}{\\sin 63^\\circ}=2R",
                       "\\text{在 }\\triangle ABC\\text{ 中，}\\angle A = 60^\\circ", "\\overrightarrow{AB}\\cdot\\overrightarrow{AC}=\\sqrt{3}",
                       "\\frac{中}{文}+\\left(\\frac{a}{b}\\right)^2", "\\color{red}{x}+\\textcolor{blue}{y}+\\colorbox{yellow}{z}+{\\color{RoyalBlue}w}", "\\aa\\ \\ss\\ \\begin{displaylines} a \\\\ b \\end{displaylines}", "\\frac{1}{"]
        let rowH: CGFloat = 80, W: CGFloat = 1100, H = rowH * CGFloat(samples.count) + 20, s: CGFloat = 2
        let c = CGContext(data: nil, width: Int(W * s), height: Int(H * s), bitsPerComponent: 8, bytesPerRow: 0,
                          space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        c.scaleBy(x: s, y: s); c.setFillColor(.white); c.fill(CGRect(x: 0, y: 0, width: W, height: H))
        for (i, tex) in samples.enumerated() {
            let item = r.item(tex, size: 36, color: RGBA(0.1, 0.1, 0.12))
            let y = H - 20 - CGFloat(i + 1) * rowH + 20
            c.setStrokeColor(CGColor(red: 0.2, green: 0.5, blue: 1, alpha: 0.35)); c.setLineWidth(0.5)
            c.stroke(CGRect(x: 20, y: y, width: item.size.width, height: item.size.height))
            r.draw(item, at: CGPoint(x: 20, y: y), in: c)
        }
        try NSBitmapImageRep(cgImage: c.makeImage()!).representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: out))
    }

    /// 画出来的墨迹范围（以 item 的左下角为原点）
    private func inkBounds(_ item: LatexRenderer.Item) throws -> CGRect {
        let pad = 40, w = Int(item.size.width) + 2 * pad, h = Int(item.size.height) + 2 * pad
        let c = try #require(CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4,
                                       space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        r.draw(item, at: CGPoint(x: pad, y: pad), in: c)
        let data = try #require(c.data).bindMemory(to: UInt8.self, capacity: w * h * 4)
        var minX = w, maxX = -1, minY = h, maxY = -1
        for y in 0..<h { for x in 0..<w where data[(y * w + x) * 4 + 3] > 40 {
            minX = min(minX, x); maxX = max(maxX, x); minY = min(minY, y); maxY = max(maxY, y)
        } }
        // 位图第 0 行在上面
        return CGRect(x: CGFloat(minX - pad), y: CGFloat(h - 1 - maxY - pad), width: CGFloat(maxX - minX), height: CGFloat(maxY - minY))
    }
}
