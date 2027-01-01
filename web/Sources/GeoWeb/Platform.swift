// 共用代码需要、但每个平台各自实现的部分：公式排版、文档、导出、图片
import AppKit
import SwiftUI
import UniformTypeIdentifiers
import GeoKernel

// MARK: 网页提供的函数

@_extern(wasm, module: "geo", name: "measure") func hostMeasure(_ p: UnsafePointer<UInt8>?, _ n: Int32, _ size: Double, _ style: Int32, _ out: UnsafeMutablePointer<Double>)
@_extern(wasm, module: "geo", name: "math") func hostMath(_ p: UnsafePointer<UInt8>?, _ n: Int32, _ display: Int32, _ out: UnsafeMutablePointer<Double>) -> Int32
/// 上一次返回的文字或数据，拷到 p
@_extern(wasm, module: "geo", name: "take") func hostTake(_ p: UnsafeMutablePointer<UInt8>?)
/// 把画图指令画成 PNG，返回字节数
@_extern(wasm, module: "geo", name: "raster") func hostRaster(_ ops: UnsafePointer<Double>?, _ n: Int32, _ s: UnsafePointer<UInt8>?, _ sn: Int32, _ w: Int32, _ h: Int32, _ scale: Double) -> Int32
/// 画成 w×h 像素的位图（RGBA，从上到下），坐标先乘 sx、sy
@_extern(wasm, module: "geo", name: "pixels") func hostPixels(_ ops: UnsafePointer<Double>?, _ n: Int32, _ s: UnsafePointer<UInt8>?, _ sn: Int32, _ w: Int32, _ h: Int32, _ sx: Double, _ sy: Double) -> Int32
/// 交出去一张位图，返回图片编号；用完丢掉
@_extern(wasm, module: "geo", name: "bitmap") func hostBitmap(_ p: UnsafePointer<UInt8>?, _ w: Int32, _ h: Int32) -> Int32
@_extern(wasm, module: "geo", name: "forget") func hostForget(_ id: Int32)
/// 文字的轮廓（JSON 数组：0 x y、1 x y、2 三个点、3 闭合；1000 为字号，基线左端是原点，y 向上）。0：拿不到轮廓
@_extern(wasm, module: "geo", name: "outline") func hostOutline(_ p: UnsafePointer<UInt8>?, _ n: Int32, _ style: Int32) -> Int32
@_extern(wasm, module: "geo", name: "image") func hostImage(_ p: UnsafePointer<UInt8>?, _ n: Int32) -> Int32
@_extern(wasm, module: "geo", name: "store") func hostStore(_ k: UnsafePointer<UInt8>?, _ kn: Int32, _ v: UnsafePointer<UInt8>?, _ vn: Int32)
@_extern(wasm, module: "geo", name: "log") func hostLog(_ p: UnsafePointer<UInt8>?, _ n: Int32)
@_extern(wasm, module: "geo", name: "mathParts") func hostMathParts(_ id: Int32) -> Int32
@_extern(wasm, module: "geo", name: "download") func hostDownload(_ n: UnsafePointer<UInt8>?, _ nn: Int32, _ t: UnsafePointer<UInt8>?, _ tn: Int32, _ d: UnsafePointer<UInt8>?, _ dn: Int32)

func withBytes<T>(_ s: String, _ f: (UnsafePointer<UInt8>?, Int32) -> T) -> T { let b = Array(s.utf8); return b.withUnsafeBufferPointer { f($0.baseAddress, Int32($0.count)) } }
func takeBytes(_ n: Int32) -> [UInt8] {
    guard n > 0 else { return [] }
    var b = [UInt8](repeating: 0, count: Int(n))
    b.withUnsafeMutableBufferPointer { hostTake($0.baseAddress) }
    return b
}
func log(_ s: String) { withBytes(s, hostLog) }

