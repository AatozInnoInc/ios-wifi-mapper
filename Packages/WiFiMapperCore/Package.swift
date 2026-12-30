// swift-tools-version:6.0
// WiFiMapperCore holds everything that doesn't need an Apple-only framework: models, geometry, heatmaps,
// propagation fitting, recommendations, speed-test statistics and exporters. It builds and tests on Linux.
import PackageDescription

let package = Package(
    name: "WiFiMapperCore",
    platforms: [.iOS(.v17), .macOS(.v14)],
    products: [
        .library(name: "WiFiMapperCore", targets: ["WiFiMapperCore"]),
    ],
    targets: [
        .target(name: "WiFiMapperCore"),
        .testTarget(name: "WiFiMapperCoreTests", dependencies: ["WiFiMapperCore"]),
    ]
)
