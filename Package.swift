// swift-tools-version:5.10
import PackageDescription

let package = Package(
    name: "Sweeply",
    platforms: [.macOS(.v14)],
    targets: [
        .executableTarget(name: "Sweeply", path: "Sources/Sweeply")
    ]
)