/// 把画图指令和用到的文字交给网页的某个函数
func handOver<T>(_ c: CGContext, _ f: (UnsafePointer<Double>?, Int32, UnsafePointer<UInt8>?, Int32) -> T) -> T {
    let s = Array((try? JSONEncoder().encode(c.strings)) ?? Data("[]".utf8))
    return c.ops.withUnsafeBufferPointer { o in s.withUnsafeBufferPointer { f(o.baseAddress, Int32(o.count), $0.baseAddress, Int32($0.count)) } }
}
extension CGContext {
    func imageBytes(_ w: Int, _ h: Int) -> [UInt8]? {
        let n = handOver(self) { hostPixels($0, $1, $2, $3, Int32(w), Int32(h), 1, 1) }
        guard n == w * h * 4 else { return nil }
        return takeBytes(n)
    }
    func pixels(_ w: Int, _ h: Int, sx: Double = 1, sy: Double = 1) -> [UInt8] {
        let n = handOver(self) { hostPixels($0, $1, $2, $3, Int32(w), Int32(h), sx, sy) }
        let b = takeBytes(n)
        return b.count == w * h * 4 ? b : [UInt8](repeating: 255, count: w * h * 4)
    }
    /// 有大小的画布（FigureBatch.context）画完以后
    func makeImage() -> CGImage? { width > 0 && height > 0 ? CGImage(pixels: pixels(width, height), width: width, height: height) : nil }
}

func installHost() {
    CGImage.keep = { i in i.pixels.withUnsafeBufferPointer { Int(hostBitmap($0.baseAddress, Int32(i.width), Int32(i.height))) } }
    CGImage.forget = { hostForget(Int32($0)) }
    WebText.measure = { s, size, style in
        var o = [0.0, 0, 0]
        withBytes(s) { hostMeasure($0, $1, size, Int32(style), &o) }
        return TextMetrics(o[0], o[1], o[2])
    }
    WebText.math = { s, display in
        var o = [0.0, 0, 0, 0]
        let id = withBytes(s) { hostMath($0, $1, display ? 1 : 0, &o) }
        if id < 0 { return (0, TextMetrics(0, 0, 0), String(decoding: takeBytes(Int32(o[3])), as: UTF8.self)) }
        return (Int(id), TextMetrics(o[0], o[1], o[2]), nil)
    }
    UserDefaults.standard.onChange = { k, v in
        withBytes(k) { kp, kn in withBytes(v ?? "") { vp, vn in hostStore(kp, kn, vp, v == nil ? -1 : vn) } }
    }
}

// MARK: 公式

@MainActor
final class LatexRenderer {
    static let shared = LatexRenderer()
    /// 设置：笔画描粗多少，千分之一字号（见 TextWeight）
    static var stroke = TextWeight.medium.stroke

    struct Piece {
        enum Content { case math(Int), text(String) }
        let content: Content, width: Double, above: Double, below: Double
    }
    final class Item {
        let pieces: [Piece], size: CGSize, baseline: CGFloat, errorText: String?
        let fontSize: Double, color: RGBA
        /// 原来的 LaTeX（导出 SVG 时判断能不能写成文字）
        var source = ""
        init(pieces: [Piece], errorText: String?, fontSize: Double, color: RGBA) {
            self.pieces = pieces; self.errorText = errorText; self.fontSize = fontSize; self.color = color
            baseline = pieces.map(\.below).max() ?? 0
            size = CGSize(width: pieces.reduce(0) { $0 + $1.width }, height: (pieces.map(\.above).max() ?? 0) + baseline)
        }
    }
    private struct Key: Hashable { let latex: String, size: Double, color: RGBA, display: Bool }
    private var cache: [Key: Item] = [:]
    private var plainCache: [Key: Item] = [:]
    /// 网页字体就绪后重新排版
    func reset() { cache = [:]; plainCache = [:] }

