// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "Music",
    platforms: [.macOS(.v14)],
    products: [
        .library(name: "SharedKernel", targets: ["SharedKernel"]),
        .library(name: "Catalog", targets: ["Catalog"]),
    ],
    dependencies: [],
    targets: [
        .target(name: "SharedKernel", dependencies: []),
        .target(name: "Catalog", dependencies: ["SharedKernel"]),
        .testTarget(name: "SharedKernelTests", dependencies: ["SharedKernel"]),
    ]
)
