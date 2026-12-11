import Foundation

@_extern(wasm, module: "geo", name: "giac") func hostGiac(_ p: UnsafePointer<UInt8>?, _ n: Int32) -> Int32

/// Giac（计算机代数系统，GPL）：Windows 版在 WebView2 里另外加载作者发布的 WebAssembly 版（site/giac，见 app.js 的 loadGiac），
/// 通过 JS 同步调用。浏览器里的网页版不带这个文件，这时总是 nil，精确值仍由 ExactValue 从小数识别
final class GiacCAS: @unchecked Sendable {
    static let shared = GiacCAS()
    /// Giac 加载好了（JS 通知）。没加载好时的 nil 不能缓存，否则加载好以后也拿不到精确值
    var ready = false
    func preload() {}
    func eval(_ command: String) -> String? {
        guard ready else { return nil }
        let n = withBytes(command) { hostGiac($0, $1) }
        guard n >= 0 else { return nil }
        return String(decoding: takeBytes(n), as: UTF8.self)
    }
}
