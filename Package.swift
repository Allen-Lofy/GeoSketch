// swift-tools-version:5.10
import PackageDescription

let package = Package(
    name: "GeoSketch",
    platforms: [.macOS(.v14)],
    products: [
        .executable(name: "GeoSketch", targets: ["GeoSketch"]),
        // 模板库的 MCP 服务（stdio）
        .executable(name: "geosketch-mcp", targets: ["GeoSketchMCP"]),
    ],
    targets: [
        // 调试时内核也开优化：全是数值计算，不开的话测试要慢好几倍（断言、越界检查照旧）
        .target(name: "GeoKernel", path: "Sources/GeoKernel", swiftSettings: [.unsafeFlags(["-O"], .when(configuration: .debug))]),
        .executableTarget(
            name: "GeoSketch",
            dependencies: ["GeoKernel"],
            path: "Sources/GeoSketch",
            // 对话里播放录好的动画（AVPlayerView）；不写的话运行时找不到 AVKit 的类
            linkerSettings: [.linkedFramework("AVKit"), .linkedFramework("AVFoundation")]
        ),
        .executableTarget(name: "GeoSketchMCP", dependencies: ["GeoKernel"], path: "Sources/GeoSketchMCP"),
        .testTarget(name: "GeoKernelTests", dependencies: ["GeoKernel"], path: "Tests/GeoKernelTests"),
        .testTarget(name: "GeoSketchTests", dependencies: ["GeoSketch", "GeoKernel"], path: "Tests/GeoSketchTests")
    ]
)
