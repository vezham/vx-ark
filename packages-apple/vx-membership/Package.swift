// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "VxMembership",
    platforms: [.macOS("26.0"), .iOS("26.0")],
    products: [.library(name: "VxMembership", targets: ["VxMembership"])],
    targets: [
        .target(name: "VxMembership", resources: [.process("Resources")]),
        .testTarget(name: "VxMembershipTests", dependencies: ["VxMembership"])
    ]
)
