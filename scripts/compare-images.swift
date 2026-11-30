// 比对画布渲染（PNG）和 TikZ 编译结果（PDF）：
//   swift scripts/compare-images.swift app.png figure.pdf out.png
// 输出：左 = 画布，中 = TikZ，右 = 叠加（红 = 只有画布有，蓝 = 只有 TikZ 有，深色 = 两者重合）
// 标准输出打印不重合的墨迹比例。
import AppKit
import CoreGraphics

let args = CommandLine.arguments
guard args.count == 4 else { print("用法：compare-images app.png figure.pdf out.png"); exit(1) }

guard let appImg = NSImage(contentsOfFile: args[1])?.cgImage(forProposedRect: nil, context: nil, hints: nil) else {
    print("读不了 \(args[1])"); exit(1)
}
guard let pdf = CGPDFDocument(URL(fileURLWithPath: args[2]) as CFURL), let page = pdf.page(at: 1) else {
    print("读不了 \(args[2])"); exit(1)
}
let W = appImg.width, H = appImg.height
let box = page.getBoxRect(.mediaBox)
let cs = CGColorSpace(name: CGColorSpace.sRGB)!

func bitmap(_ w: Int, _ h: Int) -> CGContext {
    CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4, space: cs,
              bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
}

// TikZ PDF 按同样的像素尺寸栅格化
let tctx = bitmap(W, H)
tctx.setFillColor(.white); tctx.fill(CGRect(x: 0, y: 0, width: W, height: H))
tctx.scaleBy(x: CGFloat(W) / box.width, y: CGFloat(H) / box.height)
tctx.translateBy(x: -box.minX, y: -box.minY)
tctx.drawPDFPage(page)
let tikzImg = tctx.makeImage()!
let sizeNote = String(format: "PDF %.1fx%.1f bp，画布 %.1fx%.1f bp", box.width, box.height, Double(W) / 3, Double(H) / 3)

func pixels(_ img: CGImage) -> [UInt8] {
    let c = bitmap(W, H)
    c.setFillColor(.white); c.fill(CGRect(x: 0, y: 0, width: W, height: H))
    c.draw(img, in: CGRect(x: 0, y: 0, width: W, height: H))
    let p = c.data!.bindMemory(to: UInt8.self, capacity: W * H * 4)
    return Array(UnsafeBufferPointer(start: p, count: W * H * 4))
}
let a = pixels(appImg), t = pixels(tikzImg)
func dark(_ px: [UInt8], _ i: Int) -> Double {
    1 - (0.299 * Double(px[i]) + 0.587 * Double(px[i + 1]) + 0.114 * Double(px[i + 2])) / 255
}

let out = bitmap(W * 3 + 40, H)
out.setFillColor(.white); out.fill(CGRect(x: 0, y: 0, width: W * 3 + 40, height: H))
out.draw(appImg, in: CGRect(x: 0, y: 0, width: W, height: H))
out.draw(tikzImg, in: CGRect(x: W + 20, y: 0, width: W, height: H))
out.setStrokeColor(CGColor(gray: 0.8, alpha: 1)); out.setLineWidth(2)
out.stroke(CGRect(x: 1, y: 1, width: W - 2, height: H - 2))
out.stroke(CGRect(x: W + 21, y: 1, width: W - 2, height: H - 2))
out.stroke(CGRect(x: 2 * W + 41, y: 1, width: W - 2, height: H - 2))

let ov = bitmap(W, H)
let op = ov.data!.bindMemory(to: UInt8.self, capacity: W * H * 4)
var inked = 0, mismatch = 0
for i in stride(from: 0, to: W * H * 4, by: 4) {
    let da = dark(a, i), dt = dark(t, i)
    if da > 0.25 || dt > 0.25 {
        inked += 1
        if abs(da - dt) > 0.5 { mismatch += 1 }
    }
    op[i] = UInt8(255 * (1 - dt))
    op[i + 1] = UInt8(255 * (1 - max(da, dt)))
    op[i + 2] = UInt8(255 * (1 - da))
    op[i + 3] = 255
}
out.draw(ov.makeImage()!, in: CGRect(x: 2 * W + 40, y: 0, width: W, height: H))
let rep = NSBitmapImageRep(cgImage: out.makeImage()!)
try! rep.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: args[3]))
print(String(format: "不重合墨迹 %.1f%%（%d / %d 像素）；%@", inked > 0 ? 100 * Double(mismatch) / Double(inked) : 0, mismatch, inked, sizeNote))
