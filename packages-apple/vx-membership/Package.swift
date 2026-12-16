// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "VxMembership",
    platforms: [.macOS("26.0"), .iOS("26.0")],
    products: [.library(name: "VxMembership", targets: ["VxMembership"])],
    dependencies: [.package(path: "../vx-brand")],
    targets: [
        .target(name: "VxMembership", dependencies: [.product(name: "VxBrand", package: "vx-brand")]),
        .testTarget(name: "VxMembershipTests", dependencies: ["VxMembership"])
    ]
)
