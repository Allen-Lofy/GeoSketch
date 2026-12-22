// iOS 上没有 AppKit。这个同名模块让共用代码里的 import AppKit 照常工作：类型换成 UIKit 的，缺的几样补上
@_exported import UIKit
import UniformTypeIdentifiers

public typealias NSColor = UIColor
public typealias NSFont = UIFont
public typealias NSImage = UIImage

public extension UIColor {
    enum Space { case sRGB }
    convenience init(srgbRed r: CGFloat, green g: CGFloat, blue b: CGFloat, alpha a: CGFloat) { self.init(red: r, green: g, blue: b, alpha: a) }
    func usingColorSpace(_ s: Space) -> UIColor? { self }
    private var rgba: (CGFloat, CGFloat, CGFloat, CGFloat) {
        var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
        getRed(&r, green: &g, blue: &b, alpha: &a)
        return (r, g, b, a)
    }
    var redComponent: CGFloat { rgba.0 }
    var greenComponent: CGFloat { rgba.1 }
    var blueComponent: CGFloat { rgba.2 }
    var alphaComponent: CGFloat { rgba.3 }
    static var labelColor: UIColor { .label }
    static var secondaryLabelColor: UIColor { .secondaryLabel }
    static var tertiaryLabelColor: UIColor { .tertiaryLabel }
    static var textBackgroundColor: UIColor { .secondarySystemGroupedBackground }
    static var controlBackgroundColor: UIColor { .secondarySystemGroupedBackground }
    static var windowBackgroundColor: UIColor { .systemGroupedBackground }
    static var separatorColor: UIColor { .separator }
    static var controlAccentColor: UIColor { .tintColor }
}
public extension CGColor {
    static var white: CGColor { UIColor(red: 1, green: 1, blue: 1, alpha: 1).cgColor }
    static var black: CGColor { UIColor(red: 0, green: 0, blue: 0, alpha: 1).cgColor }
}

public enum NSEvent {
    public struct ModifierFlags: OptionSet, Hashable, Sendable {
        public let rawValue: UInt
        public init(rawValue: UInt) { self.rawValue = rawValue }
        public static let shift = ModifierFlags(rawValue: 1 << 17), control = ModifierFlags(rawValue: 1 << 18), option = ModifierFlags(rawValue: 1 << 19), command = ModifierFlags(rawValue: 1 << 20)
    }
}
public enum NSSound { public static func beep() { UINotificationFeedbackGenerator().notificationOccurred(.warning) } }

/// 吸附时轻轻一震。手指用系统的触感；Apple Pencil Pro 由画布另外处理
@MainActor public final class NSHapticFeedbackManager {
    public enum Pattern { case alignment }
    public enum Time { case now }
    public static let defaultPerformer = NSHapticFeedbackManager()
    private let generator = UISelectionFeedbackGenerator()
    public func perform(_ p: Pattern, performanceTime: Time) { generator.selectionChanged() }
}

/// 接口和 Mac 的剪贴板一样，内容写进系统剪贴板
public final class NSPasteboard {
    public struct PasteboardType: Hashable, Sendable, RawRepresentable {
        public var rawValue: String
        public init(_ s: String) { rawValue = s }
        public init(rawValue: String) { self.rawValue = rawValue }
        public static let png = PasteboardType("public.png"), tiff = PasteboardType("public.tiff"), pdf = PasteboardType("com.adobe.pdf"),
                          fileURL = PasteboardType("public.file-url"), string = PasteboardType("public.utf8-plain-text"), rtf = PasteboardType("public.rtf")
    }
    public enum ReadingOption: Hashable { case urlReadingFileURLsOnly }
    nonisolated(unsafe) public static let general = NSPasteboard(UIPasteboard.general)
    private let board: UIPasteboard
    private var item: [String: Any] = [:]
    private init(_ b: UIPasteboard) { board = b }
    public var changeCount: Int { board.changeCount }
    @discardableResult public func clearContents() -> Int { item = [:]; board.items = []; return board.changeCount }
    @discardableResult public func setString(_ s: String, forType t: PasteboardType) -> Bool { put(s, t) }
    @discardableResult public func setData(_ d: Data?, forType t: PasteboardType) -> Bool { d.map { put($0, t) } ?? false }
    private func put(_ v: Any, _ t: PasteboardType) -> Bool { item[t.rawValue] = v; board.items = [item]; return true }
    public func data(forType t: PasteboardType) -> Data? { board.data(forPasteboardType: t.rawValue) }
    public func string(forType t: PasteboardType) -> String? {
        (board.value(forPasteboardType: t.rawValue) as? String) ?? data(forType: t).map { String(decoding: $0, as: UTF8.self) }
    }
    public func availableType(from ts: [PasteboardType]) -> PasteboardType? { ts.first { board.contains(pasteboardTypes: [$0.rawValue]) } }
    public func readObjects(forClasses: [Any], options: [ReadingOption: Any]?) -> [Any]? { board.urls?.filter(\.isFileURL) }
}

