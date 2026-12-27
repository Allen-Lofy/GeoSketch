import AppKit
import GeoKernel

/// MCP 的批量出图：很多张排好版、存成文件，拼成一张总览图交给模型看。
/// 存文件、画总览图各平台自己实现（Mac 版在 FigureBatch.swift，网页内核在 MCPBridge.swift）
@MainActor
enum FigureBatch {
    typealias Failure = HelperTool.Failure

    static func sketch(_ raw: Any?) throws -> Sketch {
        guard let raw, JSONSerialization.isValidJSONObject(raw),
              let s = try? JSONDecoder().decode(Sketch.self, from: JSONSerialization.data(withJSONObject: raw)) else { throw Failure(message: "图形数据读不出来") }
        return s
    }

    // MARK: - 出图

    /// 一张准备好的图：平面或三维
    enum Figure {
        case flat(EditorModel), space(SpaceEditorModel)

        /// keep：脚本里明写了要画的坐标轴部分
        @MainActor init(_ sketch: Sketch, size: CGSize, style: String, settings: SettingsStore, keep: Set<String> = []) {
            var s = sketch
            if s.space != nil {
                let e = SpaceEditorModel(document: SketchDocument(sketch: s))
                e.viewSize = size
                e.zoomToFit()
                self = .space(e)
                return
            }
            s.ensureAxisLines()
            if style == "plain" || style == "rich" {
                let all = Set(s.objects.map(\.id)), open = TextbookStyle.openAxes(s, all)
                TextbookStyle.apply(to: &s, created: all, rich: style == "rich", keep: keep)
                TextbookStyle.finish(&s, created: all, axes: open, grid: keep.contains("grid"))
            }
            let e = EditorModel(document: SketchDocument(sketch: s))
            e.settings = settings
            e.viewSize = size
            if let v = FigureChecks.fitting(e, padding: 60, maxScale: .infinity, including: FigureChecks.framing(e.sketch, e.geometry)) { e.document.sketch.view = v }
            self = .flat(e)
        }

        @MainActor var sketch: Sketch { switch self { case .flat(let e): e.sketch; case .space(let e): e.document.sketch } }

        @MainActor func png(_ scale: CGFloat, opaque: Bool) -> Data? {
            switch self {
            case .flat(let e): return Exporter.pngData(e, scale: scale, opaque: opaque)
            case .space(let e): return SpaceExporter.pngData(e, scale: scale)
            }
        }

        /// 要存的文件
        @MainActor func file(_ format: String, scale: CGFloat, factor: Double) throws -> Data {
            let data: Data?
            switch (self, format) {
            case (.flat(let e), "png"):
                data = Exporter.pngData(e, scale: scale).map { p in Clipboard.Fragment(objects: e.sketch.objects).text.map { PNGMetadata.embed($0, keyword: Clipboard.keyword, in: p) } ?? p }
            case (.space(let e), "png"): data = SpaceExporter.pngData(e, scale: scale)
            case (.flat(let e), "pdf"): data = Exporter.pdfData(e)
            case (.space(let e), "pdf"): data = SpaceExporter.pdfData(e)
            case (.flat(let e), "svg"): data = Exporter.svgData(e)
            case (.space(let e), "svg"): data = SpaceExporter.svgData(e)
            case (.flat(let e), "tikz"):
                let r = SketchRenderer(sketch: e.sketch, geometry: e.geometry, viewport: e.viewport)
                guard let rect = TikZExporter.exportRect(r) else { throw Failure(message: "图是空的") }
                var o = TikZExporter.Options(settings: e.settings)
                o.factor = factor
                let t = TikZExporter(sketch: e.sketch, geometry: e.geometry, viewport: e.viewport, rect: rect, options: o).export()
                data = Data((t.preamble.map { "% 导言区：\($0)" } + [t.code, ""]).joined(separator: "\n").utf8)
            case (.space(let e), "tikz"): data = SpaceExporter.tikz(e, factor: factor / 0.6).map { Data($0.utf8) }
            default:
                let enc = JSONEncoder()
                enc.outputFormatting = [.prettyPrinted, .sortedKeys]
                data = try enc.encode(sketch)
            }
            guard let data else { throw Failure(message: "图是空的，没有可画的内容") }
            return data
        }

        /// 字母压在线上的提示
        @MainActor var pressed: [String] {
            guard case .flat(let e) = self else { return [] }
            return FigureChecks.pressed(e)
        }

