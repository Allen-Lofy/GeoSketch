import AppKit

/// 开发用：用 --debug-capture <目录> 启动时，“帮助”菜单里多一项“截取窗口（调试）”，
/// 把当前窗口（连同弹出的面板）存成 2 倍 PNG，给宣传视频用。
@MainActor
enum DebugCapture {
    static let dir: URL? = {
        let a = CommandLine.arguments
        guard let i = a.firstIndex(of: "--debug-capture"), i + 1 < a.count else { return nil }
        let u = URL(fileURLWithPath: a[i + 1])
        try? FileManager.default.createDirectory(at: u, withIntermediateDirectories: true)
        return u
    }()
    static var count = 0

    static func grab(_ w: NSWindow) -> CGImage? {
        CGWindowListCreateImage(.null, .optionIncludingWindow, CGWindowID(w.windowNumber), [.boundsIgnoreFraming, .bestResolution])
    }

    static func capture() {
        guard let dir else { return }
        // 优先取开着面板的窗口，其次是主窗口
        let withSheet = NSApp.windows.first { $0.isVisible && $0.attachedSheet != nil }
        guard let win = withSheet ?? NSApp.mainWindow ?? NSApp.keyWindow, let base = grab(win) else { NSSound.beep(); return }
        let k = CGFloat(base.width) / win.frame.width
        let ctx = CGContext(data: nil, width: base.width, height: base.height, bitsPerComponent: 8, bytesPerRow: 0,
                            space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        ctx.draw(base, in: CGRect(x: 0, y: 0, width: base.width, height: base.height))
        if let sheet = win.attachedSheet, let s = grab(sheet) {
            // 面板相对窗口的位置（点 → 像素，原点都在左下）
            let x = (sheet.frame.minX - win.frame.minX) * k, y = (sheet.frame.minY - win.frame.minY) * k
            ctx.draw(s, in: CGRect(x: x, y: y, width: CGFloat(s.width), height: CGFloat(s.height)))
        }
        guard let img = ctx.makeImage() else { return }
        count += 1
        let url = dir.appendingPathComponent(String(format: "capture-%02d.png", count))
        try? NSBitmapImageRep(cgImage: img).representation(using: .png, properties: [:])?.write(to: url)
    }
}
