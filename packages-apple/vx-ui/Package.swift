// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "VxUI",
    platforms: [.macOS("26.0")],
    products: [.library(name: "VxUI", targets: ["VxUI"])],
    targets: [.target(name: "VxUI")]
)
