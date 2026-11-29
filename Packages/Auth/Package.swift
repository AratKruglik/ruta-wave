// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "Auth",
    platforms: [.macOS(.v14)],
    products: [.library(name: "Auth", targets: ["Auth"])],
    dependencies: [.package(path: "../Music")],
    targets: [
        .target(name: "Auth", dependencies: [.product(name: "SharedKernel", package: "Music")]),
        .testTarget(name: "AuthTests", dependencies: ["Auth"]),
    ]
)
