// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "NeonUsage",
    platforms: [.macOS(.v15)],
    products: [
        .library(name: "NeonUsageCore", targets: ["NeonUsageCore"]),
        .executable(name: "neon-usage", targets: ["neon-usage"]),
        .executable(name: "NeonUsageApp", targets: ["NeonUsageApp"]),
    ],
    dependencies: [
        .package(url: "https://github.com/apple/swift-argument-parser", from: "1.5.0"),
    ],
    targets: [
        .target(name: "NeonUsageCore"),
        .executableTarget(
            name: "neon-usage",
            dependencies: [
                "NeonUsageCore",
                .product(name: "ArgumentParser", package: "swift-argument-parser"),
            ]
        ),
        .executableTarget(
            name: "NeonUsageApp",
            dependencies: ["NeonUsageCore"]
        ),
        .testTarget(
            name: "NeonUsageCoreTests",
            dependencies: ["NeonUsageCore"]
        ),
    ],
    swiftLanguageModes: [.v5]
)
