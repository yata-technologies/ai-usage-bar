// swift-tools-version:5.10
import PackageDescription

let package = Package(
    name: "AIUsageBar",
    platforms: [.macOS(.v13)],
    targets: [
        .executableTarget(name: "AIUsageBar", path: "Sources/AIUsageBar")
    ]
)
