import Foundation

/// 网页版、Windows 版暂时还没接 Giac：精确值仍由 ExactValue 从小数识别
final class GiacCAS: @unchecked Sendable {
    static let shared = GiacCAS()
    func preload() {}
    func eval(_ command: String) -> String? { nil }
}
