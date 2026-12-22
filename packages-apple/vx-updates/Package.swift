// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "VxUpdates",
    platforms: [.macOS("26.0")],
    products: [.library(name: "VxUpdates", targets: ["VxUpdates"])],
    dependencies: [
        .package(path: "../vx-about"),
        .package(url: "https://github.com/sparkle-project/Sparkle", from: "2.10.0")
    ],
    targets: [
        .target(name: "VxUpdates", dependencies: [
            .product(name: "VxAbout", package: "vx-about"),
            .product(name: "Sparkle", package: "Sparkle")
        ]),
        .testTarget(name: "VxUpdatesTests", dependencies: ["VxUpdates"])
    ]
)