        @MainActor var checks: [String] {
            guard case .flat(let e) = self else {
                guard case .space(let e) = self, e.scene.view.preset == .oblique, e.scene.objects.contains(where: { o in
                    guard !o.hidden, case .solid(let m)? = e.geometry[o.id] else { return false }
                    return m.ball != nil
                }) else { return [] }
                return ["球在斜二测里会画成椭圆：把 view(preset=oblique) 改成 view(preset=isometric)"]
            }
            let clash = FigureChecks.labelClashes(e), over = FigureChecks.textOverlaps(e)
            return (clash.isEmpty ? [] : ["标签互相压住：" + clash.joined(separator: "、")]) + (over.isEmpty ? [] : ["文字压在图形上：" + over.joined(separator: "、")]) + pressed + FigureChecks.slips(e)
        }
    }

    /// items：[{name, sketch, files: {格式: 路径}}]。返回每张的情况和总览图
    static func draw(_ req: [String: Any], _ p: HelperTool.Preferences) -> [String: Any] {
        func number(_ k: String, _ d: Double, _ r: ClosedRange<Double>) -> Double { min(r.upperBound, max(r.lowerBound, HelperTool.number(req[k]) ?? d)) }
        let size = CGSize(width: number("width", 640, 100...4000), height: number("height", 460, 100...4000))
        let scale = number("scale", 3, 0.5...6), factor = number("factor", 0.6, 0.1...5), style = req["style"] as? String ?? "none"
        let wantSheet = req["sheet"] as? Bool ?? true
        var out: [[String: Any]] = [], cells: [Sheet.Cell] = []
        for item in req["items"] as? [[String: Any]] ?? [] {
            autoreleasepool {
                var r: [String: Any] = [:]
                do {
                    let s = try sketch(item["sketch"]), keep = Set(item["keep"] as? [String] ?? [])
                    var f = Figure(s, size: size, style: style, settings: p.settings, keep: keep)
                    // 太挤，字母避不开线：没指定画面大小时放大一些再排（字的大小不变）
                    if req["width"] == nil, req["height"] == nil, !f.pressed.isEmpty {
                        for k in [1.3, 1.7] {
                            let g = Figure(s, size: CGSize(width: size.width * k, height: size.height * k), style: style, settings: p.settings, keep: keep)
                            if g.pressed.isEmpty { f = g; break }
                        }
                    }
                    for (format, path) in item["files"] as? [String: String] ?? [:] {
                        try write(f.file(format, scale: scale, factor: factor), to: path)
                    }
                    r["warnings"] = f.checks
                    if wantSheet {
                        guard let c = cell(item["name"] as? String ?? "", f) else { throw Failure(message: "图是空的，没有可画的内容") }
                        cells.append(c)
                    }
                } catch let e as Failure { r["error"] = e.message } catch { r["error"] = "\(error.localizedDescription)" }
                out.append(r)
            }
        }
        return ["items": out, "sheets": Sheet.pages(cells, perPage: 12).map { $0.base64EncodedString() }]
    }
}

/// 总览图怎么排：每格几张图并排，上面留一行标题。y 向上
struct SheetLayout {
    var size = CGSize.zero
    private var cell = CGSize.zero, step = CGSize.zero, columns = 1
    private static let head: CGFloat = 24, gap: CGFloat = 10

    /// cells：每格里各张图的大小；most：一张图最大多大。长边不超过 1560 像素
    init(_ cells: [[CGSize]], most: CGSize) {
        let across = cells.map(\.count).max() ?? 1, head = Self.head, gap = Self.gap, limit: CGFloat = 1560
        var best = (area: CGFloat(-1), columns: 1, box: CGSize.zero)
        // 试几种列数，取格子最大的
        for n in 1...max(1, cells.count) {
            let rows = (cells.count + n - 1) / n
            var w = (limit - gap) / CGFloat(n * across) - gap, h = w * 0.72
            let tall = (limit - gap) / CGFloat(rows) - gap - head
            if h > tall { h = tall; w = h / 0.72 }
            w = min(w, most.width); h = min(h, most.height)
            if w * h > best.area + 1 { best = (w * h, n, CGSize(width: w, height: h)) }
        }
        cell = best.box
        columns = best.columns
        // 图都比格子扁：格子也压扁一些
        let used = cells.joined().map { $0.height * min(cell.width / $0.width, cell.height / $0.height) }.max() ?? cell.height
        cell.height = max(60, used)
        let rows = (cells.count + columns - 1) / columns
        step = CGSize(width: (cell.width + gap) * CGFloat(across), height: cell.height + gap + head)
        size = CGSize(width: step.width * CGFloat(columns) + gap, height: step.height * CGFloat(rows) + gap)
    }

    /// 第 i 格里第 k 张图的位置；标题在它上面
    func box(_ i: Int, _ k: Int) -> CGRect {
        CGRect(x: Self.gap + CGFloat(i % columns) * step.width + CGFloat(k) * (cell.width + Self.gap),
               y: size.height - Self.gap - CGFloat(i / columns) * step.height - Self.head - cell.height, width: cell.width, height: cell.height)
    }
}