    /// 纯文本排版（操作按钮文字用：不经 LaTeX 解析，空格和符号原样显示）
    func plain(_ text: String, size: Double, color: RGBA) -> Item {
        let key = Key(latex: text, size: size, color: color, display: false)
        if let hit = plainCache[key] { return hit }
        if plainCache.count > 1000 { plainCache.removeAll() }
        let item = Item(pieces: [Self.text(text, size)], errorText: nil, fontSize: size, color: color)
        item.source = text
        plainCache[key] = item
        return item
    }

    func item(_ source: String, size: Double, color: RGBA, display: Bool = false) -> Item {
        let latex = Self.macros.expand(source)
        let key = Key(latex: latex, size: size, color: color, display: display)
        if let hit = cache[key] { return hit }
        if cache.count > 3000 { cache.removeAll() }
        var pieces: [Piece] = [], error: String?
        for seg in Self.segments(latex) {
            switch seg {
            case .math(let src):
                let r = WebText.math(src, display)
                if let e = r.error { error = e } else {
                    pieces.append(Piece(content: .math(r.id), width: r.m.width * size, above: r.m.above * size, below: r.m.below * size))
                }
            case .text(let s): pieces.append(Self.text(s, size))
            }
            if error != nil { break }
        }
        let item = error == nil ? Item(pieces: pieces, errorText: nil, fontSize: size, color: color)
                                : Item(pieces: [Self.text(latex, size * 0.8)], errorText: error, fontSize: size * 0.8, color: .red)
        item.source = latex
        cache[key] = item
        return item
    }
    private static func text(_ s: String, _ size: Double) -> Piece {
        let m = WebText.measure(s, size, 0)
        return Piece(content: .text(s), width: m.width, above: m.above, below: m.below)
    }
    func draw(_ item: Item, at origin: CGPoint, in surface: some DrawingSurface) {
        if let svg = surface as? SVGSurface { drawSVG(item, at: origin, in: svg); return }
        guard let ctx = surface as? CGContext else { return }
        var x = origin.x
        let y = origin.y + item.baseline
        for p in item.pieces {
            switch p.content {
            case .math(let id): ctx.math(id, size: item.fontSize, bold: Self.stroke, color: item.color.cgColor, at: CGPoint(x: x, y: y))
            case .text(let s): ctx.text(s, size: item.fontSize, style: 0, bold: Self.stroke, color: item.color.cgColor, at: CGPoint(x: x, y: y))
            }
            x += p.width
        }
    }
}

extension LatexRenderer {
    /// 导出 SVG：公式用 MathJax 拆好的路径，中文保持为文字
    struct Part: Decodable {
        var d: String?, t: String?, size: Double?, m: [Double], s: Double?, c: String?
        var k: Clip?
        struct Clip: Decodable { var m: [Double]; var box: [Double] }
    }
    static func parts(_ id: Int) -> [Part] { (try? JSONDecoder().decode([Part].self, from: Data(takeBytes(hostMathParts(Int32(id)))))) ?? [] }
    static func affine(_ v: [Double]) -> CGAffineTransform {
        v.count == 6 ? CGAffineTransform(a: v[0], b: v[1], c: v[2], d: v[3], tx: v[4], ty: v[5]) : .identity
    }
    fileprivate func drawSVG(_ item: Item, at origin: CGPoint, in svg: SVGSurface) {
        // 简单的标注（A、A_1、−2、60°）写成文字，别的软件里能直接改
        if item.errorText == nil, let l = SVGSurface.plainLabel(item.source) {
            svg.label(l, size: item.fontSize, color: item.color.cgColor, at: CGPoint(x: origin.x, y: origin.y + item.baseline))
            return
        }
        var x = origin.x
        let y = origin.y + item.baseline, color = item.color.cgColor
        for p in item.pieces {
            switch p.content {
            case .math(let id):
                let parts = Self.parts(id)
                // 和 Mac 版一样：基线左端 → 缩放到字号（y 向下，单位 1/1000 em）
                let base = CGAffineTransform(scaleX: item.fontSize / 1000, y: -item.fontSize / 1000)
                    .concatenating(CGAffineTransform(translationX: x, y: y))
                for part in parts {
                    let m = Self.affine(part.m).concatenating(base)
                    if let d = part.d {
                        let clip = part.k.map { c -> (rect: CGRect, transform: CGAffineTransform) in
                            (CGRect(x: c.box[0], y: c.box[1], width: c.box[2], height: c.box[3]), Self.affine(c.m).concatenating(base))
                        }
                        svg.rawPath(d, transform: m, stroke: (part.s ?? 0) > 0 ? part.s : nil, bold: Self.stroke, color: color, css: part.c, clip: clip)
                    } else if let t = part.t {
                        // 字按 y 向上画：在 m 下再翻一次
                        svg.saveGState()
                        svg.concatenate(CGAffineTransform(scaleX: 1, y: -1).concatenating(m))
                        svg.text(t, font: SVGSurface.textFont, size: part.size ?? 884, color: color, at: .zero)
                        svg.restoreGState()
                    }
                }
            case .text(let s):
                svg.text(s, font: SVGSurface.textFont, size: item.fontSize, color: color, at: CGPoint(x: x, y: y))
            }
            x += p.width
        }
    }
}

