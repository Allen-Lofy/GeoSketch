@_exported import Foundation
public struct UTType: Sendable, Hashable {
    public let identifier: String
    public init(_ s: String) { identifier = s }
    public init?(filenameExtension e: String) { identifier = e }
    public static let png = UTType("public.png"), jpeg = UTType("public.jpeg"), image = UTType("public.image"), plainText = UTType("public.plain-text")
}
