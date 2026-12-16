// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "VxBrand",
    platforms: [.macOS("26.0"), .iOS("26.0")],
    products: [.library(name: "VxBrand", targets: ["VxBrand"])],
    targets: [.target(name: "VxBrand", resources: [.process("Resources")])]
)