// MARK: SVG 里和平台有关的几样（Mac 版在 SVGSurfaceMac.swift）

extension SVGSurface {
    static func rgba(_ c: CGColor) -> (Double, Double, Double, Double) { (c.r, c.g, c.b, c.a) }
    static func imageURL(_ image: CGImage) -> String? {
        // 无需等浏览器异步解码完成，按原格式嵌入，避免再次压缩。
        let data: Data
        if let source = image.source { data = source }
        else {
            let c = CGContext()
            c.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
            let n = handOver(c) { hostRaster($0, $1, $2, $3, Int32(image.width), Int32(image.height), 1) }
            guard n > 0 else { return nil }
            data = Data(takeBytes(n))
        }
        let mime = PNGMetadata.isPNG(data) ? "image/png" : "image/jpeg"
        return "data:" + mime + ";base64," + data.base64EncodedString()
    }

    /// 网页版的 CGPath 是一串指令：圆弧、矩形、椭圆都换成直线和三次贝塞尔
    static func segments(of p: CGPath) -> [PathSegment] {
        var out: [PathSegment] = [], i = 0
        let o = p.ops
        func arc(_ c: CGPoint, _ r: Double, _ s: Double, _ e: Double, _ cw: Bool, _ t: CGAffineTransform, start: Bool) {
            var sweep = e - s
            if cw { while sweep > 0 { sweep -= 2 * .pi } } else { while sweep < 0 { sweep += 2 * .pi } }
            let n = max(1, Int((abs(sweep) / (.pi / 2) - 1e-9).rounded(.up)))
            let step = sweep / Double(n), k = 4 / 3 * tan(step / 4)
            func at(_ a: Double) -> CGPoint { CGPoint(x: c.x + r * cos(a), y: c.y + r * sin(a)) }
            out.append(start ? .move(at(s).applying(t)) : .line(at(s).applying(t)))
            for j in 0..<n {
                let a0 = s + step * Double(j), a1 = a0 + step, p0 = at(a0), p1 = at(a1)
                out.append(.curve(CGPoint(x: p0.x - k * r * sin(a0), y: p0.y + k * r * cos(a0)).applying(t),
                                  CGPoint(x: p1.x + k * r * sin(a1), y: p1.y - k * r * cos(a1)).applying(t), p1.applying(t)))
            }
        }
        func rect(_ x: Double, _ y: Double, _ w: Double, _ h: Double) {
            out += [.move(CGPoint(x: x, y: y)), .line(CGPoint(x: x + w, y: y)), .line(CGPoint(x: x + w, y: y + h)), .line(CGPoint(x: x, y: y + h)), .close]
        }
        var open = false
        while i < o.count {
            switch o[i] {
            case 2: out.append(.move(CGPoint(x: o[i + 1], y: o[i + 2]))); open = true; i += 3
            case 3: out.append(open ? .line(CGPoint(x: o[i + 1], y: o[i + 2])) : .move(CGPoint(x: o[i + 1], y: o[i + 2]))); open = true; i += 3
            case 4: out.append(.close); i += 1
            case 5: arc(CGPoint(x: o[i + 1], y: o[i + 2]), o[i + 3], o[i + 4], o[i + 5], o[i + 6] == 1, .identity, start: !open); open = true; i += 7
            case 26:
                let t = CGAffineTransform(a: o[i + 1], b: o[i + 2], c: o[i + 3], d: o[i + 4], tx: o[i + 5], ty: o[i + 6])
                arc(CGPoint(x: o[i + 7], y: o[i + 8]), o[i + 9], o[i + 10], o[i + 11], o[i + 12] == 1, t, start: !open); open = true; i += 13
            case 6: rect(o[i + 1], o[i + 2], o[i + 3], o[i + 4]); i += 5
            case 7:
                let r = CGRect(x: o[i + 1], y: o[i + 2], width: o[i + 3], height: o[i + 4])
                let t = CGAffineTransform(a: r.width / 2, b: 0, c: 0, d: r.height / 2, tx: r.midX, ty: r.midY)
                arc(.zero, 1, 0, 2 * .pi, false, t, start: true); out.append(.close); i += 5
            case 27:
                // 圆角矩形：近似成直角（只在界面里用到）
                rect(o[i + 1], o[i + 2], o[i + 3], o[i + 4]); i += 6
            case 29:
                out.append(.quad(CGPoint(x: o[i + 1], y: o[i + 2]), CGPoint(x: o[i + 3], y: o[i + 4]))); open = true; i += 5
            default: i += 1
            }
        }
        return out
    }
}

