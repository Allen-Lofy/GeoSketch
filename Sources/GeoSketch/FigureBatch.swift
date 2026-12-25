import AppKit
import CoreImage
import GeoKernel
import PDFKit
import Vision

/// MCP 批量出图的总览图，和识图（要用 Mac 的图像、文字识别）。出图见 FigureDraw.swift
@MainActor
extension FigureBatch {
    static func write(_ d: Data, to path: String) throws { try d.write(to: URL(fileURLWithPath: path), options: .atomic) }
    static func cell(_ title: String, _ f: Figure) -> Sheet.Cell? { f.png(1.6, opaque: true).flatMap(decode).map { .init(title: title, images: [$0]) } }

    static func decode(_ d: Data) -> CGImage? {
        CGImageSourceCreateWithData(d as CFData, nil).flatMap { CGImageSourceCreateImageAtIndex($0, 0, nil) }
    }

    static func encode(_ i: CGImage) -> Data? { NSBitmapImageRep(cgImage: i).representation(using: .png, properties: [:]) }

    static func context(_ w: Int, _ h: Int) -> CGContext {
        let c = CGContext(data: nil, width: max(1, w), height: max(1, h), bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                          bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        c.setFillColor(CGColor.white)
        c.fill(CGRect(x: 0, y: 0, width: w, height: h))
        c.interpolationQuality = .high
        return c
    }

    static func text(_ s: String, at p: CGPoint, size: CGFloat, color: CGColor, centered: Bool = false, in c: CGContext) {
        let line = CTLineCreateWithAttributedString(NSAttributedString(string: s, attributes: [
            .font: NSFont.systemFont(ofSize: size, weight: .medium), .foregroundColor: NSColor(cgColor: color) ?? .black]))
        let w = CTLineGetTypographicBounds(line, nil, nil, nil)
        c.textPosition = CGPoint(x: p.x - (centered ? w / 2 : 0), y: p.y)
        CTLineDraw(line, c)
    }

    /// 总览图：一格一张，左上角是编号和名字；对比时一格里并排几张
    enum Sheet {
        struct Cell { var title: String, images: [CGImage] }

        /// 长边不超过 1560 像素：再大模型那边也会缩小
        @MainActor static func pages(_ cells: [Cell], perPage: Int, box: CGSize = CGSize(width: 620, height: 450)) -> [Data] {
            stride(from: 0, to: cells.count, by: perPage).compactMap { page(Array(cells[$0..<min(cells.count, $0 + perPage)]), first: $0 + 1, single: cells.count == 1, most: box) }
        }

        @MainActor private static func page(_ cells: [Cell], first: Int, single: Bool, most: CGSize) -> Data? {
            let l = SheetLayout(cells.map { $0.images.map { CGSize(width: $0.width, height: $0.height) } }, most: most)
            let c = context(Int(l.size.width), Int(l.size.height)), line = CGColor(srgbRed: 0.8, green: 0.82, blue: 0.86, alpha: 1), ink = CGColor(srgbRed: 0.1, green: 0.3, blue: 0.75, alpha: 1)
            for (i, cell) in cells.enumerated() {
                text(single ? cell.title : "\(first + i)  \(cell.title)", at: CGPoint(x: l.box(i, 0).minX + 4, y: l.box(i, 0).maxY + 7), size: 14, color: ink, in: c)
                for (k, img) in cell.images.enumerated() {
                    let r = l.box(i, k)
                    let s = min(r.width / CGFloat(img.width), r.height / CGFloat(img.height), 2)
                    let w = CGFloat(img.width) * s, h = CGFloat(img.height) * s
                    c.draw(img, in: CGRect(x: r.midX - w / 2, y: r.midY - h / 2, width: w, height: h))
                    c.setStrokeColor(line)
                    c.stroke(r.insetBy(dx: 0.5, dy: 0.5))
                }
            }
            return c.makeImage().flatMap(encode)
        }
    }

    // MARK: - 识图：读图

    /// 一张要照着画的图：裁好的灰度内容和它在画板里的坐标（长边 10 个单位，左下角是原点）
    struct Source {
        var image: CGImage
        /// 图形数据（从 GeoSketch 导出的图里带着）
        var objects: [GeoObject]?
        /// 裁下的这块在整张图里的位置（0…1，左下角是原点）
        var frame = CGRect(x: 0, y: 0, width: 1, height: 1)
        var units: CGSize { let k = 10 / CGFloat(max(image.width, image.height)); return CGSize(width: CGFloat(image.width) * k, height: CGFloat(image.height) * k) }

        /// 整张图（还没裁）
        @MainActor private static var decoded: [String: (CGImage, Data)] = [:]
        @MainActor static func whole(path: String, page: Int?) throws -> (CGImage, Data) {
            let key = "\(path)#\(page ?? 1)"
            if let v = decoded[key] { return v }
            let v = try load(path: path, page: page)
            if decoded.count > 3 { decoded.removeAll() }
            decoded[key] = v
            return v
        }
        @MainActor private static func load(path: String, page: Int?) throws -> (CGImage, Data) {
            let u = URL(fileURLWithPath: path)
            guard let d = try? Data(contentsOf: u) else { throw Failure(message: "读不了 \(u.lastPathComponent)") }
            if u.pathExtension.lowercased() == "pdf" {
                guard let doc = PDFDocument(data: d), let p = doc.page(at: (page ?? 1) - 1) else { throw Failure(message: "\(u.lastPathComponent) 没有第 \(page ?? 1) 页") }
                let b = p.bounds(for: .cropBox), k = min(4, 2600 / max(b.width, b.height, 1))
                let c = FigureBatch.context(Int(b.width * k), Int(b.height * k))
                c.scaleBy(x: k, y: k)
                p.draw(with: .cropBox, to: c)
                return (c.makeImage()!, d)
            } else {
                // 手机照片按拍的方向放正，长边最多 2600
                guard let src = CGImageSourceCreateWithData(d as CFData, nil),
                      let i = CGImageSourceCreateThumbnailAtIndex(src, 0, [kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceCreateThumbnailWithTransform: true, kCGImageSourceThumbnailMaxPixelSize: 2600] as CFDictionary)
                else { throw Failure(message: "\(u.lastPathComponent) 不是图片") }
                let c = FigureBatch.context(i.width, i.height)      // 透明的铺白
                c.draw(i, in: CGRect(x: 0, y: 0, width: i.width, height: i.height))
                return (FigureBatch.whitened(c.makeImage()!), d)
            }
        }

        /// box：[x0, y0, x1, y1]，占整张图的百分比，左上角是 (0, 0)
        @MainActor init(path: String, page: Int?, box: [Double]?) throws {
            let (all, d) = try Self.whole(path: path, page: page)
            try self.init(all, data: d, box: box)
        }

        @MainActor init(_ all: CGImage, data d: Data?, box: [Double]?) throws {
            var img = all
            if box == nil { objects = d.flatMap { Clipboard.Fragment(png: $0)?.objects } }
            if let box {
                guard box.count == 4, box[2] > box[0], box[3] > box[1] else { throw Failure(message: "box 写成 [左, 上, 右, 下]，都是百分比") }
                let w = Double(img.width) / 100, h = Double(img.height) / 100
                guard let c = img.cropping(to: CGRect(x: box[0] * w, y: box[1] * h, width: (box[2] - box[0]) * w, height: (box[3] - box[1]) * h).integral) else { throw Failure(message: "box 超出了图片") }
                img = c
            }
            image = img
            if let b = box { frame = CGRect(x: b[0] / 100, y: 1 - b[3] / 100, width: (b[2] - b[0]) / 100, height: (b[3] - b[1]) / 100) }
            // 四周的空白裁掉
            let ink = Ink(img, long: 900)
            if let b = ink.bounds() {
                let k = CGFloat(img.width) / CGFloat(ink.w), pad = CGFloat(max(ink.w, ink.h)) * 0.02
                let r = CGRect(x: (CGFloat(b.x0) - pad) * k, y: (CGFloat(b.y0) - pad) * k, width: (CGFloat(b.x1 - b.x0) + 2 * pad) * k, height: (CGFloat(b.y1 - b.y0) + 2 * pad) * k)
                    .intersection(CGRect(x: 0, y: 0, width: img.width, height: img.height)).integral
                image = img.cropping(to: r) ?? img
                let W = CGFloat(img.width), H = CGFloat(img.height), f = frame
                frame = CGRect(x: f.minX + r.minX / W * f.width, y: f.minY + (H - r.maxY) / H * f.height, width: r.width / W * f.width, height: r.height / H * f.height)
            }
        }
    }

    /// 拍的照片：除以附近的亮度，去掉阴影，纸变白
    static func whitened(_ img: CGImage) -> CGImage {
        let ink = context(64, 64)
        ink.draw(img, in: CGRect(x: 0, y: 0, width: 64, height: 64))
        guard let p = ink.data?.assumingMemoryBound(to: UInt8.self) else { return img }
        let light = (0..<4096).map { Int(p[$0 * 4]) + Int(p[$0 * 4 + 1]) + Int(p[$0 * 4 + 2]) }.sorted()
        // 中间亮度已经是白的（扫描、截图）不动；很暗的是黑底的图，也不动
        guard light[2048] < 730, light[2048] > 240 else { return img }
        let i = CIImage(cgImage: img), r = Double(max(img.width, img.height)) / 40
        let paper = i.clampedToExtent().applyingFilter("CIMorphologyMaximum", parameters: ["inputRadius": r / 4]).applyingFilter("CIGaussianBlur", parameters: ["inputRadius": r]).cropped(to: i.extent)
        let out = paper.applyingFilter("CIDivideBlendMode", parameters: ["inputBackgroundImage": i])
        return CIContext(options: [.workingColorSpace: NSNull()]).createCGImage(out, from: i.extent) ?? img
    }

    /// 一页里有几张图：笔画连成一大片的是图，零散的小块是字。返回各图占整页的百分比，从上到下、从左到右
    static func regions(_ img: CGImage) -> [[Double]] {
        let ink = Ink(img, long: 1000), w = ink.w, h = ink.h
        var seen = [Bool](repeating: false, count: w * h), big: [CGRect] = [], small: [CGRect] = []
        for start in 0..<(w * h) where ink.on[start] && !seen[start] {
            var stack = [start], x0 = w, x1 = 0, y0 = h, y1 = 0
            seen[start] = true
            while let i = stack.popLast() {
                let x = i % w, y = i / w
                (x0, x1, y0, y1) = (min(x0, x), max(x1, x), min(y0, y), max(y1, y))
                // 隔一两个像素也算连着（虚线、断开的笔画）
                for dy in -2...2 { for dx in -2...2 {
                    let u = x + dx, v = y + dy
                    guard u >= 0, v >= 0, u < w, v < h, ink.on[v * w + u], !seen[v * w + u] else { continue }
                    seen[v * w + u] = true
                    stack.append(v * w + u)
                } }
            }
            let r = CGRect(x: x0, y: y0, width: x1 - x0 + 1, height: y1 - y0 + 1)
            if max(r.width, r.height) > 80, min(r.width, r.height) > 35, r.width < 0.98 * CGFloat(w) { big.append(r) } else if max(r.width, r.height) > 3 { small.append(r) }
        }
        // 靠得很近的大块是同一张图；旁边的字母算进去
        var merged = true
        while merged {
            merged = false
            outer: for i in big.indices { for j in big.indices where j > i && big[i].insetBy(dx: -14, dy: -14).intersects(big[j]) {
                big[i] = big[i].union(big[j]); big.remove(at: j); merged = true; break outer
            } }
        }
        let figures = big.map { b in
            var r = b
            for s in small where b.insetBy(dx: -30, dy: -30).contains(CGPoint(x: s.midX, y: s.midY)) { r = r.union(s) }
            return r.insetBy(dx: -4, dy: -4).intersection(CGRect(x: 0, y: 0, width: w, height: h))
        }
        func percent(_ v: CGFloat, _ all: Int, up: Bool) -> Double { let p = Double(v) / Double(all) * 1000; return (up ? p.rounded(.up) : p.rounded(.down)) / 10 }
        return figures.sorted { abs($0.midY - $1.midY) > 60 ? $0.midY < $1.midY : $0.minX < $1.minX }
            .map { [percent($0.minX, w, up: false), percent($0.minY, h, up: false), percent($0.maxX, w, up: true), percent($0.maxY, h, up: true)] }
    }

    /// 二值化的笔迹。照片有阴影：和附近的平均亮度比
    struct Ink {
        let w: Int, h: Int
        var on: [Bool]

        init(w: Int, h: Int, on: [Bool]) { self.w = w; self.h = h; self.on = on }

        init(_ img: CGImage, long: Int) {
            let k = min(1, Double(long) / Double(max(img.width, img.height)))
            self.init(img, width: max(1, Int((Double(img.width) * k).rounded())), height: max(1, Int((Double(img.height) * k).rounded())))
        }

        init(_ img: CGImage, width: Int, height: Int) {
            (w, h) = (width, height)
            var g = [UInt8](repeating: 255, count: width * height)
            g.withUnsafeMutableBytes { p in
                let c = CGContext(data: p.baseAddress, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width, space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue)!
                c.interpolationQuality = .high
                c.draw(img, in: CGRect(x: 0, y: 0, width: width, height: height))
            }
            var sum = [Int](repeating: 0, count: (width + 1) * (height + 1))
            for y in 0..<height {
                var row = 0
                for x in 0..<width { row += Int(g[y * width + x]); sum[(y + 1) * (width + 1) + x + 1] = sum[y * (width + 1) + x + 1] + row }
            }
            on = [Bool](repeating: false, count: width * height)
            let r = max(8, max(width, height) / 24)
            for y in 0..<height {
                let y0 = max(0, y - r), y1 = min(height, y + r + 1)
                for x in 0..<width {
                    let x0 = max(0, x - r), x1 = min(width, x + r + 1)
                    let s = sum[y1 * (width + 1) + x1] - sum[y0 * (width + 1) + x1] - sum[y1 * (width + 1) + x0] + sum[y0 * (width + 1) + x0]
                    let mean = s / ((x1 - x0) * (y1 - y0))
                    on[y * width + x] = Int(g[y * width + x]) < mean - 22
                }
            }
        }

        func bounds() -> (x0: Int, y0: Int, x1: Int, y1: Int)? {
            // 一行、一列里只有一两个点的是脏点
            var cols = [Int](repeating: 0, count: w), rows = [Int](repeating: 0, count: h)
            for y in 0..<h { for x in 0..<w where on[y * w + x] { cols[x] += 1; rows[y] += 1 } }
            guard let x0 = cols.firstIndex(where: { $0 > 1 }), let x1 = cols.lastIndex(where: { $0 > 1 }), let y0 = rows.firstIndex(where: { $0 > 1 }), let y1 = rows.lastIndex(where: { $0 > 1 }) else { return nil }
            return (x0, y0, x1 + 1, y1 + 1)
        }

        /// 到最近的笔迹的距离（像素，近似的倒角距离）
        func distances() -> [Float] {
            var d = on.map { $0 ? Float(0) : Float(1e6) }
            let q = Float(2).squareRoot()
            for y in 0..<h { for x in 0..<w {
                let i = y * w + x
                if x > 0 { d[i] = min(d[i], d[i - 1] + 1) }
                if y > 0 { d[i] = min(d[i], d[i - w] + 1); if x > 0 { d[i] = min(d[i], d[i - w - 1] + q) }; if x + 1 < w { d[i] = min(d[i], d[i - w + 1] + q) } }
            } }
            for y in (0..<h).reversed() { for x in (0..<w).reversed() {
                let i = y * w + x
                if x + 1 < w { d[i] = min(d[i], d[i + 1] + 1) }
                if y + 1 < h { d[i] = min(d[i], d[i + w] + 1); if x > 0 { d[i] = min(d[i], d[i + w - 1] + q) }; if x + 1 < w { d[i] = min(d[i], d[i + w + 1] + q) } }
            } }
            return d
        }
    }

    /// 图里的字和位置（系统自带的文字识别，在本机上算）
    nonisolated static func words(_ img: CGImage, units: CGSize) -> [(text: String, at: CGPoint)] {
        let r = VNRecognizeTextRequest()
        r.recognitionLevel = .accurate
        r.usesLanguageCorrection = false
        r.recognitionLanguages = ["zh-Hans", "en-US"]
        r.minimumTextHeight = 0.015
        try? VNImageRequestHandler(cgImage: img).perform([r])
        return (r.results ?? []).compactMap { o in
            guard let t = o.topCandidates(1).first, t.confidence > 0.25 else { return nil }
            return (t.string, CGPoint(x: o.boundingBox.midX * units.width, y: o.boundingBox.midY * units.height))
        }
    }

    /// 铺上坐标格的图：照着读坐标
    static func ruled(_ s: Source, long: CGFloat) -> CGImage? {
        let u = s.units, k = min(long / 10, 2 * CGFloat(max(s.image.width, s.image.height)) / 10), m: CGFloat = 26
        let c = context(Int(u.width * k + m + 14), Int(u.height * k + m + 10))
        c.draw(s.image, in: CGRect(x: m, y: m, width: u.width * k, height: u.height * k))
        for (n, vertical) in [(Int(u.width + 0.001), true), (Int(u.height + 0.001), false)] {
            for i in 0...(2 * n) {
                let v = CGFloat(i) / 2
                guard v <= (vertical ? u.width : u.height) + 0.001 else { break }
                let whole = i % 2 == 0
                c.setStrokeColor(CGColor(srgbRed: 0.1, green: 0.5, blue: 1, alpha: whole ? 0.38 : 0.14))
                c.setLineWidth(1)
                let p = m + v * k
                c.move(to: vertical ? CGPoint(x: p, y: m) : CGPoint(x: m, y: p))
                c.addLine(to: vertical ? CGPoint(x: p, y: m + u.height * k) : CGPoint(x: m + u.width * k, y: p))
                c.strokePath()
                if whole { text("\(i / 2)", at: vertical ? CGPoint(x: p, y: 8) : CGPoint(x: 11, y: p - 5), size: 13, color: CGColor(srgbRed: 0, green: 0.35, blue: 0.85, alpha: 1), centered: true, in: c) }
            }
        }
        return c.makeImage()
    }

    /// items：[{path, page, box}]
    static func read(_ req: [String: Any]) -> [String: Any] {
        let items = req["items"] as? [[String: Any]] ?? []
        struct Ready: @unchecked Sendable { var source: Source?, error: String?, words: [(text: String, at: CGPoint)] = [] }
        // 一页里有几张图的，拆开
        var ready: [Ready] = [], owner: [Int] = [], boxes: [[Double]?] = [], pages: [CGImage?] = []
        for (n, i) in items.enumerated() {
            pages.append(nil)
            func add(_ make: () throws -> Source, _ box: [Double]?) {
                owner.append(n); boxes.append(box)
                do { ready.append(Ready(source: try make())) } catch let e as Failure { ready.append(Ready(error: e.message)) } catch { ready.append(Ready(error: "\(error)")) }
            }
            do {
                if i["box"] != nil { add({ try source(i) }, nil); continue }
                let (all, d) = try Source.whole(path: i["path"] as? String ?? "", page: HelperTool.number(i["page"]).map { Int($0) })
                let s = try Source(all, data: d, box: nil), r = s.objects == nil ? regions(all) : []
                if r.count < 2 || r.count > 12 { add({ s }, nil); continue }
                pages[n] = all
                for b in r { add({ try Source(all, data: nil, box: b) }, b) }
            } catch let e as Failure { add({ throw e }, nil) } catch { add({ throw error }, nil) }
        }
        // 文字识别占大头：几张同时做
        let todo = ready, lock = NSLock()
        nonisolated(unsafe) var found = todo.map(\.words)
        DispatchQueue.concurrentPerform(iterations: todo.count) { i in
            guard let s = todo[i].source, s.objects == nil else { return }
            let w = words(s.image, units: s.units)
            lock.lock(); found[i] = w; lock.unlock()
        }
        for i in ready.indices { ready[i].words = found[i] }
        // 整页的题目文字；整页认出、单张漏掉的字母补上
        let onPage = pages.map { p in p.map { words($0, units: CGSize(width: 1, height: 1)) } ?? [] }
        let texts = onPage.map { $0.filter { $0.text.count > 6 }.sorted { $0.at.y > $1.at.y }.map(\.text) }
        for i in ready.indices {
            guard let s = ready[i].source else { continue }
            for w in onPage[owner[i]] where w.text.count <= 4 && s.frame.contains(w.at) {
                let q = CGPoint(x: (w.at.x - s.frame.minX) / s.frame.width * s.units.width, y: (w.at.y - s.frame.minY) / s.frame.height * s.units.height)
                if !ready[i].words.contains(where: { hypot($0.at.x - q.x, $0.at.y - q.y) < 0.7 }) { ready[i].words.append((w.text, q)) }
            }
        }
        var cells: [Sheet.Cell] = []
        let out = ready.indices.map { k -> [String: Any] in
            let r = ready[k], item = items[owner[k]]
            guard let s = r.source else { return ["error": r.error ?? "", "item": owner[k]] }
            var d: [String: Any] = ["item": owner[k], "units": [Double(s.units.width), Double(s.units.height)],
                                    "words": r.words.map { ["text": $0.text, "x": Double($0.at.x), "y": Double($0.at.y)] }]
            if let b = boxes[k] { d["box"] = b; d["text"] = texts[owner[k]] }
            if let o = s.objects { d["script"] = ConstructionScript.export(o) }
            else if let i = ruled(s, long: ready.count == 1 ? 1000 : 760) {
                cells.append(.init(title: (item["name"] as? String ?? "") + (boxes[k].map { "  box=[" + $0.map { String(format: "%g", $0) }.joined(separator: ", ") + "]" } ?? ""), images: [i]))
            }
            return d
        }
        return ["items": out, "sheets": Sheet.pages(cells, perPage: 4, box: CGSize(width: 1040, height: 1040)).map { $0.base64EncodedString() }]
    }

    static func source(_ i: [String: Any]) throws -> Source {
        try Source(path: i["path"] as? String ?? "", page: HelperTool.number(i["page"]).map { Int($0) }, box: (i["box"] as? [NSNumber])?.map(\.doubleValue))
    }

    // MARK: - 识图：对照

    /// items：[{path, page, box, sketch}]。画出来的和原图叠在一起比
    static func compare(_ req: [String: Any], _ p: HelperTool.Preferences) -> [String: Any] {
        var cells: [Sheet.Cell] = []
        let items = req["items"] as? [[String: Any]] ?? []
        let out = items.map { item -> [String: Any] in
            do {
                let s = try source(item), c = try match(s, try sketch(item["sketch"]), p)
                cells.append(.init(title: item["name"] as? String ?? "", images: [s.image, c.ours, c.overlay]))
                return ["missing": c.missing, "extra": c.extra, "where": c.places, "aligned": c.aligned, "letters": c.letters]
            } catch let e as Failure { return ["error": e.message] } catch { return ["error": "\(error)"] }
        }
        return ["items": out, "sheets": Sheet.pages(cells, perPage: 4).map { $0.base64EncodedString() }]
    }

    struct Match { var ours: CGImage, overlay: CGImage, missing: Double, extra: Double, places: [String], aligned: Bool, letters: [String] }

    /// 只留线条：去掉字母、数字那样的小块（虚线的短横留着）
    static func strokes(_ ink: Ink, unit: Double) -> Ink {
        var out = ink, seen = [Bool](repeating: false, count: ink.w * ink.h), stack: [Int] = [], part: [Int] = []
        for start in ink.on.indices where ink.on[start] && !seen[start] {
            stack = [start]; part = []; seen[start] = true
            var x0 = ink.w, x1 = 0, y0 = ink.h, y1 = 0
            while let i = stack.popLast() {
                part.append(i)
                let x = i % ink.w, y = i / ink.w
                (x0, x1, y0, y1) = (min(x0, x), max(x1, x), min(y0, y), max(y1, y))
                for (dx, dy) in [(1, 0), (-1, 0), (0, 1), (0, -1), (1, 1), (1, -1), (-1, 1), (-1, -1)] {
                    let u = x + dx, v = y + dy
                    guard u >= 0, v >= 0, u < ink.w, v < ink.h, ink.on[v * ink.w + u], !seen[v * ink.w + u] else { continue }
                    seen[v * ink.w + u] = true
                    stack.append(v * ink.w + u)
                }
            }
            let a = Double(x1 - x0 + 1) / unit, b = Double(y1 - y0 + 1) / unit, area = Double(part.count) / (unit * unit)
            // 短横：细长；斜着的看面积
            let dash = max(a, b) > 0.1 && area < 0.35 * a * b || max(a, b) > 3 * min(a, b)
            if max(a, b) < 0.05 || max(a, b) < 0.8 && !(dash && min(a, b) < 0.16) { for i in part { out.on[i] = false } }
        }
        return out
    }

    static func match(_ s: Source, _ sketch: Sketch, _ p: HelperTool.Preferences) throws -> Match {
        // 画面按一半大小算，像素翻倍：字母的大小和原图差不多
        let u = s.units, k = 80.0, W = Int(u.width * k), H = Int(u.height * k), size = CGSize(width: Double(W) / 2, height: Double(H) / 2)
        let whole = Ink(s.image, width: W, height: H), theirs = strokes(whole, unit: k)
        guard let tb = theirs.bounds() else { throw Failure(message: "原图里没有看出线条") }
        let figure = Figure(sketch, size: size, style: "plain", settings: p.settings)
        /// bare：不画字，只比线条用
        func render(_ v: ViewState?, bare: Bool) -> CGImage {
            let c = context(W, H)
            c.scaleBy(x: 2, y: 2)
            switch figure {
            case .space(let e):
                var t = e.document.sketch
                if bare, var b = t.space { for i in b.scenes[0].objects.indices { b.scenes[0].objects[i].label.visible = false }; t.space = b }
                let e = SpaceEditorModel(document: SketchDocument(sketch: t))
                e.viewSize = size
                e.zoomToFit()
                e.drawCanvas(in: c)
            case .flat(let e):
                var t = e.sketch
                if let v { t.view = ViewState(center: v.center, scale: v.scale / 2) }
                if bare {
                    for i in t.objects.indices {
                        t.objects[i].label.visible = false
                        if t.objects[i].kind == .point { t.objects[i].style.pointSize = 0.5 }
                        if case .axes(var a) = t.objects[i].definition { a.showNumbers = false; a.showOrigin = false; a.xLabel = ""; a.yLabel = ""; a.showGrid = false; t.objects[i].definition = .axes(a) }
                    }
                }
                let e = EditorModel(document: SketchDocument(sketch: t))
                e.settings = p.settings
                e.viewSize = size
                SketchRenderer(sketch: e.sketch, geometry: e.geometry, viewport: e.viewport).draw(in: c)
            }
            return c.makeImage()!
        }
        func trace(_ v: ViewState?) -> Ink { Ink(render(v, bare: true), width: W, height: H) }
        // 先按读图时的坐标（左下角为原点，长边 10）画；差得远就按大小、位置对齐
        let dt = theirs.distances()
        var view = ViewState(center: Vec2(u.width / 2, u.height / 2), scale: k), ink = trace(view), aligned = false
        func far(_ i: Ink) -> Bool {
            guard let b = i.bounds() else { return true }
            return Double(max(abs(b.x0 - tb.x0), abs(b.x1 - tb.x1), abs(b.y0 - tb.y0), abs(b.y1 - tb.y1))) > 0.12 * Double(max(W, H))
        }
        var moved: ((CGImage) -> CGImage)?
        if sketch.space != nil || far(ink) {
            aligned = true
            if case .flat(let e) = figure { view = ViewState(center: e.sketch.view.center, scale: e.sketch.view.scale * 2); ink = trace(view) }
            guard let b = ink.bounds() else { throw Failure(message: "图是空的，没有可画的内容") }
            // 从笔迹的外框对齐开始，再微调大小和位置，让线条尽量落在原图的线上
            let pts = ink.on.indices.filter { ink.on[$0] }, some = stride(from: 0, to: pts.count, by: max(1, pts.count / 3000)).map { (Double(pts[$0] % W), Double(pts[$0] / W)) }
            func cost(_ f: Double, _ ox: Double, _ oy: Double) -> Double {
                some.reduce(0.0) { sum, q in
                    let x = Int(q.0 * f + ox), y = Int(q.1 * f + oy)
                    return sum + (x >= 0 && y >= 0 && x < W && y < H ? min(40, Double(dt[y * W + x])) : 40)
                }
            }
            var f = max(Double(tb.x1 - tb.x0) / Double(max(1, b.x1 - b.x0)), Double(tb.y1 - tb.y0) / Double(max(1, b.y1 - b.y0)))
            f = min(f, 1.15 * min(Double(tb.x1 - tb.x0) / Double(max(1, b.x1 - b.x0)), Double(tb.y1 - tb.y0) / Double(max(1, b.y1 - b.y0))))
            let mx = Double(b.x0 + b.x1) / 2, my = Double(b.y0 + b.y1) / 2
            var ox = Double(tb.x0 + tb.x1) / 2 - mx * f, oy = Double(tb.y0 + tb.y1) / 2 - my * f, now = cost(f, ox, oy)
            for step in [32.0, 16, 8, 4, 2, 1] {
                for _ in 0..<8 {
                    var best = (now, f, ox, oy)
                    let g = step / Double(max(W, H))
                    for (df, dx, dy) in [(0.0, step, 0.0), (0, -step, 0), (0, 0, step), (0, 0, -step), (g, 0, 0), (-g, 0, 0)] {
                        let nf = f * (1 + df), nx = ox + dx + mx * (f - nf), ny = oy + dy + my * (f - nf), c = cost(nf, nx, ny)
                        if c < best.0 - 1e-9 { best = (c, nf, nx, ny) }
                    }
                    if best.0 == now { break }
                    (now, f, ox, oy) = best
                }
            }
            if sketch.space == nil {
                // 换成新的视图重新画，线宽不变
                let c = view.center, z = view.scale
                view.scale = z * f
                view.center = Vec2(c.x + (Double(W) / 2 - (Double(W) / 2 * f + ox)) / (z * f), c.y - (Double(H) / 2 - (Double(H) / 2 * f + oy)) / (z * f))
                ink = trace(view)
            } else {
                let move = { (i: CGImage) -> CGImage in
                    let c = context(W, H)
                    c.draw(i, in: CGRect(x: ox, y: Double(H) - oy - Double(H) * f, width: Double(W) * f, height: Double(H) * f))
                    return c.makeImage()!
                }
                moved = move
                ink = Ink(move(render(nil, bare: true)), width: W, height: H)
            }
        }
        let ours = moved.map { $0(render(view, bare: false)) } ?? render(view, bare: false)
        // 相差 0.18 个单位以内算对上（照片会歪一点）
        // 多画的和原图全部笔迹比（很短的虚线会被当成字母去掉）
        let near = Float(0.18 * k), dm = ink.distances(), da = whole.distances()
        var nt = 0, nm = 0, lost = 0, more = 0, cells: [Int: (Int, Int)] = [:]
        var px = [UInt8](repeating: 255, count: W * H * 4)
        for y in 0..<H { for x in 0..<W {
            let i = y * W + x, a = theirs.on[i], b = ink.on[i]
            guard a || b else { continue }
            let key = (y / Int(k)) * 1000 + x / Int(k)
            if a { nt += 1; if dm[i] > near { lost += 1; cells[key, default: (0, 0)].0 += 1 } }
            if b { nm += 1; if da[i] > near { more += 1; cells[key, default: (0, 0)].1 += 1 } }
            // 对上的灰，差的才上色
            let c: (UInt8, UInt8, UInt8) = a && dm[i] > near ? (225, 50, 40) : b && da[i] > near ? (30, 110, 235) : a ? (150, 155, 165) : (70, 75, 85)
            (px[i * 4], px[i * 4 + 1], px[i * 4 + 2]) = c
        } }
        let over = px.withUnsafeMutableBytes { p in
            CGContext(data: p.baseAddress, width: W, height: H, bitsPerComponent: 8, bytesPerRow: W * 4, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)?.makeImage()
        }
        /// 差得最多的几处，用坐标说
        func places(_ f: ((Int, Int)) -> Int, _ what: String) -> [String] {
            cells.filter { f($0.value) > 25 }.sorted { f($0.value) > f($1.value) }.prefix(4).map { key, _ in
                "(\(Double(key % 1000) + 0.5), \(String(format: "%.1f", max(0, u.height - Double(key / 1000) - 0.5)))) 附近\(what)"
            }
        }
        // 原图里认出的单个字母，图里没有的
        let t = figure.sketch
        let mine = (t.objects.filter { !$0.hidden && $0.label.visible }.map { $0.name + " " + $0.labelLatex } + (t.space?.scenes[0].objects ?? []).filter { !$0.hidden && $0.label.visible }.map { $0.name + " " + ($0.label.text ?? "") }
            + (t.objects.contains { $0.kind == .axes } ? ["x y O"] : [])).joined(separator: " ")
        let letters = Set(words(s.image, units: u).map(\.text).filter { $0.count == 1 && $0.first!.isASCII && $0.first!.isLetter && $0.first!.isUppercase }).filter { !mine.contains($0) }.sorted()
        return Match(ours: ours, overlay: over ?? ours, missing: Double(lost) / Double(max(1, nt)), extra: Double(more) / Double(max(1, nm)),
                     places: places({ $0.0 }, "原图有、你没画") + places({ $0.1 }, "你画了、原图没有"), aligned: aligned, letters: letters)
    }
}
