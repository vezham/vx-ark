// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "VxAbout",
    platforms: [.macOS("26.0"), .iOS("26.0")],
    products: [.library(name: "VxAbout", targets: ["VxAbout"])],
    dependencies: [.package(path: "../vx-brand")],
    targets: [
        .target(name: "VxAbout", dependencies: [.product(name: "VxBrand", package: "vx-brand")]),
        .testTarget(name: "VxAboutTests", dependencies: ["VxAbout"])
    ]
)
