// swift-tools-version:5.10
import PackageDescription

let package = Package(
    name: "GeoSketch",
    platforms: [.macOS(.v14)],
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
        .testTarget(name: "GeoKernelTests", dependencies: ["GeoKernel"], path: "Tests/GeoKernelTests")
    ]
)
