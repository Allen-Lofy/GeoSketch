import Foundation
import ImageIO
import Testing
import GeoKernel
@testable import GeoSketch

@Suite struct GIFTests {
    /// 用系统的解码器读回来，和原来的画面比
    static func decode(_ data: Data) -> (frames: [[UInt8]], delays: [Double], size: (Int, Int)) {
        guard let s = CGImageSourceCreateWithData(data as CFData, nil) else { return ([], [], (0, 0)) }
        var frames: [[UInt8]] = [], delays: [Double] = [], size = (0, 0)
        for i in 0..<CGImageSourceGetCount(s) {
            guard let img = CGImageSourceCreateImageAtIndex(s, i, nil) else { continue }
            size = (img.width, img.height)
            var b = [UInt8](repeating: 0, count: img.width * img.height * 4)
            let c = CGContext(data: &b, width: img.width, height: img.height, bitsPerComponent: 8, bytesPerRow: img.width * 4,
                              space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
            c.draw(img, in: CGRect(x: 0, y: 0, width: img.width, height: img.height))
            frames.append(b)
            let p = (CGImageSourceCopyPropertiesAtIndex(s, i, nil) as? [CFString: Any])?[kCGImagePropertyGIFDictionary] as? [CFString: Any]
            delays.append(p?[kCGImagePropertyGIFUnclampedDelayTime] as? Double ?? 0)
        }
        return (frames, delays, size)
    }

    @Test func framesSurvive() {
        let w = 97, h = 61
        func frame(_ k: Int) -> [UInt8] {
            var p = [UInt8](repeating: 255, count: w * h * 4)
            for y in 0..<h { for x in 0..<w where (x - 20 - k * 6) * (x - 20 - k * 6) + (y - 30) * (y - 30) < 150 {
                let i = (y * w + x) * 4
                p[i] = UInt8((x * 7) & 0xE0); p[i + 1] = UInt8((y * 5) & 0xE0); p[i + 2] = 40
            } }
            return p
        }
        var g = GIFEncoder(width: w, height: h, delay: 5)
        for k in [0, 1, 1, 2, 3, 4] { g.add(frame(k)) }       // 有一帧没变
        let r = Self.decode(Data(g.finish()))
        #expect(r.frames.count == 5 && r.size == (w, h))
        #expect(r.delays == [0.05, 0.1, 0.05, 0.05, 0.05])
        for (k, f) in r.frames.enumerated() {
            let worst = zip(f, frame(k)).map { abs(Int($0) - Int($1)) }.max()!
            #expect(worst <= 24, "第 \(k) 帧差 \(worst)")
        }
    }

    /// 颜色很多、字典写满时也要对
    @Test func noise() {
        let w = 160, h = 120
        var p = [UInt8](repeating: 255, count: w * h * 4), x: UInt32 = 7
        for i in p.indices where i % 4 != 3 { x = x &* 1664525 &+ 1013904223; p[i] = (x >> 24) & 1 == 0 ? 30 : 200 }
        var g = GIFEncoder(width: w, height: h, delay: 10)
        g.add(p)
        #expect(Self.decode(Data(g.finish())).frames == [p])
    }
}
