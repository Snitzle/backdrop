// swift-tools-version:5.10
import PackageDescription

let package = Package(
    name: "Underplay",
    platforms: [.macOS(.v14)],
    targets: [
        .executableTarget(name: "Underplay", path: "Sources/Underplay"),
        .testTarget(name: "UnderplayTests", dependencies: ["Underplay"])
    ]
)
