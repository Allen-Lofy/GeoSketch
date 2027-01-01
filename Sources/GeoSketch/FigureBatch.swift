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

    /// 图里的字和位置（系统自带的文字识别，在本机上算）
    nonisolated static func words(_ img: CGImage, units: CGSize) -> [(text: String, at: CGPoint)] {
        recognizedBoxes(img).map { ($0.text, CGPoint(x: $0.box.midX * units.width, y: $0.box.midY * units.height)) }
    }

    nonisolated static func recognizedBoxes(_ img: CGImage) -> [(text: String, box: CGRect)] {
        let r = VNRecognizeTextRequest()
        r.recognitionLevel = .accurate
        r.usesLanguageCorrection = false
        r.recognitionLanguages = ["zh-Hans", "en-US"]
        r.minimumTextHeight = 0.015
        try? VNImageRequestHandler(cgImage: img).perform([r])
        return (r.results ?? []).compactMap { o in
            guard let t = o.topCandidates(1).first, t.confidence > 0.25 else { return nil }
            return (t.string, o.boundingBox)
        }
    }

    // MARK: - 识图：打开图片、灰度、认字（算法在 FigureReading.swift）

    static func open(path: String, page: Int?) throws -> (CGImage, Data?) {
        let u = URL(fileURLWithPath: path)
        guard let d = try? Data(contentsOf: u) else { throw Failure(message: "读不了 \(u.lastPathComponent)") }
        if u.pathExtension.lowercased() == "pdf" {
            guard let doc = PDFDocument(data: d), let p = doc.page(at: (page ?? 1) - 1) else { throw Failure(message: "\(u.lastPathComponent) 没有第 \(page ?? 1) 页") }
            let b = p.bounds(for: .cropBox), k = min(4, 2600 / max(b.width, b.height, 1))
            let c = context(Int(b.width * k), Int(b.height * k))
            c.scaleBy(x: k, y: k)
            p.draw(with: .cropBox, to: c)
            return (c.makeImage()!, nil)
        } else {
            // 手机照片按拍的方向放正，长边最多 2600
            guard let src = CGImageSourceCreateWithData(d as CFData, nil),
                  let i = CGImageSourceCreateThumbnailAtIndex(src, 0, [kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceCreateThumbnailWithTransform: true, kCGImageSourceThumbnailMaxPixelSize: 2600] as CFDictionary)
            else { throw Failure(message: "\(u.lastPathComponent) 不是图片") }
            let c = context(i.width, i.height)      // 透明的铺白
            c.draw(i, in: CGRect(x: 0, y: 0, width: i.width, height: i.height))
            return (whitened(c.makeImage()!), d)
        }
    }

    /// 缩放到 width × height 的灰度，从上到下
    static func gray(_ img: CGImage, _ width: Int, _ height: Int) -> [UInt8] {
        var g = [UInt8](repeating: 255, count: width * height)
        g.withUnsafeMutableBytes { p in
            let c = CGContext(data: p.baseAddress, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width, space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue)!
            c.interpolationQuality = .high
            c.draw(img, in: CGRect(x: 0, y: 0, width: width, height: height))
        }
        return g
    }

    /// 从上到下的 RGBA → 图片
    static func picture(_ px: [UInt8], _ w: Int, _ h: Int) -> CGImage? {
        var px = px
        return px.withUnsafeMutableBytes { p in
            CGContext(data: p.baseAddress, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)?.makeImage()
        }
    }

    static func words(in list: [(image: CGImage, units: CGSize)]) -> [[Word]] {
        let lock = NSLock()
        nonisolated(unsafe) var found = [[Word]](repeating: [], count: list.count)
        nonisolated(unsafe) let list = list
        DispatchQueue.concurrentPerform(iterations: list.count) { i in
            let w = words(list[i].image, units: list[i].units)
            lock.lock(); found[i] = w; lock.unlock()
        }
        return found
    }
}
