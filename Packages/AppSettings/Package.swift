// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "AppSettings",
    platforms: [.macOS(.v14)],
    products: [.library(name: "AppSettings", targets: ["AppSettings"])],
    dependencies: [.package(path: "../Music")],
    targets: [
        .target(name: "AppSettings", dependencies: [.product(name: "SharedKernel", package: "Music")]),
        .testTarget(name: "AppSettingsTests", dependencies: ["AppSettings"]),
    ]
)
