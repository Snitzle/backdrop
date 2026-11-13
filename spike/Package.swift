// swift-tools-version:5.10
import PackageDescription

let package = Package(
    name: "WallSpike",
    platforms: [.macOS(.v14)],
    targets: [
        .executableTarget(name: "WallSpike", path: "Sources/WallSpike")
    ]
)
