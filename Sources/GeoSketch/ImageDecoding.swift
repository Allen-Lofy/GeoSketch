import AppKit
import UniformTypeIdentifiers
import GeoKernel

extension Clipboard {
    /// 转成 PNG 或原样的 JPEG，长边不超过 2400 像素；size 为点数
    static func normalized(_ data: Data) -> (Data, CGSize)? {
        guard let src = CGImageSourceCreateWithData(data as CFData, nil), CGImageSourceGetCount(src) > 0,
              let img = CGImageSourceCreateImageAtIndex(src, 0, nil), img.width > 0, img.height > 0 else { return nil }
        let props = CGImageSourceCopyPropertiesAtIndex(src, 0, nil) as? [CFString: Any]
        let dpi = (props?[kCGImagePropertyDPIWidth] as? Double).flatMap { $0 > 20 ? $0 : nil } ?? 72
        let size = CGSize(width: Double(img.width) * 72 / dpi, height: Double(img.height) * 72 / dpi)
        let type = CGImageSourceGetType(src) as String?
        let k = min(1, 2400 / Double(max(img.width, img.height)))
        if k == 1, type == UTType.png.identifier || type == UTType.jpeg.identifier { return (data, size) }
        let w = max(1, Int(Double(img.width) * k)), h = max(1, Int(Double(img.height) * k))
        guard let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        ctx.interpolationQuality = .high
        ctx.draw(img, in: CGRect(x: 0, y: 0, width: w, height: h))
        guard let out = ctx.makeImage(), let png = NSBitmapImageRep(cgImage: out).representation(using: .png, properties: [:]) else { return nil }
        return (png, size)
    }
}

/// 解码后的图片（按内容缓存）
@MainActor
enum ImageCache {
    private static let cache = NSCache<NSData, CGImage>()

    static func image(_ d: Data) -> CGImage? {
        let key = d as NSData
        if let i = cache.object(forKey: key) { return i }
        guard let src = CGImageSourceCreateWithData(d as CFData, nil), let i = CGImageSourceCreateImageAtIndex(src, 0, nil) else { return nil }
        cache.setObject(i, forKey: key)
        return i
    }
}
