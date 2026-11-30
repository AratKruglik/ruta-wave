// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "Plugins",
    platforms: [.macOS(.v14)],
    products: [.library(name: "Plugins", targets: ["Plugins"])],
    dependencies: [.package(path: "../AppSettings"), .package(path: "../SystemKit"), .package(path: "../Music")],
    targets: [
        .target(
            name: "Plugins",
            dependencies: [
                .product(name: "Playback", package: "Music"),
                .product(name: "SharedKernel", package: "Music"),
                .product(name: "AppSettings", package: "AppSettings"),
                .product(name: "SystemKit", package: "SystemKit"),
            ]),
        .testTarget(
            name: "PluginsTests",
            dependencies: [
                "Plugins", .product(name: "Playback", package: "Music"), .product(name: "SharedKernel", package: "Music"),
                .product(name: "SystemKit", package: "SystemKit"),
            ]),
    ]
)
