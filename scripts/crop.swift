// 裁剪对比图的一块放大查看：crop in.png x y w h out.png（像素，原图坐标，左上为原点）
import AppKit
let a = CommandLine.arguments
let img = NSImage(contentsOfFile: a[1])!.cgImage(forProposedRect: nil, context: nil, hints: nil)!
let r = CGRect(x: Double(a[2])!, y: Double(a[3])!, width: Double(a[4])!, height: Double(a[5])!)
let c = img.cropping(to: r)!
try! NSBitmapImageRep(cgImage: c).representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: a[6]))