// MARK: 文档

final class SketchDocument: ObservableObject {
    @Published private var stored = Sketch() { didSet { revision &+= 1; if !changingView { content &+= 1 } } }
    /// 每次改完都按“显示条件”把图形显示或隐藏（和 Mac 的一样）
    var sketch: Sketch {
        get { stored }
        set { var s = newValue; s.settleConditions(); stored = s }
    }
    private(set) var revision = 0
    /// 图形改了才递增；平移缩放只递增 revision（和 Mac 的一样）
    private(set) var content = 0
    private(set) var changingView = false
    func setView(_ v: ViewState) {
        guard v != stored.view else { return }
        changingView = true
        stored.view = v
        changingView = false
    }
    init(sketch: Sketch = Sketch()) { self.sketch = sketch }
    static func fresh() -> SketchDocument {
        var s = Sketch()
        let prefs = SettingsStore.stored()
        s.background = prefs.newBackground
        s.look = prefs.freshLook
        return SketchDocument(sketch: s)
    }
    /// 新建的三维画板：一个场景，课本斜二测视角，显示坐标轴和网格
    static func fresh3D() -> SketchDocument { space([SpaceEditorModel.freshScene()]) }
    static func space(_ scenes: [SpaceScene]) -> SketchDocument {
        var s = Sketch()
        s.space = SpaceBoard(scenes: scenes)
        return SketchDocument(sketch: s)
    }
}

// MARK: 导出

@MainActor
enum Exporter {
    /// 网页收到后另存为文件：名字、类型、内容
    static var download: ((String, String, Data) -> Void)?

