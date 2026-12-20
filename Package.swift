// swift-tools-version: 5.9
import PackageDescription

let package = Package(
    name: "AppLocker",
    platforms: [.macOS(.v13)],
    targets: [
        .executableTarget(name: "AppLocker", path: "Sources/AppLocker")
    ]
)
