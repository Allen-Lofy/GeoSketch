import AppKit
import GeoKernel

/// 开发用的命令行模式：把一张图分别用画布渲染器出 PNG、用 TikZ 导出器出 .tex，供 scripts/tikz-compare.sh 比对。
///
///     GeoSketch --tikz-compare <输入.geosketch 或 构造脚本.txt> <输出目录> [--size 800x560] [--factor 1] [--doc-font]
///
/// 构造脚本里可以写一行 `# view: 中心x 中心y 缩放`，否则自动适配画面。
@MainActor
enum CompareTool {
    static func runIfRequested() {
        let args = CommandLine.arguments
        // 构造脚本 → .geosketch 文件（准备演示用的文档）
        if let i = args.firstIndex(of: "--script-to-sketch"), i + 2 < args.count {
            do {
                let text = try String(contentsOfFile: args[i + 1], encoding: .utf8)
                var s = Sketch(objects: try ConstructionScript.parse(text))
                s.ensureAxisLines()
                for line in text.components(separatedBy: .newlines) where line.hasPrefix("# view:") {
                    let n = line.dropFirst(7).split(separator: " ").compactMap { Double($0) }
                    if n.count == 3 { s.view = ViewState(center: Vec2(n[0], n[1]), scale: n[2]) }
                }
                let enc = JSONEncoder(); enc.outputFormatting = [.prettyPrinted, .sortedKeys]
                try enc.encode(s).write(to: URL(fileURLWithPath: args[i + 2]))
                exit(0)
            } catch { FileHandle.standardError.write(Data("错误：\(error)\n".utf8)); exit(1) }
        }
        guard let i = args.firstIndex(of: "--tikz-compare"), args.count > i + 2 else { return }
        do {
            try run(input: URL(fileURLWithPath: args[i + 1]), outDir: URL(fileURLWithPath: args[i + 2]), args: args)
            exit(0)
        } catch {
            FileHandle.standardError.write(Data("错误：\(error)\n".utf8))
            exit(1)
        }
    }

    static func value(_ args: [String], _ key: String) -> String? {
        guard let i = args.firstIndex(of: key), i + 1 < args.count else { return nil }
        return args[i + 1]
    }

    static func run(input: URL, outDir: URL, args: [String]) throws {
        var size = CGSize(width: 800, height: 560)
        if let s = value(args, "--size") {
            let p = s.split(separator: "x").compactMap { Double($0) }
            if p.count == 2 { size = CGSize(width: p[0], height: p[1]) }
        }
        var options = TikZExporter.Options()
        options.factor = value(args, "--factor").flatMap(Double.init) ?? 1
        options.documentFontSize = args.contains("--doc-font")

        var sketch: Sketch
        var fixedView: ViewState?
        if ["geosketch", "json"].contains(input.pathExtension) {
            sketch = try JSONDecoder().decode(Sketch.self, from: Data(contentsOf: input))
            fixedView = sketch.view
        } else {
            let text = try String(contentsOf: input, encoding: .utf8)
            sketch = Sketch(objects: try ConstructionScript.parse(text))
            for line in text.components(separatedBy: .newlines) where line.hasPrefix("# view:") {
                let n = line.dropFirst(7).split(separator: " ").compactMap { Double($0) }
                if n.count == 3 { fixedView = ViewState(center: Vec2(n[0], n[1]), scale: n[2]) }
            }
        }
        sketch.ensureAxisLines()
        var geometry = Solver.solve(sketch).geometry
        if let v = fixedView {
            sketch.view = v
        } else if let fit = SketchRenderer.fittingView(for: sketch, geometry: geometry, size: size, padding: 70) {
            sketch.view = fit
        }
        geometry = Solver.solve(sketch).geometry
        let vp = Viewport(sketch.view, size: size)
        let r = SketchRenderer(sketch: sketch, geometry: geometry, viewport: vp)
        guard let rect = TikZExporter.exportRect(r) else { throw NSError(domain: "空画板", code: 1) }

        try FileManager.default.createDirectory(at: outDir, withIntermediateDirectories: true)
        // 1. 画布渲染（3 倍）
        let k: CGFloat = 3
        let w = Int(rect.width * k), h = Int(rect.height * k)
        guard let cs = CGColorSpace(name: CGColorSpace.sRGB),
              let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0, space: cs,
                                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { throw NSError(domain: "ctx", code: 2) }
        ctx.scaleBy(x: k, y: k)
        ctx.setFillColor(.white)
        ctx.fill(CGRect(origin: .zero, size: rect.size))
        ctx.translateBy(x: -rect.minX, y: -rect.minY)
        r.draw(in: ctx)
        guard let img = ctx.makeImage(),
              let png = NSBitmapImageRep(cgImage: img).representation(using: .png, properties: [:]) else { throw NSError(domain: "png", code: 3) }
        try png.write(to: outDir.appendingPathComponent("app.png"))

        // 2. TikZ
        let result = TikZExporter(sketch: sketch, geometry: geometry, viewport: vp, rect: rect, options: options).export()
        try result.code.write(to: outDir.appendingPathComponent("snippet.tex"), atomically: true, encoding: .utf8)
        let doc = """
        \\documentclass[border=0pt]{standalone}
        \\usepackage{ctex}
        \\usepackage{amsmath}
        \\usepackage{tikz}
        \\begin{document}
        \(result.code)
        \\end{document}
        """
        try doc.write(to: outDir.appendingPathComponent("figure.tex"), atomically: true, encoding: .utf8)
        print("rect \(Int(rect.width))x\(Int(rect.height)) factor \(options.factor)")
    }
}