    static func background(_ editor: EditorModel) -> RGBA? {
        let bg = editor.sketch.background
        return editor.settings.value.exportBackground && bg != .white ? bg : nil
    }
    static func record(_ editor: EditorModel, only: Set<UUID>? = nil, opaque: Bool = false) -> (CGContext, CGSize)? {
        prepare(editor, only: only, opaque: opaque).map { let c = CGContext(); $0.draw(c); return (c, $0.size) }
    }
    /// 导出范围的大小，和把它画出来的办法（批量出图时直接画进总览图）
    static func prepare(_ editor: EditorModel, only: Set<UUID>? = nil, opaque: Bool = false) -> (size: CGSize, draw: (CGContext) -> Void)? {
        var sketch = editor.exportSketch
        if let only { for i in sketch.objects.indices where !only.contains(sketch.objects[i].id) { sketch.objects[i].hidden = true } }
        var r = SketchRenderer(sketch: sketch, geometry: editor.geometry, viewport: editor.viewport,
                               showInk: editor.showInk, showButtons: editor.settings.value.exportButtons)
        r.traces = editor.shownTraces(only: only)
        guard let content = r.contentBounds() else { return nil }
        let rect = content.insetBy(dx: -12, dy: -12).intersection(editor.viewport.bounds).integral
        guard !rect.isNull, rect.width > 1, rect.height > 1 else { return nil }
        let bg = background(editor) ?? (opaque ? .white : nil)
        return (rect.size, { ctx in
            if let bg {
                ctx.setFillColor(bg.cgColor)
                ctx.fill(CGRect(origin: .zero, size: rect.size))
            }
            ctx.translateBy(x: -rect.minX, y: -rect.minY)
            r.draw(in: ctx)
        })
    }
    static func rasterize(_ ctx: CGContext, _ size: CGSize, scale: Double) -> Data? {
        let n = handOver(ctx) { hostRaster($0, $1, $2, $3, Int32(size.width), Int32(size.height), scale) }
        return n > 0 ? Data(takeBytes(n)) : nil
    }
    static func pngData(_ editor: EditorModel, scale: CGFloat = 6, only: Set<UUID>? = nil, opaque: Bool = false) -> Data? {
        record(editor, only: only, opaque: opaque).flatMap { ctx, size in
            rasterize(ctx, size, scale: Clipboard.pngScale(for: size, requested: scale))
        }
    }
    static func exportPNG(_ e: EditorModel) {
        guard let png = pngData(e) else { e.status.message = "画板是空的，没有可导出的内容"; return }
        let f = Clipboard.Fragment(objects: e.sketch.objects)
        download?("图形.png", "image/png", f.text.map { PNGMetadata.embed($0, keyword: Clipboard.keyword, in: png) } ?? png)
    }
    /// PDF：矢量的，文字也是轮廓
    static func pdfData(_ e: EditorModel, only: Set<UUID>? = nil) -> Data? { record(e, only: only).map { PDFWriter($0.0, size: $0.1).data() } }
    static func exportPDF(_ e: EditorModel) {
        guard let pdf = pdfData(e) else { e.status.message = "画板是空的，没有可导出的内容"; return }
        download?("图形.pdf", "application/pdf", pdf)
    }
    /// SVG：和画布上一样，每个对象一组；带着图形数据，拖回 GeoSketch 可以继续编辑
    static func svgData(_ editor: EditorModel, only: Set<UUID>? = nil) -> Data? {
        var r = SketchRenderer(sketch: editor.exportSketch.showing(only: only), geometry: editor.geometry, viewport: editor.viewport,
                               showInk: editor.showInk, showButtons: editor.settings.value.exportButtons)
        r.traces = editor.shownTraces(only: only)
        guard let content = r.contentBounds() else { return nil }
        let rect = content.insetBy(dx: -12, dy: -12).intersection(editor.viewport.bounds).integral
        guard !rect.isNull, rect.width > 1, rect.height > 1 else { return nil }
        let svg = SVGSurface(size: rect.size)
        svg.translateBy(x: -rect.minX, y: -rect.minY)
        r.draw(in: svg)
        let ids = only ?? Set(editor.sketch.objects.filter { !$0.hidden && ($0.kind != .ink || editor.showInk) }.map(\.id))
        let meta = Clipboard.Fragment(objects: editor.sketch.extract(ids)).text
        return Data(svg.document(background: background(editor)?.cgColor, metadata: meta).utf8)
    }
    static func exportSVG(_ e: EditorModel) {
        guard let svg = svgData(e) else { e.status.message = "画板是空的，没有可导出的内容"; return }
        download?("图形.svg", "image/svg+xml", svg)
    }
    /// 拷贝为 SVG：由网页的拷贝流程写进系统剪贴板（见 main.swift 的 copy）
    static func copySVG(_ e: EditorModel) { _ = Clipboard.copy(e) }
    /// ⌘C 时按设置附带的格式（网页版没有“拷贝为 PDF”）
    static func addCopyFormats(_ editor: EditorModel, ids: Set<UUID>, to pb: NSPasteboard) {
        // Windows 普通拷贝也给 Office 一份矢量图。含导入位图时默认仍只拷高清 PNG，明确选择 SVG 或 EMF 时再嵌入位图。
        let format = editor.settings.value.copyFormat
        // EduEditer 的图形由这段 TikZ 转
        if format == .sde, let tex = tikzTeXForExport(editor, only: ids) { pb.setString(tex, forType: Clipboard.eeType) }
        let office = app.native && format == .png && !editor.sketch.objects.contains {
            guard ids.contains($0.id), !$0.hidden, case .image(let image) = $0.definition else { return false }
            return image.space == nil
        }
        guard office || format == .svg || format == .emf, let svg = svgData(editor, only: ids) else { return }
        pb.setData(svg, forType: Clipboard.svgType)
    }
    static func addCopyText(_ editor: EditorModel, ids: Set<UUID>, to pb: NSPasteboard) {}
    static func addSVG(_ editor: EditorModel, to pb: NSPasteboard) {
        if pb.data(forType: Clipboard.svgType) == nil, let svg = svgData(editor, only: Clipboard.sourceIDs(editor)) { pb.setData(svg, forType: Clipboard.svgType) }
    }
    static func copyToPasteboard(_ e: EditorModel) { _ = Clipboard.copy(e) }
}

