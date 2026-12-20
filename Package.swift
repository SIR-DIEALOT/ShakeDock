// swift-tools-version:5.9
import PackageDescription

let package = Package(
    name: "ShakeDock",
    platforms: [.macOS(.v13)],
    targets: [
        .executableTarget(name: "ShakeDock", path: "Sources/ShakeDock")
    ]
)
