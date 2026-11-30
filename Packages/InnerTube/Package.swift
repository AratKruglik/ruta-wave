// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "InnerTube",
    platforms: [.macOS(.v14)],
    products: [.library(name: "InnerTube", targets: ["InnerTube"])],
    dependencies: [.package(path: "../Auth"), .package(path: "../Music")],
    targets: [
        .target(
            name: "InnerTube",
            dependencies: [
                .product(name: "Auth", package: "Auth"),
                .product(name: "SharedKernel", package: "Music"),
                .product(name: "Catalog", package: "Music"),
                .product(name: "Library", package: "Music"),
                .product(name: "Lyrics", package: "Music"),
                .product(name: "Playback", package: "Music"),
            ]),
        .testTarget(
            name: "InnerTubeTests",
            dependencies: [
                "InnerTube",
                .product(name: "Auth", package: "Auth"),
                .product(name: "SharedKernel", package: "Music"),
                .product(name: "Catalog", package: "Music"),
                .product(name: "Library", package: "Music"),
                .product(name: "Lyrics", package: "Music"),
                .product(name: "Playback", package: "Music"),
            ],
            resources: [.copy("Fixtures")]),
    ]
)