/// 选文件在 iPad 上走 SwiftUI 的 fileImporter，这里总是取消
public final class NSOpenPanel {
    public enum Response { case OK, cancel }
    public var allowedContentTypes: [UTType] = [], message = "", url: URL?
    public init() {}
    public func runModal() -> Response { .cancel }
}

// MARK: 图片

public final class NSGraphicsContext {
    public let cgContext: CGContext
    init(_ c: CGContext) { cgContext = c }
    nonisolated(unsafe) static var drawing: NSGraphicsContext?
    public static var current: NSGraphicsContext? { drawing }
}
public extension UIImage {
    /// 和 NSImage 一样在 y 向上的坐标里画
    convenience init(size: CGSize, flipped: Bool, drawingHandler: (CGRect) -> Bool) {
        let f = UIGraphicsImageRendererFormat()
        f.scale = 2
        let img = UIGraphicsImageRenderer(size: size, format: f).image { c in
            let ctx = c.cgContext
            if !flipped { ctx.translateBy(x: 0, y: size.height); ctx.scaleBy(x: 1, y: -1) }
            let old = NSGraphicsContext.drawing
            NSGraphicsContext.drawing = NSGraphicsContext(ctx)
            _ = drawingHandler(CGRect(origin: .zero, size: size))
            NSGraphicsContext.drawing = old
        }
        self.init(cgImage: img.cgImage!, scale: 2, orientation: .up)
    }
    convenience init?(contentsOf u: URL) { self.init(contentsOfFile: u.path) }
}
public final class NSBitmapImageRep {
    public enum FileType { case png }
    public enum PropertyKey: Hashable { case none }
    private let image: CGImage
    /// 点数；和像素的比例就是分辨率，写进 PNG，粘到别处大小才对
    public var size: CGSize
    public init(cgImage: CGImage) { image = cgImage; size = CGSize(width: cgImage.width, height: cgImage.height) }
    public func representation(using t: FileType, properties: [PropertyKey: Any]) -> Data? {
        let out = NSMutableData(), dpi = 72 * Double(image.width) / max(1, Double(size.width))
        guard let d = CGImageDestinationCreateWithData(out, UTType.png.identifier as CFString, 1, nil) else { return nil }
        CGImageDestinationAddImage(d, image, [kCGImagePropertyDPIWidth: dpi, kCGImagePropertyDPIHeight: dpi] as CFDictionary)
        return CGImageDestinationFinalize(d) ? out as Data : nil
    }
}
public final class NSColorSampler {
    public init() {}
    public func show(selectionHandler: @escaping (UIColor?) -> Void) { selectionHandler(nil) }
}

// MARK: 窗口、弹窗

@MainActor enum Top {
    /// 现在最上面的界面，弹窗从它上面出来
    static var controller: UIViewController? {
        let scene = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first { $0.activationState == .foregroundActive }
        var c = scene?.keyWindow?.rootViewController
        while let p = c?.presentedViewController, !p.isBeingDismissed { c = p }
        return c
    }
}

/// 存盘面板：先写到临时文件，写完自动弹出系统的分享面板（存到“文件”、隔空投送、发给别的 App）
@MainActor public final class NSSavePanel {
    public enum Response { case OK, cancel }
    public var allowedContentTypes: [UTType] = [], nameFieldStringValue = "图形", canCreateDirectories = true, url: URL?, message = ""
    public init() {}
    public func runModal() -> Response {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("导出-" + UUID().uuidString.prefix(6))
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let u = dir.appendingPathComponent(nameFieldStringValue)
        url = u
        DispatchQueue.main.async {
            guard FileManager.default.fileExists(atPath: u.path) else { return }
            // 从弹窗里导出时，等弹窗收起来
            DispatchQueue.main.asyncAfter(deadline: .now() + (Top.controller?.presentingViewController == nil ? 0 : 0.6)) {
                guard let top = Top.controller else { return }
                let s = UIActivityViewController(activityItems: [u], applicationActivities: nil)
                s.popoverPresentationController?.sourceView = top.view
                s.popoverPresentationController?.sourceRect = CGRect(x: top.view.bounds.maxX - 60, y: 40, width: 1, height: 1)
                top.present(s, animated: true)
            }
        }
        return .OK
    }
}

@MainActor public final class NSAlert {
    private let text: String
    public init(error: Error) { text = (error as NSError).localizedDescription }
    public func runModal() {
        let a = UIAlertController(title: nil, message: text, preferredStyle: .alert)
        a.addAction(UIAlertAction(title: "好", style: .default))
        Top.controller?.present(a, animated: true)
    }
}
@MainActor public final class NSDocumentController {
    public struct Unsupported: LocalizedError { public var errorDescription: String? { "iPad 版还不能从这里打开，请回到画板列表，在“浏览”里打开这个文件" } }
    public static let shared = NSDocumentController()
    public func openDocument(withContentsOf: URL, display: Bool, completionHandler f: (Any?, Bool, Error?) -> Void) { f(nil, false, Unsupported()) }
}
@MainActor public final class NSWorkspace {
    public static let shared = NSWorkspace()
    public func open(_ u: URL) { UIApplication.shared.open(u) }
    public func activateFileViewerSelecting(_: [URL]) {}
}
