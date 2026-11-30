// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "Music",
    platforms: [.macOS(.v14)],
    products: [
        .library(name: "SharedKernel", targets: ["SharedKernel"]),
        .library(name: "Catalog", targets: ["Catalog"]),
        .library(name: "Playback", targets: ["Playback"]),
    ],
    dependencies: [],
    targets: [
        .target(name: "SharedKernel", dependencies: []),
        .target(name: "Catalog", dependencies: ["SharedKernel"]),
        .target(name: "Playback", dependencies: ["SharedKernel", "Catalog"]),
        .testTarget(name: "SharedKernelTests", dependencies: ["SharedKernel"]),
        .testTarget(name: "PlaybackTests", dependencies: ["Playback", "Catalog", "SharedKernel"]),
    ]
)
