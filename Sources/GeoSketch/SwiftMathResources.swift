import Foundation
import ObjectiveC
import SwiftMath

/// SwiftMath 的字体资源包放在 Contents/Resources 里（.app 根目录不能放其他文件，否则无法签名）。
///
/// 但 SwiftPM 生成的 `Bundle.module` 只在 `Bundle.main.bundleURL`（.app 根目录）或编译时的路径下找资源包，
/// 发到别的电脑上就找不到了。所以启动时临时让 `Bundle.main.bundleURL` 指向 Contents/Resources，
/// 主动加载一次字体（`Bundle.module` 是只初始化一次的静态量，结果会被缓存），然后立刻恢复。
enum SwiftMathResources {
    static let bundleName = "SwiftMath_SwiftMath.bundle"

    /// 正在加载时 Bundle.main.bundleURL 的替身
    nonisolated(unsafe) static var override: URL?

    static func preload() {
        let fm = FileManager.default
        guard let res = Bundle.main.resourceURL,
              fm.fileExists(atPath: res.appendingPathComponent(bundleName).path),
              !fm.fileExists(atPath: Bundle.main.bundleURL.appendingPathComponent(bundleName).path),
              let original = class_getInstanceMethod(Bundle.self, #selector(getter: Bundle.bundleURL)),
              let replacement = class_getInstanceMethod(Bundle.self, #selector(getter: Bundle.gs_bundleURL))
        else { return }
        override = res
        method_exchangeImplementations(original, replacement)
        _ = MTFontManager.manager.defaultFont          // 触发 Bundle.module
        method_exchangeImplementations(original, replacement)
        override = nil
    }
}

extension Bundle {
    /// 交换实现后，调用 gs_bundleURL 实际执行的是原来的 bundleURL
    @objc dynamic var gs_bundleURL: URL {
        if self === Bundle.main, let o = SwiftMathResources.override { return o }
        return self.gs_bundleURL
    }
}
