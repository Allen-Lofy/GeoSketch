// swift-tools-version:5.10
// 网页版：和 Mac 版共用内核、交互、渲染、TikZ 导出（Sources/Shared 里是指向 Mac 源码的链接），
// Shims 里是同名的替代模块（Foundation、AppKit、SwiftUI……），所以共用代码不用改。
import PackageDescription

let reactor: [LinkerSetting] = [.unsafeFlags(["-Xclang-linker", "-mexec-model=reactor",
                                                 // 栈给大一些，放在内存最前面：万一用完会马上报错，不会悄悄盖掉别的数据
                                                 "-Xlinker", "-z", "-Xlinker", "stack-size=8388608", "-Xlinker", "--stack-first", "-Xlinker", "--global-base=8392704"])]
let package = Package(name: "GeoSketchWeb", targets: [
    .target(name: "Foundation", path: "Shims/Foundation"),
    .target(name: "Combine", dependencies: ["Foundation"], path: "Shims/Combine"),
    .target(name: "SwiftUI", dependencies: ["Combine"], path: "Shims/SwiftUI"),
    .target(name: "AppKit", dependencies: ["Foundation"], path: "Shims/AppKit"),
    .target(name: "UniformTypeIdentifiers", dependencies: ["Foundation"], path: "Shims/UniformTypeIdentifiers"),
    .target(name: "Compression", dependencies: ["Foundation"], path: "Shims/Compression"),
    .target(name: "GeoKernel", dependencies: ["Foundation"], path: "Sources/GeoKernel", exclude: ["TemplateLibrary.swift"]),
    .target(name: "GeoMCP", dependencies: ["GeoKernel"], path: "Sources/GeoMCP"),
    .executableTarget(name: "GeoWeb", dependencies: ["GeoKernel", "GeoMCP", "AppKit", "SwiftUI", "UniformTypeIdentifiers", "Compression"], path: "Sources/GeoWeb",
                      swiftSettings: [.enableExperimentalFeature("Extern")], linkerSettings: reactor),
])
