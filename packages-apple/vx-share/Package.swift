// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "VxShare",
    platforms: [.macOS(.v14), .iOS(.v17)],
    products: [.library(name: "VxShare", targets: ["VxShare"])],
    targets: [
        .target(name: "VxShare"),
        .testTarget(name: "VxShareTests", dependencies: ["VxShare"])
    ]
)
