// swift-tools-version:5.10
// iPad 版：和 Mac 版共用内核、交互、绘制和大部分面板（Sources/GeoPad/Shared 里是指向 Mac 源码的链接）。
// Shims/AppKit 是同名的替身，把 NSColor、NSFont、剪贴板这些接到 UIKit 上，所以共用代码不用改。
import PackageDescription

let package = Package(
    name: "GeoPad",
    platforms: [.iOS(.v17)],
    products: [.library(name: "GeoPad", targets: ["GeoPad"])],
    targets: [
        .target(name: "AppKit", path: "Shims/AppKit"),
        .target(name: "GeoKernel", path: "Sources/GeoKernel"),
        .target(name: "GeoPad", dependencies: ["GeoKernel", "AppKit"], path: "Sources/GeoPad"),
    ]
)