// MARK: 图片

@MainActor
enum ImageCache {
    private static var cache: [Int: CGImage] = [:]
    static func image(_ d: Data) -> CGImage? {
        let key = d.hashValue
        if let i = cache[key] { return i }
        guard let s = Clipboard.pixelSize(d) else { return nil }
        let b = Array(d)
        let id = b.withUnsafeBufferPointer { hostImage($0.baseAddress, Int32($0.count)) }
        let i = CGImage(id: Int(id), width: s.0, height: s.1, source: d)
        cache[key] = i
        return i
    }
}

extension Clipboard {
    /// PNG、JPEG 的像素大小（读文件头）
    static func pixelSize(_ d: Data) -> (Int, Int)? {
        let b = Array(d.prefix(200_000))
        if PNGMetadata.isPNG(d), b.count > 24 {
            return (Int(b[18]) << 8 | Int(b[19]) | Int(b[17]) << 16, Int(b[22]) << 8 | Int(b[23]) | Int(b[21]) << 16)
        }
        guard b.count > 4, b[0] == 0xFF, b[1] == 0xD8 else { return nil }
        var i = 2
        while i + 9 < b.count, b[i] == 0xFF {
            let m = b[i + 1], len = Int(b[i + 2]) << 8 | Int(b[i + 3])
            if (0xC0...0xCF).contains(m), ![0xC4, 0xC8, 0xCC].contains(m) { return (Int(b[i + 7]) << 8 | Int(b[i + 8]), Int(b[i + 5]) << 8 | Int(b[i + 6])) }
            i += 2 + len
        }
        return nil
    }
    static func normalized(_ d: Data) -> (Data, CGSize)? {
        guard let (w, h) = pixelSize(d), w > 0, h > 0 else { return nil }
        return (d, CGSize(width: Double(w), height: Double(h)))
    }
}
