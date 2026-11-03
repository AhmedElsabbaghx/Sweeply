// swift-tools-version:5.10
import PackageDescription

let package = Package(
    name: "Sweeply",
    platforms: [.macOS(.v14)],
    targets: [
        .target(name: "FanCore", path: "Sources/FanCore"),
        .executableTarget(name: "Sweeply", dependencies: ["FanCore"], path: "Sources/Sweeply"),
        .executableTarget(name: "SweeplyFanHelper", dependencies: ["FanCore"], path: "Sources/SweeplyFanHelper"),
    ]
)
