// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "VxBenchmark",
    platforms: [.macOS(.v14), .iOS(.v17)],
    products: [.library(name: "VxBenchmark", targets: ["VxBenchmark"])],
    targets: [
        .target(name: "VxBenchmark"),
        .testTarget(name: "VxBenchmarkTests", dependencies: ["VxBenchmark"])
    ]
)
