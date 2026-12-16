// swift-tools-version: 5.9
import PackageDescription

let package = Package(
    name: "AntigravityUsage",
    platforms: [
        .macOS(.v13)
    ],
    products: [
        .library(
            name: "AntigravityUsageCore",
            targets: ["AntigravityUsageCore"]
        ),
        .executable(
            name: "AntigravityUsageApp",
            targets: ["AntigravityUsageApp"]
        )
    ],
    targets: [
        .target(
            name: "AntigravityUsageCore",
            path: "Sources/AntigravityUsageCore"
        ),
        .executableTarget(
            name: "AntigravityUsageApp",
            dependencies: ["AntigravityUsageCore"],
            path: "Sources/AntigravityUsageApp"
        ),
        .testTarget(
            name: "AntigravityUsageCoreTests",
            dependencies: ["AntigravityUsageCore"],
            path: "Tests/AntigravityUsageCoreTests"
        )
    ]
)
