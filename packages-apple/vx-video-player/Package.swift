// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "VxVideoPlayer",
    platforms: [.macOS("26.0")],
    products: [.library(name: "VxVideoPlayer", targets: ["VxVideoPlayer"])],
    targets: [
        .target(name: "VxVideoPlayer"),
        .testTarget(name: "VxVideoPlayerTests", dependencies: ["VxVideoPlayer"])
    ]
)
