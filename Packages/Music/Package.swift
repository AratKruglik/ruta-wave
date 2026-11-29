// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "Music",
    platforms: [.macOS(.v14)],
    products: [.library(name: "SharedKernel", targets: ["SharedKernel"])],
    dependencies: [],
    targets: [
        .target(name: "SharedKernel", dependencies: []),
        .testTarget(name: "SharedKernelTests", dependencies: ["SharedKernel"]),
    ]
)
