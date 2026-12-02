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
    dependencies: [
        .package(url: "https://github.com/mgriebling/SwiftMath.git", from: "1.4.0")
    ],
    targets: [
        .target(name: "GeoKernel", path: "Sources/GeoKernel"),
        .executableTarget(
            name: "GeoSketch",
            dependencies: ["GeoKernel", .product(name: "SwiftMath", package: "SwiftMath")],
            path: "Sources/GeoSketch"
        ),
        .executableTarget(name: "GeoSketchMCP", dependencies: ["GeoKernel"], path: "Sources/GeoSketchMCP"),
        .testTarget(name: "GeoKernelTests", dependencies: ["GeoKernel"], path: "Tests/GeoKernelTests"),
        .testTarget(name: "GeoSketchTests", dependencies: ["GeoSketch", "GeoKernel"], path: "Tests/GeoSketchTests")
    ]
)
